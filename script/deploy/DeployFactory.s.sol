// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {DeploymentConfig} from "../config/DeploymentConfig.sol";

/// @notice 部署直接使用 CREATE2 的账户工厂，并按配置选择性创建账户。
contract DeployFactory is DeploymentConfig {
    event FactoryDeployed(address indexed factory, address indexed account);

    /**
     * @notice 部署 CREATE2 账户工厂，并按配置选择性创建账户。
     * @return factory 工厂地址
     * @return account 账户地址
     */
    function run() external returns (address factory, address account) {
        Parameters memory params = _loadParameters();
        _validateSepolia(params);
        address validator = _loadAddress("VALIDATOR_ADDRESS");
        address riskHook = _loadAddress("RISK_HOOK_ADDRESS");
        address policyManager = _loadAddress("POLICY_MANAGER_ADDRESS");

        bool started = _startBroadcastIfConfigured();
        factory = _deployFactory(params, validator, riskHook, policyManager);
        if (vm.envOr("CREATE_ACCOUNT", true)) account = _createAccount(params, factory);
        _stopBroadcastIfStarted(started);
        emit FactoryDeployed(factory, account);
    }
}
