# 迭代与交付路线图

## 1. 交付原则

路线图把设计、实现、集成、验证、部署和发布分开。每个阶段的完成标准都有代码、命令、测试或部署证据；没有证据的项归入产品范围之外。阶段完成不等于生产安全，安全结论以实际测试和审查记录为准。

## 2. Phase 1：账户基础架构

任务：

- 固定当前自包含账户基线：`GuardedSmartAccount`、`GuardedAccountFactory`、`OwnerValidator`、分层接口和 `ExecutionDecoder`。
- 明确 ERC-4337 v0.7 / ERC-7579 兼容边界；若接入 OpenZeppelin，另做 API smoke test 与迁移评审。
- 锁定 Solidity、Foundry 和目标 EntryPoint 版本；记录未接入的外部依赖，不把它们写成当前实现。
- 固定 ERC-4337 v0.7 canonical EntryPoint 地址；构造器和部署/Fork 配置同时要求该地址存在链上代码，源码 hash 写入 Release Manifest。
- 搭建 Foundry 工程，确认 `forge build`、`forge fmt --check` 和 v0.7 UserOperation 接口流程。
- 完成 `docs/` 参考资料和 `spec/` 跨文档一致性检查。

阶段门槛：依赖 smoke test、EntryPoint 版本和 canonical 地址确认、空账户初始化/签名验证测试。当前源码已经实现构造器绑定和配置校验，后续仍需按发布清单完成网络级验证。

技术依赖：Solidity 编译器、Foundry、`forge-std`、目标 EVM 网络；OpenZeppelin Contracts 和官方 account-abstraction v0.7 源码仅在后续接入时作为固定版本依赖。

预期交付：可复现的工程初始化、账户/EntryPoint API smoke test、基础部署脚本、initializer 参数校验和版本清单模板。

验收标准：依赖版本能够被命令输出和 lockfile 复核；空账户初始化、签名验证和基础 UserOperation 流程具备实际测试结果；未支持版本明确失败。

主要风险：本地接口与官方 EntryPoint ABI 存在差异；目标网络不支持选定 EVM 版本；依赖浮动导致构建不可复现。

## 3. Phase 2：风控策略系统

任务：

- 实现 RiskControlHook 类型识别、安装回调、canonical context 解析和 Redeemed 旁路。
- 实现 ETH 和有限 ERC-20 `transfer` 规则。
- 实现 PolicyManager、DenylistPolicy、AmountLimitPolicy、FrequencyLimitPolicy 的固定组合、延迟配置和运行计数。
- 覆盖 Account 的普通执行、UserOperation 执行和明确允许的模块路径。
- 对未知 selector、delegatecall、staticcall、复杂 token 和未配置资产 fail-closed。

阶段门槛：T-01–T-09、T-20、T-21a–T-21c 的实际结果；入口覆盖证明与负向测试。形状准入（含赎回后仍被拒绝的形状）由 T-38a–T-38h 单独证明，与策略类用例分开签核。后续若新增治理入口，`ExecutionDecoder` 白名单与 `ShapeAdmission.t.sol` 用例必须在同一提交内同步（义务见 `spec/03` §2.3），否则该入口会被账户侧准入拦掉，本阶段门槛不通过。

技术依赖：已完成的账户基线、ERC-7579 Hook 接口、ERC-20 mock/token fixtures、Foundry unit/integration 测试工具。

预期交付：RiskControlHook、PolicyManager、三个独立策略、账户执行适配层、资产解析器、事件/错误定义和基础集成测试。

验收标准：正常交易成功，denylist/超额/高频/未知调用失败；所有受支持入口都能证明在非 Redeemed 状态下经过 Hook。

主要风险：ERC-20 非标准返回值、批量聚合计量错误、遗漏执行入口、Hook 回调重入或规则配置的单位不一致。

## 4. Phase 3：账户治理与赎回

任务：

- 实现 Active → RedemptionPending → Redeemable → Redeemed 状态机。
- 实现发起、取消、成熟、完成的权限、时间和事件。
- 保护 RiskControlHook 不被普通卸载、自调用和 Executor 移除。
- 实现 PolicyAdmin 延迟配置，区分 Owner、PolicyAdmin、Hook 和 Validator。
- 验证 Hook 永久拒绝服务时，Owner 的逻辑旁路仍不依赖 `onUninstall`。

阶段门槛：T-10–T-19、T-22a–T-22d 的实际结果，状态图与事件日志一致（T-22a 为“不适用”（链下 Bundler，仓内无执行路径），T-22b–T-22d 已验证，证据见 [`./08-test-plan.md`](./08-test-plan.md) §5；四项齐全后方可签核）。

技术依赖：账户治理路径、OwnerValidator、RiskControlHook 状态查询、`block.timestamp` 边界测试和恶意模块 fixtures。

预期交付：赎回治理逻辑、模块生命周期保护、延迟策略变更、状态事件、权限矩阵和状态机集成测试。

验收标准：等待期内不能旁路，普通卸载失败，到期后只有 Owner 能完成逻辑旁路，事件顺序可复核。

主要风险：Owner 权限过宽、时间戳边界错误、模块回调阻塞、PolicyAdmin 与 Owner 配置重合或状态机出现非法回退。

## 5. Phase 4：系统集成

任务：

- 编排 Account、OwnerValidator、RiskControlHook、PolicyManager、三个策略、EntryPoint v0.7、Bundler fixture 和 Token/Target fixture 的端到端路径。
- 验证 `GuardedAccountFactory` 的 CREATE2 地址、canonical 模块绑定、重复 salt 和原子初始化。
- 覆盖 direct owner execute、EntryPoint `handleOps`、account self-call governance、batch execution 和当前拒绝的 Executor 路径。
- 生成部署参数 hash、事件日志和可复现的操作脚本，验证跨账户状态隔离。

阶段门槛：T-01、T-02、T-05、T-11、T-16、T-24 的实际结果。分工固定：**T-24 只提供跨账户存储隔离证据**；入口覆盖与部署参数由 T-27 与 T-26a 负责，事件顺序与链上证据由 T-26b 负责。

技术依赖：Phase 1 的账户基础、Phase 2 的 Hook 规则、EntryPoint v0.7 fixture、部署器、mock Token/Target 和链上日志工具。

预期交付：端到端部署脚本、Account/Validator/Hook 绑定清单、EntryPoint 操作记录、跨账户隔离报告和集成故障复现。

验收标准：每个实际入口都能映射到权限矩阵和测试 ID；初始化只发生一次；错误或回调失败不会留下半初始化状态。

主要风险：EntryPoint 实际 ABI、Bundler 行为、Factory initializer 编排和本地接口不一致；策略跨合约调用、batch/自调用路径遗漏；部署参数与事件记录不同步。

## 6. Phase 5：安全验证

任务：

- 为关键不变量补充 Foundry invariant/fuzz 测试；其余不变量由单元、集成与安全测试分别提供证据，不要求每条不变量各自拥有一个 invariant 套件（逐条口径见 `spec/08` §5 的“T-23 证据边界”）。
- 执行 fuzz、重入、恶意模块、恶意 Token 和目标 revert 测试。
- 做 storage layout/AST、bytecode hash、依赖 lockfile 和构建复现。
- 记录 gas 报告，只陈述实测数据。
- 对关键结论做人工代码审查；外部审计如无预算则明确标记未进行。

阶段门槛：T-23a–T-23c、T-24 完成，P0 用例无未解释失败；如有失败，更新风险清单而不是改写结论。T-23 整体不得作为“INV-01–15 全部成立”的证据，逐条口径见 `spec/08` §5 的“T-23 证据边界”。

技术依赖：Phase 1–4 的合约和测试夹具、Foundry invariant/fuzz 工具、storage layout 输出和 gas report。

预期交付：完整测试报告、失败路径记录、不变量结果、gas 测量、存储布局 diff 和已知残余风险清单。

验收标准：P0 用例无未解释失败；性能只报告真实测量结果；任何未支持行为在测试中明确标为拒绝。

主要风险：测试覆盖遗漏、随机测试不稳定、gas 测量环境差异、存储布局变化未被发现或失败被错误隐藏。

## 7. Phase 6：部署与发布

任务：

- 测试网部署并生成 Release Manifest。
- 执行正常交易、denylist 拒绝、超额拒绝、批量边界、普通卸载失败、赎回等待和 Redeemed 旁路。
- 准备 README、架构图、权限矩阵、状态机和测试结果摘要。
- 整理 gas、fuzz、invariant、失败路径和未覆盖范围。

阶段门槛（待执行）：T-26b 完成后须具备 chain id、合约地址、tx hash、区块浏览器链接、`AccountInitialized`/`ModuleInstalled`/`PolicyAccountRegistered` 事件、复核人与日期、Manifest 终版无 `TBD`（`not-applicable` 只允许出现在 `spec/07` §9.2 的三个字段上）；`owner` 与 `policyAdmin` 必须是部署前确定、且能在 `AccountInitialized` 事件中核对的地址（账户部署后二者不可更换）；T-26a 只证明部署配置正确，不能替代链上发布验收。运行记录不把测试网结果写成生产保证。

技术依赖：已锁定的构建产物、测试网 RPC、部署账户、EntryPoint v0.7、日志工具和 Release Manifest。

预期交付：测试网部署地址、交易 hash、事件记录、可复现端到端操作流程、版本文档和发布清单。

验收标准：T-26b 有链、地址、tx hash、事件和复核记录（T-26a 的 dry-run 输出不计入此项）；版本构建可从 commit 和依赖锁定信息重建。

主要风险：测试网与目标生产链配置差异、部署参数错误、私钥管理不当、文档与实际 ABI/地址不同步。

## 8. 当前支持边界

- 社交恢复、多签/Guardian、独立撤销主体。
- 任意 ERC-20、NFT、DEX、Bridge、Router 和跨链资产行为识别。
- 滑动窗口、USD 计价、价格预言机和跨链累计额度。
- 任意 Executor/Fallback、delegatecall、try-mode 和动态 Hook 链。
- UUPS/Transparent Proxy、ERC-1967 升级流程和状态迁移。
- 自定义 Paymaster、Bundler 服务和完整钱包前端。

## 9. 后续扩展

1. 多签或独立撤销主体，降低单一 Owner 赎回风险。
2. 风险事件告警、链下观察者和可验证的通知流程。
3. 更复杂的资产行为识别与经过审计的协议适配器。
4. 分资产、分目标、分时间段和分角色的限额模型。
5. 多 Hook 兼容/聚合器，并证明顺序、回滚和权限不变量。
6. 经过范围明确的外部安全审计、形式化验证和持续监控。

## 10. 重新评估条件

若 EntryPoint v0.7 停止被目标网络支持、OpenZeppelin Hook API 发生破坏性变化、需要支持复杂 token、需要生产级升级或 Owner 恢复，必须重新开启 ADR 评审，不能仅在现有文档中追加一句“兼容”。
