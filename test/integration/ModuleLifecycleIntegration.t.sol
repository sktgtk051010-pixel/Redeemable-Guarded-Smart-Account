// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {AccountExecutionGuard} from "../../src/account/AccountExecutionGuard.sol";
import {GuardedSmartAccount} from "../../src/account/GuardedSmartAccount.sol";
import {AccountFixture} from "../fixtures/AccountFixture.sol";
import {MockExecutor} from "../mocks/MockContracts.sol";

contract ModuleLifecycleIntegrationTest is AccountFixture {
    // 初始化测试账户、模块和策略配置
    function setUp() public {
        _setUpAccount(104);
    }

    // 测试已注册 Executor 仍不能绕过 Hook
    function test_ExecutorIsRegisteredButCannotBypassHook() public {
        MockExecutor executor = new MockExecutor();
        vm.prank(owner);
        account.installModule(2, address(executor), "");
        executor.run(account, SINGLE_MODE, _singleNative(address(target), 0.2 ether));
        assertEq(target.received(), 0.2 ether);

        vm.prank(owner);
        account.uninstallModule(2, address(executor), "");
        vm.expectRevert(abi.encodeWithSelector(GuardedSmartAccount.UnsupportedExecutor.selector, address(executor)));
        executor.run(account, SINGLE_MODE, _singleNative(address(target), 0.2 ether));
    }

    // 测试账户 self-call 不能移除受保护 Hook
    function test_ProtectedHookCannotBeRemovedBySelfCall() public {
        bytes memory uninstall = abi.encodeWithSelector(account.uninstallModule.selector, 4, address(hook), bytes(""));
        vm.expectRevert(
            abi.encodeWithSelector(
                AccountExecutionGuard.CallFailed.selector,
                abi.encodeWithSignature("Error(string)", "The protected hook cannot be uninstalled")
            )
        );
        vm.prank(owner);
        account.execute(SINGLE_MODE, abi.encodePacked(address(account), uint256(0), uninstall));
        assertTrue(account.isModuleInstalled(4, address(hook)));
    }
}
