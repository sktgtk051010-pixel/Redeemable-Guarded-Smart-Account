// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {DeploymentConfig} from "../config/DeploymentConfig.sol";
import {PolicyManager} from "../../src/policies/PolicyManager.sol";
import {GuardedSmartAccount} from "../../src/account/GuardedSmartAccount.sol";
import {DeploymentValidator} from "../utils/DeploymentValidator.sol";

/// @notice 验证固定的 Hook/策略组合和账户内嵌赎回模块状态。
contract VerifyModules is DeploymentConfig {
    event ModulesVerified(address indexed account, address indexed policyManager);

    /**
     * @notice 验证固定 Hook、策略组合和账户模块状态。
     * @return verified 验证是否通过
     */
    function run() external returns (bool verified) {
        Parameters memory params = _loadParameters();
        _validateSepolia(params);
        address account = _loadAddress("ACCOUNT_ADDRESS");
        address policyManager = _loadAddress("POLICY_MANAGER_ADDRESS");
        DeploymentValidator.requireCode(account, "account");
        DeploymentValidator.requireCode(policyManager, "policyManager");
        GuardedSmartAccount guardedAccount = GuardedSmartAccount(payable(account));
        PolicyManager policyManagerContract = PolicyManager(policyManager);
        require(
            guardedAccount.policyManager() == policyManager && policyManagerContract.isRegistered(account),
            "Deployment validation failed"
        );
        require(guardedAccount.isModuleInstalled(1, guardedAccount.validator()), "Value out of range: validator module");
        require(guardedAccount.isModuleInstalled(4, guardedAccount.riskHook()), "Value out of range: hook module");
        require(
            policyManagerContract.denylistPolicy().code.length != 0
                && policyManagerContract.amountLimitPolicy().code.length != 0
                && policyManagerContract.frequencyLimitPolicy().code.length != 0,
            "Value out of range: policy modules"
        );
        verified = true;
        emit ModulesVerified(account, policyManager);
    }
}
