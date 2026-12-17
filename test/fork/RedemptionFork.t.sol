// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {GuardedAccountFactory} from "../../src/account/GuardedAccountFactory.sol";
import {GuardedSmartAccount} from "../../src/account/GuardedSmartAccount.sol";
import {OwnerValidator} from "../../src/validators/OwnerValidator.sol";
import {PolicyManager} from "../../src/policies/PolicyManager.sol";
import {RiskControlHook} from "../../src/hooks/RiskControlHook.sol";
import {ForkFixture} from "../fixtures/ForkFixture.sol";

contract RedemptionForkTest is ForkFixture {
    // 测试 Fork 中赎回时间锁保持正确状态机
    function test_ForkRedemptionTimelockKeepsItsStateMachine() public {
        address entryPointAddress = _selectConfiguredFork();
        OwnerValidator validator = new OwnerValidator();
        RiskControlHook hook = new RiskControlHook();
        PolicyManager policyManager = new PolicyManager(address(hook));
        GuardedAccountFactory factory =
            new GuardedAccountFactory(entryPointAddress, address(validator), address(hook), address(policyManager));
        address owner = vm.addr(0xA11CE);
        GuardedSmartAccount account = factory.createAccount(owner, address(this), 1 days, 1 hours, "", 707);

        vm.prank(owner);
        account.initiateRedemption();
        assertEq(account.riskState(), 1);

        vm.prank(owner);
        vm.expectRevert(bytes("Redemption timelock has not matured"));
        account.completeRedemption();

        vm.warp(block.timestamp + 1 days + 1);
        vm.prank(owner);
        account.completeRedemption();
        assertEq(account.riskState(), 3);
        assertTrue(account.isRiskBypassed());
    }
}
