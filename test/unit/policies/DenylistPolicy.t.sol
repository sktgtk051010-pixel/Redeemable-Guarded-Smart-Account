// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {Test} from "forge-std/Test.sol";
import {DenylistPolicy} from "../../../src/policies/DenylistPolicy.sol";
import {PolicyTypes} from "../../../src/libraries/PolicyTypes.sol";
import {CommonErrors} from "../../../src/libraries/CommonErrors.sol";

contract DenylistPolicyTest is Test {
    DenylistPolicy private policy;
    address private account = address(0xA1);
    address private target = address(0xA2);
    address private asset = address(0xA3);
    address private recipient = address(0xA4);

    // 初始化测试账户、模块和策略配置
    function setUp() public {
        policy = new DenylistPolicy(address(this));
        assertEq(policy.policyManager(), address(this));
        assertEq(policy.manager(), address(this));
    }

    // 测试安装和 denylist 规则按账户隔离
    function test_InstallAndDenylistRulesAreAccountScoped() public {
        policy.onAccountInstall(account);
        policy.setDenylisted(account, target, true);
        assertTrue(policy.denylisted(account, target));
        assertFalse(policy.denylisted(address(0xB1), target));

        PolicyTypes.RiskContext memory context = _context(target, address(0), recipient);
        vm.expectRevert(abi.encodeWithSelector(DenylistPolicy.BlacklistedTarget.selector, target));
        policy.check(context);

        policy.setDenylisted(account, target, false);
        policy.setDenylisted(account, asset, true);
        context = _context(address(0xB2), asset, recipient);
        vm.expectRevert(abi.encodeWithSelector(DenylistPolicy.BlacklistedAsset.selector, asset));
        policy.check(context);

        policy.setDenylisted(account, asset, false);
        policy.setDenylisted(account, recipient, true);
        context = _context(address(0xB2), address(0), recipient);
        vm.expectRevert(abi.encodeWithSelector(DenylistPolicy.BlacklistedRecipient.selector, recipient));
        policy.check(context);
    }

    // 测试未授权调用和无效地址均被拒绝
    function test_RevertWhen_UnauthorizedOrInvalidAddress() public {
        vm.expectRevert(DenylistPolicy.OnlyPolicyManager.selector);
        vm.prank(address(0xB0));
        policy.onAccountInstall(account);

        vm.expectRevert(abi.encodeWithSelector(CommonErrors.InvalidAccount.selector, address(0)));
        policy.onAccountInstall(address(0));

        vm.expectRevert(abi.encodeWithSelector(CommonErrors.InvalidAccount.selector, address(0)));
        policy.setDenylisted(address(0), target, true);

        vm.expectRevert(abi.encodeWithSelector(CommonErrors.InvalidTarget.selector, address(0)));
        policy.setDenylisted(account, address(0), true);

        vm.expectRevert(DenylistPolicy.OnlyPolicyManager.selector);
        vm.prank(address(0xB0));
        policy.check(_context(target, address(0), recipient));
    }

    // 测试构造函数拒绝零地址 PolicyManager
    function test_ConstructorRejectsZeroManager() public {
        vm.expectRevert(abi.encodeWithSelector(CommonErrors.InvalidPolicyManager.selector, address(0)));
        new DenylistPolicy(address(0));
    }

    // 构造测试用的风险策略上下文
    function _context(address target_, address asset_, address recipient_)
        private
        view
        returns (PolicyTypes.RiskContext memory context)
    {
        context = PolicyTypes.RiskContext({
            account: account,
            caller: address(this),
            target: target_,
            asset: asset_,
            recipient: recipient_,
            amount: 1,
            value: 0,
            selector: bytes4(0),
            kind: PolicyTypes.CallKind.NativeTransfer
        });
    }
}
