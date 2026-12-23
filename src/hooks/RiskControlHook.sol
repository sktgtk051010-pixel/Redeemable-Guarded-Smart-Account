// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {Execution, IERC7579Hook, IRiskAccountView} from "../interfaces/AccountInterfaces.sol";
import {IGuardedAccount} from "../interfaces/IGuardedAccount.sol";
import {IRiskControlHook} from "../interfaces/IRiskControlHook.sol";
import {IPolicyManager} from "../interfaces/IPolicyManager.sol";
import {ExecutionDecoder} from "../libraries/ExecutionDecoder.sol";
import {CommonErrors} from "../libraries/CommonErrors.sol";

/// @title RiskControlHook
/// @notice 通过 PolicyManager 调度独立策略的 ERC-7579 风控 Hook。
contract RiskControlHook is IRiskControlHook {
    error OnlyAccount();
    error InvalidHookContext();
    error UnsupportedCallShape(bytes4 selector);

    uint256 public constant MODULE_TYPE_HOOK = 4;
    /// @dev RedemptionState.Redeemed 的紧凑状态编号，用于 Hook 旁路判断。
    uint8 private constant REDEMPTION_STATE_REDEEMED = 3;

    /// @notice Hook 为单个账户保存的策略绑定配置。
    struct HookAccountConfig {
        /// @notice 账户使用的 PolicyManager 地址。
        address policyManager;
        /// @notice Hook 是否已为账户完成安装。
        bool initialized;
    }

    /// @notice 按账户保存 Hook 配置。
    mapping(address account => HookAccountConfig config) private _accounts;

    modifier onlyInitializedAccount() {
        if (!_accounts[msg.sender].initialized) revert CommonErrors.NotInitialized(msg.sender);
        _;
    }

    bytes4 private constant INITIATE_REDEMPTION_SELECTOR = bytes4(keccak256("initiateRedemption()"));
    bytes4 private constant CANCEL_REDEMPTION_SELECTOR = bytes4(keccak256("cancelRedemption()"));
    bytes4 private constant MATURE_REDEMPTION_SELECTOR = bytes4(keccak256("matureRedemption()"));
    bytes4 private constant COMPLETE_REDEMPTION_SELECTOR = bytes4(keccak256("completeRedemption()"));
    bytes4 private constant INSTALL_MODULE_SELECTOR = bytes4(keccak256("installModule(uint256,address,bytes)"));
    bytes4 private constant UNINSTALL_MODULE_SELECTOR = bytes4(keccak256("uninstallModule(uint256,address,bytes)"));

    /**
     * @notice 判断模块是否支持指定的 ERC-7579 模块类型。
     * @param moduleTypeId ERC-7579 模块类型标识
     * @return 是否支持指定模块类型
     */
    function isModuleType(uint256 moduleTypeId) external pure override returns (bool) {
        return moduleTypeId == MODULE_TYPE_HOOK;
    }

    /**
     * @notice 查询指定账户的模块状态是否已初始化。
     * @param account 智能账户地址
     * @return 指定账户是否已初始化
     */
    function isInitialized(address account) external view override returns (bool) {
        return _accounts[account].initialized;
    }

    /**
     * @notice 返回指定账户绑定的 PolicyManager 地址。
     * @param account 智能账户地址
     * @return policyManager 账户绑定的 PolicyManager 地址
     */
    function policyManagerOf(address account) external view override returns (address) {
        return _accounts[account].policyManager;
    }

    /**
     * @notice 为调用账户安装模块并初始化对应状态。
     * @param data 模块安装初始化数据
     */
    function onInstall(bytes calldata data) external override {
        HookAccountConfig storage config = _accounts[msg.sender];
        if (config.initialized) revert CommonErrors.AlreadyInitialized(msg.sender);
        if (data.length != 96) revert CommonErrors.InvalidInitializationData();

        (address policyManager, address policyAdmin, uint64 policyDelay) = abi.decode(data, (address, address, uint64));
        if (policyManager == address(0) || policyAdmin == address(0) || policyDelay == 0) {
            revert CommonErrors.InvalidInitializationData();
        }

        if (msg.sender.code.length == 0) revert OnlyAccount();
        require(IGuardedAccount(msg.sender).riskHook() == address(this), "Risk hook binding mismatch");
        require(IGuardedAccount(msg.sender).policyManager() == policyManager, "PolicyManager binding mismatch");
        require(IGuardedAccount(msg.sender).policyAdmin() == policyAdmin, "PolicyAdmin binding mismatch");

        address trustedHook;
        try IPolicyManager(policyManager).trustedHook() returns (address returnedHook) {
            trustedHook = returnedHook;
        } catch {
            revert CommonErrors.InvalidPolicyManager(policyManager);
        }
        if (trustedHook != address(this)) {
            revert CommonErrors.TrustedHookMismatch(policyManager, address(this), trustedHook);
        }

        IPolicyManager(policyManager).registerAccount(msg.sender, policyAdmin, policyDelay);
        config.policyManager = policyManager;
        config.initialized = true;
    }

    /**
     * @notice 拒绝卸载受保护的 Risk Hook。
     * @dev 本项目的 Risk Hook 生命周期不可移除，因此该函数始终回滚。
     */
    function onUninstall(bytes calldata) external pure override {
        require(false, "The protected hook cannot be uninstalled");
    }

    /**
     * @notice 在账户执行前校验调用上下文并生成 Hook 数据。
     * @param msgSender 账户执行的原始调用者
     * @param value 账户外层调用携带的原生 ETH 数量，即账户入口的 msg.value，单位为 wei
     * @param msgData 编码后的账户执行上下文，当前格式为 abi.encode(mode, executionCalldata)
     * @return hookData 生成的 Hook 校验数据
     */
    function preCheck(address msgSender, uint256 value, bytes calldata msgData)
        external
        override
        onlyInitializedAccount
        returns (bytes memory hookData)
    {
        address account = msg.sender;
        HookAccountConfig storage accountConfig = _accounts[account];

        (bytes32 mode, bytes memory executionCalldata) = abi.decode(msgData, (bytes32, bytes));
        Execution[] memory executions = ExecutionDecoder.decodeMemory(mode, executionCalldata);
        // 纵深防御：账户侧在 Redeemed 后已不再调用本 Hook（见 AccountExecutionGuard._executeWithRisk），
        // 这里保留同判据的旁路，供直接调用 Hook 或旧版本账户使用；两处判据必须始终一致。
        bool bypassed = IRiskAccountView(account).riskState() == REDEMPTION_STATE_REDEEMED;

        if (!bypassed) {
            _checkPolicies(account, accountConfig.policyManager, msgSender, value, mode, executions);
        }

        bytes32 contextHash = keccak256(abi.encode(account, msgSender, value, mode, executionCalldata));
        hookData = abi.encode(account, msgSender, value, mode, executionCalldata, contextHash, bypassed);
    }

    /**
     * @notice 在账户执行后校验 Hook 数据的完整性。
     * @param hookData Hook 前置检查生成的数据
     */
    function postCheck(bytes calldata hookData) external view override onlyInitializedAccount {
        (
            address account,
            address msgSender,
            uint256 value,
            bytes32 mode,
            bytes memory executionCalldata,
            bytes32 contextHash,
            /* bypassed：postCheck 当前不使用 */
        ) = abi.decode(hookData, (address, address, uint256, bytes32, bytes, bytes32, bool));
        if (account != msg.sender) revert InvalidHookContext();

        bytes32 recomputedHash = keccak256(abi.encode(account, msgSender, value, mode, executionCalldata));
        if (contextHash != recomputedHash) revert InvalidHookContext();
    }

    /**
     * @notice 判断调用数据是否属于允许的治理调用。
     * @dev account 为兼容接口而保留的参数；当前实现仅按 calldata 选择器判断。
     * @param callData 待识别的治理调用数据
     * @return 是否满足当前检查条件
     */
    function isGovernanceCall(address, bytes calldata callData) external pure override returns (bool) {
        return _isGovernanceSelector(ExecutionDecoder.selectorCalldata(callData));
    }

    /**
     * @notice 判断一笔执行是否为账户治理 self-call。
     * @param account 智能账户地址
     * @param execution 待判断的执行描述
     * @return 是否为治理 self-call
     */
    function _isGovernanceExecution(address account, Execution memory execution) private pure returns (bool) {
        return execution.target == account && execution.value == 0
            && _isGovernanceSelector(ExecutionDecoder.selectorMemory(execution.callData));
    }

    /**
     * @notice 调用 PolicyManager 检查账户执行的风险策略。
     * @param account 智能账户地址
     * @param policyManager PolicyManager 地址
     * @param msgSender 账户执行的原始调用者
     * @param value 账户外层调用携带的原生 ETH 数量，即账户入口的 msg.value，单位为 wei
     * @param mode ERC-7579 execution mode
     * @param executions 待检查的执行列表
     */
    function _checkPolicies(
        address account,
        address policyManager,
        address msgSender,
        uint256 value,
        bytes32 mode,
        Execution[] memory executions
    ) private {
        uint256 policyCount;
        for (uint256 i; i < executions.length; ++i) {
            if (_isGovernanceExecution(account, executions[i])) continue;
            if (executions[i].target == account) {
                revert UnsupportedCallShape(ExecutionDecoder.selectorMemory(executions[i].callData));
            }
            ++policyCount;
        }

        if (policyCount == 0) return;
        if (policyCount == executions.length) {
            IPolicyManager(policyManager).checkBatch(account, msgSender, value, mode, executions);
            return;
        }

        Execution[] memory policyExecutions = new Execution[](policyCount);
        uint256 cursor;
        for (uint256 i; i < executions.length; ++i) {
            if (_isGovernanceExecution(account, executions[i])) continue;
            policyExecutions[cursor] = executions[i];
            ++cursor;
        }
        IPolicyManager(policyManager).checkBatch(account, msgSender, value, mode, policyExecutions);
    }

    /**
     * @notice 判断 selector 是否属于治理白名单。
     * @param selector 目标调用的函数 selector
     * @return 是否为治理 selector
     */
    function _isGovernanceSelector(bytes4 selector) private pure returns (bool) {
        return selector == INITIATE_REDEMPTION_SELECTOR || selector == CANCEL_REDEMPTION_SELECTOR
            || selector == MATURE_REDEMPTION_SELECTOR || selector == COMPLETE_REDEMPTION_SELECTOR
            || selector == INSTALL_MODULE_SELECTOR || selector == UNINSTALL_MODULE_SELECTOR;
    }
}
