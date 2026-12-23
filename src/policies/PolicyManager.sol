// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {Execution, IERC7579Module} from "../interfaces/AccountInterfaces.sol";
import {IGuardedAccount} from "../interfaces/IGuardedAccount.sol";
import {IPolicyManager} from "../interfaces/IPolicyManager.sol";
import {IAmountLimitPolicy, IFrequencyLimitPolicy, IDenylistPolicy} from "../interfaces/IPolicyModules.sol";
import {IRiskPolicy} from "../interfaces/IRiskPolicy.sol";
import {PolicyTypes} from "../libraries/PolicyTypes.sol";
import {ExecutionDecoder} from "../libraries/ExecutionDecoder.sol";
import {CommonErrors} from "../libraries/CommonErrors.sol";
import {RiskEvents} from "../libraries/RiskEvents.sol";
import {DenylistPolicy} from "./DenylistPolicy.sol";
import {AmountLimitPolicy} from "./AmountLimitPolicy.sol";
import {FrequencyLimitPolicy} from "./FrequencyLimitPolicy.sol";

/// @title PolicyManager
/// @notice 注册账户并按固定顺序编排 denylist、金额和频率策略。
contract PolicyManager is IPolicyManager, RiskEvents {
    error OnlyHook();
    error OnlyPolicyAdmin();
    error PolicyDelayRequired();
    error InvalidHookContext();
    /// @notice 该账户资产已有待生效的限额配置更新，必须先取消或执行后才能重新排队。
    error PolicyUpdatePending();

    /// @notice 策略检查收到的执行列表为空。
    error EmptyExecutionBatch();
    uint256 private constant MODULE_TYPE_HOOK = 4;

    /// @notice PolicyManager 为账户保存的策略账户配置。
    struct PolicyAccountConfig {
        address policyAdmin;
        uint64 policyDelay;
        bool initialized;
    }

    /// @notice 尚未执行的资产策略更新；按本次声明的策略段分别记录，到达 effectiveAt 后仍需显式执行才会生效。
    /// @dev writeAmount / writeFrequency / writeEnabled 决定生效时改写哪些段；未声明的段完全不被触碰。
    struct PendingPolicy {
        bool exists;
        bool writeAmount;
        bool writeFrequency;
        bool writeEnabled;
        bool enabled;
        PolicyTypes.AmountInput amount;
        PolicyTypes.FrequencyInput frequency;
        uint64 effectiveAt;
    }

    /// @notice 尚未执行的 denylist 更新；到达 effectiveAt 后仍需显式执行才会生效。
    struct PendingDenylist {
        bool exists;
        bool denied;
        uint64 effectiveAt;
    }

    /// @notice denylist 策略合约地址。
    address private immutable _denylistPolicy;
    /// @notice 金额策略合约地址。
    address private immutable _amountLimitPolicy;
    /// @notice 频率策略合约地址。
    address private immutable _frequencyLimitPolicy;
    /// @notice 仅允许该共享 Risk Hook 发起账户注册和风控检查。
    address public immutable trustedHook;
    /// @notice 按账户保存 PolicyManager 注册配置。
    mapping(address account => PolicyAccountConfig config) private _accounts;
    /// @notice 按账户和资产保存待生效的策略更新。
    mapping(address account => mapping(address asset => PendingPolicy pending)) private _pendingPolicies;
    /// @notice 按账户和目标地址保存待生效的 denylist 更新。
    mapping(address account => mapping(address target => PendingDenylist pending)) private _pendingDenylist;

    /**
     * @notice 部署并绑定账户使用的三个风险策略及共享 Risk Hook。
     * @param trustedHook_ 系统认可的共享 Risk Hook 地址
     */
    constructor(address trustedHook_) {
        if (trustedHook_ == address(0) || trustedHook_.code.length == 0) {
            revert CommonErrors.InvalidModule(trustedHook_);
        }
        if (!IERC7579Module(trustedHook_).isModuleType(MODULE_TYPE_HOOK)) {
            revert CommonErrors.UnsupportedModuleType(MODULE_TYPE_HOOK);
        }
        trustedHook = trustedHook_;
        _denylistPolicy = address(new DenylistPolicy(address(this)));
        _amountLimitPolicy = address(new AmountLimitPolicy(address(this)));
        _frequencyLimitPolicy = address(new FrequencyLimitPolicy(address(this)));
    }

    modifier onlyHook() {
        if (msg.sender != trustedHook) revert OnlyHook();
        _;
    }

    /**
     * @notice 校验调用者是否为指定账户授权的 PolicyAdmin。
     * @param account 目标智能账户地址
     */
    modifier onlyPolicyAdmin(address account) {
        PolicyAccountConfig storage config = _accounts[account];
        if (!config.initialized || msg.sender != config.policyAdmin) revert OnlyPolicyAdmin();
        _;
    }

    /**
     * @notice 要求该账户资产当前没有待生效的限额配置更新。
     * @dev 防止第二次排队静默替换已经公开可见的待生效配置；需要替换时必须先 cancelLimitPolicyUpdate。
     * @param account 智能账户地址
     * @param asset 风控资产地址
     */
    modifier noPendingPolicyUpdate(address account, address asset) {
        if (_pendingPolicies[account][asset].exists) revert PolicyUpdatePending();
        _;
    }

    /**
     * @notice 返回当前合约绑定的 DenylistPolicy 地址。
     * @return denylistPolicyAddress DenylistPolicy 合约地址
     */
    function denylistPolicy() external view returns (address denylistPolicyAddress) {
        return _denylistPolicy;
    }

    /**
     * @notice 执行当前合约中 amountLimitPolicy 对应的处理。
     * @return 金额策略合约地址
     */
    function amountLimitPolicy() external view returns (address) {
        return _amountLimitPolicy;
    }

    /**
     * @notice 执行当前合约中 frequencyLimitPolicy 对应的处理。
     * @return 频率策略合约地址
     */
    function frequencyLimitPolicy() external view returns (address) {
        return _frequencyLimitPolicy;
    }

    /**
     * @notice 注册账户的 PolicyAdmin 和策略配置，并自动绑定 trustedHook。
     * @param account 智能账户地址
     * @param policyAdmin_ PolicyAdmin 地址
     * @param policyDelay_ 策略更新等待时间
     */
    function registerAccount(address account, address policyAdmin_, uint64 policyDelay_) external override onlyHook {
        if (account == address(0)) revert CommonErrors.InvalidAccount(account);
        if (policyAdmin_ == address(0)) revert CommonErrors.InvalidPolicyAdmin(policyAdmin_);
        if (policyDelay_ == 0) revert PolicyDelayRequired();

        if (account.code.length == 0) revert CommonErrors.InvalidAccount(account);

        require(
            IGuardedAccount(account).riskHook() == trustedHook
                && IGuardedAccount(account).policyManager() == address(this)
                && IGuardedAccount(account).policyAdmin() == policyAdmin_,
            "Account configuration binding mismatch"
        );

        PolicyAccountConfig storage config = _accounts[account];
        require(!config.initialized, "Account is already registered");

        config.policyAdmin = policyAdmin_;
        config.policyDelay = policyDelay_;
        config.initialized = true;

        IRiskPolicy(_denylistPolicy).onAccountInstall(account);
        IRiskPolicy(_amountLimitPolicy).onAccountInstall(account);
        IRiskPolicy(_frequencyLimitPolicy).onAccountInstall(account);

        emit PolicyAccountRegistered(account, policyAdmin_, policyDelay_);
    }

    /**
     * @notice 查询账户是否已在 PolicyManager 中注册。
     * @param account 智能账户地址
     * @return 账户是否已注册
     */
    function isRegistered(address account) external view override returns (bool) {
        return _accounts[account].initialized;
    }

    /**
     * @notice 返回账户绑定的 Risk Hook 地址。
     * @param account 智能账户地址
     * @return 账户绑定的 Hook 地址
     */
    function hookOf(address account) external view override returns (address) {
        return _accounts[account].initialized ? trustedHook : address(0);
    }

    /**
     * @notice 返回账户的 PolicyAdmin 地址。
     * @param account 智能账户地址
     * @return PolicyAdmin 地址
     */
    function policyAdmin(address account) external view override returns (address) {
        return _accounts[account].policyAdmin;
    }

    /**
     * @notice 返回账户策略更新等待时间。
     * @param account 智能账户地址
     * @return policyDelay 账户策略更新等待时间
     */
    function policyDelay(address account) external view override returns (uint64) {
        return _accounts[account].policyDelay;
    }

    /**
     * @notice 按固定顺序检查并更新 denylist、金额窗口和频率窗口状态；任一策略失败则整笔调用回滚。
     * @param account 智能账户地址
     * @param caller 发起账户执行的调用者
     * @param value 账户外层调用携带的原生 ETH 数量，即账户入口的 msg.value，单位为 wei
     * @param mode ERC-7579 execution mode
     * @param executions 待检查的执行列表
     */
    function checkBatch(address account, address caller, uint256 value, bytes32 mode, Execution[] calldata executions)
        external
        override
        onlyHook
    {
        PolicyAccountConfig storage config = _accounts[account];
        if (!config.initialized) revert InvalidHookContext();
        ExecutionDecoder.requireSupported(mode);
        if (executions.length == 0) revert EmptyExecutionBatch();

        for (uint256 i; i < executions.length; ++i) {
            PolicyTypes.RiskContext memory context = ExecutionDecoder.contextFor(account, caller, value, executions[i]);
            IRiskPolicy(_denylistPolicy).check(context);
            IRiskPolicy(_amountLimitPolicy).check(context);
            IRiskPolicy(_frequencyLimitPolicy).check(context);
        }
    }

    /**
     * @notice 为账户排队一项延迟生效的金额限额配置更新。
     * @dev 只写入金额段；频率策略配置和两条策略的启用开关都不会被修改。
     *      若该账户资产已有待生效配置，则 revert PolicyUpdatePending，必须先取消再排队。
     * @param account 智能账户地址
     * @param asset 风控资产地址
     * @param input 金额段配置输入
     */
    function queueAmountPolicyUpdate(address account, address asset, PolicyTypes.AmountInput calldata input)
        external
        override
        onlyPolicyAdmin(account)
        noPendingPolicyUpdate(account, asset)
    {
        _validateAmountInput(input);

        uint64 effectiveAt = _effectiveAt(_accounts[account].policyDelay);
        _pendingPolicies[account][asset] = PendingPolicy({
            exists: true,
            writeAmount: true,
            writeFrequency: false,
            writeEnabled: false,
            enabled: false,
            amount: input,
            frequency: PolicyTypes.FrequencyInput({maxTxCount: 0, windowSeconds: 0}),
            effectiveAt: effectiveAt
        });
        emit PolicyUpdateQueued(
            account, asset, effectiveAt, true, false, false, false, input, PolicyTypes.FrequencyInput(0, 0)
        );
    }

    /**
     * @notice 为账户排队一项延迟生效的频率限额配置更新。
     * @dev 只写入频率段；金额策略配置和两条策略的启用开关都不会被修改。
     *      若该账户资产已有待生效配置，则 revert PolicyUpdatePending，必须先取消再排队。
     * @param account 智能账户地址
     * @param asset 风控资产地址
     * @param input 频率段配置输入
     */
    function queueFrequencyPolicyUpdate(address account, address asset, PolicyTypes.FrequencyInput calldata input)
        external
        override
        onlyPolicyAdmin(account)
        noPendingPolicyUpdate(account, asset)
    {
        _validateFrequencyInput(input);

        uint64 effectiveAt = _effectiveAt(_accounts[account].policyDelay);
        _pendingPolicies[account][asset] = PendingPolicy({
            exists: true,
            writeAmount: false,
            writeFrequency: true,
            writeEnabled: false,
            enabled: false,
            amount: PolicyTypes.AmountInput({maxSingleAmount: 0, maxWindowAmount: 0, windowSeconds: 0}),
            frequency: input,
            effectiveAt: effectiveAt
        });
        emit PolicyUpdateQueued(
            account, asset, effectiveAt, false, true, false, false, PolicyTypes.AmountInput(0, 0, 0), input
        );
    }

    /**
     * @notice 为账户排队一项延迟生效的完整限额配置更新（金额段 + 频率段 + 启用开关）。
     * @dev 该入口是唯一能改写两条策略 enabled 的路径；只调整额度时请使用金额或频率专用入口。
     *      若该账户资产已有待生效配置，则 revert PolicyUpdatePending，必须先取消再排队。
     * @param account 智能账户地址
     * @param asset 风控资产地址
     * @param enabled 是否启用该资产的金额和频率策略；false 表示该资产不再通过风控检查
     * @param amount 金额段配置输入
     * @param frequency 频率段配置输入
     */
    function queueLimitPolicyUpdate(
        address account,
        address asset,
        bool enabled,
        PolicyTypes.AmountInput calldata amount,
        PolicyTypes.FrequencyInput calldata frequency
    ) external override onlyPolicyAdmin(account) noPendingPolicyUpdate(account, asset) {
        _validateAmountInput(amount);
        _validateFrequencyInput(frequency);

        uint64 effectiveAt = _effectiveAt(_accounts[account].policyDelay);
        _pendingPolicies[account][asset] = PendingPolicy({
            exists: true,
            writeAmount: true,
            writeFrequency: true,
            writeEnabled: true,
            enabled: enabled,
            amount: amount,
            frequency: frequency,
            effectiveAt: effectiveAt
        });
        emit PolicyUpdateQueued(account, asset, effectiveAt, true, true, true, enabled, amount, frequency);
    }

    /**
     * @notice 执行已经到达生效时间的限额配置更新，按排队时声明的策略段分别写入。
     * @param account 智能账户地址
     * @param asset 风控资产地址
     */
    function executeLimitPolicyUpdate(address account, address asset) external override onlyPolicyAdmin(account) {
        PendingPolicy memory pending = _pendingPolicies[account][asset];
        require(pending.exists, "No pending policy update");
        // Delayed policy activation intentionally uses the chain timestamp.
        // forge-lint: disable-next-line(block-timestamp)
        require(block.timestamp >= pending.effectiveAt, "Policy update delay has not elapsed");

        if (pending.writeAmount) {
            IAmountLimitPolicy(_amountLimitPolicy).setAmountPolicy(account, asset, pending.amount);
        }
        if (pending.writeFrequency) {
            IFrequencyLimitPolicy(_frequencyLimitPolicy).setFrequencyPolicy(account, asset, pending.frequency);
        }
        if (pending.writeEnabled) {
            IAmountLimitPolicy(_amountLimitPolicy).setAmountEnabled(account, asset, pending.enabled);
            IFrequencyLimitPolicy(_frequencyLimitPolicy).setFrequencyEnabled(account, asset, pending.enabled);
        }

        delete _pendingPolicies[account][asset];
        emit PolicyUpdated(
            account,
            asset,
            pending.writeAmount,
            pending.writeFrequency,
            pending.writeEnabled,
            pending.enabled,
            pending.amount,
            pending.frequency
        );
    }

    /**
     * @notice 取消账户尚未生效的金额和频率限额配置更新。
     * @param account 智能账户地址
     * @param asset 风控资产地址
     */
    function cancelLimitPolicyUpdate(address account, address asset) external override onlyPolicyAdmin(account) {
        require(_pendingPolicies[account][asset].exists, "No pending policy update");
        delete _pendingPolicies[account][asset];
        emit PolicyUpdateCancelled(account, asset);
    }

    /**
     * @notice 立即清空账户对应资产当前窗口的累计金额和交易次数，并按当前 windowSeconds 重新开窗。
     * @dev 不受 policyDelay 约束，是唯一显式的“重开账本”入口；普通限额调整不会清空窗口。
     * @param account 智能账户地址
     * @param asset 风控资产地址
     */
    function resetWindow(address account, address asset) external override onlyPolicyAdmin(account) {
        IAmountLimitPolicy(_amountLimitPolicy).resetWindow(account, asset);
        IFrequencyLimitPolicy(_frequencyLimitPolicy).resetWindow(account, asset);
        // forge-lint: disable-next-line(block-timestamp)
        emit WindowReset(account, asset, uint64(block.timestamp));
    }

    /**
     * @notice 为账户排队一项延迟生效的 denylist 更新。
     * @dev 每个 (account, target) 同时只允许一条待生效更新；已有待生效更新时 revert `PolicyUpdatePending`，
     *      必须先 cancelDenylistPolicyUpdate 再重新排队，避免静默覆盖已公示的生效时间。
     * @param account 智能账户地址
     * @param target 目标地址
     * @param denied 是否将目标列入 denylist
     */
    function queueDenylistPolicyUpdate(address account, address target, bool denied)
        external
        override
        onlyPolicyAdmin(account)
    {
        if (target == address(0)) revert CommonErrors.InvalidTarget(target);
        if (_pendingDenylist[account][target].exists) revert PolicyUpdatePending();

        uint64 effectiveAt = _effectiveAt(_accounts[account].policyDelay);
        _pendingDenylist[account][target] = PendingDenylist({exists: true, denied: denied, effectiveAt: effectiveAt});
        emit DenylistUpdateQueued(account, target, denied, effectiveAt);
    }

    /**
     * @notice 执行已经到达生效时间的 denylist 更新。
     * @param account 智能账户地址
     * @param target 目标地址
     */
    function executeDenylistPolicyUpdate(address account, address target) external override onlyPolicyAdmin(account) {
        PendingDenylist memory pending = _pendingDenylist[account][target];
        require(pending.exists, "No pending denylist update");
        // Delayed denylist activation intentionally uses the chain timestamp.
        // forge-lint: disable-next-line(block-timestamp)
        require(block.timestamp >= pending.effectiveAt, "Denylist update delay has not elapsed");

        IDenylistPolicy(_denylistPolicy).setDenylisted(account, target, pending.denied);
        delete _pendingDenylist[account][target];
        emit DenylistUpdated(account, target, pending.denied);
    }

    /**
     * @notice 取消账户尚未生效的 denylist 更新。
     * @param account 智能账户地址
     * @param target 目标地址
     */
    function cancelDenylistPolicyUpdate(address account, address target) external override onlyPolicyAdmin(account) {
        require(_pendingDenylist[account][target].exists, "No pending denylist update");
        delete _pendingDenylist[account][target];
        emit DenylistUpdateCancelled(account, target);
    }

    /**
     * @notice 读取账户对应资产的金额和频率限额策略配置。
     * @param account 智能账户地址
     * @param asset 风控资产地址
     * @return amountPolicy 金额限额策略配置
     * @return frequencyPolicy 频率限额策略配置
     */
    function assetPolicies(address account, address asset)
        external
        view
        returns (PolicyTypes.AmountPolicy memory amountPolicy, PolicyTypes.FrequencyPolicy memory frequencyPolicy)
    {
        amountPolicy = IAmountLimitPolicy(_amountLimitPolicy).amountPolicy(account, asset);
        frequencyPolicy = IFrequencyLimitPolicy(_frequencyLimitPolicy).frequencyPolicy(account, asset);
    }

    /**
     * @notice 查询账户目标地址是否已列入 denylist。
     * @param account 智能账户地址
     * @param target 目标地址
     * @return denied 目标是否已列入 denylist
     */
    function denylisted(address account, address target) external view returns (bool) {
        return IDenylistPolicy(_denylistPolicy).denylisted(account, target);
    }

    /**
     * @notice 校验金额段配置输入。
     * @param input 金额段配置输入
     */
    function _validateAmountInput(PolicyTypes.AmountInput calldata input) private pure {
        require(input.windowSeconds != 0, "Amount policy window must be greater than zero");
        require(
            input.maxWindowAmount == 0 || input.maxSingleAmount <= input.maxWindowAmount,
            "Single amount limit exceeds window amount limit"
        );
    }

    /**
     * @notice 校验频率段配置输入。
     * @param input 频率段配置输入
     */
    function _validateFrequencyInput(PolicyTypes.FrequencyInput calldata input) private pure {
        require(input.windowSeconds != 0, "Frequency policy window must be greater than zero");
    }

    /**
     * @notice 根据策略等待时间计算更新生效时间。
     * @param delay 等待时间
     * @return effectiveAt 更新生效的时间点
     */
    function _effectiveAt(uint64 delay) private view returns (uint64) {
        uint256 effectiveAt = block.timestamp + delay;
        require(effectiveAt <= type(uint64).max, "Policy effective time exceeds uint64");
        // forge-lint: disable-next-line(unsafe-typecast)
        return uint64(effectiveAt);
    }
}
