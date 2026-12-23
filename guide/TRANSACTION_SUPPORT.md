# 交易支持矩阵

本文只根据当前 `src/`、`test/` 和 `script/` 的实际行为描述能力，不根据 ERC-7579 标准本身推断未实现的功能。

## 1. 判定规则

账户的 canonical execution decoder 只接受两类资产执行：

1. `abi.encodePacked(target, value, bytes(""))` 形式的 ETH 转账；
2. `target` 为 Token、`value == 0`、calldata 恰好为 `transfer(address,uint256)` ABI 编码且金额非零的 ERC-20 转账。

Batch 使用 `Execution[]` ABI 编码，每个元素都必须满足相同规则。**批内至少要有 1 个元素**：编码正确的空数组（`Execution[]` 长度为 0）不是“什么都不做的成功交易”，而是直接 revert `EmptyExecutionBatch`，不执行任何转账、不消耗额度或次数。执行采用 fail-on-error 语义：任一目标失败，整笔交易回滚，不提供 try-mode 或部分成功。

这两条规则由**账户侧准入**（`ExecutionDecoder.requireAdmissible`）在调用 Risk Hook 之前强制执行，与风控是否生效无关。赎回（`Redeemed`）只跳过 Hook 与三条策略，不放宽这些形状规则，因此本文件下半部分标注“明确拒绝 / 暂不支持”的调用，在赎回之后结论不变。

## 2. 支持矩阵

| 交易类型 | Account 支持 | Hook 覆盖 | Policy 能识别 | 安全处理方式 | 测试证据 | 当前状态 |
| --- | --- | --- | --- | --- | --- | --- |
| ETH 原生转账 | 支持非零目标、空 calldata、正 value | 是 | `NativeTransfer` | denylist、金额和频次检查后执行 | `test/unit/account/GuardedSmartAccount.t.sol`、`test/fuzz/RiskPolicyFuzz.t.sol` | 已支持且已验证 |
| ERC-20 `transfer` | 只支持严格 68-byte ABI 形状和严格 `bool true` 返回 | 是 | `ERC20Transfer` | Token 地址作为 asset，recipient 和 amount 进入策略 | `test/unit/account/AccountExecutionGuard.t.sol`、`test/integration/PolicyEngineIntegration.t.sol` | 已支持且已验证 |
| ERC-20 返回值不合规（无返回、非 32 字节、返回 `false`） | 运行时 revert | 是（策略已通过后失败） | `ERC20Transfer` | `AccountExecutionGuard.CallFailed`，整笔交易回滚，计数不落账 | `test_RevertWhen_ERC20ReturnsNoData`、`test_RevertWhen_ERC20ReturnsMalformedData`、`test_TokenReturnValueIsStrict` | 明确拒绝且已验证 |
| ERC-20 语义异常（fee-on-transfer、rebasing、返回 `true` 但未转移） | 形状合规即被接受，运行时**无法识别** | 是 | `ERC20Transfer`，按名义 `amount` 记账 | 不设运行时拒绝；由部署清单与支持矩阵排除，不保证收款人实收等于名义值 | 无链上断言（现有用例只覆盖返回值形状） | 未纳入支持矩阵，不得表述为「已拒绝」 |
| 未配置 ERC-20（Active / RedemptionPending / Redeemable） | 解码与返回值形状合规即可进入策略检查 | 是 | asset 未启用 | 金额策略 `PolicyMissing(asset)` 拒绝，目标未被调用，计数不落账 | `test/unit/policies/AmountLimitPolicy.t.sol`、`test/integration/RedemptionGovernanceIntegration.t.sol` | 明确拒绝（fail-closed） |
| 未配置 ERC-20（Redeemed 后） | 同上 | 否：账户完全不调用 Hook | 不参与 | 转账成功；此阶段只剩 mode 白名单、单笔编码长度、调用形状准入与返回值形状四项约束，不得表述为仍受风控保护，也不得表述为可执行任意调用 | `test_UnconfiguredAssetIsRejectedWhileActiveAndAllowedAfterRedemption`、`test_RedeemedAllowsStandardTransfers` | 允许，T-36 |
| ERC-20 `approve` | 不支持；赎回后同样不支持 | 否（形状已在账户侧被拒，Hook 不参与） | 否 | 非 `transfer` selector 被账户侧准入以 `UnsupportedCallShape` 拒绝，`Redeemed` 后结论不变 | `test/unit/libraries/ExecutionDecoder.t.sol`、`test/unit/account/ShapeAdmission.t.sol` | 明确拒绝，T-38a |
| ERC-20 `transferFrom` | 不支持；赎回后同样不支持 | 否（形状已在账户侧被拒） | 否 | 任意非 `transfer` Token calldata 被账户侧准入拒绝，`Redeemed` 后结论不变 | `test/unit/libraries/ExecutionDecoder.t.sol`、`test/unit/account/ShapeAdmission.t.sol` | 明确拒绝，T-38b |
| Batch | 支持 canonical ETH/ERC-20 元素；Owner/账户自身路径可按规约处理治理 self-call | 是 | 逐元素检查；治理元素跳过资产策略 | 成功路径、目标失败、denylist/金额/频次失败和 Executor self-call 均要求整批回滚 | `test/unit/account/GuardedSmartAccount.t.sol`、`test/security/HookBypass.t.sol` | 基础及主要失败路径已验证；真实 EntryPoint Batch 仍需补充 |
| NFT `transferFrom` | 不支持 | 否 | 否 | selector 不属于 ERC-20 `transfer` | 当前 decoder/负向解析测试 | 暂不支持 |
| NFT `safeTransferFrom` | 不支持 | 否 | 否 | 任意自定义 calldata 被拒绝 | 当前 decoder/负向解析测试 | 暂不支持 |
| NFT `approve` | 不支持 | 否 | 否 | 任意自定义 calldata 被拒绝 | 当前 decoder/负向解析测试 | 暂不支持 |
| DEX Swap | 不支持 | 否 | 否 | Swap calldata 不是 canonical 资产形状 | `test/unit/libraries/ExecutionDecoder.t.sol` | 暂不支持 |
| DeFi 协议调用 | 不支持任意函数调用 | 否 | 否 | 非空、非 ERC-20 `transfer` calldata 被拒绝 | `test/security/HookBypass.t.sol` | 暂不支持 |
| 普通自定义合约调用 | 仅可作为空 calldata 的 ETH 转账目标 | 是 | 只识别 native transfer | 不允许携带任意函数 calldata | `test/unit/libraries/ExecutionDecoder.t.sol` | 部分支持，限于 ETH 转账 |
| `delegatecall` | 不支持 | 不进入执行 | 否 | execution mode fail-closed | `test/security/HookBypass.t.sol`、`test/fuzz/ExecutionDecoderFuzz.t.sol` | 明确拒绝 |
| `staticcall` | 不支持 | 不进入执行 | 否 | execution mode fail-closed | `test/unit/account/GuardedSmartAccount.t.sol` | 明确拒绝 |
| try-mode / 部分成功 | 不支持 | 不进入执行 | 否 | 只接受 default execution type | `test/fuzz/ExecutionDecoderFuzz.t.sol` | 明确拒绝 |
| 账户 self-call | 只允许白名单治理 selector | 是 | 治理元素不进入资产策略 | 未知 self-call 和非治理 self-target 拒绝 | `test/unit/hooks/RiskControlHook.t.sol`、`test/security/ModuleUninstallBypass.t.sol` | 已支持且已验证 |
| Executor 调用 | 已安装且账户未进入 `Redeemed` 的 Executor 可调用 | 是，仍进入同一 Hook 路径 | 与普通执行相同；不得以账户为 target | 未安装、账户 self-call 或 Redeemed 状态立即拒绝 | `test/unit/account/GuardedSmartAccount.t.sol`、`test/security/HookBypass.t.sol` | 已支持且已验证 |
| Validator 安装/卸载 | 支持账户治理调用 | 不属于资产执行 | 不适用 | 一次只能有一个生效 Validator：已有 Validator 时再装第二个直接 revert，切换必须“先卸载旧的、再安装新的”两笔，不能一步替换 | `test/unit/governance/ModuleLifecycleGuard.t.sol`、`test/unit/account/GuardedSmartAccount.t.sol` | 已支持；切换顺序与间隙态见下文 |
| Executor 安装/卸载 | 支持账户治理调用 | 不适用 | 不适用 | 安装后仍不能绕过 Hook | `test/integration/ModuleLifecycleIntegration.t.sol` | 已支持且已验证 |
| Fallback 安装/卸载 | 不支持类型 3 模块 | 不提供 Fallback Handler 路由 | 不适用 | Account 不接受类型 3，也不会把未知 selector 转发给 Fallback | `test/unit/account/GuardedSmartAccount.t.sol` | 明确不支持 |
| Hook 安装/卸载 | 只能绑定初始化时的保护 Hook | Hook 强制存在 | 不适用 | 受保护 Hook 不可替换、卸载或通过 self-call 移除 | `test/security/ModuleUninstallBypass.t.sol` | 已支持且已验证 |

## 3. 重要风险说明

### `approve` 和 `transferFrom`

这两个操作可能改变后续资产控制权或代表第三方转移资产，但当前账户无法解析它们的授权含义，也没有对 allowance 或后续 `transferFrom` 做风险计量。因此它们被拒绝，而不是被标记为安全支持。

### fee-on-transfer 与 rebasing 代币

这两种语义与 `approve` 不同：**它们不会在运行时被拒绝，账户也不可能识别**。账户只校验 `transfer` 返回的是不是 32 字节 `bool true`，转账成功后按调用参数里的名义 `amount` 记账。因此当代币收取转账手续费或按余额自动 rebase 时，账户的窗口计数仍然只等于名义金额，收款人实收可能更少，账户余额也可能与账面统计不一致。处理方式是部署时把这类代币排除在支持清单之外，而不是依赖链上拦截。把这类代币写成“已拒绝”属于错误表述：现有用例只覆盖返回值形状，没有任何 fee-on-transfer 或 rebasing 的行为断言。

### Batch

Batch 不是“绕过单笔策略”的通道。每个非治理元素都会进入三种策略；金额和频次状态在整笔交易内更新。批量中任一调用失败时，之前的状态更新依赖 EVM 原子回滚恢复。

计量口径要分开看：**单笔上限按每个子调用单独比较**，**窗口金额按资产原始单位累加**，**窗口次数按该资产的子调用个数累加（每个子调用 +1）**。同一批对同一资产转 2 和 3，两笔各自与单笔上限比较，窗口金额增加 5、次数增加 2；把一笔 5 拆成 2+3 并不能绕过窗口金额，只会多消耗一次次数配额。

### Validator 切换：只能先卸后装

账户同一时刻只有一个生效 Validator。已经有 Validator 时安装第二个会直接失败（`ModuleAlreadyInstalled`），**不存在“安装即替换”**。换 Validator 的顺序固定为两步：

1. `uninstallModule(1, 旧 Validator, "")`：成功后 `validator()` 变成 `address(0)`；
2. `installModule(1, 新 Validator, initData)`：成功后 `validator()` 指向新模块。

中间存在一个“没有 Validator”的间隙，此时：

- **UserOperation 一律失败**：`validateUserOp` 直接 revert `InvalidUserOperation()`，不是“签名无效”，所以 EntryPoint 整笔失败；
- **Owner 直接调用照常可用**：`execute`、`installModule`、`uninstallModule` 走 Owner caller 判定，不经过 Validator。

因此第 2 步必须由 Owner 直接调用完成。如果第 1 步是用 UserOperation 提交的，第 2 步就没法再用 UserOperation 提交了。另外，如果第 2 步的 `onInstall` 失败，账户会停在没有 Validator 的状态，需要 Owner 再调一次修复——不会因此丢资产，但期间不能收 UserOperation。

### Self-call 和模块治理

Owner/账户自身路径的 self-call 只对白名单治理 selector 开放，包括赎回状态机和模块安装/卸载。Executor 路径完全禁止以账户为 target；未知 self-call、向账户发送非治理 calldata，以及试图卸载保护 Hook 都会失败。

### Redeemed 之后什么变了、什么没变

赎回完成只会改变一件事：**账户不再调用 Risk Hook，三条策略不再参与**。由此带来两处可见差异：

- 从未配置过的 ERC-20 也能转出（策略期条件消失，见上表“未配置 ERC-20（Redeemed 后）”行）；
- 转账不再依赖 Hook 能否正常工作（旁路判定在账户侧，Hook 恒失败时已赎回账户照样能转）。

**没变的部分**：调用形状准入仍在账户侧无条件执行。因此赎回之后依然不能 `approve`、不能 `transferFrom`、不能调 NFT、不能调 DEX/DeFi、不能携带任意 calldata、不能向 `address(0)` 调用、不能发起非治理 self-call；ETH 与 ERC-20 `transfer` 的金额也仍必须非零。此外 Executor 在赎回后整体失效（`ExecutorDisabledAfterRedemption`），治理 self-call（赎回四函数、模块安装/卸载）仍然放行——否则账户连治理动作都发不出去。

一句话记法：**赎回放开的是“目标与金额合不合规”，不是“允许什么形状的调用”**。证据：`test/unit/account/ShapeAdmission.t.sol`（T-38a–T-38h）覆盖上述两态对照，`test/integration/HookFailureRedemption.t.sol`（T-31）覆盖 Hook 故障下的赎回后转账。

### Fork 真实性

Fork 测试使用实际网络固定区块上的 canonical EntryPoint 代码，并在 Fork 上部署本项目自己的账户与模块。`test/fork/` 下 5 个文件共 **11 个用例**（`AccountDeploymentFork` 1、`EntryPointFork` 1、`ERC20InteractionFork` 2、`RiskControlFork` 1、`UserOperationFork` 6），覆盖真实 EntryPoint、UserOperation、账户部署、风控与真实 ERC-20 transfer 路径。其中 `ERC20InteractionFork` 的两条在未配置 `MAINNET_FORK_ERC20_ADDRESS` 时以 `vm.skip` 跳过，**跳过状态不计入已验证**：只有实测 `0 skipped` 时才能说真实 Token 路径通过。Fork 结果是当前版本的网络兼容性证据，不等于外部审计，也不覆盖所有真实 Token 或 DeFi 语义。

## 4. 结论

当前系统的安全边界是“可枚举、可解析、可拒绝”的小型执行面，而不是通用智能账户执行面。任何需要任意 calldata、allowance、NFT、Swap 或 DeFi 的场景，都必须先扩展 decoder、Hook context、策略计量和对应的负向测试，不能只修改文档后宣称支持。
