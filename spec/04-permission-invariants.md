# 权限约束与全局不变量

## 1. 适用范围

本文把项目的关键安全性质写成可测试不变量。每项均给出适用条件、信任假设、潜在违反路径、验证方式、测试编号和当前验证记录；结论以实际运行结果为准。

## 2. 权限模型

| 主体 | 可做 | 不可做 |
| --- | --- | --- |
| Owner | 签名普通 UserOperation；发起/取消/完成赎回；按账户治理规则管理普通模块 | 在赎回完成前直接卸载/替换 RiskControlHook；通过自调用绕过保护 |
| OwnerValidator | 校验 Owner 签名 | 转移资产、修改规则、改变赎回状态；账户同一时刻只能有一个 Validator 处于生效状态 |
| PolicyAdmin | 排队、执行、取消延迟后的 PolicyManager 规则 | 资产执行、Owner/Validator/模块治理、赎回；当前不能轮换自身地址 |
| RiskControlHook | 解析执行上下文；读账户赎回状态；调用 PolicyManager | 资产转移、Owner 管理、安装/卸载模块、直接改账户状态 |
| Executor | 仅在明确安装并授权时触发受支持执行 | 在未安装/未授权时执行；触发治理；绕过 Hook |
| EntryPoint | 仅由项目锁定的 canonical v0.7 EntryPoint 调用标准验证/执行入口 | 改写账户内部风控语义；非 canonical 地址不能被绑定 |
| 任意地址 | 可调用公开查询；可在到期后触发无资产的成熟记录 | 在非 Owner 授权下改变账户安全状态 |

## 3. 不变量清单

| 编号 | 精确表述 | 适用条件 | 信任假设 | 潜在违反路径 | 验证方式 | 测试用例 |
| --- | --- | --- | --- | --- | --- | --- |
| INV-01 | 任意受支持资产转出必须先通过与账户绑定的 RiskControlHook；未知或未接入的入口必须失败 | Account 未处于 Redeemed | 账户实现没有隐藏执行入口 | `executeUserOp` 或 Executor 绕过内部 `_executeWithRisk` | 入口覆盖、调用追踪、负向测试 | T-01,T-02,T-05 |
| INV-02 | denylist 目标、资产或收款人的调用在目标调用发生前 revert | Active/Pending/Redeemable | denylist 读取未被篡改 | 只检查 token 而不检查收款人；批量漏项 | 单元 + batch fuzz | T-06a,T-06b,T-06c,T-09 |
| INV-03 | 限额计量按资产原始单位分三种口径，都不能因 batch 拆分绕过：① `maxSingleAmount` 对**每个资产子调用**单独比较；② `maxWindowAmount` 累加当前窗口内该资产**已通过子调用的金额**；③ `maxTxCount` 按该资产**子调用个数**累加（每个子调用 +1）。同一批对同一资产转 2 与 3：两笔各自与单笔上限比较，`spentInWindow += 5`、`txCount += 2`；拆成 2+3 不能绕过窗口金额，只多耗一次次数配额 | 当前 policy enabled | 时间戳单调且 EVM 算术检查正确 | 整数溢出、不同 decimals、batch 只检查总额或只检查单项、把次数按金额单位累加 | 边界/fuzz/invariant | T-07,T-08,T-09 |
| INV-04 | RiskControlHook 与三个策略不具备转移账户资产、修改 Owner、安装或卸载模块的权限 | 所有状态 | 账户没有给模块隐式 self-call 权限 | Hook/Policy 通过回调或账户自调用提升权限 | 权限矩阵、恶意模块、代码审查 | T-17,T-18 |
| INV-05 | `uninstallModule(TYPE_HOOK, riskHook)` 在 Redeemed 前后均不能通过普通卸载成功 | Hook 已安装 | 账户模块注册表按项目语义执行 | Owner batch/self-call/Executor 调用卸载 | 正常/攻击路径测试 | T-10,T-11,T-12 |
| INV-06 | 未安装或未授权 Executor 不能调用 `executeFromExecutor` 转移资产；已安装 Executor 也不能执行账户 self-call，且 Redeemed 后完全失效；账户不支持 Fallback 模块类型 | 所有状态 | account 的 Executor 入口检查未被升级替换，未知 selector 不进入 Fallback 路由 | 伪造 caller、fallback selector、self-call、Redeemed 后转账 | 角色测试、批量测试和 fuzz sender | T-12,T-16 |
| INV-07 | 账户治理路径不能把“普通模块操作”变成绕过赎回规则的资产操作；Executor 不得进入账户 self-call | Active/Pending/Redeemable | OwnerValidator 正确识别签名，Executor 入口拒绝账户目标 | self-call 嵌套 `install/uninstall` 或配置执行 | 递归调用、batch 和 selector 测试 | T-11,T-12 |
| INV-08 | 赎回状态只允许 `Active → Pending → Redeemable → Redeemed`，或 Pending 取消回 Active；Redeemed 不可回退 | 所有时间点 | `block.timestamp` 语义正确 | 重复 initiate、提前 complete、重复 cancel、时间边界 | 状态机模型测试 | T-13,T-14,T-15 |
| INV-09 | `RedemptionPending` 和 `Redeemable` 期间 RiskControlHook 仍然执行；只有 `Redeemed` 可旁路 | 赎回流程中 | Hook 能可靠读取 account state | 把 Pending 误当旁路、完成函数无 Owner 校验 | 时序 + 事件测试 | T-13,T-14 |
| INV-10 | PolicyAdmin 更新在 `effectiveAt` 前不能改变生效策略；旧策略持续生效 | PolicyManager 账户已注册 | PolicyAdmin 身份和 delay 存储正确 | 直接写 pending 为 active、时间溢出、配置越权 | 配置状态测试 | T-19 |
| INV-11 | Hook、Validator 和普通 Executor 之间不存在隐含的权限提升链 | 模块已安装 | 模块回调没有被错误授权 | `onInstall` 回调重入、module type 混用 | 恶意模块集成测试 | T-17,T-18 |
| INV-12 | 不支持的 execution mode、delegatecall、staticcall、try-mode、未知 selector fail-closed | Active/Pending/Redeemable | mode 解码和 calldata 长度检查正确 | 只检查高位字节、空 calldata、短 ABI | 负向单元 + fuzz | T-03,T-04 |
| INV-13 | 目标调用失败时，计数/窗口状态不能留下本次失败交易的持久化增量 | 当前 fail-on-error 执行语义 | EVM revert 回滚语义有效 | `try` batch、外部回调捕获错误后继续 | 恶意目标和状态前后比较 | T-20 |
| INV-14 | 账户、Hook、PolicyManager、策略和 Validator 状态只能由各自拥有者通过指定接口修改；普通 Solidity storage 按合约边界、共享模块按 account key 隔离 | 所有状态 | 状态归属、权限和账户 mapping 一致 | 错误 account key、跨账户读写、代理误用 | storage isolation 行为测试 + 构建产物检查 | T-24 |
| INV-15 | Owner 私钥失陷时，攻击者可以按设计发起赎回，但不能在等待期内即时旁路 | Owner key compromised model | 时间锁 delay 非零且完成函数有时间检查 | `initiate` 直接设置 Redeemed、时间戳边界错误 | 攻击者模型测试 | T-15,T-22c |
| INV-16 | Account 和 Factory 只能绑定项目锁定的 canonical ERC-4337 v0.7 EntryPoint，且该地址必须存在合约代码 | 构造和部署 | canonical 地址常量、代码存在性和部署配置一致 | 传入零地址、EOA、普通合约或其他 EntryPoint | 构造器负向测试、部署/Fork 配置校验 | T-27 |
| INV-17 | 网络费用（prefund 与 Gas）支付不进入任何风控计量：不计入金额/次数窗口，也不受 denylist 与额度检查约束；额度充足不等于能支付 Gas | 所有状态，`validateUserOp` 阶段 | EntryPoint v0.7 的 prefund 规则与账户 ETH 余额由外部决定 | 把“窗口还有额度”误当作“可支付 Gas”；用费用路径绕过资产策略 | 代码路径核对 + UserOperation 预付款用例 | T-02 |
| INV-18 | 账户任一时刻至多有一个有效 Validator：已有 Validator 时安装第二个必须 revert；切换只能“先卸载旧的、再安装新的”，两步不具原子性。无 Validator 期间所有 UserOperation 验证都必须失败，而 Owner 直接调用治理与执行入口必须仍然可用（不得锁死账户） | 模块治理与 `validateUserOp` | Validator 槽位状态与安装表一致；Owner 私钥可用 | 一步替换 Validator；间隙期 UserOperation 被静默放行；间隙期账户无法由 Owner 修复 | 模块生命周期测试 + 间隙态 `validateUserOp` 负向测试 | T-34 |

| INV-19 | 调用形状准入不依赖 Hook：`target != address(0)`、空 calldata 只允许携带 ETH、非空 calldata 只允许严格 68 字节的 `transfer(address,uint256)`、ERC-20 子调用 `value == 0`、金额非零、非治理 self-call 拒绝。该准入在账户侧无条件执行，`Active` 与 `Redeemed` 下结论一致 | 所有执行入口、所有赎回状态 | `ExecutionDecoder.requireAdmissible` 被执行路径无条件调用，且判据与 Hook 共用同一份实现 | 把准入留在 `contextFor`（只在 Hook 路径可达）、旁路后放开任意 calldata、治理 self-call 被误拦 | 准入门户单元测试 + 赎回后负向测试 + 治理放行测试 | T-38a–T-38h |

## 3.1 赎回安全性与活性边界

当前赎回状态机的安全性成立于以下明确不变量：四个状态为 `Active`、`RedemptionPending`、`Redeemable`、`Redeemed`；合法状态边为五条——`Active → RedemptionPending`、`RedemptionPending → Active`、`RedemptionPending → Redeemable`、`Redeemable → Redeemed`，以及到期时由 `completeRedemption()` 内部成熟后执行的 `RedemptionPending → Redeemed`。成熟前不能完成，`Redeemed` 不可回退。

`redemptionState()` 和 `riskState()` 是有意分离的两个视图：前者可以在时间到达后动态显示 `Redeemable`，后者只返回已落盘状态；Risk Hook 只在已落盘的 `Redeemed` 状态旁路。因此到期时间到达不会自动让资产执行跳过策略检查。

旁路的范围仅限 Hook 与三条策略：调用形状准入（INV-19）在账户侧无条件执行，因此 `Redeemed` 之后账户能力仍被限制在“直接 ETH 转账与 ERC-20 `transfer`，外加白名单内的治理 self-call”，不会因为赎回获得 `approve`、`transferFrom`、NFT 或任意协议调用能力。

活性结论需要限定范围：`matureRedemption()` 无权限限制，任何地址都可以在到期后推动成熟记录；但最终 `completeRedemption()` 仍要求 Owner 或账户自身调用。Owner 不可用时，当前系统没有独立恢复主体。这是当前权限设计的治理约束，不应表述为完整赎回流程完全 permissionless。

PolicyAdmin 同样是一次绑定、不可轮换的治理地址。它不能直接执行账户资产或改变 Owner，但丢失会使策略配置停止，错误配置可能造成拒绝服务。该限制已写入部署清单和运行文档；部署时使用可恢复的治理地址以降低运维风险。

## 4. 源码执行矩阵

下表把抽象不变量落到当前源码的实际检查点。它描述“应验证什么”，不代表测试已经通过。

| 不变量 | 实际强制点 | 主要入口 | 失败信号/状态 | 直接验证 |
| --- | --- | --- | --- | --- |
| INV-01 | `GuardedSmartAccount._executeWithRisk`：非 Redeemed 状态下统一调用绑定 `riskHook` 的 `preCheck`/`postCheck`；`isRiskBypassed()` 成立时完全不调用 Hook | `executeUserOp`、`execute`、`executeFromExecutor` | `NotInitialized`、`Unauthorized`、Hook 错误 | T-01,T-02,T-05,T-31 |
| INV-02/03 | `RiskControlHook._checkPolicies`、`PolicyManager.checkBatch` 和三个策略 `check` | single/batch execution | denylist、资产未配置、金额/次数超限 | T-06a–T-06c,T-07–T-09 |
| INV-04/05 | `ModuleLifecycleGuard`、Account caller 检查、受保护 Hook 地址检查、`RiskControlHook.onUninstall` 永久失败 | `installModule`、`uninstallModule` | `Unauthorized`、`The protected hook cannot be uninstalled` | T-10,T-11,T-17 |
| INV-06 | Account `installed[MODULE_TYPE_EXECUTOR][msg.sender]`、非 Redeemed 状态和 `target != address(this)` 检查 | `executeFromExecutor` | `UnsupportedExecutor`、Executor 状态/账户目标错误 | T-12,T-16 |
| INV-07 | Hook 仅放行有限治理 selector；Executor 入口额外拒绝所有账户 self-call | self-call execution | `ExecutorCannotCallAccount` | T-11,T-12 |
| INV-08/09 | Account redemption state machine；账户侧 `isRiskBypassed()`（`redemptionState == Redeemed`）决定是否调用 Hook，Redeemed 后旁路；Hook 内部保留同判据作为纵深 | `initiate/cancel/mature/completeRedemption`、执行入口 | 赎回状态和时间锁 `require` 字符串 | T-13–T-15,T-31 |
| INV-10 | PolicyManager 的 `policyAdmin`、pending config、`effectiveAt`；限额配置更新只改本次声明的策略段（金额段 / 频率段 / 启用开关），窗口状态（`windowEnd`、`spentInWindow`、`txCount`）只能由开窗和显式 `resetWindow` 改写；同一 `(account, asset)` 的限额待生效配置与同一 `(account, target)` 的名单待生效配置都不能被第二次排队覆盖 | `queueAmountPolicyUpdate` / `queueFrequencyPolicyUpdate` / `queueLimitPolicyUpdate` / `executeLimitPolicyUpdate` / `cancelLimitPolicyUpdate`、`resetWindow`、`queueDenylistPolicyUpdate` / `executeDenylistPolicyUpdate` / `cancelDenylistPolicyUpdate` | `OnlyPolicyAdmin`、`PolicyUpdatePending`、策略延迟/待生效状态 `require` 字符串；`WindowAlreadyExceeded` / `WindowCountAlreadyExceeded` | T-19,T-28,T-29,T-30,T-32 |
| INV-11 | Validator/Hook 的 `onInstall` 回调只由 Account 初始化/治理路径触发 | `initialize`、module lifecycle | 回调 revert 时整笔交易回滚 | T-17,T-18 |
| INV-12 | `ExecutionDecoder.isSupported`、`decodeMemory` 的编码长度与批量非空检查；形状判定由账户侧 `requireAdmissible` 与 Hook 路径共用的 `requireSupportedShape` 实现 | all execution modes | `UnsupportedExecutionMode`、`UnsupportedCallShape`、`EmptyExecutionBatch` | T-03,T-04,T-09,T-38a–T-38h |
| INV-19 | `AccountExecutionGuard._executeWithRisk` 在 `preCheck` 之前无条件调用 `ExecutionDecoder.requireAdmissible`；`_isRiskBypassed()` 只影响 Hook 调用，不影响该步 | `execute`、`executeUserOp`、`executeFromExecutor` | `InvalidTarget`、`UnsupportedCallShape`、`ZeroAmount` | T-38a–T-38h |
| INV-13 | EVM 原子回滚覆盖 Hook 计数、目标 call 和 `postCheck` | single/batch target revert | 交易 revert，计数保持原值 | T-20 |
| INV-14 | Account、Hook、PolicyManager、三个策略和 Validator 通过各自普通 Solidity storage 保存状态；共享模块以 account 一级 key 隔离 | 多合约部署 | 跨账户读取/写入不一致 | T-24 |
| INV-15 | `redemptionDelay > 0`、`block.timestamp >= redeemAfter`、Owner-only complete | redemption state machine | 等待期内无法进入 `Redeemed` | T-15,T-22c |
| INV-16 | `EntryPointConfig.requireCanonicalV07` 同时约束 canonical 地址和链上代码 | Account/Factory constructor、DeploymentConfig、ForkFixture | `InvalidEntryPoint` 或部署配置错误 | T-27 |
| INV-17 | `GuardedSmartAccount.validateUserOp` 在进入 `_executeWithRisk` 之前向 EntryPoint 支付 `missingAccountFunds`，该 `call` 不调用 Hook、不经过策略 | `validateUserOp` → EntryPoint | `PrefundPaymentFailed`；余额不足时 EntryPoint 侧验证失败 | T-02 |
| INV-18 | `ModuleLifecycleGuard._validateInstall` 在 `_currentValidator() != 0` 时 revert `ModuleAlreadyInstalled(1, 当前地址)`；`uninstallModule` 在移除当前 Validator 后置 `_validator = address(0)`；`validateUserOp` 在 `_validator == address(0)` 时 revert `InvalidUserOperation()`；治理入口走 `onlyOwnerOrSelf`，不依赖 Validator | `installModule`、`uninstallModule`、`validateUserOp` | `ModuleAlreadyInstalled`、`InvalidUserOperation` | T-34 |

当前实现的边界也必须写入测试预期：`installModule` 支持 Validator(1)、Executor(2) 和受保护 Hook(4)，明确拒绝 Fallback(3)，且 Hook 不能替换或卸载；Factory、PolicyManager 和三个策略是独立部署合约，RedemptionManager/Timelock 与 ModuleLifecycleGuard 是 Account 继承的内部组件，整个系统仍不可升级。

## 5. 验证优先级

P0：INV-01、04、05、08、09、12、16；P1：INV-02、03、06、07、10、13、17、18；P2：INV-11、14、15。任何 P0 失败都不得宣称当前工程达到安全交付门槛。

## 6. 当前验证状态与解释边界

当前仓库已完成 `forge build` 和 `forge fmt --check`；非 Fork 回归为 176 passed、0 failed、0 skipped（43 个 suite）。Fork 套件已在本机以 Mainnet 区块 26630584 重跑并通过（需注入 RPC）。测试覆盖本项目定义的 INV-01–INV-19 核心路径；结论适用于本项目枚举的账户、入口和资产语义。

这些不变量只覆盖本项目枚举的账户、入口和资产语义，不覆盖任意 ERC-20、任意模块、任意代理、链下服务或 Owner 私钥安全；这些内容属于产品信任边界。
