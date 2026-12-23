// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {PolicyTypes} from "../../src/libraries/PolicyTypes.sol";
import {AmountLimitPolicy} from "../../src/policies/AmountLimitPolicy.sol";
import {MockERC20} from "../mocks/MockContracts.sol";
import {AccountFixture} from "../fixtures/AccountFixture.sol";

contract RedemptionGovernanceIntegrationTest is AccountFixture {
    // 初始化测试账户、模块和策略配置
    function setUp() public {
        _setUpAccount(103);
    }

    // 测试 self-call 治理通过 Hook 使用账户自身权限
    function test_SelfCallGovernanceUsesAccountAuthorityThroughHook() public {
        bytes memory initiate = abi.encodeWithSignature("initiateRedemption()");
        vm.prank(owner);
        account.execute(SINGLE_MODE, abi.encodePacked(address(account), uint256(0), initiate));
        assertEq(account.riskState(), uint8(PolicyTypes.RedemptionState.RedemptionPending));

        vm.expectRevert(
            abi.encodeWithSelector(AmountLimitPolicy.SingleLimitExceeded.selector, address(0), 3 ether, 2 ether)
        );
        vm.prank(owner);
        account.execute(SINGLE_MODE, _singleNative(address(target), 3 ether));

        vm.warp(block.timestamp + REDEMPTION_DELAY);
        bytes memory complete = abi.encodeWithSignature("completeRedemption()");
        vm.prank(owner);
        account.execute(SINGLE_MODE, abi.encodePacked(address(account), uint256(0), complete));
        assertTrue(account.isRiskBypassed());

        vm.prank(owner);
        account.execute(SINGLE_MODE, _singleNative(address(target), 10 ether));
        assertEq(target.received(), 10 ether);
    }

    // 赎回旁路后策略层完全不参与：从未配置过的代币同样可以转出，Active 阶段对照仍被拒绝
    function test_UnconfiguredAssetIsRejectedWhileActiveAndAllowedAfterRedemption() public {
        MockERC20 unconfigured = new MockERC20();
        unconfigured.mint(address(account), 100 ether);

        vm.expectRevert(abi.encodeWithSelector(AmountLimitPolicy.PolicyMissing.selector, address(unconfigured)));
        vm.prank(owner);
        account.execute(SINGLE_MODE, _singleToken(address(unconfigured), recipient, 1 ether));

        bytes memory initiate = abi.encodeWithSignature("initiateRedemption()");
        vm.prank(owner);
        account.execute(SINGLE_MODE, abi.encodePacked(address(account), uint256(0), initiate));
        vm.warp(block.timestamp + REDEMPTION_DELAY);
        bytes memory complete = abi.encodeWithSignature("completeRedemption()");
        vm.prank(owner);
        account.execute(SINGLE_MODE, abi.encodePacked(address(account), uint256(0), complete));
        assertTrue(account.isRiskBypassed());

        vm.prank(owner);
        account.execute(SINGLE_MODE, _singleToken(address(unconfigured), recipient, 1 ether));
        assertEq(unconfigured.balanceOf(recipient), 1 ether, "unconfigured asset must move after redemption");
        assertEq(unconfigured.balanceOf(address(account)), 99 ether);
    }
}
