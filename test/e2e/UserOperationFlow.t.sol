// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {PackedUserOperation} from "../../src/interfaces/AccountInterfaces.sol";
import {AccountExecutionGuard} from "../../src/account/AccountExecutionGuard.sol";
import {MockEntryPoint, MockRevertingTarget} from "../mocks/MockContracts.sol";
import {AccountFixture} from "../fixtures/AccountFixture.sol";

contract UserOperationFlowTest is AccountFixture {
    // 初始化测试账户、模块和策略配置
    function setUp() public {
        _setUpAccount(201);
    }

    // 测试 EntryPoint 验证签名、执行操作并推进 nonce
    function test_HandleOpsValidatesSignsExecutesAndAdvancesNonce() public {
        PackedUserOperation[] memory ops = new PackedUserOperation[](2);
        ops[0] = _userOp(0, _singleNative(address(target), 0.2 ether));
        ops[1] = _userOp(1, _singleNative(address(target), 0.3 ether));
        ops[0].signature = _sign(entryPoint.getUserOpHash(ops[0]));
        ops[1].signature = _sign(entryPoint.getUserOpHash(ops[1]));

        vm.expectEmit(true, true, false, true, address(entryPoint));
        emit UserOperationHandled(address(account), 0, true);
        vm.expectEmit(true, true, false, true, address(entryPoint));
        emit UserOperationHandled(address(account), 1, true);
        entryPoint.handleOps(ops, payable(address(0)));

        assertEq(entryPoint.nonces(address(account)), 2);
        assertEq(target.received(), 0.5 ether);
    }

    // 测试 MockEntryPoint 在签名验证失败阶段拒绝 UserOperation，且不会执行目标调用
    function test_HandleOpsRejectsInvalidSignatureBeforeExecution() public {
        PackedUserOperation memory op = _userOp(0, _singleNative(address(target), 0.2 ether));
        op.signature = hex"01";
        PackedUserOperation[] memory ops = new PackedUserOperation[](1);
        ops[0] = op;

        vm.expectRevert(MockEntryPoint.InvalidSignature.selector);
        entryPoint.handleOps(ops, payable(address(0)));
        assertEq(entryPoint.nonces(address(account)), 0);
        assertEq(target.received(), 0);
    }

    // 测试签名验证通过后，目标执行失败会回滚本地 MockEntryPoint 的整笔调用
    function test_MockEntryPointPropagatesExecutionFailureAfterValidation() public {
        MockRevertingTarget revertingTarget = new MockRevertingTarget();
        PackedUserOperation memory op = _userOp(0, _singleNative(address(revertingTarget), 0.2 ether));
        op.signature = _sign(entryPoint.getUserOpHash(op));
        PackedUserOperation[] memory ops = new PackedUserOperation[](1);
        ops[0] = op;

        vm.expectRevert(
            abi.encodeWithSelector(
                AccountExecutionGuard.CallFailed.selector, abi.encodeWithSignature("Error(string)", "target failure")
            )
        );
        entryPoint.handleOps(ops, payable(address(0)));

        assertEq(entryPoint.nonces(address(account)), 0);
        assertEq(target.received(), 0);
    }

    // 测试本地 MockEntryPoint 拒绝重复 nonce；真实 EntryPoint 由 Fork 测试覆盖。
    function test_MockEntryPointRejectsNonceReplay() public {
        PackedUserOperation memory op = _userOp(0, _singleNative(address(target), 0.1 ether));
        op.signature = _sign(entryPoint.getUserOpHash(op));
        PackedUserOperation[] memory ops = new PackedUserOperation[](1);
        ops[0] = op;
        entryPoint.handleOps(ops, payable(address(0)));

        vm.expectRevert(bytes("nonce"));
        entryPoint.handleOps(ops, payable(address(0)));
        assertEq(target.received(), 0.1 ether);
        assertEq(entryPoint.nonces(address(account)), 1);
    }

    // 构造测试用的 ERC-4337 UserOperation
    function _userOp(uint256 nonce, bytes memory executionCalldata)
        private
        view
        returns (PackedUserOperation memory op)
    {
        op.sender = address(account);
        op.nonce = nonce;
        op.callData = _executeUserOpCallData(SINGLE_MODE, executionCalldata);
    }

    // 生成测试用的 ECDSA 签名
    function _sign(bytes32 digest) private pure returns (bytes memory) {
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(OWNER_KEY, digest);
        return abi.encodePacked(r, s, v);
    }

    event UserOperationHandled(address indexed sender, uint256 indexed nonce, bool success);
}
