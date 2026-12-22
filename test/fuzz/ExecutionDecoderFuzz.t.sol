// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {ExecutionDecoder} from "../../src/libraries/ExecutionDecoder.sol";
import {ExecutionDecoderHarness} from "../mocks/MockContracts.sol";
import {Test} from "forge-std/Test.sol";

contract ExecutionDecoderFuzzTest is Test {
    ExecutionDecoderHarness private decoder;

    // 初始化测试账户、模块和策略配置
    function setUp() public {
        decoder = new ExecutionDecoderHarness();
    }

    // 测试随机 execution mode 是否匹配编码支持规则
    function testFuzz_ModeSupportMatchesEncodingRules(bytes32 mode) public view {
        uint256 raw = uint256(mode);
        // The shifts isolate exactly one byte; the explicit casts are bounded by construction.
        // forge-lint: disable-next-line(unsafe-typecast)
        uint8 callType = uint8(raw >> 248);
        // forge-lint: disable-next-line(unsafe-typecast)
        uint8 execType = uint8(raw >> 240);
        bool reservedClear = (raw & ((uint256(1) << 240) - 1)) == 0;
        bool expected = reservedClear && (callType == 0 || callType == 1) && execType == 0;
        assertEq(decoder.isSupported(mode), expected);
    }

    // 测试标准 single/batch mode 向量，不复制生产函数的判断表达式
    function test_SupportsCanonicalSingleAndBatchModes() public view {
        assertTrue(decoder.isSupported(bytes32(0)));
        assertTrue(decoder.isSupported(bytes32(uint256(1) << 248)));
    }

    // 测试非默认 execution type、未知 call type 和非零保留位均被拒绝
    function test_RejectsNonCanonicalModeVectors() public view {
        assertFalse(decoder.isSupported(bytes32(uint256(1) << 240)));
        assertFalse(decoder.isSupported(bytes32(uint256(2) << 248)));
        assertFalse(decoder.isSupported(bytes32(uint256(1))));
    }

    // 测试随机短编码均被单笔解码器拒绝
    function testFuzz_SingleDecoderRejectsEveryShortEncoding(uint8 rawLength) public {
        uint256 length = bound(rawLength, 0, 51);
        vm.expectRevert(abi.encodeWithSelector(ExecutionDecoder.InvalidSingleExecutionEncoding.selector, length));
        decoder.decodeCalldata(bytes32(0), new bytes(length));
    }

    // 测试随机 canonical 单笔编码能够完整还原目标、金额和 calldata
    function testFuzz_SingleDecoderRoundTripsCanonicalEncoding(
        uint160 rawTarget,
        uint256 value,
        bytes calldata rawPayload
    ) public view {
        uint256 length = bound(rawPayload.length, 0, 128);
        bytes memory payload = new bytes(length);
        for (uint256 i; i < length; ++i) {
            payload[i] = rawPayload[i];
        }

        address expectedTarget = address(rawTarget);
        bytes memory encoded = abi.encodePacked(expectedTarget, value, payload);
        (address[] memory targets, uint256[] memory values, bytes[] memory callData) =
            decoder.decodeCalldata(bytes32(0), encoded);
        assertEq(targets.length, 1);
        assertEq(targets[0], expectedTarget);
        assertEq(values[0], value);
        assertEq(callData[0], payload);
    }
}
