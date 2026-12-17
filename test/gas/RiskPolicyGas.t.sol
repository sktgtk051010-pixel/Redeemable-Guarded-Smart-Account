// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {AccountFixture} from "../fixtures/AccountFixture.sol";

contract RiskPolicyGasTest is AccountFixture {
    // 初始化测试账户、模块和策略配置
    function setUp() public {
        _setUpAccount(502);
    }

    // 测试记录原生 ETH 策略检查的 Gas 基线
    function test_Gas_NativePolicyCheck() public {
        vm.prank(owner);
        account.execute(SINGLE_MODE, _singleNative(address(target), 0.1 ether));
        assertEq(target.received(), 0.1 ether);
    }

    // 测试记录 ERC-20 策略检查的 Gas 基线
    function test_Gas_ERC20PolicyCheck() public {
        vm.prank(owner);
        account.execute(SINGLE_MODE, _singleToken(address(token), recipient, 1 ether));
        assertEq(token.balanceOf(recipient), 1 ether);
    }
}
