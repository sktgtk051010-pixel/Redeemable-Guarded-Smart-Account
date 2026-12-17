// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {CommonErrors} from "./CommonErrors.sol";

/// @title EntryPointConfig
/// @notice 项目锁定的 ERC-4337 v0.7 EntryPoint 地址和构造器校验。
library EntryPointConfig {
    /// @notice ERC-4337 v0.7 官方 canonical EntryPoint 地址。
    address internal constant CANONICAL_ENTRY_POINT_V07 = 0x0000000071727De22E5E9d8BAf0edAc6f37da032;

    /**
     * @notice 要求地址同时满足 canonical 地址和已部署合约代码约束。
     * @param candidate 待绑定的 EntryPoint 地址
     */
    function requireCanonicalV07(address candidate) internal view {
        if (candidate != CANONICAL_ENTRY_POINT_V07 || candidate.code.length == 0) {
            revert CommonErrors.InvalidEntryPoint(candidate);
        }
    }
}
