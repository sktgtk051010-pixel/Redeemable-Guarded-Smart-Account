// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {AccountExecutionGuard} from "../../../src/account/AccountExecutionGuard.sol";
import {CommonErrors} from "../../../src/libraries/CommonErrors.sol";
import {PolicyTypes} from "../../../src/libraries/PolicyTypes.sol";
import {AccountFixture} from "../../fixtures/AccountFixture.sol";
import {
    MockMalformedToken,
    MockNoReturnToken,
    MockReentrantToken,
    MockReentrantTarget,
    MockRevertingTarget
} from "../../mocks/MockContracts.sol";

contract AccountExecutionGuardTest is AccountFixture {
    // 初始化测试账户、模块和策略配置
    function setUp() public {
        _setUpAccount(11);
    }

    // 测试 ERC-20 不返回数据时转账被拒绝，且不留下窗口计数
    function test_RevertWhen_ERC20ReturnsNoData() public {
        MockNoReturnToken tokenWithoutReturn = new MockNoReturnToken();
        tokenWithoutReturn.mint(address(account), 10 ether);
        _configurePolicy(account, address(tokenWithoutReturn), 10 ether, 20 ether, 2);

        vm.expectRevert(abi.encodeWithSelector(AccountExecutionGuard.CallFailed.selector, bytes("")));
        vm.prank(owner);
        account.execute(SINGLE_MODE, _singleToken(address(tokenWithoutReturn), recipient, 1 ether));

        _assertNoWindowUsageConsumed(address(tokenWithoutReturn));
    }

    // 测试 ERC-20 返回格式错误时转账被拒绝，且不留下窗口计数
    function test_RevertWhen_ERC20ReturnsMalformedData() public {
        MockMalformedToken malformed = new MockMalformedToken();
        _configurePolicy(account, address(malformed), 10 ether, 20 ether, 2);

        vm.expectRevert(abi.encodeWithSelector(AccountExecutionGuard.CallFailed.selector, abi.encode(bytes(""))));
        vm.prank(owner);
        account.execute(SINGLE_MODE, _singleToken(address(malformed), recipient, 1 ether));

        _assertNoWindowUsageConsumed(address(malformed));
    }

    // 断言失败的 token 转账没有消耗金额或次数窗口
    function _assertNoWindowUsageConsumed(address asset) private view {
        (PolicyTypes.AmountPolicy memory amountPolicy, PolicyTypes.FrequencyPolicy memory frequencyPolicy) =
            policyManager.assetPolicies(address(account), asset);
        assertEq(amountPolicy.spentInWindow, 0);
        assertEq(frequencyPolicy.txCount, 0);
    }

    // 测试重入目标不能再次取得账户执行权限
    function test_ReentrantTargetCannotReenterAccountExecution() public {
        MockReentrantTarget reentrant = new MockReentrantTarget(account);
        _configurePolicy(account, address(0), 2 ether, 4 ether, 2);

        vm.expectRevert(
            abi.encodeWithSelector(
                AccountExecutionGuard.CallFailed.selector,
                abi.encodeWithSelector(CommonErrors.Unauthorized.selector, address(reentrant))
            )
        );
        vm.prank(owner);
        account.execute(SINGLE_MODE, _singleNative(address(reentrant), 1 ether));
    }

    // 测试恶意 Token 的 transfer 回调不能重新取得账户执行权限
    function test_MaliciousTokenCallbackCannotReenterAccount() public {
        MockReentrantToken maliciousToken = new MockReentrantToken(account);
        uint256 amount = 1 ether;
        maliciousToken.mint(address(account), amount);
        _configurePolicy(account, address(maliciousToken), 2 ether, 4 ether, 2);

        vm.prank(owner);
        account.execute(SINGLE_MODE, _singleToken(address(maliciousToken), recipient, amount));

        assertTrue(maliciousToken.reentryAttempted());
        assertFalse(maliciousToken.reentrySucceeded());
        assertEq(maliciousToken.balanceOf(recipient), amount);

        (PolicyTypes.AmountPolicy memory amountPolicy, PolicyTypes.FrequencyPolicy memory frequencyPolicy) =
            policyManager.assetPolicies(address(account), address(maliciousToken));
        assertEq(amountPolicy.spentInWindow, amount);
        assertEq(frequencyPolicy.txCount, 1);
    }

    // 测试目标失败时不会消耗策略计数
    function test_FailedTargetDoesNotConsumePolicyCounters() public {
        MockRevertingTarget revertingTarget = new MockRevertingTarget();
        _configurePolicyWithWindow(account, address(0), 1 ether, 1 ether, 1, 1 days);

        vm.expectRevert(
            abi.encodeWithSelector(
                AccountExecutionGuard.CallFailed.selector, abi.encodeWithSignature("Error(string)", "target failure")
            )
        );
        vm.prank(owner);
        account.execute(SINGLE_MODE, abi.encodePacked(address(revertingTarget), uint256(1), bytes("")));

        vm.prank(owner);
        account.execute(SINGLE_MODE, _singleNative(address(target), 1 ether));
        assertEq(target.received(), 1 ether);
    }
}
