// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {PolicyTypes} from "../libraries/PolicyTypes.sol";

/// @title IRedemptionManager
/// @notice 赎回状态机的外部接口。
interface IRedemptionManager {
    /**
     * @notice 由赎回控制者发起赎回并记录时间锁成熟时间。
     * @dev 仅在账户处于 Active 状态时可调用。
     */
    function initiateRedemption() external;

    /**
     * @notice 由赎回控制者在时间锁成熟前取消赎回。
     * @dev 仅在账户处于 RedemptionPending 且时间锁尚未成熟时可调用。
     */
    function cancelRedemption() external;

    /**
     * @notice 将已到期的赎回从 RedemptionPending 转为 Redeemable。
     * @dev 该函数无权限限制，但必须等待时间锁成熟。
     */
    function matureRedemption() external;

    /**
     * @notice 由赎回控制者完成已成熟的赎回并进入不可逆的 Redeemed 状态。
     * @dev 账户处于到期的 RedemptionPending 或 Redeemable 状态时均可完成；Pending 状态会先在内部成熟。
     */
    function completeRedemption() external;

    /**
     * @notice 返回账户赎回状态以及可成熟时间。
     * @return state 当前赎回状态
     * @return redeemAfter 赎回可成熟的时间点
     */
    function redemptionState() external view returns (PolicyTypes.RedemptionState state, uint64 redeemAfter);
}
