// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {Execution} from "../../src/interfaces/AccountInterfaces.sol";
import {PolicyTypes} from "../../src/libraries/PolicyTypes.sol";
import {AmountLimitPolicy} from "../../src/policies/AmountLimitPolicy.sol";
import {DenylistPolicy} from "../../src/policies/DenylistPolicy.sol";
import {FrequencyLimitPolicy} from "../../src/policies/FrequencyLimitPolicy.sol";
import {AccountFixture} from "../fixtures/AccountFixture.sol";

contract PolicyEngineIntegrationTest is AccountFixture {
    event WindowReset(address indexed account, address indexed asset, uint64 resetAt);

    // 初始化测试账户、模块和策略配置
    function setUp() public {
        _setUpAccount(102);
    }

    // 窗口中途调整限额和窗长：不得清空已用金额/次数，也不得移动当前窗口到期时刻
    function test_MidWindowLimitUpdateDoesNotRefillBudget() public {
        vm.deal(address(account), 1_000 ether);
        // 单笔 100、窗口 100、窗长 1 天
        _configurePolicy(account, address(0), 100 ether, 100 ether, 5);

        vm.prank(owner);
        account.execute(SINGLE_MODE, _singleNative(address(target), 90 ether));

        (PolicyTypes.AmountPolicy memory beforeUpdate, PolicyTypes.FrequencyPolicy memory freqBefore) =
            policyManager.assetPolicies(address(account), address(0));
        assertEq(beforeUpdate.spentInWindow, 90 ether);
        assertEq(freqBefore.txCount, 1);
        uint64 windowEndBefore = beforeUpdate.windowEnd;
        assertGt(windowEndBefore, 0, "window must be open");

        // 窗口尚未到期时调高上限，同时把窗长从 1 天改成 1 小时
        policyManager.queueLimitPolicyUpdate(
            address(account),
            address(0),
            true,
            PolicyTypes.AmountInput({
                maxSingleAmount: 150 ether, maxWindowAmount: 150 ether, windowSeconds: uint32(1 hours)
            }),
            PolicyTypes.FrequencyInput({maxTxCount: 5, windowSeconds: uint32(1 hours)})
        );
        vm.warp(block.timestamp + POLICY_DELAY + 1);
        policyManager.executeLimitPolicyUpdate(address(account), address(0));

        (PolicyTypes.AmountPolicy memory afterUpdate, PolicyTypes.FrequencyPolicy memory freqAfter) =
            policyManager.assetPolicies(address(account), address(0));
        assertEq(afterUpdate.maxWindowAmount, 150 ether, "new limit applies immediately");
        assertEq(afterUpdate.windowSeconds, 1 hours, "new length stored for next window");
        assertEq(afterUpdate.spentInWindow, 90 ether, "spentInWindow must not be cleared");
        assertEq(afterUpdate.windowEnd, windowEndBefore, "current window end must not move");
        assertEq(freqAfter.txCount, 1, "txCount must not be cleared");

        // 剩余额度应为 150 - 90 = 60，而不是新的整额 150
        vm.prank(owner);
        account.execute(SINGLE_MODE, _singleNative(address(target), 60 ether));

        vm.expectRevert(
            abi.encodeWithSelector(AmountLimitPolicy.WindowAmountExceeded.selector, address(0), 151 ether, 150 ether)
        );
        vm.prank(owner);
        account.execute(SINGLE_MODE, _singleNative(address(target), 1 ether));
    }

    // 只有显式 resetWindow 才清空账本，并发出可审计事件
    function test_ResetWindowClearsCountersAndEmits() public {
        vm.deal(address(account), 1_000 ether);
        _configurePolicy(account, address(0), 100 ether, 100 ether, 5);

        vm.prank(owner);
        account.execute(SINGLE_MODE, _singleNative(address(target), 90 ether));

        vm.expectEmit(true, true, false, false, address(policyManager));
        emit WindowReset(address(account), address(0), uint64(block.timestamp));
        policyManager.resetWindow(address(account), address(0));

        (PolicyTypes.AmountPolicy memory amount, PolicyTypes.FrequencyPolicy memory frequency) =
            policyManager.assetPolicies(address(account), address(0));
        assertEq(amount.spentInWindow, 0);
        assertEq(frequency.txCount, 0);
        assertEq(amount.windowEnd, 0, "next check reopens the window");
        assertEq(amount.maxWindowAmount, 100 ether, "limits untouched");

        // 重置后才重新获得完整窗口额度
        vm.prank(owner);
        account.execute(SINGLE_MODE, _singleNative(address(target), 100 ether));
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

    // 拉黑代币合约本身：ERC-20 转账中 target 与 asset 同为代币地址，命中 BlacklistedTarget
    function test_DenylistedTokenAddressBlocksERC20TransferAsBlacklistedTarget() public {
        _queueDenylist(account, address(token), true);

        vm.expectRevert(abi.encodeWithSelector(DenylistPolicy.BlacklistedTarget.selector, address(token)));
        vm.prank(owner);
        account.execute(SINGLE_MODE, _singleToken(address(token), recipient, 1 ether));

        assertEq(token.balanceOf(recipient), 0, "denylisted token call must not move funds");
    }

    // 频率检查失败时前序金额累加整体回滚，且回滚后的账本仍可正常计量（不残留幽灵额度）
    function test_FrequencyFailureRollsBackAndKeepsLedgerUsable() public {
        vm.deal(address(account), 10 ether);
        // 金额宽松（单笔 2 ether、窗口 5 ether），频率只允许 1 笔
        _configurePolicy(account, address(0), 2 ether, 5 ether, 1);

        Execution[] memory calls = new Execution[](2);
        calls[0] = Execution(address(target), 1 ether, bytes(""));
        calls[1] = Execution(address(target), 1 ether, bytes(""));

        // 第一条子调用穿过金额检查并累加 spentInWindow，第二条撞上频率上限
        vm.expectRevert(abi.encodeWithSelector(FrequencyLimitPolicy.WindowCountExceeded.selector, address(0), 2, 1));
        vm.prank(owner);
        account.execute(BATCH_MODE, _batch(calls));

        (PolicyTypes.AmountPolicy memory amount, PolicyTypes.FrequencyPolicy memory frequency) =
            policyManager.assetPolicies(address(account), address(0));
        assertEq(amount.spentInWindow, 0, "amount increment must roll back");
        assertEq(frequency.txCount, 0, "count must roll back");
        assertEq(target.received(), 0, "no transfer may land");

        // 关键断言：失败没有留下半写状态，下一笔合法交易从 0 开始只计一次
        vm.prank(owner);
        account.execute(SINGLE_MODE, _singleNative(address(target), 1 ether));
        (amount, frequency) = policyManager.assetPolicies(address(account), address(0));
        assertEq(amount.spentInWindow, 1 ether, "ledger must restart from zero");
        assertEq(frequency.txCount, 1, "no ghost count after rollback");
        assertEq(target.received(), 1 ether);
    }
}
