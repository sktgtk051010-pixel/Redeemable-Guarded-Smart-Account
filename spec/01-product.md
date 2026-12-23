# 项目产品规约

## 1. 文档定位

本文是《基于 EIP-4337 + ERC-7579 的可赎回刚性风控智能账户》的产品与工程规约主文件。本文描述完整系统的工程边界、当前源码实现和验收口径；接口、状态机、不变量、威胁和测试细节分别见本目录其他规约。实现状态与最近一次动态验证结果以 [`./08-test-plan.md`](./08-test-plan.md) 第 9 节为准；外部审计和生产发布不因本地测试通过而自动成立。

## 阅读入口

**项目概述**：本项目设计并实现一种基于 ERC-4337 与 ERC-7579 的模块化智能账户风控方案，在明确安全假设和支持范围内平衡交易限制与账户所有者自主退出能力。

**核心问题**：如何让受保护资产操作在所有已支持执行入口上经过链上 Hook 校验，同时防止普通模块治理路径即时移除风控，并保留经过时间锁的 Owner 退出流程。

**项目目标**：实现可部署、可运行、可测试、可维护的账户、Factory、Validator、RiskControlHook、独立策略、模块治理和赎回治理组件，并记录可复现的依赖、存储、测试和发布信息。

**核心功能**：ERC-4337 v0.7 UserOperation、ERC-7579 模块接口、denylist、单笔限额、固定窗口交易频次、最小权限隔离、受保护模块生命周期、时间锁赎回和安全不变量测试。

**当前架构约束**：不可升级账户内核；单一强制 RiskControlHook 编排三个独立策略；只支持可解析的 ETH/有限 ERC-20 转账；拒绝 delegatecall、未知 selector 和复杂 token 语义；Executor 只有经账户治理安装后可用；只有 `Redeemed` 可逻辑旁路。

**验证状态**：当前 `src/` 已有核心合约并通过 `forge build`；非 Fork 回归为 177 passed、0 failed、0 skipped（43 个 suite），`forge fmt --check` 通过。Fork 套件在 `test/fork/` 中，已在本机以 Mainnet 区块 26630584 重跑并通过（需注入 RPC）。源码过滤后的覆盖率为 98.60% lines、96.15% statements、80.56% branches、100% functions。真实广播和外部审计属于项目代码交付范围之外，命令与结果记录见 [`./08-test-plan.md`](./08-test-plan.md)。

**阅读顺序**：先读本文，再读 [`./02-system-architecture.md`](./02-system-architecture.md)、[`./03-module-spec.md`](./03-module-spec.md)、[`./04-permission-invariants.md`](./04-permission-invariants.md)、[`./05-risk-security-spec.md`](./05-risk-security-spec.md)、[`./06-tradeoff-decision.md`](./06-tradeoff-decision.md)、[`./07-storage-version-spec.md`](./07-storage-version-spec.md)、[`./08-test-plan.md`](./08-test-plan.md) 和 [`./09-roadmap.md`](./09-roadmap.md)。

## 2. 项目定位

这是一个面向实际开发、部署验证和持续维护的安全工程项目。它不是审计报告或任何资产安全保证。项目名称中的“刚性风控”只表示：在明确的账户实现、执行入口、资产类型和安全假设下，受保护资产操作必须进入 Risk Hook；“可赎回”只表示 Owner 可发起经过时间锁的逻辑旁路流程。

## 3. 要解决的问题

在模块化智能账户中，交易限制若只存在前端或服务端，可能因服务故障、错误集成或未覆盖入口而失效；若模块可被即时卸载，账户控制权被短时滥用时，安全模块可能被快速移除。本项目拟用单一强制 Hook、受限调用形状和 Owner 时间锁赎回回应这些问题。

正式 Problem Statement 见 [`../docs/05-painpoint-summary.md`](../docs/05-painpoint-summary.md)。

## 4. 目标用户与场景

| 用户 | 典型场景 | 需要的能力 |
| --- | --- | --- |
| 账户开发者 | 基于规约实现账户和模块 | 可直接映射到接口、事件、错误和存储 |
| 安全工程人员 | 复核执行入口是否可绕过 | 不变量、失败路径、信任假设 |
| 维护与发布人员 | 管理版本、部署和回归验证 | Release Manifest、测试结果和变更记录 |
| 受限资产账户用户 | 小额 ETH/有限 ERC-20 支出 | denylist、单笔限额、固定窗口频次 |

## 5. 设计原则

1. **先枚举边界，再提供能力**：未知 selector、delegatecall、未配置 token 和不支持的 execution mode 默认失败。
2. **职责分离**：Validator 验签，Risk Hook 校验规则，账户治理控制模块和赎回，Hook 不得转移资产或改变所有权。
3. **强制路径唯一**：普通执行、UserOperation、批量执行和 Executor 入口必须汇入同一账户内部执行函数。
4. **退出可观察但不即时生效**：赎回完成前 Hook 仍然有效，完成后采用逻辑旁路，不依赖不可信 Hook 自愿卸载。
5. **失败不计账**：当前执行路径只支持 fail-on-error 单笔/批量；整个交易 revert 时预更新的计数随交易回滚。
6. **版本可复现**：锁定 Solidity、EntryPoint、Foundry 和部署清单；若接入 OpenZeppelin 或官方 account-abstraction 源码，也必须固定版本，不使用浮动依赖作为安全依据。

## 6. 核心能力与验收目标

- ERC-4337 v0.7 `PackedUserOperation` 入口。
- ERC-7579 Validator、Hook 和基本模块生命周期接口。
- Risk Hook：收款地址 denylist、ETH/有限 ERC-20 单笔限额、固定窗口金额和次数限频（限额变更立即生效但不重置已用额度，重开窗口需显式 `resetWindow`）。
- 只支持 canonical single call 和 fail-on-error batch call；拒绝 delegatecall、staticcall、try-mode 和未知调用形状。
- PolicyAdmin 延迟配置规则；配置在等待期结束后才生效。
- Owner 主动发起、取消或完成的赎回状态机。
- 普通 Solidity storage 与明确的状态归属/账户 mapping 隔离；当前工程不使用 ERC-7201、代理、clone、delegatecall 或 ERC-1967。

## 7. 当前工程范围

### In Scope

- 一个不可升级的 `GuardedSmartAccount` 账户内核，集成执行、模块治理和赎回状态。
- 一个 `GuardedAccountFactory`，使用 CREATE2 确定性部署并在同一交易中完成初始化。
- 一个 `OwnerValidator`（ERC-7579 Validator）用于按账户隔离的 ECDSA Owner 签名。
- 一个 `RiskControlHook`，负责 canonical context、赎回旁路和策略编排入口。
- 一个 `PolicyManager` 以及独立的 `DenylistPolicy`、`AmountLimitPolicy`、`FrequencyLimitPolicy`。
- 账户内置的 `RedemptionManager`/`RedemptionTimelock` 逻辑，状态为 Active、RedemptionPending、Redeemable、Redeemed；它们是 Account 继承的内部组件，不是独立部署的 Governance 合约。
- `ExecutionDecoder` 负责 execution mode、packed single call 和 batch 数据解析。
- `AccountInterfaces` 负责 ERC-4337 v0.7、ERC-7579、ERC-20 和账户状态交互接口。
- ETH 直接转账和白名单 ERC-20 `transfer(address,uint256)` 的规则检查。
- 单元、集成、UserOperation、模糊、不变量、重入和失败路径测试计划。

### Out of Scope

- 生产部署、外部审计、正式形式化验证和安全保证。
- 任意 ERC-20、ERC-721/1155、DEX/Bridge/Aggregator、代币回调语义。
- 自定义 Paymaster、Bundler、跨链消息、社交恢复、多签恢复和硬件钱包适配。
- 允许任意 Executor、Fallback、delegatecall、可失败批量执行和任意升级代理。
- 完整钱包前端、Bundler、Paymaster 和账户工厂服务；这些不是账户内核安全边界。

### 7.1 逻辑职责与实际源码映射

| 目标逻辑职责 | 当前源码归属 | 状态 | 说明 |
| --- | --- | --- | --- |
| GuardedSmartAccount / AccountExecutionGuard | `account/GuardedSmartAccount.sol` + `account/AccountExecutionGuard.sol` | 已实现；非 Fork 回归通过 | `execute`、`executeUserOp`、`executeFromExecutor` 汇入同一 `_executeWithRisk`。 |
| GuardedAccountFactory | `account/GuardedAccountFactory.sol` | 已实现；非 Fork 回归通过 | CREATE2 地址计算、canonical 模块绑定、原子初始化和重复地址处理。 |
| OwnerValidator | `validators/OwnerValidator.sol` | 已实现；非 Fork 回归通过 | 共享 Validator 按账户保存 Owner，执行 ECDSA 与 ERC-1271 校验。 |
| RiskControlHook | `hooks/RiskControlHook.sol` | 已实现；非 Fork 回归通过 | `preCheck`/`postCheck`、治理 selector 白名单、策略编排和 Redeemed 旁路。 |
| PolicyManager | `policies/PolicyManager.sol` | 已实现；非 Fork 回归通过 | 固定策略组合、账户注册、延迟配置、权限和批量策略调用。 |
| DenylistPolicy | `policies/DenylistPolicy.sol` | 已实现；非 Fork 回归通过 | 目标、资产和收款方 denylist。 |
| AmountLimitPolicy | `policies/AmountLimitPolicy.sol` | 已实现；非 Fork 回归通过 | ETH/ERC-20 原始单位的单笔与窗口金额。 |
| FrequencyLimitPolicy | `policies/FrequencyLimitPolicy.sol` | 已实现；非 Fork 回归通过 | 账户/资产固定窗口次数。 |
| RedemptionManager / RedemptionTimelock | `redemption/RedemptionManager.sol` + `redemption/RedemptionTimelock.sol` | 已实现；非 Fork 回归通过 | `initiate/cancel/mature/completeRedemption`，不依赖 Hook 卸载回调。 |
| ModuleLifecycleGuard | `governance/ModuleLifecycleGuard.sol` | 已实现；非 Fork 回归通过 | Account 继承并实际调用模块类型、Owner/self、受保护 Hook 检查。 |
| Storage ownership | 各所属合约直接声明普通 struct/mapping 状态 | 已实现并通过行为测试 | 独立合约天然拥有独立 storage；共享模块以 account 为 mapping key 隔离状态。 |
| EntryPoint / Bundler | 外部依赖 | 未由本仓库实现 | 只定义 v0.7 交互接口，不复制 EntryPoint。 |

### 7.2 当前实现与验证状态

- `forge build` 已使用 Solidity 0.8.27 成功完成。
- `forge fmt --check` 通过。
- `forge test` 的非 Fork 范围已覆盖单元、集成、e2e、fuzz、invariant 和安全测试，共 177 个用例通过；Fork 套件已在本机以 Mainnet 区块 26630584 重跑并通过（需注入 RPC），历史结果见 [`./08-test-plan.md`](./08-test-plan.md)。
- 当前源码没有 Upgrade 合约；账户、Hook、PolicyManager、策略、Validator 和 Factory 均为不可升级部署。赎回与模块治理是 Account 内部继承的真实组件，不是独立部署的资产控制主体。

## 8. 安全假设

1. EntryPoint v0.7 必须是项目锁定的 canonical 地址且存在链上代码；账户/Factory 构造器、部署脚本、Fork fixture 和 Release Manifest 必须保持一致。
2. Solidity/EVM 执行环境遵循目标网络语义，部署私钥和配置密钥管理不在本项目内。
3. Owner 签名验证模块本身正确；Owner 私钥失陷后攻击者可能发起赎回，时间锁只提供观察窗口。
4. PolicyAdmin 不具备账户资产转移、模块治理或 Owner 替换权限；其失陷的主要影响是规则错误/拒绝服务。
5. 对已支持的 ERC-20，项目只依赖其 `transfer` 返回值按 ERC-20 兼容约定工作；非标准 token 不纳入安全结论。

## 9. 非目标

本项目不证明“绝对安全”“不可破解”“私钥泄露后资产必然追回”，不声称首创，也不把链上规则执行等同于没有任何链下依赖。Hook 的可用性和规则配置错误仍可能造成拒绝服务或用户损失。

## 10. 关键验收标准与当前状态

| 编号 | 标准 | 验证依据 |
| --- | --- | --- |
| A-01 | Active、RedemptionPending、Redeemable 状态下的所有受支持资产出口都通过 Risk Hook；未知入口失败 | INV-01、T-01/T-02/T-05 |
| A-02 | denylist、单笔限额、固定窗口金额/次数按统一单位执行；窗口中途调参不重复发放额度 | INV-02/10、T-06a–T-06c/T-07/T-08/T-28 |
| A-02b | 限额配置按策略段独立提交：调整金额不覆盖频率配置、反之亦然；启用开关只能由整体入口改写；同一资产或同一名单目标的待生效配置不可被二次排队覆盖 | INV-10、T-29/T-30/T-32 |
| A-03 | 普通卸载、自调用、批量和未授权 Executor 不能解除 Hook | INV-04/05/07、T-10/T-11/T-12 |
| A-04 | 赎回在等待期内仍强制风控，到期后只能通过 Owner 完成逻辑旁路 | INV-08、T-13/T-14/T-15 |
| A-05 | 状态布局、依赖版本和部署参数可复现（布局见 07 第 2、5 节，依赖与构建锁定见 07 第 8 节，Manifest 字段见 07 第 9 节与 T-26b；模拟环境下的部署参数可复现见 T-26a） | [`./07-storage-version-spec.md`](./07-storage-version-spec.md)、T-26a/T-26b |

本地构建、单元/集成/e2e/fuzz/invariant、Mainnet Fork 和源码过滤后的 coverage 已记录在 [`./08-test-plan.md`](./08-test-plan.md) 第 9 节；真实广播和外部审计属于代码交付范围之外。

## 11. 规约文件导读

- [`./02-system-architecture.md`](./02-system-architecture.md)：组件关系、时序、数据流和信任边界。
- [`./03-module-spec.md`](./03-module-spec.md)：拟实现组件、接口、错误、事件和规则语义。
- [`./04-permission-invariants.md`](./04-permission-invariants.md)：权限约束和全局不变量。
- [`./05-risk-security-spec.md`](./05-risk-security-spec.md)：威胁模型、缓解方案和残余风险。
- [`./06-tradeoff-decision.md`](./06-tradeoff-decision.md)：架构决策记录。
- [`./07-storage-version-spec.md`](./07-storage-version-spec.md)：存储、依赖和发布可复现性。
- [`./08-test-plan.md`](./08-test-plan.md)：完整验证记录，包含测试编号、当前实际结果和交付边界。
- [`./09-roadmap.md`](./09-roadmap.md)：分阶段实现、验证和发布计划。
