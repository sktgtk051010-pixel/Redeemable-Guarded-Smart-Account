// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {DenylistPolicy} from "../../src/policies/DenylistPolicy.sol";
import {GuardedSmartAccount} from "../../src/account/GuardedSmartAccount.sol";
import {PolicyTypes} from "../../src/libraries/PolicyTypes.sol";
import {AccountFixture} from "../fixtures/AccountFixture.sol";

contract MultiAccountIsolationTest is AccountFixture {
    GuardedSmartAccount private second;

    // 初始化测试账户、模块和策略配置
    function setUp() public {
        _setUpAccount(105);
        second = _createAccountFor(secondOwner, policyAdmin, 106);
        vm.deal(address(second), 100 ether);
        _configurePolicy(second, address(0), 2 ether, 5 ether, 5);
        _configurePolicy(second, address(token), 100 ether, 300 ether, 5);
        token.mint(address(second), 1_000 ether);
    }

    // 测试黑名单计数和赎回状态按账户隔离
    function test_DenylistCountersAndRedemptionAreIsolated() public {
        _queueDenylist(account, address(target), true);
        vm.expectRevert(abi.encodeWithSelector(DenylistPolicy.BlacklistedTarget.selector, address(target)));
        vm.prank(owner);
        account.execute(SINGLE_MODE, _singleNative(address(target), 1 ether));

        vm.prank(secondOwner);
        second.execute(SINGLE_MODE, _singleNative(address(target), 1 ether));
        assertEq(target.received(), 1 ether);

        vm.prank(owner);
        account.initiateRedemption();
        assertEq(uint256(account.riskState()), uint256(PolicyTypes.RedemptionState.RedemptionPending));
        assertEq(uint256(second.riskState()), uint256(PolicyTypes.RedemptionState.Active));
    }

    // 测试 Owner 和 Validator 状态不会跨账户串读
    function test_OwnersAndValidatorStateDoNotCrossAccount() public view {
        assertEq(account.owner(), owner);
        assertEq(second.owner(), secondOwner);
        assertEq(validator.ownerOf(address(account)), owner);
        assertEq(validator.ownerOf(address(second)), secondOwner);
    }
}
