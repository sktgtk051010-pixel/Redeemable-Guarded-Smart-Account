// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {IRiskPolicy} from "../interfaces/IRiskPolicy.sol";
import {PolicyTypes} from "../libraries/PolicyTypes.sol";
import {CommonErrors} from "../libraries/CommonErrors.sol";

/// @title FrequencyLimitPolicy
/// @notice 按账户和资产执行固定窗口交易次数限制的风控策略。
contract FrequencyLimitPolicy is IRiskPolicy {
    error OnlyPolicyManager();
    error PolicyMissing(address asset);
    error WindowCountExceeded(address asset, uint256 nextCount, uint256 limit);
    error WindowCountAlreadyExceeded(address asset, uint256 count, uint256 limit);

    /// @notice 负责调用本策略的 PolicyManager 地址。
    address public immutable policyManager;
    /// @notice 按账户和资产保存频率策略与窗口计数。
    mapping(address account => mapping(address asset => PolicyTypes.FrequencyPolicy policy)) private _policies;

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
     * @notice 设置账户对应资产的频率限额配置。
     * @param account 智能账户地址
     * @param asset 风控资产地址
     * @param input 频率段配置输入
     * @dev 只覆盖频率段配置字段，不修改 enabled、windowEnd 和 txCount。
     *      启用开关由独立入口 setFrequencyEnabled 改写，避免调整次数时连带改变资产是否受控。
     *      窗口的到期时刻在开窗时已经固定，次数上限变更立即作用于仍在进行的窗口；
     *      新的 windowSeconds 只影响下一个窗口。需要清空当前窗口时必须显式调用 resetWindow。
     */
    function setFrequencyPolicy(address account, address asset, PolicyTypes.FrequencyInput calldata input)
        external
        onlyPolicyManager
    {
        require(input.windowSeconds != 0, "Frequency policy window must be greater than zero");

        PolicyTypes.FrequencyPolicy storage current = _policies[account][asset];
        current.maxTxCount = input.maxTxCount;
        current.windowSeconds = input.windowSeconds;
    }

    /**
     * @notice 设置账户对应资产的频率策略启用开关。
     * @param account 智能账户地址
     * @param asset 风控资产地址
     * @param enabled 是否启用频率策略；false 表示该资产的转账在检查阶段直接失败
     * @dev 该入口不修改任何窗口状态，也不修改次数上限字段。
     */
    function setFrequencyEnabled(address account, address asset, bool enabled) external onlyPolicyManager {
        _policies[account][asset].enabled = enabled;
    }

    /**
     * @notice 清空账户对应资产当前窗口的交易次数并重新开始计窗。
     * @param account 智能账户地址
     * @param asset 风控资产地址
     * @dev 这是唯一的“重开账本”入口；windowEnd 置零后，下一次检查会按当前 windowSeconds 重新开窗。
     */
    function resetWindow(address account, address asset) external onlyPolicyManager {
        PolicyTypes.FrequencyPolicy storage current = _policies[account][asset];
        current.windowEnd = 0;
        current.txCount = 0;
    }

    /**
     * @notice 读取账户对应资产的频率限额策略配置。
     * @param account 智能账户地址
     * @param asset 风控资产地址
     * @return frequencyPolicy 频率限额策略配置
     */
    function frequencyPolicy(address account, address asset)
        external
        view
        returns (PolicyTypes.FrequencyPolicy memory)
    {
        return _policies[account][asset];
    }

    /**
     * @notice 检查当前交易是否超过窗口次数限制，并在通过后增加当前窗口交易计数。
     * @param context 风险策略检查上下文
     */
    function check(PolicyTypes.RiskContext calldata context) external override onlyPolicyManager {
        PolicyTypes.FrequencyPolicy storage current = _policies[context.account][context.asset];
        if (!current.enabled) revert PolicyMissing(context.asset);
        require(current.windowSeconds != 0, "Frequency policy window is not configured");

        // 与金额窗口一致：到期时刻在开窗时固定，修改配置不会移动当前窗口终点。
        // forge-lint: disable-next-line(block-timestamp)
        if (block.timestamp >= current.windowEnd) {
            current.windowEnd = uint64(block.timestamp) + current.windowSeconds;
            current.txCount = 0;
        }

        // 次数上限被调小到低于已用次数时，当前窗口内不再允许新增交易，直到窗口滚动。
        if (current.txCount > current.maxTxCount) {
            revert WindowCountAlreadyExceeded(context.asset, current.txCount, current.maxTxCount);
        }

        uint256 nextCount = uint256(current.txCount) + 1;
        if (nextCount > current.maxTxCount) {
            revert WindowCountExceeded(context.asset, nextCount, current.maxTxCount);
        }
        require(nextCount <= type(uint32).max, "Frequency policy count exceeds uint32");
        // forge-lint: disable-next-line(unsafe-typecast)
        current.txCount = uint32(nextCount);
    }
}
