// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

/// @notice 为 invariant 测试提供 canonical EntryPoint 地址上的最小运行时代码。
contract MockEntryPointForInvariant {
    /// @notice 返回固定哈希，满足账户工厂和测试替身的最小接口要求。
    function getUserOpHash(bytes calldata) external pure returns (bytes32) {
        return bytes32(0);
    }
}
