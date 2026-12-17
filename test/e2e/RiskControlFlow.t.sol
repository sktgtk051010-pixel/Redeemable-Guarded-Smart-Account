// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {PackedUserOperation} from "../../src/interfaces/AccountInterfaces.sol";
import {AmountLimitPolicy} from "../../src/policies/AmountLimitPolicy.sol";
import {DenylistPolicy} from "../../src/policies/DenylistPolicy.sol";
import {FrequencyLimitPolicy} from "../../src/policies/FrequencyLimitPolicy.sol";
import {AccountFixture} from "../fixtures/AccountFixture.sol";

contract RiskControlFlowTest is AccountFixture {
    // 初始化测试账户、模块和策略配置
    function setUp() public {
        _setUpAccount(202);
    }

    // 测试 UserOperation 在目标执行前受风险规则拒绝
    function test_UserOperationRiskRulesRejectBeforeTargetExecution() public {
        PackedUserOperation memory overLimit = _userOp(0, _singleNative(address(target), 3 ether));
        overLimit.signature = _sign(entryPoint.getUserOpHash(overLimit));
        PackedUserOperation[] memory ops = new PackedUserOperation[](1);
        ops[0] = overLimit;
        vm.expectRevert(
            abi.encodeWithSelector(AmountLimitPolicy.SingleLimitExceeded.selector, address(0), 3 ether, 2 ether)
        );
        entryPoint.handleOps(ops, payable(address(0)));
        assertEq(target.received(), 0);

        _queueDenylist(account, address(target), true);
        PackedUserOperation memory denylisted = _userOp(0, _singleNative(address(target), 1 ether));
        denylisted.signature = _sign(entryPoint.getUserOpHash(denylisted));
        ops[0] = denylisted;
        vm.expectRevert(abi.encodeWithSelector(DenylistPolicy.BlacklistedTarget.selector, address(target)));
        entryPoint.handleOps(ops, payable(address(0)));
        assertEq(target.received(), 0);
    }

    // 测试多次 UserOperation 消耗固定窗口频率额度
    function test_MultipleUserOperationsConsumeFixedWindowFrequency() public {
        PackedUserOperation[] memory ops = new PackedUserOperation[](5);
        for (uint256 i; i < ops.length; ++i) {
            ops[i] = _userOp(i, _singleNative(address(target), 0.1 ether));
            ops[i].signature = _sign(entryPoint.getUserOpHash(ops[i]));
        }
        entryPoint.handleOps(ops, payable(address(0)));
        assertEq(target.received(), 0.5 ether);

        PackedUserOperation memory sixth = _userOp(5, _singleNative(address(target), 0.1 ether));
        sixth.signature = _sign(entryPoint.getUserOpHash(sixth));
        ops[0] = sixth;
        vm.expectRevert(abi.encodeWithSelector(FrequencyLimitPolicy.WindowCountExceeded.selector, address(0), 6, 5));
        entryPoint.handleOps(ops, payable(address(0)));
        assertEq(target.received(), 0.5 ether);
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
}
