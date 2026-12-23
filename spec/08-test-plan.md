# 完整验证计划

## 1. 验证原则

本文定义测试和结果记录方式，并记录当前交付版本的实际结果。每条测试均保留 commit、命令、运行环境和实际结果；失败保留最小复现。测试对象是当前 `src/` 的合约及其目标集成边界，文档本身不能替代测试。

当前状态：非 Fork 回归、UserOperation、恶意合约、Fuzz/Invariant、普通 storage isolation、源码过滤 coverage 和 Mainnet Fork 均已执行并记录；真实广播和外部审计属于代码交付范围之外。

## 2. 测试层次

- **单元测试**：解析、规则、状态转换、错误和事件。
- **集成测试**：Account + Validator + RiskControlHook + PolicyManager + 三个策略 + Token/Target。
- **UserOperation 端到端**：本地非 Fork 用例通过 `MockEntryPoint` 模拟 v0.7 形状的 `handleOps`、验证、执行和费用；真实 canonical EntryPoint 只由 Fork 用例验证，不能把两者混称。
- **权限测试**：每个角色与未授权 caller 的正/负路径。
- **状态机测试**：所有合法/非法边和时间边界。
- **Fuzz/Invariant**：随机 calldata、资产金额、batch 长度、时间和 sender。
- **恶意合约测试**：重入 Hook、恶意 Token、revert 目标、恶意模块回调。
- **Gas 基线/测试网**：Gas 用 `.gas-snapshot` 记录实际测量。当前阶段该文件**不入库**，CI 每次运行生成并上传 `gas-snapshot` artifact（只生成、不比对）；发布前用该 artifact 恢复入库基线，并把 `forge snapshot --check` 比对重新纳入门禁。绝对 Gas 数值与平台和 forge 构建绑定，跨环境比对必然误报，因此不作为 push/PR 门禁。Gas 结果不能替代功能或安全测试。

## 3. 当前源码组件映射

| 测试对象 | 实际源码 | 必测边界 |
| --- | --- | --- |
| Account | `account/GuardedSmartAccount.sol` | constructor/initializer、EntryPoint 校验、三类执行入口、module lifecycle、四态 redemption、普通 storage 隔离 |
| Factory | `account/GuardedAccountFactory.sol` | CREATE2 地址计算、canonical module 绑定、重复 salt、原子初始化 |
| Validator | `validators/OwnerValidator.sol` | `onInstall/onUninstall`、账户隔离、ECDSA 长度/低半阶/`userOp.sender`、ERC-1271、EntryPoint nonce 交互 |
| Hook | `hooks/RiskControlHook.sol` | `preCheck/postCheck`、治理 selector、赎回旁路、Hook 自身恒失败时的账户侧旁路、Hook 永久不可卸载 |
| PolicyManager | `policies/PolicyManager.sol` | 账户注册、PolicyAdmin、pending delay、策略顺序和 Hook-only check |
| Policies | `DenylistPolicy`、`AmountLimitPolicy`、`FrequencyLimitPolicy` | denylist、单笔/窗口金额、固定窗口次数和策略级访问控制 |
| Execution library | `ExecutionDecoder` | mode 高位保留位、single/batch、packed calldata、selector/长度边界；`requireSupportedShape` / `requireAdmissible` 的形状判定与治理白名单；治理白名单每新增一个 selector 必须同步补“放行 + 未知 self-call 拒绝”各一条断言（义务见 `spec/03` §2.3） |
| Interface boundary | `AccountInterfaces.sol` | Packed UserOperation、EntryPoint v0.7、Validator/Hook 回调 ABI 和 view 语义 |
| 内部组件 | `AccountExecutionGuard`、`RedemptionManager`、`RedemptionTimelock`、`ModuleLifecycleGuard` | 以继承后的实际 Account 入口测试执行保护、状态机和模块治理 |

## 4. 测试结果记录格式

```text
Test ID:
Command:
Commit:
Toolchain:
Observed result:
Failure trace or artifact:
Reviewer:
Date:
```

表格保留原始测试设计与验收编号；实际执行结论以第 9 节记录为准。未配置外部 ERC-20 地址的测试必须保留为 skipped，不能写成通过。

denylist 用例必须写清“拉黑的是哪一个字段”：ERC-20 转账中 `asset` 与 `target` 同为代币地址，拉黑代币命中 `BlacklistedTarget`，`BlacklistedAsset` 在账户路径上不可达；只拉黑收款人才命中 `BlacklistedRecipient`。`BlacklistedAsset` 仅在直接构造 `RiskContext` 的策略单元测试（`DenylistPolicy.t.sol`）中覆盖，不得写成账户级预期。

## 5. 关键用例矩阵

| 编号 | 类型 | 前置条件 | 操作 | 预期结果 | 不变量 | 优先级 | 结果 |
| --- | --- | --- | --- | --- | --- | --- | --- |
| T-01 | 单元/集成 | Active；`address(0)` 的金额与频率策略均已 `enabled = true` 且配置已生效 | 通过 Account canonical single call 转 ETH | Hook 通过，目标收到 ETH，计数更新 | INV-01/03 | P0 | 已验证 |
| T-02 | UserOp E2E | 本地 `MockEntryPoint`、本账户和有效 Owner 签名 | `handleOps` 执行受支持 ETH 转账 | 验证和 Hook 均通过，UserOp 成功 | INV-01 | P0 | 本地替身链路和真实 EntryPoint Fork 均已验证 |
| T-03 | 失败路径 | Active | 发送 delegatecall mode | 在目标调用前 revert `UnsupportedExecutionMode` | INV-12 | P0 | 已验证 |
| T-04 | 失败路径 | Active | 发送 staticcall、try-mode 或未知 mode | revert，不改变规则/计数 | INV-12 | P0 | 已验证 |
| T-05 | 入口覆盖 | Active | 通过 `executeUserOp`、普通 execute、未安装 Executor 分别调用 | 受支持路径统一进 Hook；未授权入口失败 | INV-01/06 | P0 | 已验证 |
| T-06a | 单元/集成 | ETH 转账，目标地址 R 已列入 denylist | 账户转 ETH 给 R | revert `BlacklistedTarget(R)`；R 余额不变 | INV-02 | P0 | 已验证 |
| T-06b | 单元/集成 | ERC-20 代币合约地址 T 已列入 denylist | 账户调用 `T.transfer(R, amt)` | revert `BlacklistedTarget(T)`（T 同时是 target 与 asset，命中第一条）；转账未执行 | INV-02 | P0 | 已验证：`PolicyEngineIntegration.t.sol::test_DenylistedTokenAddressBlocksERC20TransferAsBlacklistedTarget` |
| T-06c | 单元/集成 | 仅收款人 R 已列入 denylist，T 未拉黑 | 账户调用 `T.transfer(R, amt)` | revert `BlacklistedRecipient(R)`；转账未执行 | INV-02 | P0 | 已验证：`PolicyEngineIntegration.t.sol::test_ThreePoliciesComposeAcrossAnAccountExecution` |
| T-07 | 单元/边界 | maxSingle=n | amount=n 成功，n+1 失败 | 单笔边界严格按 raw unit | INV-03 | P0 | 已验证 |
| T-08 | 单元/时间 | window limit/count 已部分使用 | 达到 limit 前后分别交易；跨窗口交易；窗口到期后继续交易 | 额度/次数边界准确；跨窗清零且剩余额度不结转；`windowEnd == 0` 时首笔自动开窗 | INV-03 | P0 | 已验证 |
| T-09 | Fuzz | 随机 batch、token、selector、长度；另含“编码正确的空数组”这一边界输入 | 构造任意混合 calldata；对 `abi.encode(new Execution[](0))` 单独提交一次批量 | 空数组 revert `EmptyExecutionBatch`，不执行任何转账、`spentInWindow` 与 `txCount` 均不增加；其余不合法输入 fail-closed，只接受枚举形状 | INV-02/03/12 | P0 | 已验证：`GuardedSmartAccount.t.sol::test_RevertWhen_InvalidSingleEncodingOrEmptyBatchOrCallShape`（含两项计数断言）、`ExecutionDecoder.t.sol`、`PolicyManager.t.sol` |
| T-10 | 权限 | Hook installed，Active | Owner 调用普通 uninstall Hook | revert `The protected hook cannot be uninstalled` | INV-05 | P0 | 已验证 |
| T-11 | 集成/攻击路径 | Active | Owner UserOp 自调用 uninstall/config/execute | 不能绕过受保护 Hook | INV-05/07 | P0 | 已验证 |
| T-12 | 权限 | 无 Executor 安装，或 Executor 未登记 | 直接调用 `executeFromExecutor`；安装真实 Executor 后分别执行普通资产调用、账户 self-call 和治理调用 | 未登记时 revert `UnsupportedExecutor`；普通合规调用进入 Hook；self-call 及治理调用 revert `ExecutorCannotCallAccount` | INV-05/06/07 | P0 | 已验证 |
| T-13 | 状态机 | Active | Owner initiate，等待期未到，尝试转账和 complete | 转账仍受 Hook；complete 失败 | INV-08/09 | P0 | 已验证 |
| T-14 | 状态机/边界 | Pending | `timestamp = redeemAfter-1`、`= redeemAfter`、mature | 前者失败，等于边界可成熟 | INV-08/09 | P0 | 已验证 |
| T-15 | 攻击者模型 | Owner key assumed compromised | 攻击者 initiate，等待期内尝试 bypass，期后 complete | 等待期内不能旁路；期后按设计可完成 | INV-08/15 | P0 | 已验证 |
| T-16 | 权限 | 任意 caller | 调用治理、规则、资产执行入口；分别覆盖 Owner、PolicyAdmin、EntryPoint、self | 只有规定角色成功；PolicyAdmin 不能直接执行资产 | INV-04/06/10 | P0 | 已验证 |
| T-17 | 恶意模块 | 恶意 onInstall/onUninstall/reentrant module | 安装/卸载/回调期间重入 | 无权限提升；失败整体回滚 | INV-04/11 | P0 | 已验证 |
| T-18 | 重入 | 恶意 Hook/Token/Target | 在 preCheck、token transfer、target fallback 中回入 | caller/selector 授权阻断或明确失败；状态不破坏 | INV-04/11 | P0 | 已验证 |
| T-19 | 配置 | PolicyAdmin 有效，policyDelay>0 | queue 后早执行、到期执行、取消和重复执行；已有待生效项时再次排队；窗口中途调参 | 早执行失败；到期一次生效；重复执行失败；第二次排队 revert `PolicyUpdatePending` 且待生效值与 `effectiveAt` 不变；取消后可重新排队；旧策略不中断；调参不清空已用值与窗口终点 | INV-10 | P1 | 已验证 |
| T-20 | 失败回滚 | 目标 call 将 revert | 先触发计数更新再让目标失败 | 整个 tx revert，计数恢复原值 | INV-13 | P0 | 已验证 |
| T-21a | Token 边界/失败路径 | 已配置该 token 策略，账户有余额 | 调用「无返回」「非 32 字节返回」「返回 `false`」三种 `transfer` | revert `AccountExecutionGuard.CallFailed`（无返回为 `CallFailed(0x)`，返回 `false` 为 `CallFailed(abi.encode(false))`）；目标未被调用；`spentInWindow` 与 `txCount` 仍为 0 | INV-03/13 | P0 | 已验证：`test_RevertWhen_ERC20ReturnsNoData`、`test_RevertWhen_ERC20ReturnsMalformedData`、`test_TokenReturnValueIsStrict`（均含计数归零断言） |
| T-21b | Token 边界/攻击路径 | 回调型 token（`transfer` 返回 true 并完成扣款） | 调用该 token 的 `transfer`，由 token 在转账内回调账户 `execute` | **转账成功**（不是拒绝）；回调因账户 caller 检查失败；`spentInWindow` 按名义 `amount` 增加、`txCount` 为 1 | INV-04/11 | P1 | 已验证：`test_MaliciousTokenCallbackCannotReenterAccount`，结论为「回调被拒、token 未被拒」 |
| T-21c | Token 支持矩阵（运行时不可判定） | fee-on-transfer、rebasing、返回 true 但不转移资产的 token | 不设链上断言；核对部署清单与支持矩阵是否显式排除 | 账户无法在运行时识别这些语义；若被配置，按名义 `amount` 记账，**不保证收款人实收等于名义值**；不纳入支持矩阵 | 无（不计入不变量证据） | P2 | 未纳入支持矩阵：无运行时拒绝证据，不得表述为「已验证拒绝」 |
| T-22a | 依赖故障（链下） | Bundler 不在仓库内，无前置 | 不适用：Bundler 停服或拒绝打包无法在仓库内模拟 | 不适用——只影响 UserOp 上链时延与打包成功率，不改变账户状态机、策略判定和赎回规则；本仓库不为其提供验收结论 | N/A | P1 | 不适用（链下组件，仓内无执行路径；风险见 `spec/05` RSK-15） |
| T-22b | 依赖故障（EntryPoint） | 构造/部署时分别传入 `address(0)`、非 canonical 的 EOA 地址、非 canonical 的已部署合约地址、以及 canonical 地址但无代码 | 部署账户与 Factory | 四种输入均 revert `InvalidEntryPoint(candidate)`，账户与 Factory 都不创建 | INV-16 | P1 | 已验证：`test/unit/account/GuardedAccountFactory.t.sol` 的 `:121`（`address(0)`）、`:125`（EOA `0xCAFE`）、`:128`–`:133`（非 canonical 的已部署合约地址）；canonical 地址但无代码分支由 `:108`–`:117` 的 `test_ConstructorRejectsCanonicalEntryPointWithoutCode` 覆盖（清空 canonical 地址代码后，工厂与账户构造器各断言一次，账户侧见 `:115`–`:116`），另有 `test/security/InitializationSecurity.t.sol:17`。该分支此前只由 `src/libraries/EntryPointConfig.sol:17` 的 `code.length == 0` 条件在代码层保证，现已补独立断言 |
| T-22c | 依赖故障（Hook） | 绑定 Hook 不可用（`MockFailingHook`） | Active 账户发受保护 ETH 转账；Redeemed 账户发标准 ETH 转账 | Active：`preCheck` revert、资产不移动（只影响可用性，不放宽规则）；Redeemed：转账成功，因为旁路后不再触碰 Hook | INV-09、INV-15 | P1 | 已验证：`test/integration/HookFailureRedemption.t.sol:36`（Active 仍需可用 Hook）、`:43`（赎回状态机不依赖 Hook）、`:50`（Redeemed 无 Hook 仍可转出） |
| T-22d | 依赖故障（PolicyAdmin） | 账户已注册；已排队一项更严格的限额（如 `maxSingleAmount = 0.5 ether`）且 `effectiveAt` 已过，但从不调用 `executeLimitPolicyUpdate` | ① 账户转 1 ether；② `owner` 调用 `executeLimitPolicyUpdate`；③ 执行后再转 1 ether | ① 成功，且 `assetPolicies()` 仍返回旧值——链上没有“PolicyAdmin 停机”这个状态，其等价物就是 pending 永不执行；② revert `OnlyPolicyAdmin` 且配置不变，排除第三方代为生效；③ 显式执行后新值才生效，同一笔金额被 `SingleLimitExceeded` 拒绝 | INV-10 | P1 | 已验证：`test/integration/PolicyUpdateActivation.t.sol::test_QueuedUpdateNotExecutedKeepsOldLimit`（①③）、`::test_NonPolicyAdminCannotExecuteQueuedUpdate`（②） |
| T-23a | Invariant（既有三条性质） | `AccountHandler` 的**全部 14 个公开动作**都可能被随机调用：9 个基础动作（configure、ownerTransfer、赎回四步、advanceTime、installExecutor/uninstallExecutor）、3 个模块对抗动作（`tryUninstallHook`、`tryReplaceHook`、`tryInstallSecondValidator`）与 2 个形状对抗动作（`trySelfCallNonGovernance`、`tryApproveShape`）。后两个动作与 T-23b 共用同一个 handler，T-23a 不独占也不排除它们 | 执行随机序列，序列后校验三条性质 | ① 受保护 Hook 始终在装且 `riskHook()` 不变；② 赎回状态与 handler 模型一致且 `isRiskBypassed()` 仅在 `Redeemed` 为真；③ `spentInWindow <= maxWindowAmount` 且 `txCount <= maxTxCount` | INV-03/05/08/09 | P0 | 已验证：`test/invariant/ModuleLifecycleInvariant.t.sol::invariant_ProtectedHookRemainsInstalled`、`RedemptionInvariant.t.sol::invariant_RedemptionStateMatchesHandlerModel`、`RiskControlInvariant.t.sol::invariant_PolicyCountersNeverExceedConfiguredWindow` |
| T-23b | Invariant（准入不依赖 Hook） | 同一 handler，不新增动作；差别只在断言：额外检查 `trySelfCallNonGovernance`（目标为账户自身且调用 `redemptionState()`）与 68 字节 `approve` 形状（目标 `MockApproveTarget` 无条件返回 true）的成功次数 | 执行随机序列（序列可能把账户推进到 Redeemed），序列后校验成功次数 | 两类形状的成功次数恒为 0，且 `afterInvariant()` 断言两类动作的尝试次数 > 0（防止断言因从未尝试而恒真） | INV-01/19 | P0 | 已验证：`test/invariant/ShapeAdmissionInvariant.t.sol::invariant_ShapeViolationsNeverExecute`；可证伪性实测——临时移除 `AccountExecutionGuard` 的 `requireAdmissible` 调用后该不变量报 `approve shape must never execute: 1 != 0`，恢复后通过 |
| T-23c | Fuzz（单操作性质） | 4 个 fuzz 套件、10 个断言 | 随机 mode/长度/金额/时间/收款人 | 各自断言成立：`isSupported` 与编码规则一致、所有短编码被拒、canonical single 往返等价、限频在计数达上限后才拒、窗口边界正确滚动、赎回完成后才旁路、maturity 视图与时间一致、额度内成功、超单笔被拒、denylist 收款人恒被拦 | INV-02/03/08/09/12 | P0 | 已验证：`ExecutionDecoderFuzz.t.sol`（3）、`FrequencyWindowFuzz.t.sol`（2）、`RedemptionStateFuzz.t.sol`（2）、`RiskPolicyFuzz.t.sol`（3） |
| T-24 | 存储隔离（构建类验收转入 T-26b） | 同一 Factory 部署两个账户，共用同一 PolicyManager、Validator 与 Hook | 分别配置金额策略、拉黑地址、推进赎回，然后交叉读取两个账户的视图 | owner、policyAdmin、validator 归属、denylist、金额策略 `enabled` 与赎回状态均按 account 寻址，一个账户的写入不影响另一个 | INV-14 | P0 | 已验证：`test/unit/storage/StorageIsolation.t.sol`、`test/integration/MultiAccountIsolation.t.sol` |
| T-25 | Gas 基线 | 非 Fork 测试的执行 Gas | 当前阶段：CI 每次运行执行 `forge snapshot` 并上传 `gas-snapshot` artifact，只生成不比对；发布前用 artifact 恢复入库基线并改回 `forge snapshot --check` 比对 | 基线文件必须由待比对环境自身生成；Gas 数值不改变安全和权限结论 | N/A | P2 | 当前不设门禁（`.gas-snapshot` 未入库）；发布前恢复比对 |
| T-26a | 测试网/模拟验收 | Manifest、部署脚本和 Sepolia 网络配置 | 运行 `DeployAll` 且不设置 `PRIVATE_KEY`（脚本不进入广播上下文），核对 chain id、EntryPoint、模块绑定、策略绑定和账户初始化 | 不产生链上交易与合约地址；`_validateDeployment` 全部通过；输出的地址集合与交付配置一致 | A-05 | P1 | 已验证：Sepolia dry-run，chain id `11155111`；证据为执行命令、地址输出、校验日志、链上交易数 0 |
| T-26b | 测试网/链上发布验收 | 经批准用于广播的部署账户与目标网络 | 设置 `PRIVATE_KEY` 后广播部署；用 `VerifyDeployment` 与区块浏览器核对地址和交易；抓取 `AccountInitialized`/`ModuleInstalled`/`PolicyAccountRegistered` 事件；外部复核 | 有 chain id、合约地址、tx hash、事件原文与复核记录；Manifest 中 `TBD` 全部被真实值替换（`not-applicable` 仅限 `spec/07` §9.2 列出的三个字段） | A-05 | P1 | 待执行（交付前发布阶段）：前置条件为安全评审问题清零、Sepolia 部署账户具备测试 ETH、`owner` 与 `policyAdmin` 地址确定（允许单 EOA；这两个地址在账户部署后不可更换，若计划用多签须在部署前建好并由其地址担任）。产出物为 `deployments/sepolia.json`、各合约地址、tx hash、区块浏览器链接、三个初始化事件原文与复核记录；执行后用 `VerifyDeployment`/`VerifyModules`/`VerifyPermissions` 逐个复核。不得用 T-26a 模拟结果替代。 |
| T-27 | 构造器/部署配置 | 零地址、EOA、普通合约、canonical EntryPoint | 部署 Account、Factory，并运行部署/Fork 配置校验 | 只有 canonical v0.7 地址且存在链上代码时成功 | INV-16 | P0 | 本地和 Mainnet Fork 均已验证 |
| T-28 | 配置/窗口状态 | 窗口内已用 90、上限 100 | 调高上限到 150 并把窗长改成 1 小时；调低上限到 50；显式 `resetWindow` | 可用额度 = 新上限 − 已用值（60，而非 150）；窗长变更不移动当前窗口终点；已用值超新上限时 fail-closed；`resetWindow` 清零计数并发出 `WindowReset` | INV-03/10 | P0 | 已验证 |
| T-29 | 配置段隔离 | 已配置金额上限 5、窗口上限 10、次数 4 | 只走 `queueAmountPolicyUpdate` 改金额；只走 `queueFrequencyPolicyUpdate` 改次数；两条专用入口均不传 `enabled` | 未声明段完全不变（金额改动后次数仍为 4、频率窗长不变，反之亦然）；专用入口执行后两条策略 `enabled` 保持原值；只有 `queueLimitPolicyUpdate` 能改写 `enabled` | INV-10 | P0 | 已验证 |
| T-30 | 待生效唯一性 | 同一 account+asset 已有一条 pending 配置 | 再次用三个任意入口排队；先 `cancelLimitPolicyUpdate` 后再排队 | 重复排队 revert `PolicyUpdatePending`；取消后可正常排队且只有最后一条生效 | INV-10 | P1 | 已验证 |
| T-31 | Hook 自身不可用 | 绑定“恒 revert Hook”的账户 | Active 阶段执行；走完赎回时间锁后再次执行；Redeemed 后调用 Executor | Active 阶段 revert `HookUnavailable`（证明 Hook 在关键路径）；Redeemed 后转账成功、`riskHook()` 保持原值；Executor 仍 `ExecutorDisabledAfterRedemption` | INV-01/08/09 | P0 | 已验证 |
| T-32 | 名单队列唯一性 | 同一 `account + target` 已有一条待生效名单决定 | 再次排队相反值；另一目标排队；`cancel` 后重新排队并执行 | 重复排队 revert `PolicyUpdatePending` 且原项不变；不同目标互不影响；取消后新值按新的 `effectiveAt` 生效 | INV-10 | P1 | 已验证 |
| T-33 | 合约 Owner 验签 | Owner 为 ERC-1271 合约（多签） | 分别返回 magic 值、`0xffffffff`、验签调用本身 revert | 前两种分别为 `validationData = 0` / `1`；revert 降级为 `1` 而不再向外抛出 | INV-01 | P1 | 已验证 |
| T-34 | Validator 切换 | A 在装为当前 Validator | 直接安装不同地址 B；卸载 A 后查询并提交 UserOperation；再安装 B；另跑 B 的 `onInstall` 失败变体 | 装 B revert `ModuleAlreadyInstalled(1, A)`；卸载后 `validator() == address(0)` 且 `validateUserOp` revert `InvalidUserOperation()`；Owner 直接调用仍可转账与安装；装 B 后 `validator() == B`；`onInstall` 失败后仍为 `address(0)` 且由 Owner 直接调用修复 | INV-18 | P1 | 已验证（`test/integration/ValidatorSwitch.t.sol` 4 个用例） |
| T-35 | 批量计量口径 | 同一批对同一资产发起多个子调用 | 转 2 与 3 两个子调用；再用三个 2 ether 子调用越过 5 ether 窗口上限 | 前者 `spentInWindow == 5`、`txCount == 2`；后者 revert `WindowAmountExceeded` 且计数回滚为 0 | INV-03 | P1 | 已验证（`test/integration/BatchMeteringIntegration.t.sol` 2 个用例） |
| T-36 | 集成/旁路边界 | 账户已 `completeRedemption` 进入 Redeemed；持有的 ERC-20 从未配置过策略 | 对该代币发起 `transfer(R, amt)`；再对同一代币在 Active 账户上发起同样调用作对照 | Active 账户 revert `PolicyMissing(asset)`；Redeemed 账户转账成功、余额按名义值变化、不产生任何策略事件 | INV-08/15 | P1 | 已验证：`RedemptionGovernanceIntegration.t.sol::test_UnconfiguredAssetIsRejectedWhileActiveAndAllowedAfterRedemption` |
| T-37 | 集成/开户初值 | 刚完成 `createAccount` 与初始化的账户，余额充足，PolicyAdmin 尚未配置 | 首笔小额 ETH 转账；排队整体配置但未到期再转一次；`execute` 生效后再转一次；另测只排 `queueAmountPolicyUpdate` 并生效后转一次 | 第一次 revert `PolicyMissing(address(0))` 且计数不变；未到期那次仍 `PolicyMissing`；生效后那次成功并开窗计数；只排金额段时仍 `PolicyMissing` | INV-01/10 | P0 | 已验证：`AccountInitializationPolicy.t.sol::test_NewAccountEthTransferRequiresEffectiveLimitPolicy`、`test_AmountOnlyPolicyUpdateDoesNotEnableNewAccount` |
| T-38a | 准入/形状 | 账户已 `completeRedemption`，处于 Redeemed | 对 token 发起 `approve(R, amt)` | revert `UnsupportedCallShape(0x095ea7b3)`；代币 allowance 不产生变化 | INV-19 | P0 | 已验证：`ShapeAdmission.t.sol::test_RedeemedRejectsApprove` |
| T-38b | 准入/形状 | 同上 | 发起 `transferFrom(owner, R, amt)` | revert `UnsupportedCallShape(0x23b872dd)` | INV-19 | P0 | 已验证：`ShapeAdmission.t.sol::test_RedeemedRejectsTransferFrom` |
| T-38c | 准入/形状 | 同上 | 发起任意自定义 selector（`sweep(address)`） | revert `UnsupportedCallShape(selector)` | INV-19 | P0 | 已验证：`ShapeAdmission.t.sol::test_RedeemedRejectsUnknownSelector` |
| T-38d | 准入/形状 | 同上 | 目标为 `address(0)`、空 calldata、携带 1 ether | revert `InvalidTarget(address(0))`；不产生销毁式转账 | INV-19 | P0 | 已验证：`ShapeAdmission.t.sol::test_RedeemedRejectsZeroTarget` |
| T-38e | 准入/形状 | 同上 | 空 calldata 且 `value == 0`；以及 `transfer(R, 0)` | 前者 revert `ZeroAmount()`，后者 revert `ZeroAmount()` | INV-19 | P1 | 已验证：`ShapeAdmission.t.sol::test_RedeemedRejectsZeroValueNative`、`test_RedeemedRejectsZeroAmountTransfer` |
| T-38f | 准入/治理 | 同上 | 以账户自身为目标发起非白名单 selector（`execute(bytes32,bytes)`） | revert `UnsupportedCallShape(0x...)`，不进入递归执行 | INV-19 | P0 | 已验证：`ShapeAdmission.t.sol::test_RedeemedRejectsNonGovernanceSelfCall` |
| T-38g | 准入/治理 | 同上 | 以账户自身为目标发起 `installModule(2, executor, "")` | 成功，`isModuleInstalled(2, executor) == true`（证明赎回后治理路径未被准入误拦） | INV-19 | P0 | 已验证：`ShapeAdmission.t.sol::test_RedeemedAllowsGovernanceSelfCall` |
| T-38h | 准入/放行边界 | 同上 | ETH 与已配置 ERC-20 `transfer` 各一笔；再提交“治理 self-call + transfer”的批量；最后在 Active 账户上重复 T-38a/d/e 的输入 | 赎回后三笔均成功且余额按名义值变化；Active 账户同样按形状拒绝（错误类型与赎回后一致） | INV-19 | P0 | 已验证：`ShapeAdmission.t.sol::test_RedeemedAllowsStandardTransfers`、`test_RedeemedBatchAllowsGovernanceAndTransfer`、`test_ActiveRejectsSameShapes` |

**T-23 证据边界**：invariant 与 fuzz 仅承担上表 T-23a–T-23c 列出的性质，不得据此声称“INV-01–15 全部成立”。其中 INV-03/05/08/09/12 由 T-23a、T-23c 覆盖，INV-01/19 的序列级性质由 T-23b 覆盖；其余不变量只由确定性用例支撑，签核时必须按编号分别核对：INV-02 见 T-06a–T-06c、T-07–T-09；INV-04/11 见 T-10、T-11、T-17、T-18、T-21b；INV-06/07 见 T-05、T-11、T-12、T-31、T-33；INV-10 见 T-19、T-22d、T-28–T-30、T-32、T-37；INV-13 见 T-20；INV-14 见 T-24；INV-15 见 T-13–T-15、T-22c、T-31；INV-16/17/18 见 T-27、T-02、T-34。不得用 T-23a–T-23c 的整体结论替代上述任一条。

## 6. 单元测试细分

- `ModeDecoder`: 长度、callType、execType、selector、payload 边界。
- `AssetParser`: ETH value、ERC-20 `transfer` 参数、拒绝 `transferFrom` 和短 calldata。
- `WindowCounter`: 首次窗口（`windowEnd == 0` 自动开窗）、边界时间、计数/金额溢出、跨窗口清零且不结转、配置更新不改写窗口状态、`resetWindow` 显式清空。
- `RedemptionStateMachine`: 合法边、重复调用、Pending/Redeemable/ Redeemed 权限。
- `PolicyDelay`: queue/execute/cancel/repeated execution/effectiveAt；UserOperation nonce 重放由 EntryPoint 测试单独覆盖。
- `PolicyUpdateActivation`: 已排队更严格的限额、越过 `effectiveAt` 但不执行时，账户仍按旧限额放行且 `assetPolicies()` 不变（“PolicyAdmin 停机”的链上等价物）；显式执行后同一笔金额被 `SingleLimitExceeded` 拒绝；非 PolicyAdmin 在到期后执行被 `OnlyPolicyAdmin` 拒绝且不改变状态。
- `ModuleGuard`: Hook type、重复安装、受保护卸载、回调失败。

组件级补充覆盖：

- `AccountInitialization`: initializer caller、重复初始化、零地址/零延时、Validator/Hook module type、`validatorData` Owner 一致性和回调失败回滚。
- `EntryPointBinding`: Account/Factory 拒绝零地址、EOA、非 canonical 合约；测试替身只能放置到项目锁定的 canonical 地址，不能放宽生产构造器校验。
- `OwnerValidator`: 65 字节签名、`v/r/s` 边界、错误账户、错误 digest、共享 Validator 的账户隔离、无效签名返回 `SIG_VALIDATION_FAILED`，以及 Account 对 `validationData` 的原样透传；补充非零 packed validationData（含 validAfter/validUntil）的 Account/EntryPoint 集成边界；合约 Owner 走 ERC-1271：magic 值通过、`0xffffffff` 失败、验签调用本身 revert 时降级为 `1`。不在 Validator 中测试 nonce 写入，因为 nonce 由 EntryPoint 管理。
- `PolicyManagerConfig`: `AmountInput` / `FrequencyInput` 的零额度语义、`windowSeconds` 非零、单笔上限不大于窗口上限、pending 生效时间、取消和重复执行、配置段隔离（调整一条策略不覆盖另一条）、专用入口不改写 `enabled`、待生效配置不可被二次排队覆盖、窗口中途调参不清空计数、`resetWindow` 不受 `policyDelay` 约束并发出 `WindowReset`。
- `DenylistPolicy`: 目标地址、资产地址、收款人分别作为三个独立 key 检查，顺序为 target → asset → recipient，对应 `BlacklistedTarget`/`BlacklistedAsset`/`BlacklistedRecipient`；queue/execute/cancel 全部走 delay，同一 `(account, target)` 已有待生效项时再次排队 revert `PolicyUpdatePending`，未配置账户和非 PolicyAdmin 失败。账户路径上 asset 分支不可达（ERC-20 中转 account 的 asset 等于 target，ETH 中 asset 为零地址且 `setDenylisted` 拒绝零地址），账户级预期按 target 与 recipient 两条写。
- `RiskControlHookContext`: `preCheck` 返回的完整 account/caller/value/mode/executionCalldata/contextHash/bypassed 编码、`postCheck` 的 account 约束和 contextHash 重算，以及篡改上下文失败。
- `RedemptionState`: `Active -> RedemptionPending -> Redeemable -> Redeemed`、Pending 取消、边界时间、公开 mature、Owner-only complete，以及 Redeemed 后账户侧不再调用 Hook 但不卸载。
- `ModuleLifecycle`: 已有 Validator 时安装第二个不同地址必须 revert `ModuleAlreadyInstalled`；卸载当前 Validator 后 `validator() == address(0)` 且 `validateUserOp` revert `InvalidUserOperation()`；重新安装后 `validator()` 指向新模块；新模块 `onInstall` 失败时保持无 Validator 且 Owner 直接调用仍可修复。该组性质同时由不变式 `invariant_ProtectedHookRemainsInstalled` 在随机序列下复核：Handler 提供 `tryUninstallHook`（卸载受保护 Hook）、`tryReplaceHook`（以另一 Hook 实例替换）、`tryInstallSecondValidator`（重复安装 Validator）三类对抗性动作，它们预期失败并以 `invariant.fail_on_revert = false` 计入统计，因此“Hook 始终保持安装且 `riskHook()` 不被改写”这一断言可被真实尝试证伪。
- `BatchMetering`: 同资产 2 与 3 两子调用 → `spentInWindow == 5`、`txCount == 2`；三个 2 ether 子调用越过 5 ether 窗口上限时 revert `WindowAmountExceeded` 且计数回滚为 0，证明拆单不能绕过窗口金额。
- `HookFailureBypass`: 绑定“恒失败 Hook”的账户在 Active 阶段执行必须 revert（证明 Hook 仍在关键路径上）；走完赎回时间锁后同一账户可正常转账且 `riskHook()` 未被改写；Redeemed 后 Executor 仍被拒（`ExecutorDisabledAfterRedemption`）。
- `StorageIsolation`: 部署两个账户，验证账户字段、共享 Validator/Hook/PolicyManager/策略 mapping 和赎回状态互不串读；扫描源码确认没有自定义 storage slot、ERC-7201 注释或 project-authored assembly。
- `ShapeAdmission`: 形状准入在账户侧无条件执行。赎回后 `approve`、`transferFrom`、任意自定义 selector、`target == address(0)`、空 calldata 零值、`transfer(R, 0)`、非治理 self-call 全部按形状拒绝；ETH 与已配置 ERC-20 `transfer`、治理 self-call（`installModule`）以及“治理 + transfer”的批内混合仍放行；Active 账户上同一组输入给出相同错误类型，证明准入不随赎回改变。该性质另由 `ShapeAdmissionInvariant` 在随机序列下复核：handler 的两个对抗动作分别尝试非治理 self-call 与 68 字节 `approve`（目标无条件返回 true），`afterInvariant()` 断言两类动作确实被执行过，避免断言恒真。

### 6.1 不变式的证明边界

- `invariant_RedemptionStateMatchesHandlerModel`：证明“Handler 记录的状态镜像 == 账户实际状态”且状态与 `isRiskBypassed()` 始终挂钩，用于发现“调用成功但状态写错值”、状态与旁路标志脱钩这类内部错误；非法边（Active→Redeemable、Redeemed→Active、到期前完成、完成后取消）由本节 `RedemptionStateMachine` 与 `test/unit/redemption/RedemptionManager.t.sol` 的确定性用例证明，不由该不变式承担。
- `invariant_PolicyCountersNeverExceedConfiguredWindow`：证明窗口累计不超过配置上限、`spentInWindow ≤ maxSingleAmount × txCount`、零笔数必然零累计；每笔累加正确性、批量次数、失败回滚、调参不重置窗口、到期重开窗由本节 `WindowCounter`、`AmountLimitPolicy`、`FrequencyLimitPolicy` 及 `PolicyEngineIntegration` 的确定性用例证明。
- `invariant_ProtectedHookRemainsInstalled`：证明在包含 `tryUninstallHook`/`tryReplaceHook`/`tryInstallSecondValidator` 三类对抗性尝试的随机序列下 Hook 始终在装；拒绝原因由 `test/security/ModuleUninstallBypass.t.sol` 的确定性用例固定。

## 7. 不变量与用例映射

| 不变量 | 直接用例 | 还需的集成证据 |
| --- | --- | --- |
| INV-01/06/07 | T-01、T-02、T-05、T-11、T-12、T-23b、T-31、T-33 | EntryPoint `handleOps`、direct owner、account self-call、Executor selector 覆盖、Hook 恒失败时的旁路边界、合约 Owner 的 ERC-1271 验签 |
| INV-02/03/12 | T-03、T-04、T-06a–T-06c、T-07–T-09、T-21a、T-35、T-38a–T-38f | 单笔与 batch 的每子调用解析、未知 mode/selector fail-closed、同资产多子调用的金额累加与次数按子调用计数、形状非法在账户侧即被拒绝 |
| INV-04/05/11 | T-10、T-11、T-17、T-18、T-21b | 初始化/卸载回调重入、Hook 永久拒绝卸载、模块表前后状态 |
| INV-08/09/15 | T-13–T-15、T-22c、T-31、T-36 | 时间推进、事件顺序、Owner key compromised 模型、Hook 故障下赎回后仍可转出、Redeemed 后未配置资产可转出的准入边界 |
| INV-10 | T-19、T-22d、T-32、T-37 | PolicyAdmin 与 Account Owner 角色不能互相替代；限额与名单两条延迟队列都不接受二次排队覆盖；排队更新在无人执行时不得自行生效，第三方也不能代为执行；注册后空账本阶段转账必须 fail-closed |
| INV-13/14 | T-20、T-23a、T-24 | 失败回滚、普通 storage、跨账户隔离 |
| INV-16 | T-27 | canonical v0.7 EntryPoint 绑定：Account/Factory 构造器、部署脚本、Fork fixture 与测试替身统一要求固定地址且链上存在代码 |
| INV-17 | T-02 | prefund 支付是 `validateUserOp` 内的裸 call，不调用 Hook、不进入三条策略、不写窗口计数 |
| INV-18 | T-34 | 至多一个生效 Validator；已有 Validator 时装第二个必须 revert；切换为“先卸后装”两笔；间隙态 UserOperation 必须失败、Owner 直接治理路径必须可用 |
| INV-19 | T-23b、T-38a–T-38h | 形状准入在账户侧无条件执行：赎回后 `approve`/`transferFrom`/任意 selector/零地址/零值调用/非治理 self-call 全部拒绝，ETH 与 ERC-20 `transfer` 与治理 self-call 仍放行；Active 状态下同一组输入给出相同的错误类型 |

本表必须覆盖 [`./04-permission-invariants.md`](./04-permission-invariants.md) 中出现的全部 INV 编号；新增或合并不变量时，同步更新本表与 §8 的验收顺序。表内每个 INV 都必须有至少一条用例的实际执行结果，缺项不得签核。

## 8. 端到端验收顺序

1. 先跑 `forge build`、T-24 与 T-27，确认源码可按 `foundry.toml` 的 `evm_version` 编译、跨账户存储隔离成立、canonical EntryPoint 绑定正确，再跑单元。
2. 再跑 T-01–T-12 的正常/负向路径（含 T-02 的 prefund 支付路径，对应 INV-17）。
3. 再跑 T-13–T-23c 状态机、恶意合约和 invariant；T-34（Validator 切换与无 Validator 间隙）、T-35（批量计量口径）与 T-38a–T-38h（形状准入）已由 `test/integration/ValidatorSwitch.t.sol`、`test/integration/BatchMeteringIntegration.t.sol`、`test/unit/account/ShapeAdmission.t.sol` 覆盖，T-22b（canonical EntryPoint 地址存在但无代码时工厂与账户构造器均 revert `InvalidEntryPoint`）由 `test/unit/account/GuardedAccountFactory.t.sol::test_ConstructorRejectsCanonicalEntryPointWithoutCode` 覆盖，T-22d（排队更新未执行时仍按旧值判定、第三方不能代为执行）由 `test/integration/PolicyUpdateActivation.t.sol` 覆盖，T-23b（准入不依赖 Hook 的序列级性质）由 `test/invariant/ShapeAdmissionInvariant.t.sol` 覆盖，须随本步骤一起执行。
4. 最后执行 T-25/T-26a；T-25 在当前阶段先做“恢复基线”：从 CI 的 `gas-snapshot` artifact 取文件、提交入库、删除 `.gitignore` 中的 `/.gas-snapshot`、把 CI 步骤改回 `--check`，之后只有审查并接受性能变化才更新基线；同时把实际 Gas 和失败记录写回项目资料。T-26b 的 tx hash 与事件属于发布阶段证据，不能在 T-26a 阶段写入。
5. 签核前核对 §7 映射表：表中每个 INV 都必须有对应用例的实际执行结果。任一 INV 缺用例或缺结果即不得签核，也不能用覆盖率达标代替不变量验证。

## 9. 最近一次实际验证记录

本节日期按本机本地日期（UTC+8）记录。本节只记录“证据在哪、如何重放”，不记录用例数与覆盖率数字——这类数字随每次提交变化，写在文档里必然过期，一律以复核命令的实时输出或 CI artifact 为准。

### 9.1 可复核基线

```text
验证日期：2026-12-23
源码基线：最后一次触及 src/、test/、script/ 的提交（纯文档提交不改变该值，因此本基线不随文档改动漂移；见下方推导命令）
推导命令：git log -1 --format='%h %ad %s' --date=short -- src test script
工具链：forge 1.7.1（dist build，Commit SHA 4072e48705af9d93e3c0f6e29e93b5e9a40caed8，与 forge --version 实测输出一致）、Solc 0.8.27、evm_version prague（均由 foundry.toml 固定）
运行环境：Windows 11，PowerShell 7.6.4
非 Fork 复核命令：git checkout $(git log -1 --format=%h -- src test script) && forge build && forge test --no-match-path 'test/fork/**' && forge fmt --check
Fork 复核命令：AA_WALLET_FORK_NETWORK=mainnet、MAINNET_FORK_BLOCK=26630584、MAINNET_RPC_URL=<主网 RPC>
                forge test --match-path 'test/fork/*.t.sol'
```

判定与维护规则：

- 非 Fork 三项已按上述命令执行并通过：`forge build` 无编译错误（仅有本机 Foundry signature cache 写入权限警告）、`forge test --no-match-path 'test/fork/**'` 报 `0 failed`、`forge fmt --check` 无输出。
- Fork 套件已在**同一源码基线 `24d7f81`** 上按上述命令在 Mainnet 区块 `26630584` 上执行：`11 passed`、`0 failed`、`0 skipped`（`.env` 已配置 `MAINNET_FORK_ERC20_ADDRESS`，`ERC20InteractionFork` 两条真实 Token 用例实际执行而非跳过；跳过不计入已验证）。该结果只对这一个区块与这一个基线成立：改区块、换网络或换 RPC 都必须重跑，并按新的值更新本节。
- 通过判据只看命令输出：build 无 error、测试 `0 failed`、fmt 无输出；任一不满足即视为该基线失效，不得只引用日期。
- 基线用“最后一次触及 `src/`、`test/`、`script/` 的提交”表达，不写死某个短哈希：文档提交、README 修订不会使测试结论失效，只有代码、测试或脚本提交前进时才要求重跑，重跑前不得用旧结果为新代码作证。**Fork 结论同样受这条规则约束**：`src`/`test`/`script` 前进后，本节的 Fork 结果即视为过期，必须在新基线上重跑并记录 passed/failed/skipped 三个数与基线短哈希。工具链版本同样以 `forge --version` 实测为准，记录值与实测不一致即视为基线失效。
- `forge snapshot` 未建立入库基线：`.gas-snapshot` 当前不入库，CI 只生成并上传 artifact（见 T-25）。Gas snapshot 只作性能回归基线，不改变功能与权限结论。
- 部署模拟（T-26a）：`forge script script/deploy/DeployAll.s.sol --rpc-url <Sepolia RPC>`（不带 `--broadcast`、环境内不存在 `PRIVATE_KEY`）已执行通过。结果是本地模拟，不产生交易、合约地址或 Manifest，因此不能作为链上发布证据；链上发布验收（T-26b）处于待执行状态，前置条件与产出物见 §5 的 T-26b 行，本版本不广播，因此本节不提供该阶段证据。
- 准入下沉（ADR-021 / INV-19 / T-38a–T-38h）随 `ff6187d`、`ecea9ab`、`2b0a0ff` 三次提交入库，并在基线提交上按上述非 Fork 命令复核通过：`forge build` 无错误、测试 `0 failed`、`forge fmt --check` 无输出。其后 `724520c`、`16de41a` 等仅改动 `spec/`、`guide/`、`README.md`，不触碰 `src/`、`test/`、`script/`，故基线不变；T-22d 用例（`test/integration/PolicyUpdateActivation.t.sol`）改变了基线，已按其后的代码树重跑：`0 failed`、`forge fmt --check` 无输出。

Fork 测试文件在仓库的 `test/fork/` 下，通过 `AA_WALLET_FORK_NETWORK=mainnet` 选择 Mainnet，也支持 Sepolia 配置；测试代码不读取 `PRIVATE_KEY`，只读取 RPC、固定区块、EntryPoint 和可选 ERC-20 配置。

## 10. 禁止的测试表述

不得把“计划测试”“本地部署成功”“依赖有审计”写成“本项目安全通过”。不得以覆盖率、gas 或单个成功交易替代不变量验证。任何未支持资产或入口必须在测试报告中标出“拒绝/不支持”，而不是默认为已覆盖。“拒绝”与“不支持”不得互换使用：写“拒绝”必须附 revert 断言和用例名；写“不支持”必须给出配置约束来源（部署清单或支持矩阵），且不得计入通过用例数。预期结果栏不得使用“A 或 B”式复合条件，因为任一可接受结果都满足它，该用例将永远无法失败。

不得用 T-26a 的 dry-run 结果宣称链上已发布。“部署配置已验证”与“已在链上发布”必须分开表述：前者不得引用 tx hash、事件或区块高度作为证据，后者不得以 dry-run 输出作为证据。

用例结果栏只允许三种取值：`已验证`、`待执行（前置条件…；产出物…）`、`不适用（理由）`。“未执行”不作为结果栏取值——未完成项必须展开为“待执行 + 缺什么 + 做完会留下什么”，只写裸状态按表述缺失处理。

赎回相关用例不得把结论简化为“赎回后不再检查”或“赎回后可以执行任意调用”两句中的任何一句：前者漏掉形状准入，后者与 ADR-021 相反。正确表述是“赎回只跳过 Hook 与三条策略，调用形状准入在账户侧无条件执行”。
