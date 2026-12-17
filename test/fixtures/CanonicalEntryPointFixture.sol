// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {Test} from "forge-std/Test.sol";
import {EntryPointConfig} from "../../src/libraries/EntryPointConfig.sol";

/// @notice 将测试替身代码安装到项目锁定的 canonical EntryPoint 地址。
abstract contract CanonicalEntryPointFixture is Test {
    /**
     * @notice 把测试替身的运行时代码放到 canonical EntryPoint 地址。
     * @param implementation 已部署的测试替身合约
     * @return canonicalEntryPoint 项目锁定的 canonical 地址
     */
    function _installCanonicalEntryPointCode(address implementation) internal returns (address canonicalEntryPoint) {
        canonicalEntryPoint = EntryPointConfig.CANONICAL_ENTRY_POINT_V07;
        vm.etch(canonicalEntryPoint, implementation.code);
    }
}
