// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {GuardedSmartAccount} from "../../src/account/GuardedSmartAccount.sol";
import {GuardedAccountFactory} from "../../src/account/GuardedAccountFactory.sol";
import {OwnerValidator} from "../../src/validators/OwnerValidator.sol";
import {PolicyManager} from "../../src/policies/PolicyManager.sol";
import {MockEntryPoint, MockExecutor, MockTarget} from "../mocks/MockContracts.sol";
import {MockFailingHook} from "../mocks/MockFailingHook.sol";
import {AccountFixture} from "../fixtures/AccountFixture.sol";

/// @notice 验证“Risk Hook 自身永久失败”时的边界：未赎回账户全部被拒，已赎回账户仍可完成转账。
contract HookFailureRedemptionTest is AccountFixture {
    MockFailingHook private failingHook;

    // 初始化一个绑定“恒失败 Hook”的账户，其余组件与生产路径一致
    function setUp() public {
        MockEntryPoint implementation = new MockEntryPoint();
        entryPoint = MockEntryPoint(payable(_installCanonicalEntryPointCode(address(implementation))));

        validator = new OwnerValidator();
        failingHook = new MockFailingHook();
        policyManager = new PolicyManager(address(failingHook));
        factory = new GuardedAccountFactory(
            address(entryPoint), address(validator), address(failingHook), address(policyManager)
        );

        owner = vm.addr(OWNER_KEY);
        policyAdmin = address(this);
        account = factory.createAccount(owner, policyAdmin, REDEMPTION_DELAY, POLICY_DELAY, "", 9101);
        target = new MockTarget();
        vm.deal(address(account), 10 ether);
    }

    // 测试未赎回账户在 Hook 不可用时无法转出资产
    function test_ActiveAccountStillRequiresWorkingHook() public {
        vm.expectRevert(MockFailingHook.HookUnavailable.selector);
        vm.prank(owner);
        account.execute(SINGLE_MODE, _singleNative(address(target), 1 ether));
    }

    // 测试赎回状态机本身不经过 Hook：Hook 恒失败时仍能走完赎回
    function test_RedemptionStateMachineDoesNotDependOnHook() public {
        _completeRedemption();
        assertTrue(account.isRiskBypassed(), "account must reach Redeemed");
        assertEq(account.riskHook(), address(failingHook), "hook binding must not be detached");
    }

    // 测试 Redeemed 之后转账不再依赖 Hook（Hook 仍恒失败）
    function test_RedeemedAccountTransfersWithoutWorkingHook() public {
        _completeRedemption();

        vm.prank(owner);
        account.execute(SINGLE_MODE, _singleNative(address(target), 1 ether));

        assertEq(address(target).balance, 1 ether, "target must receive the transfer");
        assertEq(account.riskHook(), address(failingHook), "hook binding must not be detached");
    }

    // 测试旁路不等于放开 Executor：Redeemed 后 Executor 仍然被禁用
    function test_ExecutorRemainsDisabledAfterRedemption() public {
        MockExecutor executor = new MockExecutor();
        vm.prank(owner);
        account.installModule(2, address(executor), bytes(""));

        _completeRedemption();

        vm.expectRevert(GuardedSmartAccount.ExecutorDisabledAfterRedemption.selector);
        executor.run(account, SINGLE_MODE, _singleNative(address(target), 1 ether));
    }

    // 走完赎回时间锁：四个赎回函数都不经过 Hook
    function _completeRedemption() private {
        vm.prank(owner);
        account.initiateRedemption();
        vm.warp(block.timestamp + REDEMPTION_DELAY + 1);
        account.matureRedemption();
        vm.prank(owner);
        account.completeRedemption();
    }
}
