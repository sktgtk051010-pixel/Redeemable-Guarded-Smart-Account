// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {GuardedSmartAccount} from "../../src/account/GuardedSmartAccount.sol";
import {CommonErrors} from "../../src/libraries/CommonErrors.sol";
import {AccountFixture} from "../fixtures/AccountFixture.sol";

contract InitializationSecurityTest is AccountFixture {
    // 初始化测试账户、模块和策略配置
    function setUp() public {
        _setUpCore();
    }

    // 测试账户构造器拒绝非 canonical EntryPoint
    function test_ConstructorRejectsNonCanonicalEntryPoint() public {
        address wrongEntryPoint = address(0xCAFE);
        vm.expectRevert(abi.encodeWithSelector(CommonErrors.InvalidEntryPoint.selector, wrongEntryPoint));
        new GuardedSmartAccount(wrongEntryPoint, address(this));
    }

    // 测试只有工厂初始化器可以初始化账户
    function test_OnlyFactoryInitializerCanInitialize() public {
        GuardedSmartAccount account = new GuardedSmartAccount(address(entryPoint), address(this));
        vm.expectRevert(GuardedSmartAccount.OnlyInitializer.selector);
        vm.prank(owner);
        account.initialize(
            owner,
            address(this),
            address(validator),
            address(hook),
            address(policyManager),
            REDEMPTION_DELAY,
            POLICY_DELAY,
            ""
        );
    }

    // 测试无效初始化输入按失败关闭
    function test_InvalidInitializationInputsFailClosed() public {
        GuardedSmartAccount account = new GuardedSmartAccount(address(entryPoint), address(this));
        vm.expectRevert(abi.encodeWithSelector(GuardedSmartAccount.InvalidOwner.selector, address(0)));
        account.initialize(
            address(0),
            address(this),
            address(validator),
            address(hook),
            address(policyManager),
            REDEMPTION_DELAY,
            POLICY_DELAY,
            ""
        );

        GuardedSmartAccount account2 = new GuardedSmartAccount(address(entryPoint), address(this));
        vm.expectRevert(CommonErrors.InvalidInitializationData.selector);
        account2.initialize(
            owner,
            address(this),
            address(validator),
            address(hook),
            address(policyManager),
            REDEMPTION_DELAY,
            POLICY_DELAY,
            abi.encode(secondOwner)
        );
    }

    // 测试账户初始化只能成功执行一次
    function test_InitializationIsOneShot() public {
        GuardedSmartAccount account = new GuardedSmartAccount(address(entryPoint), address(this));
        account.initialize(
            owner,
            address(this),
            address(validator),
            address(hook),
            address(policyManager),
            REDEMPTION_DELAY,
            POLICY_DELAY,
            ""
        );
        vm.expectRevert(abi.encodeWithSelector(CommonErrors.AlreadyInitialized.selector, address(account)));
        account.initialize(
            owner,
            address(this),
            address(validator),
            address(hook),
            address(policyManager),
            REDEMPTION_DELAY,
            POLICY_DELAY,
            ""
        );
    }
}
