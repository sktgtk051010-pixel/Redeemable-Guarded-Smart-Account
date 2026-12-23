// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

/// @notice 为 invariant 测试提供 canonical EntryPoint 地址上的最小运行时代码。
contract MockEntryPointForInvariant {
    /// @notice 返回固定哈希，满足账户工厂和测试替身的最小接口要求。
    function getUserOpHash(bytes calldata) external pure returns (bytes32) {
        return bytes32(0);
    }
}

/// @notice 形状准入的对抗性目标：无条件接受 approve(address,uint256) 并返回 true。
/// @dev 只有在这种情况下，“approve 未被执行”才真正由账户侧准入保证；
///      若换成没有该函数的普通目标，调用会因 selector 不存在而 revert，断言将无法证伪。
contract MockApproveTarget {
    uint256 public approveCalls;

    /// @notice 接受 approve 调用并记录次数，返回 true 以模拟标准 ERC-20
    function approve(address, uint256) external returns (bool) {
        approveCalls += 1;
        return true;
    }
}
