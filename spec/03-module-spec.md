# 模块与接口规约

## 1. 状态与命名约定

本文定义接口级规约并标注当前 `src/` 的实现归属。下列 Solidity 片段与当前源码保持一致；源码已经通过 `forge build`，本地动态安全测试已覆盖 Executor self-call 和 Redeemed 状态边界。所有名称必须与 [`./04-permission-invariants.md`](./04-permission-invariants.md)、[`./08-test-plan.md`](./08-test-plan.md) 保持一致。

当前账户支持 ERC-7579 的 Validator `1`、Executor `2` 和 Hook `4`；Fallback `3` 为可选能力，当前未实现，因此不支持。

## 2. `GuardedSmartAccount`

### 2.1 职责与权限

- 只接受项目锁定的 ERC-4337 v0.7 canonical EntryPoint 的验证/执行调用；构造器同时要求该地址存在合约代码。
- 实现 ERC-7579 兼容的 execution mode 和模块查询/生命周期接口。
- 保存 Owner、PolicyAdmin、受保护 RiskControlHook、PolicyManager、模块注册和赎回绑定。
- 只有 Owner 验证过的治理调用能安装普通模块、修改账户治理参数或操作赎回；RiskControlHook 不能调用这些方法获得权限。
- 只允许 EntryPoint、Owner/账户自身的授权路径和明确已安装的 Executor 进入资产执行；Executor 只能执行经过 RiskControlHook 和 PolicyManager 检查的普通资产操作，不能调用账户自身的治理接口，且账户进入 `Redeemed` 后 Executor 永久失效。

### 2.2 关键接口

```solidity
function initialize(
    address owner,
    address policyAdmin,
    address validator,
    address riskHook,
    address policyManager,
    uint64 redemptionDelay,
    uint64 policyDelay,
    bytes calldata validatorData
) external;

function validateUserOp(
    PackedUserOperation calldata userOp,
    bytes32 userOpHash,
    uint256 missingAccountFunds
) external returns (uint256 validationData);

function execute(bytes32 mode, bytes calldata executionCalldata) external payable;
function executeUserOp(PackedUserOperation calldata userOp, bytes32 userOpHash) external payable;
function executeFromExecutor(bytes32 mode, bytes calldata executionCalldata)
    external payable returns (bytes[] memory returnData);

function installModule(uint256 moduleTypeId, address module, bytes calldata initData) external;
function uninstallModule(uint256 moduleTypeId, address module, bytes calldata deInitData) external;

function initiateRedemption() external;
function cancelRedemption() external;
function matureRedemption() external;
function completeRedemption() external;
function redemptionState() external view returns (RedemptionState state, uint64 redeemAfter);
function riskState() external view returns (uint8 redemptionStateCode);
function isRiskBypassed() external view returns (bool);
```

`initialize` 只能由 constructor 指定的 `initializer` 调用；`validatorData` 为空时由账户编码当前 Owner，非空时必须编码同一 Owner。当前 `GuardedAccountFactory` 通过 CREATE2 部署账户并作为 initializer，在同一交易完成初始化；账户和策略模块没有升级入口。

### 2.3 执行准入（账户侧，与 Hook 无关）

准入是账户判断“这次调用是否属于账户支持的形状”，与风控是否生效、Hook 是否可用无关。执行顺序固定为：

1. `_isRiskBypassed()` 读取赎回状态；
2. `ExecutionDecoder.decodeMemory`：execution mode 白名单（仅 single/batch + default execType，reserved 位为 0）、单笔编码至少 52 字节、批量数组非空（否则 `EmptyExecutionBatch`）；
3. Executor 专属限制（仅 `executeFromExecutor`）：Executor 不得以账户自身为目标（`ExecutorCannotCallAccount`）；
4. `ExecutionDecoder.requireAdmissible`：逐元素判定形状；
5. 非旁路时进入 Hook `preCheck` → 策略检查；
6. 逐笔目标调用；
7. 非旁路时 `postCheck`。

第 2–4 步无条件执行，因此 `Redeemed` 只跳过第 5、7 步。

`requireAdmissible` 的逐元素规则：

| 条件 | 结果 |
| --- | --- |
| `target == address(0)` | `CommonErrors.InvalidTarget(address(0))` |
| `target == account` 且 `value == 0` 且 selector ∈ 治理白名单 | 放行（治理 self-call，跳过形状校验与策略） |
| `target == account` 且不满足上一条 | `UnsupportedCallShape(selector)` |
| `callData.length == 0` 且 `value > 0` | 放行（原生 ETH 转账） |
| `callData.length == 0` 且 `value == 0` | `ZeroAmount()` |
| `callData` 非空且不满足 `selector == 0xa9059cbb && length == 68 && value == 0` | `UnsupportedCallShape(selector)` |
| 上述 ERC-20 `transfer` 的 `amount == 0` | `ZeroAmount()` |

治理白名单（`initiateRedemption`、`cancelRedemption`、`matureRedemption`、`completeRedemption`、`installModule`、`uninstallModule`）与 `isGovernanceExecution` 由 `ExecutionDecoder` 单点实现，账户准入与 `RiskControlHook._checkPolicies` 共用，避免两处判据漂移。

**新增治理入口的同步义务**：白名单是“账户自调用唯一放行集合”，不在白名单里的账户自调用会被 `requireAdmissible` 以 `UnsupportedCallShape` 拒绝。因此每次在账户侧新增一个需要由 Owner 或账户自身发起的治理函数（例如新的状态切换入口），必须在同一个提交里完成三件事，否则该入口会被自己的准入拦掉：

1. 在 `ExecutionDecoder` 增加对应 selector 常量，并加入 `isGovernanceSelector` 的判定；
2. 在 `test/unit/account/ShapeAdmission.t.sol` 补一条“治理 self-call 放行”负向与正向断言（现有 `test_RedeemedAllowsGovernanceSelfCall` 只覆盖已有 selector）；
3. 在 `guide/TRANSACTION_SUPPORT.md` 的治理行与 `spec/02` 治理表中登记该入口。

反方向同样成立：删除或改名一个治理函数时，白名单常量与用例必须同步删除，遗留常量会让一个已不存在的 selector 仍然通过形状准入。

准入不含策略：资产是否已配置、是否命中 denylist、金额与次数是否超限，全部由 Hook 与 `PolicyManager` 负责，因此已赎回账户仍可转出未配置资产，但不可能提交 `approve`、`transferFrom`、NFT 或任意协议调用。

### 2.4 工厂接口与账户地址的决定因素

`getAddress` 与 `createAccount` 使用同一份输入派生 CREATE2 salt，地址由以下内容唯一决定：

| 决定地址的输入 | 来源 |
| --- | --- |
| Factory 地址 | 部署产物 |
| `owner`、`policyAdmin`、`redemptionDelay`、`policyDelay`、`validatorData`、`userNonce` | 调用参数，按 `abi.encode` 顺序进入 salt |
| `keccak256(creationCode ++ abi.encode(entryPoint, factory))` | 账户字节码与构造参数；随源码和编译参数变化 |

salt 派生为 `keccak256(abi.encode(owner, policyAdmin, redemptionDelay, policyDelay, validatorDataHash, userNonce))`，其中 `validatorDataHash` 在 `validatorData` 为空时取 `keccak256(abi.encode(owner))`，而不是空字节串哈希。因此“地址可预测”只在同一 `implementationBytecodeHash()` 下成立。

| 场景 | 地址 | `createAccount` 行为 |
| --- | --- | --- |
| 完全相同的参数重试（客户端未收到回执） | 与首次相同 | 返回**已存在账户的地址**；不 revert、不发 `AccountCreated`、不重复注册、不改任何状态 |
| 只改 `userNonce` | 不同 | 新建另一个账户并发出 `AccountCreated`；两个账户都有效，Owner 相同 |
| 只改一个初始化参数 | 不同 | 新建另一个账户并发出 `AccountCreated`；不报“参数冲突” |
| 预测地址上已有非本 Factory 账户的代码 | 相同 | `require` 失败：`Existing account configuration mismatch` |

已存在账户的回读校验只覆盖 `owner`、`policyAdmin`、`redemptionDelay`、`policyDelay` 四项；`validatorData` 不在回读范围内，其一致性由 salt 保证。`createAccount` 不限制调用者，第三方可用同一组参数代创建，结果仍是同一地址和同一 Owner。

### 2.5 触发条件与状态变化

| 操作 | 授权主体（谁的意思表示） | 直接调用者（`msg.sender`） | 成功时状态变化 | 失败条件 |
| --- | --- | --- | --- | --- |
| `initialize` | 部署方（Factory 在其 `createAccount` 内发起） | 仅 Factory（constructor 指定的 `initializer`） | 写入 Owner、Validator、Hook、PolicyManager、PolicyAdmin 和延时 | 零地址、重复初始化、延时为零、模块类型不符或策略注册失败 |
| `execute` | Owner（UserOp 签名，或 Owner EOA 亲自调用） | EntryPoint / Owner / 账户自身 | 由 Hook 先校验，再执行目标调用 | 未授权 caller、不支持 mode、Hook/目标失败 |
| `executeFromExecutor` | Owner（在安装该 Executor 时授予） | 仅已安装的 Executor | 仅允许非账户目标的普通资产操作；由 Hook 和 PolicyManager 校验 | 未安装、账户 self-call、账户已 Redeemed、mode/策略/目标失败 |
| `installModule` | Owner | Owner / 账户自身 | 允许 Validator/Executor；Hook 只能是初始化时绑定的实例 | 类型不支持、重复安装（含“账户已有其它 Validator”）、替换受保护 Hook、回调失败 |
| `uninstallModule` | Owner | Owner / 账户自身 | 可移除已安装的非受保护 Validator 或 Executor；移除当前 Validator 时 `_validator = address(0)` | Hook 永久受保护、模块不存在、回调失败 |
| `initiateRedemption` | Owner | Owner / 账户自身 | Active → Pending，记录 `redeemAfter` | 非 Active、延时溢出或时间参数非法 |
| `cancelRedemption` | Owner | Owner / 账户自身 | Pending → Active | 非 Pending 或已成熟 |
| `matureRedemption` | 无（只校验到期时间） | **任意地址** | Pending → Redeemable（仅到期） | 未到期、非 Pending |
| `completeRedemption` | Owner | Owner / 账户自身 | 到期时先将 Pending 推进为 Redeemable，再转为 Redeemed | 未到期、已 Redeemed、Owner 无效 |

#### “授权主体”与“直接调用者”的区分

上表两列不能混读：`msg.sender` 是代码实际接受的地址（`GuardedSmartAccount._isExecutionCaller`、`_redemptionAuthorized` 的判定结果），授权主体是这次操作背后谁的意思表示。`Owner` 授权可以通过两种路径落地：

| 路径 | 调用链 | 落到函数时的 `msg.sender` |
| --- | --- | --- |
| A. Owner 直接调用 | Owner EOA → `initiateRedemption()` | `Owner` |
| B. UserOp 经 EntryPoint | Owner 签名 → EntryPoint → `execute`（子调用 `target = 账户自身`、`value = 0`、`data = initiateRedemption()`）→ 账户自调用 | 账户自身 |

路径 B 里 `msg.sender == 账户` 并不意味着账户能自作主张：意思表示来自被 `OwnerValidator` 校验过的 UserOp 签名，只是执行阶段由账户调用自己。Owner 也可以亲自调用 `execute` 并构造目标为账户自身的子调用，此时落到赎回函数时 `msg.sender` 同样是账户自身，但链上发起者是 Owner，可追溯。四个赎回 selector 与 `installModule`/`uninstallModule` 一起列在 `RiskControlHook` 的治理 self-call 白名单中，因此这两条 self-call 路径不会因“目标为账户自身”被策略层拦下；相反，白名单之外的账户自调用会被 `RiskControlHook` 以 `UnsupportedCallShape` 拒绝。

`matureRedemption` 是唯一无需 Owner 意思表示的赎回操作：它只把 `Pending` 推到 `Redeemable`，不转移任何资产，真正转移仍需 Owner 的 `completeRedemption` 或后续执行，所以公开调用不构成权限放宽。另外，已安装的 Executor 不能触发这三项赎回：`executeFromExecutor` 走 `_validateExecutorExecutions`，目标为账户自身时直接 revert `ExecutorCannotCallAccount()`。

#### Validator 切换顺序（不支持一步替换）

账户任一时刻至多有一个生效 Validator。`_validateInstall` 在 `_currentValidator() != address(0)` 时直接 revert `ModuleAlreadyInstalled(1, 当前 Validator 地址)`，因此**“安装 B 时顺手切过去”这条路不存在**，只支持“先卸载 A、再安装 B”，而且是两笔独立交易、不具原子性。

| 步骤 | 操作 | 成功后查询到的 `validator()` | 失败后查询到的 `validator()` |
| --- | --- | --- | --- |
| 0 | 初始态（A 在装） | `A`（A 内部 `_owners[账户] = Owner`） | — |
| 1 | `installModule(1, B, initData)` | revert `ModuleAlreadyInstalled(1, A)` | `A`（未进入 `B.onInstall`） |
| 2 | `uninstallModule(1, A, "")` | 先由 `A.onUninstall` 清掉自身映射，再清 `_installed[1][A]` → `address(0)` | A 的 `onUninstall` revert → 整笔回滚，仍为 `A` |
| 3 | 间隙态 | `address(0)`；此时任何 UserOperation 的 `validateUserOp` **revert `InvalidUserOperation()`**（是 revert，不是 `SIG_VALIDATION_FAILED`，EntryPoint 会整笔失败） | — |
| 4 | `installModule(1, B, initData)` | `B.onInstall` 成功 → `_installed[1][B] = true`、`_validator = B` | `B.onInstall` revert → 整笔回滚，**仍为 `address(0)`**，需 Owner 再调一次修复 |

允许短暂无 Validator，但不会锁死账户：`installModule` / `uninstallModule` / `execute` 走 `onlyOwnerOrSelf` 与 Owner caller 判定，**不经过 Validator**。因此第 4 步必须由 Owner 直接调用完成——若第 2 步是用 UserOperation 提交的，第 4 步就无法再用 UserOperation 提交。当前版本不提供“禁止卸载最后一个 Validator”的限制，因为那会让 Validator 永远无法更换。

### 2.6 赎回语义

`RedemptionState` 枚举固定为 `Active`、`RedemptionPending`、`Redeemable`、`Redeemed`。`redeemAfter` 只在 Pending/Redeemable 有意义；`Redeemed` 后不可回到 Active。`completeRedemption` 采用逻辑旁路：如果当前为已到期的 Pending，函数先在同一交易内记录 Redeemable 事件，再将状态推进为 `Redeemed`；它不调用 RiskControlHook 的 `onUninstall`。赎回四函数只经 `_redemptionAuthorized`（Owner 或账户自身）授权，**不经过 Risk Hook**；`Redeemed` 之后 `_executeWithRisk` 读取账户侧 `isRiskBypassed()` 并完全不调用 Hook，Hook 内部的同判据旁路仅作纵深。旁路只覆盖 Hook 与策略，形状准入（§2.3）仍在账户侧无条件执行。当前实现不提供重新启用保护的接口，避免产生第二套时间锁语义。

### 2.7 事件

```text
AccountInitialized(account, owner, validator, riskHook, policyManager, policyAdmin)
ModuleInstalled(moduleTypeId, module)
RedemptionInitiated(redeemAfter)
RedemptionCancelled()
RedemptionMatured(redeemAfter)
RedemptionCompleted()
ModuleUninstalled(moduleTypeId, module)
```

## 3. `OwnerValidator`（模块类型 1）

职责是验证 Owner 对 UserOperation hash 的签名；账户治理调用若通过 UserOperation 进入，也通过同一签名验证链获得授权。它保存每个账户的 Owner/签名配置（若设计采用共享 Validator，则按账户隔离），不持有资产、不调用目标、不修改 RiskControlHook 或 PolicyManager 规则。

失败条件：`userOp.sender` 不是当前账户、账户没有正确安装该 Validator，或发生无法继续验证的结构性错误。签名有效时 OwnerValidator 返回 `0`；签名不匹配时返回 ERC-4337 `SIG_VALIDATION_FAILED`（`1`），由 EntryPoint v0.7 解释并拒绝 UserOperation；签名长度/编码错误仍可由 Validator 直接 revert。nonce 唯一性由 ERC-4337 EntryPoint 负责；测试必须覆盖无效签名、错误账户和 EntryPoint nonce 重放。Account 将 Validator 返回的 `validationData` 原样返回给 EntryPoint v0.7，不在 Account 层把所有非零值统一解释为失败。

### 3.1 Owner 为合约（多签）时的验证方向

Owner 地址在 `onInstall` 时按 32 字节 ABI 编码写入，本版没有更换 Owner 的接口。验证时按 Owner 是否有代码分两条路径：

| 环节 | 调用者 → 被调用者 | 通过条件 |
| --- | --- | --- |
| 1 | EntryPoint → `GuardedSmartAccount.validateUserOp` | caller 必须是已绑定的 canonical EntryPoint v0.7 |
| 2 | 账户 → `OwnerValidator.validateUserOp` | `userOp.sender == msg.sender`，且 Owner 已初始化 |
| 3a | Validator 本地 `ecrecover`（Owner 为 EOA） | 65 字节、`v ∈ {27,28}`、`s` 不超高半阶，恢复地址等于 Owner |
| 3b | Validator → 多签合约 `IERC1271(owner).isValidSignature(userOpHash, signature)`（Owner 为合约） | 返回 `0x1626ba7e`；返回其他值或调用 revert 均视为无效签名 |

方向必须说清：**是多签 Owner 被问，不是账户被问**。账户自身对外提供的 ERC-1271 查询（`isValidSignature(account, hash, signature)`）是另一条独立能力，方向相反，与 UserOperation 验证无关。多签路径的失败一律降级为 `validationData = 1`（`try/catch` 吞掉 revert），不会让 `handleOps` 因验证阶段抛错而整体回滚。多签合约必须能对任意 32 字节摘要返回 magic value；由于 `userOpHash` 含 `nonce` 和 gas 字段，每一笔 UserOperation 都需要重新签名或预先在链上批准该 hash。

## 4. `RiskControlHook`（模块类型 4）

### 4.1 职责与权限

RiskControlHook 由账户在执行前/后调用。它读取账户赎回状态，将可识别的执行上下文转发给 PolicyManager，并允许有限的账户治理 self-call；它不得：

- 调用账户的资产执行函数；
- 修改 Owner、Validator、模块注册表或赎回状态；
- 作为独立入口转移 Hook 自己或账户资产；
- 安装、卸载或替换任何模块。

### 4.2 关键接口

```solidity
function onInstall(bytes calldata data) external;
function onUninstall(bytes calldata data) external;
function isModuleType(uint256 moduleTypeId) external pure returns (bool);
function preCheck(address msgSender, uint256 value, bytes calldata msgData)
    external returns (bytes memory hookData);
function postCheck(bytes calldata hookData) external;

function policyManagerOf(address account) external view returns (address);
function isInitialized(address account) external view returns (bool);
function isGovernanceCall(address account, bytes calldata callData) external pure returns (bool);
```

当前 `RiskControlHook.onUninstall` 始终以 `require` 字符串 `The protected hook cannot be uninstalled` 失败；账户也在 `uninstallModule` 层拒绝该路径。赎回完成只改变账户状态，不调用 Hook 卸载回调。策略配置由独立 `PolicyManager` 管理，Hook 不持有 PolicyAdmin 权限。

### 4.3 风控规则

**Policy 检查顺序**：调用形状先由**账户侧准入**判定（§2.3，发生在 Hook 之前，`Redeemed` 后仍生效）；Hook 侧顺序为：判断账户是否已进入 `Redeemed` → 过滤治理 self-call → 由 `ExecutionDecoder` 解析上下文 → 按 Denylist → Amount → Frequency 顺序检查目标/资产/收款方、单笔与窗口金额、窗口次数。任一失败立即 revert。denylist 的新增、移除也必须走与 AmountPolicy 相同的延迟配置流程；不存在即时 `setDenylisted` 旁路。

**单笔和计量单位**：ETH 使用 `address(0)` 作为 asset，金额为 wei；ERC-20 使用 token 合约地址作为 asset，金额为 token 最小单位原始整数，不读取 decimals、不做美元换算、不做四舍五入。单笔额度 `maxSingleAmount == 0` 表示该资产禁止外流，而不是无限额度。

**网络费用不计量**：`validateUserOp` 按 ERC-4337 要求向 EntryPoint 支付 `missingAccountFunds`（prefund），该调用发生在 Hook 之前、不经过 RiskControlHook，也不进入三个策略，因此不计入 `spentInWindow` / `txCount`，也不受 denylist 与额度检查约束。所以“单笔/窗口额度”只描述业务转账，不构成费用预算：账户 ETH 不足时 UserOperation 在验证阶段即失败，与额度是否充足无关。

**固定窗口**：AmountPolicy 为每个 `account + asset` 保存 `windowEnd`（当前窗口的到期时刻）和 `spentInWindow`（单位＝资产原始单位之和）；FrequencyPolicy 为每个 `account + asset` 保存独立的 `windowEnd` 和 `txCount`（单位＝该资产的子调用个数）。`windowEnd == 0` 表示尚未开窗：下一笔检查按当次 `windowSeconds` 写入 `windowEnd = block.timestamp + windowSeconds` 并开始累计。当 `block.timestamp >= windowEnd` 时，下一笔交易以同样方式重新开窗并清零对应累计值。不使用滑动窗口，剩余额度不结转到下一个窗口。`windowSeconds` 是“下一个窗口的长度”：修改它不会移动已经确定的当前窗口终点，新长度从下一次开窗起生效。`maxTxCount == 0` 或 `maxWindowAmount == 0` 时，该资产禁止相应外流。

**配置变更语义**：`queueAmountPolicyUpdate` / `queueFrequencyPolicyUpdate` / `queueLimitPolicyUpdate` 与 `executeLimitPolicyUpdate` 只覆盖各自声明段的配置字段（`maxSingleAmount`、`maxWindowAmount`、`maxTxCount`、`windowSeconds`，以及整体入口的 `enabled`），**不修改 `windowEnd`，也不清零 `spentInWindow` / `txCount`**。因此窗口中途调参后：新限额立即作用于仍在进行的窗口，可用额度等于“新上限 − 已用值”；若已用值已超过新上限，当前窗口内该资产的后续支出全部 fail-closed（`WindowAlreadyExceeded` / `WindowCountAlreadyExceeded`），直到窗口滚动。清空当前窗口必须由 PolicyAdmin 显式调用 `resetWindow(account, asset)`，该入口不受 `policyDelay` 约束并发出 `WindowReset(account, asset, resetAt)` 事件；这是唯一的“重开账本”入口，普通限额调整不产生该效果。

**批量**：一批交易对 Hook 只有**一对回调**——`preCheck` 一次、`postCheck` 一次（Redeemed 旁路时 0 次），批内每个子调用不会各自触发一对前后回调。时序分四段，可据此数出回调与检查次数：

1. 账户准入（Hook 之前，不产生 Hook 回调）：`decodeMemory` 校验 mode、单笔编码长度与批量非空（`Execution[]` 长度为 0 时直接 revert `EmptyExecutionBatch`），`requireAdmissible` 逐元素校验形状；任一元素形状非法即整批 revert，不进入 Hook。
2. `preCheck` 内：先按赎回状态判断是否旁路，再过滤治理 self-call，把剩余子调用**一次性**交给 `PolicyManager.checkBatch`。
3. `checkBatch` 内：对每个参与计量的子调用依次执行 Denylist → Amount → Frequency 三次策略检查。因此策略检查次数 = 3 × 参与计量子调用数；若整批都是治理 self-call，则 `policyCount == 0`，整批 0 次策略检查、0 次计量。检查在**所有目标调用之前**完成，不是边执行边检查。
4. 账户随后按 `Execution[]` 顺序执行目标调用，全部成功后调用 `postCheck` 一次；`postCheck` 只重算 `contextHash` 并校验 `account == msg.sender`，不做策略检查、不改计数。

计量口径分三份：单笔上限按每个资产子调用单独比较；窗口金额按资产原始单位累加已通过子调用的金额；窗口次数按该资产子调用个数累加（每个子调用 +1）。这里没有“汇总总额”式的聚合阶段——每笔子调用按“单笔上限 + 当前窗口累加”逐笔判定。交易具有原子性：任一子调用或后续检查失败，整个账户执行 revert，之前的计数更新随交易回滚。批量仍是 fail-on-error。

**不支持**：`transferFrom`、approve 后再由未知合约拉取、ERC-777/带回调 token、fee-on-transfer 语义、rebasing token、NFT、DEX/Bridge/Router、任意外部 calldata、delegatecall、staticcall、try-mode 和未知 selector。其中 `transferFrom`、`approve`、NFT、任意协议调用与未知 selector 属于**形状不支持**，由 §2.3 账户准入在 Hook 之前拒绝，赎回前后一致；ERC-777 回调、fee-on-transfer、rebasing 属于**语义不支持**，形状合法因此会被执行，只是项目不保证其记账口径。

**“不支持”不等于“运行时拒绝”**：两条边界必须分开描述。返回值形状不合规（无返回、非 32 字节、返回 `false`）由账户在运行时强制 revert（`AccountExecutionGuard.CallFailed`），并有对应测试；而 fee-on-transfer、rebasing、返回 `true` 但未实际转移资产的 token 在运行时**不可判定**——账户只检查 `transfer` 的返回形状，并按调用参数中的名义 `amount` 记账，不保证收款人实收等于名义值。这类资产只能通过部署清单与支持矩阵排除，不得在文档或测试报告中表述为“已被拒绝”。带回调但表现正常的 token 同样不会被拒绝，只是其回调无法重新取得账户执行权限。

### 4.4 自定义错误

当前源码采用混合错误风格：通用错误集中在 `CommonErrors`，账户、Hook、PolicyManager、策略和 `ExecutionDecoder` 还分别声明本地 Custom Error；部分配置延迟、模块保护和赎回状态条件仍使用就地 `require + 英文字符串`。以下是当前源码中与本规约最相关的代表性错误，而不是完整 ABI 清单：

```text
CommonErrors.AlreadyInitialized(address account)
CommonErrors.InvalidInitializationData()
CommonErrors.NotInitialized(address account)
CommonErrors.Unauthorized(address caller)
PolicyManager.OnlyPolicyAdmin()
AmountLimitPolicy.OnlyPolicyManager()
DenylistPolicy.BlacklistedTarget(address target)
DenylistPolicy.BlacklistedRecipient(address recipient)
DenylistPolicy.BlacklistedAsset(address asset)
ExecutionDecoder.UnsupportedExecutionMode(bytes32 mode)
ExecutionDecoder.UnsupportedCallShape(bytes4 selector)
AmountLimitPolicy.PolicyMissing(address asset)
AmountLimitPolicy.SingleLimitExceeded(address asset, uint256 amount, uint256 limit)
AmountLimitPolicy.WindowAmountExceeded(address asset, uint256 nextAmount, uint256 limit)
AmountLimitPolicy.WindowAlreadyExceeded(address asset, uint256 spent, uint256 limit)
FrequencyLimitPolicy.WindowCountExceeded(address asset, uint256 nextCount, uint256 limit)
FrequencyLimitPolicy.WindowCountAlreadyExceeded(address asset, uint256 count, uint256 limit)
PolicyManager.InvalidHookContext()
PolicyManager.PolicyUpdatePending()
```

`Blacklisted*` 是为保持既有 ABI 兼容而保留的错误名称；新代码中的策略模块统一称为 `DenylistPolicy`。账户绑定、策略延迟/待生效状态、受保护 Hook 安装/卸载和赎回状态机等特殊条件使用就地 `require + 英文字符串`，例如 `Policy update delay has not elapsed`、`The protected hook cannot be uninstalled` 和 `Redemption timelock has not matured`。

## 5. `PolicyManager` 与独立策略模块

`PolicyManager` 是固定组合的策略编排组件，保存每个账户的 PolicyAdmin、policy delay、初始化标记和 pending 配置；它不在账户配置中单独保存 Hook 地址，`hookOf(account)` 对已注册账户返回构造时固定的 `trustedHook`。它只接受该共享 Hook 进行策略检查，只接受对应 PolicyAdmin 排队/执行/取消配置。构造时部署并固定 `DenylistPolicy`、`AmountLimitPolicy` 和 `FrequencyLimitPolicy`，不提供运行时替换策略实现的入口。

账户注册是一次性绑定流程，当前不提供 `unregisterAccount`。Hook 不能通过 ERC-7579 卸载路径移除；账户完成赎回后采用 Risk Hook 的逻辑旁路，不删除 PolicyManager 或策略合约中的账户策略状态。

```solidity
function registerAccount(address account, address policyAdmin, uint64 policyDelay) external;
function checkBatch(
    address account,
    address caller,
    uint256 value,
    bytes32 mode,
    Execution[] calldata executions
) external;
function queueAmountPolicyUpdate(address account, address asset, AmountInput calldata input) external;
function queueFrequencyPolicyUpdate(address account, address asset, FrequencyInput calldata input) external;
function queueLimitPolicyUpdate(
    address account,
    address asset,
    bool enabled,
    AmountInput calldata amount,
    FrequencyInput calldata frequency
) external;
function executeLimitPolicyUpdate(address account, address asset) external;
function cancelLimitPolicyUpdate(address account, address asset) external;
function resetWindow(address account, address asset) external;
function queueDenylistPolicyUpdate(address account, address target, bool denied) external;
function executeDenylistPolicyUpdate(address account, address target) external;
function cancelDenylistPolicyUpdate(address account, address target) external;
```

策略模块边界：

- `DenylistPolicy` 只维护账户/目标 denylist，并检查 target、asset 和 recipient。
- `AmountLimitPolicy` 只维护 raw-unit 单笔与窗口金额，并在每个执行上下文中原子更新窗口金额。
- `FrequencyLimitPolicy` 只维护 raw-unit 固定窗口次数，并在每个执行上下文中原子更新次数。
- 三个策略均只接受 PolicyManager 调用；Hook 不持有策略地址，只能作为该链路的起点，PolicyManager 的批量检查按 Denylist → Amount → Frequency 顺序执行，任一失败使整笔交易回滚。

注册后的策略初值：

| 字段 | 注册后初值 | 含义 |
| --- | --- | --- |
| `enabled`（金额、频率各一份） | `false` | 未启用的资产在检查阶段直接 `PolicyMissing` 失败，不是“额度为 0” |
| `maxSingleAmount`、`maxWindowAmount`、`maxTxCount` | `0` | 未配置 |
| `windowSeconds`、`windowEnd`、`spentInWindow`、`txCount` | `0` | 未开窗 |

原生 ETH 转账的资产键是 `address(0)`。因此开户后 Owner 的第一笔转账默认被拒绝。放行只有一条路径：`queueLimitPolicyUpdate`——它是唯一能写 `enabled` 的入口，且同一个 `enabled` 值同时作用于金额与频率两条策略，不存在只启用其中一段的配置；用它一次性提交金额段、频率段并设 `enabled = true`，等待 `policyDelay` 后 `execute` 才生效。只调用 `queueAmountPolicyUpdate` 或 `queueFrequencyPolicyUpdate` 不改变 `enabled`，转账仍然失败。额度字段写成 0 表示“已启用但不允许任何支出”。

## 6. `AmountPolicy` 数据结构

```text
enabled             bool
maxSingleAmount     uint128
maxWindowAmount     uint128
windowSeconds       uint32   // 下一个窗口的长度
windowEnd           uint64   // 当前窗口到期时刻；0 表示尚未开窗
spentInWindow       uint128  // 当前窗口已用金额
```

`FrequencyPolicy` 同构：`enabled`、`maxTxCount`、`windowSeconds`、`windowEnd`、`txCount`。窗口状态（`windowEnd` 与累计值）只由开窗和 `resetWindow` 改写，配置接口不触碰。

配置接口使用不包含运行时计数、且按策略段拆分的输入结构：

```text
AmountInput {
  maxSingleAmount     uint128
  maxWindowAmount     uint128
  windowSeconds       uint32
}

FrequencyInput {
  maxTxCount          uint32
  windowSeconds       uint32
}
```

实现必须对窄整数转换做显式范围检查；溢出和零 `windowSeconds` 必须失败。`address(0)` 是 ETH 资产标识，非零地址按 ERC-20 token 地址解释；当前源码不验证 token 地址是否有代码，具体外部调用失败仍由目标合约决定。`maxSingleAmount`、`maxWindowAmount` 或 `maxTxCount` 为零时，策略可以配置但相应资产外流会被拒绝；这与“零额度表示禁止”一致。

两个输入结构都不含 `enabled`：金额段与频率段各自只能写入自己的配置字段，`setAmountPolicy` / `setFrequencyPolicy` 不触碰任何一条策略的启用开关，额度调整因此在类型层面不可能连带改变开关。

**入口与写入段**：`queueAmountPolicyUpdate` 只声明金额段，`queueFrequencyPolicyUpdate` 只声明频率段，`queueLimitPolicyUpdate` 是唯一的“金额段 + 频率段 + 启用开关”整体入口（部署初始化和需要整体暂停资产时使用）。排队时把声明写入 pending 的 `writeAmount` / `writeFrequency` / `writeEnabled` 标记，`executeLimitPolicyUpdate` 只对已声明的段调用对应 setter，未声明的段完全不被读取或改写。

**启用开关语义**：`enabled == false` 不是“跳过该条限制”，而是该资产的转账在检查阶段直接失败（三条策略是 AND 关系，`checkBatch` 无条件调用三条）。`enabled` 只能通过 `queueLimitPolicyUpdate` 这一整体入口改写，金额或频率专用入口不提供该参数，避免“只想改额度却把开关一并写掉”。

**待生效配置唯一性**：同一 `account + asset` 只有一个 pending 槽位。已有待生效配置时，三个 queue 入口都 revert `PolicyUpdatePending`，必须显式 `cancelLimitPolicyUpdate` 后才能重新排队；不接受第二次排队静默替换已经公开可见、可能已被审核的配置。需要清空窗口时使用独立的 `resetWindow`，不要依赖配置更新产生副作用。

**名单队列同构规则**：`queueDenylistPolicyUpdate` 遵循同一条唯一性规则——同一 `account + target` 同时只有一条待生效名单更新，已有待生效项时再排队 revert `PolicyUpdatePending`，必须先 `cancelDenylistPolicyUpdate` 才能重新排队。这样限额队列与名单队列给出同一套运维语义：**想改已排队的内容，先撤销再重新排队**，撤销后 `effectiveAt` 从新提交时刻重新计算。

## 7. 接口级安全约束

1. 所有外部状态改变函数必须有显式 caller 检查，或在规约中明确标注为 permissionless（当前仅 `matureRedemption` 属于公开成熟记录入口），不依赖“只有前端会调用”。
2. Hook 的 `preCheck` 不得在调用账户前执行危险状态变更或可重入外部调用。
3. 目标调用只在账户准入（mode、编码、调用形状）通过、且在非旁路时 Hook `preCheck` 完成后发生。
4. “成功”结论以本文件和 `08-test-plan.md` 的实际运行记录为准；本文件与当前源码保持同步。

## 8. 逻辑组件到源码映射

| 逻辑组件 | 当前实现 | 关键接口/函数 | 当前状态 |
|---|---|---|---|
| GuardedSmartAccount | `account/GuardedSmartAccount.sol` | `validateUserOp`、`execute`、`executeUserOp`、`executeFromExecutor` | 已实现；非 Fork 回归通过 |
| GuardedAccountFactory | `account/GuardedAccountFactory.sol` | `createAccount`、`getAddress` | 已实现；非 Fork 回归通过，网络部署另行验证 |
| AccountExecutionGuard | `account/AccountExecutionGuard.sol` | `_executeWithRisk`、strict ERC-20 return check | 已集成到账户 |
| PolicyManager | `policies/PolicyManager.sol` | `registerAccount`、`checkBatch`、policy/denylist lifecycle | 已实现；非 Fork 回归通过 |
| DenylistPolicy | `policies/DenylistPolicy.sol` | `setDenylisted`、`check` | 独立部署并只接受 PolicyManager |
| AmountLimitPolicy | `policies/AmountLimitPolicy.sol` | `setAmountPolicy`、`setAmountEnabled`、`resetWindow`、`amountPolicy`、`check` | 独立部署并维护金额窗口 |
| FrequencyLimitPolicy | `policies/FrequencyLimitPolicy.sol` | `setFrequencyPolicy`、`setFrequencyEnabled`、`resetWindow`、`frequencyPolicy`、`check` | 独立部署并维护次数窗口 |
| RedemptionManager/Timelock | `redemption/RedemptionManager.sol` + `RedemptionTimelock.sol` | `initiate/cancel/mature/completeRedemption` | Account 内部继承 |
| ModuleLifecycleGuard | `governance/ModuleLifecycleGuard.sol` | `installModule`、`uninstallModule` 的内部约束 | Account 实际继承并调用 |
| Storage ownership | 各业务合约自身 | 普通 Solidity struct/mapping；共享模块以 account 为 key | 已实现并通过 storage isolation 行为测试 |

## 9. 失败回滚与跨模块调用

Factory 初始化先写账户状态，再调用 Validator/Hook `onInstall`；Hook 注册 PolicyManager，PolicyManager 再调用三个策略的账户安装回调；任何回调失败都会回滚初始化状态。执行路径先调用 Hook，再由 PolicyManager 按策略顺序检查和更新状态，最后调用目标；目标失败或 `postCheck` 失败时，三个策略的更新随整个交易回滚。PolicyAdmin 的 pending 配置与当前生效配置分离，早于 `effectiveAt` 执行会 revert，旧配置保持有效。

`RiskControlHook.postCheck` 解码 `account`、原始调用者、`value`、`mode` 和执行数据，并重新计算后比较 `contextHash`；同时确认 `account == msg.sender`。它不做外部调用，也不修改计数。不同账户通过 Account、Hook、PolicyManager 和三个策略的账户级 mapping 隔离；不能把一个账户的策略、Owner 或窗口计数解释为另一个账户的状态。

`ExecutionDecoder.contextFor` 将传入的 `value` 写入 `RiskContext.value`；实际调用链由 Account/Hook 传入的是外层账户调用的 `msg.value`，而目标子调用的 ETH 数量存放在 `Execution.value` 并用于目标调用。当前三个策略使用 `context.amount` 进行资产计量，`RiskContext.value` 不表示单个目标子调用金额。
