// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

/// @title IModuleLifecycleGuard
/// @notice ERC-7579 模块生命周期管理接口。
interface IModuleLifecycleGuard {
    /**
     * @notice 安装并初始化指定 ERC-7579 模块。
     * @param moduleTypeId ERC-7579 模块类型标识
     * @param module 待操作的模块地址
     * @param initData 模块安装初始化数据
     */
    function installModule(uint256 moduleTypeId, address module, bytes calldata initData) external;

    /**
     * @notice 卸载指定 ERC-7579 模块并清理其状态。
     * @param moduleTypeId ERC-7579 模块类型标识
     * @param module 待操作的模块地址
     * @param deInitData 模块卸载清理数据
     */
    function uninstallModule(uint256 moduleTypeId, address module, bytes calldata deInitData) external;

    /**
     * @notice 查询指定 ERC-7579 模块是否已安装。
     * @param moduleTypeId ERC-7579 模块类型标识
     * @param module 待操作的模块地址
     * @return 模块是否已安装
     */
    function isModuleInstalled(uint256 moduleTypeId, address module) external view returns (bool);
}
