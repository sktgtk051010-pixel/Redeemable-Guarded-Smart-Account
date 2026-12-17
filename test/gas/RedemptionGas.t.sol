// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {AccountFixture} from "../fixtures/AccountFixture.sol";

contract RedemptionGasTest is AccountFixture {
    // 初始化测试账户、模块和策略配置
    function setUp() public {
        _setUpAccount(503);
    }

    // 测试记录赎回发起和完成的 Gas 基线
    function test_Gas_RedemptionInitiateAndComplete() public {
        vm.prank(owner);
        account.initiateRedemption();
        vm.warp(block.timestamp + REDEMPTION_DELAY);
        vm.prank(owner);
        account.completeRedemption();
        assertTrue(account.isRiskBypassed());
    }
}
