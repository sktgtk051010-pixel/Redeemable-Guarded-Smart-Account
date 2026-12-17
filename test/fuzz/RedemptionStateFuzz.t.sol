// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {PolicyTypes} from "../../src/libraries/PolicyTypes.sol";
import {AccountFixture} from "../fixtures/AccountFixture.sol";

contract RedemptionStateFuzzTest is AccountFixture {
    // 初始化测试账户、模块和策略配置
    function setUp() public {
        _setUpAccount(403);
    }

    // 测试随机赎回完成始终遵守等待时间
    function testFuzz_RedemptionCompletionRespectsDelay(uint256 rawElapsed) public {
        uint256 elapsed = bound(rawElapsed, 0, 2 days);
        vm.prank(owner);
        account.initiateRedemption();
        vm.warp(block.timestamp + elapsed);

        if (elapsed < REDEMPTION_DELAY) {
            vm.expectRevert(bytes("Redemption timelock has not matured"));
            vm.prank(owner);
            account.completeRedemption();
            assertFalse(account.isRiskBypassed());
        } else {
            vm.prank(owner);
            account.completeRedemption();
            assertTrue(account.isRiskBypassed());
        }
    }

    // 测试随机经过时间与赎回成熟视图一致
    function testFuzz_MaturityViewMatchesElapsedTime(uint256 rawElapsed) public {
        uint256 elapsed = bound(rawElapsed, 0, 2 days);
        vm.prank(owner);
        account.initiateRedemption();
        vm.warp(block.timestamp + elapsed);
        (PolicyTypes.RedemptionState state,) = account.redemptionState();
        if (elapsed < REDEMPTION_DELAY) {
            assertEq(uint256(state), 1);
        } else {
            assertEq(uint256(state), 2);
        }
    }
}
