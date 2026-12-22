// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {Execution} from "./AccountInterfaces.sol";
import {PolicyTypes} from "../libraries/PolicyTypes.sol";

/// @title IPolicyManager
/// @notice 账户策略注册、延迟更新和批量检查接口。
interface IPolicyManager {
    /**
     * @notice 返回本 PolicyManager 信任的共享 Risk Hook 地址。
     * @return trustedHook 受信任的 Risk Hook 地址
     */
    function trustedHook() external view returns (address trustedHook);

    /**
     * @notice 注册账户的 PolicyAdmin 和策略配置，并自动绑定 trustedHook。
     * @param account 智能账户地址
     * @param policyAdmin PolicyAdmin 地址
     * @param policyDelay 策略更新等待时间
     */
    function registerAccount(address account, address policyAdmin, uint64 policyDelay) external;

    /**
     * @notice 查询账户是否已在 PolicyManager 中注册。
     * @param account 智能账户地址
     * @return 账户是否已注册
     */
    function isRegistered(address account) external view returns (bool);

    /**
     * @notice 返回账户绑定的 Risk Hook 地址。
     * @param account 智能账户地址
     * @return 账户绑定的 Hook 地址
     */
    function hookOf(address account) external view returns (address);

    /**
     * @notice 返回账户的 PolicyAdmin 地址。
     * @param account 智能账户地址
     * @return PolicyAdmin 地址
     */
    function policyAdmin(address account) external view returns (address);

    /**
     * @notice 返回账户策略更新等待时间。
     * @param account 智能账户地址
     * @return policyDelay 账户策略更新等待时间
     */
    function policyDelay(address account) external view returns (uint64);

    /**
     * @notice 按固定顺序检查并更新 denylist、金额窗口和频率窗口状态；任一策略失败则整笔调用回滚。
     * @param account 智能账户地址
     * @param caller 发起账户执行的调用者
     * @param value 账户外层调用携带的原生 ETH 数量，即账户入口的 msg.value，单位为 wei
     * @param mode ERC-7579 execution mode
     * @param executions 待检查的执行列表
     */
    function checkBatch(address account, address caller, uint256 value, bytes32 mode, Execution[] calldata executions)
        external;

    /**
     * @notice 为账户排队一项延迟生效的金额限额配置更新（只写金额段）。
     * @param account 智能账户地址
     * @param asset 风控资产地址
     * @param input 金额段配置输入
     */
    function queueAmountPolicyUpdate(address account, address asset, PolicyTypes.AmountInput calldata input) external;

    /**
     * @notice 为账户排队一项延迟生效的频率限额配置更新（只写频率段）。
     * @param account 智能账户地址
     * @param asset 风控资产地址
     * @param input 频率段配置输入
     */
    function queueFrequencyPolicyUpdate(address account, address asset, PolicyTypes.FrequencyInput calldata input)
        external;

    /**
     * @notice 为账户排队一项延迟生效的完整限额配置更新（金额段 + 频率段 + 启用开关）。
     * @dev 这是唯一能改写两条策略 enabled 的入口；只调整额度时应使用金额或频率专用入口。
     * @param account 智能账户地址
     * @param asset 风控资产地址
     * @param enabled 是否启用该资产的金额和频率策略
     * @param amount 金额段配置输入
     * @param frequency 频率段配置输入
     */
    function queueLimitPolicyUpdate(
        address account,
        address asset,
        bool enabled,
        PolicyTypes.AmountInput calldata amount,
        PolicyTypes.FrequencyInput calldata frequency
    ) external;

    /**
     * @notice 执行已经到达生效时间的限额配置更新，按排队时声明的策略段分别写入。
     * @param account 智能账户地址
     * @param asset 风控资产地址
     */
    function executeLimitPolicyUpdate(address account, address asset) external;

    /**
     * @notice 取消账户尚未生效的限额配置更新。
     * @param account 智能账户地址
     * @param asset 风控资产地址
     */
    function cancelLimitPolicyUpdate(address account, address asset) external;

    /**
     * @notice 立即清空账户对应资产当前窗口的累计金额和交易次数，并按当前 windowSeconds 重新开窗。
     * @dev 该函数不受 policyDelay 约束，是唯一显式的“重开账本”入口；普通限额调整不清空窗口。
     * @param account 智能账户地址
     * @param asset 风控资产地址
     */
    function resetWindow(address account, address asset) external;

    /**
     * @notice 为账户排队一项延迟生效的 denylist 更新。
     * @param account 智能账户地址
     * @param target 目标地址
     * @param denied 是否将目标列入 denylist
     */
    function queueDenylistPolicyUpdate(address account, address target, bool denied) external;

    /**
     * @notice 执行已经到达生效时间的 denylist 更新。
     * @param account 智能账户地址
     * @param target 目标地址
     */
    function executeDenylistPolicyUpdate(address account, address target) external;

    /**
     * @notice 取消账户尚未生效的 denylist 更新。
     * @param account 智能账户地址
     * @param target 目标地址
     */
    function cancelDenylistPolicyUpdate(address account, address target) external;
}
