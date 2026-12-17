// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {AccountExecutionGuard} from "../../src/account/AccountExecutionGuard.sol";
import {GuardedSmartAccount} from "../../src/account/GuardedSmartAccount.sol";
import {AccountFixture} from "../fixtures/AccountFixture.sol";
import {MockExecutor} from "../mocks/MockContracts.sol";

contract ModuleUninstallBypassTest is AccountFixture {
    // 初始化测试账户、模块和策略配置
    function setUp() public {
        _setUpAccount(303);
    }

    // 测试直接调用和账户 self-call 都不能卸载 Hook
    function test_HookCannotBeUninstalledDirectlyOrThroughAccountSelfCall() public {
        vm.expectRevert(bytes("The protected hook cannot be uninstalled"));
        vm.prank(owner);
        account.uninstallModule(4, address(hook), "");

        bytes memory selfCall = abi.encodeWithSelector(account.uninstallModule.selector, 4, address(hook), bytes(""));
        vm.expectRevert(
            abi.encodeWithSelector(
                AccountExecutionGuard.CallFailed.selector,
                abi.encodeWithSignature("Error(string)", "The protected hook cannot be uninstalled")
            )
        );
        vm.prank(owner);
        account.execute(SINGLE_MODE, abi.encodePacked(address(account), uint256(0), selfCall));
        assertTrue(account.isModuleInstalled(4, address(hook)));
    }

    // 测试 Executor 不能通过账户 self-call 卸载 Hook
    function test_ExecutorCannotUninstallHook() public {
        MockExecutor executor = new MockExecutor();
        vm.prank(owner);
        account.installModule(2, address(executor), "");
        bytes memory selfCall = abi.encodeWithSelector(account.uninstallModule.selector, 4, address(hook), bytes(""));
        vm.expectRevert(GuardedSmartAccount.ExecutorCannotCallAccount.selector);
        executor.run(account, SINGLE_MODE, abi.encodePacked(address(account), uint256(0), selfCall));
        assertTrue(account.isModuleInstalled(2, address(executor)));
        assertTrue(account.isModuleInstalled(4, address(hook)));
    }
}
