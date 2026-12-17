// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {Test} from "forge-std/Test.sol";
import {RedemptionTimelock} from "../../../src/redemption/RedemptionTimelock.sol";
import {RedemptionTimelockHarness} from "../../mocks/MockContracts.sol";

contract RedemptionTimelockTest is Test {
    RedemptionTimelockHarness private timelock;

    // 初始化测试账户、模块和策略配置
    function setUp() public {
        timelock = new RedemptionTimelockHarness();
    }

    // 测试赎回生效时间和成熟边界
    function test_EffectiveAtAndMaturityBoundary() public {
        uint64 expected = uint64(block.timestamp + 10);
        assertEq(timelock.effectiveAt(10), expected);
        assertFalse(timelock.isMature(expected + 1));
        vm.warp(expected);
        assertTrue(timelock.isMature(expected));
    }

    // 测试零延迟和延迟溢出均被拒绝
    function test_RevertWhen_DelayIsZeroOrOverflows() public {
        vm.expectRevert(RedemptionTimelock.RedemptionDelayRequired.selector);
        timelock.effectiveAt(0);

        vm.warp(type(uint64).max);
        vm.expectRevert(RedemptionTimelock.TimestampOverflow.selector);
        timelock.effectiveAt(1);
    }
}
