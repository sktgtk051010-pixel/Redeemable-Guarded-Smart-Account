// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

/// @notice 供部署和验证脚本共用的失败即拒绝校验。
library DeploymentValidator {
    /**
     * @notice 校验地址参数非零。
     * @param target 待校验地址
     * @param name 环境变量或地址配置名称
     */
    function requireAddress(address target, string memory name) internal pure {
        require(target != address(0), string.concat("Required address missing: ", name));
    }

    /**
     * @notice 校验地址非零且目标地址包含合约代码。
     * @param target 待校验地址
     * @param name 环境变量或地址配置名称
     */
    function requireCode(address target, string memory name) internal view {
        requireAddress(target, name);
        require(target.code.length != 0, string.concat("Contract code missing: ", name));
    }

    /**
     * @notice 校验数值参数非零。
     * @param value 待校验数值
     * @param name 环境变量或地址配置名称
     */
    function requireNonZero(uint256 value, string memory name) internal pure {
        require(value != 0, string.concat("Value out of range: ", name));
    }
}
