// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {Test} from "forge-std/Test.sol";
import {GuardedSmartAccount} from "../../../src/account/GuardedSmartAccount.sol";
import {Execution, IAccountExecute, PackedUserOperation} from "../../../src/interfaces/AccountInterfaces.sol";
import {PolicyTypes} from "../../../src/libraries/PolicyTypes.sol";
import {CommonErrors} from "../../../src/libraries/CommonErrors.sol";
import {ExecutionDecoder} from "../../../src/libraries/ExecutionDecoder.sol";
import {AccountExecutionGuard} from "../../../src/account/AccountExecutionGuard.sol";
import {DenylistPolicy} from "../../../src/policies/DenylistPolicy.sol";
import {AmountLimitPolicy} from "../../../src/policies/AmountLimitPolicy.sol";
import {FrequencyLimitPolicy} from "../../../src/policies/FrequencyLimitPolicy.sol";
import {ModuleLifecycleGuard} from "../../../src/governance/ModuleLifecycleGuard.sol";
import {AccountFixture} from "../../fixtures/AccountFixture.sol";
import {
    MockBadModule,
    MockERC20,
    MockExecutor,
    MockRevertingTarget,
    MockTarget,
    MockERC1271Owner,
    MockValidationDataValidator,
    MockValidatorModule
} from "../../mocks/MockContracts.sol";

contract GuardedSmartAccountTest is AccountFixture {
    // 初始化测试账户、模块和策略配置
    function setUp() public {
        _setUpAccount(1);
    }

    // 测试账户初始化结果和状态视图
    function test_InitializationAndViews() public view {
        assert(account.initialized());
        assertEq(account.owner(), owner);
        assertEq(account.policyAdmin(), policyAdmin);
        assertEq(account.validator(), address(validator));
        assertEq(account.riskHook(), address(hook));
        assertEq(account.policyManager(), address(policyManager));
        assertEq(account.redemptionDelay(), REDEMPTION_DELAY);
        assertEq(uint256(account.riskState()), uint256(PolicyTypes.RedemptionState.Active));
        assertFalse(account.isRiskBypassed());
        assertTrue(account.isModuleInstalled(1, address(validator)));
        assertTrue(account.isModuleInstalled(4, address(hook)));
    }

    // 测试 ERC-7579 账户配置和标准模块查询接口。
    function test_ERC7579AccountConfigInterface() public view {
        assertTrue(account.supportsModule(1));
        assertTrue(account.supportsModule(2));
        assertFalse(account.supportsModule(3));
        assertTrue(account.supportsModule(4));
        assertFalse(account.supportsModule(5));

        assertTrue(account.isModuleInstalled(1, address(validator), ""));
        assertTrue(account.isModuleInstalled(4, address(hook), abi.encode("additional-context")));
        assertFalse(account.isModuleInstalled(2, address(0xCAFE), ""));
        assertGt(bytes(account.accountId()).length, 0);
        assertEq(account.accountId(), "aa-wallet.guarded-smart-account.1.0.0");
    }

    // 测试 Owner 可以执行原生 ETH 和 Token 转账
    function test_OwnerCanExecuteNativeAndTokenTransfers() public {
        vm.prank(owner);
        account.execute(SINGLE_MODE, _singleNative(address(target), 0.5 ether));
        assertEq(target.received(), 0.5 ether);

        vm.prank(owner);
        account.execute(SINGLE_MODE, _singleToken(address(token), recipient, 25 ether));
        assertEq(token.balanceOf(recipient), 25 ether);
        assertEq(token.balanceOf(address(account)), 975 ether);
    }

    // 测试批量执行及每个目标的实际状态变化
    function test_BatchExecution() public {
        Execution[] memory calls = new Execution[](2);
        calls[0] = Execution(address(target), 0.2 ether, bytes(""));
        MockTarget secondTarget = new MockTarget();
        calls[1] = Execution(address(secondTarget), 0.3 ether, bytes(""));

        vm.prank(owner);
        account.execute(BATCH_MODE, abi.encode(calls));
        assertEq(target.received(), 0.2 ether);
        assertEq(secondTarget.received(), 0.3 ether);
    }

    // 测试未授权调用和不支持模式均被拒绝
    function test_RevertWhen_UnauthorizedOrUnsupportedMode() public {
        vm.expectRevert(abi.encodeWithSelector(CommonErrors.Unauthorized.selector, address(this)));
        account.execute(SINGLE_MODE, _singleNative(address(target), 1));

        bytes32 delegateMode = bytes32(uint256(2) << 240);
        vm.expectRevert(abi.encodeWithSelector(ExecutionDecoder.UnsupportedExecutionMode.selector, delegateMode));
        vm.prank(owner);
        account.execute(delegateMode, _singleNative(address(target), 1));

        bytes32 reservedMode = bytes32(uint256(1));
        vm.expectRevert(abi.encodeWithSelector(ExecutionDecoder.UnsupportedExecutionMode.selector, reservedMode));
        vm.prank(owner);
        account.execute(reservedMode, _singleNative(address(target), 1));
    }

    // 测试单笔编码过短、批量为空和调用形状不支持均被拒绝
    function test_RevertWhen_InvalidSingleEncodingOrEmptyBatchOrCallShape() public {
        vm.expectRevert(abi.encodeWithSelector(ExecutionDecoder.InvalidSingleExecutionEncoding.selector, uint256(51)));
        vm.prank(owner);
        account.execute(SINGLE_MODE, new bytes(51));

        vm.expectRevert(ExecutionDecoder.EmptyExecutionBatch.selector);
        vm.prank(owner);
        account.execute(BATCH_MODE, abi.encode(new Execution[](0)));

        // 空批次在任何目标调用和策略计量之前就被拒绝，窗口金额与次数都不得消耗
        (PolicyTypes.AmountPolicy memory emptyBatchAmount, PolicyTypes.FrequencyPolicy memory emptyBatchFrequency) =
            policyManager.assetPolicies(address(account), address(0));
        assertEq(emptyBatchAmount.spentInWindow, 0, "empty batch must not consume window amount");
        assertEq(emptyBatchFrequency.txCount, 0, "empty batch must not consume frequency quota");

        vm.expectRevert(ExecutionDecoder.ZeroAmount.selector);
        vm.prank(owner);
        account.execute(SINGLE_MODE, abi.encodePacked(address(target), uint256(0), bytes("")));

        vm.expectRevert(abi.encodeWithSelector(ExecutionDecoder.UnsupportedCallShape.selector, bytes4(0)));
        vm.prank(owner);
        account.execute(SINGLE_MODE, abi.encodePacked(address(target), uint256(0), new bytes(3)));

        vm.expectRevert(abi.encodeWithSelector(CommonErrors.InvalidTarget.selector, address(0)));
        vm.prank(owner);
        account.execute(SINGLE_MODE, abi.encodePacked(address(0), uint256(1), bytes("")));
    }

    // 测试批量目标失败时策略计数回滚
    function test_RevertWhen_BatchTargetFailsAndCountersRollback() public {
        Execution[] memory calls = new Execution[](2);
        calls[0] = Execution(address(target), 0.1 ether, bytes(""));
        MockRevertingTarget revertingTarget = new MockRevertingTarget();
        calls[1] = Execution(address(revertingTarget), 1, bytes(""));

        vm.expectRevert(
            abi.encodeWithSelector(
                AccountExecutionGuard.CallFailed.selector, abi.encodeWithSignature("Error(string)", "target failure")
            )
        );
        vm.prank(owner);
        account.execute(BATCH_MODE, abi.encode(calls));
        assertEq(target.received(), 0);

        vm.prank(owner);
        account.execute(SINGLE_MODE, _singleNative(address(target), 2 ether));
        assertEq(target.received(), 2 ether);
    }

    // 测试批量中后续黑名单子调用失败时，前序目标和策略计数整体回滚
    function test_RevertWhen_BatchContainsBlacklistedSubcallAndRollsBack() public {
        MockTarget blockedTarget = new MockTarget();
        _queueDenylist(account, address(blockedTarget), true);

        Execution[] memory calls = new Execution[](2);
        calls[0] = Execution(address(target), 1 ether, bytes(""));
        calls[1] = Execution(address(blockedTarget), 1 ether, bytes(""));

        vm.expectRevert(abi.encodeWithSelector(DenylistPolicy.BlacklistedTarget.selector, address(blockedTarget)));
        vm.prank(owner);
        account.execute(BATCH_MODE, abi.encode(calls));

        assertEq(target.received(), 0);
        assertEq(blockedTarget.received(), 0);
        (PolicyTypes.AmountPolicy memory amount, PolicyTypes.FrequencyPolicy memory frequency) =
            policyManager.assetPolicies(address(account), address(0));
        assertEq(amount.spentInWindow, 0);
        assertEq(frequency.txCount, 0);
    }

    // 测试批量中后续超额子调用失败时，前序目标和策略计数整体回滚
    function test_RevertWhen_BatchContainsOverLimitSubcallAndRollsBack() public {
        MockTarget secondTarget = new MockTarget();
        Execution[] memory calls = new Execution[](2);
        calls[0] = Execution(address(target), 1 ether, bytes(""));
        calls[1] = Execution(address(secondTarget), 3 ether, bytes(""));

        vm.expectRevert(
            abi.encodeWithSelector(AmountLimitPolicy.SingleLimitExceeded.selector, address(0), 3 ether, 2 ether)
        );
        vm.prank(owner);
        account.execute(BATCH_MODE, abi.encode(calls));

        assertEq(target.received(), 0);
        assertEq(secondTarget.received(), 0);
        (PolicyTypes.AmountPolicy memory amount, PolicyTypes.FrequencyPolicy memory frequency) =
            policyManager.assetPolicies(address(account), address(0));
        assertEq(amount.spentInWindow, 0);
        assertEq(frequency.txCount, 0);
    }

    // 测试批量中后续超出频次的子调用失败时，前序目标和策略计数整体回滚
    function test_RevertWhen_BatchContainsFrequencyExceededSubcallAndRollsBack() public {
        _configurePolicy(account, address(0), 2 ether, 5 ether, 1);
        MockTarget secondTarget = new MockTarget();
        Execution[] memory calls = new Execution[](2);
        calls[0] = Execution(address(target), 1 ether, bytes(""));
        calls[1] = Execution(address(secondTarget), 1 ether, bytes(""));

        vm.expectRevert(abi.encodeWithSelector(FrequencyLimitPolicy.WindowCountExceeded.selector, address(0), 2, 1));
        vm.prank(owner);
        account.execute(BATCH_MODE, abi.encode(calls));

        assertEq(target.received(), 0);
        assertEq(secondTarget.received(), 0);
        (PolicyTypes.AmountPolicy memory amount, PolicyTypes.FrequencyPolicy memory frequency) =
            policyManager.assetPolicies(address(account), address(0));
        assertEq(amount.spentInWindow, 0);
        assertEq(frequency.txCount, 0);
    }

    // 测试 Executor 模块生命周期
    function test_ExecutorLifecycle() public {
        MockExecutor executor = new MockExecutor();

        vm.prank(owner);
        account.installModule(2, address(executor), "");
        assertTrue(account.isModuleInstalled(2, address(executor)));

        executor.run(account, SINGLE_MODE, _singleNative(address(target), 0.2 ether));
        assertEq(target.received(), 0.2 ether);

        vm.prank(owner);
        account.uninstallModule(2, address(executor), "");
        assertFalse(account.isModuleInstalled(2, address(executor)));
    }

    // 测试模块生命周期拒绝无效状态转换
    function test_ModuleLifecycleRejectsInvalidTransitions() public {
        MockExecutor executor = new MockExecutor();
        MockBadModule wrongType = new MockBadModule(3);
        MockValidatorModule newValidator = new MockValidatorModule();

        vm.expectRevert(abi.encodeWithSelector(CommonErrors.UnsupportedModuleType.selector, uint256(5)));
        vm.prank(owner);
        account.installModule(5, address(executor), "");

        vm.expectRevert(abi.encodeWithSelector(CommonErrors.UnsupportedModuleType.selector, uint256(3)));
        vm.prank(owner);
        account.installModule(3, address(executor), "");

        vm.expectRevert(abi.encodeWithSelector(CommonErrors.UnsupportedModuleType.selector, uint256(2)));
        vm.prank(owner);
        account.installModule(2, address(wrongType), "");

        vm.expectRevert(
            abi.encodeWithSelector(ModuleLifecycleGuard.ModuleAlreadyInstalled.selector, uint256(1), address(validator))
        );
        vm.prank(owner);
        account.installModule(1, address(validator), "");

        vm.expectRevert(bytes("The protected hook cannot be uninstalled"));
        vm.prank(owner);
        account.uninstallModule(4, address(hook), "");

        vm.expectRevert(
            abi.encodeWithSelector(ModuleLifecycleGuard.ModuleNotInstalled.selector, uint256(2), address(executor))
        );
        vm.prank(owner);
        account.uninstallModule(2, address(executor), "");

        vm.prank(owner);
        account.uninstallModule(1, address(validator), "");
        assertEq(account.validator(), address(0));

        vm.prank(owner);
        account.installModule(1, address(newValidator), "");
        assertEq(account.validator(), address(newValidator));
    }

    // 测试 UserOperation 的 EntryPoint 路径和预付款
    function test_UserOperationEntryPointPathAndPrefund() public {
        bytes memory callData = _executeUserOpCallData(SINGLE_MODE, _singleNative(address(target), 0.3 ether));
        PackedUserOperation memory userOp;
        userOp.sender = address(account);
        userOp.callData = callData;
        userOp.signature = _sign(keccak256("valid-user-op"));

        uint256 beforeBalance = address(entryPoint).balance;
        uint256 validationData = entryPoint.validate(account, userOp, keccak256("valid-user-op"), 1 wei);
        assertEq(validationData, 0);
        assertEq(address(entryPoint).balance, beforeBalance + 1 wei);

        entryPoint.executeUserOp(account, callData);
        assertEq(target.received(), 0.3 ether);

        vm.expectRevert(GuardedSmartAccount.OnlyEntryPoint.selector);
        account.executeUserOp(userOp, bytes32(0));
    }

    // 测试 Owner 为合约钱包时账户通过 OwnerValidator 的 ERC-1271 路径验证 UserOperation。
    function test_ContractOwnerCanValidateUserOpThroughERC1271() public {
        MockERC1271Owner contractOwner = new MockERC1271Owner();
        GuardedSmartAccount contractOwnedAccount = _createAccountFor(address(contractOwner), policyAdmin, 77);
        bytes32 digest = keccak256("contract-owner-user-op");
        bytes memory signature = hex"aabbcc";
        contractOwner.configure(digest, signature, true);

        PackedUserOperation memory userOp;
        userOp.sender = address(contractOwnedAccount);
        userOp.signature = signature;

        assertEq(entryPoint.validate(contractOwnedAccount, userOp, digest, 0), 0);
        assertEq(contractOwnedAccount.isValidSignature(digest, signature), bytes4(0x1626ba7e));
    }

    // 测试 EntryPoint 在未使用标准包装时仍可直接分派到账户 execute 入口。
    function test_UserOperationDirectExecutePathRemainsSupported() public {
        bytes memory callData =
            abi.encodeWithSelector(account.execute.selector, SINGLE_MODE, _singleNative(address(target), 0.2 ether));

        entryPoint.executeUserOp(account, callData);

        assertEq(target.received(), 0.2 ether);
    }

    // 测试 UserOperation calldata 和 Validator validationData 透传路径
    function test_UserOperationCallDataAndValidatorRejections() public {
        vm.expectRevert(GuardedSmartAccount.UnsupportedUserOpCallData.selector);
        entryPoint.invokeAccountExecuteUserOp(account, hex"12345678");

        GuardedSmartAccount uninitializedAccount = new GuardedSmartAccount(address(entryPoint), address(this));
        PackedUserOperation memory uninitializedUserOp;
        uninitializedUserOp.sender = address(uninitializedAccount);
        vm.expectRevert(abi.encodeWithSelector(CommonErrors.NotInitialized.selector, address(uninitializedAccount)));
        entryPoint.validate(uninitializedAccount, uninitializedUserOp, keccak256("uninitialized"), 0);

        bytes memory malformed = abi.encodePacked(IAccountExecute.executeUserOp.selector, bytes32(0));
        vm.expectRevert(bytes(""));
        entryPoint.executeUserOp(account, malformed);

        PackedUserOperation memory badSender;
        badSender.sender = address(0x1234);
        badSender.signature = _sign(keccak256("bad-sender"));
        vm.expectRevert(CommonErrors.InvalidUserOperationSender.selector);
        entryPoint.validate(account, badSender, keccak256("bad-sender"), 0);

        MockValidationDataValidator validationDataValidator = new MockValidationDataValidator();
        GuardedSmartAccount rejectedAccount = new GuardedSmartAccount(address(entryPoint), address(this));
        rejectedAccount.initialize(
            owner,
            address(this),
            address(validationDataValidator),
            address(hook),
            address(policyManager),
            REDEMPTION_DELAY,
            POLICY_DELAY,
            abi.encode(owner)
        );
        PackedUserOperation memory rejected;
        rejected.sender = address(rejectedAccount);
        assertEq(entryPoint.validate(rejectedAccount, rejected, keccak256("rejected"), 0), 1);

        uint256 validUntil = 123456;
        uint256 validAfter = 100;
        uint256 packedValidationData = (validUntil << 160) | (validAfter << 208);
        validationDataValidator.setValidationData(packedValidationData);
        assertEq(entryPoint.validate(rejectedAccount, rejected, keccak256("rejected"), 0), packedValidationData);
    }

    // 测试 ERC-1271 签名验证和 execution mode 支持
    function test_ERC1271AndSupportsExecutionMode() public view {
        bytes32 digest = keccak256("erc1271");
        bytes memory signature = _sign(digest);
        assertEq(account.isValidSignature(digest, signature), bytes4(0x1626ba7e));
        assertEq(account.isValidSignature(digest, hex"00"), bytes4(0xffffffff));
        assertTrue(account.supportsExecutionMode(SINGLE_MODE));
        assertTrue(account.supportsExecutionMode(BATCH_MODE));
        assertFalse(account.supportsExecutionMode(bytes32(uint256(2) << 240)));
    }

    // 测试 Token 返回值必须符合严格格式，且失败不留下窗口计数
    function test_TokenReturnValueIsStrict() public {
        token.setReturnMode(MockERC20.ReturnMode.False);
        vm.expectRevert(abi.encodeWithSelector(AccountExecutionGuard.CallFailed.selector, abi.encode(false)));
        vm.prank(owner);
        account.execute(SINGLE_MODE, _singleToken(address(token), recipient, 1 ether));

        (PolicyTypes.AmountPolicy memory amountPolicy, PolicyTypes.FrequencyPolicy memory frequencyPolicy) =
            policyManager.assetPolicies(address(account), address(token));
        assertEq(amountPolicy.spentInWindow, 0);
        assertEq(frequencyPolicy.txCount, 0);
    }

    // 生成测试用的 ECDSA 签名
    function _sign(bytes32 digest) internal pure returns (bytes memory) {
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(OWNER_KEY, digest);
        return abi.encodePacked(r, s, v);
    }
}
