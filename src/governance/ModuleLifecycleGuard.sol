// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {CommonErrors} from "../libraries/CommonErrors.sol";

/// @title ModuleLifecycleGuard
/// @notice 账户内部的 Validator、Executor、Fallback 和 Hook 模块生命周期约束。
abstract contract ModuleLifecycleGuard {
    error ModuleAlreadyInstalled(uint256 moduleTypeId, address module);
    error ModuleNotInstalled(uint256 moduleTypeId, address module);

    /// @notice ERC-7579 Validator 模块类型编号。
    uint256 internal constant MODULE_TYPE_VALIDATOR = 1;
    /// @notice ERC-7579 Executor 模块类型编号。
    uint256 internal constant MODULE_TYPE_EXECUTOR = 2;
    /// @notice ERC-7579 Fallback 模块类型编号。
    uint256 internal constant MODULE_TYPE_FALLBACK = 3;
    /// @notice ERC-7579 Hook 模块类型编号。
    uint256 internal constant MODULE_TYPE_HOOK = 4;

    /**
     * @notice 返回模块生命周期治理使用的 Owner 地址。
     * @dev 由具体账户合约 override 提供账户 Owner；
     *      _requireModuleLifecycleCaller 会使用该地址执行权限检查。
     * @return 模块治理使用的 Owner 地址
     */
    function _moduleLifecycleOwner() internal view virtual returns (address);

    /**
     * @notice 返回账户不可移除的受保护 Hook 地址。
     * @dev 由具体账户合约 override 提供受保护 Hook；
     *      _validateInstall 和 _validateUninstall 会使用该地址限制 Hook 生命周期。
     * @return 受保护 Hook 地址
     */
    function _protectedHook() internal view virtual returns (address);

    /**
     * @notice 查询指定模块是否已安装。
     * @dev 由具体账户合约 override 提供模块安装状态；
     *      模块安装和卸载校验会通过该函数读取状态。
     * @param moduleTypeId ERC-7579 模块类型标识
     * @param module 待操作的模块地址
     * @return 模块是否已安装
     */
    function _isInstalled(uint256 moduleTypeId, address module) internal view virtual returns (bool);

    /**
     * @notice 返回账户当前 Validator 地址。
     * @dev 由具体账户合约 override 提供当前 Validator；
     *      Validator 的重复安装校验会使用该地址。
     * @return 当前 Validator 地址
     */
    function _currentValidator() internal view virtual returns (address);

    /**
     * @notice 校验模块生命周期操作的调用者权限。
     * @param caller 发起账户执行的调用者
     */
    function _requireModuleLifecycleCaller(address caller) internal view {
        address owner_ = _moduleLifecycleOwner();
        if (caller != owner_ && caller != address(this)) revert CommonErrors.Unauthorized(caller);
    }

    /**
     * @notice 校验模块安装请求是否满足生命周期约束。
     * @param moduleTypeId ERC-7579 模块类型标识
     * @param module 待操作的模块地址
     */
    function _validateInstall(uint256 moduleTypeId, address module) internal view {
        if (module == address(0)) revert CommonErrors.InvalidModule(module);
        if (moduleTypeId < MODULE_TYPE_VALIDATOR || moduleTypeId > MODULE_TYPE_HOOK) {
            revert CommonErrors.UnsupportedModuleType(moduleTypeId);
        }
        if (_isInstalled(moduleTypeId, module)) {
            revert ModuleAlreadyInstalled(moduleTypeId, module);
        }
        require(
            moduleTypeId != MODULE_TYPE_HOOK || module == _protectedHook(), "Only the protected hook can be installed"
        );
        if (moduleTypeId == MODULE_TYPE_VALIDATOR && _currentValidator() != address(0)) {
            revert ModuleAlreadyInstalled(moduleTypeId, _currentValidator());
        }
    }

    /**
     * @notice 校验模块卸载请求是否满足生命周期约束。
     * @param moduleTypeId ERC-7579 模块类型标识
     * @param module 待操作的模块地址
     */
    function _validateUninstall(uint256 moduleTypeId, address module) internal view {
        if (!_isInstalled(moduleTypeId, module)) revert ModuleNotInstalled(moduleTypeId, module);
        require(
            moduleTypeId != MODULE_TYPE_HOOK || module != _protectedHook(), "The protected hook cannot be uninstalled"
        );
    }
}
