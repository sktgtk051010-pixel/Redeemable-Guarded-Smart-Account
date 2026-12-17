// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {IEntryPointV07, IERC7579Module} from "../interfaces/AccountInterfaces.sol";
import {IGuardedAccount} from "../interfaces/IGuardedAccount.sol";
import {IPolicyManager} from "../interfaces/IPolicyManager.sol";
import {CommonErrors} from "../libraries/CommonErrors.sol";
import {RiskEvents} from "../libraries/RiskEvents.sol";
import {EntryPointConfig} from "../libraries/EntryPointConfig.sol";
import {GuardedSmartAccount} from "./GuardedSmartAccount.sol";

/// @title GuardedAccountFactory
/// @notice 使用 CREATE2 确定性部署并原子初始化受保护智能账户的工厂。
contract GuardedAccountFactory is RiskEvents {
    /// @notice 账户执行时使用的 ERC-4337 EntryPoint。
    IEntryPointV07 public immutable entryPoint;
    /// @notice 新账户默认安装的 Validator 模块。
    address public immutable validator;
    /// @notice 新账户默认安装且不可移除的 Risk Hook。
    address public immutable riskHook;
    /// @notice 负责注册账户并编排三个策略的 PolicyManager。
    address public immutable policyManager;

    /**
     * @notice 初始化账户工厂并校验 canonical EntryPoint 与核心模块。
     * @param entryPoint_ EntryPoint 地址
     * @param validator_ Validator 模块地址
     * @param riskHook_ Risk Hook 模块地址
     * @param policyManager_ PolicyManager 地址
     */
    constructor(address entryPoint_, address validator_, address riskHook_, address policyManager_) {
        if (entryPoint_ == address(0)) revert CommonErrors.InvalidEntryPoint(entryPoint_);
        if (validator_ == address(0)) revert CommonErrors.InvalidModule(validator_);
        if (riskHook_ == address(0)) revert CommonErrors.InvalidModule(riskHook_);
        if (policyManager_ == address(0)) revert CommonErrors.InvalidPolicyManager(policyManager_);
        EntryPointConfig.requireCanonicalV07(entryPoint_);
        if (!IERC7579Module(validator_).isModuleType(1)) revert CommonErrors.UnsupportedModuleType(1);
        if (!IERC7579Module(riskHook_).isModuleType(4)) revert CommonErrors.UnsupportedModuleType(4);
        address trustedHook = IPolicyManager(policyManager_).trustedHook();
        if (trustedHook != riskHook_) {
            revert CommonErrors.TrustedHookMismatch(policyManager_, riskHook_, trustedHook);
        }
        entryPoint = IEntryPointV07(entryPoint_);
        validator = validator_;
        riskHook = riskHook_;
        policyManager = policyManager_;
    }

    /**
     * @notice 使用 CREATE2 创建并原子初始化账户；若预测地址已有账户，则校验配置后返回现有账户。
     * @param owner_ Owner 地址
     * @param policyAdmin_ PolicyAdmin 地址
     * @param redemptionDelay_ 赎回等待时间
     * @param policyDelay_ 策略更新等待时间
     * @param validatorData Validator 安装初始化数据
     * @param userNonce 用户选择的账户编号；工厂会结合初始化配置生成最终 CREATE2 salt
     * @return account 创建或读取的账户地址
     */
    function createAccount(
        address owner_,
        address policyAdmin_,
        uint64 redemptionDelay_,
        uint64 policyDelay_,
        bytes calldata validatorData,
        uint256 userNonce
    ) external returns (GuardedSmartAccount account) {
        bytes32 effectiveSalt = _deriveSalt(
            owner_, policyAdmin_, redemptionDelay_, policyDelay_, validatorData, userNonce
        );
        address predicted = _computeAddress(effectiveSalt);
        if (predicted.code.length != 0) {
            account = GuardedSmartAccount(payable(predicted));
            _validateExistingAccount(account, owner_, policyAdmin_, redemptionDelay_, policyDelay_);
            return account;
        }

        account = new GuardedSmartAccount{salt: effectiveSalt}(address(entryPoint), address(this));
        IGuardedAccount(address(account))
            .initialize(
                owner_, policyAdmin_, validator, riskHook, policyManager, redemptionDelay_, policyDelay_, validatorData
            );
        emit AccountCreated(address(account), owner_, effectiveSalt, userNonce);
    }

    /**
     * @notice 计算指定初始化配置和 userNonce 对应的 CREATE2 账户地址。
     * @param owner_ Owner 地址
     * @param policyAdmin_ PolicyAdmin 地址
     * @param redemptionDelay_ 赎回等待时间
     * @param policyDelay_ 策略更新等待时间
     * @param validatorData Validator 初始化数据
     * @param userNonce 用户选择的账户编号
     * @return predicted 预测的账户地址
     */
    function getAddress(
        address owner_,
        address policyAdmin_,
        uint64 redemptionDelay_,
        uint64 policyDelay_,
        bytes calldata validatorData,
        uint256 userNonce
    ) public view returns (address predicted) {
        predicted = _computeAddress(
            _deriveSalt(owner_, policyAdmin_, redemptionDelay_, policyDelay_, validatorData, userNonce)
        );
    }

    /**
     * @notice 计算完整初始化配置对应的最终 CREATE2 salt。
     * @param owner_ Owner 地址
     * @param policyAdmin_ PolicyAdmin 地址
     * @param redemptionDelay_ 赎回等待时间
     * @param policyDelay_ 策略更新等待时间
     * @param validatorData Validator 初始化数据
     * @param userNonce 用户选择的账户编号
     * @return effectiveSalt 最终 CREATE2 salt
     */
    function deriveSalt(
        address owner_,
        address policyAdmin_,
        uint64 redemptionDelay_,
        uint64 policyDelay_,
        bytes calldata validatorData,
        uint256 userNonce
    ) external pure returns (bytes32 effectiveSalt) {
        return _deriveSalt(owner_, policyAdmin_, redemptionDelay_, policyDelay_, validatorData, userNonce);
    }

    /**
     * @notice 根据最终 CREATE2 salt 计算账户地址。
     * @param salt 最终 CREATE2 salt
     * @return predicted 预测的账户地址
     */
    function _computeAddress(bytes32 salt) internal view returns (address predicted) {
        bytes memory initCode =
            abi.encodePacked(type(GuardedSmartAccount).creationCode, abi.encode(address(entryPoint), address(this)));
        bytes32 digest = keccak256(abi.encodePacked(bytes1(0xff), address(this), salt, keccak256(initCode)));
        predicted = address(uint160(uint256(digest)));
    }

    /**
     * @notice 将 Owner、初始化配置和用户编号绑定为最终 CREATE2 salt。
     * @param owner_ Owner 地址
     * @param policyAdmin_ PolicyAdmin 地址
     * @param redemptionDelay_ 赎回等待时间
     * @param policyDelay_ 策略更新等待时间
     * @param validatorData Validator 初始化数据
     * @param userNonce 用户选择的账户编号
     * @return effectiveSalt 最终 CREATE2 salt
     */
    function _deriveSalt(
        address owner_,
        address policyAdmin_,
        uint64 redemptionDelay_,
        uint64 policyDelay_,
        bytes memory validatorData,
        uint256 userNonce
    ) internal pure returns (bytes32 effectiveSalt) {
        bytes32 validatorDataHash = validatorData.length == 0 ? keccak256(abi.encode(owner_)) : keccak256(validatorData);
        effectiveSalt =
            keccak256(abi.encode(owner_, policyAdmin_, redemptionDelay_, policyDelay_, validatorDataHash, userNonce));
    }

    /**
     * @notice 校验已存在账户与本次请求的 Owner 和策略配置一致。
     * @param account 已存在的账户
     * @param owner_ 期望的 Owner 地址
     * @param policyAdmin_ 期望的 PolicyAdmin 地址
     * @param redemptionDelay_ 期望的赎回等待时间
     * @param policyDelay_ 期望的策略等待时间
     */
    function _validateExistingAccount(
        GuardedSmartAccount account,
        address owner_,
        address policyAdmin_,
        uint64 redemptionDelay_,
        uint64 policyDelay_
    ) private view {
        require(
            account.owner() == owner_ && account.policyAdmin() == policyAdmin_
                && account.redemptionDelay() == redemptionDelay_
                && IPolicyManager(policyManager).policyDelay(address(account)) == policyDelay_,
            "Existing account configuration mismatch"
        );
    }

    /**
     * @notice 返回账户实现创建字节码的哈希。
     * @return 账户实现创建字节码哈希
     */
    function implementationBytecodeHash() external pure returns (bytes32) {
        return keccak256(type(GuardedSmartAccount).creationCode);
    }
}
