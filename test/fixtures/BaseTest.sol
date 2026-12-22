// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {GuardedAccountFactory} from "../../src/account/GuardedAccountFactory.sol";
import {GuardedSmartAccount} from "../../src/account/GuardedSmartAccount.sol";
import {OwnerValidator} from "../../src/validators/OwnerValidator.sol";
import {PolicyManager} from "../../src/policies/PolicyManager.sol";
import {RiskControlHook} from "../../src/hooks/RiskControlHook.sol";
import {Execution, IAccountExecute} from "../../src/interfaces/AccountInterfaces.sol";
import {PolicyTypes} from "../../src/libraries/PolicyTypes.sol";
import {MockEntryPoint} from "../mocks/MockContracts.sol";
import {CanonicalEntryPointFixture} from "./CanonicalEntryPointFixture.sol";

abstract contract BaseTest is CanonicalEntryPointFixture {
    uint256 internal constant OWNER_KEY = 0xA11CE;
    uint256 internal constant SECOND_OWNER_KEY = 0xB0B;
    uint64 internal constant REDEMPTION_DELAY = 1 days;
    uint64 internal constant POLICY_DELAY = 1 hours;
    bytes32 internal constant SINGLE_MODE = bytes32(0);
    bytes32 internal constant BATCH_MODE = bytes32(uint256(1) << 248);

    MockEntryPoint internal entryPoint;
    OwnerValidator internal validator;
    RiskControlHook internal hook;
    PolicyManager internal policyManager;
    GuardedAccountFactory internal factory;
    address internal owner;
    address internal secondOwner;
    address internal policyAdmin;

    // 提供测试所需的辅助处理
    function _setUpCore() internal {
        MockEntryPoint implementation = new MockEntryPoint();
        address canonicalEntryPoint = _installCanonicalEntryPointCode(address(implementation));
        entryPoint = MockEntryPoint(payable(canonicalEntryPoint));

        validator = new OwnerValidator();
        hook = new RiskControlHook();
        policyManager = new PolicyManager(address(hook));
        factory =
            new GuardedAccountFactory(address(entryPoint), address(validator), address(hook), address(policyManager));
        owner = vm.addr(OWNER_KEY);
        secondOwner = vm.addr(SECOND_OWNER_KEY);
        policyAdmin = address(this);
    }

    // 提供测试所需的辅助处理
    function _createAccount(uint256 userNonce) internal returns (GuardedSmartAccount account) {
        account = factory.createAccount(owner, policyAdmin, REDEMPTION_DELAY, POLICY_DELAY, "", userNonce);
    }

    // 提供测试所需的辅助处理
    function _createAccountFor(address owner_, address admin_, uint256 userNonce)
        internal
        returns (GuardedSmartAccount account)
    {
        account = factory.createAccount(owner_, admin_, REDEMPTION_DELAY, POLICY_DELAY, "", userNonce);
    }

    // 提供测试所需的辅助处理
    function _configurePolicy(GuardedSmartAccount account, address asset, uint128 single, uint128 window, uint32 count)
        internal
    {
        policyManager.queueLimitPolicyUpdate(
            address(account),
            asset,
            true,
            PolicyTypes.AmountInput({maxSingleAmount: single, maxWindowAmount: window, windowSeconds: uint32(1 days)}),
            PolicyTypes.FrequencyInput({maxTxCount: count, windowSeconds: uint32(1 days)})
        );
        vm.warp(block.timestamp + POLICY_DELAY + 1);
        policyManager.executeLimitPolicyUpdate(address(account), asset);
    }

    // 提供测试所需的辅助处理
    function _configurePolicyWithWindow(
        GuardedSmartAccount account,
        address asset,
        uint128 single,
        uint128 window,
        uint32 count,
        uint32 windowSeconds
    ) internal {
        policyManager.queueLimitPolicyUpdate(
            address(account),
            asset,
            true,
            PolicyTypes.AmountInput({
                maxSingleAmount: single,
                maxWindowAmount: window,
                windowSeconds: windowSeconds
            }),
            PolicyTypes.FrequencyInput({maxTxCount: count, windowSeconds: windowSeconds})
        );
        vm.warp(block.timestamp + POLICY_DELAY + 1);
        policyManager.executeLimitPolicyUpdate(address(account), asset);
    }

    // 提供测试所需的辅助处理
    function _queueDenylist(GuardedSmartAccount account, address target, bool denied) internal {
        policyManager.queueDenylistPolicyUpdate(address(account), target, denied);
        vm.warp(block.timestamp + POLICY_DELAY + 1);
        policyManager.executeDenylistPolicyUpdate(address(account), target);
    }

    // 编码单笔原生 ETH 执行数据
    function _singleNative(address target, uint256 value) internal pure returns (bytes memory) {
        return abi.encodePacked(target, value, bytes(""));
    }

    // 编码单笔 ERC-20 transfer 执行数据
    function _singleToken(address token, address recipient, uint256 amount) internal pure returns (bytes memory) {
        return
            abi.encodePacked(token, uint256(0), abi.encodeWithSignature("transfer(address,uint256)", recipient, amount));
    }

    // 编码批量执行数据
    function _batch(Execution[] memory executions) internal pure returns (bytes memory) {
        return abi.encode(executions);
    }

    // 编码 ERC-4337 标准 IAccountExecute 包装形式的 UserOperation callData。
    function _executeUserOpCallData(bytes32 mode, bytes memory executionCalldata) internal pure returns (bytes memory) {
        return abi.encodePacked(IAccountExecute.executeUserOp.selector, abi.encode(mode, executionCalldata));
    }
}
