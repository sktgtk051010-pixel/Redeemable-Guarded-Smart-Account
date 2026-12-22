// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {IRiskPolicy} from "../interfaces/IRiskPolicy.sol";
import {PolicyTypes} from "../libraries/PolicyTypes.sol";
import {CommonErrors} from "../libraries/CommonErrors.sol";

/// @title AmountLimitPolicy
/// @notice 按账户和资产执行单笔及窗口金额限额的风控策略。
contract AmountLimitPolicy is IRiskPolicy {
    error OnlyPolicyManager();
    error PolicyMissing(address asset);
    error SingleLimitExceeded(address asset, uint256 amount, uint256 limit);
    error WindowAmountExceeded(address asset, uint256 nextAmount, uint256 limit);
    error WindowAlreadyExceeded(address asset, uint256 spent, uint256 limit);

    /// @notice 负责调用本策略的 PolicyManager 地址。
    address public immutable policyManager;
    /// @notice 按账户和资产保存金额策略与窗口累计值。
    mapping(address account => mapping(address asset => PolicyTypes.AmountPolicy policy)) private _policies;

    /**
     * @notice 初始化策略模块并绑定 PolicyManager。
     * @param policyManager_ PolicyManager 地址
     */
    constructor(address policyManager_) {
        if (policyManager_ == address(0)) revert CommonErrors.InvalidPolicyManager(policyManager_);
        policyManager = policyManager_;
    }

    /**
     * @notice 返回负责调用本策略的 PolicyManager 地址。
     * @dev 保留 manager() 作为旧版兼容入口；新代码应使用 policyManager()。
     * @return managerAddress PolicyManager 地址
     */
    function manager() external view returns (address managerAddress) {
        return policyManager;
    }

    modifier onlyPolicyManager() {
        if (msg.sender != policyManager) revert OnlyPolicyManager();
        _;
    }

    /**
     * @notice 执行当前合约中 onAccountInstall 对应的处理。
     * @param account 智能账户地址
     */
    function onAccountInstall(address account) external view override onlyPolicyManager {
        if (account == address(0)) revert CommonErrors.InvalidAccount(account);
    }

    /**
     * @notice 设置账户对应资产的金额限额配置。
     * @param account 智能账户地址
     * @param asset 风控资产地址
     * @param input 金额段配置输入
     * @dev 只覆盖金额段配置字段，不修改 enabled、windowEnd 和 spentInWindow。
     *      启用开关由独立入口 setAmountEnabled 改写，避免调整额度时连带改变资产是否受控。
     *      窗口的到期时刻在开窗时已经固定，限额变更立即作用于仍在进行的窗口；
     *      新的 windowSeconds 只影响下一个窗口。需要清空当前窗口时必须显式调用 resetWindow。
     */
    function setAmountPolicy(address account, address asset, PolicyTypes.AmountInput calldata input)
        external
        onlyPolicyManager
    {
        require(input.windowSeconds != 0, "Amount policy window must be greater than zero");
        require(
            input.maxWindowAmount == 0 || input.maxSingleAmount <= input.maxWindowAmount,
            "Single amount limit exceeds window amount limit"
        );

        PolicyTypes.AmountPolicy storage current = _policies[account][asset];
        current.maxSingleAmount = input.maxSingleAmount;
        current.maxWindowAmount = input.maxWindowAmount;
        current.windowSeconds = input.windowSeconds;
    }

    /**
     * @notice 设置账户对应资产的金额策略启用开关。
     * @param account 智能账户地址
     * @param asset 风控资产地址
     * @param enabled 是否启用金额策略；false 表示该资产的转账在检查阶段直接失败
     * @dev 该入口不修改任何窗口状态，也不修改额度字段。
     */
    function setAmountEnabled(address account, address asset, bool enabled) external onlyPolicyManager {
        _policies[account][asset].enabled = enabled;
    }

    /**
     * @notice 清空账户对应资产当前窗口的累计金额并重新开始计窗。
     * @param account 智能账户地址
     * @param asset 风控资产地址
     * @dev 这是唯一的“重开账本”入口；windowEnd 置零后，下一次检查会按当前 windowSeconds 重新开窗。
     */
    function resetWindow(address account, address asset) external onlyPolicyManager {
        PolicyTypes.AmountPolicy storage current = _policies[account][asset];
        current.windowEnd = 0;
        current.spentInWindow = 0;
    }

    /**
     * @notice 读取账户对应资产的金额限额策略配置。
     * @param account 智能账户地址
     * @param asset 风控资产地址
     * @return amountPolicy 金额限额策略配置
     */
    function amountPolicy(address account, address asset) external view returns (PolicyTypes.AmountPolicy memory) {
        return _policies[account][asset];
    }

    /**
     * @notice 检查执行金额是否满足单笔和窗口限额，并在通过后累计当前窗口金额。
     * @param context 风险策略检查上下文
     */
    function check(PolicyTypes.RiskContext calldata context) external override onlyPolicyManager {
        PolicyTypes.AmountPolicy storage current = _policies[context.account][context.asset];
        if (!current.enabled) revert PolicyMissing(context.asset);
        if (context.amount > current.maxSingleAmount) {
            revert SingleLimitExceeded(context.asset, context.amount, current.maxSingleAmount);
        }
        require(current.windowSeconds != 0, "Amount policy window is not configured");

        // 固定窗口在开窗时就用当时的 windowSeconds 把到期时刻固定下来；
        // 之后修改 windowSeconds 或限额都不会移动当前窗口的终点。
        // forge-lint: disable-next-line(block-timestamp)
        if (block.timestamp >= current.windowEnd) {
            current.windowEnd = uint64(block.timestamp) + current.windowSeconds;
            current.spentInWindow = 0;
        }

        // 限额被调小到低于已用值时，当前窗口内不再允许新增支出，直到窗口滚动。
        if (current.spentInWindow > current.maxWindowAmount) {
            revert WindowAlreadyExceeded(context.asset, current.spentInWindow, current.maxWindowAmount);
        }

        uint256 nextAmount = uint256(current.spentInWindow) + context.amount;
        if (nextAmount > current.maxWindowAmount) {
            revert WindowAmountExceeded(context.asset, nextAmount, current.maxWindowAmount);
        }
        require(nextAmount <= type(uint128).max, "Amount policy total exceeds uint128");
        // forge-lint: disable-next-line(unsafe-typecast)
        current.spentInWindow = uint128(nextAmount);
    }
}
