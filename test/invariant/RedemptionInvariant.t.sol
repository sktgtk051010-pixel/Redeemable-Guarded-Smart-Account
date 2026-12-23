// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {GuardedAccountFactory} from "../../src/account/GuardedAccountFactory.sol";
import {PolicyManager} from "../../src/policies/PolicyManager.sol";
import {RiskControlHook} from "../../src/hooks/RiskControlHook.sol";
import {OwnerValidator} from "../../src/validators/OwnerValidator.sol";
import {AccountHandler} from "../handlers/AccountHandler.sol";
import {MockEntryPointForInvariant} from "../mocks/InvariantMocks.sol";
import {MockValidatorModule} from "../mocks/MockContracts.sol";
import {CanonicalEntryPointFixture} from "../fixtures/CanonicalEntryPointFixture.sol";

contract RedemptionInvariantTest is CanonicalEntryPointFixture {
    AccountHandler private handler;

    // 初始化测试账户、模块和策略配置
    function setUp() public {
        address entryPoint = _installCanonicalEntryPointCode(address(new MockEntryPointForInvariant()));
        OwnerValidator validator = new OwnerValidator();
        RiskControlHook hook = new RiskControlHook();
        RiskControlHook alternateHook = new RiskControlHook();
        MockValidatorModule validatorMock = new MockValidatorModule();
        PolicyManager policyManager = new PolicyManager(address(hook));
        GuardedAccountFactory factory =
            new GuardedAccountFactory(entryPoint, address(validator), address(hook), address(policyManager));
        handler =
            new AccountHandler(factory, policyManager, address(hook), address(alternateHook), address(validatorMock));
        handler.configure();
        targetContract(address(handler));
    }

    // 模型一致性检查：Handler 记录的状态镜像必须与账户实际状态一致，用于发现“调用成功但状态写错值”、
    // 状态与 isRiskBypassed() 脱钩一类的内部错误。
    // 不在本断言范围：Active→Redeemable、Redeemed→Active、到期前完成、完成后取消等非法边，
    // 由 test/unit/redemption/RedemptionManager.t.sol 的确定性用例覆盖。
    function invariant_RedemptionStateMatchesHandlerModel() public view {
        uint8 state = handler.account().riskState();
        assertLe(state, 3);
        assertEq(state, handler.expectedRedemptionState());
        assertEq(handler.account().isRiskBypassed(), state == 3);
    }
}
