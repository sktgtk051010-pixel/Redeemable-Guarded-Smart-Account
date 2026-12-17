// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {DeploymentConfig} from "../config/DeploymentConfig.sol";
import {GuardedSmartAccount} from "../../src/account/GuardedSmartAccount.sol";
import {DeploymentValidator} from "../utils/DeploymentValidator.sol";

/// @notice 只读检查赎回时间锁；不会修改链上时间锁状态。
contract SmokeRedemption is DeploymentConfig {
    event RedemptionReadinessVerified(address indexed account, uint64 delay, uint8 state);

    /**
     * @notice 只读检查已部署账户的赎回时间锁状态。
     * @return ready 检查是否通过
     */
    function run() external returns (bool ready) {
        Parameters memory params = _loadParameters();
        _validateSepolia(params);
        address account = _loadAddress("ACCOUNT_ADDRESS");
        DeploymentValidator.requireCode(account, "account");
        GuardedSmartAccount guardedAccount = GuardedSmartAccount(payable(account));
        uint64 redemptionDelay = guardedAccount.redemptionDelay();
        uint8 redemptionState = guardedAccount.riskState();
        require(redemptionDelay != 0, "Redemption delay must be greater than zero");
        require(redemptionState <= 3, "Redemption state is invalid");
        ready = true;
        emit RedemptionReadinessVerified(account, redemptionDelay, redemptionState);
    }
}
