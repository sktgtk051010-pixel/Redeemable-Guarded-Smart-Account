// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {PackedUserOperation} from "../../src/interfaces/AccountInterfaces.sol";
import {PolicyTypes} from "../../src/libraries/PolicyTypes.sol";
import {AccountFixture} from "../fixtures/AccountFixture.sol";

contract RedemptionFlowTest is AccountFixture {
    // 初始化测试账户、模块和策略配置
    function setUp() public {
        _setUpAccount(203);
    }

    // 测试 UserOperation 通过治理调用发起并完成赎回
    function test_UserOperationGovernanceStartsAndCompletesRedemption() public {
        PackedUserOperation memory initiate =
            _userOp(0, abi.encodePacked(address(account), uint256(0), abi.encodeWithSignature("initiateRedemption()")));
        initiate.signature = _sign(entryPoint.getUserOpHash(initiate));
        PackedUserOperation[] memory ops = new PackedUserOperation[](1);
        ops[0] = initiate;
        entryPoint.handleOps(ops, payable(address(0)));
        assertEq(account.riskState(), uint8(PolicyTypes.RedemptionState.RedemptionPending));

        vm.warp(block.timestamp + REDEMPTION_DELAY);
        PackedUserOperation memory complete =
            _userOp(1, abi.encodePacked(address(account), uint256(0), abi.encodeWithSignature("completeRedemption()")));
        complete.signature = _sign(entryPoint.getUserOpHash(complete));
        ops[0] = complete;
        entryPoint.handleOps(ops, payable(address(0)));
        assertTrue(account.isRiskBypassed());

        vm.prank(owner);
        account.execute(SINGLE_MODE, _singleNative(address(target), 10 ether));
        assertEq(target.received(), 10 ether);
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
