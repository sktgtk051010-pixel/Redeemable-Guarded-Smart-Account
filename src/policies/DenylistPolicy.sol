// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {IRiskPolicy} from "../interfaces/IRiskPolicy.sol";
import {PolicyTypes} from "../libraries/PolicyTypes.sol";
import {CommonErrors} from "../libraries/CommonErrors.sol";

/// @title DenylistPolicy
/// @notice 按账户隔离目标地址 denylist 的风控策略。
contract DenylistPolicy is IRiskPolicy {
    error OnlyPolicyManager();
    error BlacklistedTarget(address target);
    error BlacklistedAsset(address asset);
    error BlacklistedRecipient(address recipient);

    /// @notice 负责调用本策略的 PolicyManager 地址。
    address public immutable policyManager;
    /// @notice 按账户和目标地址记录 denylist 状态。
    mapping(address account => mapping(address target => bool denied)) private _denied;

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
     * @notice 设置账户目标地址的 denylist 状态。
     * @param account 智能账户地址
     * @param target 目标地址
     * @param denied 是否将目标列入 denylist
     */
    function setDenylisted(address account, address target, bool denied) external onlyPolicyManager {
        if (account == address(0)) revert CommonErrors.InvalidAccount(account);
        if (target == address(0)) revert CommonErrors.InvalidTarget(target);
        _denied[account][target] = denied;
    }

    /**
     * @notice 查询账户目标地址是否已列入 denylist。
     * @param account 智能账户地址
     * @param target 目标地址
     * @return denied 目标是否已列入 denylist
     */
    function denylisted(address account, address target) external view returns (bool denied) {
        return _denied[account][target];
    }

    /**
     * @notice 检查执行上下文是否满足当前风险策略。
     * @param context 风险策略检查上下文
     */
    function check(PolicyTypes.RiskContext calldata context) external view override onlyPolicyManager {
        if (_denied[context.account][context.target]) revert BlacklistedTarget(context.target);
        if (_denied[context.account][context.asset]) revert BlacklistedAsset(context.asset);
        if (_denied[context.account][context.recipient]) revert BlacklistedRecipient(context.recipient);
    }
}
