// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {PolicyTypes} from "../libraries/PolicyTypes.sol";

/// @title IRiskPolicy
/// @notice 独立风控策略模块的账户生命周期和检查接口。
interface IRiskPolicy {
    /**
     * @notice 执行当前合约中 onAccountInstall 对应的处理。
     * @param account 智能账户地址
     */
    function onAccountInstall(address account) external;

    /**
     * @notice 检查执行上下文是否满足当前风险策略。
     * @param context 风险策略检查上下文
     */
    function check(PolicyTypes.RiskContext calldata context) external;
}
