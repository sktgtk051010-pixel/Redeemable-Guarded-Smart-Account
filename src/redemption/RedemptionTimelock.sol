// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

/// @title RedemptionTimelock
/// @notice 为赎回状态机提供时间锁计算和成熟判断的库。
library RedemptionTimelock {
    error RedemptionDelayRequired();
    error TimestampOverflow();

    /**
     * @notice 根据等待时间计算赎回或策略更新的生效时间。
     * @param delay 等待时间
     * @return timestamp 计算得到的生效时间点
     */
    function effectiveAt(uint64 delay) internal view returns (uint64) {
        if (delay == 0) revert RedemptionDelayRequired();
        uint256 end = block.timestamp + delay;
        if (end > type(uint64).max) revert TimestampOverflow();
        // forge-lint: disable-next-line(unsafe-typecast)
        return uint64(end);
    }

    /**
     * @notice 判断时间锁是否已经成熟。
     * @param redeemAfter 赎回可成熟的时间点
     * @return 时间锁是否已经成熟
     */
    function isMature(uint64 redeemAfter) internal view returns (bool) {
        // Maturity is intentionally evaluated against the chain timestamp.
        // forge-lint: disable-next-line(block-timestamp)
        return block.timestamp >= redeemAfter;
    }
}
