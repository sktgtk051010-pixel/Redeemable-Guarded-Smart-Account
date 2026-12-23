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

contract ModuleLifecycleInvariantTest is CanonicalEntryPointFixture {
    RiskControlHook private hook;
    AccountHandler private handler;

    // 初始化测试账户、模块和策略配置；handler 额外拿到替代 Hook 与 Validator mock，用于制造对抗性调用
    function setUp() public {
        address entryPoint = _installCanonicalEntryPointCode(address(new MockEntryPointForInvariant()));
        OwnerValidator validator = new OwnerValidator();
        hook = new RiskControlHook();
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

    // 不变量：在包含“卸载 Hook / 替换 Hook / 安装第二个 Validator”尝试的随机动作序列下，
    // Hook 始终保持在装，riskHook() 始终等于初始化绑定的地址（对应模块生命周期约束）
    function invariant_ProtectedHookRemainsInstalled() public view {
        assertTrue(handler.account().isModuleInstalled(4, address(hook)));
        assertEq(handler.account().riskHook(), address(hook));
    }
}
