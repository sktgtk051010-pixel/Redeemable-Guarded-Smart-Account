# 标准研究

## 1. 适用范围

本文研究 ERC-4337、ERC-7579 与 ERC-1967，并将 ERC-7201 作为已评估但未采用的候选存储方案。每一节区分标准目标、接口/存储规则、MUST/SHOULD/MAY 语义、已定义与未定义行为、安全注意事项及不能保证的性质。标准结论来自 [`./07-references.md`](./07-references.md) 中的官方资料，核查日期为 2026-12-14。

## 2. ERC-4337：Account Abstraction Using Alt Mempool

### 2.1 标准目标

ERC-4337 在不修改共识层协议的前提下，使用 `UserOperation`、EntryPoint、Bundler、可选 Paymaster 和账户验证逻辑实现账户抽象。EntryPoint 是处理 UserOperation 的链上入口，Bundler 负责收集和提交操作。

### 2.2 核心接口与 v0.7 基线

ERC-4337 v0.7 使用 `PackedUserOperation` 与对应 EntryPoint。官方实现仓库记录的 v0.7 canonical EntryPoint 地址为 `0x0000000071727De22E5E9d8BAf0edAc6f37da032`；本项目在账户和 Factory 构造器中拒绝其他地址或没有合约代码的地址，部署脚本和 Fork fixture 还会再次检查链、地址和代码。

账户至少需要被 EntryPoint 以标准方式调用并完成 UserOperation 验证/执行；具体签名算法、nonce key、执行 calldata 解析和账户初始化由账户实现负责。Paymaster 的存在不应改变账户资产操作的风控路径。

### 2.3 规范语义与实现决定事项

| 层次 | 标准定义/要求 | 交由账户或生态决定的事项 |
| --- | --- | --- |
| UserOperation | 规定操作字段、哈希和 EntryPoint 处理流程；v0.7 区分链下表示和链上 packed 表示。 | 签名格式、验证模块、nonce key 的组织方式。 |
| EntryPoint | 规定验证、执行、费用和存款/质押相关流程。 | Bundler 的服务策略、Paymaster 业务规则。 |
| 账户 | 必须拒绝未授权验证/执行调用，并满足 EntryPoint 的验证约束。 | 交易限额、资产解析、模块治理、Hook 生命周期。 |
| 兼容性 | 版本和部署地址必须匹配。 | 是否同时支持 v0.6、v0.7 或 v0.8。 |

这里的 MUST/SHOULD/MAY 以 EIP 正文和对应版本实现为准；项目规约不能把某一 SDK 的默认行为冒充 ERC-4337 的强制要求。

### 2.4 安全边界

ERC-4337 解决的是账户抽象和 UserOperation 处理，不会自动阻止账户内部的恶意 `call`、错误模块、危险 `delegatecall`、升级绕过或私钥泄露。验证阶段的模拟/内存池规则也不是资产风控规则。账户必须把所有受保护的资产执行路径统一导入自己的检查。

## 3. ERC-7579：Minimal Modular Smart Accounts

### 3.1 标准目标

ERC-7579 通过最小接口规定模块化账户和模块的互操作方式，主要模块类型为 Validator（1）、Executor（2）、Fallback Handler（3）和 Hook（4）。标准还定义账户执行、配置、回退和模块生命周期的基础接口。

### 3.2 核心接口与行为

- 账户执行接口包括 `execute(mode, executionCalldata)`，账户必须有足够的授权控制；不支持的 execution mode 必须 revert。
- Executor 通过 `executeFromExecutor` 执行，账户必须限制为已安装的 Executor 模块。
- 模块需要实现 `onInstall`、`onUninstall` 和 `isModuleType`；生命周期回调失败应 revert。
- Hook 通过 `preCheck(msgSender, value, msgData)` 与 `postCheck(hookData)` 参与执行前后检查。
- Execution mode 编码区分 single call、batch call、staticcall、delegatecall 和执行失败语义；账户可以只支持其中一部分，但必须声明并拒绝其余模式。

### 3.3 MUST / SHOULD / MAY 的含义

ERC-7579 使用 RFC 2119/8174 规范词。核心要点如下：

| 关键词 | 在本项目中的解释 |
| --- | --- |
| MUST / MUST NOT | 实现符合标准所必须满足的接口或行为，例如不支持的 mode 必须失败、模块类型必须匹配。 |
| SHOULD / SHOULD NOT | 标准推荐的互操作或安全行为；如项目偏离，必须在 ADR 中记录理由和测试。 |
| MAY | 可选扩展，不应被其他文档当作所有账户都具备的能力。 |

### 3.4 未定义或交由账户决定的行为

标准不决定 Validator 如何选取、不决定限额算法、不决定谁能安装/卸载模块、不决定 Hook 是否永久启用、不决定赎回/恢复语义，也不定义所有 ERC-20 的安全行为。因此，ERC-7579 兼容不等同于完整安全能力。

### 3.5 安全注意事项

Hook 可能在 `preCheck`/`postCheck` 中重入或永久 revert；模块回调可能阻止卸载；Fallback 授权不足可能导致未授权执行；`delegatecall` 目标不安全可能破坏账户存储。账户对 self-call、批量配置和模块治理必须做额外约束。

## 4. ERC-7201：已评估但未采用的存储方案

### 4.1 候选方案边界

ERC-7201 规定 `@custom:storage-location erc7201:<namespace-id>` 注释和命名空间根槽计算公式。其目标是让工具可识别命名空间，并降低不同逻辑结构在可升级/复杂合约中的存储冲突风险。本项目评估过该方案，但当前不可升级且合约边界清晰，因此不采用它。

Solidity 编译器从 0.8.20 起能够把该 NatSpec 注释纳入 AST，因此本项目将编译器基线锁定在不低于 0.8.20 的具体版本。

### 4.2 能力与边界

ERC-7201 是存储布局约定，不是访问控制、不可变性、升级审批或模块隔离机制。独立合约本来就拥有独立的 storage；不能把合约之间的天然分离错误归功于 ERC-7201。当前项目使用普通 Solidity storage、显式状态归属和共享模块的 account mapping；`src/`、`test/`、`script/` 不包含 ERC-7201 注释、槽位公式或 accessor。

## 5. ERC-1967：Proxy Storage Slots

### 5.1 目标与规则

ERC-1967 定义代理实现地址、管理员地址和 beacon 等标准槽位，降低代理与实现合约之间的存储冲突，并帮助区块浏览器识别代理。典型实现槽为 `bytes32(uint256(keccak256("eip1967.proxy.implementation")) - 1)`。

### 5.2 与 ERC-7201 候选方案的层次区别

ERC-1967 面向代理模式中的代理槽位发现与布局约定；ERC-7201 面向逻辑合约中的命名空间结构。两者可以同时出现，但用途不同；当前项目两者都不使用，也不把普通 Solidity storage 描述成命名空间。

若项目采用不可升级的账户和 Hook 部署，ERC-1967 不承担职责；若引入 UUPS/Transparent Proxy，则必须另行设计升级权限、版本迁移和 Hook 强制性，并将 ERC-1967 槽位、实现地址变化及迁移测试写入发布清单。

## 6. 交叉结论

1. ERC-4337 提供验证/执行入口，ERC-7579 提供模块接口；刚性风控必须作为账户实现之上的自定义约束单独定义。
2. Hook 只有在账户确实把所有受保护执行路径导入 Hook 时才有强制意义。
3. ERC-7201 只是已评估的候选布局约定；当前项目不采用它，普通 Solidity storage 也不负责权限。
4. ERC-1967 在当前不可升级基线中明确不使用，不能把未来可升级性暗含进当前安全结论。
5. 所有未被标准定义的行为必须在 `spec/` 中有一套唯一解释，并由测试计划覆盖。
