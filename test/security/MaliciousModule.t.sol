// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {CommonErrors} from "../../src/libraries/CommonErrors.sol";
import {AccountFixture} from "../fixtures/AccountFixture.sol";
import {MockBadModule} from "../mocks/MockContracts.sol";

contract MaliciousModuleTest is AccountFixture {
    // 初始化测试账户、模块和策略配置
    function setUp() public {
        _setUpAccount(306);
    }

    // 测试安装回调回滚时模块不会部分安装
    function test_RevertingInstallCallbackCannotPartiallyInstallModule() public {
        MockBadModule malicious = new MockBadModule(2);
        malicious.setRevertFlags(true, false);
        vm.expectRevert(bytes("install"));
        vm.prank(owner);
        account.installModule(2, address(malicious), "");
        assertFalse(account.isModuleInstalled(2, address(malicious)));
    }

    // 测试卸载回调回滚时模块仍保持安装
    function test_RevertingUninstallCallbackLeavesModuleInstalled() public {
        MockBadModule malicious = new MockBadModule(2);
        vm.prank(owner);
        account.installModule(2, address(malicious), "");
        malicious.setRevertFlags(false, true);
        vm.expectRevert(bytes("uninstall"));
        vm.prank(owner);
        account.uninstallModule(2, address(malicious), "");
        assertTrue(account.isModuleInstalled(2, address(malicious)));
    }

    // 测试错误模块类型不能被安装
    function test_WrongModuleTypeCannotBeInstalled() public {
        MockBadModule wrongType = new MockBadModule(3);
        vm.expectRevert(abi.encodeWithSelector(CommonErrors.UnsupportedModuleType.selector, uint256(2)));
        vm.prank(owner);
        account.installModule(2, address(wrongType), "");
    }
}
