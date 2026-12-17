// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {CommonErrors} from "../../src/libraries/CommonErrors.sol";
import {GuardedSmartAccount} from "../../src/account/GuardedSmartAccount.sol";
import {AccountFixture} from "../fixtures/AccountFixture.sol";

contract UnauthorizedExecutionTest is AccountFixture {
    // 初始化测试账户、模块和策略配置
    function setUp() public {
        _setUpAccount(301);
    }

    // 测试未知调用者不能执行或管理模块
    function test_UnknownCallerCannotExecuteOrManageModules() public {
        vm.expectRevert(abi.encodeWithSelector(CommonErrors.Unauthorized.selector, secondOwner));
        vm.prank(secondOwner);
        account.execute(SINGLE_MODE, _singleNative(address(target), 1 ether));

        vm.expectRevert(abi.encodeWithSelector(CommonErrors.Unauthorized.selector, secondOwner));
        vm.prank(secondOwner);
        account.installModule(2, address(0xB1), "");

        vm.expectRevert(abi.encodeWithSelector(GuardedSmartAccount.UnsupportedExecutor.selector, secondOwner));
        vm.prank(secondOwner);
        account.executeFromExecutor(SINGLE_MODE, _singleNative(address(target), 1 ether));
        assertEq(target.received(), 0);
    }

    // 测试 PolicyAdmin 不能使用账户执行权限
    function test_PolicyAdminCannotUseAccountExecutionAuthority() public {
        assertEq(policyAdmin, address(this));
        vm.expectRevert(abi.encodeWithSelector(CommonErrors.Unauthorized.selector, policyAdmin));
        account.execute(SINGLE_MODE, _singleNative(address(target), 1 ether));
    }
}
