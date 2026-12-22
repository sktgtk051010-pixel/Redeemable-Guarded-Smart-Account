// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {Test} from "forge-std/Test.sol";
import {AmountLimitPolicy} from "../../../src/policies/AmountLimitPolicy.sol";
import {PolicyTypes} from "../../../src/libraries/PolicyTypes.sol";
import {CommonErrors} from "../../../src/libraries/CommonErrors.sol";

contract AmountLimitPolicyTest is Test {
    AmountLimitPolicy private policy;
    address private account = address(0xA1);
    address private asset = address(0xA2);

    // 初始化测试账户、模块和策略配置
    function setUp() public {
        policy = new AmountLimitPolicy(address(this));
        assertEq(policy.policyManager(), address(this));
        assertEq(policy.manager(), address(this));
    }

    // 测试金额策略在时间窗口边界处正确重置
    function test_BoundariesWindowAndReset() public {
        _set(true, 10, 20, 100);
        PolicyTypes.AmountPolicy memory current = policy.amountPolicy(account, asset);
        assertTrue(current.enabled);
        assertEq(current.maxSingleAmount, 10);
        assertEq(current.maxWindowAmount, 20);

        policy.check(_context(10));
        policy.check(_context(10));
        vm.expectRevert(abi.encodeWithSelector(AmountLimitPolicy.WindowAmountExceeded.selector, asset, 21, 20));
        policy.check(_context(1));

        vm.warp(block.timestamp + 100);
        policy.check(_context(10));
        current = policy.amountPolicy(account, asset);
        assertEq(current.spentInWindow, 10);
        // 滚动时按当前 windowSeconds 重新固定到期时刻，而不是记录起点
        assertEq(current.windowEnd, block.timestamp + 100);
    }

    // 测试缺失策略、单笔超限和无效配置均被拒绝
    function test_RevertWhen_MissingPolicySingleLimitOrInvalidConfiguration() public {
        vm.expectRevert(abi.encodeWithSelector(AmountLimitPolicy.PolicyMissing.selector, asset));
        policy.check(_context(1));

        vm.expectRevert(bytes("Amount policy window must be greater than zero"));
        policy.setAmountPolicy(
            account, asset, PolicyTypes.AmountInput({maxSingleAmount: 10, maxWindowAmount: 20, windowSeconds: 0})
        );

        vm.expectRevert(bytes("Single amount limit exceeds window amount limit"));
        policy.setAmountPolicy(
            account, asset, PolicyTypes.AmountInput({maxSingleAmount: 21, maxWindowAmount: 20, windowSeconds: 1})
        );

        _set(true, 10, 20, 1);
        vm.expectRevert(abi.encodeWithSelector(AmountLimitPolicy.SingleLimitExceeded.selector, asset, 11, 10));
        policy.check(_context(11));

        _set(false, 10, 20, 1);
        vm.expectRevert(abi.encodeWithSelector(AmountLimitPolicy.PolicyMissing.selector, asset));
        policy.check(_context(1));
    }

    // 测试只调整金额配置不会改写启用开关
    function test_ConfigUpdateDoesNotChangeEnabled() public {
        _set(true, 100, 100, 1000);
        policy.setAmountPolicy(
            account, asset, PolicyTypes.AmountInput({maxSingleAmount: 90, maxWindowAmount: 90, windowSeconds: 10})
        );
        assertTrue(policy.amountPolicy(account, asset).enabled, "enabled must not be touched by setAmountPolicy");
    }

    // 测试修改配置只覆盖参数，不清空窗口状态、不移动到期时刻
    function test_ConfigUpdateKeepsWindowState() public {
        _set(true, 100, 100, 1000);
        policy.check(_context(80));

        PolicyTypes.AmountPolicy memory opened = policy.amountPolicy(account, asset);
        assertEq(opened.spentInWindow, 80);
        assertEq(opened.windowEnd, block.timestamp + 1000);

        // 窗口内调高上限、同时把窗长缩短到 10 秒
        policy.setAmountPolicy(
            account, asset, PolicyTypes.AmountInput({maxSingleAmount: 90, maxWindowAmount: 90, windowSeconds: 10})
        );
        PolicyTypes.AmountPolicy memory updated = policy.amountPolicy(account, asset);
        assertEq(updated.spentInWindow, 80, "spent must be preserved");
        assertEq(updated.windowEnd, block.timestamp + 1000, "window end must not be recomputed");

        // 剩余额度 = 90 - 80 = 10
        policy.check(_context(10));
        vm.expectRevert(abi.encodeWithSelector(AmountLimitPolicy.WindowAmountExceeded.selector, asset, 91, 90));
        policy.check(_context(1));
    }

    // 测试上限被调小到低于已用金额时，当前窗口内拒绝新增
    function test_RevertWhen_LimitLoweredBelowSpent() public {
        _set(true, 100, 100, 1000);
        policy.check(_context(80));

        policy.setAmountPolicy(
            account, asset, PolicyTypes.AmountInput({maxSingleAmount: 60, maxWindowAmount: 60, windowSeconds: 1000})
        );
        vm.expectRevert(abi.encodeWithSelector(AmountLimitPolicy.WindowAlreadyExceeded.selector, asset, 80, 60));
        policy.check(_context(1));
    }

    // 测试零窗口限额拒绝正金额
    function test_ZeroWindowLimitRejectsPositiveAmount() public {
        _set(true, 0, 0, 1);
        vm.expectRevert(abi.encodeWithSelector(AmountLimitPolicy.SingleLimitExceeded.selector, asset, 1, 0));
        policy.check(_context(1));
    }

    // 测试未授权调用和零地址账户安装均被拒绝
    function test_RevertWhen_UnauthorizedOrZeroAccountInstall() public {
        vm.expectRevert(AmountLimitPolicy.OnlyPolicyManager.selector);
        vm.prank(address(0xB0));
        policy.setAmountPolicy(
            account, asset, PolicyTypes.AmountInput({maxSingleAmount: 1, maxWindowAmount: 1, windowSeconds: 1})
        );

        vm.expectRevert(AmountLimitPolicy.OnlyPolicyManager.selector);
        vm.prank(address(0xB0));
        policy.setAmountEnabled(account, asset, true);

        vm.expectRevert(AmountLimitPolicy.OnlyPolicyManager.selector);
        vm.prank(address(0xB0));
        policy.check(_context(1));

        vm.expectRevert(abi.encodeWithSelector(CommonErrors.InvalidAccount.selector, address(0)));
        policy.onAccountInstall(address(0));
    }

    // 测试构造函数拒绝零地址 PolicyManager
    function test_ConstructorRejectsZeroManager() public {
        vm.expectRevert(abi.encodeWithSelector(CommonErrors.InvalidPolicyManager.selector, address(0)));
        new AmountLimitPolicy(address(0));
    }

    // 设置金额段配置与启用开关
    function _set(bool enabled, uint128 single, uint128 window, uint32 seconds_) private {
        policy.setAmountPolicy(
            account,
            asset,
            PolicyTypes.AmountInput({maxSingleAmount: single, maxWindowAmount: window, windowSeconds: seconds_})
        );
        policy.setAmountEnabled(account, asset, enabled);
    }

    // 构造测试用的风险策略上下文
    function _context(uint256 amount) private view returns (PolicyTypes.RiskContext memory context) {
        context = PolicyTypes.RiskContext({
            account: account,
            caller: address(this),
            target: address(0xB1),
            asset: asset,
            recipient: address(0xB2),
            amount: amount,
            value: 0,
            selector: bytes4(0),
            kind: PolicyTypes.CallKind.ERC20Transfer
        });
    }
}
