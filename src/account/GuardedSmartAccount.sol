// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {
    IEntryPointV07,
    IAccountExecute,
    IERC1271,
    IERC7579Account,
    IERC7579Hook,
    IERC7579Module,
    IERC7579Validator,
    IOwnerValidator,
    Execution,
    PackedUserOperation
} from "../interfaces/AccountInterfaces.sol";
import {IGuardedAccount} from "../interfaces/IGuardedAccount.sol";
import {IRiskControlHook} from "../interfaces/IRiskControlHook.sol";
import {IPolicyManager} from "../interfaces/IPolicyManager.sol";
import {PolicyTypes} from "../libraries/PolicyTypes.sol";
import {ExecutionDecoder} from "../libraries/ExecutionDecoder.sol";
import {CommonErrors} from "../libraries/CommonErrors.sol";
import {RiskEvents} from "../libraries/RiskEvents.sol";
import {EntryPointConfig} from "../libraries/EntryPointConfig.sol";
import {AccountExecutionGuard} from "./AccountExecutionGuard.sol";
import {ModuleLifecycleGuard} from "../governance/ModuleLifecycleGuard.sol";
import {RedemptionManager} from "../redemption/RedemptionManager.sol";

/// @title GuardedSmartAccount
/// @notice 采用 ERC-4337 v0.7 形状和 ERC-7579 模块模型的可赎回风控智能账户。
contract GuardedSmartAccount is
    IGuardedAccount,
    IERC1271,
    AccountExecutionGuard,
    ModuleLifecycleGuard,
    RedemptionManager
{
    error InvalidInitializer(address initializer);
    error OnlyInitializer();
    error InvalidOwner(address owner);
    error AccountNotRegistered(address account);
    error OnlyEntryPoint();
    error InvalidUserOperation();
    error PrefundPaymentFailed();
    error UnsupportedUserOpCallData();
    error UnsupportedExecutor(address caller);
    error ExecutorCannotCallAccount();
    error ExecutorDisabledAfterRedemption();
    error PolicyDelayRequired();

    /// @notice 允许验证和执行 UserOperation 的 EntryPoint。
    IEntryPointV07 public immutable entryPoint;
    /// @notice 仅允许执行一次 initialize 的工厂或初始化器地址。
    address public immutable initializer;

    /// @notice 账户 Owner 地址。
    address private _owner;
    /// @notice 负责延迟配置策略的 PolicyAdmin 地址。
    address private _policyAdmin;
    /// @notice 当前账户 Validator 地址。
    address private _validator;
    /// @notice 账户绑定的强制 Risk Hook 地址。
    address private _riskHook;
    /// @notice 账户绑定的 PolicyManager 地址。
    address private _policyManager;
    /// @notice 账户是否已经完成初始化。
    bool private _initialized;
    /// @notice 按模块类型和模块地址记录安装状态。
    mapping(uint256 moduleTypeId => mapping(address module => bool installed)) private _installed;

    /**
     * @notice 初始化账户并绑定项目锁定的 canonical EntryPoint 与初始化器。
     * @param entryPoint_ EntryPoint 地址
     * @param initializer_ 允许执行初始化的地址
     */
    constructor(address entryPoint_, address initializer_) {
        if (entryPoint_ == address(0)) revert CommonErrors.InvalidEntryPoint(entryPoint_);
        if (initializer_ == address(0)) revert InvalidInitializer(initializer_);
        EntryPointConfig.requireCanonicalV07(entryPoint_);
        entryPoint = IEntryPointV07(entryPoint_);
        initializer = initializer_;
    }

    modifier onlyOwnerOrSelf() {
        _requireModuleLifecycleCaller(msg.sender);
        _;
    }

    /**
     * @notice 初始化账户所有者、模块、策略管理器和赎回时间锁。
     * @param owner_ Owner 地址
     * @param policyAdmin_ PolicyAdmin 地址
     * @param validator_ Validator 模块地址
     * @param riskHook_ Risk Hook 模块地址
     * @param policyManager_ PolicyManager 地址
     * @param redemptionDelay_ 赎回等待时间
     * @param policyDelay_ 策略更新等待时间
     * @param validatorData Validator 安装初始化数据
     */
    function initialize(
        address owner_,
        address policyAdmin_,
        address validator_,
        address riskHook_,
        address policyManager_,
        uint64 redemptionDelay_,
        uint64 policyDelay_,
        bytes calldata validatorData
    ) external override {
        if (msg.sender != initializer) revert OnlyInitializer();
        if (_initialized) revert CommonErrors.AlreadyInitialized(address(this));
        if (owner_ == address(0)) revert InvalidOwner(owner_);
        if (policyAdmin_ == address(0)) revert CommonErrors.InvalidPolicyAdmin(policyAdmin_);
        if (validator_ == address(0)) revert CommonErrors.InvalidModule(validator_);
        if (riskHook_ == address(0)) revert CommonErrors.InvalidModule(riskHook_);
        if (policyManager_ == address(0)) revert CommonErrors.InvalidPolicyManager(policyManager_);
        if (redemptionDelay_ == 0) revert RedemptionDelayRequired();
        if (policyDelay_ == 0) revert PolicyDelayRequired();
        if (!IERC7579Module(validator_).isModuleType(MODULE_TYPE_VALIDATOR)) {
            revert CommonErrors.UnsupportedModuleType(MODULE_TYPE_VALIDATOR);
        }
        if (!IERC7579Module(riskHook_).isModuleType(MODULE_TYPE_HOOK)) {
            revert CommonErrors.UnsupportedModuleType(MODULE_TYPE_HOOK);
        }
        address trustedHook = IPolicyManager(policyManager_).trustedHook();
        if (trustedHook != riskHook_) {
            revert CommonErrors.TrustedHookMismatch(policyManager_, riskHook_, trustedHook);
        }

        bytes memory validatorInitData = validatorData.length == 0 ? abi.encode(owner_) : validatorData;
        if (validatorInitData.length != 32 || abi.decode(validatorInitData, (address)) != owner_) {
            revert CommonErrors.InvalidInitializationData();
        }

        _initialized = true;
        _owner = owner_;
        _policyAdmin = policyAdmin_;
        _validator = validator_;
        _riskHook = riskHook_;
        _policyManager = policyManager_;

        _configureRedemption(redemptionDelay_);
        IERC7579Validator(validator_).onInstall(validatorInitData);
        IERC7579Hook(riskHook_).onInstall(abi.encode(policyManager_, policyAdmin_, policyDelay_));

        if (!IPolicyManager(policyManager_).isRegistered(address(this))) {
            revert AccountNotRegistered(address(this));
        }
        require(IPolicyManager(policyManager_).hookOf(address(this)) == riskHook_, "Account hook binding mismatch");

        _installed[MODULE_TYPE_VALIDATOR][validator_] = true;
        _installed[MODULE_TYPE_HOOK][riskHook_] = true;
        emit AccountInitialized(address(this), owner_, validator_, riskHook_, policyManager_, policyAdmin_);
        emit ModuleInstalled(MODULE_TYPE_VALIDATOR, validator_);
        emit ModuleInstalled(MODULE_TYPE_HOOK, riskHook_);
    }

    /**
     * @notice 查询账户是否已完成初始化。
     * @return 账户是否已完成初始化
     */
    function initialized() external view returns (bool) {
        return _initialized;
    }

    /**
     * @notice 返回账户 Owner 地址。
     * @return 账户 Owner 地址
     */
    function owner() public view override returns (address) {
        return _owner;
    }

    /**
     * @notice 返回账户的 PolicyAdmin 地址。
     * @return PolicyAdmin 地址
     */
    function policyAdmin() external view override returns (address) {
        return _policyAdmin;
    }

    /**
     * @notice 返回账户当前 Validator 地址。
     * @return 当前 Validator 地址
     */
    function validator() public view override returns (address) {
        return _validator;
    }

    /**
     * @notice 返回账户绑定的 Risk Hook 地址。
     * @return Risk Hook 地址
     */
    function riskHook() public view override returns (address) {
        return _riskHook;
    }

    /**
     * @notice 返回账户绑定的 PolicyManager 地址。
     * @return PolicyManager 地址
     */
    function policyManager() external view override returns (address) {
        return _policyManager;
    }

    /**
     * @notice 返回账户赎回状态以及可成熟时间。
     * @return state 当前赎回状态
     * @return redeemAfter 赎回可成熟的时间点
     */
    function redemptionState()
        public
        view
        override(RedemptionManager, IGuardedAccount)
        returns (PolicyTypes.RedemptionState state, uint64 redeemAfter)
    {
        return RedemptionManager.redemptionState();
    }

    /**
     * @notice 返回账户当前赎回状态的紧凑数值。
     * @dev 仅供 RiskControlHook 判断是否进入 Redeemed 旁路；完整状态请使用 redemptionState()。
     * @return redemptionStateCode 当前赎回状态编号
     */
    function riskState() public view override(RedemptionManager, IGuardedAccount) returns (uint8 redemptionStateCode) {
        return RedemptionManager.riskState();
    }

    /**
     * @notice 判断账户是否已进入赎回后的风险策略旁路状态。
     * @return 账户是否已进入风险策略旁路状态
     */
    function isRiskBypassed() public view override(RedemptionManager, IGuardedAccount) returns (bool) {
        return RedemptionManager.isRiskBypassed();
    }

    /**
     * @notice 验证 ERC-4337 UserOperation 的调用来源、账户归属和签名，并将 Validator 返回的 validationData 原样交给 EntryPoint。
     * @param userOp ERC-4337 UserOperation
     * @param userOpHash UserOperation 哈希
     * @param missingAccountFunds 账户需要补付给 EntryPoint 的资金
     * @return validationData EntryPoint 使用的验证结果数据
     */
    function validateUserOp(PackedUserOperation calldata userOp, bytes32 userOpHash, uint256 missingAccountFunds)
        external
        payable
        override
        returns (uint256 validationData)
    {
        if (msg.sender != address(entryPoint)) revert OnlyEntryPoint();
        if (!_initialized) revert CommonErrors.NotInitialized(address(this));
        if (userOp.sender != address(this)) revert CommonErrors.InvalidUserOperationSender();
        if (_validator == address(0)) {
            revert InvalidUserOperation();
        }

        validationData = IERC7579Validator(_validator).validateUserOp(userOp, userOpHash);

        if (missingAccountFunds != 0) {
            (bool success,) = payable(msg.sender).call{value: missingAccountFunds}("");
            if (!success) revert PrefundPaymentFailed();
        }
    }

    /**
     * @notice 由 EntryPoint 执行经过账户风控的 UserOperation 调用。
     * @param userOp ERC-4337 UserOperation
     */
    function executeUserOp(PackedUserOperation calldata userOp, bytes32) external payable override {
        if (msg.sender != address(entryPoint)) revert OnlyEntryPoint();
        if (userOp.callData.length < 4) revert UnsupportedUserOpCallData();

        bytes4 selector = bytes4(userOp.callData[0:4]);
        if (selector != IAccountExecute.executeUserOp.selector) revert UnsupportedUserOpCallData();

        (bytes32 mode, bytes memory executionCalldata) = abi.decode(userOp.callData[4:], (bytes32, bytes));
        _executeWithRisk(msg.sender, mode, executionCalldata);
    }

    /**
     * @notice 执行经过 Risk Hook 和策略检查的账户调用。
     * @param mode ERC-7579 execution mode
     * @param executionCalldata 编码后的执行数据
     */
    function execute(bytes32 mode, bytes calldata executionCalldata) external payable override {
        if (!_isExecutionCaller(msg.sender)) revert CommonErrors.Unauthorized(msg.sender);
        _executeWithRisk(msg.sender, mode, executionCalldata);
    }

    /**
     * @notice 执行已安装 Executor 发起的受保护账户调用。
     * @param mode ERC-7579 execution mode
     * @param executionCalldata 编码后的执行数据
     * @return returnData 每个目标调用返回的数据
     */
    function executeFromExecutor(bytes32 mode, bytes calldata executionCalldata)
        external
        payable
        override
        returns (bytes[] memory returnData)
    {
        if (!_installed[MODULE_TYPE_EXECUTOR][msg.sender]) {
            revert UnsupportedExecutor(msg.sender);
        }
        _validateExecutorState();
        returnData = _executeWithRisk(msg.sender, mode, executionCalldata, true);
    }

    /**
     * @notice 检查 Executor 是否仍处于允许执行的账户状态。
     */
    function _validateExecutorState() private view {
        if (isRiskBypassed()) revert ExecutorDisabledAfterRedemption();
    }

    /**
     * @notice 限制 Executor 只能执行普通资产操作，不能进入账户自身的治理路径。
     * @dev 执行列表由 AccountExecutionGuard 在 Hook 前置检查后统一解码并传入。
     * @param executions 已解码的执行列表
     */
    function _validateExecutorExecutions(Execution[] memory executions) internal view override {
        for (uint256 i; i < executions.length; ++i) {
            if (executions[i].target == address(this)) revert ExecutorCannotCallAccount();
        }
    }

    /**
     * @notice 安装并初始化指定 ERC-7579 模块。
     * @param moduleTypeId ERC-7579 模块类型标识
     * @param module 待操作的模块地址
     * @param initData 模块安装初始化数据
     */
    function installModule(uint256 moduleTypeId, address module, bytes calldata initData)
        external
        payable
        override
        onlyOwnerOrSelf
    {
        _validateInstall(moduleTypeId, module);
        if (!IERC7579Module(module).isModuleType(moduleTypeId)) {
            revert CommonErrors.UnsupportedModuleType(moduleTypeId);
        }
        IERC7579Module(module).onInstall(initData);

        _installed[moduleTypeId][module] = true;
        if (moduleTypeId == MODULE_TYPE_VALIDATOR) _validator = module;
        emit ModuleInstalled(moduleTypeId, module);
    }

    /**
     * @notice 卸载指定 ERC-7579 模块并清理其状态。
     * @param moduleTypeId ERC-7579 模块类型标识
     * @param module 待操作的模块地址
     * @param deInitData 模块卸载清理数据
     */
    function uninstallModule(uint256 moduleTypeId, address module, bytes calldata deInitData)
        external
        payable
        override
        onlyOwnerOrSelf
    {
        _validateUninstall(moduleTypeId, module);
        IERC7579Module(module).onUninstall(deInitData);

        delete _installed[moduleTypeId][module];
        if (moduleTypeId == MODULE_TYPE_VALIDATOR && module == _validator) _validator = address(0);
        emit ModuleUninstalled(moduleTypeId, module);
    }

    /**
     * @notice 查询指定 ERC-7579 模块是否已安装。
     * @param moduleTypeId ERC-7579 模块类型标识
     * @param module 待操作的模块地址
     * @return 模块是否已安装
     */
    function isModuleInstalled(uint256 moduleTypeId, address module) public view override returns (bool) {
        return _isInstalled(moduleTypeId, module);
    }

    /**
     * @notice 按 ERC-7579 标准查询指定模块是否已安装。
     * @param moduleTypeId ERC-7579 模块类型编号
     * @param module 模块地址
     * @dev 接口要求保留附加上下文参数，但本账户不需要使用该参数。
     * @return 是否已安装
     */
    function isModuleInstalled(uint256 moduleTypeId, address module, bytes calldata)
        external
        view
        override
        returns (bool)
    {
        return _isInstalled(moduleTypeId, module);
    }

    /**
     * @notice 判断账户是否支持指定 ERC-7579 模块类型。
     * @param moduleTypeId ERC-7579 模块类型编号
     * @return 是否支持
     */
    function supportsModule(uint256 moduleTypeId) external pure override returns (bool) {
        return moduleTypeId == MODULE_TYPE_VALIDATOR || moduleTypeId == MODULE_TYPE_EXECUTOR
            || moduleTypeId == MODULE_TYPE_HOOK;
    }

    /**
     * @notice 返回账户实现标识。
     * @return accountImplementationId 非空且版本化的账户实现标识
     */
    function accountId() external pure override returns (string memory accountImplementationId) {
        return "aa-wallet.guarded-smart-account.1.0.0";
    }

    /**
     * @notice 判断账户是否支持指定的 ERC-7579 execution mode。
     * @param mode ERC-7579 execution mode
     * @return 是否支持指定 execution mode
     */
    function supportsExecutionMode(bytes32 mode) external pure override returns (bool) {
        return ExecutionDecoder.isSupported(mode);
    }

    /**
     * @notice 按照当前账户 Validator 检查 ERC-1271 签名。
     * @param hash 待验证的消息哈希
     * @param signature 待验证的签名数据
     * @return magicValue ERC-1271 签名校验结果
     */
    function isValidSignature(bytes32 hash, bytes calldata signature)
        external
        view
        override(IERC1271, IERC7579Account)
        returns (bytes4 magicValue)
    {
        address validator_ = _validator;
        if (validator_ == address(0)) return bytes4(0xffffffff);
        return IOwnerValidator(validator_).isValidSignatureWithSender(msg.sender, hash, signature);
    }

    /**
     * @notice 返回账户关联的 Risk Hook 地址。
     * @dev 这是 AccountExecutionGuard 要求账户提供的具体实现。
     *      AccountExecutionGuard._executeWithRisk 会通过该函数获取当前账户的 Hook。
     * @return Risk Hook 地址
     */
    function _riskHookAddress() internal view override returns (address) {
        return _riskHook;
    }

    /**
     * @notice 返回账户是否已进入赎回后的风险策略旁路状态。
     * @dev 这是 AccountExecutionGuard 要求账户提供的具体实现。
     *      `_executeWithRisk` 在旁路成立时不再调用 Risk Hook，
     *      因此 Hook 自身不可用不影响已赎回账户完成转账。
     * @return 账户是否已进入风险策略旁路状态
     */
    function _isRiskBypassed() internal view override returns (bool) {
        return RedemptionManager.isRiskBypassed();
    }

    /**
     * @notice 返回模块生命周期治理使用的 Owner 地址。
     * @dev 这是 ModuleLifecycleGuard 要求账户提供的具体实现，
     *      ModuleLifecycleGuard 会通过该函数检查模块管理权限。
     * @return 模块治理使用的 Owner 地址
     */
    function _moduleLifecycleOwner() internal view override returns (address) {
        return _owner;
    }

    /**
     * @notice 返回账户不可移除的受保护 Hook 地址。
     * @dev 这是 ModuleLifecycleGuard 要求账户提供的具体实现，
     *      返回本账户初始化时绑定的 Risk Hook。
     * @return 受保护 Hook 地址
     */
    function _protectedHook() internal view override returns (address) {
        return _riskHook;
    }

    /**
     * @notice 查询指定模块是否已安装。
     * @dev 这是 ModuleLifecycleGuard 要求账户提供的具体实现，
     *      安装和卸载校验会通过该函数读取本账户的模块状态。
     * @param moduleTypeId ERC-7579 模块类型标识
     * @param module 待操作的模块地址
     * @return 模块是否已安装
     */
    function _isInstalled(uint256 moduleTypeId, address module) internal view override returns (bool) {
        return _installed[moduleTypeId][module];
    }

    /**
     * @notice 返回账户当前 Validator 地址。
     * @dev 这是 ModuleLifecycleGuard 要求账户提供的具体实现，
     *      用于判断当前账户是否已经安装 Validator。
     * @return 当前 Validator 地址
     */
    function _currentValidator() internal view override returns (address) {
        return _validator;
    }

    /**
     * @notice 判断调用者是否具有赎回控制权限。
     * @dev 这是 RedemptionManager 要求账户提供的具体实现。
     *      RedemptionManager.onlyRedemptionController 会间接调用本函数。
     *      当前账户允许 Owner 和账户自身控制赎回状态。
     * @param caller 发起赎回操作的调用者
     * @return authorized 调用者是否具有赎回权限
     */
    function _redemptionAuthorized(address caller) internal view override returns (bool) {
        return caller == _owner || caller == address(this);
    }

    /**
     * @notice 判断调用者是否具有账户执行权限。
     * @param caller 发起账户执行的调用者
     * @return 调用者是否具有账户执行权限
     */
    function _isExecutionCaller(address caller) private view returns (bool) {
        return caller == address(entryPoint) || caller == _owner || caller == address(this);
    }

    /**
     * @notice 执行当前合约中 receive 对应的处理。
     */
    receive() external payable {}
}
