// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {EntryPointConfig} from "../../src/libraries/EntryPointConfig.sol";

/// @notice 项目明确支持的 Sepolia 部署网络常量。
library SepoliaConfig {
    uint256 internal constant CHAIN_ID = 11155111;
    address internal constant ENTRY_POINT_V07 = EntryPointConfig.CANONICAL_ENTRY_POINT_V07;

    /**
     * @notice 校验当前链 ID 为项目支持的 Sepolia 网络。
     */
    function requireSepolia() internal view {
        require(block.chainid == CHAIN_ID, "Deployment requires Sepolia");
    }

    /**
     * @notice 校验配置的 EntryPoint 地址和链上代码。
     * @param entryPoint EntryPoint 地址
     */
    function requireEntryPoint(address entryPoint) internal view {
        require(entryPoint == ENTRY_POINT_V07, "EntryPoint address mismatch");
        require(entryPoint.code.length != 0, "EntryPoint is not deployed");
    }
}
