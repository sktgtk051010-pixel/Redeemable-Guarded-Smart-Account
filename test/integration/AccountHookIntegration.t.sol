// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {CommonErrors} from "../../src/libraries/CommonErrors.sol";
import {PolicyTypes} from "../../src/libraries/PolicyTypes.sol";
import {AmountLimitPolicy} from "../../src/policies/AmountLimitPolicy.sol";
import {FrequencyLimitPolicy} from "../../src/policies/FrequencyLimitPolicy.sol";
import {AccountFixture} from "../fixtures/AccountFixture.sol";
import {MockExecutor} from "../mocks/MockContracts.sol";

contract AccountHookIntegrationTest is AccountFixture {
    // 初始化测试账户、模块和策略配置
    function setUp() public {
        _setUpAccount(101);
    }

    // 测试每个支持的账户入口都会经过 Risk Hook 并更新风险策略状态
    function test_AllSupportedAccountEntryPointsApplyRiskPolicies() public {
        AmountLimitPolicy amountPolicy = AmountLimitPolicy(policyManager.amountLimitPolicy());
        FrequencyLimitPolicy frequencyPolicy = FrequencyLimitPolicy(policyManager.frequencyLimitPolicy());

        vm.prank(owner);
        account.execute(SINGLE_MODE, _singleNative(address(target), 0.2 ether));
        _assertNativePolicyState(amountPolicy, frequencyPolicy, 0.2 ether, 1);

        bytes memory userOpCallData = _executeUserOpCallData(SINGLE_MODE, _singleNative(address(target), 0.3 ether));
        entryPoint.executeUserOp(account, userOpCallData);
        _assertNativePolicyState(amountPolicy, frequencyPolicy, 0.5 ether, 2);

        MockExecutor executor = new MockExecutor();
        vm.prank(owner);
        account.installModule(2, address(executor), "");
        executor.run(account, SINGLE_MODE, _singleNative(address(target), 0.4 ether));

        _assertNativePolicyState(amountPolicy, frequencyPolicy, 0.9 ether, 3);
        assertEq(target.received(), 0.9 ether);
    }

    function _assertNativePolicyState(
        AmountLimitPolicy amountPolicy,
        FrequencyLimitPolicy frequencyPolicy,
        uint128 expectedAmount,
        uint32 expectedCount
    ) internal view {
        PolicyTypes.AmountPolicy memory amount = amountPolicy.amountPolicy(address(account), address(0));
        PolicyTypes.FrequencyPolicy memory frequency = frequencyPolicy.frequencyPolicy(address(account), address(0));
        assertEq(amount.spentInWindow, expectedAmount);
        assertEq(frequency.txCount, expectedCount);
    }

    // 测试 PolicyAdmin 不能成为资产执行调用者
    function test_PolicyAdminCannotBecomeAnAssetExecutionCaller() public {
        vm.expectRevert(abi.encodeWithSelector(CommonErrors.Unauthorized.selector, policyAdmin));
        account.execute(SINGLE_MODE, _singleNative(address(target), 1));

        policyManager.queueLimitPolicyUpdate(
            address(account),
            address(0),
            true,
            PolicyTypes.AmountInput({
                maxSingleAmount: 1 ether, maxWindowAmount: 2 ether, windowSeconds: uint32(1 days)
            }),
            PolicyTypes.FrequencyInput({maxTxCount: 2, windowSeconds: uint32(1 days)})
        );
        assertEq(policyManager.policyAdmin(address(account)), policyAdmin);
    }
}
