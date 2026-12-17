# 资料与引用索引

核查日期：2026-08-21。URL 均指向公开页面；“状态”只表示资料在核查时的公开状态，不表示本项目已集成或验证。

| 编号 | 标题 | 发布组织/维护方 | URL | 类型 | 对应内容 | 核查日期 | 版本/状态 |
| --- | --- | --- | --- | --- | --- | --- | --- |
| [R1] | ERC-4337: Account Abstraction Using Alt Mempool | Ethereum EIPs | <https://eips.ethereum.org/EIPS/eip-4337> | 官方 EIP | UserOperation、EntryPoint、Bundler、Paymaster、验证/执行边界 | 2026-08-21 | Final；版本实现需另行锁定 |
| [R2] | ERC-7579: Minimal Modular Smart Accounts | Ethereum EIPs | <https://eips.ethereum.org/EIPS/eip-7579> | 官方 ERC | 模块类型、execution mode、Hook、安装/卸载、账户接口 | 2026-08-21 | Draft/标准页面状态以官方页面为准 |
| [R3] | ERC-7201: Namespaced Storage Layout（候选，当前未采用） | Ethereum EIPs | <https://eips.ethereum.org/EIPS/eip-7201> | 官方 ERC | 候选命名空间注释、根槽公式、存储布局工具互操作 | 2026-08-21 | Final 页面；不代表本项目使用 |
| [R4] | ERC-1967: Proxy Storage Slots | Ethereum EIPs | <https://eips.ethereum.org/EIPS/eip-1967> | 官方 ERC | 代理 implementation/admin/beacon 槽位 | 2026-08-21 | Final 页面 |
| [R5] | ERC-4337 v0.7 Release | eth-infinitism | <https://github.com/eth-infinitism/account-abstraction/releases/tag/v0.7.0> | 官方代码发布 | EntryPoint v0.7 地址、PackedUserOperation、v0.7 行为变化 | 2026-08-21 | v0.7.0 |
| [R6] | Safe and ERC-7579 | Safe | <https://docs.safe.global/advanced/erc-7579/7579-safe> | 官方文档 | Safe7579 Adapter、Safe Module/Fallback Handler、Rhinestone 模块 | 2026-08-21 | 在线文档 |
| [R7] | Safe ERC-7579 Tutorial | Safe | <https://docs.safe.global/advanced/erc-7579/tutorials/7579-tutorial> | 官方教程 | Safe 与 ERC-7579 模块集成示例 | 2026-08-21 | 在线教程 |
| [R8] | Kernel Releases | ZeroDev | <https://github.com/zerodevapp/kernel/releases> | 官方代码发布 | Kernel v3 ERC-7579、Validator/Executor/Hook/Policy/Signer 描述 | 2026-08-21 | 需按具体 tag 复核 |
| [R9] | Kernel README | ZeroDev | <https://github.com/zerodevapp/kernel> | 官方代码仓库 | Kernel v4 模块类型、权限模型和版本演进 | 2026-08-21 | 公共仓库 |
| [R10] | Nexus | Biconomy | <https://github.com/bcnmy/nexus> | 官方代码仓库 | ERC-4337/7579 账户、模块类型、执行模式和升级结构 | 2026-08-21 | 公共仓库；按 tag 复核 |
| [R11] | Account Modules | OpenZeppelin | <https://docs.openzeppelin.com/community-contracts/account-modules> | 官方文档 | `AccountERC7579`、`AccountERC7579Hooked`、单一 Hook 和模块安装 | 2026-08-21 | 在线文档 |
| [R12] | Account API | OpenZeppelin | <https://docs.openzeppelin.com/contracts/5.x/api/account> | 官方 API | Account、ERC-7579 工具、Hook 风险说明 | 2026-08-21 | 5.x API；导入路径需锁定版本 |
| [R13] | OpenZeppelin Contracts Releases | OpenZeppelin | <https://github.com/OpenZeppelin/openzeppelin-contracts/releases> | 官方代码发布 | 版本变化和 AccountERC7579 兼容修复 | 2026-08-21 | 版本随仓库变化 |
| [R14] | ModuleKit | Rhinestone | <https://github.com/rhinestonewtf/modulekit> | 官方代码仓库 | Validator/Executor/Hook 基类及维护状态说明 | 2026-08-21 | 页面标注 no longer maintained |
| [R15] | ERC-7579 Accounts | ERC-7579 ecosystem | <https://erc7579.com/accounts> | 生态目录 | Kernel、Safe7579、Nexus、Prime、参考实现和 OpenZeppelin 的公开索引 | 2026-08-21 | 生态页面，不作为安全证明 |

## 1. 引用使用规则

- 标准要求优先引用 R1–R4；代码版本和部署地址引用 R5 或具体 release/commit。
- 竞品只使用其官方文档/仓库的可核查表述；没有证据的能力标为“无法核实”。
- 审计报告即使存在，也只说明对应版本和范围，不替代本项目测试或审查。
- 若未来实现采用不同 EntryPoint、OpenZeppelin 或账户版本，应更新本表和 [`../spec/07-storage-version-spec.md`](../spec/07-storage-version-spec.md) 的 Release Manifest。
