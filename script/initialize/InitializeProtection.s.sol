// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {DeploymentConfig} from "../config/DeploymentConfig.sol";
import {GuardedSmartAccount} from "../../src/account/GuardedSmartAccount.sol";
import {DeploymentValidator} from "../utils/DeploymentValidator.sol";

/// @notice 只读检查不可旁路的 Hook 与赎回保护是否就绪。
contract InitializeProtection is DeploymentConfig {
    event ProtectionReady(address indexed account, address indexed riskHook, uint64 redemptionDelay);

    /**
     * @notice 只读检查账户的 Hook 和赎回保护是否就绪。
     * @return ready 检查是否通过
     */
    function run() external returns (bool ready) {
        Parameters memory params = _loadParameters();
        _validateSepolia(params);
        address account = _loadAddress("ACCOUNT_ADDRESS");
        DeploymentValidator.requireCode(account, "account");
        GuardedSmartAccount guardedAccount = GuardedSmartAccount(payable(account));
        require(
            guardedAccount.initialized() && guardedAccount.riskHook() != address(0),
            "Required address missing: initialized protection"
        );
        require(
            guardedAccount.redemptionDelay() != 0 && guardedAccount.isModuleInstalled(4, guardedAccount.riskHook()),
            "Value out of range: protection state"
        );
        ready = true;
        emit ProtectionReady(account, guardedAccount.riskHook(), guardedAccount.redemptionDelay());
    }
}
