// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {PolicyTypes} from "../../../src/libraries/PolicyTypes.sol";
import {GuardedSmartAccount} from "../../../src/account/GuardedSmartAccount.sol";
import {RedemptionManager} from "../../../src/redemption/RedemptionManager.sol";
import {RedemptionTimelock} from "../../../src/redemption/RedemptionTimelock.sol";
import {AccountFixture} from "../../fixtures/AccountFixture.sol";

contract RedemptionManagerTest is AccountFixture {
    // 初始化测试账户、模块和策略配置
    function setUp() public {
        _setUpAccount(41);
    }

    // 测试初始状态和受权限控制的赎回发起
    function test_InitialStateAndPermissionedInitiation() public {
        (PolicyTypes.RedemptionState state, uint64 redeemAfter) = account.redemptionState();
        assertEq(uint256(state), uint256(PolicyTypes.RedemptionState.Active));
        assertEq(redeemAfter, 0);

        vm.expectRevert(abi.encodeWithSelector(RedemptionManager.RedemptionUnauthorized.selector, secondOwner));
        vm.prank(secondOwner);
        account.initiateRedemption();

        vm.prank(owner);
        account.initiateRedemption();
        (state, redeemAfter) = account.redemptionState();
        assertEq(uint256(state), uint256(PolicyTypes.RedemptionState.RedemptionPending));
        assertEq(redeemAfter, uint64(block.timestamp + REDEMPTION_DELAY));
        assertEq(account.riskState(), uint8(PolicyTypes.RedemptionState.RedemptionPending));
    }

    // 测试取消赎回和重复状态转换
    function test_CancelAndDuplicateStateTransitions() public {
        vm.prank(owner);
        account.initiateRedemption();
        vm.expectRevert(bytes("Redemption is not active"));
        vm.prank(owner);
        account.initiateRedemption();

        vm.prank(owner);
        account.cancelRedemption();
        assertEq(account.riskState(), uint8(PolicyTypes.RedemptionState.Active));

        vm.expectRevert(bytes("Redemption is not pending"));
        vm.prank(owner);
        account.cancelRedemption();
    }

    // 测试赎回等待期结束前不能成熟或完成
    function test_PendingCannotCompleteOrMatureBeforeDelay() public {
        vm.prank(owner);
        account.initiateRedemption();

        vm.expectRevert(bytes("Redemption timelock has not matured"));
        vm.prank(owner);
        account.completeRedemption();

        vm.expectRevert(bytes("Redemption timelock has not matured"));
        vm.prank(secondOwner);
        account.matureRedemption();

        vm.warp(block.timestamp + REDEMPTION_DELAY);
        (PolicyTypes.RedemptionState visibleState,) = account.redemptionState();
        assertEq(uint256(visibleState), uint256(PolicyTypes.RedemptionState.Redeemable));
    }

    // 测试在成熟边界完成赎回
    function test_MatureAndCompleteAtBoundary() public {
        vm.prank(owner);
        account.initiateRedemption();
        vm.warp(block.timestamp + REDEMPTION_DELAY);
        account.matureRedemption();
        assertEq(account.riskState(), uint8(PolicyTypes.RedemptionState.Redeemable));

        vm.expectRevert(abi.encodeWithSelector(RedemptionManager.RedemptionUnauthorized.selector, secondOwner));
        vm.prank(secondOwner);
        account.completeRedemption();

        vm.prank(owner);
        account.completeRedemption();
        assertTrue(account.isRiskBypassed());
        assertEq(account.riskState(), uint8(PolicyTypes.RedemptionState.Redeemed));

        vm.expectRevert(bytes("Redemption is not redeemable"));
        vm.prank(owner);
        account.completeRedemption();
        vm.expectRevert(bytes("Redemption is not pending"));
        vm.prank(owner);
        account.matureRedemption();
    }

    // 测试赎回成熟后不能再取消
    function test_CancelAfterMaturityIsRejected() public {
        vm.prank(owner);
        account.initiateRedemption();
        vm.warp(block.timestamp + REDEMPTION_DELAY);
        vm.expectRevert(bytes("Redemption is already mature"));
        vm.prank(owner);
        account.cancelRedemption();
    }

    // 测试赎回状态按账户隔离
    function test_RedemptionStateIsAccountScoped() public {
        address thirdOwner = vm.addr(0xCAFE);
        GuardedSmartAccount second = _createAccountFor(thirdOwner, policyAdmin, 42);
        vm.prank(owner);
        account.initiateRedemption();
        assertEq(second.riskState(), uint8(PolicyTypes.RedemptionState.Active));

        vm.warp(block.timestamp + REDEMPTION_DELAY + 1);
        assertEq(account.riskState(), uint8(PolicyTypes.RedemptionState.RedemptionPending));
        vm.prank(owner);
        account.completeRedemption();
        assertTrue(account.isRiskBypassed());
        assertFalse(second.isRiskBypassed());
    }

    // 测试时间戳溢出时赎回配置被拒绝
    function test_RevertWhen_TimestampOverflows() public {
        vm.warp(type(uint64).max);
        vm.expectRevert(RedemptionTimelock.TimestampOverflow.selector);
        vm.prank(owner);
        account.initiateRedemption();
    }
}
