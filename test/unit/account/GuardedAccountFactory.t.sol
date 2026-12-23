// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {Test} from "forge-std/Test.sol";
import {GuardedAccountFactory} from "../../../src/account/GuardedAccountFactory.sol";
import {GuardedSmartAccount} from "../../../src/account/GuardedSmartAccount.sol";
import {RiskControlHook} from "../../../src/hooks/RiskControlHook.sol";
import {CommonErrors} from "../../../src/libraries/CommonErrors.sol";
import {RiskEvents} from "../../../src/libraries/RiskEvents.sol";
import {RedemptionManager} from "../../../src/redemption/RedemptionManager.sol";
import {BaseTest} from "../../fixtures/BaseTest.sol";
import {MockBadModule} from "../../mocks/MockContracts.sol";

contract GuardedAccountFactoryTest is BaseTest, RiskEvents {
    // 初始化测试账户、模块和策略配置
    function setUp() public {
        _setUpCore();
    }

    // 测试 CREATE2 地址预测与原子初始化
    function test_Create2AddressAndAtomicInitialization() public {
        uint256 userNonce = 77;
        bytes32 effectiveSalt = factory.deriveSalt(owner, policyAdmin, REDEMPTION_DELAY, POLICY_DELAY, "", userNonce);
        address predicted = factory.getAddress(owner, policyAdmin, REDEMPTION_DELAY, POLICY_DELAY, "", userNonce);
        vm.expectEmit(true, true, true, true, address(factory));
        emit AccountCreated(predicted, owner, effectiveSalt, userNonce);
        GuardedSmartAccount account = _createAccount(userNonce);

        assertEq(address(account), predicted);
        assertTrue(account.initialized());
        assertEq(account.owner(), owner);
        assertEq(account.policyAdmin(), policyAdmin);
        assertEq(address(factory.entryPoint()), address(entryPoint));
        assertEq(factory.validator(), address(validator));
        assertEq(factory.riskHook(), address(hook));
        assertEq(factory.policyManager(), address(policyManager));
    }

    // 测试相同 Owner、配置和 userNonce 返回已有账户
    function test_DuplicateUserNonceReturnsExistingAccount() public {
        GuardedSmartAccount first = _createAccount(1);
        GuardedSmartAccount second = factory.createAccount(owner, policyAdmin, REDEMPTION_DELAY, POLICY_DELAY, "", 1);
        assertEq(address(second), address(first));
        assertEq(second.owner(), owner);
    }

    // 测试不同 Owner 使用相同 userNonce 时得到不同账户地址
    function test_SameUserNonceWithDifferentOwnersProducesDifferentAddresses() public view {
        address firstAddress = factory.getAddress(owner, policyAdmin, REDEMPTION_DELAY, POLICY_DELAY, "", 0);
        address secondAddress = factory.getAddress(secondOwner, policyAdmin, REDEMPTION_DELAY, POLICY_DELAY, "", 0);
        assertTrue(firstAddress != secondAddress);
    }

    // 测试不同初始化配置不会复用同一个预测地址
    function test_DifferentConfigurationProducesDifferentAddresses() public view {
        address firstAddress = factory.getAddress(owner, policyAdmin, REDEMPTION_DELAY, POLICY_DELAY, "", 0);
        address differentAdmin = factory.getAddress(owner, address(0xCAFE), REDEMPTION_DELAY, POLICY_DELAY, "", 0);
        address differentRedemptionDelay =
            factory.getAddress(owner, policyAdmin, REDEMPTION_DELAY + 1, POLICY_DELAY, "", 0);
        address differentPolicyDelay = factory.getAddress(owner, policyAdmin, REDEMPTION_DELAY, POLICY_DELAY + 1, "", 0);
        address explicitOwnerData =
            factory.getAddress(owner, policyAdmin, REDEMPTION_DELAY, POLICY_DELAY, abi.encode(owner), 0);

        assertTrue(firstAddress != differentAdmin);
        assertTrue(firstAddress != differentRedemptionDelay);
        assertTrue(firstAddress != differentPolicyDelay);
        assertEq(firstAddress, explicitOwnerData);
    }

    // 测试攻击者复制全部参数提前部署时账户仍属于用户
    function test_FrontRunWithExactConfigurationCannotTakeOwnership() public {
        uint256 userNonce = 9;
        address predicted = factory.getAddress(owner, policyAdmin, REDEMPTION_DELAY, POLICY_DELAY, "", userNonce);
        vm.deal(predicted, 1 ether);

        vm.prank(secondOwner);
        GuardedSmartAccount deployedFirst =
            factory.createAccount(owner, policyAdmin, REDEMPTION_DELAY, POLICY_DELAY, "", userNonce);

        assertEq(address(deployedFirst), predicted);
        assertEq(deployedFirst.owner(), owner);
        assertEq(address(deployedFirst).balance, 1 ether);

        vm.prank(secondOwner);
        vm.expectRevert(abi.encodeWithSelector(CommonErrors.Unauthorized.selector, secondOwner));
        deployedFirst.execute(SINGLE_MODE, _singleNative(address(0xCAFE), 0.1 ether));
    }

    // 测试初始化失败时不会留下账户代码
    function test_FailedInitializationLeavesNoDeployedCode() public {
        uint256 userNonce = 2;
        address predicted = factory.getAddress(owner, policyAdmin, REDEMPTION_DELAY, POLICY_DELAY, "", userNonce);
        vm.expectRevert(abi.encodeWithSelector(GuardedSmartAccount.InvalidOwner.selector, address(0)));
        factory.createAccount(address(0), policyAdmin, REDEMPTION_DELAY, POLICY_DELAY, "", userNonce);
        assertEq(predicted.code.length, 0);

        vm.expectRevert(RedemptionManager.RedemptionDelayRequired.selector);
        factory.createAccount(owner, policyAdmin, 0, POLICY_DELAY, "", userNonce + 1);

        vm.expectRevert(CommonErrors.InvalidInitializationData.selector);
        factory.createAccount(
            owner, policyAdmin, REDEMPTION_DELAY, POLICY_DELAY, abi.encode(secondOwner), userNonce + 2
        );
    }

    // 测试 canonical 地址存在但没有代码时，工厂与账户构造器都必须拒绝
    // 覆盖 EntryPointConfig.requireCanonicalV07 的 code.length == 0 分支（其余用例的 canonical 地址总有注入代码）
    function test_ConstructorRejectsCanonicalEntryPointWithoutCode() public {
        vm.etch(address(entryPoint), bytes(""));
        assertEq(address(entryPoint).code.length, 0);

        vm.expectRevert(abi.encodeWithSelector(CommonErrors.InvalidEntryPoint.selector, address(entryPoint)));
        new GuardedAccountFactory(address(entryPoint), address(validator), address(hook), address(policyManager));

        vm.expectRevert(abi.encodeWithSelector(CommonErrors.InvalidEntryPoint.selector, address(entryPoint)));
        new GuardedSmartAccount(address(entryPoint), address(this));
    }

    // 测试构造函数拒绝无效 canonical 模块
    function test_ConstructorRejectsInvalidCanonicalModules() public {
        vm.expectRevert(abi.encodeWithSelector(CommonErrors.InvalidEntryPoint.selector, address(0)));
        new GuardedAccountFactory(address(0), address(validator), address(hook), address(policyManager));

        address wrongEntryPoint = address(0xCAFE);
        vm.expectRevert(abi.encodeWithSelector(CommonErrors.InvalidEntryPoint.selector, wrongEntryPoint));
        new GuardedAccountFactory(wrongEntryPoint, address(validator), address(hook), address(policyManager));

        RiskControlHook deployedWrongEntryPoint = new RiskControlHook();
        vm.expectRevert(
            abi.encodeWithSelector(CommonErrors.InvalidEntryPoint.selector, address(deployedWrongEntryPoint))
        );
        new GuardedAccountFactory(
            address(deployedWrongEntryPoint), address(validator), address(hook), address(policyManager)
        );

        MockBadModule wrongValidator = new MockBadModule(2);
        vm.expectRevert(abi.encodeWithSelector(CommonErrors.UnsupportedModuleType.selector, uint256(1)));
        new GuardedAccountFactory(address(entryPoint), address(wrongValidator), address(hook), address(policyManager));

        MockBadModule wrongHook = new MockBadModule(3);
        vm.expectRevert(abi.encodeWithSelector(CommonErrors.UnsupportedModuleType.selector, uint256(4)));
        new GuardedAccountFactory(address(entryPoint), address(validator), address(wrongHook), address(policyManager));

        RiskControlHook otherHook = new RiskControlHook();
        vm.expectRevert(
            abi.encodeWithSelector(
                CommonErrors.TrustedHookMismatch.selector, address(policyManager), address(otherHook), address(hook)
            )
        );
        new GuardedAccountFactory(address(entryPoint), address(validator), address(otherHook), address(policyManager));
    }

    // 测试账户实现字节码哈希具有确定性
    function test_ImplementationHashIsDeterministic() public view {
        assertEq(factory.implementationBytecodeHash(), keccak256(type(GuardedSmartAccount).creationCode));
        assertEq(
            factory.getAddress(owner, policyAdmin, REDEMPTION_DELAY, POLICY_DELAY, "", 1),
            factory.getAddress(owner, policyAdmin, REDEMPTION_DELAY, POLICY_DELAY, "", 1)
        );
        assertTrue(
            factory.getAddress(owner, policyAdmin, REDEMPTION_DELAY, POLICY_DELAY, "", 1)
                != factory.getAddress(owner, policyAdmin, REDEMPTION_DELAY, POLICY_DELAY, "", 2)
        );
    }
}
