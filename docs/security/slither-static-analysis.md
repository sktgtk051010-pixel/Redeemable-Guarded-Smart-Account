# Solidity 项目安全自查报告

## 1. 报告定位

本文是基于当前源码的内部安全自查记录，不是第三方审计报告，也不构成“无漏洞”、资产安全保证或生产部署许可。

本次重点核查账户执行入口、EntryPoint 绑定、Validator、Hook、PolicyManager、三类策略、模块生命周期、赎回旁路、回滚和跨账户隔离。

## 2. 本次 Slither 执行结果

执行命令：

```powershell
slither . --compile-force-framework foundry --disable-color
```

运行环境：

| 项目 | 结果 |
|---|---|
| Slither | 0.8.3 |
| crytic-compile | 0.2.4 |
| Solidity | 0.8.27 |
| 构建框架 | Foundry |
| 编译过程 | `forge build` 成功，117 个文件编译成功 |
| Slither 分析结果 | `0 contracts with 78 detectors` |
| Slither 诊断 | `No contract was analyzed` |

本次 Slither 没有获得有效的合约分析结果。工具只报告了 Solidity 版本提示，没有生成可以归因于当前源码的 detector 漏洞清单。

因此，本报告明确禁止以下表述：

- “Slither 发现零漏洞”；
- “Slither 已完成当前项目扫描”；
- “项目已经通过静态分析”。

原因是当前 Python 3.6 环境只能安装到 Slither 0.8.3，旧版 `crytic-compile` 与当前 Foundry 输出不兼容。`forge build` 成功不等于 Slither 成功分析。

## 3. 当前动态验证状态

| 检查 | 当前结果 |
|---|---|
| `forge build` | 通过，Solidity 0.8.27；仅有本机 Foundry signature cache 权限警告 |
| `forge test --no-match-path 'test/fork/**'` | 135 passed、0 failed、0 skipped |
| `forge test --match-path 'test/fork/*.t.sol'` | 0 passed、13 failed；全部因 Mainnet RPC 连接超时 |
| `forge fmt --check` | 失败；`test/fixtures/BaseTest.sol:36` 存在行尾空格 |
| 真实 EntryPoint Fork | 本次未获得有效证据 |
| 真实 ERC-20 Fork | 本次未获得有效证据 |

非 Fork 测试通过只能说明已执行场景下的行为符合断言，不能替代真实 EntryPoint、真实 Token、Slither 或外部审计。

## 4. 人工核查到的安全控制

### 4.1 EntryPoint 绑定

[`EntryPointConfig.sol`](../../src/libraries/EntryPointConfig.sol) 的 `requireCanonicalV07` 同时检查 canonical v0.7 地址和 `code.length`。`GuardedSmartAccount` 构造器和 `GuardedAccountFactory` 构造器均调用该校验。

当前没有发现账户把任意非零地址当作 EntryPoint 的问题。真实链上代码和真实 EntryPoint 行为仍需 Fork 验证。

### 4.2 初始化与绑定

[`GuardedSmartAccount.initialize`](../../src/account/GuardedSmartAccount.sol) 只接受 immutable `initializer`，并设置一次 `_initialized`。初始化同时绑定 Owner、PolicyAdmin、Validator、Risk Hook 和 PolicyManager，并校验 `trustedHook`。

Factory 使用 CREATE2 部署账户并在同一流程中初始化；初始化回调或策略注册失败时依赖 EVM 原子回滚。

### 4.3 UserOperation 与 Validator

账户的 `validateUserOp` 只接受绑定的 EntryPoint，并校验 `userOp.sender == address(this)`；Validator 返回的 `validationData` 原样透传。

[`OwnerValidator.sol`](../../src/validators/OwnerValidator.sol) 对无效签名返回 ERC-4337 `SIG_VALIDATION_FAILED`，而不是把无效签名当成成功。nonce 唯一性由 EntryPoint 管理，Validator 本身不写 nonce。

### 4.4 Hook 强制执行

`execute`、`executeUserOp` 和 `executeFromExecutor` 都汇入 `AccountExecutionGuard._executeWithRisk`，执行顺序为：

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

Executor 必须已安装，不能把账户作为目标，进入 `Redeemed` 后失效。受保护 Hook 不能被普通卸载、自调用或 Executor 卸载。

### 4.5 Policy 权限

[`PolicyManager.sol`](../../src/policies/PolicyManager.sol) 使用固定的 `trustedHook` 限制账户注册和 `checkBatch`；PolicyAdmin 只能排队、执行或取消延迟规则，不能直接取得账户资产执行权限。

三个策略地址在 PolicyManager 构造阶段部署并固定，策略写操作要求 `onlyPolicyManager`。当前未发现普通外部地址可以直接调用三个策略修改账户规则的路径。

### 4.6 Decoder 与资产边界

[`ExecutionDecoder.sol`](../../src/libraries/ExecutionDecoder.sol) 只支持 canonical single/batch call、原生 ETH 转账和严格的 ERC-20 `transfer(address,uint256)` 形状。

当前拒绝 delegatecall、staticcall、try-mode、未知 selector、`approve`、`transferFrom`、NFT、DEX、Router 和任意复杂 calldata。账户执行守卫还要求 ERC-20 返回严格的 32-byte `bool true`。

### 4.7 回滚与状态隔离

非 Fork 测试已覆盖目标失败、批量子调用失败、策略计数回滚、恶意 Token 回调、恶意目标重入、恶意模块回调和多账户 storage 隔离。

项目使用普通 Solidity storage，没有 ERC-7201、ERC-1967、代理、clone 或项目自研内联汇编。

## 5. 需要处理或持续复核的问题

### S-01：Slither 当前没有完成有效分析

| 项目 | 结论 |
|---|---|
| 类型 | 工具链阻塞，不是已确认的合约漏洞 |
| 优先级 | P1，发布前必须处理 |
| 证据 | Slither 0.8.3 输出 `No contract was analyzed` |
| 影响 | 当前没有可靠的 detector 结果，不能宣称静态分析通过 |
| 建议 | 使用兼容当前 Foundry 的 Python/Slither/crytic-compile 组合重新运行，并确认分析合约数大于 0 |

### S-02：`RiskContext.value` 的语义需要统一

[`AccountExecutionGuard.sol`](../../src/account/AccountExecutionGuard.sol) 传入 Hook 的是外层账户调用的 `msg.value`；[`ExecutionDecoder.contextFor`](../../src/libraries/ExecutionDecoder.sol) 将该值写入 `RiskContext.value`，而目标子调用实际使用的 ETH 数量来自 `Execution.value`。

当前三个策略使用 `context.amount`，没有读取 `context.value`，因此本次没有确认由此产生的限额绕过。但如果未来策略使用 `RiskContext.value`，可能把外层总 value 误当成每个子调用的 value。

| 项目 | 结论 |
|---|---|
| 类型 | 源码语义风险/未来扩展风险 |
| 优先级 | P1 |
| 当前是否确认可利用 | 否 |
| 建议 | 明确定义字段语义，统一源码、NatSpec 和测试；在修复前不要让新策略依赖该字段 |

### S-03：外部回调路径仍需最终人工审查

账户会调用 Hook、Policy、Token、Target 和模块回调。当前权限检查、固定策略地址、Hook 不可卸载和 EVM 回滚降低了风险，且非 Fork 测试覆盖了部分恶意回调场景。

但项目没有通用 `nonReentrant` 修饰器，安全性依赖调用者校验、selector 白名单、模块状态和原子回滚。新增可替换策略、可升级模块、Fallback 转发或新的外部回调入口时，必须重新审查。

优先级：P1 持续人工复核；当前没有由本次测试确认的可利用重入漏洞。

### S-04：真实 EntryPoint 与真实 Token 尚未获得本次 Fork 证据

13 个 Fork 用例没有进入合约断言阶段，均在连接 Mainnet RPC 时超时。因此以下结论仍未被本次运行验证：

- 真实 EntryPoint 的无效签名、sender、nonce replay 和 `validationData` 时间窗口；
- 真实 ERC-20 的 `balanceOf`、`transfer` 和策略计量；
- 真实链上 canonical EntryPoint 接口兼容性。

优先级：P1，恢复可用 RPC 后重新运行，不得把环境失败写成测试通过。

### S-05：测试文件格式检查失败

`forge fmt --check` 指出 [`test/fixtures/BaseTest.sol:36`](../../test/fixtures/BaseTest.sol) 存在行尾空格。这不是已确认的安全漏洞，但会阻碍格式门禁。

本次用户要求替换安全文档，未修改测试文件。若要清零该门禁，应在单独的代码/测试修复任务中处理。

## 6. 未确认的高危问题

基于本次人工核查、已通过的非 Fork 测试和当前 Slither 工具失败状态：

- 未确认 P0 级资产直接盗取漏洞；
- 未确认普通地址绕过 Owner、EntryPoint 或 Hook 的路径；
- 未确认 PolicyAdmin 可以直接执行账户资产的路径；
- 未确认受保护 Hook 可以被普通模块卸载；
- 不能据此证明不存在其他漏洞。

## 7. 修复优先级

### P0

当前没有确认的 P0 漏洞。

### P1

1. 配置兼容的 Slither 工具链，重新完成有效源码扫描。
2. 统一 `RiskContext.value` 与 `Execution.value` 的语义，并补充回归测试。
3. 恢复 Mainnet RPC，重新执行真实 EntryPoint 和真实 ERC-20 Fork 测试。
4. 对 Policy 更新、模块回调、Hook/Token/Target 重入路径进行最终人工审查。

### P2/P3

1. 统一 Custom Error 与 `require` 字符串的错误风格。
2. 修复 `BaseTest.sol:36` 行尾空格。
3. 重新运行 coverage、gas snapshot 和最终版本的静态工具链，并保留原始输出。

## 8. 最终结论

本次确实调用了 Slither，但当前环境的 Slither 0.8.3 没有分析任何合约。因此正确结论是：

> 当前源码已完成人工安全自查和非 Fork 动态回归，但 Slither 静态分析因工具链不兼容未获得有效结果；Fork 真实链路也因 Mainnet RPC 超时未完成。项目暂不具备“静态分析通过”或“可以进入生产发布”的结论。

下一步必须先完成有效 Slither 重跑、`RiskContext.value` 语义决策和真实 Fork 回归，再重新评估发布优先级。
