// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {AccountFixture} from "../fixtures/AccountFixture.sol";
import {Execution} from "../../src/interfaces/AccountInterfaces.sol";

contract AccountGasTest is AccountFixture {
    // 初始化测试账户、模块和策略配置
    function setUp() public {
        _setUpAccount(501);
    }

    // 测试记录账户单笔执行的 Gas 基线
    function test_Gas_AccountSingleExecution() public {
        vm.prank(owner);
        account.execute(SINGLE_MODE, _singleNative(address(target), 0.1 ether));
        assertEq(target.received(), 0.1 ether);
    }

    // 测试记录账户批量执行的 Gas 基线
    function test_Gas_AccountBatchExecution() public {
        Execution[] memory calls = new Execution[](2);
        calls[0] = Execution(address(target), 0.1 ether, bytes(""));
        calls[1] = Execution(address(target), 0.2 ether, bytes(""));
        vm.prank(owner);
        account.execute(BATCH_MODE, abi.encode(calls));
        assertEq(target.received(), 0.3 ether);
    }
}
