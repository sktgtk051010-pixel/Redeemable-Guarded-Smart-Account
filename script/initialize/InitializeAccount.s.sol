// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {DeploymentConfig} from "../config/DeploymentConfig.sol";

/// @notice 通过规范工厂创建并原子初始化账户。
contract InitializeAccount is DeploymentConfig {
    event AccountInitialized(address indexed factory, address indexed account, address indexed owner);

    /**
     * @notice 通过规范工厂创建并初始化账户。
     * @return account 账户地址
     */
    function run() external returns (address account) {
        Parameters memory params = _loadParameters();
        _validateSepolia(params);
        address factory = _loadAddress("FACTORY_ADDRESS");
        bool started = _startBroadcastIfConfigured();
        account = _createAccount(params, factory);
        _stopBroadcastIfStarted(started);
        emit AccountInitialized(factory, account, params.owner);
    }
}
