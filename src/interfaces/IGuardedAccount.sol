// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {IERC7579Account, PackedUserOperation} from "./AccountInterfaces.sol";
import {PolicyTypes} from "../libraries/PolicyTypes.sol";

/// @title IGuardedAccount
/// @notice 可赎回刚性风控智能账户的外部接口。
interface IGuardedAccount is IERC7579Account {
    /**
     * @notice 初始化账户所有者、模块、策略管理器和赎回时间锁。
     * @param owner Owner 地址
     * @param policyAdmin PolicyAdmin 地址
     * @param validator Validator 模块地址
     * @param riskHook Risk Hook 模块地址
     * @param policyManager PolicyManager 地址
     * @param redemptionDelay 赎回等待时间
     * @param policyDelay 策略更新等待时间
     * @param validatorData Validator 安装初始化数据
     */
    function initialize(
        address owner,
        address policyAdmin,
        address validator,
        address riskHook,
        address policyManager,
        uint64 redemptionDelay,
        uint64 policyDelay,
        bytes calldata validatorData
    ) external;

    /**
     * @notice 验证 ERC-4337 UserOperation 的调用来源、账户归属和签名。
     * @param userOp ERC-4337 UserOperation
     * @param userOpHash UserOperation 哈希
     * @param missingAccountFunds 账户需要补付给 EntryPoint 的资金
     * @return validationData EntryPoint 使用的验证结果数据
     */
    function validateUserOp(PackedUserOperation calldata userOp, bytes32 userOpHash, uint256 missingAccountFunds)
        external
        payable
        returns (uint256 validationData);

    /**
     * @notice 由 EntryPoint 执行经过账户风控的 UserOperation 调用。
     * @param userOp ERC-4337 UserOperation
     * @param userOpHash UserOperation 哈希
     */
    function executeUserOp(PackedUserOperation calldata userOp, bytes32 userOpHash) external payable;

    /**
     * @notice 安装并初始化指定 ERC-7579 模块。
     * @param moduleTypeId ERC-7579 模块类型标识
     * @param module 待操作的模块地址
     * @param initData 模块安装初始化数据
     */
    function installModule(uint256 moduleTypeId, address module, bytes calldata initData) external payable;

    /**
     * @notice 卸载指定 ERC-7579 模块并清理其状态。
     * @param moduleTypeId ERC-7579 模块类型标识
     * @param module 待操作的模块地址
     * @param deInitData 模块卸载清理数据
     */
    function uninstallModule(uint256 moduleTypeId, address module, bytes calldata deInitData) external payable;

    /**
     * @notice 查询指定 ERC-7579 模块是否已安装。
     * @param moduleTypeId ERC-7579 模块类型标识
     * @param module 待操作的模块地址
     * @return 模块是否已安装
     */
    function isModuleInstalled(uint256 moduleTypeId, address module) external view returns (bool);

    /**
     * @notice 返回账户 Owner 地址。
     * @return 账户 Owner 地址
     */
    function owner() external view returns (address);

    /**
     * @notice 返回账户的 PolicyAdmin 地址。
     * @return PolicyAdmin 地址
     */
    function policyAdmin() external view returns (address);

    /**
     * @notice 返回账户当前 Validator 地址。
     * @return 当前 Validator 地址
     */
    function validator() external view returns (address);

    /**
     * @notice 返回账户绑定的 Risk Hook 地址。
     * @return Risk Hook 地址
     */
    function riskHook() external view returns (address);

    /**
     * @notice 返回账户绑定的 PolicyManager 地址。
     * @return PolicyManager 地址
     */
    function policyManager() external view returns (address);

    /**
     * @notice 返回账户当前赎回状态的紧凑数值。
     * @dev 仅用于 Hook 判断是否进入 Redeemed 旁路；完整状态请使用 redemptionState()。
     * @return redemptionStateCode 当前赎回状态编号
     */
    function riskState() external view returns (uint8 redemptionStateCode);

    /**
     * @notice 返回账户赎回状态以及可成熟时间。
     * @return state 当前赎回状态
     * @return redeemAfter 赎回可成熟的时间点
     */
    function redemptionState() external view returns (PolicyTypes.RedemptionState state, uint64 redeemAfter);

    /**
     * @notice 判断账户是否已进入赎回后的风险策略旁路状态。
     * @return 账户是否已进入风险策略旁路状态
     */
    function isRiskBypassed() external view returns (bool);

    /**
     * @notice 判断账户是否支持指定的 ERC-7579 execution mode。
     * @param mode ERC-7579 execution mode
     * @return 是否支持指定 execution mode
     */
    function supportsExecutionMode(bytes32 mode) external pure returns (bool);
}
