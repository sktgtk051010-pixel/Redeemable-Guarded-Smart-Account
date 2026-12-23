// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {Execution} from "../../../src/interfaces/AccountInterfaces.sol";
import {CommonErrors} from "../../../src/libraries/CommonErrors.sol";
import {ExecutionDecoder} from "../../../src/libraries/ExecutionDecoder.sol";
import {MockExecutor} from "../../mocks/MockContracts.sol";
import {AccountFixture} from "../../fixtures/AccountFixture.sol";

/// @notice 调用形状准入：赎回后仍按账户支持的形状判定，不随 Hook 一起旁路。
contract ShapeAdmissionTest is AccountFixture {
    bytes4 private constant APPROVE_SELECTOR = bytes4(keccak256("approve(address,uint256)"));
    bytes4 private constant TRANSFER_FROM_SELECTOR = bytes4(keccak256("transferFrom(address,address,uint256)"));
    bytes4 private constant SWEEP_SELECTOR = bytes4(keccak256("sweep(address)"));
    bytes4 private constant EXECUTE_SELECTOR = bytes4(keccak256("execute(bytes32,bytes)"));

    // 初始化测试账户、模块和策略配置
    function setUp() public {
        _setUpAccount(131);
    }

    // 走完赎回流程，使账户进入 Redeemed 旁路状态
    function _redeem() private {
        vm.prank(owner);
        account.execute(SINGLE_MODE, _selfCall(abi.encodeWithSignature("initiateRedemption()")));
        vm.warp(block.timestamp + REDEMPTION_DELAY);
        bytes memory complete = abi.encodeWithSignature("completeRedemption()");
        vm.prank(owner);
        account.execute(SINGLE_MODE, _selfCall(complete));
        assertTrue(account.isRiskBypassed());
    }

    // 编码指向账户自身的治理 self-call
    function _selfCall(bytes memory callData) private view returns (bytes memory) {
        return abi.encodePacked(address(account), uint256(0), callData);
    }

    // 断言下一笔调用以形状不被支持告终
    function _expectShapeRevert(bytes4 selector) private {
        vm.expectRevert(abi.encodeWithSelector(ExecutionDecoder.UnsupportedCallShape.selector, selector));
    }

    // 赎回后 approve 仍被拒绝
    function test_RedeemedRejectsApprove() public {
        _redeem();
        bytes memory callData = abi.encodeWithSignature("approve(address,uint256)", recipient, 1 ether);
        _expectShapeRevert(APPROVE_SELECTOR);
        vm.prank(owner);
        account.execute(SINGLE_MODE, abi.encodePacked(address(token), uint256(0), callData));
    }

    // 赎回后 transferFrom 仍被拒绝
    function test_RedeemedRejectsTransferFrom() public {
        _redeem();
        bytes memory callData =
            abi.encodeWithSignature("transferFrom(address,address,uint256)", owner, recipient, 1 ether);
        _expectShapeRevert(TRANSFER_FROM_SELECTOR);
        vm.prank(owner);
        account.execute(SINGLE_MODE, abi.encodePacked(address(token), uint256(0), callData));
    }

    // 赎回后任意自定义 selector 仍被拒绝
    function test_RedeemedRejectsUnknownSelector() public {
        _redeem();
        bytes memory callData = abi.encodeWithSignature("sweep(address)", recipient);
        _expectShapeRevert(SWEEP_SELECTOR);
        vm.prank(owner);
        account.execute(SINGLE_MODE, abi.encodePacked(address(token), uint256(0), callData));
    }

    // 赎回后零地址目标仍被拒绝
    function test_RedeemedRejectsZeroTarget() public {
        _redeem();
        vm.expectRevert(abi.encodeWithSelector(CommonErrors.InvalidTarget.selector, address(0)));
        vm.prank(owner);
        account.execute(SINGLE_MODE, abi.encodePacked(address(0), uint256(1 ether), bytes("")));
    }

    // 赎回后零值空调用仍被拒绝
    function test_RedeemedRejectsZeroValueNative() public {
        _redeem();
        vm.expectRevert(ExecutionDecoder.ZeroAmount.selector);
        vm.prank(owner);
        account.execute(SINGLE_MODE, abi.encodePacked(address(target), uint256(0), bytes("")));
    }

    // 赎回后金额为零的 ERC-20 transfer 仍被拒绝
    function test_RedeemedRejectsZeroAmountTransfer() public {
        _redeem();
        vm.expectRevert(ExecutionDecoder.ZeroAmount.selector);
        vm.prank(owner);
        account.execute(SINGLE_MODE, _singleToken(address(token), recipient, 0));
    }

    // 赎回后非治理 self-call 仍被拒绝
    function test_RedeemedRejectsNonGovernanceSelfCall() public {
        _redeem();
        bytes memory callData = abi.encodeWithSignature("execute(bytes32,bytes)", SINGLE_MODE, bytes(""));
        _expectShapeRevert(EXECUTE_SELECTOR);
        vm.prank(owner);
        account.execute(SINGLE_MODE, _selfCall(callData));
    }

    // 赎回后治理 self-call 仍然放行
    function test_RedeemedAllowsGovernanceSelfCall() public {
        _redeem();
        MockExecutor executor = new MockExecutor();
        bytes memory callData =
            abi.encodeWithSignature("installModule(uint256,address,bytes)", uint256(2), address(executor), bytes(""));
        vm.prank(owner);
        account.execute(SINGLE_MODE, _selfCall(callData));
        assertTrue(account.isModuleInstalled(2, address(executor)));
    }

    // 赎回后标准 ETH 与 ERC-20 转账仍然放行
    function test_RedeemedAllowsStandardTransfers() public {
        _redeem();
        vm.prank(owner);
        account.execute(SINGLE_MODE, _singleNative(address(target), 1 ether));
        assertEq(target.received(), 1 ether);

        vm.prank(owner);
        account.execute(SINGLE_MODE, _singleToken(address(token), recipient, 1 ether));
        assertEq(token.balanceOf(recipient), 1 ether);
    }

    // 赎回后批内治理 self-call 与标准转账可以混合通过
    function test_RedeemedBatchAllowsGovernanceAndTransfer() public {
        _redeem();
        MockExecutor executor = new MockExecutor();

        Execution[] memory executions = new Execution[](2);
        executions[0] = Execution({
            target: address(account),
            value: 0,
            callData: abi.encodeWithSignature(
                "installModule(uint256,address,bytes)", uint256(2), address(executor), bytes("")
            )
        });
        executions[1] = Execution({
            target: address(token),
            value: 0,
            callData: abi.encodeWithSignature("transfer(address,uint256)", recipient, 1 ether)
        });

        vm.prank(owner);
        account.execute(BATCH_MODE, _batch(executions));
        assertTrue(account.isModuleInstalled(2, address(executor)));
        assertEq(token.balanceOf(recipient), 1 ether);
    }

    // 风控生效期间同样的输入也按形状拒绝，准入口径前后一致
    function test_ActiveRejectsSameShapes() public {
        bytes memory approveCall = abi.encodeWithSignature("approve(address,uint256)", recipient, 1 ether);
        _expectShapeRevert(APPROVE_SELECTOR);
        vm.prank(owner);
        account.execute(SINGLE_MODE, abi.encodePacked(address(token), uint256(0), approveCall));

        vm.expectRevert(abi.encodeWithSelector(CommonErrors.InvalidTarget.selector, address(0)));
        vm.prank(owner);
        account.execute(SINGLE_MODE, abi.encodePacked(address(0), uint256(1 ether), bytes("")));

        vm.expectRevert(ExecutionDecoder.ZeroAmount.selector);
        vm.prank(owner);
        account.execute(SINGLE_MODE, abi.encodePacked(address(target), uint256(0), bytes("")));
    }
}
