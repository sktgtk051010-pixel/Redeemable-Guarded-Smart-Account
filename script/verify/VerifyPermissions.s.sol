// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {DeploymentConfig} from "../config/DeploymentConfig.sol";
import {GuardedSmartAccount} from "../../src/account/GuardedSmartAccount.sol";
import {OwnerValidator} from "../../src/validators/OwnerValidator.sol";
import {DeploymentValidator} from "../utils/DeploymentValidator.sol";

/// @notice 从链上状态验证 Owner、PolicyAdmin 和账户级保护绑定。
contract VerifyPermissions is DeploymentConfig {
    event PermissionsVerified(address indexed account, address indexed owner, address indexed policyAdmin);

    /**
     * @notice 验证 Owner、PolicyAdmin 和账户保护绑定。
     * @return verified 验证是否通过
     */
    function run() external returns (bool verified) {
        Parameters memory params = _loadParameters();
        _validateSepolia(params);
        address account = _loadAddress("ACCOUNT_ADDRESS");
        DeploymentValidator.requireCode(account, "account");
        GuardedSmartAccount guardedAccount = GuardedSmartAccount(payable(account));
        require(
            guardedAccount.owner() == params.owner && guardedAccount.policyAdmin() == params.policyAdmin,
            "Deployment validation failed"
        );
        require(
            guardedAccount.validator() != address(0) && guardedAccount.riskHook() != address(0),
            "Required address missing: account modules"
        );
        require(
            OwnerValidator(guardedAccount.validator()).ownerOf(account) == guardedAccount.owner(),
            "Deployment validation failed"
        );
        verified = true;
        emit PermissionsVerified(account, guardedAccount.owner(), guardedAccount.policyAdmin());
    }
}
