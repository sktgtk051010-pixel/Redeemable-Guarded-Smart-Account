// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {PolicyTypes} from "../libraries/PolicyTypes.sol";

/// @title IRedemptionManager
/// @notice 赎回状态机的外部接口。
interface IRedemptionManager {
    /**
     * @notice 发起赎回并记录时间锁成熟时间。
     */
    function initiateRedemption() external;

    /**
     * @notice 在时间锁成熟前取消赎回。
     */
    function cancelRedemption() external;

    /**
     * @notice 将已到期的赎回从 Pending 转为 Redeemable。
     */
    function matureRedemption() external;

    /**
     * @notice 完成已成熟的赎回并进入 Redeemed 状态。
     */
    function completeRedemption() external;

    /**
     * @notice 返回账户赎回状态以及可成熟时间。
     * @return state 当前赎回状态
     * @return redeemAfter 赎回可成熟的时间点
     */
    function redemptionState() external view returns (PolicyTypes.RedemptionState state, uint64 redeemAfter);
}
