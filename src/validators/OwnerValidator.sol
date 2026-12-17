// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {IERC1271, IERC7579Validator, IOwnerValidator, PackedUserOperation} from "../interfaces/AccountInterfaces.sol";
import {CommonErrors} from "../libraries/CommonErrors.sol";

/// @title OwnerValidator
/// @notice 为每个账户保存 EOA 或 ERC-1271 合约 Owner 的共享 ERC-7579 Validator。
contract OwnerValidator is IERC7579Validator, IOwnerValidator {
    /// @notice ERC-7579 Validator 模块类型编号。
    uint256 public constant MODULE_TYPE_VALIDATOR = 1;
    /// @notice ERC-1271 有效签名返回值。
    bytes4 public constant ERC1271_MAGICVALUE = 0x1626ba7e;
    /// @notice ERC-1271 无效签名返回值。
    bytes4 public constant ERC1271_INVALID = 0xffffffff;
    /// @notice ERC-4337 表示签名校验失败的 validationData 值。
    uint256 public constant SIG_VALIDATION_FAILED = 1;
    /// @notice secp256k1 签名 s 值的低半阶上限。
    uint256 private constant SECP256K1N_DIV_2 = 0x7fffffffffffffffffffffffffffffff5d576e7357a4501ddfe92f46681b20a0;

    /// @notice 按账户保存 Owner 地址。
    mapping(address account => address owner) private _owners;

    event OwnerInitialized(address indexed account, address indexed owner);
    event OwnerCleared(address indexed account);

    /**
     * @notice 判断模块是否支持指定的 ERC-7579 模块类型。
     * @param moduleTypeId ERC-7579 模块类型标识
     * @return 是否支持指定模块类型
     */
    function isModuleType(uint256 moduleTypeId) external pure override returns (bool) {
        return moduleTypeId == MODULE_TYPE_VALIDATOR;
    }

    /**
     * @notice 查询指定账户的模块状态是否已初始化。
     * @param account 智能账户地址
     * @return 指定账户是否已初始化
     */
    function isInitialized(address account) external view returns (bool) {
        return _owners[account] != address(0);
    }

    /**
     * @notice 返回指定账户绑定的 Owner 地址。
     * @param account 智能账户地址
     * @return ownerAddress 指定账户的 Owner 地址
     */
    function ownerOf(address account) external view returns (address) {
        return _owners[account];
    }

    /**
     * @notice 为调用账户安装模块并初始化对应状态。
     * @param data 模块安装初始化数据
     */
    function onInstall(bytes calldata data) external override {
        if (_owners[msg.sender] != address(0)) revert CommonErrors.AlreadyInitialized(msg.sender);
        if (data.length != 32) revert CommonErrors.InvalidInitializationData();
        address owner_ = abi.decode(data, (address));
        if (owner_ == address(0)) revert CommonErrors.InvalidInitializationData();
        _owners[msg.sender] = owner_;
        emit OwnerInitialized(msg.sender, owner_);
    }

    /**
     * @notice 为调用账户卸载模块并清理对应状态。
     */
    function onUninstall(bytes calldata) external override {
        if (_owners[msg.sender] == address(0)) revert CommonErrors.NotInitialized(msg.sender);
        delete _owners[msg.sender];
        emit OwnerCleared(msg.sender);
    }

    /**
     * @notice 验证 ERC-4337 UserOperation 的调用来源、账户归属和签名。
     * @dev Owner 为 EOA 时使用 ECDSA；Owner 为合约时转发到其 ERC-1271 接口。
     * @param userOp ERC-4337 UserOperation
     * @param userOpHash UserOperation 哈希
     * @return validationData EntryPoint 使用的验证结果数据
     */
    function validateUserOp(PackedUserOperation calldata userOp, bytes32 userOpHash)
        external
        view
        override
        returns (uint256 validationData)
    {
        address owner_ = _owners[msg.sender];
        if (owner_ == address(0)) revert CommonErrors.NotInitialized(msg.sender);
        if (userOp.sender != msg.sender) revert CommonErrors.InvalidUserOperationSender();
        return _isValidSignature(owner_, userOpHash, userOp.signature) ? 0 : SIG_VALIDATION_FAILED;
    }

    /**
     * @notice 按照当前账户 Validator 检查 Owner 签名。
     * @param account 智能账户地址
     * @param hash 待验证的消息哈希
     * @param signature 待验证的签名数据
     * @return magicValue ERC-1271 签名校验结果
     */
    function isValidSignature(address account, bytes32 hash, bytes calldata signature)
        external
        view
        override
        returns (bytes4 magicValue)
    {
        address owner_ = _owners[account];
        return owner_ != address(0) && _isValidSignature(owner_, hash, signature) ? ERC1271_MAGICVALUE : ERC1271_INVALID;
    }

    /**
     * @notice 按 ERC-7579 Validator 标准验证 Owner 签名。
     * @dev msg.sender 是转发请求的智能账户；接口中的第一个地址参数是原始调用者。
     *      OwnerValidator 当前不限制原始调用者，但保留该参数位置以兼容带 sender 的 Validator ABI。
     * @param hash 待验证的哈希
     * @param signature 待验证的签名
     * @return magicValue ERC-1271 验证结果
     */
    function isValidSignatureWithSender(address, bytes32 hash, bytes calldata signature)
        external
        view
        override(IERC7579Validator, IOwnerValidator)
        returns (bytes4 magicValue)
    {
        address owner_ = _owners[msg.sender];
        return owner_ != address(0) && _isValidSignature(owner_, hash, signature) ? ERC1271_MAGICVALUE : ERC1271_INVALID;
    }

    /**
     * @notice 按 Owner 类型验证签名摘要。
     * @param expectedSigner 预期的签名者地址
     * @param digest 待验证的消息摘要
     * @param signature 待验证的签名数据；合约 Owner 的编码由 Owner 合约定义
     * @return 是否满足当前检查条件
     */
    function _isValidSignature(address expectedSigner, bytes32 digest, bytes calldata signature)
        private
        view
        returns (bool)
    {
        if (expectedSigner.code.length != 0) {
            try IERC1271(expectedSigner).isValidSignature(digest, signature) returns (bytes4 magicValue) {
                return magicValue == ERC1271_MAGICVALUE;
            } catch {
                return false;
            }
        }

        if (signature.length != 65) return false;
        bytes32 r = bytes32(signature[0:32]);
        bytes32 s = bytes32(signature[32:64]);
        uint8 v = uint8(bytes1(signature[64:65]));
        if (v < 27) v += 27;
        if (v != 27 && v != 28) return false;
        if (uint256(s) > SECP256K1N_DIV_2) return false;
        return ecrecover(digest, v, r, s) == expectedSigner;
    }
}
