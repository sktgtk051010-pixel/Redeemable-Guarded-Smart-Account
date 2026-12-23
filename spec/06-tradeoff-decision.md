# 架构决策记录（ADR）

本文记录当前工程架构的选择。每条决策都可在实现阶段通过新 ADR 修订，但修改必须同步更新系统架构、接口、不变量和测试计划。

## ADR-001：自包含实现并保持标准兼容基线

- **背景**：从零实现 ERC-4337、ERC-7579、模块和 Hook 容易把标准边界与业务规则混在一起。
- **备选**：A. 自研完整 Account；B. 接入 OpenZeppelin `AccountERC7579Hooked`；C. 适配 Safe/Kernal/Nexus。
- **采用**：当前源码采用自包含的 ERC-4337 v0.7/ERC-7579 语义实现，并保持与目标接口兼容；账户内核不导入 OpenZeppelin 账户基类。
- **理由**：仓库当前依赖目录没有可复核的 OpenZeppelin/account-abstraction 接入，直接声明“复用基类”会与源码不一致。自包含实现先固定当前审查边界，后续可通过独立适配分支接入标准库。
- **限制**：账户内核、EntryPoint 兼容性和模块语义由项目自身的集成测试与安全说明承担；接口兼容不等于库级安全保证。
- **安全影响**：依赖面较小，但自研内核的代码量和错误责任更高。
- **重新评估**：若要接入 OpenZeppelin，必须先锁定版本、完成 API smoke test、迁移存储/事件/错误差异并新增集成测试。

## ADR-002：固定 ERC-4337 EntryPoint v0.7

- **背景**：v0.6/v0.7/v0.8 的 packed UserOperation 和 EntryPoint 行为不同。
- **备选**：支持多个版本；固定 v0.7；直接跟随最新版本。
- **采用**：固定 v0.7，记录 canonical address 和源码版本。
- **理由**：工程范围清晰，便于 ABI、测试和版本复核。
- **限制**：无法直接宣称支持其他版本。
- **安全影响**：减少版本歧义；Account 和 Factory 构造器、部署脚本与 Fork fixture 共同锁定 canonical 地址并要求链上代码，但该单例仍是外部信任边界。
- **重新评估**：若目标网络只支持其他版本，需整套 ABI/集成测试重做。

## ADR-003：Hook 做强制入口，Policy 做规则实现，账户做治理

- **背景**：Hook 适合执行前/后检查，但若拥有模块治理权限，会形成权限提升链。
- **备选**：Hook 直接治理；Validator 负责限额；账户治理与 Hook 分离。
- **采用**：账户内核负责 Owner/模块/赎回；RiskControlHook 负责 canonical context、治理 selector 和旁路；PolicyManager 编排三个独立策略，策略只负责各自规则和计数。
- **理由**：把强制执行入口与策略实现分开，策略拥有独立存储和最小调用权限，便于分别测试与替换。
- **限制**：PolicyManager、Hook 和策略之间增加跨合约调用与部署编排，必须验证唯一调用者和回滚边界。
- **安全影响**：Hook 不能自救安装或卸载；回调风险更易隔离。
- **重新评估**：未来多 Hook 链需要重新定义每个 Hook 的治理能力。

## ADR-004：逻辑旁路而非赎回时自动卸载

- **背景**：标准模块卸载可能调用不可信 Hook 的 `onUninstall`，回调失败会阻塞退出。
- **备选**：等待后卸载；等待后逻辑旁路；两者同时自动执行。
- **采用**：等待后只把账户状态置为 Redeemed，Hook 保留但返回允许。
- **理由**：退出不依赖 Hook 自愿配合，也保留模块生命周期可观察性。
- **限制**：Hook 代码仍在账户模块列表中，未来物理清理需要另行设计。
- **安全影响**：不能通过普通 uninstall 旁路；旁路条件集中在账户状态机。
- **重新评估**：若经过审计能证明回调无风险，才考虑可选物理卸载。

## ADR-005：固定窗口限频而非滑动窗口

- **背景**：滑动窗口更平滑，但需保存更多历史或环形结构。
- **备选**：每笔时间差；固定窗口；滑动窗口。
- **采用**：按 `account + asset` 的固定窗口，保存起点、累计金额、次数。
- **理由**：规则易解释、易 fuzz，Gas 和存储结构可控。
- **限制**：窗口边界可能产生突发额度；不表达日历日或跨链累计。
- **安全影响**：状态模型可解释，减少历史状态攻击面。
- **重新评估**：真实用户研究显示固定边界不可接受时，新增模型和验证证明。

## ADR-006：ETH + 有限 ERC-20，而非通用资产解析

- **背景**：任意 token、Router、NFT 和回调语义无法仅靠 selector 推导真实资产效果。
- **备选**：只支持 ETH；支持 ETH 与白名单 ERC-20 transfer；通用资产/协议解析。
- **采用**：ETH + 配置 token 的 `transfer(address,uint256)`，按最小单位计量。
- **理由**：覆盖限额、denylist 和 batch，同时保留可验证边界。
- **限制**：不支持 transferFrom、fee-on-transfer、rebase、ERC-777、NFT、DEX 等。
- **安全影响**：覆盖面下降，减少语义误判。
- **重新评估**：每增加一种资产类型，都必须新增解析器、威胁模型和测试。

## ADR-007：不可升级内核

- **背景**：升级便于修复，但可以直接替换强制 Hook 路径。
- **备选**：UUPS/Transparent Proxy；不可升级；只升级模块。
- **采用**：当前账户和 Hook 不可升级；升级不属于当前交付范围。
- **理由**：让不变量依赖的代码地址和存储布局固定。
- **限制**：部署后错误修复困难，需时间锁退出作为有限恢复路径。
- **安全影响**：降低升级绕过，但不能消除初始化/依赖漏洞。
- **升级边界**：生产级修复能力若采用升级方案，应单独引入 ERC-1967、升级治理和迁移审计；当前交付版本保持不可升级。

## ADR-008：采用普通 Solidity storage 与明确状态归属

- **背景**：需要明确账户、Hook、Validator、PolicyManager 和策略的内部状态边界，同时移除不必要的自定义槽位和 accessor 代码。
- **备选**：普通 Solidity storage；ERC-7201 命名空间；代理共享实现。
- **采用**：各合约直接声明普通变量、struct 和 mapping；共享模块以 `account` 作为一级 mapping key；不使用自定义 storage slot、代理或 clone。
- **理由**：当前账户不可升级且合约边界清晰，普通编译器管理的 storage 更容易审阅、编译和行为测试。
- **限制**：合约布局变更不能原地升级；需要重新部署并在发布清单中记录编译器、依赖和字节码。
- **安全影响**：减少手写槽位和内联汇编风险，但必须持续验证权限、账户 key 和跨账户隔离。
- **重新评估**：只有未来明确引入代理或复杂可升级继承树时，才另行评估标准槽位方案并新增 ADR。

## ADR-009：单阶段时间锁与公开成熟函数

- **背景**：需要明确 Pending、Redeemable、Redeemed，且避免 keeper 成为信任主体。
- **备选**：只有完成函数推导状态；独立成熟函数；独立取消治理。
- **采用**：公开 `matureRedemption` 只记录到期状态；Owner 才能 complete/cancel；complete 也可内部成熟。
- **理由**：状态可观察、无 keeper 信任、状态机可测试。
- **限制**：事件成熟可能延迟到有人调用；Owner 仍是单点高权限。
- **安全影响**：到期前不能旁路，重复操作有明确失败。
- **重新评估**：引入 Guardian/多签时再设计取消和完成的角色矩阵。

## ADR-010：操作接口与前端边界

- **背景**：工程核心是合约边界，不是钱包产品运营。
- **备选**：完整钱包；CLI/脚本；只读运维面板与可复现操作脚本。
- **采用**：先提供 ABI、部署脚本和操作脚本，能够复现安装、配置、违规交易和赎回；资产执行和密钥管理前端不属于合约发布边界。
- **理由**：把合约操作、事件审计和安全测试与产品交互层解耦。
- **限制**：用户体验、错误提示和密钥管理不完整。
- **安全影响**：减少前端误导，但操作脚本和 ABI 不等同于生产钱包产品。
- **重新评估**：进入测试网验证阶段后，再评估只读面板、事件时间线和签名器集成。

## ADR-011：单 Hook 编排独立策略模块

- **背景**：目标架构包含 PolicyManager、DenylistPolicy、AmountLimitPolicy 和 FrequencyLimitPolicy，但账户标准执行路径只绑定一个 Hook。
- **备选**：为每类规则部署独立模块；在一个 Hook 内按职责拆分内部函数和存储；让 Hook 动态注册任意策略。
- **采用**：当前由 `RiskControlHook` 作为唯一 ERC-7579 Hook，调用固定地址的 PolicyManager；PolicyManager 再调用三个独立策略，并且不开放运行时替换实现。
- **理由**：Hook 生命周期和 canonical context 保持单一边界，策略存储和代码职责又能独立审查。
- **限制**：跨合约调用增加 Gas 和回滚面；策略实现地址由 PolicyManager 构造时固定。
- **安全影响**：策略不能获得账户治理权限，单个策略故障会造成拒绝服务但不能直接转移账户资产。
- **重新评估**：若引入多 Hook 或动态策略注册，必须新增组合顺序、授权、迁移和不变量证明。

## ADR-012：固定策略组成，不开放运行时策略注册

- **背景**：动态注册可扩展规则，但会扩大 selector、权限和存储组合空间。
- **备选**：运行时注册策略；部署时固定策略组成；由外部 PolicyManager 编排多策略。
- **采用**：PolicyManager 构造时部署并固定三个策略地址，不提供运行时注册或替换入口。
- **理由**：所有执行形状、策略顺序和权限主体可在源码、权限矩阵和测试矩阵中枚举。
- **限制**：新增策略类型必须升级 PolicyManager/部署新系统，不能由 PolicyAdmin 临时注入。
- **安全影响**：fail-closed 边界更清晰，牺牲运行时扩展性。
- **重新评估**：增加新策略类型时，必须新增模块类型、存储命名空间/权限说明和不变量。

## ADR-013：模块生命周期保护内置于 Account

- **背景**：独立 ModuleLifecycleGuard 可能与 Account 的模块注册表产生双重事实来源。
- **备选**：外部 Guard 合约；Account 内部 caller/地址检查；仅依赖 Hook 拒绝卸载。
- **采用**：当前由 Account 的 `onlyOwnerOrSelf`、模块类型白名单、绑定 Hook 地址和受保护卸载检查共同完成；`RiskControlHook.onUninstall` 作为第二道拒绝。
- **理由**：注册表和权限判断在同一 storage authority 内，避免外部 Guard 与账户状态失配。
- **限制**：Account 内核变更会直接改变生命周期安全边界。
- **安全影响**：减少授权链，但要求对 Account 内核做更严格的审查。
- **重新评估**：引入独立 Guard 时必须定义唯一事实来源、调用顺序和回滚证明。

## ADR-014：赎回状态机内置于 Account

- **背景**：独立 RedemptionManager/RedemptionTimelock 能复用，但会增加跨合约调用和状态同步。
- **备选**：Account 内嵌状态机；独立赎回管理器；由治理合约统一管理多个账户。
- **采用**：当前由 Account 保存四态、时间参数和完成入口；RiskControlHook 只读取紧凑赎回状态 `riskState` 决定是否旁路，完整状态由 `redemptionState()` 提供。
- **理由**：资产执行和旁路条件在同一合约确认，避免管理器与账户状态不一致。
- **限制**：赎回策略不支持独立升级，多账户批量治理不属于当前交付范围。
- **安全影响**：降低跨合约同步风险，但 Owner 是当前完成权限的单点主体。
- **重新评估**：引入 Guardian/多签或批量管理器时，必须重新设计取消、完成和抗 DoS 语义。

## ADR-015：单一存储权威与多账户 mapping 隔离

- **背景**：共享 Validator/Hook 可服务多个账户，必须避免把模块自身 storage 误当成账户 storage。
- **备选**：每个账户独立部署模块；共享模块按账户 mapping 隔离；代理共享实现存储。
- **采用**：当前 `OwnerValidator`、`RiskControlHook`、`PolicyManager` 和三个策略可被多个账户共享部署，分别以账户地址为 mapping 一级 key；Account 自己保存绑定地址和生命周期。
- **理由**：部署成本和模块复用可控，策略运行状态仍按账户隔离，并可由行为测试与编译产物检查。
- **限制**：错误的 account key 或初始化绑定会影响单个账户；共享模块异常可能扩大可用性影响。
- **安全影响**：避免跨账户直接共享 Owner/策略，但必须测试账户地址隔离。
- **重新评估**：引入代理或跨账户策略聚合时，需重新定义存储权威和迁移规则。

## ADR-016：Factory 负责确定性部署与原子初始化

- **背景**：账户初始化必须绑定 canonical Validator、Hook 和 PolicyManager，并避免部署后出现未初始化执行窗口。
- **备选**：补充 `GuardedAccountFactory`；由外部部署器直接部署账户；使用第三方工厂并适配回调。
- **采用**：`GuardedAccountFactory` 使用 CREATE2 部署 `GuardedSmartAccount`，constructor 固定 Factory 为 initializer，随后在同一交易调用 initialize。
- **理由**：模块绑定集中在 Factory constructor，初始化和策略注册失败会整体回滚；地址在固定字节码下可预测（`getAddress` 与 `createAccount` 共用同一派生）；同参数重复调用 `createAccount` 返回**已存在账户的地址**而不报错，属幂等语义；参数不同则得到不同 salt 和不同地址，会新建另一个账户而非报错。因此“重复 salt 可检测”具体指“同一地址返回值的回读校验”，不是“重复调用报错”。
- **限制**：Factory constructor 的 canonical 模块地址是部署信任边界；当前不支持 Factory 自身升级。地址预测只在 `implementationBytecodeHash()` 不变时成立（源码或编译参数变化会改变 `creationCode`，从而改变全部预测地址）；`validatorData` 为空时的哈希取 `keccak256(abi.encode(owner))`，与空字节串哈希不同。`createAccount` 无调用者限制，第三方可用同一组参数代创建，结果仍是同一地址、同一 Owner。
- **安全影响**：减少错误绑定和半初始化窗口，但必须在 Release Manifest 记录 Factory、模块地址和参数 hash。
- **重新评估**：若需要批量部署、账户版本并存或升级迁移，新增 Factory 版本路由和独立迁移审计。

## ADR-017：PolicyAdmin 一次绑定且不可轮换

- **背景**：策略配置需要独立于 Owner 的权限主体和延迟生效机制，但当前账户内核不可升级。
- **备选**：初始化时一次绑定；允许 Owner 轮换；增加 Guardian/多签恢复入口；由外部治理合约代理策略管理员。
- **采用**：当前在账户初始化和 PolicyManager 注册时绑定 `PolicyAdmin`，不提供运行时轮换或恢复接口。
- **理由**：减少管理员变更入口，避免通过管理员轮换改变策略权限边界；PolicyAdmin 只管理延迟策略，不获得账户资产执行、模块治理或赎回权限。
- **限制**：PolicyAdmin 丢失会导致策略无法继续排队、执行或取消；错误或恶意配置可能造成拒绝服务。该地址不能在当前部署中自助恢复或轮换。
- **安全影响**：这是治理可用性和运维恢复约束，不等同于 PolicyAdmin 可以直接盗取账户资产；部署必须使用预先验证且具备恢复能力的治理地址。
- **轮换边界**：Owner/Guardian/多签权限、延迟、取消窗口、旧管理员 pending 更新处理和抗 DoS 测试属于独立治理设计，不能仅增加一个无延迟 setter。

## ADR-018：限额配置与窗口状态分离，窗口到期时刻在开窗时固定

- **背景**：`AmountLimitPolicy` / `FrequencyLimitPolicy` 曾用 `windowStart + windowSeconds` 在每次检查时现算到期时刻，并在 `set*Policy` 中把窗口起点重置为当前时间、清零累计值。结果是窗口中途调参等价于重新发放额度：已用 90、上限 100 的窗口把上限调到 150 后可用额度变成 150 而不是 60；把上限收窄到 50 反而还能再花 50；把 `windowSeconds` 改小则会立刻判定过期，形成第三条“清零”通道。
- **备选**：A. 保持现状并把“调参即重置”写成契约；B. 限额更新只在当前窗口结束后生效；C. 立刻生效但保留累计值，并把到期时刻在开窗时固定为绝对时间戳。
- **采用**：C。`AmountPolicy` / `FrequencyPolicy` 保存 `windowEnd`，开窗时写入 `block.timestamp + windowSeconds`；`set*Policy` 只覆盖 `enabled`、单笔/窗口上限、`maxTxCount`、`windowSeconds`，不触碰 `windowEnd` 和累计值；`windowSeconds` 只在下一次开窗时被读取；清零只能通过 `PolicyManager.resetWindow` 显式触发并发出 `WindowReset`。
- **理由**：限额变更与“重开账本”是两件事，必须分开。A 让窗口上限失去意义；B 牺牲紧急收紧能力（发现异常时无法立即止血），且要在 PolicyManager 已有 pending 机制之上再叠一层时间条件。
- **限制**：收紧到低于已用值时，当前窗口内该资产 fail-closed（`WindowAlreadyExceeded` / `WindowCountAlreadyExceeded`），需要等窗口滚动或显式 `resetWindow`；`resetWindow` 不受 `policyDelay` 约束，属于 PolicyAdmin 的即时权限，必须纳入监控。
- **安全影响**：窗口额度不再能被配置更新重复发放；残余风险转为“PolicyAdmin 可显式调用 `resetWindow` 提前发放额度”，该动作有事件可审计，属于治理信任边界。
- **重新评估**：若要根治“调参时机影响额度”，需要换成按时间衰减的额度模型（token bucket / 滑动窗口），代价是存储与 gas 上升，并与 ADR-005 的固定窗口结论冲突，应作为版本级模型升级单独立项。

## ADR-019：限额配置按策略段拆分入口，待生效配置不接受二次排队

- **背景**：`queueLimitPolicyUpdate` / `executeLimitPolicyUpdate` 曾用同一个 `PolicyInput` 同时写入金额策略和频率策略，因此“只改金额”必然把 `maxTxCount`、`enabled`、频率 `windowSeconds` 一并按输入覆盖；调用方漏填 `maxTxCount` 即写 0，直接让该资产全部转账被拒（`WindowCountExceeded`），属于运维误操作即可触发的可用性缺陷。同时 pending 槽位无 `exists` 检查，第二次排队会静默替换已经公开可见的待生效配置。
- **备选**：A. 保持单结构体，只加“未声明字段不写入”的掩码；B. 拆成按段的输入结构 + 分段入口，`enabled` 只由整体入口改写；C. 拆结构体但每个入口都带自己的 `enabled`。
- **采用**：B。`AmountInput` / `FrequencyInput` 各自不含 `enabled`；`queueAmountPolicyUpdate`、`queueFrequencyPolicyUpdate` 只声明各自段，`queueLimitPolicyUpdate(account, asset, bool enabled, AmountInput, FrequencyInput)` 是唯一的整体配置入口；`PendingPolicy` 记录 `writeAmount` / `writeFrequency` / `writeEnabled`，`execute` 只写已声明的段。三个 queue 入口在已有 pending 时 revert `PolicyUpdatePending`。
- **理由**：A 只是把“漏填即清零”换成“漏设掩码即不写”，API 仍然误导；C 会让两条策略的开关各自可写，很容易配出“金额开、频率关”的矛盾状态，而这个状态的表现就是该资产被 `PolicyMissing` 拒绝、极难排查。B 让“改额度”与“开关风控”成为两种决策、两个入口，误伤在类型层面不可能发生。
- **限制**：接口从 1 个 queue 入口变成 3 个，事件参数携带段标记；需要整体暂停某资产时必须走整体入口并同时给出两个结构体。`enabled == false` 表示该资产不再通过风控检查（不是跳过限额），必须在文档和用户指南中显式说明。待生效唯一性要求运维在替换配置前先 `cancelLimitPolicyUpdate`，多一步但避免静默替换。
- **安全影响**：消除了“调整一条规则导致另一条规则归零”的拒绝服务面，也消除了“收紧配置在延迟窗口内被更宽松配置悄悄替换”的治理面。名单队列随后统一到同一语义：`queueDenylistPolicyUpdate` 在 `(account, target)` 已有待生效项时同样 revert `PolicyUpdatePending`，避免两条同构的延迟队列给出相反行为。残余风险转为 PolicyAdmin 自身的权限信任边界（见 ADR-017）。
- **重新评估**：若将来支持按策略段独立延迟或按策略段审计视图，可在此基础上为每个段引入独立 pending 槽位；但必须保持“段之间不互相写入”这一不变式。

## ADR-020：赎回旁路判定上移到账户侧，不引入摘钩入口

- **背景**：Redeemed 旁路原本只写在 `RiskControlHook.preCheck` 内部，而 `_executeWithRisk` 无条件调用 `preCheck`、没有 try/catch、没有零地址判断。后果是：策略/配置层恒拒可以通过赎回救回（Hook 内部跳过策略），但**Hook 自身每次 revert 时，连已赎回账户也无法转账**，资产永久冻结且无第三方恢复主体（`_riskHook` 一次绑定、无 setter、`onUninstall` 恒 revert）。
- **备选**：A. 只收窄文档，明确“只保证能完成赎回、不保证能转出”；B. 新增 `detachRiskHook()` 不可逆逃生门；C. 把旁路判定上移到账户侧，Redeemed 后完全不调用 Hook。
- **采用**：C。`AccountExecutionGuard` 新增抽象 `_isRiskBypassed()`，`_executeWithRisk` 先判定，旁路成立时不调用 `preCheck`/`postCheck`；`GuardedSmartAccount` 实现为 `RedemptionManager.isRiskBypassed()`（`redemptionState == Redeemed`）。`RiskControlHook` 内部保留同判据分支作纵深。不新增 setter、不新增存储字段。
- **理由**：赎回本来就等于“放弃风控”（ADR-004），把这一既成事实从“依赖 Hook 配合”改为“账户自己执行”，不扩大任何权限面——`Redeemed` 只能由 Owner 走完时间锁到达。B 会在不可升级内核里永久留下一个“零 Hook”放行状态，是这类项目中最贵的风险；A 则让“赎回＝退出”的承诺在 Hook 故障时失效。
- **限制**：旁路判据出现在两处（账户侧 + Hook 侧），必须由测试固化一致性并保持“两处都只认 `redemptionState == Redeemed`”。INV-01 表述收窄为“非 Redeemed 状态下所有出口必须经过 Hook”。未赎回账户在 Hook 恒失败时仍然无法转出，这一残余风险保留在 RSK-13b。
- **安全影响**：不新增可被调用的入口，不改变 Owner/Executor 权限，不改变模块生命周期；Executor 在 Redeemed 后依旧被 `ExecutorDisabledAfterRedemption` 拒绝（旁路只放开 Owner 路径）。
- **重新评估**：若未来支持“赎回后重新纳入风控”或可升级内核，需要重新定义旁路状态与 Hook 重新绑定的语义；当前版本不提供任何重新启用路径。

## ADR-021：调用形状准入放在账户侧，与策略层解耦

- **背景**：ADR-020 把旁路上移到账户侧后，`Redeem` 完成的账户不再调用 Hook。但“这是不是一次账户支持的调用”这一判断原先只写在 `ExecutionDecoder.contextFor` 里，而 `contextFor` 的唯一调用点是 `PolicyManager.checkBatch`，只能经 Hook 到达。于是旁路一成立，形状准入随之消失：已赎回账户可以执行 `approve`、`transferFrom`、任意协议函数、任意非空 calldata，甚至向 `address(0)` 发起带值调用；“只跳过策略”实际变成了“跳过全部准入”。
- **备选**：A. 承认现状，只把支持矩阵与指南改成“赎回后放开任意调用”；B. 把形状准入下沉到解码层，由账户执行路径无条件调用，`contextFor` 改为复用同一份判断；C. 只在账户侧补 `target != address(0)` 一项。
- **采用**：B。`ExecutionDecoder` 新增 `requireSupportedShape`（单笔形状）与 `requireAdmissible`（列表 + 治理 self-call 白名单），`contextFor` 改为调用前者；`AccountExecutionGuard._executeWithRisk` 在 `decodeMemory` 之后、`preCheck` 之前无条件调用 `requireAdmissible`。治理白名单（赎回四函数 + 模块安装/卸载）与 `isGovernanceExecution` 同时集中到 `ExecutionDecoder`，`RiskControlHook` 改为委托，保证两处判据只有一份实现。
- **理由**：准入描述的是“账户支持哪些调用形状”，与“这次调用是否违反策略”是两件事。把它挂在策略层，任何关闭策略的开关都会连带关闭准入（ADR-020 只是暴露了这一耦合）。A 会让“赎回＝退出风控”变成“赎回＝退出受限账户模型”，与 ADR-006（ETH + 有限 ERC-20）和安全矩阵的口径相反；C 只解决销毁式误付，不解决 `approve` 与任意协议调用。
- **限制**：准入必须给治理 self-call 留白名单，否则 Owner 连 `initiateRedemption` 都发不出去——这是本次改动唯一的语义例外，已由 `isGovernanceExecution`（`target == account && value == 0 && selector ∈ 白名单`）表达。准入只覆盖形状，不覆盖资产是否已配置，因此赎回后未配置 ERC-20 仍可转出（这是 ADR-020 的既有结论，保持不变）。合约字节码与 `implementationBytecodeHash()` 随之下变，`getAddress` 预测值全部改变；本次修改发生在部署前，因此无迁移成本。
- **安全影响**：不新增入口、不新增存储、不改变错误类型（复用 `InvalidTarget` / `UnsupportedCallShape` / `ZeroAmount`）。赎回后的可用能力回到“ETH 转账 + ERC-20 `transfer` + 治理 self-call”，Owner 私钥失陷在赎回前也无法借 `approve` 建立长期授权。
- **重新评估**：若将来支持 NFT 或 DeFi，应扩展 `requireSupportedShape` 的白名单而不是重新把准入挂回策略层；届时需要同步更新支持矩阵、`spec/03` §2.3 与 INV-19。
