// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {GuardedAccountFactory} from "../../src/account/GuardedAccountFactory.sol";
import {PolicyManager} from "../../src/policies/PolicyManager.sol";
import {RiskControlHook} from "../../src/hooks/RiskControlHook.sol";
import {OwnerValidator} from "../../src/validators/OwnerValidator.sol";
import {AccountHandler} from "../handlers/AccountHandler.sol";
import {MockEntryPointForInvariant} from "./AccountPermissionInvariant.t.sol";
import {CanonicalEntryPointFixture} from "../fixtures/CanonicalEntryPointFixture.sol";

contract RedemptionInvariantTest is CanonicalEntryPointFixture {
    AccountHandler private handler;

    // 初始化测试账户、模块和策略配置
    function setUp() public {
        address entryPoint = _installCanonicalEntryPointCode(address(new MockEntryPointForInvariant()));
        OwnerValidator validator = new OwnerValidator();
        RiskControlHook hook = new RiskControlHook();
        PolicyManager policyManager = new PolicyManager(address(hook));
        GuardedAccountFactory factory =
            new GuardedAccountFactory(entryPoint, address(validator), address(hook), address(policyManager));
        handler = new AccountHandler(factory, policyManager);
        handler.configure();
        targetContract(address(handler));
    }

    // 测试不变量：赎回状态始终匹配 Handler 记录的合法状态机结果
    function invariant_RedemptionStateMatchesHandlerModel() public view {
        uint8 state = handler.account().riskState();
        assertLe(state, 3);
        assertEq(state, handler.expectedRedemptionState());
        assertEq(handler.account().isRiskBypassed(), state == 3);
    }
}
