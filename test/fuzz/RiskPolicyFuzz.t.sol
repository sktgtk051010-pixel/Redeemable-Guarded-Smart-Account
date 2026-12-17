// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {AmountLimitPolicy} from "../../src/policies/AmountLimitPolicy.sol";
import {DenylistPolicy} from "../../src/policies/DenylistPolicy.sol";
import {AccountFixture} from "../fixtures/AccountFixture.sol";

contract RiskPolicyFuzzTest is AccountFixture {
    // 初始化测试账户、模块和策略配置
    function setUp() public {
        _setUpAccount(401);
    }

    // 测试随机金额不超过单笔限额时允许执行
    function testFuzz_AmountAtOrBelowSingleLimitSucceeds(uint256 rawAmount) public {
        uint256 amount = bound(rawAmount, 1, 2 ether);
        vm.prank(owner);
        account.execute(SINGLE_MODE, _singleNative(address(target), amount));
        assertEq(target.received(), amount);
    }

    // 测试随机金额超过单笔限额时被拒绝
    function testFuzz_AmountAboveSingleLimitIsRejected(uint256 rawAmount) public {
        uint256 amount = bound(rawAmount, 2 ether + 1, 100 ether);
        vm.expectRevert(
            abi.encodeWithSelector(AmountLimitPolicy.SingleLimitExceeded.selector, address(0), amount, 2 ether)
        );
        vm.prank(owner);
        account.execute(SINGLE_MODE, _singleNative(address(target), amount));
        assertEq(target.received(), 0);
    }

    // 测试随机接收者被列入黑名单后始终被阻止
    function testFuzz_DenylistAlwaysBlocksRecipient(uint160 rawRecipient) public {
        address fuzzRecipient = address(uint160(bound(rawRecipient, 1, type(uint160).max)));
        vm.assume(fuzzRecipient != address(account));
        _queueDenylist(account, fuzzRecipient, true);
        vm.expectRevert(abi.encodeWithSelector(DenylistPolicy.BlacklistedTarget.selector, fuzzRecipient));
        vm.prank(owner);
        account.execute(SINGLE_MODE, _singleNative(fuzzRecipient, 1));
    }
}
