// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {DeploymentConfig} from "../config/DeploymentConfig.sol";
import {PolicyManager} from "../../src/policies/PolicyManager.sol";
import {PolicyTypes} from "../../src/libraries/PolicyTypes.sol";
import {DeploymentValidator} from "../utils/DeploymentValidator.sol";

/// @notice 排队明确的策略变更；账户配置的策略延迟仍由链上强制执行。
contract InitializePolicies is DeploymentConfig {
    event PolicyInitializationQueued(address indexed account, address indexed asset, uint64 effectiveAt);

    /**
     * @notice 按账户策略延迟排队资产和 denylist 配置。
     * @return effectiveAt 策略更新生效时间
     */
    function run() external returns (uint64 effectiveAt) {
        Parameters memory params = _loadParameters();
        _validateSepolia(params);
        address policyManager = _loadAddress("POLICY_MANAGER_ADDRESS");
        address account = _loadAddress("ACCOUNT_ADDRESS");
        // address(0) is the canonical native-ETH asset key in the PolicyManager.
        address asset = vm.envOr("POLICY_ASSET_ADDRESS", address(0));
        address target = vm.envOr("POLICY_TARGET_ADDRESS", address(0));
        uint128 maxSingle = uint128(vm.envOr("POLICY_MAX_SINGLE_AMOUNT", uint256(0)));
        uint128 maxWindow = uint128(vm.envOr("POLICY_MAX_WINDOW_AMOUNT", uint256(0)));
        uint32 maxCount = uint32(vm.envOr("POLICY_MAX_TX_COUNT", uint256(0)));
        uint32 window = uint32(vm.envOr("POLICY_WINDOW_SECONDS", uint256(0)));
        require(
            maxSingle != 0 && maxWindow != 0 && maxCount != 0 && window != 0, "Value out of range: policy configuration"
        );

        bool started = _startBroadcastIfConfigured();
        PolicyManager policyManagerContract = PolicyManager(policyManager);
        policyManagerContract.queueLimitPolicyUpdate(
            account,
            asset,
            true,
            PolicyTypes.AmountInput({maxSingleAmount: maxSingle, maxWindowAmount: maxWindow, windowSeconds: window}),
            PolicyTypes.FrequencyInput({maxTxCount: maxCount, windowSeconds: window})
        );
        if (target != address(0)) policyManagerContract.queueDenylistPolicyUpdate(account, target, true);
        effectiveAt = uint64(block.timestamp + policyManagerContract.policyDelay(account));
        _stopBroadcastIfStarted(started);
        emit PolicyInitializationQueued(account, asset, effectiveAt);
    }
}
