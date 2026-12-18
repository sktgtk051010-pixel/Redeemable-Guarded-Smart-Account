// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {RiskControlHook} from "../../../src/hooks/RiskControlHook.sol";
import {Execution} from "../../../src/interfaces/AccountInterfaces.sol";
import {PolicyTypes} from "../../../src/libraries/PolicyTypes.sol";
import {CommonErrors} from "../../../src/libraries/CommonErrors.sol";
import {AmountLimitPolicy} from "../../../src/policies/AmountLimitPolicy.sol";
import {AccountFixture} from "../../fixtures/AccountFixture.sol";

contract RiskControlHookTest is AccountFixture {
    // 初始化测试账户、模块和策略配置
    function setUp() public {
        _setUpAccount(31);
    }

    // 测试 Hook 模块和初始化状态
    function test_ModuleAndInitializationState() public view {
        assertTrue(hook.isModuleType(4));
        assertFalse(hook.isModuleType(1));
        assertTrue(hook.isInitialized(address(account)));
        assertEq(hook.policyManagerOf(address(account)), address(policyManager));
    }

    // 测试无效模块安装和卸载均被拒绝
    function test_RevertWhen_InvalidInstallOrUninstall() public {
        address freshAccount = address(0xA1);
        vm.expectRevert(CommonErrors.InvalidInitializationData.selector);
        vm.prank(freshAccount);
        hook.onInstall(hex"01");

        vm.expectRevert(CommonErrors.InvalidInitializationData.selector);
        vm.prank(freshAccount);
        hook.onInstall(abi.encode(address(0), policyAdmin, POLICY_DELAY));

        vm.expectRevert(RiskControlHook.OnlyAccount.selector);
        vm.prank(freshAccount);
        hook.onInstall(abi.encode(address(policyManager), policyAdmin, POLICY_DELAY));

        vm.expectRevert(abi.encodeWithSelector(CommonErrors.AlreadyInitialized.selector, address(account)));
        vm.prank(address(account));
        hook.onInstall(abi.encode(address(policyManager), policyAdmin, POLICY_DELAY));

        vm.expectRevert(bytes("The protected hook cannot be uninstalled"));
        hook.onUninstall("");
    }

    // 测试未注册地址不能直接调用 Hook 的前后置检查。
    function test_RevertWhen_UninitializedCallerUsesHookChecks() public {
        address caller = address(0xB1);
        bytes memory msgData = abi.encode(SINGLE_MODE, _singleNative(address(target), 1 ether));

        vm.expectRevert(abi.encodeWithSelector(CommonErrors.NotInitialized.selector, caller));
        vm.prank(caller);
        hook.preCheck(owner, 0, msgData);

        vm.expectRevert(abi.encodeWithSelector(CommonErrors.NotInitialized.selector, caller));
        vm.prank(caller);
        hook.postCheck(bytes(""));
    }

    // 测试 preCheck 返回 canonical 上下文并检查策略
    function test_PreCheckReturnsCanonicalContextAndChecksPolicies() public {
        bytes memory executionCalldata = _singleNative(address(target), 1 ether);
        vm.prank(address(account));
        bytes memory hookData = hook.preCheck(owner, 0, abi.encode(SINGLE_MODE, executionCalldata));
        (
            address contextAccount,
            address contextSender,
            uint256 contextValue,
            bytes32 contextMode,
            bytes memory contextCalldata,
            bytes32 contextHash,
            bool bypassed
        ) = abi.decode(hookData, (address, address, uint256, bytes32, bytes, bytes32, bool));
        assertEq(contextAccount, address(account));
        assertEq(contextSender, owner);
        assertEq(contextValue, 0);
        assertEq(contextMode, SINGLE_MODE);
        assertEq(contextCalldata, executionCalldata);
        assertEq(
            contextHash, keccak256(abi.encode(address(account), owner, uint256(0), SINGLE_MODE, executionCalldata))
        );
        assertFalse(bypassed);

        vm.prank(address(account));
        hook.postCheck(hookData);

        vm.expectRevert(
            abi.encodeWithSelector(AmountLimitPolicy.SingleLimitExceeded.selector, address(0), 3 ether, 2 ether)
        );
        vm.prank(address(account));
        hook.preCheck(owner, 0, abi.encode(SINGLE_MODE, _singleNative(address(target), 3 ether)));
    }

    // 测试白名单治理调用无需策略且未知 self-call 被拒绝
    function test_GovernanceCallIsAllowedWithoutPolicyAndUnknownSelfCallIsRejected() public {
        bytes memory governance =
            abi.encodePacked(address(account), uint256(0), abi.encodeWithSignature("initiateRedemption()"));
        vm.prank(address(account));
        bytes memory hookData = hook.preCheck(owner, 0, abi.encode(SINGLE_MODE, governance));
        bool bypassed;
        (,,,,,, bypassed) = abi.decode(hookData, (address, address, uint256, bytes32, bytes, bytes32, bool));
        assertFalse(bypassed);
        assertTrue(hook.isGovernanceCall(address(account), abi.encodeWithSignature("initiateRedemption()")));
        assertFalse(
            hook.isGovernanceCall(address(account), abi.encodeWithSignature("transfer(address,uint256)", recipient, 1))
        );

        bytes memory unknownSelfCall = abi.encodePacked(address(account), uint256(0), bytes4(keccak256("unknown()")));
        vm.expectRevert(
            abi.encodeWithSelector(RiskControlHook.UnsupportedCallShape.selector, bytes4(keccak256("unknown()")))
        );
        vm.prank(address(account));
        hook.preCheck(owner, 0, abi.encode(SINGLE_MODE, unknownSelfCall));
    }

    // 测试包含治理调用的批量操作只检查外部调用
    function test_BatchWithGovernanceAndExternalCallOnlyChecksExternal() public {
        Execution[] memory executions = new Execution[](2);
        executions[0] = Execution(address(account), 0, abi.encodeWithSignature("matureRedemption()"));
        executions[1] = Execution(address(target), 1 ether, bytes(""));
        vm.prank(address(account));
        bytes memory hookData = hook.preCheck(owner, 0, abi.encode(BATCH_MODE, abi.encode(executions)));
        (
            address contextAccount,
            address contextSender,
            uint256 contextValue,
            bytes32 contextMode,
            bytes memory contextCalldata,
            bytes32 contextHash,
            bool bypassed
        ) = abi.decode(hookData, (address, address, uint256, bytes32, bytes, bytes32, bool));
        assertEq(contextAccount, address(account));
        assertEq(contextSender, owner);
        assertEq(contextValue, 0);
        assertEq(contextMode, BATCH_MODE);
        assertEq(contextCalldata, abi.encode(executions));
        assertEq(
            contextHash, keccak256(abi.encode(address(account), owner, uint256(0), BATCH_MODE, abi.encode(executions)))
        );
        assertFalse(bypassed);

        (PolicyTypes.AmountPolicy memory amount, PolicyTypes.FrequencyPolicy memory frequency) =
            policyManager.assetPolicies(address(account), address(0));
        assertEq(amount.spentInWindow, 1 ether);
        assertEq(frequency.txCount, 1);

        vm.prank(address(account));
        hook.postCheck(hookData);
    }

    // 测试 Redeemed 状态只旁路策略而不旁路上下文身份校验
    function test_RedeemedStateBypassesPolicyButNotContextIdentity() public {
        vm.prank(owner);
        account.initiateRedemption();
        vm.warp(block.timestamp + REDEMPTION_DELAY + 1);
        vm.prank(owner);
        account.completeRedemption();
        assertTrue(account.isRiskBypassed());

        vm.prank(address(account));
        bytes memory hookData =
            hook.preCheck(owner, 0, abi.encode(SINGLE_MODE, _singleNative(address(target), 100 ether)));
        bool bypassed;
        (,,,,,, bypassed) = abi.decode(hookData, (address, address, uint256, bytes32, bytes, bytes32, bool));
        assertTrue(bypassed);

        vm.expectRevert(abi.encodeWithSelector(CommonErrors.NotInitialized.selector, address(0xB1)));
        vm.prank(address(0xB1));
        hook.postCheck(hookData);
    }

    // 测试 postCheck 拒绝格式错误的上下文
    function test_PostCheckRejectsMalformedContext() public {
        vm.expectRevert(bytes(""));
        vm.prank(address(account));
        hook.postCheck(hex"01");
    }

    // 测试 postCheck 拒绝只篡改哈希、但没有同步修改上下文的 hookData
    function test_PostCheckRejectsHashOnlyCorruption() public {
        bytes memory executionCalldata = _singleNative(address(target), 1 ether);
        vm.prank(address(account));
        bytes memory hookData = hook.preCheck(owner, 0, abi.encode(SINGLE_MODE, executionCalldata));
        (
            address contextAccount,
            address contextSender,
            uint256 contextValue,
            bytes32 contextMode,
            bytes memory contextCalldata,
            bytes32 contextHash,
            bool bypassed
        ) = abi.decode(hookData, (address, address, uint256, bytes32, bytes, bytes32, bool));

        bytes memory tampered = abi.encode(
            contextAccount,
            contextSender,
            contextValue,
            contextMode,
            contextCalldata,
            contextHash ^ bytes32(uint256(1)),
            bypassed
        );
        vm.expectRevert(RiskControlHook.InvalidHookContext.selector);
        vm.prank(address(account));
        hook.postCheck(tampered);
    }

    // 测试 postCheck 拒绝只篡改字段、但继续使用原始哈希的 hookData
    function test_PostCheckRejectsFieldOnlyCorruption() public {
        bytes memory executionCalldata = _singleNative(address(target), 1 ether);
        vm.prank(address(account));
        bytes memory hookData = hook.preCheck(owner, 0, abi.encode(SINGLE_MODE, executionCalldata));
        (
            address contextAccount,
            address contextSender,
            uint256 contextValue,
            bytes32 contextMode,
            bytes memory contextCalldata,
            bytes32 contextHash,
            bool bypassed
        ) = abi.decode(hookData, (address, address, uint256, bytes32, bytes, bytes32, bool));

        contextCalldata = _singleNative(address(target), 2 ether);
        bytes memory tampered = abi.encode(
            contextAccount, contextSender, contextValue, contextMode, contextCalldata, contextHash, bypassed
        );
        vm.expectRevert(RiskControlHook.InvalidHookContext.selector);
        vm.prank(address(account));
        hook.postCheck(tampered);
    }

    // 测试边界：postCheck 只验证上下文自洽，不验证字段仍来自本次 preCheck 的原始数据
    function test_PostCheckAcceptsConsistentReencodingBoundary() public {
        bytes memory executionCalldata = _singleNative(address(target), 1 ether);
        vm.prank(address(account));
        bytes memory hookData = hook.preCheck(owner, 0, abi.encode(SINGLE_MODE, executionCalldata));
        (address contextAccount, address contextSender, uint256 contextValue, bytes32 contextMode,,, bool bypassed) =
            abi.decode(hookData, (address, address, uint256, bytes32, bytes, bytes32, bool));

        bytes memory reencodedCalldata = _singleNative(address(target), 2 ether);
        bytes32 reencodedHash =
            keccak256(abi.encode(contextAccount, contextSender, contextValue, contextMode, reencodedCalldata));
        bytes memory consistentlyReencoded = abi.encode(
            contextAccount, contextSender, contextValue, contextMode, reencodedCalldata, reencodedHash, bypassed
        );

        vm.prank(address(account));
        hook.postCheck(consistentlyReencoded);
    }
}
