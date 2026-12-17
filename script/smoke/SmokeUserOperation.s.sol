// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {DeploymentConfig} from "../config/DeploymentConfig.sol";
import {GuardedSmartAccount} from "../../src/account/GuardedSmartAccount.sol";
import {GuardedAccountFactory} from "../../src/account/GuardedAccountFactory.sol";
import {DeploymentValidator} from "../utils/DeploymentValidator.sol";

/// @notice 只读检查 UserOperation 依赖是否就绪。
/// @dev 该脚本不会提交 UserOperation，也不会消耗账户资金。
contract SmokeUserOperation is DeploymentConfig {
    event UserOperationReadinessVerified(address indexed account, address indexed entryPoint, address indexed factory);

    /**
     * @notice 只读检查账户的 UserOperation 依赖是否就绪。
     * @return ready 检查是否通过
     */
    function run() external returns (bool ready) {
        Parameters memory params = _loadParameters();
        _validateSepolia(params);
        address account = _loadAddress("ACCOUNT_ADDRESS");
        address factory = _loadAddress("FACTORY_ADDRESS");
        DeploymentValidator.requireCode(account, "account");
        DeploymentValidator.requireCode(factory, "factory");
        GuardedSmartAccount guardedAccount = GuardedSmartAccount(payable(account));
        GuardedAccountFactory guardedFactory = GuardedAccountFactory(factory);
        require(address(guardedAccount.entryPoint()) == params.entryPoint, "Deployment validation failed");
        require(
            address(guardedFactory.entryPoint()) == params.entryPoint && guardedAccount.initialized(),
            "Deployment validation failed"
        );
        ready = true;
        emit UserOperationReadinessVerified(account, params.entryPoint, factory);
    }
}
