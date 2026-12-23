# 存储与版本规约

## 1. 适用范围

本文定义合约状态所有权、普通 Solidity storage 边界、不可升级部署方式、编译依赖和发布清单。当前工程不使用 ERC-7201、ERC-1967、代理、clone、delegatecall 或自定义 storage slot；这里的“布局”指 Solidity 编译器管理的普通 storage 布局与行为可验证性。

## 2. 合约间存储边界

`GuardedSmartAccount`、`RiskControlHook`、`PolicyManager`、三个策略合约和 `OwnerValidator` 是独立合约，各自拥有独立 EVM storage；Factory 保存 immutable 的 EntryPoint、Validator、Hook 和 PolicyManager 绑定。共享模块以账户地址作为 mapping 一级 key；不能把独立合约的天然隔离错误描述成命名空间能力。

“谁触发写入”描述业务上的调用链起点，“合约允许的直接写入者”只指目标合约在状态写入入口用 `msg.sender` 校验的那个地址。二者不同：Hook 是金额与频次计量的触发者，但策略合约的直接调用者只有 PolicyManager。

| 合约 | 状态所有权 | 谁触发写入（调用链） | 合约允许的直接写入者（`msg.sender` 校验） |
| --- | --- | --- | --- |
| Account | `_owner`、`_policyAdmin`、绑定模块、`_initialized`、`_installed` | Factory initializer 初始化；Owner/self 走模块治理 | `initializer`（仅 `initialize`）；Owner 或 self（治理入口） |
| Redemption | `_redemptionDelay`、`_redeemAfter`、`_redemptionState` | Owner/self 推进状态机；`matureRedemption` 为公开入口 | Owner 或 self（`onlyRedemptionController`）；`matureRedemption` 无 caller 限制，但只能把 `Pending` 推进为 `Redeemable` |
| RiskControlHook | `mapping(account => HookAccountConfig)` | Account 在初始化时调用 `onInstall` | 仅已初始化账户自身；`preCheck`/`postCheck` 对绑定只读，并只读 Account 赎回状态 |
| PolicyManager | 策略地址、账户配置、pending policy/denylist mappings | Hook 触发 `checkBatch`；PolicyAdmin 触发 queue/execute/cancel | 仅 `trustedHook`（注册与检查入口）；对应账户的 PolicyAdmin（配置入口） |
| DenylistPolicy | `mapping(account => mapping(target => denied))` | Account → Hook → PolicyManager → DenylistPolicy | 仅 PolicyManager |
| AmountLimitPolicy | `mapping(account => mapping(asset => AmountPolicy))` | Account → Hook → PolicyManager → AmountLimitPolicy | 仅 PolicyManager（`onlyPolicyManager`）；Hook 不持有策略地址 |
| FrequencyLimitPolicy | `mapping(account => mapping(asset => FrequencyPolicy))` | 同上 | 仅 PolicyManager（`onlyPolicyManager`）；Hook 不持有策略地址 |
| OwnerValidator | `mapping(account => owner)` | Account 调用 `onInstall/onUninstall`；验证函数只读 | 账户作为 `msg.sender` 调用 `onInstall/onUninstall`；验证函数只读 |
| EntryPoint | 其自身 nonce、存款和验证状态 | 本项目只读绑定 | EntryPoint 代码自身；本项目只绑定 canonical v0.7 地址 |

**Hook 不是策略的直接调用者**：`RiskControlHook` 只保存 PolicyManager 地址，没有保存任何策略地址；计量请求必须经 `PolicyManager.checkBatch` 转发，三个策略看到的 `msg.sender` 恒为 PolicyManager。因此任何“Hook 直接调用策略”的权限测试都应断言 `OnlyPolicyManager` revert，而不是成功。

## 3. 普通 storage 与跨账户隔离

各业务合约直接声明普通变量、struct 和 mapping；不通过 storage library、槽位公式、`sload`/`sstore` 或内联汇编访问状态。独立合约依靠 EVM 合约边界隔离 storage；共享 Validator、Hook、PolicyManager 和策略合约以 `account` 作为 mapping 一级 key 隔离多个账户。

`test/unit/storage/StorageIsolation.t.sol` 负责验证两个账户的 owner、policy、denylist、金额/频次计数和 redemption state 不串读、不串写。该行为测试取代旧的命名空间/槽位断言。

## 4. 当前源码的配置态与运行态

| 合约 | 配置态 | 运行态 | 更新边界 |
| --- | --- | --- | --- |
| Account | owner、policyAdmin、绑定 Validator/Hook/PolicyManager、initialized、模块 flags | 无独立运行态 | Factory 初始化一次；Owner/自身执行模块治理 |
| Redemption | redemptionDelay | redemptionState、redeemAfter | Account 内部状态机推进 |
| RiskControlHook | account → PolicyManager 绑定 | hookData context | Account `onInstall` 写入；pre/post check 只读绑定 |
| PolicyManager | 策略地址、policyAdmin、policyDelay、active account registry | pending policy/denylist 与 effectiveAt | PolicyAdmin 排队/到期执行/取消；Hook 检查入口触发策略状态写入 |
| Amount/Frequency Policy | active `AmountInput` / `FrequencyInput` 字段（含 `windowSeconds`）与 `enabled`（仅整体入口可写） | windowEnd、spentInWindow/txCount | PolicyManager 到期配置只改本次声明的策略段；开窗与 `resetWindow` 改写窗口状态；待生效队列按段标记、禁止二次排队覆盖；计量由 Hook 仅经 PolicyManager 触发，Hook 不直接写策略状态 |
| DenylistPolicy | 账户/目标 denylist | 无计数 | PolicyManager 到期配置 |
| OwnerValidator | `owners[account]` | 无运行时计数 | Account `onInstall/onUninstall` 写入/删除 |

计数属于运行态，不能在失败交易后留下持久增量；pending 配置不能在 `effectiveAt` 前覆盖 active 配置。窗口状态（`windowEnd` 与累计值）属于运行态：限额配置更新不得改写它，只有开窗和显式 `resetWindow` 可以。

## 5. 存储布局示意

```text
GuardedSmartAccount ordinary storage
├── owner
├── policyAdmin / validator / riskHook / policyManager
├── initialized
└── module installation flags

RedemptionManager inherited storage
├── redemptionDelay
├── redeemAfter
└── state

PolicyManager ordinary storage
│   ├── account => policyAdmin / policyDelay / initialized
├── account => asset => 至多一条 pending 配置 + effectiveAt
└── account => target => 至多一条 pending 名单决定 + effectiveAt

PolicyManager immutable configuration (embedded in runtime bytecode)
├── trustedHook
└── policy contract addresses

Policy contract mappings
├── Denylist: account => target => denied
├── Amount: account => asset => limits + windowEnd / spentInWindow
└── Frequency: account => asset => limits + windowEnd / txCount

OwnerValidator ordinary mapping
└── account => signer / validation configuration
```

实现不可新增未记录的状态变量而不更新本文件。结构体字段顺序、窄整数宽度和 mapping key 顺序变更均视为重新部署所需的版本变更。

两条 pending 槽位都是“按 key 唯一”的单值槽位：`(account, asset)` 与 `(account, target)` 各至多一条待生效项，没有数组或队列。第二次排队不覆盖已有项，而是 revert `PolicyUpdatePending`；`cancel*` 只删除该 key 对应的那一条。检索待生效值时只认这两个 mapping，不存在“某 key 有多条历史待生效项”的读取路径。

## 6. 代理与 ERC-1967 适用性

当前 Account、Factory、RiskControlHook、PolicyManager、三个策略和 OwnerValidator 均不可升级，不部署 ERC-1967 proxy；因此没有 implementation/admin/beacon 槽位，也不把 ERC-1967 当作权限控制或存储隔离。若未来引入代理，必须同时：

1. 记录 ERC-1967 槽位和实现地址；
2. 设计升级者、升级时间锁和紧急取消者；
3. 证明升级后所有执行入口在非 Redeemed 状态下仍调用 RiskControlHook；
4. 做 storage-layout diff、迁移脚本和回滚测试；
5. 更新 Release Manifest、ADR 和安全边界。

## 7. 升级与迁移限制

当前不支持 in-place 逻辑升级。若发生漏洞，当前工程只能通过暂停运行、使用赎回旁路（若 Owner 可用）或部署新账户处理；不把“未来可升级”作为当前安全能力。任何新增字段、改变 EntryPoint ABI 或换模块状态编码，都必须重新部署并增加兼容测试。

## 8. 构建与依赖锁定策略

| 项目 | 计划基线 | 锁定要求 |
| --- | --- | --- |
| Solidity | `0.8.27`（目标基线） | `foundry.toml` 固定 `solc_version`，禁止依赖浮动编译器 |
| Foundry | 实现阶段记录 `forge --version` | CI 和 Release Manifest 记录 toolchain commit/version |
| OpenZeppelin Contracts | 当前源码未导入；若后续接入以固定版本为候选 | 接入前做 API smoke test；禁止以未安装依赖描述当前实现 |
| account-abstraction | 当前源码以本地 `AccountInterfaces.sol` 对齐 ERC-4337 v0.7 形状；`EntryPointConfig` 锁定 canonical 地址并要求链上代码 | 若后续接入官方源码，固定 commit/tag，记录 EntryPoint bytecode hash/address |
| forge-std | 当前 submodule 的具体 tag/commit | 提交 submodule revision，不使用浮动分支 |
| EVM | 由 `foundry.toml` 的 `evm_version = "prague"` 决定，需确认目标链支持该版本 | 编译和部署参数写入 Manifest |

以上是工程基线，不等同于当前仓库已经完成全部外部依赖锁定。当前 `src/` 使用自包含的 v0.7 形状接口；若接入官方依赖，必须先更新本表并完成 API smoke test。

## 9. Release Manifest 字段

每次部署/发布必须生成一条 JSON 或等价表格记录：

```text
projectName
gitCommit
sourceTreeHash
solidityVersion
foundryVersion
optimizerEnabled
optimizerRuns
evmVersion
openzeppelinRevision
accountAbstractionRevision
entryPointVersion
entryPointAddress
chainId
networkName
deployerAddress
accountImplementationAddress
accountAddress
factoryAddress
ownerAddress
policyAdminAddress
validatorAddress
riskHookAddress
policyManagerAddress
denylistPolicyAddress
amountLimitPolicyAddress
frequencyLimitPolicyAddress
redemptionDelay
policyDelay
constructorOrInitializerArgsHash
artifactBytecodeHash
deploymentTimestamp
testCommand
testResultReference
```

禁止在 Manifest 中用“latest”代替版本、commit、地址或 hash。

### 9.1 字段取值三态

| 取值状态 | 写法 | 判定 |
| --- | --- | --- |
| 实际值 | 真实地址、commit、hash、版本号或数值 | 唯一可计入“可复现”的状态 |
| 不适用 | `not-applicable (理由)` | 仅限 §9.2 列出的字段；不算缺证 |
| 待补 | `TBD` | 一律视为证据不足；出现任一 `TBD` 即不得把该 Manifest 表述为可复现发布记录 |

除 §9.2 之外的所有字段都没有“不适用”这一态：写成 `not-applicable` 也按证据不足处理。`gitCommit`、`sourceTreeHash`、`solidityVersion`、`foundryVersion`、`optimizerEnabled`、`optimizerRuns`、`evmVersion`、`entryPointAddress`、`chainId`、`deployerAddress`、`accountAddress`、`factoryAddress`、四个模块地址、三个策略地址、`redemptionDelay`、`policyDelay`、`constructorOrInitializerArgsHash`、`artifactBytecodeHash`、`deploymentTimestamp`、`testCommand`、`testResultReference` 缺失即证据不足。

### 9.2 允许“不适用”的字段及其条件

| 字段 | 适用条件 | 本工程直部署填法 |
| --- | --- | --- |
| `openzeppelinRevision` | 仅当 `src/` 实际导入 OpenZeppelin Contracts 源码（见 §8 表） | `not-applicable (src/ 未导入 OpenZeppelin)` |
| `accountAbstractionRevision` | 仅当引用官方 account-abstraction 源码 | `not-applicable (仅本地 AccountInterfaces.sol 对齐 ERC-4337 v0.7 形状)`；版本锚点由 `entryPointVersion` 与 `entryPointAddress` 承担 |
| `accountImplementationAddress` | 仅代理部署时成立（逻辑与实例分离） | `not-applicable (直部署，无代理实现槽)`；账户代码由工厂 creation code 决定，改由 `artifactBytecodeHash` 与 `factoryAddress` 承载 |

即：本工程的账户不是代理部署，`accountImplementationAddress` 没有独立取值；代码指纹记在 `artifactBytecodeHash`，部署来源记在 `factoryAddress`，两者都必须是真实值，不得用“不适用”替代。

### 9.3 直部署示例

```json
{
  "projectName": "AA-Wallet",
  "gitCommit": "<40 位 commit sha>",
  "sourceTreeHash": "0x…",
  "solidityVersion": "0.8.27",
  "foundryVersion": "<forge --version 原文，含 commit>",
  "optimizerEnabled": true,
  "optimizerRuns": 200,
  "evmVersion": "prague",
  "openzeppelinRevision": "not-applicable (src/ 未导入 OpenZeppelin)",
  "accountAbstractionRevision": "not-applicable (仅本地 AccountInterfaces.sol 对齐 ERC-4337 v0.7 形状)",
  "entryPointVersion": "v0.7",
  "entryPointAddress": "0x…（canonical v0.7 EntryPoint，且链上有代码）",
  "chainId": 11155111,
  "networkName": "sepolia",
  "deployerAddress": "0x…",
  "accountImplementationAddress": "not-applicable (直部署，无代理实现槽)",
  "accountAddress": "0x…（createAccount 返回值，与 getAddress 预测一致）",
  "factoryAddress": "0x…",
  "artifactBytecodeHash": "0x…（= factory.implementationBytecodeHash()）",
  "constructorOrInitializerArgsHash": "0x…（keccak256(abi.encode(entryPoint, factory, owner, policyAdmin, validator, riskHook, policyManager, redemptionDelay, policyDelay, validatorData, userNonce))；其中 entryPoint/factory 为构造参数，validator/riskHook/policyManager 取自工厂不可变地址，userNonce 只参与 CREATE2 salt）"
}
```

取数约定：`artifactBytecodeHash` 直接读工厂视图 `implementationBytecodeHash()`，不从本地编译产物重算，避免编译参数不同导致的口径漂移；`accountAddress` 必须同时给出 `getAddress` 预测值与 `createAccount` 实际返回值并确认一致。上例中三个 `not-applicable` 之外出现的任何 `TBD`，都使该 Manifest 不可称可复现。

## 10. 存储验收

- `src/`、`test/`、`script/` 不含 ERC-7201 注释、storage-location、手写槽位公式或项目自研内联汇编。
- `StorageIsolation` 行为测试证明账户和共享模块 mapping 的跨账户隔离。
- 直接读取/写入其他合约 storage 的设计被拒绝。
- 未使用 ERC-1967 的结论与部署产物一致。
- 版本、EntryPoint 地址、参数和网络出现在 Manifest。

对应测试和验收项见 [`./08-test-plan.md`](./08-test-plan.md) 的 T-24 和 [`./01-product.md`](./01-product.md) 的 A-05。
