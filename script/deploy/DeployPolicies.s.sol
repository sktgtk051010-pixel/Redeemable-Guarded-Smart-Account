// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {DeploymentConfig} from "../config/DeploymentConfig.sol";
import {PolicyManager} from "../../src/policies/PolicyManager.sol";

/// @notice 部署 PolicyManager；其构造函数会部署固定的三个策略合约。
contract DeployPolicies is DeploymentConfig {
    event PoliciesDeployed(
        address indexed policyManager,
        address indexed denylistPolicy,
        address indexed amountLimitPolicy,
        address frequencyLimitPolicy
    );

    /**
     * @notice 部署 PolicyManager 及其固定的三个策略合约。
     * @return policyManager PolicyManager 地址
     * @return denylistPolicy Denylist 策略地址
     * @return amountLimitPolicy 金额限制策略地址
     * @return frequencyLimitPolicy 频率限制策略地址
     */
    function run()
        external
        returns (address policyManager, address denylistPolicy, address amountLimitPolicy, address frequencyLimitPolicy)
    {
        Parameters memory params = _loadParameters();
        _validateSepolia(params);
        address riskHook = _loadAddress("RISK_HOOK_ADDRESS");
        bool started = _startBroadcastIfConfigured();
        policyManager = _deployPolicies(riskHook);
        PolicyManager policyManagerContract = PolicyManager(policyManager);
        denylistPolicy = policyManagerContract.denylistPolicy();
        amountLimitPolicy = policyManagerContract.amountLimitPolicy();
        frequencyLimitPolicy = policyManagerContract.frequencyLimitPolicy();
        _stopBroadcastIfStarted(started);
        emit PoliciesDeployed(policyManager, denylistPolicy, amountLimitPolicy, frequencyLimitPolicy);
    }
}
