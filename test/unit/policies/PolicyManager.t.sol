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
        policyManager.queueLimitPolicyUpdate(
            address(account), address(0), true, _amountInput(3 ether, 6 ether, 100), _frequencyInput(3, 100)
        );
        vm.expectRevert(bytes("Policy update delay has not elapsed"));
        policyManager.executeLimitPolicyUpdate(address(account), address(0));
        vm.warp(block.timestamp + POLICY_DELAY);
        policyManager.executeLimitPolicyUpdate(address(account), address(0));

        (PolicyTypes.AmountPolicy memory amount,) = policyManager.assetPolicies(address(account), address(0));
        assertEq(amount.maxSingleAmount, 3 ether);
        assertEq(amount.windowSeconds, 100);

        vm.expectRevert(bytes("No pending policy update"));
        policyManager.executeLimitPolicyUpdate(address(account), address(0));

        policyManager.queueLimitPolicyUpdate(
            address(account), address(0), true, _amountInput(3 ether, 6 ether, 100), _frequencyInput(3, 100)
        );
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
        vm.expectRevert(PolicyManager.OnlyPolicyAdmin.selector);
        vm.prank(owner);
        policyManager.queueAmountPolicyUpdate(address(account), address(0), _amountInput(1, 1, 0));

        vm.expectRevert(bytes("Amount policy window must be greater than zero"));
        policyManager.queueAmountPolicyUpdate(address(account), address(0), _amountInput(1, 1, 0));

        vm.expectRevert(bytes("Single amount limit exceeds window amount limit"));
        policyManager.queueAmountPolicyUpdate(address(account), address(0), _amountInput(2, 1, 1));

        vm.expectRevert(bytes("Frequency policy window must be greater than zero"));
        policyManager.queueFrequencyPolicyUpdate(address(account), address(0), _frequencyInput(1, 0));

        vm.expectRevert(bytes("Amount policy window must be greater than zero"));
        policyManager.queueLimitPolicyUpdate(
            address(account), address(0), true, _amountInput(1, 1, 0), _frequencyInput(1, 1)
        );

        vm.expectRevert(bytes("Single amount limit exceeds window amount limit"));
        policyManager.queueLimitPolicyUpdate(
            address(account), address(0), true, _amountInput(2, 1, 1), _frequencyInput(1, 1)
        );

        vm.expectRevert(bytes("Frequency policy window must be greater than zero"));
        policyManager.queueLimitPolicyUpdate(
            address(account), address(0), true, _amountInput(1, 1, 1), _frequencyInput(1, 0)
        );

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

    // 测试只更新金额段时不会覆盖频率策略配置
    function test_AmountOnlyUpdateKeepsFrequencyConfig() public {
        _configurePolicy(account, address(0), 5 ether, 10 ether, 4);

        policyManager.queueAmountPolicyUpdate(address(account), address(0), _amountInput(6 ether, 12 ether, 200));
        vm.warp(block.timestamp + POLICY_DELAY + 1);
        policyManager.executeLimitPolicyUpdate(address(account), address(0));

        (PolicyTypes.AmountPolicy memory amount, PolicyTypes.FrequencyPolicy memory frequency) =
            policyManager.assetPolicies(address(account), address(0));
        assertEq(amount.maxSingleAmount, 6 ether);
        assertEq(amount.maxWindowAmount, 12 ether);
        assertEq(amount.windowSeconds, 200);
        assertEq(frequency.maxTxCount, 4, "maxTxCount must be untouched");
        assertEq(frequency.windowSeconds, uint32(1 days), "frequency window must be untouched");
        assertTrue(frequency.enabled, "frequency switch must be untouched");
    }

    // 测试只更新频率段时不会覆盖金额策略配置
    function test_FrequencyOnlyUpdateKeepsAmountConfig() public {
        _configurePolicy(account, address(0), 5 ether, 10 ether, 4);

        policyManager.queueFrequencyPolicyUpdate(address(account), address(0), _frequencyInput(9, 300));
        vm.warp(block.timestamp + POLICY_DELAY + 1);
        policyManager.executeLimitPolicyUpdate(address(account), address(0));

        (PolicyTypes.AmountPolicy memory amount, PolicyTypes.FrequencyPolicy memory frequency) =
            policyManager.assetPolicies(address(account), address(0));
        assertEq(frequency.maxTxCount, 9);
        assertEq(frequency.windowSeconds, 300);
        assertEq(amount.maxSingleAmount, 5 ether, "maxSingleAmount must be untouched");
        assertEq(amount.maxWindowAmount, 10 ether, "maxWindowAmount must be untouched");
        assertEq(amount.windowSeconds, uint32(1 days), "amount window must be untouched");
        assertTrue(amount.enabled, "amount switch must be untouched");
    }

    // 测试单条调参入口不会改写两条策略的启用开关
    function test_SingleEntryDoesNotChangeEnabled() public {
        _configurePolicy(account, address(0), 5 ether, 10 ether, 4);

        policyManager.queueAmountPolicyUpdate(address(account), address(0), _amountInput(6 ether, 12 ether, 200));
        vm.warp(block.timestamp + POLICY_DELAY + 1);
        policyManager.executeLimitPolicyUpdate(address(account), address(0));

        policyManager.queueFrequencyPolicyUpdate(address(account), address(0), _frequencyInput(9, 300));
        vm.warp(block.timestamp + POLICY_DELAY + 1);
        policyManager.executeLimitPolicyUpdate(address(account), address(0));

        (PolicyTypes.AmountPolicy memory amount, PolicyTypes.FrequencyPolicy memory frequency) =
            policyManager.assetPolicies(address(account), address(0));
        assertTrue(amount.enabled, "amount switch must be untouched");
        assertTrue(frequency.enabled, "frequency switch must be untouched");
    }

    // 测试只有整体配置入口能改写启用开关
    function test_CombinedEntryWritesEnabledSwitch() public {
        _configurePolicy(account, address(0), 5 ether, 10 ether, 4);

        policyManager.queueLimitPolicyUpdate(
            address(account),
            address(0),
            false,
            _amountInput(5 ether, 10 ether, uint32(1 days)),
            _frequencyInput(4, uint32(1 days))
        );
        vm.warp(block.timestamp + POLICY_DELAY + 1);
        policyManager.executeLimitPolicyUpdate(address(account), address(0));

        (PolicyTypes.AmountPolicy memory amount, PolicyTypes.FrequencyPolicy memory frequency) =
            policyManager.assetPolicies(address(account), address(0));
        assertFalse(amount.enabled, "amount switch must be written by the combined entry");
        assertFalse(frequency.enabled, "frequency switch must be written by the combined entry");
    }

    // 测试已有待生效配置时禁止再次排队，必须先显式取消
    function test_RevertWhen_PolicyUpdateAlreadyPending() public {
        policyManager.queueAmountPolicyUpdate(address(account), address(0), _amountInput(5 ether, 10 ether, 100));

        vm.expectRevert(PolicyManager.PolicyUpdatePending.selector);
        policyManager.queueAmountPolicyUpdate(address(account), address(0), _amountInput(6 ether, 12 ether, 200));

        vm.expectRevert(PolicyManager.PolicyUpdatePending.selector);
        policyManager.queueFrequencyPolicyUpdate(address(account), address(0), _frequencyInput(3, 100));

        vm.expectRevert(PolicyManager.PolicyUpdatePending.selector);
        policyManager.queueLimitPolicyUpdate(
            address(account),
            address(0),
            true,
            _amountInput(5 ether, 10 ether, uint32(1 days)),
            _frequencyInput(2, uint32(1 days))
        );

        // 取消后可以重新排队，并且只有最后排队的配置生效
        policyManager.cancelLimitPolicyUpdate(address(account), address(0));
        policyManager.queueAmountPolicyUpdate(address(account), address(0), _amountInput(6 ether, 12 ether, 200));
        vm.warp(block.timestamp + POLICY_DELAY + 1);
        policyManager.executeLimitPolicyUpdate(address(account), address(0));

        (PolicyTypes.AmountPolicy memory amount,) = policyManager.assetPolicies(address(account), address(0));
        assertEq(amount.maxSingleAmount, 6 ether);
        assertEq(amount.maxWindowAmount, 12 ether);
        assertEq(amount.windowSeconds, 200);
    }

    // 测试同一名单地址已有待生效更新时禁止再次排队，必须先显式取消
    function test_RevertWhen_DenylistUpdateAlreadyPending() public {
        policyManager.queueDenylistPolicyUpdate(address(account), address(target), true);

        vm.expectRevert(PolicyManager.PolicyUpdatePending.selector);
        policyManager.queueDenylistPolicyUpdate(address(account), address(target), false);

        // 另一目标不受影响，同账户同目标的唯一性只按 (account, target) 计算
        policyManager.queueDenylistPolicyUpdate(address(account), address(token), true);

        // 取消后可重新排队，并且只有新排队的值生效
        policyManager.cancelDenylistPolicyUpdate(address(account), address(target));
        policyManager.queueDenylistPolicyUpdate(address(account), address(target), false);
        vm.warp(block.timestamp + POLICY_DELAY + 1);
        policyManager.executeDenylistPolicyUpdate(address(account), address(target));
        policyManager.executeDenylistPolicyUpdate(address(account), address(token));

        assertFalse(policyManager.denylisted(address(account), address(target)));
        assertTrue(policyManager.denylisted(address(account), address(token)));
    }

    // 构造测试用的金额段输入
    function _amountInput(uint128 single, uint128 window, uint32 seconds_)
        private
        pure
        returns (PolicyTypes.AmountInput memory)
    {
        return PolicyTypes.AmountInput({maxSingleAmount: single, maxWindowAmount: window, windowSeconds: seconds_});
    }

    // 构造测试用的频率段输入
    function _frequencyInput(uint32 count, uint32 seconds_) private pure returns (PolicyTypes.FrequencyInput memory) {
        return PolicyTypes.FrequencyInput({maxTxCount: count, windowSeconds: seconds_});
    }
}
