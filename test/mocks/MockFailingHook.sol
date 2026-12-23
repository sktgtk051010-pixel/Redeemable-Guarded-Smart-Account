// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {IERC7579Hook} from "../../src/interfaces/AccountInterfaces.sol";
import {IPolicyManager} from "../../src/interfaces/IPolicyManager.sol";

/// @notice 模拟“自身永久失败”的 Risk Hook：安装阶段正常注册账户，其后的每次 preCheck/postCheck 都 revert。
/// @dev 用于验证 Redeemed 之后账户不再依赖 Risk Hook 完成转账。
contract MockFailingHook is IERC7579Hook {
    error HookUnavailable();

    // 提供测试用的辅助接口或模拟调用
    function isModuleType(uint256 moduleTypeId) external pure returns (bool) {
        return moduleTypeId == 4;
    }

    // 安装时把账户注册进 PolicyManager，保证账户初始化流程可通过
    function onInstall(bytes calldata initData) external {
        (address policyManager, address policyAdmin, uint64 policyDelay) =
            abi.decode(initData, (address, address, uint64));
        IPolicyManager(policyManager).registerAccount(msg.sender, policyAdmin, policyDelay);
    }

    // 模拟受保护 Hook：卸载始终失败
    function onUninstall(bytes calldata) external pure {
        require(false, "The protected hook cannot be uninstalled");
    }

    // 模拟 Hook 自身不可用：前置检查始终失败
    function preCheck(address, uint256, bytes calldata) external pure returns (bytes memory) {
        revert HookUnavailable();
    }

    // 模拟 Hook 自身不可用：后置检查始终失败
    function postCheck(bytes calldata) external pure {
        revert HookUnavailable();
    }
}
