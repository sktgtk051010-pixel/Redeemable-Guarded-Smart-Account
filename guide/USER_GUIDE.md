# 用户指南

## 1. 这是什么钱包？

这是一个智能合约钱包。它可以在发送资产前检查预先配置的规则，例如收款目标是否被禁止、单笔金额是否过大，以及一段时间内的交易次数是否超限。

它还对“关闭保护”的过程增加等待期。账户所有者可以发起赎回，但不能在发起后立即让风控失效。

当前仓库没有网页前端。账户创建、配置和交易操作需要通过部署脚本、Foundry 测试或其他兼容 ERC-4337 的开发者工具完成。

## 2. 与普通钱包有什么不同？

| 项目 | 普通 EOA 钱包 | 本项目智能账户 |
| --- | --- | --- |
| 控制方式 | 私钥直接签名交易 | Owner 签名由账户内 Validator 验证 |
| 交易入口 | 链上 EOA 交易 | 直接 `execute`、ERC-4337 UserOperation 或已安装 Executor |
| 风控 | 通常由前端或服务端提供 | 由账户执行路径中的 Risk Hook 强制检查 |
| 规则 | 取决于应用 | denylist、金额和固定窗口次数策略 |
| 退出保护 | 通常没有账户级等待期 | 赎回需要经过 Timelock |

这不是“绝对安全钱包”。时间锁不能消除私钥泄露、合约漏洞、外部 Token 行为或网络故障带来的全部风险。

## 3. 钱包可以做什么？

在当前实现中，钱包可以：

- 接收 ETH；
- 发送 ETH 到非零目标地址；
- 发送符合严格 ABI 和返回值要求的 ERC-20 `transfer`；
- 将多个受支持调用组成 fail-on-error batch；
- 通过 ERC-4337 v0.7 形状的 UserOperation 执行受保护操作；
- 在账户治理权限下安装受支持的模块，但不能卸载或替换强制 Risk Hook；
- 发起、取消、成熟和完成赎回状态机。

不支持的操作会明确失败，而不是被当作普通交易放行。完整矩阵见 [`TRANSACTION_SUPPORT.md`](./TRANSACTION_SUPPORT.md)。

## 4. 账户如何创建？

当前由 `GuardedAccountFactory` 使用 `CREATE2` 创建账户，并在同一交易中完成：

1. 绑定项目锁定的 ERC-4337 v0.7 canonical EntryPoint、Validator、Risk Hook 和 PolicyManager；
2. 设置 Owner、PolicyAdmin 和时间锁参数；
3. 安装 OwnerValidator；
4. 安装并初始化 RiskControlHook；
5. 注册三个策略；
6. 检查账户已经处于受保护状态。

初始化任一步骤失败，整个创建交易回滚，不会留下一个可正常使用但没有启用风控的账户。

生产配置建议将 Owner 与 PolicyAdmin 分开，并分别设置为独立多签地址：Owner 负责签名执行、模块治理和赎回，PolicyAdmin 只负责延迟策略变更。当前项目不实现多签本身；Owner 使用多签合约时，需确认该合约提供兼容 ERC-1271 的签名验证，PolicyAdmin 多签则需能够直接调用 PolicyManager 的配置接口。测试或 dry-run 中可以使用普通地址，但不能把默认同地址配置当作生产权限模型。

## 5. 如何发送交易？

使用兼容工具提交交易后，账户会依次进行：

1. 验证调用者或 UserOperation 签名；
2. 解码受支持的执行模式和调用形状；
3. 由 RiskControlHook 检查赎回状态；
4. 由 PolicyManager 调用 denylist、金额和频次策略；
5. 允许后调用目标；
6. 执行完成后调用 Hook 的 `postCheck`。

验证成功不等于执行成功。目标调用失败、Token 返回值不符合要求或任一策略拒绝，整笔操作都会失败。

## 6. 为什么交易会失败？

- 签名无效、Owner 未初始化或 UserOperation 不是由 EntryPoint 调用；
- execution mode 不支持，例如 delegatecall、staticcall 或 try-mode；
- calldata 不是 canonical ETH 转账或严格 ERC-20 `transfer`；
- 收款目标在 denylist 中；
- 单笔金额超过限制；
- 固定时间窗口内金额或次数超过限制（`WindowAmountExceeded` / `WindowCountExceeded`）；若管理员在窗口中途把上限调低到低于已用值，本窗口内会直接报 `WindowAlreadyExceeded` / `WindowCountAlreadyExceeded`，需等窗口滚动或管理员显式重开窗口；
- 未安装的 Executor 试图执行；
- 目标合约或 Token 调用失败；
- ERC-20 没有返回严格的 `bool true`；
- 赎回未成熟或治理调用不满足权限。

交易失败不应被简单归因于“风控”。签名、解析、权限、外部合约和网络 Gas 都可能是原因。

## 7. 三种风控规则

### Denylist

PolicyAdmin 可以排队禁止某个目标地址。配置必须等待 `policyDelay` 到期后才生效。denylist 命中时目标不会被调用。

### 单笔金额

ETH 使用原生 ETH 数量；ERC-20 使用 Token 原始单位。单笔金额超过 `maxSingleAmount` 会被拒绝。

### 固定窗口

策略记录当前窗口的到期时刻、窗口内累计金额或交易次数。窗口到期后的第一笔交易重新开窗并清零统计；**未用完的额度不会结转到下一个窗口**。失败交易依赖 EVM 回滚，不会留下本次失败的计数增量。

窗口中途修改限额时，新上限立即生效，但**已用金额和已用次数不会清零**：可用额度是"新上限 − 已用值"。例如上限从 100 调到 150、本窗口已用 90，则还能用 60；若上限被调到低于已用值（例如降到 50），该资产在当前窗口内会被一直拒绝，直到窗口到期或管理员显式重开窗口。窗口长度的修改（`windowSeconds`）只对下一个窗口生效，不会让当前窗口提前结束。

管理员确实需要清空窗口时，必须显式调用 `resetWindow` 并留下 `WindowReset` 事件；普通限额调整不会产生这个效果。

### 管理员调额和改次数是两件独立的事

金额规则（单笔上限、窗口金额、金额窗长）和次数规则（窗口内最多几笔、次数窗长）各有自己的入口：只改金额不会影响次数配置，只改次数也不会影响金额配置。两条规则共用"该资产是否受控"这个总开关，而这个开关只能在整体配置时一起提交，所以调额度不会顺手把风控关掉。

另一个保护是：同一资产同时只能有一条待生效配置。若已经排了一条（例如正在收紧额度），其他人再次排队会被直接拒绝（`PolicyUpdatePending`），必须先取消原有排队才能提交新的；这样已经公开可见、可能已被审核的收紧决定不会被悄悄替换掉。

## 8. 如何解除风控？

赎回不是把资产自动转到其他地址，而是解除约定的强制风控旁路。流程如下：

1. Owner 或账户自身发起赎回；
2. 状态进入 `RedemptionPending`；
3. 等待 `redemptionDelay`；
4. 到期后任何地址都可以调用 `matureRedemption()` 记录成熟，但 `completeRedemption()` 仍需要 Owner 或账户自身调用；
5. 状态进入 `Redeemed`，账户此后不再调用 Risk Hook，也不再做策略检查，但账户权限仍然有效。

等待期间仍然受 Risk Hook 保护，不能通过提前完成来绕过等待期。普通模块治理也不能卸载受保护 Hook。到期只会让状态具备成熟条件，不会自动让 Hook 旁路；必须完成赎回并把账户状态写入 `Redeemed`。

赎回完成后有一个实际差别值得知道：**转账不再依赖 Risk Hook 能不能正常工作**。旁路判定发生在账户自己这边——只要账户已经处于 `Redeemed`，账户就直接发起调用，不再询问 Hook。所以即使风控组件因故障每次都报错，已赎回账户照样能把钱转出去；反过来，还没完成赎回的账户仍然要经过 Hook，Hook 一直报错时转不出去，只能先走完赎回时间锁。另外，赎回放开的是 Owner 这条路径，已安装的执行器（Executor）在赎回后依旧被禁用。

## 9. 用户视角生命周期

```mermaid
flowchart TD
    A[开发者工具创建账户] --> B[原子初始化 Owner、Validator、Hook 和策略]
    B --> C[受保护运行]
    C --> D[用户提交 ETH 或 ERC-20 操作]
    D --> E{授权与风控通过?}
    E -->|是| F[执行并更新策略计数]
    E -->|否| G[交易失败，目标不执行]
    C --> H[Owner 发起赎回]
    H --> I[等待时间锁]
    I --> J{是否到期?}
    J -->|否| I
    J -->|是| K[完成赎回，进入 Redeemed]
```

## 10. 风控拒绝流程

```mermaid
flowchart TD
    A[提交交易或 UserOperation] --> B[OwnerValidator 验证授权]
    B -->|失败| X[拒绝：签名或调用者无效]
    B -->|成功| C[ExecutionDecoder 解析 mode 和 calldata]
    C -->|不支持| Y[拒绝：调用形状或 mode 不支持]
    C -->|成功| D[RiskControlHook.preCheck]
    D --> E[PolicyManager]
    E --> F[DenylistPolicy]
    F --> G[AmountLimitPolicy]
    G --> H[FrequencyLimitPolicy]
    H -->|拒绝| Z[拒绝：策略不允许]
    H -->|允许| I[调用目标]
    I -->|失败| Q[整笔回滚]
    I -->|成功| J[RiskControlHook.postCheck]
```

## 11. 常见问题

### 这是普通钱包吗？

不是。它是由 Solidity 合约控制的智能账户，Owner 签名只是其中一个授权来源。

### 钱包需要助记词吗？

当前代码使用 Owner 地址和 ECDSA 签名，不提供助记词管理、社交恢复或硬件钱包界面。

### 谁控制钱包？

Owner 控制执行授权、模块治理和赎回；PolicyAdmin 只负责延迟配置风险规则，不能直接获得账户资产执行权限。PolicyAdmin 在初始化时绑定，当前不能轮换；丢失后策略无法继续配置，部署时应使用可恢复的治理地址。

### 可以使用 DeFi 或 NFT 吗？

当前 canonical decoder 不接受任意合约 calldata，因此不能把 DeFi、NFT 或复杂协议调用视为已支持能力。

### 可以取消风控吗？

可以通过赎回流程退出约定的强制策略，但需要等待时间锁，不能立即完成。

### Sepolia ETH 是真实 ETH 吗？

不是。Sepolia 是测试网络，测试币没有主网资产价值。

### 风控能否保证资产绝对安全？

不能。它只覆盖明确列出的账户入口、调用形状、策略和信任假设；私钥泄露、合约漏洞、外部 Token 异常和错误配置仍然是风险。

## 12. 用户风险说明

- 保管好 Owner 私钥；时间锁不是私钥泄露后的绝对保险；
- 本项目不把内部测试和自查报告表述为正式外部审计；
- 测试网测试不代表主网安全；
- Fork 测试验证的是指定区块的链上兼容性，不是完整安全证明；
- PolicyAdmin 配置错误可能导致拒绝服务或不符合预期的规则；
- 未明确支持的操作应视为不支持，不应通过绕过 Hook 的方式强行使用。
