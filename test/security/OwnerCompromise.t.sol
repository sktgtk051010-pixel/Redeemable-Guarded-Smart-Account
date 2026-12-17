// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {CommonErrors} from "../../src/libraries/CommonErrors.sol";
import {AccountFixture} from "../fixtures/AccountFixture.sol";

contract OwnerCompromiseTest is AccountFixture {
    // 初始化测试账户、模块和策略配置
    function setUp() public {
        _setUpAccount(304);
    }

    // 测试 Owner 泄露模型在旁路前必须经过时间锁
    function test_CompromisedOwnerModelRequiresTimelockBeforeBypass() public {
        vm.expectRevert(abi.encodeWithSelector(CommonErrors.Unauthorized.selector, secondOwner));
        vm.prank(secondOwner);
        account.execute(SINGLE_MODE, _singleNative(address(target), 1 ether));

        vm.prank(owner);
        account.initiateRedemption();
        vm.expectRevert(bytes("Redemption timelock has not matured"));
        vm.prank(owner);
        account.completeRedemption();
        assertFalse(account.isRiskBypassed());

        vm.warp(block.timestamp + REDEMPTION_DELAY);
        vm.prank(owner);
        account.completeRedemption();
        assertTrue(account.isRiskBypassed());
    }
}
