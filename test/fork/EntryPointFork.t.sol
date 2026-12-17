// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {ForkFixture} from "../fixtures/ForkFixture.sol";

contract EntryPointForkTest is ForkFixture {
    // 测试 Fork 校验配置链和 EntryPoint 合约代码
    function test_ForkChecksConfiguredChainAndEntryPointCode() public {
        address entryPoint = _selectConfiguredFork();
        assertEq(entryPoint, CANONICAL_ENTRY_POINT_V07);
        assertGt(entryPoint.code.length, 0);
        assertGt(block.chainid, 0);
        assertGt(block.number, 0);
    }
}
