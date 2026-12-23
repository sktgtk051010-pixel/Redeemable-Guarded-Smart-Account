# 风险与安全规约

## 1. 威胁模型边界

本项目把攻击者分为：外部地址、普通签名持有者、Owner 私钥失陷者、恶意/失效 Token、恶意模块/Hook、恶意目标合约和被动故障的 EntryPoint/Bundler/PolicyAdmin。安全分析以“攻击者不能改变目标系统之外的共识规则”为前提，不假设 RPC、Bundler、前端或服务端永远诚实。当前源码采用自包含账户内核，不依赖 OpenZeppelin 账户基类；标准兼容性和自研内核均纳入本项目的编译、单元、集成和 Fork 验证范围。

## 2. 风险清单

| 编号 | 攻击者能力与前置条件 | 影响资产/状态 | 计划防护 | 对应测试 | 残余风险 |
| --- | --- | --- | --- | --- | --- |
| RSK-01 Owner 签名泄露 | 攻击者获得有效 Owner 私钥 | 可签名合法 UserOp，可能排队赎回或按当前规则转账 | 所有规则在链上；赎回必须等待；无即时 Hook 卸载 | T-15,T-22c | 等待期结束后仍可能旁路；不是私钥恢复 |
| RSK-02 赎回被滥用 | 具备 Owner 权限的攻击者发起 redemption | 保护状态最终变 Redeemed | 固定非零 delay；Pending/Redeemable 仍检查；事件可观察 | T-13,T-14,T-15 | 当前权限模型无法区分“合法 Owner”与 Owner 私钥失陷 |
| RSK-03 Hook 绕过 | 攻击者寻找未覆盖入口、fallback 或自调用 | 受保护资产转出 | 统一 `_executeWithRisk`；拒绝未知入口和 fallback 资产执行；调用形状准入在账户侧无条件执行（INV-19），旁路后仍只允许 ETH 与 ERC-20 `transfer` | T-01,T-02,T-05,T-11,T-38a–T-38h | 所有当前非 Redeemed 资产入口统一进入 Hook；Redeemed 后按 ADR-020 由账户侧旁路，按 ADR-021 仅旁路策略与 Hook，不旁路调用形状；Fallback 类型 3 明确不支持 |
| RSK-04 未授权模块卸载 | Owner/Executor/恶意模块触发 uninstall | 风控模块被移除 | Protected Hook 永久拒绝普通 uninstall；无自动卸载 | T-10,T-11,T-12 | 账户内核漏洞或未来升级可能改变语义 |
| RSK-05 恶意 Executor | 任意地址伪造 `executeFromExecutor`，或已安装 Executor 构造账户 self-call | 未经 Owner 签名的资产操作、赎回或模块治理 | 只允许经 Owner/self 安装并登记的 Executor；Executor 不能调用账户自身，且 Redeemed 后完全失效 | T-12,T-16 | Executor 代码属于账户部署方的信任边界；账户仍强制执行 Hook 和三类策略 |
| RSK-06 自调用/批量治理绕过 | 已授权账户操作嵌套 install/uninstall/execute | 绕过单函数 caller 检查 | Owner 合法治理路径与 Executor 资产路径分离；Executor 入口拒绝账户 self-call，批量中混入 self-call 也整体失败 | T-11,T-12 | 复杂 delegatecall 不在支持范围 |
| RSK-07 Delegatecall | 目标代码在账户存储上下文执行 | 存储破坏、权限提升、资产转移 | 当前实现直接拒绝 delegatecall | T-03,T-04 | 不支持需要 delegatecall 的协议 |
| RSK-08 恶意 Token/回调 | 非标准 ERC-20、重入 token、fee-on-transfer、rebase | 重入尝试、返回值伪造导致的调用失败或状态不一致；fee-on-transfer/rebasing 下按名义值记账而收款人实收不等于名义值 | 只接受严格 32 字节 `bool true` 返回值，其余形状在运行时 revert；先更新计数再外调并依赖 revert 回滚；fee-on-transfer/rebasing 运行时不可判定，仅由部署清单与支持矩阵排除 | T-18,T-20,T-21a,T-21b | 不含 fee-on-transfer/rebasing 的识别能力；Token 仍是外部依赖 |
| RSK-09 Reentrancy | Hook/install/token/target 外部调用回入账户 | 赎回、计数或模块状态被重入 | `preCheck` 解析阶段无任意外部调用；当前主要依赖 Account caller 检查、Hook selector 白名单和 EVM 回滚，不宣称存在通用 reentrancy guard | T-17,T-18,T-21b | 目标/Token/模块回调仍需恶意合约测试 |
| RSK-10 时间锁边界 | 攻击者或用户在 `redeemAfter` 前后调用 | 过早旁路或错误拒绝 | 明确 `>=` 条件；mature/complete 状态机测试 | T-14,T-15 | 矿工/验证者时间戳有协议允许范围，延时应留余量 |
| RSK-11 账户升级绕过 | 账户内核被替换 | 内核替换，所有不变量失效 | 当前实现不可升级，没有代理升级入口 | T-24 | 不可升级部署降低了升级绕过面，同时提高了版本迁移成本 |
| RSK-12 频次统计异常 | 边界时间、溢出、batch 计数错误或窗口中途调参 | 限频失效或过度拒绝 | 原始单位、显式窄整数检查、固定窗口模型、开窗时固定 `windowEnd`、配置更新不清零计数和 fuzz | T-07,T-08,T-09,T-23,T-28 | 不支持滑动窗口和跨链聚合；窗口相位随首笔交易漂移 |
| RSK-13 策略/配置层恒拒 | 恶意或错误策略配置（denylist、零额度、未配置资产）使 `_checkPolicies` 总是 revert；PolicyAdmin 丢失使错误配置无法修正 | Active / RedemptionPending / Redeemable 阶段资产无法转出 | 赎回状态机不经过 Hook（`_redemptionAuthorized`），Owner 可在时间锁成熟后完成 `completeRedemption`，此后不再调用策略；配置变更有延迟且可取消 | T-13,T-14,T-19,T-20 | 赎回前确实不可用；Owner 私钥不可用时无第三方解除 |
| RSK-13b Hook 自身不可用 | 不可升级 Hook 的需求方代码或依赖在每次 `preCheck`/`postCheck` 中 revert（本项目自身缺陷才会导致） | Active 阶段资产无法转出；Redeemed 后仍可转出 | `_executeWithRisk` 先读账户侧 `isRiskBypassed()`，旁路成立时完全不调用 Hook（`AccountExecutionGuard.sol`）；赎回四函数不经过 Hook；Hook 地址一次绑定、不可卸载 | T-13,T-14,T-31 | 未赎回账户在 Hook 恒失败时资产无法转出，且没有第三方恢复主体；触发条件限于本项目代码缺陷或依赖永久失效 |
| RSK-14 风控配置错误 | PolicyAdmin 设置过低或错误 denylist，或误调限额 | 过度拒绝或错误允许 | Policy update delay、旧策略继续生效、限额变更不清空窗口累计值（避免调参重复发放额度）、`resetWindow` 独立且带事件、事件和 manifest | T-19,T-22d,T-28 | 配置人/Owner 仍可犯错；规则不具备价格语义；PolicyAdmin 可显式 `resetWindow` 提前发放额度，属治理信任边界 |
| RSK-15 依赖组件失效 | EntryPoint/Bundler/Token/RPC 不可用 | 可用性、操作延迟 | 将服务依赖与资产规则分离；允许链上复核 | T-22a,T-22b,T-22c,部署验收 | 当前工程不提供备用 Bundler/恢复服务 |
| RSK-16 未知 selector 伪装 | 攻击者构造 ABI 短数据或相似 selector | 未解析操作绕过计量 | 长度、selector、mode、目标和返回行为全部 fail-closed | T-03,T-04,T-09 | 支持面固定为当前白名单；未知 selector 永久拒绝 |
| RSK-17 模块回调阻塞 | 恶意 `onInstall/onUninstall` 永久 revert | 模块治理 DoS | Protected Hook 不依赖 uninstall；普通模块回调失败整体回滚 | T-10,T-17 | 普通模块误装仍可能阻塞自身卸载 |
| RSK-18 postCheck 上下文复核不足 | 调用者构造可接受的 hookData 或未来扩展依赖 contextHash | Hook 后置语义被误用 | `postCheck` 校验 `account == msg.sender`，并从 hookData 中的完整上下文重新计算 `contextHash`；篡改上下文或 hash 均失败 | T-18,T-23 | postCheck 当前无状态写入；完整性证明仅覆盖 Hook 生成并由账户原样传递的上下文 |
| RSK-19 EntryPoint 错误绑定 | 构造器或部署配置传入非 canonical/无代码地址 | EntryPoint 信任边界错误，可能获得账户入口权限 | Account/Factory 构造器、部署脚本和 Fork fixture 统一要求 v0.7 canonical 地址及代码 | T-27、部署验收 | canonical 地址和外部合约仍属于目标网络信任边界 |

## 3. 信任边界与安全结论

### 3.1 账户内核

账户内核是最强边界。若内核本身存在任意未受保护的 call、fallback、代理升级或自调用漏洞，单个 Hook 不能补救。因此当前实现只接受已编码的执行 mode，并采用不可升级部署；构造器还拒绝非 canonical 或无代码的 EntryPoint，避免把任意地址纳入最高信任调用者。源码没有 fallback 函数，资产执行入口集中在 `executeUserOp`、`execute` 和 `executeFromExecutor`。

### 3.2 Validator 与入口

`OwnerValidator` 是按账户映射 Owner 的共享模块；它只校验 `userOp.sender` 和 ECDSA/ERC-1271 签名，不处理 nonce，也不执行目标调用。nonce 唯一性依赖 ERC-4337 EntryPoint。账户在 `validateUserOp` 中只接受 EntryPoint caller，并将验证委托给当前 Validator；Validator 返回的 `validationData` 由 Account 透传给 EntryPoint v0.7，由 EntryPoint 解释签名结果、有效期和 Aggregator 语义。当前 OwnerValidator 对有效签名返回 `0`，对签名不匹配返回 `SIG_VALIDATION_FAILED`（`1`）；账户、EntryPoint 和测试替身均不得把该值当成成功执行许可。EntryPoint、账户和 Validator 的调用链必须作为一个整体做集成测试。

### 3.3 RiskControlHook、策略与批量

RiskControlHook 是外部合约，既可能被恶意实现，也可能因错误配置拒绝服务。当前 PolicyManager、DenylistPolicy、AmountLimitPolicy 和 FrequencyLimitPolicy 是独立部署合约；Hook 只负责上下文解析、治理 selector 白名单、赎回旁路和策略调用，不拥有资产权限。批量执行按子调用顺序通过 PolicyManager 调用三个策略，交易失败时依赖 EVM 原子回滚，不是先汇总后执行。

旁路判定不在 Hook 内部单独成立：`AccountExecutionGuard._executeWithRisk` 先读账户侧 `isRiskBypassed()`（`redemptionState == Redeemed`），旁路成立时完全不调用 Hook。因此“策略/配置层恒拒”可以通过赎回救回，“Hook 自身每次 revert”也只影响未赎回账户——已赎回账户的转账不依赖 Hook 是否可用。代价是未赎回账户在 Hook 恒失败时确实无路可出，且没有第三方恢复主体，该残余风险记录在 RSK-13b。

旁路的范围必须与准入分开陈述：赎回放开的是“要不要检查策略与目标是否合规”，而不是“允许什么形状的调用”。形状准入在账户侧无条件执行，因此已赎回账户仍然只能发起 ETH 转账与 ERC-20 `transfer`，外加白名单内的治理 self-call；`approve`、`transferFrom`、NFT 与任意协议调用在赎回前后都被拒绝。这一划分见 ADR-021 与 INV-19。

### 3.4 Owner 与时间锁

Owner 具有高权限。时间锁提供的是可观察窗口和延迟，而不是私钥失陷后的绝对安全；这一点属于项目交付时的信任假设。

## 4. 安全审查门槛

本版本安全结论基于 P0 不变量测试、所有执行入口测试、Reentrancy/恶意 Token 测试、存储隔离检查、固定依赖和 Mainnet Fork 回归。外部审计属于独立的第三方服务，不纳入本项目代码交付结论。

## 4. 攻击面到源码的分层映射

| 层级 | 当前源码边界 | 主要检查点 | 首要风险 |
| --- | --- | --- | --- |
| Account | `GuardedSmartAccount` 的初始化、入口、执行、模块和赎回状态机 | `initializer`、`ModuleLifecycleGuard`、`_isExecutionCaller`、`_executeWithRisk` | 自调用/批量入口遗漏、初始化绑定错误 |
| Validator | `OwnerValidator` 的账户到 Owner 映射与 ECDSA 校验 | `onInstall`、`validateUserOp`、低半阶签名检查 | 账户映射错配、EntryPoint 集成错误 |
| Hook/Policy | `RiskControlHook`、`PolicyManager` 和三个独立策略的 canonical context、denylist、policy、pending update | `preCheck`、`_checkPolicies`、`checkBatch`、policy delay | selector 解析遗漏、策略调用顺序、统计回滚或配置错误 |
| Governance/Redemption | Account 内部的模块保护和四态赎回状态机 | `installModule`/`uninstallModule`、`completeRedemption` | 保护 Hook 被旁路、时间边界错误 |
| Storage/External | Account、Hook、PolicyManager、三个策略、Validator 的普通 Solidity storage，以及 EntryPoint、Token、目标合约 | 状态隔离行为、外部调用失败、恶意目标 fixture | 依赖版本、编译布局和外部行为变化 |

## 5. 风险状态标记

| 状态 | 含义 | 当前项目实例 |
| --- | --- | --- |
| 已验证控制 | 源码路径有明确检查，并有对应动态测试记录 | Hook 受保护卸载、非 Redeemed 旁路、固定窗口计数、赎回后调用形状准入 |
| 本版本已验证范围 | 非 Fork 176 个测试通过，覆盖 canonical EntryPoint、账户部署、UserOperation、模块、赎回、风控、Hook 故障旁路、赎回后形状准入与多账户路径；Fork 套件在 `test/fork/` 中，已在本机以 Mainnet 区块 26630584 重跑并通过（需注入 RPC） | 外部审计、真实广播和未纳入支持矩阵的 Token/DeFi 语义属于交付范围之外 |
| 残余风险 | 即使测试通过仍由权限模型或外部依赖保留 | Owner 私钥失陷、EntryPoint/Bundler/Token 可用性、不可升级修复成本 |
