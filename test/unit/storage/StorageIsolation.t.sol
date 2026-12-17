// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {AccountFixture} from "../../fixtures/AccountFixture.sol";
import {GuardedSmartAccount} from "../../../src/account/GuardedSmartAccount.sol";
import {PolicyTypes} from "../../../src/libraries/PolicyTypes.sol";

contract StorageIsolationTest is AccountFixture {
    // 初始化测试账户、模块和策略配置
    function setUp() public {
        _setUpAccount(61);
    }

    // 测试账户状态和共享模块映射均按账户隔离
    function test_AccountOwnedStateAndSharedModuleMappingsAreAccountScoped() public {
        GuardedSmartAccount second = _createAccountFor(secondOwner, policyAdmin, 62);
        assertEq(account.owner(), owner);
        assertEq(second.owner(), secondOwner);
        assertEq(account.policyAdmin(), policyAdmin);
        assertEq(second.policyAdmin(), policyAdmin);
        assertEq(validator.ownerOf(address(account)), owner);
        assertEq(validator.ownerOf(address(second)), secondOwner);
        assertEq(hook.policyManagerOf(address(account)), address(policyManager));
        assertEq(hook.policyManagerOf(address(second)), address(policyManager));
        assertTrue(account.isModuleInstalled(1, address(validator)));
        assertTrue(second.isModuleInstalled(1, address(validator)));

        (PolicyTypes.AmountPolicy memory firstAmount,) = policyManager.assetPolicies(address(account), address(0));
        (PolicyTypes.AmountPolicy memory secondAmount,) = policyManager.assetPolicies(address(second), address(0));
        assertTrue(firstAmount.enabled);
        assertFalse(secondAmount.enabled);

        vm.prank(owner);
        account.initiateRedemption();
        assertEq(account.riskState(), uint8(PolicyTypes.RedemptionState.RedemptionPending));
        assertEq(second.riskState(), uint8(PolicyTypes.RedemptionState.Active));

        _queueDenylist(account, address(target), true);
        assertTrue(policyManager.denylisted(address(account), address(target)));
        assertFalse(policyManager.denylisted(address(second), address(target)));
    }
}
