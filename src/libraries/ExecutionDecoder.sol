// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {Execution} from "../interfaces/AccountInterfaces.sol";
import {PolicyTypes} from "./PolicyTypes.sol";
import {CommonErrors} from "./CommonErrors.sol";

/// @title ExecutionDecoder
/// @notice 解码账户当前明确支持的 canonical 单笔和批量执行数据。
library ExecutionDecoder {
    error UnsupportedExecutionMode(bytes32 mode);

    /// @notice 单笔 canonical 执行数据的长度不足以包含目标地址、value 和 calldata 偏移。
    /// @param actualLength 实际收到的编码长度，合法长度至少为 52 字节
    error InvalidSingleExecutionEncoding(uint256 actualLength);

    /// @notice 批量执行数据解码成功，但不包含任何执行项。
    error EmptyExecutionBatch();

    /// @notice 读取或复制执行数据时发生越界。
    /// @param start 读取或复制的起始位置
    /// @param length 需要读取或复制的长度
    /// @param dataLength 原始数据长度
    error ExecutionDataOutOfBounds(uint256 start, uint256 length, uint256 dataLength);
    error UnsupportedCallShape(bytes4 selector);
    error ZeroAmount();

    /// @notice 单笔调用类型编号。
    uint8 internal constant CALLTYPE_SINGLE = 0x00;
    /// @notice 批量调用类型编号。
    uint8 internal constant CALLTYPE_BATCH = 0x01;
    /// @notice 默认执行类型编号。
    uint8 internal constant EXECTYPE_DEFAULT = 0x00;
    /// @notice ERC-20 transfer 函数 selector。
    bytes4 internal constant ERC20_TRANSFER_SELECTOR = 0xa9059cbb;

    /// @notice 账户治理调用白名单：发起赎回。
    bytes4 internal constant INITIATE_REDEMPTION_SELECTOR = bytes4(keccak256("initiateRedemption()"));
    /// @notice 账户治理调用白名单：取消赎回。
    bytes4 internal constant CANCEL_REDEMPTION_SELECTOR = bytes4(keccak256("cancelRedemption()"));
    /// @notice 账户治理调用白名单：记录赎回成熟。
    bytes4 internal constant MATURE_REDEMPTION_SELECTOR = bytes4(keccak256("matureRedemption()"));
    /// @notice 账户治理调用白名单：完成赎回。
    bytes4 internal constant COMPLETE_REDEMPTION_SELECTOR = bytes4(keccak256("completeRedemption()"));
    /// @notice 账户治理调用白名单：安装模块。
    bytes4 internal constant INSTALL_MODULE_SELECTOR = bytes4(keccak256("installModule(uint256,address,bytes)"));
    /// @notice 账户治理调用白名单：卸载模块。
    bytes4 internal constant UNINSTALL_MODULE_SELECTOR = bytes4(keccak256("uninstallModule(uint256,address,bytes)"));

    /**
     * @notice 读取 execution mode 中的调用类型。
     * @param mode ERC-7579 execution mode
     * @return value 读取到的数值
     */
    function _callType(bytes32 mode) internal pure returns (uint8 value) {
        value = uint8(uint256(mode) >> 248);
    }

    /**
     * @notice 读取 execution mode 中的执行类型。
     * @param mode ERC-7579 execution mode
     * @return value 读取到的数值
     */
    function _execType(bytes32 mode) internal pure returns (uint8 value) {
        value = uint8(uint256(mode) >> 240);
    }

    /**
     * @notice 判断 execution mode 是否符合当前支持的 canonical 规则。
     * @param mode ERC-7579 execution mode
     * @return 是否满足当前检查条件
     */
    function isSupported(bytes32 mode) internal pure returns (bool) {
        uint256 raw = uint256(mode);
        uint256 reserved = (uint256(1) << 240) - 1;
        return (raw & reserved) == 0 && (_callType(mode) == CALLTYPE_SINGLE || _callType(mode) == CALLTYPE_BATCH)
            && _execType(mode) == EXECTYPE_DEFAULT;
    }

    /**
     * @notice 校验 execution mode 是否符合当前支持的 canonical 规则。
     * @param mode ERC-7579 execution mode
     */
    function requireSupported(bytes32 mode) internal pure {
        if (!isSupported(mode)) revert UnsupportedExecutionMode(mode);
    }

    /**
     * @notice 解码 calldata 中的单笔或批量执行数据。
     * @param mode ERC-7579 execution mode
     * @param executionCalldata 编码后的执行数据
     * @return executions 解码得到的执行列表
     * @dev 单笔执行使用 abi.encodePacked(target, value, callData) 编码。
     */
    function decodeCalldata(bytes32 mode, bytes calldata executionCalldata)
        internal
        pure
        returns (Execution[] memory executions)
    {
        requireSupported(mode);
        if (_callType(mode) == CALLTYPE_SINGLE) {
            executions = new Execution[](1);
            executions[0] = decodeSingleCalldata(executionCalldata);
        } else {
            executions = abi.decode(executionCalldata, (Execution[]));
            if (executions.length == 0) revert EmptyExecutionBatch();
        }
    }

    /**
     * @notice 解码内存中的单笔或批量执行数据。
     * @param mode ERC-7579 execution mode
     * @param executionCalldata 编码后的执行数据
     * @return executions 解码得到的执行列表
     */
    function decodeMemory(bytes32 mode, bytes memory executionCalldata)
        internal
        pure
        returns (Execution[] memory executions)
    {
        requireSupported(mode);
        if (_callType(mode) == CALLTYPE_SINGLE) {
            executions = new Execution[](1);
            executions[0] = decodeSingleMemory(executionCalldata);
        } else {
            executions = abi.decode(executionCalldata, (Execution[]));
            if (executions.length == 0) revert EmptyExecutionBatch();
        }
    }

    /**
     * @notice 解码一笔 canonical 执行。
     * @param encoded canonical 编码的目标调用数据
     * @return execution 解码得到的执行描述
     */
    function decodeSingleCalldata(bytes calldata encoded) internal pure returns (Execution memory execution) {
        if (encoded.length < 52) revert InvalidSingleExecutionEncoding(encoded.length);
        execution.target = _readAddressCalldata(encoded, 0);
        execution.value = _readUint256Calldata(encoded, 20);
        execution.callData = _copyCalldata(encoded, 52, encoded.length - 52);
    }

    /**
     * @notice 解码内存中的一笔 canonical 执行。
     * @param encoded canonical 编码的目标调用数据
     * @return execution 解码得到的执行描述
     */
    function decodeSingleMemory(bytes memory encoded) internal pure returns (Execution memory execution) {
        if (encoded.length < 52) revert InvalidSingleExecutionEncoding(encoded.length);
        execution.target = _readAddressMemory(encoded, 0);
        execution.value = _readUint256Memory(encoded, 20);
        execution.callData = _copyMemory(encoded, 52, encoded.length - 52);
    }

    /**
     * @notice 读取内存调用数据的函数 selector。
     * @param callData 内存中的目标调用数据
     * @return 函数 selector
     */
    function selectorMemory(bytes memory callData) internal pure returns (bytes4) {
        if (callData.length < 4) return bytes4(0);
        return _selectorFromMemory(callData, 0);
    }

    /**
     * @notice 读取 calldata 调用数据的函数 selector。
     * @param callData calldata 中的目标调用数据
     * @return 函数 selector
     */
    function selectorCalldata(bytes calldata callData) internal pure returns (bytes4) {
        if (callData.length < 4) return bytes4(0);
        return _selectorFromCalldata(callData, 0);
    }

    /**
     * @notice 判断 selector 是否属于允许的账户治理调用。
     * @param selector 目标调用的函数 selector
     * @return 是否为治理 selector
     */
    function isGovernanceSelector(bytes4 selector) internal pure returns (bool) {
        return selector == INITIATE_REDEMPTION_SELECTOR || selector == CANCEL_REDEMPTION_SELECTOR
            || selector == MATURE_REDEMPTION_SELECTOR || selector == COMPLETE_REDEMPTION_SELECTOR
            || selector == INSTALL_MODULE_SELECTOR || selector == UNINSTALL_MODULE_SELECTOR;
    }

    /**
     * @notice 判断一笔执行是否为账户治理 self-call。
     * @dev 账户执行路径与 RiskControlHook 必须共用这一份判据，避免两处口径漂移。
     * @param account 智能账户地址
     * @param execution 待判断的执行描述
     * @return 是否为治理 self-call
     */
    function isGovernanceExecution(address account, Execution memory execution) internal pure returns (bool) {
        return
            execution.target == account && execution.value == 0
                && isGovernanceSelector(selectorMemory(execution.callData));
    }

    /**
     * @notice 校验一笔执行是否属于账户支持的调用形状。
     * @dev 只做形状判断，不含策略、资产配置与计量逻辑。
     *      空 calldata 视为原生 ETH 转账，其余只接受严格 68 字节的 ERC-20 transfer。
     * @param execution 待校验的执行描述
     */
    function requireSupportedShape(Execution memory execution) internal pure {
        if (execution.target == address(0)) revert CommonErrors.InvalidTarget(execution.target);

        if (execution.callData.length == 0) {
            if (execution.value == 0) revert ZeroAmount();
            return;
        }

        bytes4 selector = selectorMemory(execution.callData);
        if (selector != ERC20_TRANSFER_SELECTOR || execution.value != 0 || execution.callData.length != 68) {
            revert UnsupportedCallShape(selector);
        }

        if (abi.decode(_copyMemory(execution.callData, 36, 32), (uint256)) == 0) revert ZeroAmount();
    }

    /**
     * @notice 校验执行列表中的每一项是否属于账户允许的调用形状。
     * @dev 这是账户准入判断，与 Risk Hook 是否被调用无关：
     *      治理 self-call 走白名单，其余元素必须满足 `requireSupportedShape`。
     *      策略检查（denylist、金额、频次）不在这里，由 Hook 与 PolicyManager 负责。
     * @param account 智能账户地址
     * @param executions 待校验的执行列表
     */
    function requireAdmissible(address account, Execution[] memory executions) internal pure {
        for (uint256 i; i < executions.length; ++i) {
            if (executions[i].target == account) {
                if (!isGovernanceExecution(account, executions[i])) {
                    revert UnsupportedCallShape(selectorMemory(executions[i].callData));
                }
                continue;
            }
            requireSupportedShape(executions[i]);
        }
    }

    /**
     * @notice 将一笔执行转换为风险策略使用的上下文。
     * @param account 智能账户地址
     * @param caller 发起账户执行的调用者
     * @param value 账户外层调用携带的原生 ETH 数量，即账户入口的 msg.value，单位为 wei
     * @param execution 待转换的执行描述
     * @return context 风险策略使用的执行上下文
     */
    function contextFor(address account, address caller, uint256 value, Execution memory execution)
        internal
        pure
        returns (PolicyTypes.RiskContext memory context)
    {
        requireSupportedShape(execution);

        context.account = account;
        context.caller = caller;
        context.target = execution.target;
        context.value = value;
        context.selector = selectorMemory(execution.callData);

        if (execution.callData.length == 0) {
            context.kind = PolicyTypes.CallKind.NativeTransfer;
            context.asset = address(0);
            context.recipient = execution.target;
            context.amount = execution.value;
            return context;
        }

        context.kind = PolicyTypes.CallKind.ERC20Transfer;
        context.asset = execution.target;
        context.recipient = abi.decode(_copyMemory(execution.callData, 4, 32), (address));
        context.amount = abi.decode(_copyMemory(execution.callData, 36, 32), (uint256));
    }

    /**
     * @notice 从 calldata 指定位置读取地址。
     * @param data 待读取的 calldata 数据
     * @param start 数据读取的起始位置
     * @return value 读取到的地址
     */
    function _readAddressCalldata(bytes calldata data, uint256 start) private pure returns (address) {
        bytes memory padded = new bytes(32);
        for (uint256 i; i < 20; ++i) {
            padded[12 + i] = data[start + i];
        }
        return abi.decode(padded, (address));
    }

    /**
     * @notice 从内存指定位置读取地址。
     * @param data 待读取的内存数据
     * @param start 数据读取的起始位置
     * @return value 读取到的地址
     */
    function _readAddressMemory(bytes memory data, uint256 start) private pure returns (address) {
        bytes memory padded = new bytes(32);
        for (uint256 i; i < 20; ++i) {
            padded[12 + i] = data[start + i];
        }
        return abi.decode(padded, (address));
    }

    /**
     * @notice 从 calldata 指定位置读取 uint256。
     * @param data 待读取的 calldata 数据
     * @param start 数据读取的起始位置
     * @return value 读取到的 uint256
     */
    function _readUint256Calldata(bytes calldata data, uint256 start) private pure returns (uint256) {
        return abi.decode(_copyCalldata(data, start, 32), (uint256));
    }

    /**
     * @notice 从内存指定位置读取 uint256。
     * @param data 待读取的内存数据
     * @param start 数据读取的起始位置
     * @return value 读取到的 uint256
     */
    function _readUint256Memory(bytes memory data, uint256 start) private pure returns (uint256) {
        return abi.decode(_copyMemory(data, start, 32), (uint256));
    }

    /**
     * @notice 从 calldata 指定位置读取函数 selector。
     * @param data 待读取的 calldata 数据
     * @param start 数据读取的起始位置
     * @return selector 读取到的函数 selector
     */
    function _selectorFromCalldata(bytes calldata data, uint256 start) private pure returns (bytes4) {
        bytes memory padded = new bytes(32);
        for (uint256 i; i < 4; ++i) {
            padded[i] = data[start + i];
        }
        return bytes4(abi.decode(padded, (bytes32)));
    }

    /**
     * @notice 从 memory 指定位置读取函数 selector。
     * @param data 待读取的 memory 数据
     * @param start 数据读取的起始位置
     * @return selector 读取到的函数 selector
     */
    function _selectorFromMemory(bytes memory data, uint256 start) private pure returns (bytes4) {
        bytes memory padded = new bytes(32);
        for (uint256 i; i < 4; ++i) {
            padded[i] = data[start + i];
        }
        return bytes4(abi.decode(padded, (bytes32)));
    }

    /**
     * @notice 复制 calldata 的指定字节范围。
     * @param data 待读取的执行编码数据
     * @param start 数据读取的起始位置
     * @param length 需要复制或读取的字节长度
     * @return output 复制得到的字节数据
     */
    function _copyCalldata(bytes calldata data, uint256 start, uint256 length)
        private
        pure
        returns (bytes memory output)
    {
        if (start > data.length || length > data.length - start) {
            revert ExecutionDataOutOfBounds(start, length, data.length);
        }
        output = new bytes(length);
        for (uint256 i; i < length; ++i) {
            output[i] = data[start + i];
        }
    }

    /**
     * @notice 复制内存中的指定字节范围。
     * @param data 待读取的执行编码数据
     * @param start 数据读取的起始位置
     * @param length 需要复制或读取的字节长度
     * @return output 复制得到的字节数据
     */
    function _copyMemory(bytes memory data, uint256 start, uint256 length) private pure returns (bytes memory output) {
        if (start > data.length || length > data.length - start) {
            revert ExecutionDataOutOfBounds(start, length, data.length);
        }
        output = new bytes(length);
        for (uint256 i; i < length; ++i) {
            output[i] = data[start + i];
        }
    }
}
