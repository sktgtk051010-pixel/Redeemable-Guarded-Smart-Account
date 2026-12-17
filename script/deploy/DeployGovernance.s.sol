// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {DeploymentConfig} from "../config/DeploymentConfig.sol";
import {GuardedSmartAccount} from "../../src/account/GuardedSmartAccount.sol";
import {DeploymentValidator} from "../utils/DeploymentValidator.sol";

/// @notice 校验账户内嵌的治理组件；该脚本不会部署治理合约。
/// @dev RedemptionManager、RedemptionTimelock 和 ModuleLifecycleGuard 均为账户继承逻辑。
contract DeployGovernance is DeploymentConfig {
    event GovernanceEmbedded(address indexed account, uint64 redemptionDelay, uint8 redemptionState);

    /**
     * @notice 验证账户内嵌的赎回和模块治理状态。
     * @return account 账户地址
     */
    function run() external returns (address account) {
        Parameters memory params = _loadParameters();
        _validateSepolia(params);
        account = _loadAddress("ACCOUNT_ADDRESS");
        DeploymentValidator.requireCode(account, "account");

        GuardedSmartAccount guardedAccount = GuardedSmartAccount(payable(account));
        uint64 redemptionDelay = guardedAccount.redemptionDelay();
        uint8 redemptionState = guardedAccount.riskState();
        require(redemptionDelay != 0, "Redemption delay must be greater than zero");
        require(redemptionState == 0, "Redemption state is not active");
        emit GovernanceEmbedded(account, redemptionDelay, redemptionState);
    }
}
