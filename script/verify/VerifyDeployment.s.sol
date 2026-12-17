// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {DeploymentConfig} from "../config/DeploymentConfig.sol";
import {DeploymentValidator} from "../utils/DeploymentValidator.sol";
import {GuardedSmartAccount} from "../../src/account/GuardedSmartAccount.sol";
import {GuardedAccountFactory} from "../../src/account/GuardedAccountFactory.sol";

/// @notice 在当前选定的 Sepolia RPC 上验证地址与合约代码。
contract VerifyDeployment is DeploymentConfig {
    event DeploymentVerified(address indexed factory, address indexed account, address indexed entryPoint);

    /**
     * @notice 验证当前 Sepolia RPC 上的工厂、账户和 EntryPoint。
     * @return verified 验证是否通过
     */
    function run() external returns (bool verified) {
        Parameters memory params = _loadParameters();
        _validateSepolia(params);
        address factory = _loadAddress("FACTORY_ADDRESS");
        address account = _loadAddress("ACCOUNT_ADDRESS");
        DeploymentValidator.requireCode(factory, "factory");
        DeploymentValidator.requireCode(account, "account");

        GuardedAccountFactory factoryContract = GuardedAccountFactory(factory);
        GuardedSmartAccount accountContract = GuardedSmartAccount(payable(account));
        require(address(factoryContract.entryPoint()) == params.entryPoint, "Deployment validation failed");
        require(
            address(accountContract.entryPoint()) == params.entryPoint && accountContract.initialized(),
            "Deployment validation failed"
        );
        verified = true;
        emit DeploymentVerified(factory, account, params.entryPoint);
    }
}
