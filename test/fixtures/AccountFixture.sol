// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {GuardedSmartAccount} from "../../src/account/GuardedSmartAccount.sol";
import {MockERC20, MockTarget} from "../mocks/MockContracts.sol";
import {BaseTest} from "./BaseTest.sol";

abstract contract AccountFixture is BaseTest {
    GuardedSmartAccount internal account;
    MockTarget internal target;
    MockERC20 internal token;
    address internal recipient = address(0xBEEF);

    // 提供测试所需的辅助处理
    function _setUpAccount(uint256 salt) internal {
        _setUpCore();
        account = _createAccount(salt);
        target = new MockTarget();
        token = new MockERC20();
        vm.deal(address(account), 100 ether);
        token.mint(address(account), 1_000 ether);
        _configurePolicy(account, address(0), 2 ether, 5 ether, 5);
        _configurePolicy(account, address(token), 100 ether, 300 ether, 5);
    }
}
