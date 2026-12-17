// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {DeploymentConfig} from "../config/DeploymentConfig.sol";

/// @notice 部署共享的 OwnerValidator 和 RiskControlHook 模块。
contract DeployCore is DeploymentConfig {
    event CoreDeployed(address indexed validator, address indexed riskHook);

    /**
     * @notice 部署共享的 OwnerValidator 和 RiskControlHook 模块。
     * @return validator Validator 地址
     * @return riskHook Risk Hook 地址
     */
    function run() external returns (address validator, address riskHook) {
        Parameters memory params = _loadParameters();
        _validateSepolia(params);
        bool started = _startBroadcastIfConfigured();
        (validator, riskHook) = _deployCore();
        _stopBroadcastIfStarted(started);
        emit CoreDeployed(validator, riskHook);
    }
}
