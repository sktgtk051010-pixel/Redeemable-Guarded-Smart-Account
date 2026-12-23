// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {GuardedAccountFactory} from "../../src/account/GuardedAccountFactory.sol";
import {PolicyManager} from "../../src/policies/PolicyManager.sol";
import {RiskControlHook} from "../../src/hooks/RiskControlHook.sol";
import {OwnerValidator} from "../../src/validators/OwnerValidator.sol";
import {PolicyTypes} from "../../src/libraries/PolicyTypes.sol";
import {AccountHandler} from "../handlers/AccountHandler.sol";
import {MockEntryPointForInvariant} from "../mocks/InvariantMocks.sol";
import {MockValidatorModule} from "../mocks/MockContracts.sol";
import {CanonicalEntryPointFixture} from "../fixtures/CanonicalEntryPointFixture.sol";

contract RiskControlInvariantTest is CanonicalEntryPointFixture {
    PolicyManager private policyManager;
    AccountHandler private handler;

    // 初始化测试账户、模块和策略配置
    function setUp() public {
        address entryPoint = _installCanonicalEntryPointCode(address(new MockEntryPointForInvariant()));
        OwnerValidator validator = new OwnerValidator();
        RiskControlHook hook = new RiskControlHook();
        RiskControlHook alternateHook = new RiskControlHook();
        MockValidatorModule validatorMock = new MockValidatorModule();
        policyManager = new PolicyManager(address(hook));
        GuardedAccountFactory factory =
            new GuardedAccountFactory(entryPoint, address(validator), address(hook), address(policyManager));
        handler =
            new AccountHandler(factory, policyManager, address(hook), address(alternateHook), address(validatorMock));
        handler.configure();
        targetContract(address(handler));
    }

    // 上限守卫 + 金额/次数同步累加检查。
    // 不在本断言范围：每笔累加正确性、批量次数、失败回滚、调参不重置、到期重开窗，
    // 由 AmountLimitPolicy.t.sol、FrequencyLimitPolicy.t.sol、PolicyEngineIntegration.t.sol 覆盖。
    function invariant_PolicyCountersNeverExceedConfiguredWindow() public view {
        (PolicyTypes.AmountPolicy memory amount, PolicyTypes.FrequencyPolicy memory frequency) =
            policyManager.assetPolicies(address(handler.account()), address(0));
        assertLe(amount.spentInWindow, amount.maxWindowAmount);
        assertLe(frequency.txCount, frequency.maxTxCount);
        // 每笔都受单笔上限约束，因此窗口累计不可能超过“单笔上限 × 笔数”；金额与次数若一侧漏记会在此暴露
        assertLe(amount.spentInWindow, amount.maxSingleAmount * frequency.txCount);
        // 零笔数必然零累计，反向也说明计数不会在无成功子调用时凭空增长
        assertTrue(frequency.txCount != 0 || amount.spentInWindow == 0);
    }
}
