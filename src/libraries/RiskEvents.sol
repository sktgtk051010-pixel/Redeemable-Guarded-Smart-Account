// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {PolicyTypes} from "./PolicyTypes.sol";

/// @title RiskEvents
/// @notice 账户、策略和赎回流程共享的事件 ABI；事件仍由实际持有状态的合约发出。
interface RiskEvents {
    // ============================================================
    // Account：账户创建与初始化
    // ============================================================

    /**
     * @notice 智能账户由 Factory 成功创建时触发
     * @param account 新创建的智能账户地址
     * @param owner 账户初始 Owner 地址
     * @param effectiveSalt 工厂结合初始化配置生成的最终 CREATE2 salt
     * @param userNonce 用户选择的账户编号
     */
    event AccountCreated(
        address indexed account, address indexed owner, bytes32 indexed effectiveSalt, uint256 userNonce
    );

    /**
     * @notice 智能账户完成初始化并绑定核心模块时触发
     * @param account 完成初始化的智能账户地址
     * @param owner 账户 Owner 地址
     * @param validator 账户绑定的 Validator 模块地址
     * @param riskHook 账户绑定的风控 Hook 地址
     * @param policyManager 账户使用的 PolicyManager 地址
     * @param policyAdmin 账户策略配置的管理者地址
     */
    event AccountInitialized(
        address indexed account,
        address indexed owner,
        address indexed validator,
        address riskHook,
        address policyManager,
        address policyAdmin
    );

    // ============================================================
    // Module Lifecycle：ERC-7579 模块生命周期
    // ============================================================

    /**
     * @notice 账户成功安装 ERC-7579 模块时触发
     * @param moduleTypeId 已安装模块的 ERC-7579 类型编号
     * @param module 已安装的模块地址
     */
    event ModuleInstalled(uint256 indexed moduleTypeId, address indexed module);

    /**
     * @notice 账户成功卸载 ERC-7579 模块时触发
     * @param moduleTypeId 已卸载模块的 ERC-7579 类型编号
     * @param module 已卸载的模块地址
     */
    event ModuleUninstalled(uint256 indexed moduleTypeId, address indexed module);

    // ============================================================
    // Redemption：账户赎回状态变化
    // ============================================================

    /**
     * @notice 账户发起赎回请求并进入等待期时触发
     * @param redeemAfter 赎回等待期结束的时间戳
     */
    event RedemptionInitiated(uint64 redeemAfter);

    /**
     * @notice 账户取消尚未成熟的赎回请求并恢复为 Active 时触发
     */
    event RedemptionCancelled();

    /**
     * @notice 赎回等待期成熟、账户进入可完成赎回状态时触发
     * @param redeemAfter 本次赎回等待期结束的时间戳
     */
    event RedemptionMatured(uint64 redeemAfter);

    /**
     * @notice 账户完成赎回并进入 Redeemed 状态时触发
     */
    event RedemptionCompleted();

    // ============================================================
    // PolicyManager：账户注册与策略变更
    // ============================================================

    /**
     * @notice 智能账户成功注册风控配置时触发
     * @param account 完成注册的智能账户地址
     * @param policyAdmin 该账户的策略管理者地址
     * @param policyDelay 策略变更所需的等待时间，单位为秒
     */
    event PolicyAccountRegistered(address indexed account, address indexed policyAdmin, uint64 policyDelay);

    /**
     * @notice 资产策略更新请求进入等待队列时触发，尚不表示策略已经生效
     * @dev writeAmount / writeFrequency / writeEnabled 声明本次排队实际写入的策略段；
     *      未声明的段在生效时完全不被触碰，因此调整一条规则不会覆盖另一条规则的配置。
     * @param account 对应的智能账户地址
     * @param asset 被配置策略的资产地址，address(0) 表示原生 ETH
     * @param effectiveAt 本次策略更新可执行的时间戳
     * @param writeAmount 本次是否写入金额段
     * @param writeFrequency 本次是否写入频率段
     * @param writeEnabled 本次是否改写两条策略的启用开关
     * @param enabled 仅在 writeEnabled 为 true 时有效；false 表示该资产不再通过风控检查
     * @param amount 金额段配置，仅在 writeAmount 为 true 时有效
     * @param frequency 频率段配置，仅在 writeFrequency 为 true 时有效
     */
    event PolicyUpdateQueued(
        address indexed account,
        address indexed asset,
        uint64 effectiveAt,
        bool writeAmount,
        bool writeFrequency,
        bool writeEnabled,
        bool enabled,
        PolicyTypes.AmountInput amount,
        PolicyTypes.FrequencyInput frequency
    );

    /**
     * @notice 资产策略更新执行并正式生效时触发
     * @dev 字段含义与 PolicyUpdateQueued 一致，用于区分本次实际改写了哪些策略段。
     * @param account 对应的智能账户地址
     * @param asset 已更新策略的资产地址，address(0) 表示原生 ETH
     * @param writeAmount 本次是否写入金额段
     * @param writeFrequency 本次是否写入频率段
     * @param writeEnabled 本次是否改写两条策略的启用开关
     * @param enabled 仅在 writeEnabled 为 true 时有效；false 表示该资产不再通过风控检查
     * @param amount 金额段配置，仅在 writeAmount 为 true 时有效
     * @param frequency 频率段配置，仅在 writeFrequency 为 true 时有效
     */
    event PolicyUpdated(
        address indexed account,
        address indexed asset,
        bool writeAmount,
        bool writeFrequency,
        bool writeEnabled,
        bool enabled,
        PolicyTypes.AmountInput amount,
        PolicyTypes.FrequencyInput frequency
    );

    /**
     * @notice 尚未执行的资产策略更新请求被取消时触发
     * @param account 对应的智能账户地址
     * @param asset 被取消更新请求的资产地址
     */
    event PolicyUpdateCancelled(address indexed account, address indexed asset);

    /**
     * @notice 账户对应资产的当前窗口被显式清空并重新开窗时触发
     * @param account 对应的智能账户地址
     * @param asset 窗口被重置的资产地址，address(0) 表示原生 ETH
     * @param resetAt 重置发生的链上时间戳，也是新窗口的起点
     */
    event WindowReset(address indexed account, address indexed asset, uint64 resetAt);

    /**
     * @notice denylist 变更请求进入等待队列时触发，尚不表示状态已经生效
     * @param account 对应的智能账户地址
     * @param target 待修改 denylist 状态的目标地址
     * @param denied 生效后是否禁止与该目标地址进行受保护交互
     * @param effectiveAt 本次 denylist 更新可执行的时间戳
     */
    event DenylistUpdateQueued(address indexed account, address indexed target, bool denied, uint64 effectiveAt);

    /**
     * @notice denylist 更新执行并正式生效时触发
     * @param account 对应的智能账户地址
     * @param target denylist 状态已被修改的目标地址
     * @param denied 当前是否禁止与该目标地址进行受保护交互
     */
    event DenylistUpdated(address indexed account, address indexed target, bool denied);

    /**
     * @notice 尚未执行的 denylist 更新请求被取消时触发
     * @param account 对应的智能账户地址
     * @param target 被取消 denylist 更新请求的目标地址
     */
    event DenylistUpdateCancelled(address indexed account, address indexed target);
}
