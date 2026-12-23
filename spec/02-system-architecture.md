# 系统架构规约

## 1. 适用范围与架构基线

本文定义完整账户系统的组件边界和唯一受保护执行路径。当前仓库采用自包含、与 OpenZeppelin `AccountERC7579Hooked` 语义兼容的账户内核，没有导入 OpenZeppelin 账户实现；这样不会把未安装的第三方 API 描述成已集成能力。EntryPoint 固定 ERC-4337 v0.7，账户和 Factory 构造器要求 canonical 地址及链上代码，部署地址、代码版本和网络仍以 [`./07-storage-version-spec.md`](./07-storage-version-spec.md) 的 Release Manifest 为准。

## 2. 组件边界

| 组件 | 主要职责 | 明确不做 |
| --- | --- | --- |
| `GuardedSmartAccount` | EntryPoint 入口、ERC-7579 执行、模块注册、Owner 治理、赎回状态 | 不自行解释签名，不保存策略运行状态 |
| `GuardedAccountFactory` | CREATE2 部署、canonical EntryPoint/模块绑定和原子初始化 | 不参与已部署账户的日常资产执行 |
| `OwnerValidator` | 校验 Owner 对 `userOpHash` 的签名：EOA 用本地 `ecrecover`，合约 Owner 静态调用其 `IERC1271.isValidSignature(userOpHash, signature)`，仅 `0x1626ba7e` 算通过（revert 或其他值降级为 `validationData = 1`）；对外另提供账户级 ERC-1271 查询 | 不执行资产转移，不安装/卸载模块 |
| `RiskControlHook` | 解析 canonical 执行上下文、治理 selector 白名单、赎回旁路和策略调用 | 不拥有账户资产，不修改 Owner，不安装/卸载模块 |
| `PolicyManager` | 固定策略编排、账户注册、策略配置延迟和策略状态查询 | 不执行账户资产调用，不改变赎回状态 |
| `DenylistPolicy` / `AmountLimitPolicy` / `FrequencyLimitPolicy` | 分别处理 denylist、金额和固定窗口次数 | 不拥有账户治理权，只接受 PolicyManager 调用 |
| `RedemptionManager` / `RedemptionTimelock` | Account 内部逻辑：排队、取消、成熟、完成赎回 | 不依赖 Hook 自愿卸载来完成退出 |
| `PolicyAdmin` | 排队和执行 PolicyManager 规则变更 | 不得调用账户资产执行或改变赎回状态 |
| EntryPoint v0.7 | 处理 UserOperation 和费用 | 不替代账户内部资产风控 |
| Bundler/Paymaster | 链下收集/费用协作（当前工程只作外部依赖） | 不被当作强制安全边界 |

## 3. 分层架构与当前部署关系

```mermaid
flowchart TB
    subgraph External[外部基础设施]
        EP[ERC-4337 v0.7 EntryPoint]
        BU[Bundler]
        PM[可选 Paymaster]
        T[ETH / 配置 ERC-20 / 目标合约]
    end
    subgraph AccountLayer[账户层]
        A[GuardedSmartAccount]
        G[账户内 ModuleLifecycleGuard]
        R[账户内 RedemptionManager + Timelock]
    end
    subgraph ModuleLayer[模块层]
        V[OwnerValidator]
        H[RiskControlHook]
        P[PolicyManager]
        BL[DenylistPolicy]
        AL[AmountLimitPolicy]
        FL[FrequencyLimitPolicy]
    end
    subgraph Shared[接口与库]
        I[AccountInterfaces]
        L[ExecutionDecoder]
    end
    BU --> EP
    PM -.费用协作.-> EP
    EP -->|validateUserOp / execute| A
    A --> V
    A --> H
    H --> P
    P --> BL
    P --> AL
    P --> FL
    A --> G
    A --> R
    A --> L
    A --> I
    A --> T
    H -.只读紧凑 redemption state.-> A
```

当前实际部署边界包括 `GuardedSmartAccount`、`GuardedAccountFactory`、`OwnerValidator`、`RiskControlHook`、`PolicyManager` 及三个独立策略合约。`ModuleLifecycleGuard`、`RedemptionManager` 和 `RedemptionTimelock` 是由 Account 继承并实际参与执行的内部组件，不作为独立资产控制主体部署。

### 3.1 组件部署关系

1. 部署 `OwnerValidator`、`RiskControlHook` 和 `PolicyManager`；`PolicyManager` 构造函数部署三个独立策略并固定其 PolicyManager 权限。
2. 部署 `GuardedAccountFactory(entryPoint, validator, riskHook, policyManager)`，Factory 成为新账户 constructor 的唯一 `initializer`。
3. Factory 使用 CREATE2 部署 `GuardedSmartAccount(entryPoint, factory)`，随后在同一交易中调用 `initialize(owner, policyAdmin, validator, riskHook, policyManager, redemptionDelay, policyDelay, validatorData)`。
4. Account 先建立自身和赎回状态，再调用 Validator `onInstall` 与 Hook `onInstall`；Hook 注册账户到 PolicyManager，PolicyManager 再向三个策略登记该账户。登记只建立空账本（两个限额策略的 `enabled` 均为 `false`，限额与窗口计数均为 0），**不写入任何默认限额**；因此新账户在任何资产上的第一次转账都会被 `PolicyMissing` 拒绝，直到 PolicyAdmin 通过整体入口配置并等待 `policyDelay` 生效。
5. 任一初始化回调、策略注册或参数校验失败，整个 CREATE2/初始化交易回滚，不产生可用但未保护的账户。

### 3.2 权限与状态所有权

| 状态/动作 | 权威组件 | 允许写入主体 | 读取主体 |
|---|---|---|---|
| Owner、Validator、Hook、PolicyManager、PolicyAdmin | `GuardedSmartAccount` 普通 storage | Factory 初始化；Owner/self 的模块治理 | Account、Hook、查询调用者 |
| Owner 签名配置 | `OwnerValidator._owners[account]` | 账户调用 `onInstall/onUninstall` | Validator、账户验证路径 |
| denylist | `DenylistPolicy._denied[account][target]` | PolicyManager 的延迟配置 | DenylistPolicy、Hook、外部查询 |
| 单笔/窗口金额 | `AmountLimitPolicy._policies[account][asset]` | PolicyManager 到期配置；Hook 链路更新窗口金额 | AmountLimitPolicy、PolicyManager、外部查询 |
| 窗口次数 | `FrequencyLimitPolicy._policies[account][asset]` | PolicyManager 到期配置；Hook 链路更新次数 | FrequencyLimitPolicy、PolicyManager、外部查询 |
| PolicyManager pending 配置 | `PolicyManager` 普通 struct/mapping | PolicyAdmin 排队/执行/取消 | PolicyManager、Hook、外部查询 |
| 赎回状态和时间戳 | `RedemptionManager` 继承字段 | Owner/账户自身；成熟函数可由任意地址触发 | Account、RiskControlHook、外部查询 |
| 模块安装/卸载标记 | `GuardedSmartAccount._installed` | Owner 或账户自身 self-call | Account、外部查询 |

## 4. 核心调用关系与保护入口

| 入口 | 真实函数 | 授权主体 | 直接调用者（`msg.sender`） | 风控路径 |
|---|---|---|---|---|
| ERC-4337 验证 | `validateUserOp` | Owner（签名） | 仅 `entryPoint` | OwnerValidator 校验签名；不执行资产调用 |
| 标准执行 | `execute` | Owner（UserOp 签名或 Owner 直调） | EntryPoint、Owner 或账户自身 | `_executeWithRisk` → Hook → target call |
| 可选 UserOp 执行 | `executeUserOp` | Owner（签名） | 仅 `entryPoint` | 解码 `execute` calldata 后进入同一 `_executeWithRisk` |
| ERC-7579 Executor 入口 | `executeFromExecutor` | Owner（安装 Executor 时授予） | 仅已安装且未进入 Redeemed 的 Executor | Account 可经 Owner/self 安装 Executor；未授权、账户 self-call 或 Redeemed 状态立即失败；普通操作仍必须进入 Hook |
| 普通治理 | `installModule`/`uninstallModule` | Owner | Owner 或账户自身 | self-call 只允许治理 selector 白名单（判据由 `ExecutionDecoder` 统一实现，账户准入与 Hook 共用）；Hook 不能被卸载 |
| 赎回治理 | `initiate/cancel/completeRedemption` | Owner | Owner 或账户自身 | 状态机改变后由 Hook 读取紧凑赎回状态 `riskState` |
| 赎回成熟 | `matureRedemption` | 无（仅校验到期时间） | 任意地址 | 只推进 Pending → Redeemable，不转移资产 |

账户没有 fallback 资产执行入口，未知 selector 不能被转发。在风控生效期间（Active / RedemptionPending / Redeemable），资产调用只接受直接 ETH call 和已配置 ERC-20 `transfer(address,uint256)`；这里“已配置”指该账户在该资产上的金额与频率策略已启用，未启用资产在检查阶段以 `PolicyMissing` 失败。这是**策略期条件**，不是永久的资产准入：进入 Redeemed 后账户不再调用 Hook，策略层完全不参与，从未配置过的 ERC-20 也能转出。Redeemed 后仍生效的约束有四项：execution mode 白名单、单笔编码长度、**调用形状准入**（`target != address(0)`、空 calldata 只能携带 ETH、非空 calldata 只能是严格 68 字节的 `transfer`、ERC-20 子调用 `value` 必须为 0、金额不得为 0），以及 ERC-20 返回值形状。前三项由账户侧准入在调用 Hook 之前完成，不随赎回旁路。

## 5. 结构图

```mermaid
flowchart LR
    O[Owner signer] --> V[OwnerValidator<br/>module type 1]
    B[Bundler] --> EP[EntryPoint v0.7]
    EP --> A[GuardedSmartAccount]
    A --> V
    A --> H[RiskControlHook<br/>module type 4]
    H --> PM[PolicyManager]
    PM --> P1[DenylistPolicy]
    PM --> P2[AmountLimitPolicy]
    PM --> P3[FrequencyLimitPolicy]
    PA[PolicyAdmin] --> PM
    A --> G[RedemptionManager<br/>account-internal]
    A --> X[Supported target/token]
    H -.read redemption status.-> A
    H -.reject unknown/delegatecall.-> A
```

`RiskControlHook` 可以读取账户的赎回状态，但没有写入账户状态的权限；账户只在完成时间锁赎回时改变状态。图中的 PolicyAdmin 仅通过 PolicyManager 规则变更接口影响策略存储，不获得执行入口。

## 6. UserOperation 完整执行时序

```mermaid
sequenceDiagram
    participant S as Owner
    participant B as Bundler
    participant E as EntryPoint v0.7
    participant A as Account
    participant V as OwnerValidator
    participant H as RiskControlHook
    participant PM as PolicyManager
    participant T as Token/Target

    S->>B: sign PackedUserOperation
    B->>E: handleOps
    E->>A: validateUserOp
    A->>V: validate signature/hash
    V-->>A: validationData
    A-->>E: validation result + prefund
    E->>A: executeUserOp / canonical execute
    A->>A: isRiskBypassed()?
    A->>A: 准入：mode 白名单 + 解码 + 调用形状（始终执行）
    alt 非 Redeemed
    A->>H: preCheck(sender, value, encoded mode/calls)
    H->>A: read Active/Pending/Redeemed state
    H->>PM: checkBatch(account, caller, value, mode, executions)
    PM->>PM: Denylist -> Amount -> Frequency
    H-->>A: hookData, or revert
    end
    A->>T: single call or fail-on-error batch
    T-->>A: return data / revert
    alt 非 Redeemed
    A->>H: postCheck(hookData)
    H-->>A: account identity check
    end
    A-->>E: execution result
```

账户必须让普通 `execute`、`executeUserOp` 和已安装 Executor 入口都调用同一个内部 `_executeWithRisk`。不能仅在前端或某一 ABI 方法上调用 Hook。

按上图可数出的次数：一批交易在解码与准入之后才进入 Hook。非 Redeemed 状态下对 Hook 只有 **2 次回调**（`preCheck` 1 次、`postCheck` 1 次），批内子调用不各自触发一对回调；`_executeWithRisk` 内 `preCheck` 只调用一次 `checkBatch`，`checkBatch` 再对每个参与计量的子调用各做 3 次策略检查（Denylist → Amount → Frequency），因此策略检查次数为 3 × 参与计量子调用数，且全部发生在任何目标调用之前。治理 self-call 不计入计量；整批均为治理 self-call 时为 0 次策略检查。空数组在准入阶段的解码中即 revert `EmptyExecutionBatch`，不产生任何 Hook 回调与策略检查。

**准入在账户侧且先于 Hook**：`_executeWithRisk` 的顺序是 `isRiskBypassed()` → `decodeMemory`（mode 白名单、单笔编码长度、批量非空）→ Executor 专属限制 → `requireAdmissible`（调用形状）→ `preCheck` → 目标调用 → `postCheck`。前四步无条件执行，因此形状非法的交易不会走到 Hook，也不会因为赎回旁路而放行。

**旁路判定在账户侧**：`_executeWithRisk` 先读取账户自身的 `isRiskBypassed()`（`redemptionState == Redeemed`），旁路成立时**完全不调用 Risk Hook**。因此 Hook 自身不可用时，已赎回账户仍能完成转账；未赎回账户仍强制经过 Hook 与三条策略。旁路只覆盖 Hook 与策略，不覆盖准入：已赎回账户提交形状非法的调用，仍然在账户侧被拒绝。`RiskControlHook` 内部保留同一判据的旁路分支，用于纵深防御和直接调用 Hook 的场景，两处判据必须始终一致。

## 7. Hook 前置/后置校验

项目适配层将 `mode` 和 `executionCalldata` 编码为单一 canonical context 传入 ERC-7579 `preCheck` 的 `msgData` 参数。RiskControlHook 只解析：

- single call + revert-on-error；
- batch call + revert-on-error；
- 每个子调用为直接 ETH 转账，或指向 token 的 `transfer(address,uint256)`；调用形状本身已由账户侧准入判定，Hook 这里处理的是"该形状对应的资产是否已配置、是否命中策略"。

失败分两处发生，不要混为一谈。**账户侧准入（Hook 之前，赎回后仍生效）**拒绝：未知或不受支持的 execution mode（含 staticcall、delegatecall、try-mode）、单笔编码不足 52 字节、空批量、`target == address(0)`、空 calldata 且 `value == 0`、任何非 `transfer(address,uint256)` 的 selector（含 `transferFrom`、`approve`）、`transfer` 编码不是 68 字节、ERC-20 子调用携带 `value`、金额为 0，以及非治理 self-call。**`preCheck`（仅非 Redeemed）**拒绝：未配置 token（`PolicyMissing`）、不满足 denylist、超出金额限额或窗口次数的调用。账户自身的 `initiate/cancel/mature/completeRedemption`、`installModule` 和 `uninstallModule` selector 可以作为治理 self-call 进入账户自己的权限检查；这不等同于允许任意 self-call。当前批量执行是 fail-on-error，Hook 按子调用顺序检查并更新计数，任何后续失败都会使整个交易和前置状态回滚，`postCheck` 不承担部分成功补偿。

实现细节区分两种 `value`：目标子调用的 ETH 数量保存在 `Execution.value` 并用于实际目标调用；当前 Account/Hook 传给 `ExecutionDecoder.contextFor` 的 `value` 是外层账户调用的 `msg.value`，写入 `RiskContext.value`。三个内置策略使用解析后的 `context.amount` 进行资产计量，`RiskContext.value` 不作为单个子调用金额使用。

时序图中的 prefund 与业务转账是两条独立路径：`validateUserOp` 向 EntryPoint 支付 `missingAccountFunds` 发生在 Hook 之前，不调用 Hook、不进入三个策略，也不写入任何窗口计数（INV-17）。因此图中的 `A-->>E: validation result + prefund` 不能被理解为“一笔受风控约束的转账”，业务限额也不构成费用预算。

## 8. 风控规则配置流程

1. `PolicyAdmin` 读取当前限额策略，按本次要改的范围选择入口：`queueAmountPolicyUpdate`（只改金额段）、`queueFrequencyPolicyUpdate`（只改频率段），或 `queueLimitPolicyUpdate`（金额段 + 频率段 + 启用开关的整体配置）。
2. PolicyManager 保存 pending policy 和 `effectiveAt = block.timestamp + policyDelay`，并记录本次声明的写入段（`writeAmount` / `writeFrequency` / `writeEnabled`）；旧策略继续生效。已有待生效配置时再次排队会 revert `PolicyUpdatePending`，必须先取消。
3. 等待期结束后，`executeLimitPolicyUpdate` 只对已声明的段调用对应 setter 并发出事件。该步骤只覆盖配置字段，**不清空 `spentInWindow` / `txCount`，也不移动当前窗口的 `windowEnd`**：新限额立即作用于仍在进行的窗口，`windowSeconds` 的新值从下一个窗口起生效。未声明的段完全不被读取或改写，因此调整金额不会覆盖频率配置，也不会改写两条策略的 `enabled`。
4. 错误或不再需要的 pending 更新可由 PolicyAdmin 取消；取消不改变当前生效策略。
5. 需要清空当前窗口（重开账本）时，PolicyAdmin 显式调用 `resetWindow(account, asset)`；该入口不受 `policyDelay` 约束，发出 `WindowReset(account, asset, resetAt)`，是唯一能把窗口累计值归零的配置路径。
6. `Redeemed` 后 RiskControlHook 逻辑旁路；策略配置接口仍可查询/更新，但不再产生受保护资产约束，配置变更不能被表述为继续提供风控。因此“已配置资产”是策略期条件而非永久准入：Redeemed 后未配置资产同样可以转出，配置变更与准入结论都只对风控生效期成立。

策略变更不会直接改变 Owner、模块注册表或赎回状态。推荐部署中 Owner 与 PolicyAdmin 使用不同地址，并分别交由独立多签控制；本项目只接收这两个地址并执行权限隔离，不内置多签合约。若二者相同，必须在部署清单中标记为弱化信任配置。

## 9. 赎回状态转换

```mermaid
stateDiagram-v2
    [*] --> Active
    Active --> RedemptionPending: Owner initiateRedemption
    RedemptionPending --> Active: Owner cancelRedemption
    RedemptionPending --> Redeemable: permissionless mature after delay
    Redeemable --> Redeemed: Owner completeRedemption
    RedemptionPending --> Redeemed: complete calls mature internally when due
    Redeemed --> Redeemed: transfers bypass RiskControlHook
    Active --> Active: rejected duplicate initiation
    Redeemed --> Redeemed: cancel/re-init rejected
```

`Redeemable` 可以通过显式 `matureRedemption()` 落盘，也可以由 `completeRedemption()` 在达到时间后先内部成熟再完成。`RedemptionPending` 和 `Redeemable` 期间风控仍然强制；只有 `Redeemed` 允许旁路。时间戳使用 `block.timestamp`，边界为 `block.timestamp >= redeemAfter`。

### 9.1 赎回安全性、活性与治理边界

- **Safety**：赎回状态机包含 `Active`、`RedemptionPending`、`Redeemable`、`Redeemed` 四态，允许的状态边为 `Active → RedemptionPending`、`RedemptionPending → Active`、`RedemptionPending → Redeemable`、`Redeemable → Redeemed` 以及到期时 `RedemptionPending → Redeemed`（完成函数内部先成熟）。等待期未到时，`matureRedemption()` 和 `completeRedemption()` 都不能完成赎回；`Redeemed` 没有回退边。
- **双视图边界**：`redemptionState()` 可以在时间到达后把 Pending 动态展示为 `Redeemable`，但 `riskState()` 和 `isRiskBypassed()` 读取账户已落盘状态。只有 Owner/账户自身成功执行 `completeRedemption()` 后写入 `Redeemed`，Risk Hook 才会旁路，因此到期本身不会自动解除风控。
- **Liveness 的准确范围**：`matureRedemption()` 是无权限入口，所以任何地址都可以在到期后推动 `Pending → Redeemable`，不需要 keeper 或 Owner 在线；但 `completeRedemption()` 仍由 `onlyRedemptionController` 限制为 Owner 或账户自身，Owner 不可用时不存在独立恢复主体。这里成立的是“成熟步骤的活性”，不是最终完成步骤的无权限活性。
- **PolicyAdmin 约束**：PolicyAdmin 在账户初始化和 PolicyManager 注册时绑定，当前没有轮换或恢复接口。它是不可升级架构下的部署治理约束，不是直接资产盗取权限；PolicyAdmin 丢失会冻结规则配置，错误或恶意配置可能造成拒绝服务。部署时应选择可恢复的治理地址，并在部署清单中记录该限制。

## 10. 模块卸载路径

普通 `uninstallModule` 对 `RiskControlHook` 永久拒绝；不能通过 Owner 的普通 UserOperation、自调用、batch 或 Executor 触发卸载来解除风控。赎回完成不调用 `onUninstall`，而是把账户状态置为 `Redeemed`，RiskControlHook 继续存在但在读取状态后逻辑旁路。这样退出不依赖不可信 Hook 配合。

## 11. 数据流、状态流与信任边界

- **签名数据流**：Owner → UserOperation → EntryPoint → OwnerValidator；签名不直接授予 RiskControlHook 或策略权限。
- **执行数据流**：Account 生成 canonical context → RiskControlHook 解析 → PolicyManager → 三个策略 → 目标/Token call；目标不会直接调用策略模块。
- **状态流**：PolicyAdmin 更新 PolicyManager pending/effective policy；Owner 更新账户 redemption state；金额和次数计数器由独立策略在 Hook 链路中更新。
- **边界**：EntryPoint 是版本化外部单例；Token 是不可信外部合约；Hook 是受账户调用但仍可能恶意/失效的外部模块；Owner 是高权限主体；Bundler/Paymaster 不在链上资产授权边界内。

## 12. 失败处理

- 验证失败、Hook revert、未知调用或目标调用失败 → 整个 UserOperation 执行失败。
- PolicyAdmin 早于 `effectiveAt` 执行 → revert，旧策略保持。
- `onInstall`/任何模块回调失败 → 安装/生命周期操作 revert。
- Hook 永久拒绝服务 → 赎回仍可由 Owner 排队并在等待期后完成；若 Owner 不可用，则当前工程没有独立恢复主体。
- EntryPoint/Bundler 不可用 → 影响可用性，不改变链上状态和安全不变量。
