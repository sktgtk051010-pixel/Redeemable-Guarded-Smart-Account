// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {DeploymentConfig} from "../config/DeploymentConfig.sol";
import {PolicyManager} from "../../src/policies/PolicyManager.sol";
import {GuardedSmartAccount} from "../../src/account/GuardedSmartAccount.sol";
import {OwnerValidator} from "../../src/validators/OwnerValidator.sol";
import {DeploymentValidator} from "../utils/DeploymentValidator.sol";

/// @notice 可复现部署完整具体架构的 Sepolia 入口。
contract DeployAll is DeploymentConfig {
    event DeploymentCompleted(
        address indexed factory, address indexed account, address validator, address riskHook, address policyManager
    );

    /**
     * @notice 在 Sepolia 网络部署完整的账户、模块和策略架构。
     * @return addresses 部署得到的地址集合
     */
    function run() external returns (Addresses memory addresses) {
        Parameters memory params = _loadParameters();
        _validateSepolia(params);
        bool started = _startBroadcastIfConfigured();

        addresses.entryPoint = params.entryPoint;
        (addresses.validator, addresses.riskHook) = _deployCore();
        addresses.policyManager = _deployPolicies(addresses.riskHook);
        PolicyManager policyManagerContract = PolicyManager(addresses.policyManager);
        addresses.denylistPolicy = policyManagerContract.denylistPolicy();
        addresses.amountLimitPolicy = policyManagerContract.amountLimitPolicy();
        addresses.frequencyLimitPolicy = policyManagerContract.frequencyLimitPolicy();
        addresses.factory = _deployFactory(params, addresses.validator, addresses.riskHook, addresses.policyManager);
        addresses.account = _createAccount(params, addresses.factory);

        _validateDeployment(params, addresses);
        _stopBroadcastIfStarted(started);

        _writeManifestIfBroadcast(_manifest(params, addresses));
        emit DeploymentCompleted(
            addresses.factory, addresses.account, addresses.validator, addresses.riskHook, addresses.policyManager
        );
    }

    /**
     * @notice 验证完整部署结果的代码、绑定和模块状态。
     * @param params 部署参数
     * @param addresses 部署得到的合约地址集合
     */
    function _validateDeployment(Parameters memory params, Addresses memory addresses) private view {
        DeploymentValidator.requireCode(addresses.validator, "validator");
        DeploymentValidator.requireCode(addresses.riskHook, "riskHook");
        DeploymentValidator.requireCode(addresses.policyManager, "policyManager");
        DeploymentValidator.requireCode(addresses.factory, "factory");
        DeploymentValidator.requireCode(addresses.account, "account");

        GuardedSmartAccount account = GuardedSmartAccount(payable(addresses.account));
        require(account.initialized(), "Deployment validation failed");
        require(
            account.owner() == params.owner && account.policyAdmin() == params.policyAdmin,
            "Deployment validation failed"
        );
        require(address(account.entryPoint()) == params.entryPoint, "Deployment validation failed");
        require(
            account.isModuleInstalled(1, addresses.validator) && account.isModuleInstalled(4, addresses.riskHook),
            "Deployment validation failed"
        );
        require(
            OwnerValidator(addresses.validator).ownerOf(address(account)) == params.owner,
            "Deployment validation failed"
        );
    }
}
