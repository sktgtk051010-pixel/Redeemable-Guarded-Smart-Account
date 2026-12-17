// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {Execution, IERC7579Hook} from "./AccountInterfaces.sol";

/// @title IRiskControlHook
/// @notice 项目风控 Hook 的账户查询和治理调用识别接口。
interface IRiskControlHook is IERC7579Hook {
    /**
     * @notice 返回指定账户绑定的 PolicyManager 地址。
     * @param account 智能账户地址
     * @return policyManager 账户绑定的 PolicyManager 地址
     */
    function policyManagerOf(address account) external view returns (address);

    /**
     * @notice 查询指定账户的模块状态是否已初始化。
     * @param account 智能账户地址
     * @return 指定账户是否已初始化
     */
    function isInitialized(address account) external view returns (bool);

    /**
     * @notice 判断调用数据是否属于允许的治理调用。
     * @dev account 为兼容现有接口而保留的参数；当前实现仅按 calldata 选择器判断，不使用该参数。
     * @param account 智能账户地址（兼容参数，当前实现忽略）
     * @param callData 待识别的治理调用数据
     * @return 是否满足当前检查条件
     */
    function isGovernanceCall(address account, bytes calldata callData) external pure returns (bool);
}
