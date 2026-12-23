// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {PolicyManager} from "../../src/policies/PolicyManager.sol";
import {AmountLimitPolicy} from "../../src/policies/AmountLimitPolicy.sol";
import {PolicyTypes} from "../../src/libraries/PolicyTypes.sol";
import {AccountFixture} from "../fixtures/AccountFixture.sol";

/// @notice 验证 T-22d：链上不存在“PolicyAdmin 停机”状态，其等价物是“已排队配置永不执行”。
///         因此账户必须继续按旧限额判定，且第三方无法代为执行排队中的更新。
contract PolicyUpdateActivationTest is AccountFixture {
    // 初始化一个策略已生效的账户（ETH：单笔 2 ether、窗口 5 ether、5 次）
    function setUp() public {
        _setUpAccount(9112);
    }

    // 测试排队更严格的限额、越过 effectiveAt 但不执行时，账户仍按旧限额放行
    function test_QueuedUpdateNotExecutedKeepsOldLimit() public {
        assertEq(_amountPolicy().maxSingleAmount, 2 ether, "initial single limit");

        policyManager.queueLimitPolicyUpdate(
            address(account), address(0), true, _amountInput(0.5 ether, 5 ether), _frequencyInput(5)
        );
        vm.warp(block.timestamp + POLICY_DELAY + 1);

        // 已过 effectiveAt，但没有 execute：配置未落盘，旧值不变
        assertEq(_amountPolicy().maxSingleAmount, 2 ether, "pending update must not apply by itself");

        // 1 ether 超过排队中的 0.5 ether，却仍低于生效中的 2 ether，因此必须成功
        vm.prank(owner);
        account.execute(SINGLE_MODE, _singleNative(address(target), 1 ether));
        assertEq(address(target).balance, 1 ether, "old limit must still govern the transfer");

        // 显式执行后新值才生效，同一笔 1 ether 随即被拒
        policyManager.executeLimitPolicyUpdate(address(account), address(0));
        assertEq(_amountPolicy().maxSingleAmount, 0.5 ether, "executed update takes effect");

        vm.expectRevert(
            abi.encodeWithSelector(AmountLimitPolicy.SingleLimitExceeded.selector, address(0), 1 ether, 0.5 ether)
        );
        vm.prank(owner);
        account.execute(SINGLE_MODE, _singleNative(address(target), 1 ether));
    }

    // 测试非 PolicyAdmin 不能在 effectiveAt 之后代为执行排队中的更新
    function test_NonPolicyAdminCannotExecuteQueuedUpdate() public {
        policyManager.queueLimitPolicyUpdate(
            address(account), address(0), true, _amountInput(0.5 ether, 5 ether), _frequencyInput(5)
        );
        vm.warp(block.timestamp + POLICY_DELAY + 1);

        vm.expectRevert(PolicyManager.OnlyPolicyAdmin.selector);
        vm.prank(owner);
        policyManager.executeLimitPolicyUpdate(address(account), address(0));

        // 权限拒绝不改变状态：旧值仍在，PolicyAdmin 本人执行后才生效
        assertEq(_amountPolicy().maxSingleAmount, 2 ether, "rejected call must not change config");
        policyManager.executeLimitPolicyUpdate(address(account), address(0));
        assertEq(_amountPolicy().maxSingleAmount, 0.5 ether, "policy admin can still activate it");
    }

    // 读取账户当前的 ETH 金额策略配置
    function _amountPolicy() private view returns (PolicyTypes.AmountPolicy memory amount) {
        (amount,) = policyManager.assetPolicies(address(account), address(0));
    }

    // 构造金额段配置输入
    function _amountInput(uint128 single, uint128 window) private pure returns (PolicyTypes.AmountInput memory) {
        return
            PolicyTypes.AmountInput({maxSingleAmount: single, maxWindowAmount: window, windowSeconds: uint32(1 days)});
    }

    // 构造频率段配置输入（仅保持与初始配置一致，避免频率成为拒绝原因）
    function _frequencyInput(uint32 count) private pure returns (PolicyTypes.FrequencyInput memory) {
        return PolicyTypes.FrequencyInput({maxTxCount: count, windowSeconds: uint32(1 days)});
    }
}
