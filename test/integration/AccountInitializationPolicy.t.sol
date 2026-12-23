// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {GuardedSmartAccount} from "../../src/account/GuardedSmartAccount.sol";
import {AmountLimitPolicy} from "../../src/policies/AmountLimitPolicy.sol";
import {PolicyTypes} from "../../src/libraries/PolicyTypes.sol";
import {MockTarget} from "../mocks/MockContracts.sol";
import {BaseTest} from "../fixtures/BaseTest.sol";

/// @notice 验证新账户在策略配置前的默认拒绝和首次策略生效路径。
contract AccountInitializationPolicyTest is BaseTest {
    GuardedSmartAccount internal account;
    MockTarget internal target;

    function setUp() public {
        _setUpCore();
        account = _createAccount(1);
        target = new MockTarget();
        vm.deal(address(account), 10 ether);
    }

    // 新账户没有默认 ETH 策略；整体配置未生效前仍拒绝，生效后才允许首笔转账。
    function test_NewAccountEthTransferRequiresEffectiveLimitPolicy() public {
        _expectMissingEthPolicy(account);
        assertEq(target.received(), 0);

        policyManager.queueLimitPolicyUpdate(
            address(account),
            address(0),
            true,
            PolicyTypes.AmountInput({maxSingleAmount: 2 ether, maxWindowAmount: 5 ether, windowSeconds: 1 days}),
            PolicyTypes.FrequencyInput({maxTxCount: 5, windowSeconds: 1 days})
        );

        // 仅排队但尚未到 effectiveAt，策略仍然是未启用状态。
        _expectMissingEthPolicy(account);
        assertEq(target.received(), 0);

        vm.warp(block.timestamp + POLICY_DELAY + 1);
        policyManager.executeLimitPolicyUpdate(address(account), address(0));

        vm.prank(owner);
        account.execute(SINGLE_MODE, _singleNative(address(target), 1 ether));

        assertEq(target.received(), 1 ether);
        (PolicyTypes.AmountPolicy memory amount, PolicyTypes.FrequencyPolicy memory frequency) =
            policyManager.assetPolicies(address(account), address(0));
        assertTrue(amount.enabled);
        assertTrue(frequency.enabled);
        assertEq(amount.spentInWindow, 1 ether);
        assertEq(frequency.txCount, 1);
    }

    // 只排金额段不会打开 enabled；即使金额配置已经生效，账户仍拒绝 ETH 转账。
    function test_AmountOnlyPolicyUpdateDoesNotEnableNewAccount() public {
        GuardedSmartAccount amountOnlyAccount = _createAccount(2);
        vm.deal(address(amountOnlyAccount), 10 ether);

        policyManager.queueAmountPolicyUpdate(
            address(amountOnlyAccount),
            address(0),
            PolicyTypes.AmountInput({maxSingleAmount: 2 ether, maxWindowAmount: 5 ether, windowSeconds: 1 days})
        );
        vm.warp(block.timestamp + POLICY_DELAY + 1);
        policyManager.executeLimitPolicyUpdate(address(amountOnlyAccount), address(0));

        _expectMissingEthPolicy(amountOnlyAccount);

        (PolicyTypes.AmountPolicy memory amount, PolicyTypes.FrequencyPolicy memory frequency) =
            policyManager.assetPolicies(address(amountOnlyAccount), address(0));
        assertFalse(amount.enabled);
        assertFalse(frequency.enabled);
        assertEq(amount.spentInWindow, 0);
        assertEq(frequency.txCount, 0);
    }

    function _expectMissingEthPolicy(GuardedSmartAccount targetAccount) internal {
        vm.expectRevert(abi.encodeWithSelector(AmountLimitPolicy.PolicyMissing.selector, address(0)));
        vm.prank(owner);
        targetAccount.execute(SINGLE_MODE, _singleNative(address(target), 1 ether));
    }
}
