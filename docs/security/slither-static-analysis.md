# Solidity 项目安全自查与静态分析复核报告

## 1. 报告定位与结论边界

本文是基于当前仓库源码、测试、部署脚本和文档的内部安全自查记录，不是第三方审计报告，也不构成“无漏洞”、资产安全保证或生产部署许可。

本次报告不把 Slither、Forge 通过或覆盖率数字单独当作安全结论，而是结合以下证据进行判断：

- Slither 静态分析命令及其原始结果；
- Forge 编译、非 Fork 测试、Fork 测试和源码过滤后的覆盖率；
- 对账户入口、EntryPoint、Validator、Hook、PolicyManager、三类 Policy、模块生命周期、赎回状态机、回滚、回调和跨账户隔离的人工源码审查；
- 对近期两项工程修改的复核：移除未实现的 Fallback 模块支持，以及消除 Executor 路径中的重复 calldata 解码。

### 本次审查范围

- `src/`：账户、执行守卫、Factory、EntryPoint 配置、Validator、Hook、Policy、模块生命周期和赎回组件；
- `test/`：单元、集成、端到端、安全、Fork 测试和测试替身；
- `script/`：部署和网络配置脚本；
- `lib/`：当前项目实际使用的依赖和测试替身；
- `spec/`、`guide/`、`README.md`：设计承诺与源码、测试结果的一致性。

### 行号与数字的校准口径

本文是一次审查的快照，正文中的源码行号已按 commit `16de41a` 校准，用例与覆盖率数字保留审查当时的记录（非 Fork 134 / Fork 11）。两者都会随提交漂移：引用行号前先确认它是否已被后续提交改变，需要定位时以符号名检索为准（例如 `git grep -n "function contextFor" -- src`），当前回归基线与命令见 `spec/08` §9.1。

## 2. 总体结论

当前项目已经完成了一轮有证据的人工安全自查和 Forge 动态回归：非 Fork 测试 134 个全部通过，Fork 测试 11 个全部通过，格式检查、编译和非 Fork Gas snapshot 检查通过，源码过滤后的覆盖率也已重新记录。随后使用 WSL 中的 Slither 0.11.5 完成了有效源码分析，共识别 36 个合约和 101 个 detector，报告 48 条结果。

此前 Windows Python 3.6.5 环境中的 Slither 0.8.3 输出 `No contract was analyzed`，原因是旧工具链与当前 Foundry 项目不兼容；该结果已经被 WSL 环境中的有效扫描取代。Slither 报告的 48 条结果也不能直接等同于 48 个漏洞，已结合权限、固定地址、回调目标和测试证据逐条分类。`RiskContext.value` 的语义以当前实现的外层账户 `msg.value` 为准，内置策略使用 `context.amount` 进行资产计量；外部回调候选项也已完成当前版本人工归类。

本次没有确认 P0 级资产直接盗取漏洞，也没有确认普通地址可以绕过 Owner、绑定 EntryPoint、Hook 或受保护模块生命周期的路径。这个结论不等价于“项目不存在漏洞”。

## 3. Slither 执行结果

### 3.1 执行命令

```powershell
slither . --compile-force-framework foundry --disable-color
```

### 3.2 Windows 环境：无效分析

| 项目 | 结果 |
|---|---|
| Python | 3.6.5 |
| Slither | 0.8.3 |
| crytic-compile | 0.2.4 |
| Forge | 1.7.1 |
| Slither 输出 | `0 contracts with 78 detectors` |
| Slither 诊断 | `No contract was analyzed` |

### 3.3 WSL 环境：有效分析

WSL 中的版本为：

| Python | Slither | Forge | Slither 来源 |
|---|---|---|---|
| 3.12.3 | 0.11.5 | 1.8.6 | `/home/gintoki/.local/bin/slither` |

使用干净的 Linux PATH，使 Slither 能找到 `/home/gintoki/.foundry/bin/forge` 后执行同一命令，结果为：

```text
INFO:Slither:. analyzed (36 contracts with 101 detectors), 48 result(s) found
```

这证明项目可以被当前版本 Slither 正常编译和分析。WSL 中的 `pip show slither-analyzer crytic-compile` 显示包不存在，是因为 Slither 通过 uv 工具环境安装，不影响 `slither` 命令本身。

本次命令退出码为 `1`，原因是 Slither 发现了 detector 结果；这与“没有分析合约”的失败不同。判断扫描是否有效，应看是否出现 `analyzed (N contracts with M detectors)`，而不是只看退出码。

### 3.4 正确解释

Windows 环境的 Slither 没有获得有效的合约分析输入，因此没有可靠的 detector 结果；WSL 环境已经完成有效分析。前一个结果属于工具链阻塞，不是“扫描结果为零漏洞”。

以下表述禁止出现在项目安全结论中：

- “旧版 Windows Slither 发现零漏洞”；
- “只要命令退出就代表 Slither 已正确分析”；
- “48 条 Slither 结果就是 48 个可利用漏洞”。

当前已经满足“实际分析合约数量大于零”的工具链条件，48 条 detector 结果已完成当前版本人工归类。交付环境采用 WSL/Linux 或等价的 Python、Foundry、Slither 和依赖版本组合。

### 3.5 Slither 结果人工归类

本次 48 条结果主要由以下 detector 产生：

| Detector | 主要位置 | 初步结论 |
|---|---|---|
| `reentrancy-no-eth` | PolicyManager 延迟策略执行、账户模块安装/卸载、RiskControlHook 安装 | 已人工复核；当前固定策略地址、权限校验和回滚条件下没有确认可利用绕过 |
| `reentrancy-benign` | 账户初始化、模块卸载 | 设计上存在外部回调后的状态写入，但当前调用者与受保护模块限制使其更接近候选提示，不应直接当成漏洞 |
| `reentrancy-events` | Factory、初始化、模块生命周期和 PolicyManager | 事件在外部调用后发出；不直接改变权限或资产安全结论，需关注事件与状态提交顺序 |
| `uninitialized-local` | RiskControlHook 局部变量 | Solidity 局部变量默认初始化为零；当前属于可读性提示，不是未初始化 storage |
| `shadowing-local` | 接口参数和返回值命名 | 命名遮蔽提示，不是权限或运行时漏洞 |
| `calls-loop` | 批量目标调用和三类策略检查 | 批量设计本身需要循环外部调用；应依靠固定目标、gas/批量边界和原子回滚控制风险 |
| `timestamp` | 策略窗口、延迟更新、赎回时间锁 | 时间锁和固定窗口的预期实现；需要接受区块时间可被矿工/验证者小幅影响的设计事实 |
| `cyclomatic-complexity` | `GuardedSmartAccount.initialize` | 可维护性提示，不是直接漏洞 |
| `low-level-calls` | 目标执行、EntryPoint 预付款 | 这是账户执行模型需要的低级 call，必须依靠前置解码和权限控制 |
| `missing-inheritance` | 三个 Policy 与接口 | 接口函数形状已通过 `override` 约束；可改善显式继承，但不是当前已确认漏洞 |
| `too-many-digits` | Factory bytecode hash | 由 creation code hash/字节码使用引起的提示，不是金额精度或权限问题 |

上述归类表示本版本人工审查结论；交付边界固定了策略地址、模块来源和外部回调模型，未将任意可替换策略或 Fallback 路由纳入支持范围。

## 4. Forge 动态验证结果

以下结果来自当前工作区最近一次执行；Fork 测试是在可访问 Mainnet RPC 的环境中重试后获得的。

| 检查 | 当前结果 | 解释 |
|---|---:|---|
| `forge fmt --check` | 通过 | 当前源码格式门禁通过 |
| `forge build --sizes` | 通过 | Solidity 0.8.27 编译通过 |
| `forge test --no-match-path 'test/fork/**'` | 134 passed、0 failed、0 skipped | 非 Fork 场景全部通过 |
| `forge test --match-path 'test/fork/*.t.sol'` | 11 passed、0 failed、0 skipped | EntryPoint、赎回、账户部署、风险、ERC-20 和 UserOperation Fork 用例已执行；重复的模块和多账户 Fork 用例已移除 |
| `forge coverage --report summary --no-match-path 'test/fork/**'` | 134 passed | 这是全项目原始统计，包含 `src/`、`script/` 和 `test/` 产生的统计项 |
| `forge coverage --report summary --no-match-path 'test/fork/**' --no-match-coverage '^(script/|test/)'` | 134 passed | 这是本报告采用的源码过滤统计 |

### 4.1 源码过滤后的覆盖率

本项目以 `src/` 生产合约为统计对象，不把脚本、测试辅助代码和测试替身混入生产源码覆盖率。最近一次源码过滤命令的加权总计为：

| 统计对象 | Lines | Statements | Branches | Functions |
|---|---:|---:|---:|---:|
| `src/` 生产合约加权总计 | 97.88% (646/660) | 95.14% (725/762) | 76.24% (154/202) | 100.00% (143/143) |

原始全项目统计为 69.94% lines、67.50% statements、51.21% branches、82.07% functions。它包含 `script/`、`test/` 等非生产代码，不能与上面的 `src/` 加权总计混用。

覆盖率命令同时出现了 `foundry_evm_coverage::anchors` 相关 source-map/anchor 警告以及本机 signature cache 权限提示；这些没有使本次测试失败，已作为工具输出记录。覆盖率只能说明执行到哪些代码，不能证明断言足够强，也不能替代安全审计。

## 5. 人工审查方法

人工审查按“入口—权限—解码—策略—外部调用—状态提交—回滚”的顺序进行，重点追踪以下生产入口：

- `validateUserOp`、`executeUserOp`、`execute`、`executeFromExecutor`；
- `installModule`、`uninstallModule` 和 `supportsModule`；
- Hook 的 `preCheck`、`postCheck`；
- PolicyManager 的配置、注册和批量检查；
- Denylist、AmountLimit、FrequencyLimit 三类策略；
- `initiateRedemption`、`matureRedemption`、`completeRedemption`；
- Factory、canonical EntryPoint 校验和部署脚本；
- Mock EntryPoint、Mock Validator、Mock Hook、Mock Token、Mock Target 和恶意模块回调。

审查重点不是“函数是否执行成功”，而是确认真实调用者、真实状态变化、错误原因、失败回滚、策略计数、事件、余额和多账户隔离是否被验证。

## 6. 人工审查结果

### 6.1 EntryPoint 绑定

[`EntryPointConfig.sol`](../../src/libraries/EntryPointConfig.sol) 的 canonical v0.7 校验同时检查固定地址和 `code.length`。`GuardedSmartAccount` 与 `GuardedAccountFactory` 的构造过程都会调用该校验。

结论：当前没有发现只检查非零地址、从而接受任意伪造 EntryPoint 的路径。真实 EntryPoint 的接口兼容性已经由 Fork 用例执行，但生产部署仍应使用项目声明的 canonical 地址。

### 6.2 初始化、Factory 与账户隔离

[`GuardedSmartAccount.initialize`](../../src/account/GuardedSmartAccount.sol) 只接受 immutable `initializer`，并通过一次性初始化状态阻止抢先初始化和重复初始化。初始化会绑定 Owner、PolicyAdmin、Validator、Risk Hook、PolicyManager 及其延时配置。

Factory 使用 CREATE2 部署账户并在同一流程中初始化；初始化、策略注册或回调失败时依赖 EVM 原子回滚。多账户测试验证了 Owner、Policy、Hook、计数和赎回状态不互相污染。

### 6.3 UserOperation、签名与 validationData

账户的 `validateUserOp` 只接受绑定的 EntryPoint，并校验 `userOp.sender == address(this)`。`OwnerValidator` 对无效签名返回 ERC-4337 `SIG_VALIDATION_FAILED`，没有把无效签名当成有效签名；EntryPoint 负责 nonce 消费和重放约束。

Validator 的 `validationData` 会向上透传，Fork 测试覆盖了真实 EntryPoint 的无效签名、错误 sender、nonce 重放和时间范围验证；这些结果构成本版本的回归证据。

### 6.4 Hook 强制执行

`execute`、`executeUserOp` 和 `executeFromExecutor` 都汇入同一个 `_executeWithRisk`，调用关系为：

```text
Account
  -> RiskControlHook.preCheck
  -> PolicyManager.checkBatch
  -> DenylistPolicy
  -> AmountLimitPolicy
  -> FrequencyLimitPolicy
  -> Target
  -> RiskControlHook.postCheck
```

Hook 不是只在前端或某一个 ABI 方法中调用，而是位于账户共同执行守卫路径中。Executor 必须已经安装，不能把账户自身作为目标，账户进入 `Redeemed` 后 Executor 路径失效。

### 6.5 PolicyManager 与三类策略权限

[`PolicyManager.sol`](../../src/policies/PolicyManager.sol) 使用绑定的 `trustedHook` 限制账户策略注册和批量检查；PolicyAdmin 负责延迟配置流程，但不能直接取得账户资产执行权限。三个内置策略由 PolicyManager 部署并绑定，策略写操作只接受 PolicyManager。

当前人工审查没有发现普通外部地址可以直接写入 Denylist、AmountLimit 或 FrequencyLimit，或者绕过 Hook 直接让三类策略产生“已通过”结论的路径。

### 6.6 Decoder 与资产边界

[`ExecutionDecoder.sol`](../../src/libraries/ExecutionDecoder.sol) 只接受约定的 single/batch execution、原生 ETH 转账和严格 ERC-20 `transfer(address,uint256)` 形状；delegatecall、staticcall、try-mode、未知 selector、approve、transferFrom、NFT、DEX、Router 和任意复杂 calldata 不在支持范围内。

账户执行守卫还要求 ERC-20 返回严格的 32-byte `bool true`。真实 ERC-20 Fork 用例已经执行余额变化和实际转账路径，恶意 Token 回调测试覆盖了失败与回滚场景。

### 6.7 Fallback 支持移除：工程边界已收紧

当前项目没有实现 Fallback Handler 路由，因此已经明确移除对 ERC-7579 模块类型 3 的支持：

- [`GuardedSmartAccount.supportsModule`](../../src/account/GuardedSmartAccount.sol:400) 对类型 3 返回 `false`；
- [`ModuleLifecycleGuard._validateInstall`](../../src/governance/ModuleLifecycleGuard.sol:67) 不接受类型 3；
- 单元测试明确断言 `supportsModule(3) == false`；
- 未知 selector 不会被转发给 Fallback 模块。

这不是“修复了一个已确认的资产漏洞”，而是消除了“接口声称支持、实现却没有执行路径”的工程不一致，减少了误把 Fallback 当作可用资产入口的风险。项目明确不提供 ERC-7579 Fallback Handler 能力。

[`guide/TRANSACTION_SUPPORT.md:36`](../../guide/TRANSACTION_SUPPORT.md:36) 已同步为“类型 3 明确不支持”，与当前源码一致。

### 6.8 Executor 路径重复解码：已完成修复

旧的 Executor 路径存在三次解码：Executor 侧预解码一次，Hook 的 `preCheck` 解码一次，Account Guard 再解码一次。不同解码实现长期演进时可能产生形状判断不一致，形成一致性风险。

当前实现已移除 Executor 侧的预解码：

- [`AccountExecutionGuard._executeWithRisk`](../../src/account/AccountExecutionGuard.sol:62) 先由 Guard 统一解码；
- Executor 自调用检查使用这份已经解码的 `Execution[]`；
- 实际目标调用也使用同一份 `Execution[]`；
- [`RiskControlHook.preCheck`](../../src/hooks/RiskControlHook.sol:114) 仍在独立的 ERC-7579 外部回调边界内解码一次，这是 Hook 需要根据 calldata 生成策略上下文的必要边界，不是第三份 Executor 预解析。

因此当前 Executor 路径从“Executor 预解码 + Hook 解码 + Guard 解码”变为“Hook 外部回调解码 + Guard 解码”。更重要的是，Executor 的 self-call 检查和实际执行现在使用同一个 Guard 解码结果，避免了检查路径与执行路径各自解析而产生的分歧。

这项修改属于安全一致性加固，不代表此前已经确认存在可利用漏洞。非 Fork 134 个测试和 Fork 11 个测试均在修改后通过。

### 6.9 模块生命周期与受保护 Hook

账户只允许 Validator、Executor 和绑定的 Hook 类型；Hook 不能被 Owner、账户 self-call 或 Executor 替换、卸载或伪造安装。Executor 的安装状态、账户 self-call 限制和 Redeemed 后失效均有正向与负向测试。

### 6.10 赎回状态机

赎回流程按 `Active → Pending → Redeemable → Redeemed` 约束，提前完成、重复完成和错误状态转换会失败。进入 `Redeemed` 后，金额、频次、denylist 三条策略与 Hook 回调不再参与判定，但账户侧调用形状准入（模式白名单、目标非零、仅 ETH 空 calldata / 68 字节 ERC-20 `transfer`、金额非零、未知 self-call 拒绝）在 Hook 之前无条件执行，赎回前后一致，因此“已赎回”不等于“可执行任意调用”（ADR-021、T-38a–T-38h）。

### 6.11 外部回调、重入和回滚

项目会与 Hook、Policy、Token、Target 和模块回调交互。当前没有通用 `nonReentrant` 修饰器，安全性依赖入口权限、固定策略、目标/selector 白名单、状态检查以及 EVM 原子回滚。

测试已经覆盖恶意 Token 回调、恶意 Target 重入、恶意模块回调、目标失败、批量子调用失败、策略计数回滚和跨账户隔离。本版本不支持可替换策略、可升级模块、Fallback 转发或未纳入统一执行守卫的新回调入口。

### 6.12 `RiskContext.value` 语义

当前 [`ExecutionDecoder.contextFor`](../../src/libraries/ExecutionDecoder.sol:249) 写入 `RiskContext.value` 的值来自账户外层调用的 `msg.value`；实际目标子调用的 ETH 数量来自 `Execution.value`。内置三类策略当前使用 `context.amount`，没有读取 `context.value`，所以本次没有确认已存在的限额绕过。

交付基线将该字段定义为外层账户调用 value；新策略只能使用 `Execution.value` 或已解析的 `context.amount` 进行子调用资产计量，不得把 `RiskContext.value` 当作单个子调用的 ETH 数量。

## 7. 安全自查问题清单与状态

| 编号 | 问题 | 类型 | 优先级 | 当前状态 | 证据与处理 |
|---|---|---|---|---|---|
| S-01 | Windows 旧版 Slither 没有分析任何合约 | 工具链问题 | P1 | 已关闭 | WSL Slither 0.11.5 已完成有效分析：36 个合约、101 个 detector、48 条结果 |
| S-02 | `RiskContext.value` 与 `Execution.value` 语义容易混淆 | 设计边界 | 已确认 | 已关闭 | 文档、NatSpec 和内置策略统一按外层 value 与子调用 amount 分工 |
| S-03 | Fallback 类型 3 的交易支持文档曾与源码矛盾 | 文档一致性 | 已确认 | 已关闭 | `guide/TRANSACTION_SUPPORT.md:36` 已同步为类型 3 明确不支持 |
| S-04 | Executor 路径重复解码 | 一致性风险 | P2 | 已关闭 | 已移除 Executor 侧预解码，Guard 检查和实际执行复用同一解码结果 |
| S-05 | 未实现 Fallback 却保留支持表述 | 工程边界风险 | P2 | 已关闭 | `supportsModule(3)` 和安装校验均拒绝类型 3，单元测试已断言 |
| S-06 | Slither 标记外部回调后的状态写入/循环调用 | 静态分析候选项 | 已确认 | 已关闭 | `reentrancy-no-eth`、`reentrancy-benign`、`calls-loop` 已完成当前源码人工分类；没有确认可利用绕过 |
| S-07 | Fork RPC 环境曾不可用 | 环境记录 | 已确认 | 已关闭 | 当前交付验证环境可访问 RPC，11 个 Fork 测试全部通过 |
| S-08 | `BaseTest.sol` 格式门禁历史告警 | 工程质量 | 已确认 | 已关闭 | 当前 `forge fmt --check` 已通过 |

## 8. 覆盖矩阵与安全结论

| 安全属性/功能 | 生产入口 | 对应证据 | 是否真实调用链 | 是否有失败路径 | 是否验证回滚/状态 | 结论 |
|---|---|---|---|---|---|---|
| 未授权调用不能执行账户 | `execute`、`executeFromExecutor` | 安全与权限测试 | 是 | 是 | 是 | 通过 |
| 初始化不能被抢占 | `initialize`、Factory | 初始化与 Factory 测试 | 是 | 是 | 是 | 通过 |
| OwnerValidator 账户隔离 | `validateUserOp`、Validator | OwnerValidator、UserOperation 测试 | 是 | 是 | 是 | 通过 |
| UserOperation sender 校验 | `validateUserOp` | UserOperation/Fork 测试 | 是 | 是 | 是 | 通过 |
| 签名验证与 validationData | `validateUserOp` | 无效签名、时间范围、重放测试 | 是 | 是 | 是 | 通过 |
| EntryPoint caller 校验 | `validateUserOp`、账户执行入口 | 本地与 Fork 测试 | 是 | 是 | 是 | 通过 |
| Hook 强制执行 | 三个账户执行入口 | Account → Hook → Policy → Target 测试 | 是 | 是 | 是 | 通过 |
| Policy 顺序与组合 | `RiskControlHook.preCheck` | 三类策略组合测试 | 是 | 是 | 是 | 通过；交付范围固定为三类内置策略 |
| 黑名单拦截 | `DenylistPolicy` | 黑名单正负向测试 | 是 | 是 | 是 | 通过 |
| 单笔金额限制 | `AmountLimitPolicy` | 金额边界测试 | 是 | 是 | 是 | 通过 |
| 窗口金额限制 | `AmountLimitPolicy` | 窗口累计测试 | 是 | 是 | 是 | 通过 |
| 交易次数限制 | `FrequencyLimitPolicy` | 频率边界测试 | 是 | 是 | 是 | 通过 |
| Batch 每个子调用检查 | `_executeWithRisk`、Decoder | Batch 正负向测试 | 是 | 是 | 是 | 通过 |
| Executor 权限 | `executeFromExecutor` | 未安装/已安装 Executor 测试 | 是 | 是 | 是 | 通过 |
| Executor 不能 self-call | Executor 校验 | self-call 负向测试 | 是 | 是 | 是 | 通过 |
| Hook 不能卸载 | `uninstallModule` | Owner/self/Executor 卸载负向测试 | 是 | 是 | 是 | 通过 |
| Redemption 时间锁 | 赎回三个阶段入口 | 状态机和边界测试 | 是 | 是 | 是 | 通过 |
| Redeemed 后旁路 | 执行入口与 Executor | Redeemed 负向测试、`ShapeAdmission.t.sol` | 是 | 是 | 是 | 通过；旁路范围仅 Hook 与三条策略，调用形状准入在账户侧无条件执行 |
| 目标调用失败回滚 | Target call、Batch | 恶意 Target/失败调用测试 | 是 | 是 | 是 | 通过 |
| 策略计数回滚 | PolicyManager/三类策略 | 失败后计数断言 | 是 | 是 | 是 | 通过 |
| 多账户状态隔离 | Account、Policy、Hook、赎回 | MultiAccount 测试 | 是 | 是 | 是 | 通过 |
| 恶意模块回调 | 模块生命周期 | 恶意模块测试 | 是 | 是 | 是 | 通过 |
| 重入保护 | Token/Target/模块回调 | 恶意回调测试与 Slither 分类 | 是 | 是 | 是 | 当前支持边界通过；安全性依赖权限、白名单和原子回滚 |
| Fork 测试实际执行 | 真实 EntryPoint/ERC-20 | `test/fork/` 11 个测试 | 是 | 是 | 是 | 当前环境通过，CI 需保持 RPC |
| Slither detector 覆盖 | 全部生产合约 | Slither 0.11.5：36 合约、101 detector、48 条结果 | 是 | 不适用 | 不适用 | 已完成有效分析并完成当前版本人工分类 |

## 9. 交付版安全结论

### P0

当前没有确认的 P0 级漏洞。

本版本交付结论如下：

1. 没有确认的 P0 级资产直接盗取漏洞。
2. EntryPoint、UserOperation、Validator、Hook、三类 Policy、Executor、模块生命周期、赎回、回滚、恶意回调和多账户隔离均有源码与测试证据。
3. Slither 已使用兼容环境完成有效分析，48 条结果已经结合当前固定策略地址、模块来源、权限和测试结果完成分类。
4. `RiskContext.value`、Fallback 类型 3 和 Executor 重复解码的交付语义已经写入源码与文档。
5. 产品支持面固定为 canonical ETH/ERC-20 transfer、明确的账户治理 self-call、Validator、Executor 和 Hook；未知 selector、delegatecall、staticcall、try-mode、Fallback、approve、transferFrom、NFT、DEX 和任意 DeFi calldata 均明确拒绝。
6. 当前安全结论不包含第三方审计、真实广播和未列入支持矩阵的 Token/DeFi 语义；这些属于产品边界，而不是本版本的待办状态。

## 10. 本轮已完成的工程修复

### 10.1 未实现 Fallback 的支持表述

Fallback 路由没有实现，因此已经从可支持模块类型中移除；账户不会再通过接口或生命周期逻辑暗示类型 3 可用。这个修改收紧了能力边界，降低了误用风险，但不是对已确认资产漏洞的修复。

### 10.2 Executor 路径重复解码

Executor 侧不再先单独解码后再把原始 calldata 交给 Hook 和 Guard。Guard 解码后的 `Execution[]` 同时用于 Executor self-call 校验和实际执行；Hook 在独立外部回调边界内保留必要解码。这样减少了解码实现分叉和校验—执行不一致的风险。

## 11. 最终交付判断

当前版本可作为项目代码交付版本。报告明确声明它不是第三方审计报告，并采用交付版状态表述。

> 项目已完成人工安全自查、有效 Slither 分析和 Forge 动态验证；当前没有确认的 P0 级问题，交付边界、支持矩阵、测试证据和已知信任假设均已记录。
