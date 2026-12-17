// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {AmountLimitPolicy} from "../../src/policies/AmountLimitPolicy.sol";
import {ExecutionDecoder} from "../../src/libraries/ExecutionDecoder.sol";
import {GuardedSmartAccount} from "../../src/account/GuardedSmartAccount.sol";
import {PolicyTypes} from "../../src/libraries/PolicyTypes.sol";
import {Execution} from "../../src/interfaces/AccountInterfaces.sol";
import {AccountFixture} from "../fixtures/AccountFixture.sol";
import {MockExecutor} from "../mocks/MockContracts.sol";

contract HookBypassTest is AccountFixture {
    // 初始化测试账户、模块和策略配置
    function setUp() public {
        _setUpAccount(302);
    }

    // 测试直接批量路径和 Executor 路径不能绕过策略
    function test_DirectBatchAndExecutorPathsCannotBypassPolicy() public {
        Execution[] memory directBatch = new Execution[](1);
        directBatch[0] = Execution(address(target), 3 ether, bytes(""));
        vm.expectRevert(
            abi.encodeWithSelector(AmountLimitPolicy.SingleLimitExceeded.selector, address(0), 3 ether, 2 ether)
        );
        vm.prank(owner);
        account.execute(BATCH_MODE, abi.encode(directBatch));

        MockExecutor executor = new MockExecutor();
        vm.prank(owner);
        account.installModule(2, address(executor), "");
        vm.expectRevert(
            abi.encodeWithSelector(AmountLimitPolicy.SingleLimitExceeded.selector, address(0), 3 ether, 2 ether)
        );
        executor.run(account, SINGLE_MODE, _singleNative(address(target), 3 ether));
        assertEq(target.received(), 0);

        executor.run(account, SINGLE_MODE, _singleToken(address(token), recipient, 1 ether));
        assertEq(token.balanceOf(recipient), 1 ether);
    }

    // 测试不支持的模式在目标调用前按失败关闭
    function test_UnsupportedModesFailClosedBeforeTarget() public {
        bytes32 delegateMode = bytes32(uint256(2) << 240);
        vm.expectRevert(abi.encodeWithSelector(ExecutionDecoder.UnsupportedExecutionMode.selector, delegateMode));
        vm.prank(owner);
        account.execute(delegateMode, _singleNative(address(target), 1 ether));
        assertEq(target.received(), 0);
    }

    // 测试 Executor 不能通过账户 self-call 触发赎回或模块治理
    function test_ExecutorCannotUseAccountSelfCallForGovernance() public {
        MockExecutor executor = new MockExecutor();
        vm.prank(owner);
        account.installModule(2, address(executor), "");

        bytes memory initiate = abi.encodeWithSelector(account.initiateRedemption.selector);
        vm.expectRevert(GuardedSmartAccount.ExecutorCannotCallAccount.selector);
        executor.run(account, SINGLE_MODE, abi.encodePacked(address(account), uint256(0), initiate));

        bytes memory complete = abi.encodeWithSelector(account.completeRedemption.selector);
        vm.expectRevert(GuardedSmartAccount.ExecutorCannotCallAccount.selector);
        executor.run(account, SINGLE_MODE, abi.encodePacked(address(account), uint256(0), complete));

        bytes memory cancel = abi.encodeWithSelector(account.cancelRedemption.selector);
        vm.expectRevert(GuardedSmartAccount.ExecutorCannotCallAccount.selector);
        executor.run(account, SINGLE_MODE, abi.encodePacked(address(account), uint256(0), cancel));

        bytes memory mature = abi.encodeWithSelector(account.matureRedemption.selector);
        vm.expectRevert(GuardedSmartAccount.ExecutorCannotCallAccount.selector);
        executor.run(account, SINGLE_MODE, abi.encodePacked(address(account), uint256(0), mature));

        bytes memory install = abi.encodeWithSelector(account.installModule.selector, 3, address(0xB1), bytes(""));
        vm.expectRevert(GuardedSmartAccount.ExecutorCannotCallAccount.selector);
        executor.run(account, SINGLE_MODE, abi.encodePacked(address(account), uint256(0), install));

        bytes memory uninstall =
            abi.encodeWithSelector(account.uninstallModule.selector, 2, address(executor), bytes(""));
        vm.expectRevert(GuardedSmartAccount.ExecutorCannotCallAccount.selector);
        executor.run(account, SINGLE_MODE, abi.encodePacked(address(account), uint256(0), uninstall));

        assertEq(uint256(account.riskState()), uint256(PolicyTypes.RedemptionState.Active));
        assertTrue(account.isModuleInstalled(2, address(executor)));
    }

    // 测试批量 Executor 调用混入账户 self-call 时整笔交易失败
    function test_ExecutorBatchCannotContainAccountSelfCall() public {
        MockExecutor executor = new MockExecutor();
        vm.prank(owner);
        account.installModule(2, address(executor), "");

        Execution[] memory calls = new Execution[](2);
        calls[0] = Execution(address(target), 0.2 ether, bytes(""));
        calls[1] = Execution(address(account), 0, abi.encodeWithSelector(account.initiateRedemption.selector));

        vm.expectRevert(GuardedSmartAccount.ExecutorCannotCallAccount.selector);
        executor.run(account, BATCH_MODE, abi.encode(calls));
        assertEq(target.received(), 0);
        assertEq(uint256(account.riskState()), uint256(PolicyTypes.RedemptionState.Active));
    }

    // 测试赎回完成后 Executor 完全失效，不能转出原生资产
    function test_ExecutorDisabledAfterRedemption() public {
        MockExecutor executor = new MockExecutor();
        vm.prank(owner);
        account.installModule(2, address(executor), "");

        vm.prank(owner);
        account.initiateRedemption();
        vm.warp(block.timestamp + REDEMPTION_DELAY);
        vm.prank(owner);
        account.completeRedemption();

        assertEq(uint256(account.riskState()), uint256(PolicyTypes.RedemptionState.Redeemed));
        vm.expectRevert(GuardedSmartAccount.ExecutorDisabledAfterRedemption.selector);
        executor.run(account, SINGLE_MODE, _singleNative(address(target), 0.2 ether));
        assertEq(target.received(), 0);

        vm.expectRevert(GuardedSmartAccount.ExecutorDisabledAfterRedemption.selector);
        executor.run(account, SINGLE_MODE, _singleToken(address(token), recipient, 1 ether));
        assertEq(token.balanceOf(recipient), 0);
    }
}
