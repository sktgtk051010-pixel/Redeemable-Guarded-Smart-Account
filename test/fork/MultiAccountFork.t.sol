// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {GuardedAccountFactory} from "../../src/account/GuardedAccountFactory.sol";
import {GuardedSmartAccount} from "../../src/account/GuardedSmartAccount.sol";
import {OwnerValidator} from "../../src/validators/OwnerValidator.sol";
import {PolicyManager} from "../../src/policies/PolicyManager.sol";
import {RiskControlHook} from "../../src/hooks/RiskControlHook.sol";
import {ForkFixture} from "../fixtures/ForkFixture.sol";

contract MultiAccountForkTest is ForkFixture {
    // 测试 Fork 中多个账户保持独立 Owner
    function test_ForkMultipleAccountsKeepIndependentOwners() public {
        address entryPointAddress = _selectConfiguredFork();
        OwnerValidator validator = new OwnerValidator();
        RiskControlHook hook = new RiskControlHook();
        PolicyManager policyManager = new PolicyManager(address(hook));
        GuardedAccountFactory factory =
            new GuardedAccountFactory(entryPointAddress, address(validator), address(hook), address(policyManager));
        address firstOwner = vm.addr(0xA11CE);
        address secondOwner = vm.addr(0xB0B);
        address payable first =
            payable(address(factory.createAccount(firstOwner, address(this), 1 days, 1 hours, "", 704)));
        address payable second =
            payable(address(factory.createAccount(secondOwner, address(this), 1 days, 1 hours, "", 705)));
        assertEq(GuardedSmartAccount(first).owner(), firstOwner);
        assertEq(GuardedSmartAccount(second).owner(), secondOwner);
        assertTrue(first != second);
    }
}
