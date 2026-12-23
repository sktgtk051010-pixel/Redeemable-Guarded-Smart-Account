// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {Execution} from "../../src/interfaces/AccountInterfaces.sol";
import {PolicyTypes} from "../../src/libraries/PolicyTypes.sol";
import {AmountLimitPolicy} from "../../src/policies/AmountLimitPolicy.sol";
import {FrequencyLimitPolicy} from "../../src/policies/FrequencyLimitPolicy.sol";
import {AccountFixture} from "../fixtures/AccountFixture.sol";

/// @notice 验证批量计量口径：单笔按子调用比较，窗口金额按原始单位累加，次数按子调用个数累加。
contract BatchMeteringIntegrationTest is AccountFixture {
    AmountLimitPolicy private amountPolicy;
    FrequencyLimitPolicy private frequencyPolicy;

    // 初始化账户与策略视图（默认 ETH：单笔 2 ether、窗口 5 ether、次数 5）
    function setUp() public {
        _setUpAccount(9301);
        amountPolicy = AmountLimitPolicy(policyManager.amountLimitPolicy());
        frequencyPolicy = FrequencyLimitPolicy(policyManager.frequencyLimitPolicy());
    }

    // 测试同一批对同一资产转 2 与 3 时，窗口金额累加 5、次数累加 2
    function test_SameBatchAccumulatesAmountByRawUnitAndCountBySubcall() public {
        Execution[] memory calls = new Execution[](2);
        calls[0] = Execution(address(target), 2, bytes(""));
        calls[1] = Execution(address(target), 3, bytes(""));

        vm.prank(owner);
        account.execute(BATCH_MODE, abi.encode(calls));

        assertEq(target.received(), 5, "both subcalls must reach the target");
        (PolicyTypes.AmountPolicy memory amount, PolicyTypes.FrequencyPolicy memory frequency) =
            policyManager.assetPolicies(address(account), address(0));
        assertEq(amount.spentInWindow, 5, "window amount must sum raw units");
        assertEq(frequency.txCount, 2, "tx count must equal subcall count");
    }

    // 测试拆单不能绕过窗口金额：三个 2 ether 子调用累计 6 ether 越过 5 ether 窗口上限并整体回滚
    function test_WindowAmountCannotBeBypassedBySplittingSubcalls() public {
        Execution[] memory calls = new Execution[](3);
        calls[0] = Execution(address(target), 2 ether, bytes(""));
        calls[1] = Execution(address(target), 2 ether, bytes(""));
        calls[2] = Execution(address(target), 2 ether, bytes(""));

        vm.expectRevert(
            abi.encodeWithSelector(AmountLimitPolicy.WindowAmountExceeded.selector, address(0), 6 ether, 5 ether)
        );
        vm.prank(owner);
        account.execute(BATCH_MODE, abi.encode(calls));

        assertEq(target.received(), 0, "batch must fail atomically");
        (PolicyTypes.AmountPolicy memory amount, PolicyTypes.FrequencyPolicy memory frequency) =
            policyManager.assetPolicies(address(account), address(0));
        assertEq(amount.spentInWindow, 0, "amount must roll back");
        assertEq(frequency.txCount, 0, "count must roll back");
    }
}
