// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {GuardedAccountFactory} from "../../src/account/GuardedAccountFactory.sol";
import {PolicyManager} from "../../src/policies/PolicyManager.sol";
import {RiskControlHook} from "../../src/hooks/RiskControlHook.sol";
import {OwnerValidator} from "../../src/validators/OwnerValidator.sol";
import {AccountHandler} from "../handlers/AccountHandler.sol";
import {MockEntryPointForInvariant} from "./AccountPermissionInvariant.t.sol";
import {CanonicalEntryPointFixture} from "../fixtures/CanonicalEntryPointFixture.sol";

contract ModuleLifecycleInvariantTest is CanonicalEntryPointFixture {
    RiskControlHook private hook;
    AccountHandler private handler;

    // 初始化测试账户、模块和策略配置
    function setUp() public {
        address entryPoint = _installCanonicalEntryPointCode(address(new MockEntryPointForInvariant()));
        OwnerValidator validator = new OwnerValidator();
        hook = new RiskControlHook();
        PolicyManager policyManager = new PolicyManager(address(hook));
        GuardedAccountFactory factory =
            new GuardedAccountFactory(entryPoint, address(validator), address(hook), address(policyManager));
        handler = new AccountHandler(factory, policyManager);
        handler.configure();
        targetContract(address(handler));
    }

    // 测试不变量：受保护 Hook 始终保持安装
    function invariant_ProtectedHookRemainsInstalled() public view {
        assertTrue(handler.account().isModuleInstalled(4, address(hook)));
        assertEq(handler.account().riskHook(), address(hook));
    }
}
