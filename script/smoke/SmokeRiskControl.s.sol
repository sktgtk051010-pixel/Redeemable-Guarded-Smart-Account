// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {DeploymentConfig} from "../config/DeploymentConfig.sol";
import {PolicyManager} from "../../src/policies/PolicyManager.sol";
import {GuardedSmartAccount} from "../../src/account/GuardedSmartAccount.sol";
import {DeploymentValidator} from "../utils/DeploymentValidator.sol";

/// @notice 只读检查已部署策略与 Hook 的绑定关系。
contract SmokeRiskControl is DeploymentConfig {
    event RiskControlReadinessVerified(address indexed account, address indexed policyManager, address target);

    /**
     * @notice 只读检查账户的 PolicyManager 与 Hook 绑定。
     * @return ready 检查是否通过
     */
    function run() external returns (bool ready) {
        Parameters memory params = _loadParameters();
        _validateSepolia(params);
        address account = _loadAddress("ACCOUNT_ADDRESS");
        address policyManager = _loadAddress("POLICY_MANAGER_ADDRESS");
        address target = vm.envOr("SMOKE_TARGET_ADDRESS", address(0));
        DeploymentValidator.requireCode(account, "account");
        DeploymentValidator.requireCode(policyManager, "policyManager");
        GuardedSmartAccount guardedAccount = GuardedSmartAccount(payable(account));
        PolicyManager policyManagerContract = PolicyManager(policyManager);
        require(
            guardedAccount.policyManager() == policyManager && policyManagerContract.isRegistered(account),
            "Deployment validation failed"
        );
        if (target != address(0)) policyManagerContract.denylisted(account, target);
        ready = true;
        emit RiskControlReadinessVerified(account, policyManager, target);
    }
}
