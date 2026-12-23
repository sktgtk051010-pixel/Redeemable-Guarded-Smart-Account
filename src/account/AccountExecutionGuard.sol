// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {Execution, IERC7579Hook} from "../interfaces/AccountInterfaces.sol";
import {ExecutionDecoder} from "../libraries/ExecutionDecoder.sol";

/// @title AccountExecutionGuard
/// @notice 账户各执行入口共享的 Risk Hook、解码和目标调用路径。
abstract contract AccountExecutionGuard {
    error CallFailed(bytes revertData);

    /**
     * @notice 返回账户关联的 Risk Hook 地址。
     * @dev 由具体账户合约 override 提供账户自己的 Hook 地址，
     *      并由 _executeWithRisk 在执行前后间接调用。
     * @return Risk Hook 地址
     */
    function _riskHookAddress() internal view virtual returns (address);

    /**
     * @notice 返回账户是否已进入赎回后的风险策略旁路状态。
     * @dev 由具体账户合约 override 读取账户自身的赎回状态。
     *      该判据与 RiskControlHook 内部的旁路判据必须始终一致（`redemptionState == Redeemed`）；
     *      旁路成立时账户完全不调用 Risk Hook，因此 Hook 自身不可用时已赎回账户仍能完成转账。
     * @return 账户是否已进入风险策略旁路状态
     */
    function _isRiskBypassed() internal view virtual returns (bool);

    /**
     * @notice 校验已安装 Executor 的执行列表。
     * @dev 具体账户必须在公共解码结果上增加 Executor 专属限制，避免再次解码原始 calldata。
     * @param executions 已由 ExecutionDecoder 解码的执行列表
     */
    function _validateExecutorExecutions(Execution[] memory executions) internal view virtual;

    /**
     * @notice 执行 Owner 或 EntryPoint 发起的调用集合。
     * @dev 该入口不是 Executor 路径，因此转调时固定 `fromExecutor = false`；
     *      “账户是否已赎回”由 `_isRiskBypassed()` 在执行时判断，与该参数无关。
     * @param caller 发起账户执行的调用者
     * @param mode ERC-7579 execution mode
     * @param executionCalldata 编码后的执行数据
     * @return returnData 每个目标调用返回的数据
     */
    function _executeWithRisk(address caller, bytes32 mode, bytes memory executionCalldata)
        internal
        returns (bytes[] memory returnData)
    {
        return _executeWithRisk(caller, mode, executionCalldata, false);
    }

    /**
     * @notice 执行经过准入检查、Risk Hook 和目标调用检查的调用集合。
     * @dev `fromExecutor` 表示"调用者是已安装的 Executor"，只决定是否追加 Executor 专属限制；
     *      账户是否已赎回由 `_isRiskBypassed()` 独立判断，两者互不代表。
     * @param caller 发起账户执行的调用者
     * @param mode ERC-7579 execution mode
     * @param executionCalldata 编码后的执行数据
     * @param fromExecutor 调用者是否为已安装的 Executor
     * @return returnData 每个目标调用返回的数据
     */
    function _executeWithRisk(address caller, bytes32 mode, bytes memory executionCalldata, bool fromExecutor)
        internal
        returns (bytes[] memory returnData)
    {
        // 旁路判定放在账户侧：Redeemed 后完全不触碰 Risk Hook，
        // 因此 Hook 自身不可用时已赎回账户仍能完成转账（赎回状态机不经过 Hook，可独立推进）。
        bool bypassed = _isRiskBypassed();

        // 准入先于 Hook：调用形状由账户自己判定，Redeemed 只跳过 Hook 与策略，
        // 不跳过"账户支持哪些调用形状"，因此非法形状不会因赎回而放行。
        Execution[] memory executions = ExecutionDecoder.decodeMemory(mode, executionCalldata);
        if (fromExecutor) _validateExecutorExecutions(executions);
        ExecutionDecoder.requireAdmissible(address(this), executions);

        bytes memory hookData;
        if (!bypassed) {
            hookData = IERC7579Hook(_riskHookAddress()).preCheck(caller, msg.value, abi.encode(mode, executionCalldata));
        }

        returnData = new bytes[](executions.length);

        for (uint256 i; i < executions.length; ++i) {
            returnData[i] = _performCall(executions[i].target, executions[i].value, executions[i].callData);
        }

        if (!bypassed) {
            IERC7579Hook(_riskHookAddress()).postCheck(hookData);
        }
    }

    /**
     * @notice 调用单个目标并校验目标返回结果。
     * @param target 目标地址
     * @param value 目标子调用携带的原生 ETH 数量，单位为 wei
     * @param callData 目标调用数据
     * @return result 被调用目标返回的数据
     */
    function _performCall(address target, uint256 value, bytes memory callData) private returns (bytes memory result) {
        (bool success, bytes memory returndata) = target.call{value: value}(callData);
        if (!success) {
            revert CallFailed(returndata);
        }
        if (
            callData.length == 68
                && ExecutionDecoder.selectorMemory(callData) == ExecutionDecoder.ERC20_TRANSFER_SELECTOR
        ) {
            if (returndata.length != 32) {
                revert CallFailed(returndata);
            }
            bool transferSucceeded = abi.decode(returndata, (bool));
            if (!transferSucceeded) revert CallFailed(returndata);
        }
        return returndata;
    }
}
