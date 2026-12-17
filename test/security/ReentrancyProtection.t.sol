// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {AccountExecutionGuard} from "../../src/account/AccountExecutionGuard.sol";
import {CommonErrors} from "../../src/libraries/CommonErrors.sol";
import {AccountFixture} from "../fixtures/AccountFixture.sol";
import {MockReentrantTarget, MockRevertingTarget} from "../mocks/MockContracts.sol";

contract ReentrancyProtectionTest is AccountFixture {
    // 初始化测试账户、模块和策略配置
    function setUp() public {
        _setUpAccount(305);
    }

    // 测试重入目标不能取得账户调用者权限
    function test_ReentrantTargetCannotObtainAccountCallerAuthority() public {
        MockReentrantTarget reentrant = new MockReentrantTarget(account);
        vm.expectRevert(
            abi.encodeWithSelector(
                AccountExecutionGuard.CallFailed.selector,
                abi.encodeWithSelector(CommonErrors.Unauthorized.selector, address(reentrant))
            )
        );
        vm.prank(owner);
        account.execute(SINGLE_MODE, _singleNative(address(reentrant), 1 ether));
        assertEq(target.received(), 0);
    }

    // 测试目标失败会回滚风控状态变更
    function test_TargetFailureRollsBackRiskStateMutation() public {
        MockRevertingTarget revertingTarget = new MockRevertingTarget();
        vm.expectRevert(
            abi.encodeWithSelector(
                AccountExecutionGuard.CallFailed.selector, abi.encodeWithSignature("Error(string)", "target failure")
            )
        );
        vm.prank(owner);
        account.execute(SINGLE_MODE, _singleNative(address(revertingTarget), 1 ether));
        vm.prank(owner);
        account.execute(SINGLE_MODE, _singleNative(address(target), 2 ether));
        assertEq(target.received(), 2 ether);
    }
}
