// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {FrequencyLimitPolicy} from "../../src/policies/FrequencyLimitPolicy.sol";
import {AccountFixture} from "../fixtures/AccountFixture.sol";

contract FrequencyWindowFuzzTest is AccountFixture {
    // 初始化测试账户、模块和策略配置
    function setUp() public {
        _setUpAccount(402);
        _configurePolicyWithWindow(account, address(0), 1 ether, 100 ether, 3, 10);
    }

    // 测试随机交易次数仅在超过频率限额后被拒绝
    function testFuzz_FrequencyLimitRejectsOnlyAfterCount(uint256 rawCount) public {
        uint256 count = bound(rawCount, 0, 6);
        for (uint256 i; i < count; ++i) {
            if (i < 3) {
                vm.prank(owner);
                account.execute(SINGLE_MODE, _singleNative(address(target), 1));
            } else {
                vm.expectRevert(
                    abi.encodeWithSelector(FrequencyLimitPolicy.WindowCountExceeded.selector, address(0), i + 1, 3)
                );
                vm.prank(owner);
                account.execute(SINGLE_MODE, _singleNative(address(target), 1));
                break;
            }
        }
        assertEq(target.received(), count > 3 ? 3 : count);
    }

    // 测试随机时间窗口到达边界后正确重置
    function testFuzz_WindowBoundaryResets(uint256 rawElapsed) public {
        uint256 elapsed = bound(rawElapsed, 0, 20);
        for (uint256 i; i < 3; ++i) {
            vm.prank(owner);
            account.execute(SINGLE_MODE, _singleNative(address(target), 1));
        }
        vm.warp(block.timestamp + elapsed);
        if (elapsed < 10) {
            vm.expectRevert(abi.encodeWithSelector(FrequencyLimitPolicy.WindowCountExceeded.selector, address(0), 4, 3));
        }
        vm.prank(owner);
        account.execute(SINGLE_MODE, _singleNative(address(target), 1));
        assertEq(target.received(), elapsed < 10 ? 3 : 4);
    }
}
