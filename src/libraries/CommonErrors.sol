// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

/// @title CommonErrors
/// @notice 多个独立模块都会使用的基础错误。
library CommonErrors {
    /// @notice 调用者不具备当前操作所需的权限。
    error Unauthorized(address caller);

    /// @notice 指定账户地址无效。
    error InvalidAccount(address account);

    /// @notice 指定 PolicyAdmin 地址无效。
    error InvalidPolicyAdmin(address policyAdmin);

    /// @notice 指定账户或模块已经完成初始化。
    error AlreadyInitialized(address account);

    /// @notice 指定账户或模块尚未完成初始化。
    error NotInitialized(address account);

    /// @notice EntryPoint 地址无效。
    error InvalidEntryPoint(address entryPoint);

    /// @notice 初始化数据长度或编码格式无效。
    error InvalidInitializationData();

    /// @notice PolicyManager 地址无效或不符合绑定要求。
    error InvalidPolicyManager(address policyManager);

    /// @notice PolicyManager 返回的 trustedHook 与期望的 Hook 地址不匹配。
    /// @param policyManager 被校验的 PolicyManager 地址
    /// @param expectedHook 当前配置期望绑定的 Hook 地址
    /// @param actualHook PolicyManager 实际返回的 trustedHook 地址
    error TrustedHookMismatch(address policyManager, address expectedHook, address actualHook);

    /// @notice 目标地址无效。
    error InvalidTarget(address target);

    /// @notice 模块地址无效。
    error InvalidModule(address module);

    /// @notice 模块类型不受支持。
    error UnsupportedModuleType(uint256 moduleTypeId);

    /// @notice UserOperation.sender 与当前账户不一致。
    error InvalidUserOperationSender();
}
