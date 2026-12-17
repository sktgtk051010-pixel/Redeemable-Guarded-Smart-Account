// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {PolicyTypes} from "../../src/libraries/PolicyTypes.sol";
import {AmountLimitPolicy} from "../../src/policies/AmountLimitPolicy.sol";
import {DenylistPolicy} from "../../src/policies/DenylistPolicy.sol";
import {AccountFixture} from "../fixtures/AccountFixture.sol";

contract PolicyEngineIntegrationTest is AccountFixture {
    // 初始化测试账户、模块和策略配置
    function setUp() public {
        _setUpAccount(102);
    }

    // 测试三种策略共同检查一笔账户执行
    function test_ThreePoliciesComposeAcrossAnAccountExecution() public {
        _queueDenylist(account, recipient, false);
        vm.prank(owner);
        account.execute(SINGLE_MODE, _singleToken(address(token), recipient, 100 ether));

        (PolicyTypes.AmountPolicy memory amount, PolicyTypes.FrequencyPolicy memory frequency) =
            policyManager.assetPolicies(address(account), address(token));
        assertEq(amount.spentInWindow, 100 ether);
        assertEq(frequency.txCount, 1);

        _queueDenylist(account, recipient, true);
        vm.expectRevert(abi.encodeWithSelector(DenylistPolicy.BlacklistedRecipient.selector, recipient));
        vm.prank(owner);
        account.execute(SINGLE_MODE, _singleToken(address(token), recipient, 1 ether));
        assertEq(token.balanceOf(recipient), 100 ether);
    }

    // 测试后续策略失败时之前的状态变更不会持久化
    function test_FailedLaterPolicyDoesNotPersistEarlierPolicyMutation() public {
        PolicyTypes.PolicyInput memory input = PolicyTypes.PolicyInput(true, 1 ether, 1 ether, 1, 1 days);
        policyManager.queueLimitPolicyUpdate(address(account), address(0), input);
        vm.warp(block.timestamp + POLICY_DELAY + 1);
        policyManager.executeLimitPolicyUpdate(address(account), address(0));

        vm.expectRevert(
            abi.encodeWithSelector(AmountLimitPolicy.SingleLimitExceeded.selector, address(0), 2 ether, 1 ether)
        );
        vm.prank(owner);
        account.execute(SINGLE_MODE, _singleNative(address(target), 2 ether));

        (PolicyTypes.AmountPolicy memory amount,) = policyManager.assetPolicies(address(account), address(0));
        assertEq(amount.spentInWindow, 0);
    }
}
