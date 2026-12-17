# 既有方案对比

## 1. 适用范围与证据等级

本文只比较公开可核查的接口、文档声明和仓库状态。能力标签含义如下：

- **实现**：公开代码或官方 API 在核查时可定位到对应能力。
- **文档声明**：官方文档明确描述，但本文未对部署版本做复现。
- **可扩展实现**：框架提供扩展点，具体能力需由集成方实现。
- **无法核实**：没有足够公开证据，不作正向或负向断言。

核查日期：2026-12-14。

## 2. 横向对比

| 方案 | ERC-4337 | ERC-7579 | Validator / Executor / Hook | 规则配置与执行 | 模块卸载/退出 | 安全模型与约束 | 开源/维护观察 |
| --- | --- | --- | --- | --- | --- | --- | --- |
| Safe + Safe7579 Adapter | 文档声明兼容 | 文档声明为兼容适配 | 适配器作为 Safe Module 与 Fallback Handler；具体 Hook/模块取决于集成 | 模块与账户治理共同决定；Rhinestone registry 可提供模块检查 | Safe 原有治理与适配器约束；本项目不假定其有延时退出 | Safe 账户模型、适配器和模块自身共同构成边界 | Safe 官方文档公开；适配器由 Safe/Rhinestone 维护，版本需单独核实 |
| Rhinestone Module SDK/生态 | 面向 ERC-4337 模块账户 | 以 ERC-7579 模块为核心 | 提供多种模块基类和工具 | 由模块、Registry 或账户集成决定 | 依账户实现；不能把 SDK 当成账户治理 | 模块可组合，但 Hook/Executor 的账户授权仍是关键 | ModuleKit 仓库公开资料标注“不再维护”，新项目需核实 SDK 状态 |
| ZeroDev Kernel v3/v4 | 公开仓库与发布说明支持 | Kernel v3/v4 文档/仓库声明支持 | Validator、Executor、Hook，并扩展 Policy/Signer 等权限模型 | v3 公开说明有策略与签名组合；v4 公开 README 描述 permission | 由 Kernel 的模块治理和权限系统决定；本文不推断延时退出 | 细粒度权限与模块化带来较强表达力，也扩大配置复杂度 | GitHub 仓库公开，版本从 v3 到 v4 演进，必须锁定具体 tag |
| Biconomy Nexus | 公开仓库定位为 ERC-4337 账户 | 公开仓库定位为 ERC-7579 模块化账户 | 仓库包含四类 ERC-7579 模块类型和执行模式 | 由账户、模块及其服务集成共同决定 | 仓库存在升级相关实现；退出语义依版本和治理配置 | 公开仓库和审计目录可供核查，但审计不等于本项目安全证明 | GitHub 公开；具体审计、版本和部署地址需按 release 核对 |
| OpenZeppelin AccountERC7579Hooked | `Account` 构建块面向 ERC-4337 | API 文档明确支持 ERC-7579 | `AccountERC7579Hooked` 支持单一 Hook；验证模块由集成方安装 | 账户实现提供模块生命周期，业务规则需自定义 | 默认模块生命周期不等于时间锁赎回；需由本项目扩展 | 文档明确提示 Hook 重入、恶意 Hook 拒绝服务和回调风险 | 官方文档和代码公开；导入路径带 draft/版本约束，必须锁定依赖 |

## 3. 重点观察

### 3.1 Safe 与 Safe7579

Safe 官方文档说明 Safe7579 Adapter 由 Safe 与 Rhinestone 开发，用 Safe Module 和 Fallback Handler 将 Safe 接入 ERC-7579，并可使用 Rhinestone 模块。该信息支持“适配器路径存在”的结论，不支持“所有 Safe 账户默认具有本项目的黑名单、限额或赎回语义”。

### 3.2 Rhinestone

Rhinestone 公开生态强调 ERC-7579 模块互操作和 Module Registry；其旧 ModuleKit 仓库页面已标注不再维护/保留供参考。本文因此只引用其公开的模块化方向，不把某个 SDK 的维护状态或审计标签转化为本项目的安全结论。

### 3.3 ZeroDev Kernel

Kernel v3 发布说明包含 ERC-7579 Validator、Executor、Fallback、Hook 以及 Policy/Signer 权限组合的描述；当前公开仓库也记录了 v4 的模块类型和 permission 模型。由于 v3/v4 是不同版本，本文不把 v4 的描述倒推到 v3，也不声称 Kernel 提供本项目的可赎回状态机。

### 3.4 Biconomy Nexus

Nexus 公开仓库定位为 Biconomy 的 ERC-7579 模块化智能账户，并在代码/README 中描述 ERC-4337、模块类型、执行模式和升级相关结构。具体部署、审计和服务能力随版本变化，项目集成前必须按 tag、commit 和网络重新核查。

### 3.5 OpenZeppelin

OpenZeppelin 官方文档提供 `AccountERC7579` 和 `AccountERC7579Hooked`。后者支持单一 Hook，默认会围绕账户执行调用 `preCheck`/`postCheck`；文档同时明确指出 Hook 破坏传统 check-effects-interactions 直觉，需防止重入和拒绝服务。该资料可作为工程规约评估账户基线和 Hook 适配方式的外部输入，但不表示本项目已经导入或采用该实现。

## 4. 与本项目的边界

本文不是对上述方案的替代或安全排名。对工程规约的可复用研究启示包括：模块类型要有明确职责、账户执行入口要有授权控制、Hook 生命周期要显式治理。黑名单、固定窗口限频、ERC-20 原始单位计量、逻辑旁路赎回和“不支持未知调用”等具体约束，不能写成竞品的既有事实，应在项目规约中逐项定义并测试。

## 5. 资料链接

对应官方资料和仓库链接集中在 [`./07-references.md`](./07-references.md)，其中包含 Safe、ZeroDev、Biconomy、OpenZeppelin 和 Rhinestone 的核查信息。
