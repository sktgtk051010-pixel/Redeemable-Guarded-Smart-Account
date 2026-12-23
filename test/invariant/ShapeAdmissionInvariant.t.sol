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

/// @notice 验证 INV-01/INV-19 的序列级性质：账户侧调用形状准入不依赖 Risk Hook，
///         因此在包含赎回全流程、Executor 安装、Hook 对抗动作的任意序列后，
///         非治理 self-call 与 approve 形状都不得执行成功。
contract ShapeAdmissionInvariantTest is CanonicalEntryPointFixture {
    RiskControlHook private hook;
    AccountHandler private handler;

    // 初始化测试账户与策略，handler 额外拿到替代 Hook 与 Validator mock 以复用现有对抗动作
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

    // 不变量：任意序列后，非治理 self-call 与 approve 形状的成功次数都必须为 0
    // 序列可能把账户推进到 Redeemed，因此该断言同时覆盖“赎回后准入仍执行”这一侧
    function invariant_ShapeViolationsNeverExecute() public view {
        assertEq(handler.selfCallSuccesses(), 0, "non-governance self-call must never execute");
        assertEq(handler.approveSuccesses(), 0, "approve shape must never execute");
    }

    // 防空洞：证明对抗动作确实被模糊器调用过，避免断言因“从未尝试”而恒真
    function afterInvariant() public view {
        assertGt(handler.selfCallAttempts(), 0, "self-call adversarial action was never exercised");
        assertGt(handler.approveAttempts(), 0, "approve adversarial action was never exercised");
    }
}
