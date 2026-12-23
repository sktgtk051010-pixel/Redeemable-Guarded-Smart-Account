// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {GuardedSmartAccount} from "../../src/account/GuardedSmartAccount.sol";
import {PackedUserOperation} from "../../src/interfaces/AccountInterfaces.sol";
import {ModuleLifecycleGuard} from "../../src/governance/ModuleLifecycleGuard.sol";
import {AccountFixture} from "../fixtures/AccountFixture.sol";
import {MockValidatorModule} from "../mocks/MockContracts.sol";

/// @notice 验证“至多一个生效 Validator”与“先卸后装”的切换顺序，以及无 Validator 间隙的行为。
contract ValidatorSwitchTest is AccountFixture {
    MockValidatorModule private nextValidator;

    // 初始化带默认 OwnerValidator 的账户
    function setUp() public {
        _setUpAccount(9201);
        nextValidator = new MockValidatorModule();
    }

    // 测试已有 Validator 时安装第二个不同地址必须失败，槽位仍指向原 Validator
    function test_RevertWhen_InstallingSecondValidatorWhileOneIsActive() public {
        vm.expectRevert(
            abi.encodeWithSelector(ModuleLifecycleGuard.ModuleAlreadyInstalled.selector, uint256(1), address(validator))
        );
        vm.prank(owner);
        account.installModule(1, address(nextValidator), "");

        assertEq(account.validator(), address(validator), "active validator must not change");
    }

    // 测试先卸后装：卸载后槽位清空，安装后指向新 Validator
    function test_UninstallThenInstallSwitchesValidator() public {
        vm.prank(owner);
        account.uninstallModule(1, address(validator), "");
        assertEq(account.validator(), address(0), "validator slot must be cleared after uninstall");

        vm.prank(owner);
        account.installModule(1, address(nextValidator), "");
        assertEq(account.validator(), address(nextValidator), "new validator must take the slot");
    }

    // 测试无 Validator 间隙：UserOperation 验证必须失败，且 Owner 直接调用仍可用
    function test_GapWithoutValidatorBlocksUserOperationButKeepsOwnerPath() public {
        vm.prank(owner);
        account.uninstallModule(1, address(validator), "");
        assertEq(account.validator(), address(0));

        PackedUserOperation memory userOp;
        userOp.sender = address(account);
        vm.prank(address(entryPoint));
        vm.expectRevert(GuardedSmartAccount.InvalidUserOperation.selector);
        account.validateUserOp(userOp, keccak256("gap"), 0);

        // Owner 直接调用不经过 Validator，仍可完成治理与资产路径
        vm.prank(owner);
        account.installModule(1, address(nextValidator), "");
        assertEq(account.validator(), address(nextValidator));

        vm.prank(owner);
        account.execute(SINGLE_MODE, _singleNative(address(target), 1 ether));
        assertEq(target.received(), 1 ether);
    }

    // 测试新 Validator 安装回调失败时仍处于无 Validator 状态，且可由 Owner 直接调用修复
    function test_FailedInstallLeavesNoValidatorAndOwnerCanRepair() public {
        vm.prank(owner);
        account.uninstallModule(1, address(validator), "");

        nextValidator.setShouldRevert(true);
        vm.expectRevert(bytes("install"));
        vm.prank(owner);
        account.installModule(1, address(nextValidator), "");
        assertEq(account.validator(), address(0), "failed onInstall must roll back the slot");

        nextValidator.setShouldRevert(false);
        vm.prank(owner);
        account.installModule(1, address(nextValidator), "");
        assertEq(account.validator(), address(nextValidator), "owner direct call must repair the gap");
    }
}
