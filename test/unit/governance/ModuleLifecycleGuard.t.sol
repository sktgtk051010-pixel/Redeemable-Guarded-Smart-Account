// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {CommonErrors} from "../../../src/libraries/CommonErrors.sol";
import {AccountExecutionGuard} from "../../../src/account/AccountExecutionGuard.sol";
import {AccountFixture} from "../../fixtures/AccountFixture.sol";
import {MockBadModule, MockExecutor} from "../../mocks/MockContracts.sol";

contract ModuleLifecycleGuardTest is AccountFixture {
    // 初始化测试账户、模块和策略配置
    function setUp() public {
        _setUpAccount(51);
    }

    // 测试回调失败会回滚模块安装和卸载
    function test_CallbackFailureRollsBackInstallAndUninstall() public {
        MockBadModule module = new MockBadModule(2);
        module.setRevertFlags(true, false);

        vm.expectRevert(bytes("install"));
        vm.prank(owner);
        account.installModule(2, address(module), "");
        assertFalse(account.isModuleInstalled(2, address(module)));

        MockExecutor executor = new MockExecutor();
        vm.prank(owner);
        account.installModule(2, address(executor), "");
        MockBadModule uninstallFailure = new MockBadModule(2);
        vm.prank(owner);
        account.installModule(2, address(uninstallFailure), "");
        uninstallFailure.setRevertFlags(false, true);
        vm.expectRevert(bytes("uninstall"));
        vm.prank(owner);
        account.uninstallModule(2, address(uninstallFailure), "");
        assertTrue(account.isModuleInstalled(2, address(uninstallFailure)));

        vm.prank(owner);
        account.uninstallModule(2, address(executor), "");
        assertFalse(account.isModuleInstalled(2, address(executor)));
    }

    // 测试只有 Owner 或账户自身可以变更模块
    function test_OnlyOwnerOrSelfCanChangeModules() public {
        MockExecutor executor = new MockExecutor();
        vm.expectRevert(abi.encodeWithSelector(CommonErrors.Unauthorized.selector, secondOwner));
        vm.prank(secondOwner);
        account.installModule(2, address(executor), "");

        vm.prank(owner);
        account.installModule(2, address(executor), "");
        vm.expectRevert(abi.encodeWithSelector(CommonErrors.Unauthorized.selector, secondOwner));
        vm.prank(secondOwner);
        account.uninstallModule(2, address(executor), "");
    }

    // 测试安装零地址模块时拒绝安装
    function test_RevertWhen_InstallingZeroModule() public {
        vm.expectRevert(abi.encodeWithSelector(CommonErrors.InvalidModule.selector, address(0)));
        vm.prank(owner);
        account.installModule(2, address(0), "");
    }

    // 测试 Owner 和账户 self-call 都不能移除受保护 Hook
    function test_HookIsProtectedForOwnerAndSelfCall() public {
        bytes memory selfCall = abi.encodeWithSelector(account.uninstallModule.selector, 4, address(hook), bytes(""));
        vm.expectRevert(
            abi.encodeWithSelector(
                AccountExecutionGuard.CallFailed.selector,
                abi.encodeWithSignature("Error(string)", "The protected hook cannot be uninstalled")
            )
        );
        vm.prank(owner);
        account.execute(SINGLE_MODE, abi.encodePacked(address(account), uint256(0), selfCall));
    }

    // 测试安装非系统指定 Hook 时拒绝安装
    function test_RevertWhen_InstallingNonProtectedHook() public {
        MockBadModule wrongHook = new MockBadModule(4);

        vm.expectRevert(bytes("Only the protected hook can be installed"));
        vm.prank(owner);
        account.installModule(4, address(wrongHook), "");
    }
}
