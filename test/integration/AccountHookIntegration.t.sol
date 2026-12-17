// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {CommonErrors} from "../../src/libraries/CommonErrors.sol";
import {PolicyTypes} from "../../src/libraries/PolicyTypes.sol";
import {AccountFixture} from "../fixtures/AccountFixture.sol";
import {MockExecutor} from "../mocks/MockContracts.sol";

contract AccountHookIntegrationTest is AccountFixture {
    // 初始化测试账户、模块和策略配置
    function setUp() public {
        _setUpAccount(101);
    }

    // 测试每个支持的账户入口都会到达 Risk Hook
    function test_EverySupportedAccountEntryPointReachesTheHook() public {
        vm.prank(owner);
        account.execute(SINGLE_MODE, _singleNative(address(target), 0.2 ether));

        bytes memory userOpCallData = _executeUserOpCallData(SINGLE_MODE, _singleNative(address(target), 0.3 ether));
        entryPoint.executeUserOp(account, userOpCallData);

        MockExecutor executor = new MockExecutor();
        vm.prank(owner);
        account.installModule(2, address(executor), "");
        executor.run(account, SINGLE_MODE, _singleNative(address(target), 0.4 ether));

        assertEq(target.received(), 0.9 ether);
    }

    // 测试 PolicyAdmin 不能成为资产执行调用者
    function test_PolicyAdminCannotBecomeAnAssetExecutionCaller() public {
        vm.expectRevert(abi.encodeWithSelector(CommonErrors.Unauthorized.selector, policyAdmin));
        account.execute(SINGLE_MODE, _singleNative(address(target), 1));

        policyManager.queueLimitPolicyUpdate(
            address(account), address(0), PolicyTypes.PolicyInput(true, 1 ether, 2 ether, 2, 1 days)
        );
        assertEq(policyManager.policyAdmin(address(account)), policyAdmin);
    }
}
