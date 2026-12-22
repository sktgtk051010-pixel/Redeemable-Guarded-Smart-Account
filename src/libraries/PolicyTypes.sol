// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

/// @title PolicyTypes
/// @notice 账户、PolicyManager 和策略模块共享的数据类型。
library PolicyTypes {
    /**
     * @notice 描述风险检查所面对的受支持调用类型
     * @dev 枚举成员的数值顺序与 ExecutionDecoder 生成的上下文保持一致
     * @dev NativeTransfer 表示原生 ETH 转账；ERC20Transfer 表示 ERC-20 token 转账。
     */
    enum CallKind {
        NativeTransfer,
        ERC20Transfer
    }

    /**
     * @notice 描述智能账户赎回流程的状态机状态
     * @dev RedemptionPending 表示仍在等待时间锁；Redeemable 表示已经成熟但尚未完成；Redeemed 表示赎回已完成且不可恢复
     * @dev Active 表示账户正常运行；四个成员按赎回状态机的底层数值顺序定义
     */
    enum RedemptionState {
        Active,
        RedemptionPending,
        Redeemable,
        Redeemed
    }

    /**
     * @notice 金额策略的配置输入
     * @dev 只描述金额段字段，提交后仅写入金额策略；窗口到期时刻和累计金额由策略合约维护。
     *      该结构体不含 enabled：是否启用由 PolicyManager 的整体配置入口单独提交，避免调整额度时改写开关。
     * @param maxSingleAmount 单笔交易允许的最大金额，单位为对应资产的最小单位
     * @param maxWindowAmount 一个时间窗口内允许的最大累计金额，单位为对应资产的最小单位
     * @param windowSeconds 下一个金额窗口使用的长度，单位为秒；当前窗口长度在开窗时已固定
     */
    struct AmountInput {
        uint128 maxSingleAmount;
        uint128 maxWindowAmount;
        uint32 windowSeconds;
    }

    /**
     * @notice 频率策略的配置输入
     * @dev 只描述频率段字段，提交后仅写入频率策略；窗口到期时刻和交易次数由策略合约维护。
     *      该结构体不含 enabled：是否启用由 PolicyManager 的整体配置入口单独提交，避免调整次数时改写开关。
     * @param maxTxCount 一个时间窗口内允许的最大交易次数
     * @param windowSeconds 下一个频率窗口使用的长度，单位为秒；当前窗口长度在开窗时已固定
     */
    struct FrequencyInput {
        uint32 maxTxCount;
        uint32 windowSeconds;
    }

    /**
     * @notice 按智能账户和资产记录金额限额策略及其窗口累计状态
     * @dev 配置与统计值按账户、资产隔离；asset 为 address(0) 时表示原生 ETH
     * @param enabled 是否启用金额策略
     * @param maxSingleAmount 单笔交易允许的最大金额，单位为对应资产的最小单位
     * @param maxWindowAmount 一个时间窗口内允许的最大累计金额，单位为对应资产的最小单位
     * @param windowSeconds 下一个金额窗口使用的长度，单位为秒；当前窗口长度在开窗时已固定
     * @param windowEnd 当前金额窗口的到期时间戳；0 表示尚未开窗，下一次检查时开窗
     * @param spentInWindow 当前窗口已经累计的金额，单位为对应资产的最小单位
     */
    struct AmountPolicy {
        bool enabled;
        uint128 maxSingleAmount;
        uint128 maxWindowAmount;
        uint32 windowSeconds;
        uint64 windowEnd;
        uint128 spentInWindow;
    }

    /**
     * @notice 按智能账户和资产记录频率限额策略及其窗口计数状态
     * @dev 配置与计数值按账户、资产隔离；asset 为 address(0) 时表示原生 ETH
     * @param enabled 是否启用频率策略
     * @param maxTxCount 一个时间窗口内允许的最大交易次数
     * @param windowSeconds 下一个频率窗口使用的长度，单位为秒；当前窗口长度在开窗时已固定
     * @param windowEnd 当前频率窗口的到期时间戳；0 表示尚未开窗，下一次检查时开窗
     * @param txCount 当前窗口已经执行的交易次数
     */
    struct FrequencyPolicy {
        bool enabled;
        uint32 maxTxCount;
        uint32 windowSeconds;
        uint64 windowEnd;
        uint32 txCount;
    }

    /**
     * @notice 由 ExecutionDecoder 解析生成并交给策略检查的单次执行上下文
     * @dev 字段描述的是账户实际尝试执行的调用；amount 为资产数量，value 为账户外层调用携带的原生 ETH 数量
     * @param account 发起本次执行的智能账户地址
     * @param caller 触发账户执行的原始调用者地址
     * @param target 账户将要调用的目标合约地址
     * @param asset 本次调用涉及的资产地址，address(0) 表示原生 ETH
     * @param recipient ERC-20 转账的接收方，或原生 ETH 转账的接收方
     * @param amount 本次转移的资产数量，单位为对应资产的最小单位
     * @param value 账户外层调用携带的原生 ETH 数量，即账户入口的 msg.value，单位为 wei
     * @param selector 目标调用的函数选择器
     * @param kind 本次调用对应的受支持调用类型
     */
    struct RiskContext {
        address account;
        address caller;
        address target;
        address asset;
        address recipient;
        uint256 amount;
        uint256 value;
        bytes4 selector;
        CallKind kind;
    }
}
