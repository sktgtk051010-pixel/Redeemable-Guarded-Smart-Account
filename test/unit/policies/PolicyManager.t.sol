// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {Execution} from "../../../src/interfaces/AccountInterfaces.sol";
import {RiskControlHook} from "../../../src/hooks/RiskControlHook.sol";
import {PolicyTypes} from "../../../src/libraries/PolicyTypes.sol";
import {CommonErrors} from "../../../src/libraries/CommonErrors.sol";
import {ExecutionDecoder} from "../../../src/libraries/ExecutionDecoder.sol";
import {PolicyManager} from "../../../src/policies/PolicyManager.sol";
import {AccountFixture} from "../../fixtures/AccountFixture.sol";

contract PolicyManagerTest is AccountFixture {
    // 初始化测试账户、模块和策略配置
    function setUp() public {
        _setUpAccount(21);
    }

    // 测试 PolicyManager 只接受带 Hook 模块能力的非零可信 Hook
    function test_RevertWhen_TrustedHookIsInvalid() public {
        vm.expectRevert(abi.encodeWithSelector(CommonErrors.InvalidModule.selector, address(0)));
        new PolicyManager(address(0));

        vm.expectRevert(abi.encodeWithSelector(CommonErrors.InvalidModule.selector, address(0xCAFE)));
        new PolicyManager(address(0xCAFE));
    }

    // 测试账户注册后暴露固定的策略合约
    function test_RegistersAccountAndExposesCanonicalPolicies() public view {
        assertTrue(policyManager.isRegistered(address(account)));
        assertEq(policyManager.hookOf(address(account)), address(hook));
        assertEq(policyManager.trustedHook(), address(hook));
        assertEq(policyManager.policyAdmin(address(account)), policyAdmin);
        assertEq(policyManager.policyDelay(address(account)), POLICY_DELAY);
        assertTrue(policyManager.denylistPolicy() != address(0));
        assertTrue(policyManager.amountLimitPolicy() != address(0));
        assertTrue(policyManager.frequencyLimitPolicy() != address(0));
    }

    // 测试批量检查要求正确 Hook 且通过全部策略
    function test_CheckBatchRequiresHookAndAllPolicies() public {
        Execution[] memory executions = new Execution[](1);
        executions[0] = Execution(address(target), 1 ether, bytes(""));

        vm.expectRevert(PolicyManager.OnlyHook.selector);
        policyManager.checkBatch(address(account), owner, 0, SINGLE_MODE, executions);

        vm.prank(address(hook));
        policyManager.checkBatch(address(account), owner, 0, SINGLE_MODE, executions);
        (PolicyTypes.AmountPolicy memory amount, PolicyTypes.FrequencyPolicy memory frequency) =
            policyManager.assetPolicies(address(account), address(0));
        assertEq(amount.spentInWindow, 1 ether);
        assertEq(frequency.txCount, 1);

        vm.prank(address(hook));
        vm.expectRevert(
            abi.encodeWithSelector(ExecutionDecoder.UnsupportedExecutionMode.selector, bytes32(uint256(2) << 240))
        );
        policyManager.checkBatch(address(account), owner, 0, bytes32(uint256(2) << 240), executions);

        Execution[] memory empty = new Execution[](0);
        vm.prank(address(hook));
        vm.expectRevert(PolicyManager.EmptyExecutionBatch.selector);
        policyManager.checkBatch(address(account), owner, 0, SINGLE_MODE, empty);
    }

    // 测试策略和黑名单的延迟更新生命周期
    function test_PolicyAndDenylistDelayLifecycle() public {
        PolicyTypes.PolicyInput memory input = PolicyTypes.PolicyInput(true, 3 ether, 6 ether, 3, 100);
        policyManager.queueLimitPolicyUpdate(address(account), address(0), input);
        vm.expectRevert(bytes("Policy update delay has not elapsed"));
        policyManager.executeLimitPolicyUpdate(address(account), address(0));
        vm.warp(block.timestamp + POLICY_DELAY);
        policyManager.executeLimitPolicyUpdate(address(account), address(0));

        (PolicyTypes.AmountPolicy memory amount,) = policyManager.assetPolicies(address(account), address(0));
        assertEq(amount.maxSingleAmount, 3 ether);
        assertEq(amount.windowSeconds, 100);

        vm.expectRevert(bytes("No pending policy update"));
        policyManager.executeLimitPolicyUpdate(address(account), address(0));

        policyManager.queueLimitPolicyUpdate(address(account), address(0), input);
        policyManager.cancelLimitPolicyUpdate(address(account), address(0));
        vm.expectRevert(bytes("No pending policy update"));
        policyManager.cancelLimitPolicyUpdate(address(account), address(0));

        policyManager.queueDenylistPolicyUpdate(address(account), address(target), true);
        vm.expectRevert(bytes("Denylist update delay has not elapsed"));
        policyManager.executeDenylistPolicyUpdate(address(account), address(target));
        vm.warp(block.timestamp + POLICY_DELAY);
        policyManager.executeDenylistPolicyUpdate(address(account), address(target));
        assertTrue(policyManager.denylisted(address(account), address(target)));

        policyManager.queueDenylistPolicyUpdate(address(account), address(target), false);
        policyManager.cancelDenylistPolicyUpdate(address(account), address(target));
        vm.expectRevert(bytes("No pending denylist update"));
        policyManager.cancelDenylistPolicyUpdate(address(account), address(target));
    }

    // 测试未授权的 PolicyAdmin 和无效配置均被拒绝
    function test_RevertWhen_PolicyAdminOrConfigurationInvalid() public {
        PolicyTypes.PolicyInput memory invalidWindow = PolicyTypes.PolicyInput(true, 1, 1, 1, 0);
        vm.expectRevert(PolicyManager.OnlyPolicyAdmin.selector);
        vm.prank(owner);
        policyManager.queueLimitPolicyUpdate(address(account), address(0), invalidWindow);

        vm.expectRevert(bytes("Policy window must be greater than zero"));
        policyManager.queueLimitPolicyUpdate(address(account), address(0), invalidWindow);

        PolicyTypes.PolicyInput memory invalidAmount = PolicyTypes.PolicyInput(true, 2, 1, 1, 1);
        vm.expectRevert(bytes("Single limit exceeds window limit"));
        policyManager.queueLimitPolicyUpdate(address(account), address(0), invalidAmount);

        vm.expectRevert(abi.encodeWithSelector(CommonErrors.InvalidTarget.selector, address(0)));
        policyManager.queueDenylistPolicyUpdate(address(account), address(0), true);

        vm.expectRevert(PolicyManager.OnlyPolicyAdmin.selector);
        vm.prank(owner);
        policyManager.queueDenylistPolicyUpdate(address(account), address(target), true);

        vm.warp(type(uint64).max);
        vm.expectRevert(bytes("Policy effective time exceeds uint64"));
        policyManager.queueDenylistPolicyUpdate(address(account), address(target), true);
    }

    // 测试账户注册边界条件
    function test_RegistrationBoundaries() public {
        RiskControlHook fakeHook = new RiskControlHook();
        vm.expectRevert(PolicyManager.OnlyHook.selector);
        vm.prank(address(fakeHook));
        policyManager.registerAccount(address(account), policyAdmin, POLICY_DELAY);

        vm.expectRevert(bytes("Account is already registered"));
        vm.prank(address(hook));
        policyManager.registerAccount(address(account), policyAdmin, POLICY_DELAY);

        address secondAccount = address(0xA2);
        vm.expectRevert(abi.encodeWithSelector(CommonErrors.InvalidAccount.selector, secondAccount));
        vm.prank(address(hook));
        policyManager.registerAccount(secondAccount, policyAdmin, POLICY_DELAY);

        vm.expectRevert(bytes("Account configuration binding mismatch"));
        vm.prank(address(hook));
        policyManager.registerAccount(address(account), secondOwner, POLICY_DELAY);

        vm.expectRevert(abi.encodeWithSelector(CommonErrors.InvalidAccount.selector, address(0)));
        vm.prank(address(hook));
        policyManager.registerAccount(address(0), policyAdmin, POLICY_DELAY);
    }
}
