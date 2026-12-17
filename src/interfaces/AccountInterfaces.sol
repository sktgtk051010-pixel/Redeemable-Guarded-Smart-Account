// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

/// @notice ERC-4337 v0.7 形状的账户操作数据。
struct PackedUserOperation {
    /// @notice 发起该 UserOperation 的智能账户地址。
    address sender;
    /// @notice 账户使用的 nonce，用于防止 UserOperation 重放。
    uint256 nonce;
    /// @notice 账户尚未部署时使用的初始化代码；账户已部署时通常为空。
    bytes initCode;
    /// @notice 传递给账户的执行 calldata。
    bytes callData;
    /// @notice 打包的账户验证 gas 限制和账户执行 gas 限制。
    bytes32 accountGasLimits;
    /// @notice UserOperation 的预验证 gas 费用。
    uint256 preVerificationGas;
    /// @notice 打包的最大优先费和最大 gas 费。
    bytes32 gasFees;
    /// @notice Paymaster 及其验证所需的数据；无 Paymaster 时为空。
    bytes paymasterAndData;
    /// @notice 账户 Validator 使用的签名数据。
    bytes signature;
}

/// @notice 账户执行守卫使用的目标调用描述。
struct Execution {
    /// @notice 账户将要调用的目标地址。
    address target;
    /// @notice 该目标子调用携带的原生 ETH 数量，单位为 wei。
    uint256 value;
    /// @notice 传给目标地址的函数选择器和参数。
    bytes callData;
}

/// @title IEntryPointV07
/// @notice 项目使用的 ERC-4337 v0.7 EntryPoint 最小接口。
interface IEntryPointV07 {
    /**
     * @notice 执行当前合约中 getUserOpHash 对应的处理。
     * @param userOp ERC-4337 UserOperation
     * @return UserOperation 哈希
     */
    function getUserOpHash(PackedUserOperation calldata userOp) external view returns (bytes32);
}

/// @title IAccountExecute
/// @notice ERC-4337 EntryPoint 识别的 UserOperation 执行包装接口。
interface IAccountExecute {
    /**
     * @notice 接收已经通过验证的 UserOperation 执行请求。
     * @dev 当 UserOperation 的 callData 以本函数选择器开头时，EntryPoint 会调用本函数；
     *      账户应从 userOp.callData 中跳过前 4 字节选择器后解析实际执行参数。
     * @param userOp 已通过验证的 ERC-4337 UserOperation
     * @param userOpHash UserOperation 哈希
     */
    function executeUserOp(PackedUserOperation calldata userOp, bytes32 userOpHash) external;
}

/// @title IERC7579Module
/// @notice ERC-7579 模块安装、卸载和类型识别的最小接口。
interface IERC7579Module {
    /**
     * @notice 为调用账户安装模块并初始化对应状态。
     * @param data 模块安装时使用的初始化数据
     */
    function onInstall(bytes calldata data) external;

    /**
     * @notice 为调用账户卸载模块并清理对应状态。
     * @param data 模块卸载时使用的清理数据
     */
    function onUninstall(bytes calldata data) external;

    /**
     * @notice 判断模块是否支持指定的 ERC-7579 模块类型。
     * @param moduleTypeId ERC-7579 模块类型标识
     * @return 是否支持指定模块类型
     */
    function isModuleType(uint256 moduleTypeId) external view returns (bool);
}

/// @title IERC7579Validator
/// @notice ERC-7579 Validator 模块的 UserOperation 验证接口。
interface IERC7579Validator is IERC7579Module {
    /**
     * @notice 验证 ERC-4337 UserOperation 的调用来源、账户归属和签名。
     * @param userOp ERC-4337 UserOperation
     * @param userOpHash UserOperation 哈希
     * @return validationData EntryPoint 使用的验证结果数据
     */
    function validateUserOp(PackedUserOperation calldata userOp, bytes32 userOpHash)
        external
        returns (uint256 validationData);

    /**
     * @notice 使用 ERC-1271 规则验证签名，并携带原始账户调用者。
     * @dev sender 是 ERC-7579 兼容参数；当前 Validator 根据 msg.sender 对应账户的 Owner 验证签名，
     *      不单独限制该原始调用者。
     * @param sender 调用智能账户的原始地址
     * @param hash 待验证的哈希
     * @param signature 待验证的签名
     * @return magicValue ERC-1271 验证结果
     */
    function isValidSignatureWithSender(address sender, bytes32 hash, bytes calldata signature)
        external
        view
        returns (bytes4 magicValue);
}

/// @title IERC7579Hook
/// @notice ERC-7579 Hook 模块的执行前后检查接口。
interface IERC7579Hook is IERC7579Module {
    /**
     * @notice 在账户执行前校验调用上下文并生成 Hook 数据。
     * @param msgSender 账户执行的原始调用者
     * @param value 账户外层调用携带的原生 ETH 数量，即账户入口的 msg.value，单位为 wei
     * @param msgData 编码后的账户执行上下文，当前格式为 abi.encode(mode, executionCalldata)
     * @return hookData 生成的 Hook 校验数据
     */
    function preCheck(address msgSender, uint256 value, bytes calldata msgData) external returns (bytes memory hookData);

    /**
     * @notice 在账户执行后校验 Hook 数据的完整性。
     * @param hookData Hook 前置检查生成的数据
     */
    function postCheck(bytes calldata hookData) external;
}

/// @title IERC20Minimal
/// @notice 当前 canonical 执行面使用的最小 ERC-20 transfer 接口。
interface IERC20Minimal {
    /**
     * @notice 执行当前合约中 transfer 对应的处理。
     * @param to 资产接收地址
     * @param amount 本次转账金额
     * @return success 是否转账成功
     */
    function transfer(address to, uint256 amount) external returns (bool);
}

/// @title IERC1271
/// @notice 智能账户签名验证接口。
interface IERC1271 {
    /**
     * @notice 按照当前账户 Validator 检查 ERC-1271 签名。
     * @param hash 待验证的消息哈希
     * @param signature 待验证的签名数据
     * @return magicValue ERC-1271 签名校验结果
     */
    function isValidSignature(bytes32 hash, bytes calldata signature) external view returns (bytes4 magicValue);
}

/// @title IERC7579Account
/// @notice ERC-7579 账户执行、模块配置和账户标识的标准接口集合。
interface IERC7579Account {
    /**
     * @notice 执行账户调用。
     * @param mode ERC-7579 execution mode
     * @param executionCalldata 编码后的执行数据
     */
    function execute(bytes32 mode, bytes calldata executionCalldata) external payable;

    /**
     * @notice 由已安装 Executor 模块执行账户调用。
     * @param mode ERC-7579 execution mode
     * @param executionCalldata 编码后的执行数据
     * @return returnData 每个目标调用返回的数据
     */
    function executeFromExecutor(bytes32 mode, bytes calldata executionCalldata)
        external
        payable
        returns (bytes[] memory returnData);

    /**
     * @notice 验证 ERC-1271 签名。
     * @param hash 待验证的哈希
     * @param signature 待验证的签名
     * @return magicValue ERC-1271 验证结果
     */
    function isValidSignature(bytes32 hash, bytes calldata signature) external view returns (bytes4 magicValue);

    /**
     * @notice 安装 ERC-7579 模块。
     * @param moduleTypeId ERC-7579 模块类型编号
     * @param module 模块地址
     * @param initData 模块初始化数据
     */
    function installModule(uint256 moduleTypeId, address module, bytes calldata initData) external payable;

    /**
     * @notice 卸载 ERC-7579 模块。
     * @param moduleTypeId ERC-7579 模块类型编号
     * @param module 模块地址
     * @param deInitData 模块卸载数据
     */
    function uninstallModule(uint256 moduleTypeId, address module, bytes calldata deInitData) external payable;

    /**
     * @notice 判断账户是否支持指定 execution mode。
     * @param mode ERC-7579 execution mode
     * @return 是否支持
     */
    function supportsExecutionMode(bytes32 mode) external view returns (bool);

    /**
     * @notice 判断账户是否支持指定模块类型。
     * @param moduleTypeId ERC-7579 模块类型编号
     * @return 是否支持
     */
    function supportsModule(uint256 moduleTypeId) external view returns (bool);

    /**
     * @notice 查询指定模块是否已安装。
     * @dev additionalContext 是 ERC-7579 标准兼容参数；当前账户不需要额外上下文。
     * @param moduleTypeId ERC-7579 模块类型编号
     * @param module 模块地址
     * @param additionalContext ERC-7579 兼容的附加上下文；当前实现忽略该参数
     * @return 是否已安装
     */
    function isModuleInstalled(uint256 moduleTypeId, address module, bytes calldata additionalContext)
        external
        view
        returns (bool);

    /**
     * @notice 返回账户实现标识。
     * @return accountImplementationId 非空账户实现标识
     */
    function accountId() external view returns (string memory accountImplementationId);
}

/// @title IOwnerValidator
/// @notice 账户 Owner Validator 提供的 ERC-1271 查询接口。
interface IOwnerValidator {
    /**
     * @notice ERC-7579 标准的带原始调用者签名验证入口。
     * @param sender 调用智能账户的原始地址
     * @param hash 待验证的哈希
     * @param signature 待验证的签名
     * @return magicValue ERC-1271 验证结果
     */
    function isValidSignatureWithSender(address sender, bytes32 hash, bytes calldata signature)
        external
        view
        returns (bytes4 magicValue);

    /**
     * @notice 兼容项目原有的显式账户地址签名验证入口。
     * @param account 智能账户地址
     * @param hash 待验证的消息哈希
     * @param signature 待验证的签名数据
     * @return magicValue ERC-1271 签名校验结果
     */
    function isValidSignature(address account, bytes32 hash, bytes calldata signature)
        external
        view
        returns (bytes4 magicValue);
}

/// @title IRiskAccountView
/// @notice 风控 Hook 读取账户状态所需的最小视图接口。
interface IRiskAccountView {
    /**
     * @notice 返回账户当前赎回状态的紧凑数值。
     * @dev 仅用于 Hook 判断是否进入 Redeemed 旁路；完整状态请使用 redemptionState()。
     * @return redemptionStateCode 当前赎回状态编号
     */
    function riskState() external view returns (uint8 redemptionStateCode);

    /**
     * @notice 查询指定 ERC-7579 模块是否已安装。
     * @param moduleTypeId ERC-7579 模块类型标识
     * @param module 待操作的模块地址
     * @return 模块是否已安装
     */
    function isModuleInstalled(uint256 moduleTypeId, address module) external view returns (bool);
}
