# 基于 ERC-4337 + ERC-7579 的可赎回刚性风控智能账户

一个面向工程开发、测试和网络验证的模块化智能账户实现。项目以 ERC-4337 v0.7 形状接入 UserOperation，以 ERC-7579 模块模型组织 Validator、Executor 和 Hook，并在账户执行层强制接入风险策略与赎回时间锁。当前账户未实现 Fallback Handler 路由，因此不支持模块类型 3。

> 当前项目是可复现的合约工程，不是安全审计报告，也不构成资产安全保证。

普通钱包通常把交易授权交给 Owner 私钥；如果风控只存在前端或服务端，交易可能从另一条执行入口绕过。如果只保护普通资产调用，却允许 Owner 立即卸载 Hook，风控也可能被短时间内移除。本项目把执行、策略和模块生命周期放进账户的同一安全边界：OwnerValidator 验签，RiskControlHook 强制检查，PolicyManager 编排规则，ModuleLifecycleGuard 保护 Hook，RedemptionManager 提供带时间锁的退出路径。

“刚性风控”只表示受支持的执行面必须进入 Hook；“可赎回”只表示 Owner 可以经过等待期退出约定的策略旁路。时间锁不能消除私钥泄露、合约漏洞、外部 Token 行为或错误配置带来的全部风险。

## 项目结构

- `src/account/`：`GuardedSmartAccount`、共享执行守卫与 `GuardedAccountFactory`
- `src/validators/`：按账户隔离的 Owner ECDSA Validator 与 ERC-1271
- `src/hooks/`：强制执行入口 `RiskControlHook`
- `src/policies/`：`PolicyManager`、denylist、金额限额、频率限额策略
- `src/redemption/`：账户内部的赎回状态机与时间锁
- `src/governance/`：Validator、Executor、Hook 的模块生命周期约束
- `src/libraries/`、`src/interfaces/`：执行解码、错误/事件和接口边界；状态由各所属合约直接声明为普通 Solidity storage
- `test/`：Foundry 测试；`docs/`、`spec/`：研究材料和工程规约

`GuardedSmartAccount` 的每条执行路径都经过 `RiskControlHook`。Hook 将非治理执行交给 `PolicyManager`，再由三个独立策略合约分别检查 denylist、金额限额和频率限额。进入 `Redeemed` 后跳过策略检查，但账户调用者权限仍然有效。Factory 使用 `CREATE2` 部署并原子初始化账户；受保护 Hook 不允许替换或卸载。

## 核心功能

- ERC-4337 v0.7 形状的 `validateUserOp`、EntryPoint 校验和 UserOperation 执行链路。
- ERC-7579 风格的 Validator、Executor、Hook 模块生命周期管理；Fallback 模块类型 3 明确不支持。
- 账户执行前统一进入 Risk Hook；非治理执行依次经过 denylist、金额限额和频率限额策略。
- `Active -> RedemptionPending -> Redeemable -> Redeemed` 的赎回时间锁状态机。
- `CREATE2` 账户工厂、原子初始化和受保护 Hook 的不可移除约束。
- fail-closed 的 canonical decoder：当前只放行 ETH 转账和严格 ERC-20 `transfer`，不把任意 calldata、NFT、DEX 或 DeFi 调用误标为已支持。

## 系统架构

```mermaid
flowchart LR
    U[User / Owner] --> B[Bundler]
    B --> EP[ERC-4337 v0.7 EntryPoint]
    EP --> A[GuardedSmartAccount]
    A --> V[OwnerValidator]
    A --> G[AccountExecutionGuard]
    A --> H[RiskControlHook]
    H --> PM[PolicyManager]
    PM --> BL[DenylistPolicy]
    PM --> AL[AmountLimitPolicy]
    PM --> FL[FrequencyLimitPolicy]
    A --> ML[ModuleLifecycleGuard]
    A --> R[RedemptionManager + RedemptionTimelock]
    A --> T[Supported ETH / ERC-20 target]
    F[GuardedAccountFactory] --> A
    PA[PolicyAdmin] --> PM
```

`EntryPoint` 负责 ERC-4337 外部编排并调用账户的 `validateUserOp`；`OwnerValidator` 负责账户级授权，`RiskControlHook` 负责执行前后的风控边界。`PolicyManager` 是本项目的策略编排合约，不是 ERC-4337 或 ERC-7579 的标准组件。

| 组件 | 实现位置 | 实际职责 |
| --- | --- | --- |
| 智能账户 | [`src/account/GuardedSmartAccount.sol`](./src/account/GuardedSmartAccount.sol) | 接收直接调用和 UserOperation，统一转入执行守卫 |
| 账户工厂 | [`src/account/GuardedAccountFactory.sol`](./src/account/GuardedAccountFactory.sol) | `CREATE2` 部署并原子初始化账户 |
| Validator | [`src/validators/OwnerValidator.sol`](./src/validators/OwnerValidator.sol) | 校验 Owner 签名并隔离账户状态 |
| 执行守卫 | [`src/account/AccountExecutionGuard.sol`](./src/account/AccountExecutionGuard.sol) | 解码 canonical 执行、调用目标并检查 ERC-20 返回值 |
| 风控 Hook | [`src/hooks/RiskControlHook.sol`](./src/hooks/RiskControlHook.sol) | 区分治理 self-call 与受保护资产执行 |
| 策略编排 | [`src/policies/PolicyManager.sol`](./src/policies/PolicyManager.sol) | 调用 denylist、金额和频率策略 |
| 模块治理 | [`src/governance/ModuleLifecycleGuard.sol`](./src/governance/ModuleLifecycleGuard.sol) | 管理模块并保护强制 Hook |
| 赎回 | [`src/redemption/RedemptionManager.sol`](./src/redemption/RedemptionManager.sol) | 管理赎回状态与等待期 |

## UserOperation 生命周期

```mermaid
sequenceDiagram
    participant U as User / Owner
    participant B as Bundler
    participant EP as EntryPoint
    participant A as GuardedSmartAccount
    participant V as OwnerValidator
    participant H as RiskControlHook
    participant P as PolicyManager
    participant X as Target
    U->>B: 签名并提交 UserOperation
    B->>EP: handleOps
    EP->>A: validateUserOp
    EP->>EP: 校验 sender、nonce、费用和 UserOperation 规则
    A->>V: 校验 Owner 签名并返回 validationData
    V-->>EP: validationData
    EP->>A: execute / executeUserOp
    A->>H: preCheck
    H->>P: 风控策略检查
    P-->>H: 允许或拒绝
    H-->>A: 执行上下文
    A->>X: canonical ETH/ERC-20 调用
    X-->>A: 成功或 revert
    A->>H: postCheck
    H-->>EP: 执行结果
```

签名验证成功不等于执行成功：解析失败、Hook 拒绝、策略拒绝、目标 revert 或 ERC-20 返回值不符合要求，都会使执行失败。

## 账户生命周期

```mermaid
flowchart TD
    S[CreateAccountParams] --> F[GuardedAccountFactory.createAccount]
    F --> C[CREATE2 部署 GuardedSmartAccount]
    C --> I[原子 initialize]
    I --> I1[绑定 EntryPoint / Owner / PolicyAdmin]
    I1 --> I2[安装 OwnerValidator 与 RiskControlHook]
    I2 --> I3[注册 Denylist / Amount / Frequency 策略]
    I3 --> Q{初始化全部成功?}
    Q -->|否| R[整笔创建回滚]
    Q -->|是| A[Active]
    A --> E[受保护执行与模块治理]
    E --> P[发起 redemption]
    P --> RP[RedemptionPending]
    RP -->|等待期结束| RE[Redeemable]
    RE --> RD[Redeemed]
```

工厂不会留下“已经部署但保护配置未落盘”的可用账户：任何绑定、模块安装或策略注册失败，初始化交易整体回滚。

## 赎回生命周期

```mermaid
stateDiagram-v2
    [*] --> Active
    Active --> RedemptionPending: initiateRedemption
    RedemptionPending --> Active: cancelRedemption
    RedemptionPending --> Redeemable: matureRedemption（到期后）
    RedemptionPending --> Redeemed: completeRedemption（到期后内部成熟）
    Redeemable --> Redeemed: completeRedemption
    Active --> Active: 非赎回期间受保护执行
    Redeemed --> Redeemed: 仍需满足账户权限与执行解析
```

赎回状态机的安全边界是：`Active`、`RedemptionPending`、`Redeemable`、`Redeemed` 四个状态只允许规定的五条转换边；等待期未到时不能成熟或完成，`Redeemed` 也没有回退路径。`redemptionState()` 会在到期后把没有落盘的 `RedemptionPending` 视图为 `Redeemable`，但风控旁路使用独立的 `riskState()`/存储状态，只有 `completeRedemption()` 真正写入 `Redeemed` 后才生效，因此“到点”不会自动变成“已旁路”。

赎回的活性分为两步：`matureRedemption()` 没有权限限制，任何地址都可以在到期后推动 `RedemptionPending -> Redeemable`；最终的 `completeRedemption()` 仍要求 Owner 或账户自身调用。该权限边界是当前治理模型的明确设计：Owner 地址应使用可恢复的多签或治理合约，Owner 丢失时不会自动替代最终确认主体。

赎回进入 `Redeemed` 后只跳过策略检查；它不把账户变成无权限的任意调用器，也不允许 delegatecall、未知 self-call 或未安装 Executor 绕过账户权限。调用形状准入（目标非零、空 calldata 仅限 ETH、非空 calldata 仅限 68 字节 `transfer`、金额非零、非治理 self-call 拒绝）由账户侧在调用 Hook 之前无条件执行，赎回前后一致；证据见 `test/unit/account/ShapeAdmission.t.sol` 与 `spec/03` §2.3。

账户初始化时只写入一次 `PolicyAdmin`，当前 `GuardedSmartAccount` 和 `PolicyManager` 都没有管理员轮换接口。该地址不可轮换是当前不可升级设计的治理约束：PolicyAdmin 丢失会使策略配置无法继续变更，错误或恶意配置可能造成拒绝服务，但 PolicyAdmin 本身不能直接调用账户资产执行入口。部署时应使用预先确定且可恢复的治理地址，例如经过验证的多签合约。

## 风控决策流程

```mermaid
flowchart TD
    A[收到直接调用或 UserOperation] --> B{授权有效?}
    B -->|否| X[拒绝：签名、EntryPoint 或调用者无效]
    B -->|是| C{execution mode 与 calldata 支持?}
    C -->|否| Y[拒绝：fail-closed decoder]
    C -->|是| D{治理 self-call?}
    D -->|是| G[仅允许白名单治理 selector]
    D -->|否| E{账户状态是否允许?}
    E -->|否| Z[拒绝：赎回或权限状态不满足]
    E -->|是| P[PolicyManager]
    P --> P1[DenylistPolicy]
    P1 --> P2[AmountLimitPolicy]
    P2 --> P3[FrequencyLimitPolicy]
    P3 -->|任一拒绝| Z2[拒绝：策略不允许]
    P3 -->|全部允许| T[调用目标]
    T -->|失败| R[整笔回滚]
    T -->|成功| O[postCheck 与提交结果]
    G --> O
```

## 交易能力与边界

当前可直接使用的交易能力是非零目标的原生 ETH 转账、严格 ABI 形状且返回 `bool true` 的 ERC-20 `transfer`、这些元素的 fail-on-error batch，以及已安装 Executor 通过同一账户 Hook 执行。`approve`、`transferFrom`、NFT、DEX/DeFi 任意调用、delegatecall、staticcall 和 try-mode 当前明确拒绝。完整证据和测试文件见 [`guide/TRANSACTION_SUPPORT.md`](./guide/TRANSACTION_SUPPORT.md)。

## 文档导航

- [`guide/USER_GUIDE.md`](./guide/USER_GUIDE.md)：面向普通使用者的功能、失败原因、赎回和风险说明。
- [`guide/TRANSACTION_SUPPORT.md`](./guide/TRANSACTION_SUPPORT.md)：按交易类型列出的支持矩阵与测试证据。
- [`docs/`](./docs/)：研究材料、设计背景和组件说明。
- [`spec/`](./spec/)：工程规约、存储约束、测试计划与部署/Fork 配置。

## 当前验证

```powershell
forge fmt --check
forge build
forge test --no-match-path 'test/fork/**'
forge test --match-path 'test/fork/*.t.sol'
```

最近一次本地回归记录为 2026-12-23，在加入 T-22b、T-22d 与 T-23b 用例后重跑。源码基线用“最后一次触及 `src/`、`test/`、`script/` 的提交”表示，推导命令为 `git log -1 --format=%h -- src test script`；这样纯文档提交不会让记录失真。工具链为 forge 1.7.1（dist，Commit SHA `4072e48705af9d93e3c0f6e29e93b5e9a40caed8`，与 `forge --version` 实测一致）、Solc 0.8.27：`forge fmt --check`、`forge build` 与非 Fork 回归均通过；非 Fork 为 177 passed、0 failed、0 skipped（43 个 suite）。具体数字以复核命令输出为准，`spec/08` §9.1 只记录基线与命令、不复述用例数。`test/fork/` 下的 Fork 套件已在同一源码基线 `24d7f81` 上、以 Mainnet 区块 26630584 重跑：11 passed、0 failed、0 skipped（需注入 RPC），该结果已并入 `spec/08` §9.1 基线。覆盖率必须按下方“主源码口径”读取，不能把脚本、测试夹具和 Mock 纳入主源码指标。

## 当前边界

- 源码使用本地接口对齐 ERC-4337 v0.7 形状；账户和 Factory 构造器强制绑定 canonical EntryPoint，部署/Fork 配置再次检查地址和链上代码。
- 状态使用普通 Solidity storage；项目不使用 ERC-7201、ERC-1967、代理、clone 或 delegatecall。
- Fuzz/Invariant、恶意 Token/模块、Gas 基线（发布前建立并比对）、测试网部署和外部审计仍属于发布门槛，实际状态以测试记录为准。
- 当前实现不是可升级代理系统；漏洞处置依赖暂停/赎回旁路或部署新账户。

## Foundry

**Foundry is a blazing fast, portable and modular toolkit for Ethereum application development written in Rust.**

Foundry consists of:

- **Forge**: Ethereum testing framework (like Truffle, Hardhat and DappTools).
- **Cast**: Swiss army knife for interacting with EVM smart contracts, sending transactions and getting chain data.
- **Anvil**: Local Ethereum node, akin to Ganache, Hardhat Network.
- **Chisel**: Fast, utilitarian, and verbose solidity REPL.

## Documentation

https://book.getfoundry.sh/

## Usage

### 文档与环境

复制 [`.env.example`](./.env.example) 为本地环境文件，填写 RPC；Fork 区块应固定在可复现的已知区块。`PRIVATE_KEY` 只用于明确授权的部署脚本，Fork 测试不会读取它。

| 变量 | 用途 |
| --- | --- |
| `SEPOLIA_RPC_URL` / `MAINNET_RPC_URL` | 对应网络的 Fork 或部署 RPC |
| `SEPOLIA_FORK_BLOCK` / `MAINNET_FORK_BLOCK` | 固定 Fork 区块，必须与实际选择的网络一致 |
| `ENTRYPOINT_ADDRESS` | 必须是 ERC-4337 v0.7 canonical EntryPoint `0x0000000071727De22E5E9d8BAf0edAc6f37da032`；地址错误或无链上代码时 Fork/部署会失败 |
| `AA_WALLET_FORK_NETWORK` | `sepolia` 或 `mainnet`，默认 `sepolia` |
| `SEPOLIA_FORK_ERC20_ADDRESS` / `MAINNET_FORK_ERC20_ADDRESS` | 可选的真实 ERC-20 Fork 交互地址；留空时仅该专项用例跳过 |

### 编译、测试与覆盖率

### Build

```shell
$ forge build
```

### Test

```shell
$ forge test --no-match-path 'test/fork/**'
```

```shell
$ forge coverage --report summary --no-match-path 'test/fork/**' --no-match-coverage '^(script/|test/)'
```

`forge coverage` 默认会把可分析的 `script/`、`test/fixtures/`、`test/handlers/` 和 `test/mocks/` 一并列入汇总。它们是部署工具、测试基础设施和测试替身，不是交付主合约，因此会把总表数值拉低。覆盖率命令中的两个过滤器职责不同：

- `--no-match-path 'test/fork/**'`：不运行需要外部 RPC 的 Fork 测试。
- `--no-match-coverage '^(script/|test/)'`：只隐藏覆盖率报告中的脚本和测试文件，保留测试对它们依赖的执行过程。

项目发布时使用 `src/` 主源码覆盖率作为正式指标，并保留完整仓库汇总作为附录诊断信息。不能平均各合约的百分比；应按 Foundry 输出的“已覆盖数量/总数量”加权计算。最近一次非 Fork 运行的 `src/` 主源码口径为：Lines `706/716 = 98.60%`、Statements `774/805 = 96.15%`、Branches `174/216 = 80.56%`、Functions `157/157 = 100.00%`。这些数字描述代码执行情况，不等于安全审计或不变量覆盖证明。

### Fork 测试

```powershell
forge test --match-path "test/fork/*.t.sol" -vvv
$env:AA_WALLET_FORK_NETWORK="sepolia"; forge test --match-path "test/fork/*.t.sol" -vvv
$env:AA_WALLET_FORK_NETWORK="mainnet"; forge test --match-path "test/fork/*.t.sol" -vvv
```

Fork 测试在指定区块部署本项目自己的账户和模块，再检查 canonical EntryPoint 地址、链上代码与接口。它不广播交易、不使用 `PRIVATE_KEY`；配置真实 ERC-20 地址后，专项用例还会执行真实 Token 的 `balanceOf`、`transfer` 和账户风控链路。`test/fork/` 下 5 个文件共 11 个用例；未配置 `MAINNET_FORK_ERC20_ADDRESS` 时 `ERC20InteractionFork` 的两条会 `vm.skip`，跳过不计入已验证。

### Format

```shell
$ forge fmt
```

### Gas Snapshots

```shell
# 生成一份 Gas 报告（本地文件，不入库）
$ forge snapshot --no-match-path 'test/fork/**'
```

Gas snapshot 是性能回归基线，不是功能测试或安全证明。

**当前阶段 `.gas-snapshot` 不入库**（已写入 `.gitignore`），因此 CI 只生成、不比对，`Check gas snapshots` 不会再让流水线变红。每次 CI 运行都会跑一次 `forge snapshot`（非 Fork），把生成的 `.gas-snapshot` 作为 `gas-snapshot` artifact 上传，Gas 数据随时可查，也不需要靠人记得去跑。

基线不直接入库的原因：绝对 Gas 数值与执行平台和 forge 构建绑定。同一个提交、同一个 `v1.7.1` 版本号，Windows 本地与 Linux Runner 之间每个用例仍存在固定偏移（实测从 +7000 到 +23 万 gas，setUp 越重偏移越大），跨环境直接比对必然全量误报。

发布前需要正式基线时，按三步恢复：

1. 从最近一次 CI 运行下载 `gas-snapshot` artifact，用其中的文件替换仓库根目录的 `.gas-snapshot`；
2. 删除 `.gitignore` 里的 `/.gas-snapshot` 一行，把该文件提交入库；
3. 把 `.github/workflows/test.yml` 里的 `Generate gas snapshot (artifact only)` 步骤改回 `forge snapshot --check --no-match-path 'test/fork/**'`。

恢复之后，任何有意的 Gas 变化都需要先审查快照差异（`forge snapshot --diff .gas-snapshot`）再更新基线。

### Anvil

```shell
$ anvil
```

### Deployment

```shell
$env:SEPOLIA_RPC_URL="..."
$env:MAINNET_RPC_URL="..."
$env:PRIVATE_KEY="..."
forge script script/deploy/DeployAll.s.sol:DeployAll --rpc-url sepolia -vvvv
```

是否广播由 `PRIVATE_KEY` 决定，不是由 `--broadcast` 决定：设置 `PRIVATE_KEY` 时脚本自行进入广播上下文并写出 Manifest；不设置时脚本在 `_writeManifestIfBroadcast` 处直接返回，属于模拟部署，不产生地址、交易或 Manifest 文件。Fork 测试只读取 RPC 与 fork 配置，不读取 `PRIVATE_KEY`。

#### Sepolia 部署记录

项目当前只记录测试网部署；部署完成后将下表中的 `TBD` 替换为实际地址、交易哈希和区块号。`ModuleLifecycleGuard`、`RedemptionManager` 和 `RedemptionTimelock` 是账户继承的内部组件，不是单独部署的合约，不应填写独立地址。表中的 `TBD` 表示该值要到发布阶段才产生，属 `spec/07` §9.1 的“待补”状态，不是遗漏；含 `TBD` 的表格不得称为可复现发布记录。

| 合约或角色 | 地址 | 部署交易哈希 | 区块号 | 备注 |
| --- | --- | --- | --- | --- |
| ERC-4337 v0.7 EntryPoint | `0x0000000071727De22E5E9d8BAf0edAc6f37da032` | 外部既有部署 | TBD | canonical EntryPoint |
| Owner 多签 | TBD | N/A | N/A | 账户执行、模块治理和赎回权限 |
| PolicyAdmin 多签 | TBD | N/A | N/A | 仅负责延迟策略配置，建议与 Owner 分离 |
| OwnerValidator | TBD | TBD | TBD | `DeployAll` 输出 |
| RiskControlHook | TBD | TBD | TBD | `DeployAll` 输出 |
| PolicyManager | TBD | TBD | TBD | `DeployAll` 输出 |
| DenylistPolicy | TBD | TBD | TBD | 由 PolicyManager 构造 |
| AmountLimitPolicy | TBD | TBD | TBD | 由 PolicyManager 构造 |
| FrequencyLimitPolicy | TBD | TBD | TBD | 由 PolicyManager 构造 |
| GuardedAccountFactory | TBD | TBD | TBD | `DeployAll` 输出 |
| GuardedSmartAccount 示例账户 | TBD | TBD | TBD | `DeployAll` 输出 |

#### 部署后验证与覆盖率记录

| 项目 | 结果 | 命令或证据 |
| --- | --- | --- |
| 网络 | Sepolia (`11155111`) | `DeployAll` 部署输出 |
| 部署 commit | TBD | `git rev-parse HEAD` |
| 部署时间 | TBD | 记录 UTC 时间 |
| 部署 Manifest | TBD | `DeployAll` 广播后生成的 Manifest |
| `forge fmt --check` | TBD | 格式门禁 |
| `forge build` | TBD | 编译结果 |
| 非 Fork 测试 | TBD | `forge test --no-match-path 'test/fork/**'` |
| Fork 测试 | TBD | `forge test --match-path 'test/fork/*.t.sol'` |

#### 主源码逐合约覆盖率

| 主源码文件 | Lines | Statements | Branches | Functions |
| --- | ---: | ---: | ---: | ---: |
| `src/account/AccountExecutionGuard.sol` | 100.00% (27/27) | 100.00% (33/33) | 100.00% (7/7) | 100.00% (3/3) |
| `src/account/GuardedAccountFactory.sol` | 100.00% (41/41) | 93.48% (43/46) | 60.00% (6/10) | 100.00% (8/8) |
| `src/account/GuardedSmartAccount.sol` | 97.08% (133/137) | 90.45% (142/157) | 54.29% (19/35) | 100.00% (34/34) |
| `src/governance/ModuleLifecycleGuard.sol` | 100.00% (17/17) | 100.00% (27/27) | 100.00% (10/10) | 100.00% (3/3) |
| `src/hooks/RiskControlHook.sol` | 95.65% (66/69) | 96.43% (81/84) | 70.83% (17/24) | 100.00% (11/11) |
| `src/libraries/EntryPointConfig.sol` | 100.00% (3/3) | 100.00% (4/4) | 100.00% (1/1) | 100.00% (1/1) |
| `src/libraries/ExecutionDecoder.sol` | 98.31% (116/118) | 98.12% (157/160) | 85.71% (18/21) | 100.00% (23/23) |
| `src/policies/AmountLimitPolicy.sol` | 100.00% (40/40) | 100.00% (36/36) | 87.50% (14/16) | 100.00% (9/9) |
| `src/policies/DenylistPolicy.sol` | 100.00% (19/19) | 94.12% (16/17) | 87.50% (7/8) | 100.00% (7/7) |
| `src/policies/FrequencyLimitPolicy.sol` | 100.00% (36/36) | 100.00% (32/32) | 84.62% (11/13) | 100.00% (9/9) |
| `src/policies/PolicyManager.sol` | 99.16% (118/119) | 95.54% (107/112) | 85.00% (34/40) | 100.00% (27/27) |
| `src/redemption/RedemptionManager.sol` | 100.00% (42/42) | 94.44% (34/36) | 87.50% (14/16) | 100.00% (11/11) |
| `src/redemption/RedemptionTimelock.sol` | 100.00% (7/7) | 100.00% (9/9) | 100.00% (2/2) | 100.00% (2/2) |
| `src/validators/OwnerValidator.sol` | 100.00% (41/41) | 100.00% (52/52) | 100.00% (13/13) | 100.00% (9/9) |
| **`src/` 主源码合计（按覆盖数量加权）** | **98.60% (706/716)** | **96.15% (774/805)** | **80.56% (174/216)** | **100.00% (157/157)** |

上表的逐合约数据来自 `forge coverage` 的 `src/` 行；最下面的 `src/` 合计不是各行百分比的平均值，而是将所有主源码合约的“已覆盖数量”和“总数量”分别相加后计算。完整 `forge coverage` 汇总还会把 `script/`、`test/fixtures/`、`test/handlers/` 和 `test/mocks/` 纳入报告分母，这些文件不是发布的主合约，且很多脚本不会在普通测试中执行，因此会拉低全仓库数字。正式发布记录应同时保留完整原始输出，但以本表的 `src/` 主源码口径作为主合约覆盖率指标。

覆盖率记录必须同时保存命令、commit、Foundry 版本和完整输出；测试或 Fork 的实际执行状态必须如实记录，不能填写为 0% 或通过。

### Cast

```shell
$ cast <subcommand>
```

### Help

```shell
$ forge --help
$ anvil --help
$ cast --help
```
