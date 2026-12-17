// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {IRedemptionManager} from "../interfaces/IRedemptionManager.sol";
import {PolicyTypes} from "../libraries/PolicyTypes.sol";
import {RiskEvents} from "../libraries/RiskEvents.sol";
import {RedemptionTimelock} from "./RedemptionTimelock.sol";

/// @title RedemptionManager
/// @notice 由账户自身持有状态的赎回时间锁状态机。
abstract contract RedemptionManager is IRedemptionManager, RiskEvents {
    error RedemptionUnauthorized(address caller);
    error RedemptionDelayRequired();

    /// @notice 赎回等待时间。
    uint64 private _redemptionDelay;
    /// @notice 当前赎回可成熟的时间点。
    uint64 private _redeemAfter;
    /// @notice 当前赎回状态。
    PolicyTypes.RedemptionState private _redemptionState;

    /// @dev 通过子合约实现的 _redemptionAuthorized 检查当前调用者的赎回权限。
    modifier onlyRedemptionController() {
        if (!_redemptionAuthorized(msg.sender)) revert RedemptionUnauthorized(msg.sender);
        _;
    }

    /**
     * @notice 判断调用者是否具有赎回控制权限。
     * @dev RedemptionManager 负责赎回流程，但不直接保存账户 Owner。
     *      具体账户必须通过 override 提供 Owner 相关的权限判断。
     *      本函数由 onlyRedemptionController 间接调用，不是外部入口。
     * @param caller 发起赎回操作的调用者
     * @return authorized 调用者是否具有赎回权限
     */
    function _redemptionAuthorized(address caller) internal view virtual returns (bool);

    /**
     * @notice 配置账户赎回等待时间并重置赎回状态。
     * @param redemptionDelay_ 赎回等待时间
     */
    function _configureRedemption(uint64 redemptionDelay_) internal {
        if (redemptionDelay_ == 0) revert RedemptionDelayRequired();
        _redemptionDelay = redemptionDelay_;
        _redeemAfter = 0;
        _redemptionState = PolicyTypes.RedemptionState.Active;
    }

    /**
     * @notice 执行当前合约中 redemptionDelay 对应的处理。
     * @return redemptionDelay 账户赎回等待时间
     */
    function redemptionDelay() public view returns (uint64) {
        return _redemptionDelay;
    }

    /**
     * @notice 返回账户赎回状态以及可成熟时间。
     * @dev 当存储状态为 RedemptionPending 且时间锁已成熟时，返回 Redeemable；该判断仅修改返回值，不会更新存储状态。
     * @return state 当前赎回状态
     * @return redeemAfter 赎回可成熟的时间点
     */
    function redemptionState()
        public
        view
        virtual
        override
        returns (PolicyTypes.RedemptionState state, uint64 redeemAfter)
    {
        state = _redemptionState;
        redeemAfter = _redeemAfter;
        if (state == PolicyTypes.RedemptionState.RedemptionPending && RedemptionTimelock.isMature(redeemAfter)) {
            state = PolicyTypes.RedemptionState.Redeemable;
        }
    }

    /**
     * @notice 返回账户当前赎回状态的紧凑数值。
     * @dev 保留该轻量视图供 RiskControlHook 判断是否进入 Redeemed 旁路；完整状态请使用 redemptionState()。
     * @return redemptionStateCode 当前赎回状态编号
     */
    function riskState() public view virtual returns (uint8 redemptionStateCode) {
        return uint8(_redemptionState);
    }

    /**
     * @notice 判断账户是否已进入赎回后的风险策略旁路状态。
     * @return 账户是否已进入风险策略旁路状态
     */
    function isRiskBypassed() public view virtual returns (bool) {
        return _redemptionState == PolicyTypes.RedemptionState.Redeemed;
    }

    /**
     * @notice 发起赎回并记录时间锁成熟时间。
     */
    function initiateRedemption() external override onlyRedemptionController {
        require(_redemptionState == PolicyTypes.RedemptionState.Active, "Redemption is not active");

        _redeemAfter = RedemptionTimelock.effectiveAt(_redemptionDelay);
        _redemptionState = PolicyTypes.RedemptionState.RedemptionPending;
        emit RedemptionInitiated(_redeemAfter);
    }

    /**
     * @notice 在时间锁成熟前取消赎回。
     */
    function cancelRedemption() external override onlyRedemptionController {
        require(_redemptionState == PolicyTypes.RedemptionState.RedemptionPending, "Redemption is not pending");
        require(!RedemptionTimelock.isMature(_redeemAfter), "Redemption is already mature");
        _redemptionState = PolicyTypes.RedemptionState.Active;
        _redeemAfter = 0;
        emit RedemptionCancelled();
    }

    /**
     * @notice 将已到期的赎回从 Pending 转为 Redeemable。
     */
    function matureRedemption() external override {
        _matureRedemption();
    }

    /**
     * @notice 完成已成熟的赎回并进入 Redeemed 状态。
     */
    function completeRedemption() external override onlyRedemptionController {
        if (_redemptionState == PolicyTypes.RedemptionState.RedemptionPending) {
            _matureRedemption();
        }
        require(_redemptionState == PolicyTypes.RedemptionState.Redeemable, "Redemption is not redeemable");
        _redemptionState = PolicyTypes.RedemptionState.Redeemed;
        emit RedemptionCompleted();
    }

    /**
     * @notice 执行赎回成熟状态转换并发出事件。
     */
    function _matureRedemption() internal {
        require(_redemptionState == PolicyTypes.RedemptionState.RedemptionPending, "Redemption is not pending");
        require(RedemptionTimelock.isMature(_redeemAfter), "Redemption timelock has not matured");
        _redemptionState = PolicyTypes.RedemptionState.Redeemable;
        emit RedemptionMatured(_redeemAfter);
    }
}
