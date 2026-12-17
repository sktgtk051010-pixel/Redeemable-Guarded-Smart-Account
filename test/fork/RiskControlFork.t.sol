// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {GuardedAccountFactory} from "../../src/account/GuardedAccountFactory.sol";
import {GuardedSmartAccount} from "../../src/account/GuardedSmartAccount.sol";
import {OwnerValidator} from "../../src/validators/OwnerValidator.sol";
import {PolicyManager} from "../../src/policies/PolicyManager.sol";
import {RiskControlHook} from "../../src/hooks/RiskControlHook.sol";
import {DenylistPolicy} from "../../src/policies/DenylistPolicy.sol";
import {ForkFixture} from "../fixtures/ForkFixture.sol";
import {MockTarget} from "../mocks/MockContracts.sol";

contract RiskControlForkTest is ForkFixture {
    // 测试 Fork 中风控策略拒绝配置的目标
    function test_ForkRiskPolicyRejectsConfiguredTarget() public {
        address entryPointAddress = _selectConfiguredFork();
        OwnerValidator validator = new OwnerValidator();
        RiskControlHook hook = new RiskControlHook();
        PolicyManager policyManager = new PolicyManager(address(hook));
        GuardedAccountFactory factory =
            new GuardedAccountFactory(entryPointAddress, address(validator), address(hook), address(policyManager));
        address owner = vm.addr(0xA11CE);
        GuardedSmartAccount account = factory.createAccount(owner, address(this), 1 days, 1 hours, "", 703);
        MockTarget target = new MockTarget();
        vm.deal(address(account), 1 ether);
        policyManager.queueDenylistPolicyUpdate(address(account), address(target), true);
        vm.warp(block.timestamp + 1 hours + 1);
        policyManager.executeDenylistPolicyUpdate(address(account), address(target));
        vm.expectRevert(abi.encodeWithSelector(DenylistPolicy.BlacklistedTarget.selector, address(target)));
        vm.prank(owner);
        account.execute(bytes32(0), abi.encodePacked(address(target), uint256(1), bytes("")));
        assertEq(target.received(), 0);
    }
}
