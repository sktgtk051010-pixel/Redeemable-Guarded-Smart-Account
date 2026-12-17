// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {GuardedSmartAccount} from "../../src/account/GuardedSmartAccount.sol";
import {
    Execution,
    IAccountExecute,
    IERC1271,
    IERC7579Module,
    IERC7579Validator,
    IOwnerValidator,
    PackedUserOperation
} from "../../src/interfaces/AccountInterfaces.sol";
import {ExecutionDecoder} from "../../src/libraries/ExecutionDecoder.sol";
import {RedemptionTimelock} from "../../src/redemption/RedemptionTimelock.sol";
import {PolicyTypes} from "../../src/libraries/PolicyTypes.sol";

contract MockEntryPoint {
    error InvalidSignature();

    mapping(address => uint256) public nonces;

    event UserOperationHandled(address indexed sender, uint256 indexed nonce, bool success);

    // 提供测试用的辅助接口或模拟调用
    function getUserOpHash(PackedUserOperation calldata userOp) external pure returns (bytes32) {
        return keccak256(abi.encode(userOp.sender, userOp.nonce, userOp.callData, userOp.paymasterAndData));
    }

    // 提供测试用的辅助接口或模拟调用
    function validate(
        GuardedSmartAccount account,
        PackedUserOperation calldata userOp,
        bytes32 userOpHash,
        uint256 missingAccountFunds
    ) external returns (uint256) {
        return account.validateUserOp(userOp, userOpHash, missingAccountFunds);
    }

    // 模拟真实 EntryPoint 对 IAccountExecute 包装和普通账户调用的分派。
    function executeUserOp(GuardedSmartAccount account, bytes calldata callData) external {
        PackedUserOperation memory userOp;
        userOp.sender = address(account);
        userOp.nonce = nonces[address(account)];
        userOp.callData = callData;
        bytes32 userOpHash = this.getUserOpHash(userOp);
        _dispatchUserOp(account, callData, userOp, userOpHash);
    }

    // 直接调用账户的 executeUserOp，仅用于覆盖账户对错误分派的拒绝逻辑。
    function invokeAccountExecuteUserOp(GuardedSmartAccount account, bytes calldata callData) external {
        PackedUserOperation memory userOp;
        userOp.sender = address(account);
        userOp.nonce = nonces[address(account)];
        userOp.callData = callData;
        account.executeUserOp(userOp, this.getUserOpHash(userOp));
    }

    // 提供测试用的辅助接口或模拟调用
    function handleOps(PackedUserOperation[] calldata ops, address payable beneficiary) external {
        for (uint256 i; i < ops.length; ++i) {
            PackedUserOperation calldata userOp = ops[i];
            if (userOp.nonce != nonces[userOp.sender]) require(false, "nonce");
            GuardedSmartAccount account = GuardedSmartAccount(payable(userOp.sender));
            bytes32 userOpHash = this.getUserOpHash(userOp);
            uint256 validationData = account.validateUserOp(userOp, userOpHash, 0);
            // The mock intentionally checks only the low 160-bit aggregator/signature field.
            // forge-lint: disable-next-line(unsafe-typecast)
            if (uint160(validationData) != 0) revert InvalidSignature();
            ++nonces[userOp.sender];
            PackedUserOperation memory userOpCopy = userOp;
            _dispatchUserOp(account, userOp.callData, userOpCopy, userOpHash);
            emit UserOperationHandled(userOp.sender, userOp.nonce, true);
        }
        if (beneficiary != address(0)) {
            (bool success,) = beneficiary.call{value: address(this).balance}("");
            if (!success) require(false, "beneficiary");
        }
    }

    // 接收测试资金
    receive() external payable {}

    // 按真实 EntryPoint 的规则选择账户的标准包装入口或普通 execute 入口。
    function _dispatchUserOp(
        GuardedSmartAccount account,
        bytes calldata callData,
        PackedUserOperation memory userOp,
        bytes32 userOpHash
    ) private {
        if (callData.length >= 4 && bytes4(callData[0:4]) == IAccountExecute.executeUserOp.selector) {
            account.executeUserOp(userOp, userOpHash);
            return;
        }

        if (callData.length >= 4 && bytes4(callData[0:4]) == account.execute.selector) {
            (bytes32 mode, bytes memory executionCalldata) = abi.decode(callData[4:], (bytes32, bytes));
            account.execute(mode, executionCalldata);
            return;
        }

        require(false, "unsupported user op call data");
    }
}

contract MockTarget {
    uint256 public received;
    uint256 public calls;
    bytes public lastData;

    // 提供测试用的辅助接口或模拟调用
    function ping(uint256 value) external payable returns (uint256) {
        calls += 1;
        received += msg.value;
        lastData = msg.data;
        return value + 1;
    }

    // 提供测试用的辅助接口或模拟调用
    function fail() external pure {
        require(false, "target failure");
    }

    // 接收测试资金
    receive() external payable {
        calls += 1;
        received += msg.value;
    }
}

contract MockRevertingTarget {
    // 接收测试资金
    receive() external payable {
        require(false, "target failure");
    }
}

contract MockERC20 {
    enum ReturnMode {
        True,
        False
    }

    mapping(address => uint256) public balanceOf;
    ReturnMode public returnMode;

    // 提供测试用的辅助接口或模拟调用
    function mint(address account, uint256 amount) external {
        balanceOf[account] += amount;
    }

    // 提供测试用的辅助接口或模拟调用
    function setReturnMode(ReturnMode mode) external {
        returnMode = mode;
    }

    // 提供测试用的辅助接口或模拟调用
    function transfer(address to, uint256 amount) external returns (bool) {
        if (returnMode == ReturnMode.False) return false;
        if (balanceOf[msg.sender] < amount) return false;
        balanceOf[msg.sender] -= amount;
        balanceOf[to] += amount;
        return true;
    }
}

contract MockNoReturnToken {
    mapping(address => uint256) public balanceOf;

    // 提供测试用的辅助接口或模拟调用
    function mint(address account, uint256 amount) external {
        balanceOf[account] += amount;
    }

    // 提供测试用的辅助接口或模拟调用
    function transfer(address to, uint256 amount) external {
        if (balanceOf[msg.sender] >= amount) {
            balanceOf[msg.sender] -= amount;
            balanceOf[to] += amount;
        }
    }
}

contract MockMalformedToken {
    // 提供测试用的辅助接口或模拟调用
    function transfer(address, uint256) external pure returns (bytes memory) {
        return bytes("");
    }
}

/// @notice 模拟会在 transfer 内回调智能账户的恶意 ERC-20。
contract MockReentrantToken {
    GuardedSmartAccount public immutable account;
    mapping(address => uint256) public balanceOf;
    bool public reentryAttempted;
    bool public reentrySucceeded;

    /// @notice 绑定本次测试要攻击的智能账户。
    /// @param account_ 目标智能账户
    constructor(GuardedSmartAccount account_) {
        account = account_;
    }

    /// @notice 给测试账户铸造余额。
    /// @param recipient 接收者
    /// @param amount 数量
    function mint(address recipient, uint256 amount) external {
        balanceOf[recipient] += amount;
    }

    /// @notice 尝试回调账户后再完成一笔表面正常的转账。
    /// @dev 回调失败会被吞掉，用于验证账户 caller 检查不会被恶意 Token 绕过。
    function transfer(address recipient, uint256 amount) external returns (bool) {
        reentryAttempted = true;
        try account.execute(bytes32(0), abi.encodePacked(address(this), uint256(0), bytes(""))) {
            reentrySucceeded = true;
        } catch {}

        if (balanceOf[msg.sender] < amount) return false;
        balanceOf[msg.sender] -= amount;
        balanceOf[recipient] += amount;
        return true;
    }
}

/// @notice 模拟支持 ERC-1271 的合约 Owner。
contract MockERC1271Owner is IERC1271 {
    bytes4 public constant MAGICVALUE = 0x1626ba7e;
    bytes4 public constant INVALID = 0xffffffff;

    bytes32 private _validDigest;
    bytes32 private _validSignatureHash;
    bool private _valid;

    /// @notice 配置本次测试允许通过的摘要和签名。
    /// @param digest 允许通过的摘要
    /// @param signature 允许通过的签名数据
    /// @param valid 是否返回 ERC-1271 成功值
    function configure(bytes32 digest, bytes calldata signature, bool valid) external {
        _validDigest = digest;
        _validSignatureHash = keccak256(signature);
        _valid = valid;
    }

    /// @notice 模拟 ERC-1271 合约签名验证。
    /// @param hash 待验证摘要
    /// @param signature 待验证签名
    /// @return magicValue ERC-1271 验证结果
    function isValidSignature(bytes32 hash, bytes calldata signature)
        external
        view
        override
        returns (bytes4 magicValue)
    {
        return _valid && hash == _validDigest && keccak256(signature) == _validSignatureHash ? MAGICVALUE : INVALID;
    }
}

contract MockExecutor is IERC7579Module {
    address public account;

    // 提供测试用的辅助接口或模拟调用
    function isModuleType(uint256 moduleTypeId) external pure returns (bool) {
        return moduleTypeId == 2;
    }

    // 提供测试用的辅助接口或模拟调用
    function onInstall(bytes calldata) external {
        account = msg.sender;
    }

    // 提供测试用的辅助接口或模拟调用
    function onUninstall(bytes calldata) external {
        account = address(0);
    }

    // 提供测试用的辅助接口或模拟调用
    function run(GuardedSmartAccount target, bytes32 mode, bytes calldata executionCalldata) external {
        target.executeFromExecutor(mode, executionCalldata);
    }
}

contract MockFallbackModule is IERC7579Module {
    // 提供测试用的辅助接口或模拟调用
    function isModuleType(uint256 moduleTypeId) external pure returns (bool) {
        return moduleTypeId == 3;
    }

    // 提供测试用的辅助接口或模拟调用
    function onInstall(bytes calldata) external {}

    // 提供测试用的辅助接口或模拟调用
    function onUninstall(bytes calldata) external {}
}

contract MockValidatorModule is IERC7579Module {
    uint256 public constant MODULE_TYPE_VALIDATOR = 1;
    bool public shouldRevert;
    address public account;

    // 提供测试用的辅助接口或模拟调用
    function isModuleType(uint256 moduleTypeId) external pure returns (bool) {
        return moduleTypeId == MODULE_TYPE_VALIDATOR;
    }

    // 提供测试用的辅助接口或模拟调用
    function onInstall(bytes calldata) external {
        if (shouldRevert) require(false, "install");
        account = msg.sender;
    }

    // 提供测试用的辅助接口或模拟调用
    function onUninstall(bytes calldata) external {
        if (shouldRevert) require(false, "uninstall");
        account = address(0);
    }

    // 配置测试模拟合约的失败行为
    function setShouldRevert(bool value) external {
        shouldRevert = value;
    }
}

contract MockValidationDataValidator is IERC7579Validator, IOwnerValidator {
    uint256 public validationData = 1;

    // 提供测试用的辅助接口或模拟调用
    function isModuleType(uint256 moduleTypeId) external pure returns (bool) {
        return moduleTypeId == 1;
    }

    // 提供测试用的辅助接口或模拟调用
    function onInstall(bytes calldata) external {}

    // 提供测试用的辅助接口或模拟调用
    function onUninstall(bytes calldata) external {}

    // 提供测试用的辅助接口或模拟调用
    function setValidationData(uint256 value) external {
        validationData = value;
    }

    // 提供可控的非零验证结果，测试账户将 validationData 透传给 EntryPoint。
    function validateUserOp(PackedUserOperation calldata, bytes32) external view returns (uint256) {
        return validationData;
    }

    // 提供测试用的辅助接口或模拟调用
    function isValidSignature(address, bytes32, bytes calldata) external pure returns (bytes4) {
        return bytes4(0xffffffff);
    }

    // 提供 ERC-7579 标准的带原始调用者签名验证入口。
    function isValidSignatureWithSender(address, bytes32, bytes calldata)
        external
        pure
        override(IERC7579Validator, IOwnerValidator)
        returns (bytes4)
    {
        return bytes4(0xffffffff);
    }
}

contract MockBadModule is IERC7579Module {
    uint256 private immutable moduleType;
    bool public revertOnInstall;
    bool public revertOnUninstall;

    // 初始化测试模拟合约
    constructor(uint256 moduleType_) {
        moduleType = moduleType_;
    }

    // 提供测试用的辅助接口或模拟调用
    function isModuleType(uint256 moduleTypeId) external view returns (bool) {
        return moduleTypeId == moduleType;
    }

    // 提供测试用的辅助接口或模拟调用
    function onInstall(bytes calldata) external view {
        if (revertOnInstall) require(false, "install");
    }

    // 提供测试用的辅助接口或模拟调用
    function onUninstall(bytes calldata) external view {
        if (revertOnUninstall) require(false, "uninstall");
    }

    // 配置测试模拟合约的失败行为
    function setRevertFlags(bool install_, bool uninstall_) external {
        revertOnInstall = install_;
        revertOnUninstall = uninstall_;
    }
}

contract MockReentrantTarget {
    GuardedSmartAccount public account;

    // 初始化测试模拟合约
    constructor(GuardedSmartAccount account_) {
        account = account_;
    }

    // 接收测试资金
    receive() external payable {
        account.execute(bytes32(0), abi.encodePacked(address(this), uint256(0), bytes("")));
    }
}

contract ExecutionDecoderHarness {
    // 提供测试用的辅助接口或模拟调用
    function isSupported(bytes32 mode) external pure returns (bool) {
        return ExecutionDecoder.isSupported(mode);
    }

    // 提供测试用的辅助接口或模拟调用
    function decodeCalldata(bytes32 mode, bytes calldata data)
        external
        pure
        returns (address[] memory targets, uint256[] memory values, bytes[] memory callData)
    {
        return _unpack(ExecutionDecoder.decodeCalldata(mode, data));
    }

    // 提供测试用的辅助接口或模拟调用
    function decodeMemory(bytes32 mode, bytes memory data)
        external
        pure
        returns (address[] memory targets, uint256[] memory values, bytes[] memory callData)
    {
        return _unpack(ExecutionDecoder.decodeMemory(mode, data));
    }

    // 提供测试所需的辅助处理
    function _unpack(Execution[] memory executions)
        private
        pure
        returns (address[] memory targets, uint256[] memory values, bytes[] memory callData)
    {
        targets = new address[](executions.length);
        values = new uint256[](executions.length);
        callData = new bytes[](executions.length);
        for (uint256 i; i < executions.length; ++i) {
            targets[i] = executions[i].target;
            values[i] = executions[i].value;
            callData[i] = executions[i].callData;
        }
    }

    // 提供测试用的辅助接口或模拟调用
    function contextFor(
        address account,
        address caller,
        uint256 value,
        address target,
        uint256 callValue,
        bytes calldata data
    ) external pure returns (uint8 kind, address asset, address recipient, uint256 amount, bytes4 selector) {
        Execution memory execution = Execution(target, callValue, data);
        PolicyTypes.RiskContext memory context = ExecutionDecoder.contextFor(account, caller, value, execution);
        return (uint8(context.kind), context.asset, context.recipient, context.amount, context.selector);
    }
}

contract RedemptionTimelockHarness {
    // 提供测试用的辅助接口或模拟调用
    function effectiveAt(uint64 delay) external view returns (uint64) {
        return RedemptionTimelock.effectiveAt(delay);
    }

    // 提供测试用的辅助接口或模拟调用
    function isMature(uint64 redeemAfter) external view returns (bool) {
        return RedemptionTimelock.isMature(redeemAfter);
    }
}
