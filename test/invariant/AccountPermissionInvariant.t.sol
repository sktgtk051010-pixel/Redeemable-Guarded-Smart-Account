// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {GuardedAccountFactory} from "../../src/account/GuardedAccountFactory.sol";
import {PolicyManager} from "../../src/policies/PolicyManager.sol";
import {RiskControlHook} from "../../src/hooks/RiskControlHook.sol";
import {OwnerValidator} from "../../src/validators/OwnerValidator.sol";
import {AccountHandler} from "../handlers/AccountHandler.sol";
import {CanonicalEntryPointFixture} from "../fixtures/CanonicalEntryPointFixture.sol";

contract AccountPermissionInvariantTest is CanonicalEntryPointFixture {
    GuardedAccountFactory private factory;
    PolicyManager private policyManager;
    RiskControlHook private hook;
    OwnerValidator private validator;
    AccountHandler private handler;

    // 初始化测试账户、模块和策略配置
    function setUp() public {
        address entryPoint = _installCanonicalEntryPointCode(address(new MockEntryPointForInvariant()));
        validator = new OwnerValidator();
        hook = new RiskControlHook();
        policyManager = new PolicyManager(address(hook));
        factory = new GuardedAccountFactory(entryPoint, address(validator), address(hook), address(policyManager));
        handler = new AccountHandler(factory, policyManager);
        handler.configure();
        targetContract(address(handler));
    }

    // 测试不变量：Owner 与 Hook 始终保持绑定
    function invariant_OwnerAndHookRemainBound() public view {
        assertEq(handler.account().owner(), address(handler));
        assertEq(handler.account().riskHook(), address(hook));
        assertEq(handler.account().policyManager(), address(policyManager));
        assertTrue(handler.account().isModuleInstalled(4, address(hook)));
    }
}

contract MockEntryPointForInvariant {
    // 提供测试用的辅助接口或模拟调用
    function getUserOpHash(bytes calldata) external pure returns (bytes32) {
        return bytes32(0);
    }
}
