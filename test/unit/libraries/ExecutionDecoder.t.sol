// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {Test} from "forge-std/Test.sol";
import {PolicyTypes} from "../../../src/libraries/PolicyTypes.sol";
import {ExecutionDecoder} from "../../../src/libraries/ExecutionDecoder.sol";
import {CommonErrors} from "../../../src/libraries/CommonErrors.sol";
import {ExecutionDecoderHarness} from "../../mocks/MockContracts.sol";

contract ExecutionDecoderTest is Test {
    bytes32 private constant SINGLE_MODE = bytes32(0);
    bytes32 private constant BATCH_MODE = bytes32(uint256(1) << 248);
    address private target = address(0xA1);
    address private recipient = address(0xA2);

    ExecutionDecoderHarness private decoder;

    // 初始化测试账户、模块和策略配置
    function setUp() public {
        decoder = new ExecutionDecoderHarness();
    }

    // 测试单笔和批量执行数据解码
    function test_DecodesSingleAndBatch() public view {
        bytes memory native = abi.encodePacked(target, uint256(7), bytes(""));
        (address[] memory targets, uint256[] memory values, bytes[] memory callData) =
            decoder.decodeCalldata(SINGLE_MODE, native);
        assertEq(targets.length, 1);
        assertEq(targets[0], target);
        assertEq(values[0], 7);
        assertEq(callData[0].length, 0);

        ExecutionFixture[] memory batch = new ExecutionFixture[](2);
        batch[0] = ExecutionFixture(target, 1, bytes(""));
        batch[1] = ExecutionFixture(recipient, 0, abi.encodeWithSignature("ping(uint256)", 1));
        (targets, values, callData) = decoder.decodeCalldata(BATCH_MODE, abi.encode(batch));
        assertEq(targets.length, 2);
        assertEq(targets[1], recipient);
        assertEq(values[0], 1);
        assertEq(callData[1].length, 36);
    }

    // 测试原生 ETH 和 ERC-20 风险上下文解析
    function test_ParsesNativeAndERC20Contexts() public view {
        (uint8 kind, address asset, address parsedRecipient, uint256 amount,) =
            decoder.contextFor(address(0xA3), address(0xA4), 0, target, 9, bytes(""));
        assertEq(kind, uint8(PolicyTypes.CallKind.NativeTransfer));
        assertEq(asset, address(0));
        assertEq(parsedRecipient, target);
        assertEq(amount, 9);

        bytes memory transfer = abi.encodeWithSignature("transfer(address,uint256)", recipient, 17);
        (kind, asset, parsedRecipient, amount,) =
            decoder.contextFor(address(0xA3), address(0xA4), 0, target, 0, transfer);
        assertEq(kind, uint8(PolicyTypes.CallKind.ERC20Transfer));
        assertEq(asset, target);
        assertEq(parsedRecipient, recipient);
        assertEq(amount, 17);
    }

    // 测试不支持的模式编码和上下文均被拒绝
    function test_RevertWhen_ModeEncodingOrContextIsUnsupported() public {
        bytes32 unsupportedMode = bytes32(uint256(2) << 248);
        vm.expectRevert(abi.encodeWithSelector(ExecutionDecoder.UnsupportedExecutionMode.selector, unsupportedMode));
        decoder.decodeCalldata(unsupportedMode, new bytes(52));

        vm.expectRevert(abi.encodeWithSelector(ExecutionDecoder.InvalidSingleExecutionEncoding.selector, uint256(51)));
        decoder.decodeCalldata(SINGLE_MODE, new bytes(51));

        vm.expectRevert(ExecutionDecoder.EmptyExecutionBatch.selector);
        decoder.decodeCalldata(BATCH_MODE, abi.encode(new ExecutionFixture[](0)));

        vm.expectRevert(ExecutionDecoder.ZeroAmount.selector);
        decoder.contextFor(address(0xA3), address(0xA4), 0, target, 0, bytes(""));

        vm.expectRevert(
            abi.encodeWithSelector(
                ExecutionDecoder.UnsupportedCallShape.selector,
                bytes4(keccak256("transferFrom(address,address,uint256)"))
            )
        );
        decoder.contextFor(
            address(0xA3),
            address(0xA4),
            0,
            target,
            0,
            abi.encodeWithSignature("transferFrom(address,address,uint256)", recipient, recipient, 1)
        );

        vm.expectRevert(
            abi.encodeWithSelector(
                ExecutionDecoder.UnsupportedCallShape.selector, bytes4(keccak256("transfer(address,uint256)"))
            )
        );
        decoder.contextFor(
            address(0xA3),
            address(0xA4),
            1,
            target,
            1,
            abi.encodeWithSignature("transfer(address,uint256)", recipient, 1)
        );

        vm.expectRevert(abi.encodeWithSelector(CommonErrors.InvalidTarget.selector, address(0)));
        decoder.contextFor(address(0xA3), address(0xA4), 0, address(0), 1, bytes(""));
    }

    struct ExecutionFixture {
        address target;
        uint256 value;
        bytes callData;
    }
}
