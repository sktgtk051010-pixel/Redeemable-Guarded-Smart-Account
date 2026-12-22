// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {Test} from "forge-std/Test.sol";
import {FrequencyLimitPolicy} from "../../../src/policies/FrequencyLimitPolicy.sol";
import {PolicyTypes} from "../../../src/libraries/PolicyTypes.sol";
import {CommonErrors} from "../../../src/libraries/CommonErrors.sol";

contract FrequencyLimitPolicyTest is Test {
    FrequencyLimitPolicy private policy;
    address private account = address(0xA1);
    address private asset = address(0xA2);

    // 初始化测试账户、模块和策略配置
    function setUp() public {
        policy = new FrequencyLimitPolicy(address(this));
        assertEq(policy.policyManager(), address(this));
        assertEq(policy.manager(), address(this));
    }

    // 测试频率窗口计数和重置
    function test_WindowCountAndReset() public {
        _set(true, 2, 10);
        policy.check(_context());
        policy.check(_context());
        vm.expectRevert(abi.encodeWithSelector(FrequencyLimitPolicy.WindowCountExceeded.selector, asset, 3, 2));
        policy.check(_context());

        vm.warp(block.timestamp + 10);
        policy.check(_context());
        PolicyTypes.FrequencyPolicy memory current = policy.frequencyPolicy(account, asset);
        assertEq(current.txCount, 1);
        // 滚动时按当前 windowSeconds 重新固定到期时刻，而不是记录起点
        assertEq(current.windowEnd, block.timestamp + 10);
    }

    // 测试修改配置不清空已用次数，上限调小时当前窗口内拒绝新增
    function test_ConfigUpdateKeepsCountAndFailsClosed() public {
        _set(true, 3, 1000);
        policy.check(_context());
        policy.check(_context());
        policy.check(_context());

        PolicyTypes.FrequencyPolicy memory opened = policy.frequencyPolicy(account, asset);
        assertEq(opened.txCount, 3);
        assertEq(opened.windowEnd, block.timestamp + 1000);

        // 窗口内把次数上限调到 1，窗长也改短
        policy.setFrequencyPolicy(account, asset, PolicyTypes.FrequencyInput({maxTxCount: 1, windowSeconds: 10}));
        PolicyTypes.FrequencyPolicy memory updated = policy.frequencyPolicy(account, asset);
        assertEq(updated.txCount, 3, "count must be preserved");
        assertEq(updated.windowEnd, block.timestamp + 1000, "window end must not be recomputed");

        vm.expectRevert(abi.encodeWithSelector(FrequencyLimitPolicy.WindowCountAlreadyExceeded.selector, asset, 3, 1));
        policy.check(_context());
    }

    // 测试只调整频率配置不会改写启用开关
    function test_ConfigUpdateDoesNotChangeEnabled() public {
        _set(true, 5, 1000);
        policy.setFrequencyPolicy(account, asset, PolicyTypes.FrequencyInput({maxTxCount: 2, windowSeconds: 10}));
        assertTrue(policy.frequencyPolicy(account, asset).enabled, "enabled must not be touched by setFrequencyPolicy");
    }

    // 测试缺失或无效的频率配置均被拒绝
    function test_RevertWhen_MissingOrInvalidConfiguration() public {
        vm.expectRevert(abi.encodeWithSelector(FrequencyLimitPolicy.PolicyMissing.selector, asset));
        policy.check(_context());

        vm.expectRevert(bytes("Frequency policy window must be greater than zero"));
        policy.setFrequencyPolicy(account, asset, PolicyTypes.FrequencyInput({maxTxCount: 1, windowSeconds: 0}));

        _set(false, 1, 1);
        vm.expectRevert(abi.encodeWithSelector(FrequencyLimitPolicy.PolicyMissing.selector, asset));
        policy.check(_context());
    }

    // 测试未授权调用和零地址账户安装均被拒绝
    function test_RevertWhen_UnauthorizedOrZeroAccountInstall() public {
        vm.expectRevert(FrequencyLimitPolicy.OnlyPolicyManager.selector);
        vm.prank(address(0xB0));
        policy.setFrequencyPolicy(account, asset, PolicyTypes.FrequencyInput({maxTxCount: 1, windowSeconds: 1}));

        vm.expectRevert(FrequencyLimitPolicy.OnlyPolicyManager.selector);
        vm.prank(address(0xB0));
        policy.setFrequencyEnabled(account, asset, true);

        vm.expectRevert(FrequencyLimitPolicy.OnlyPolicyManager.selector);
        vm.prank(address(0xB0));
        policy.check(_context());

        vm.expectRevert(abi.encodeWithSelector(CommonErrors.InvalidAccount.selector, address(0)));
        policy.onAccountInstall(address(0));
    }

    // 测试构造函数拒绝零地址 PolicyManager
    function test_ConstructorRejectsZeroManager() public {
        vm.expectRevert(abi.encodeWithSelector(CommonErrors.InvalidPolicyManager.selector, address(0)));
        new FrequencyLimitPolicy(address(0));
    }

    // 设置频率段配置与启用开关
    function _set(bool enabled, uint32 count, uint32 seconds_) private {
        policy.setFrequencyPolicy(
            account, asset, PolicyTypes.FrequencyInput({maxTxCount: count, windowSeconds: seconds_})
        );
        policy.setFrequencyEnabled(account, asset, enabled);
    }

    // 构造测试用的风险策略上下文
    function _context() private view returns (PolicyTypes.RiskContext memory context) {
        context = PolicyTypes.RiskContext({
            account: account,
            caller: address(this),
            target: address(0xB1),
            asset: asset,
            recipient: address(0xB2),
            amount: 1,
            value: 0,
            selector: bytes4(0),
            kind: PolicyTypes.CallKind.ERC20Transfer
        });
    }
}
