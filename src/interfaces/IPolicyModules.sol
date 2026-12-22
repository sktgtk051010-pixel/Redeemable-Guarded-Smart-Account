// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {IRiskPolicy} from "./IRiskPolicy.sol";
import {PolicyTypes} from "../libraries/PolicyTypes.sol";

/// @title IAmountLimitPolicy
/// @notice AmountLimitPolicy 的账户资产策略配置接口。
interface IAmountLimitPolicy is IRiskPolicy {
    /**
     * @notice 设置账户对应资产的金额限额策略。
     * @param account 智能账户地址
     * @param asset 风控资产地址
     * @param input 新的策略配置输入
     */
    function setAmountPolicy(address account, address asset, PolicyTypes.PolicyInput calldata input) external;

    /**
     * @notice 清空账户对应资产当前窗口的累计金额并重新开始计窗。
     * @param account 智能账户地址
     * @param asset 风控资产地址
     */
    function resetWindow(address account, address asset) external;

    /**
     * @notice 读取账户对应资产的金额限额策略配置。
     * @param account 智能账户地址
     * @param asset 风控资产地址
     * @return amountPolicy 金额限额策略配置
     */
    function amountPolicy(address account, address asset)
        external
        view
        returns (PolicyTypes.AmountPolicy memory amountPolicy);
}

/// @title IFrequencyLimitPolicy
/// @notice FrequencyLimitPolicy 的账户资产策略配置接口。
interface IFrequencyLimitPolicy is IRiskPolicy {
    /**
     * @notice 设置账户对应资产的频率限额策略。
     * @param account 智能账户地址
     * @param asset 风控资产地址
     * @param input 新的策略配置输入
     */
    function setFrequencyPolicy(address account, address asset, PolicyTypes.PolicyInput calldata input) external;

    /**
     * @notice 清空账户对应资产当前窗口的交易次数并重新开始计窗。
     * @param account 智能账户地址
     * @param asset 风控资产地址
     */
    function resetWindow(address account, address asset) external;

    /**
     * @notice 读取账户对应资产的频率限额策略配置。
     * @param account 智能账户地址
     * @param asset 风控资产地址
     * @return frequencyPolicy 频率限额策略配置
     */
    function frequencyPolicy(address account, address asset)
        external
        view
        returns (PolicyTypes.FrequencyPolicy memory frequencyPolicy);
}

/// @title IDenylistPolicy
/// @notice DenylistPolicy 的账户目标地址状态接口。
interface IDenylistPolicy is IRiskPolicy {
    /**
     * @notice 设置账户目标地址的 denylist 状态。
     * @param account 智能账户地址
     * @param target 目标地址
     * @param denied 是否将目标列入 denylist
     */
    function setDenylisted(address account, address target, bool denied) external;

    /**
     * @notice 查询账户目标地址是否已列入 denylist。
     * @param account 智能账户地址
     * @param target 目标地址
     * @return denied 目标是否已列入 denylist
     */
    function denylisted(address account, address target) external view returns (bool denied);
}
