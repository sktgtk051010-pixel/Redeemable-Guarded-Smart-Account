// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {Vm} from "forge-std/Vm.sol";
import {GuardedAccountFactory} from "../../src/account/GuardedAccountFactory.sol";
import {GuardedSmartAccount} from "../../src/account/GuardedSmartAccount.sol";
import {PolicyManager} from "../../src/policies/PolicyManager.sol";
import {PolicyTypes} from "../../src/libraries/PolicyTypes.sol";
import {MockExecutor, MockTarget} from "../mocks/MockContracts.sol";

contract AccountHandler {
    Vm private constant VM = Vm(address(uint160(uint256(keccak256("hevm cheat code")))));
    bytes32 private constant SINGLE_MODE = bytes32(0);

    GuardedSmartAccount public immutable account;
    PolicyManager public immutable policyManager;
    MockTarget public immutable target;
    MockExecutor public immutable executor;
    address public immutable hook;
    address public immutable alternateHook;
    address public immutable validatorMock;
    bool public configured;
    uint8 public expectedRedemptionState;

    // 初始化测试模拟合约
    // hook 与 alternateHook 用于制造“卸载/替换 Hook”的对抗性调用，validatorMock 用于制造“重复安装 Validator”的调用
    constructor(
        GuardedAccountFactory factory_,
        PolicyManager policyManager_,
        address hook_,
        address alternateHook_,
        address validatorMock_
    ) {
        policyManager = policyManager_;
        hook = hook_;
        alternateHook = alternateHook_;
        validatorMock = validatorMock_;
        account = factory_.createAccount(address(this), address(this), 1 days, 1 hours, "", 9991);
        target = new MockTarget();
        executor = new MockExecutor();
        VM.deal(address(account), 100 ether);
    }

    // 提供测试用的辅助接口或模拟调用
    function configure() external {
        if (configured) return;
        policyManager.queueLimitPolicyUpdate(
            address(account),
            address(0),
            true,
            PolicyTypes.AmountInput({
                maxSingleAmount: 2 ether, maxWindowAmount: 5 ether, windowSeconds: uint32(1 days)
            }),
            PolicyTypes.FrequencyInput({maxTxCount: 5, windowSeconds: uint32(1 days)})
        );
        VM.warp(block.timestamp + 1 hours + 1);
        policyManager.executeLimitPolicyUpdate(address(account), address(0));
        configured = true;
    }

    // 提供测试用的辅助接口或模拟调用
    function ownerTransfer(uint256 rawAmount) external {
        if (!configured) return;
        uint256 amount = (rawAmount % 2 ether) + 1;
        account.execute(SINGLE_MODE, abi.encodePacked(address(target), amount, bytes("")));
    }

    // 提供测试用的辅助接口或模拟调用
    function startRedemption() external {
        account.initiateRedemption();
        expectedRedemptionState = uint8(PolicyTypes.RedemptionState.RedemptionPending);
    }

    // 提供测试用的辅助接口或模拟调用
    function cancelRedemption() external {
        account.cancelRedemption();
        expectedRedemptionState = uint8(PolicyTypes.RedemptionState.Active);
    }

    // 提供测试用的辅助接口或模拟调用
    function matureRedemption() external {
        account.matureRedemption();
        expectedRedemptionState = uint8(PolicyTypes.RedemptionState.Redeemable);
    }

    // 提供测试用的辅助接口或模拟调用
    function completeRedemption() external {
        account.completeRedemption();
        expectedRedemptionState = uint8(PolicyTypes.RedemptionState.Redeemed);
    }

    // 提供测试用的辅助接口或模拟调用
    function advanceTime(uint256 rawSeconds) external {
        VM.warp(block.timestamp + (rawSeconds % 2 days));
    }

    // 提供测试用的辅助接口或模拟调用
    function installExecutor() external {
        account.installModule(2, address(executor), "");
    }

    // 提供测试用的辅助接口或模拟调用
    function uninstallExecutor() external {
        account.uninstallModule(2, address(executor), "");
    }

    // 对抗性动作：尝试卸载受保护 Hook，预期被 ModuleLifecycleGuard 拒绝
    function tryUninstallHook() external {
        account.uninstallModule(4, hook, "");
    }

    // 对抗性动作：尝试用另一个 Hook 实例替换当前 Hook，预期被拒绝
    function tryReplaceHook() external {
        account.installModule(4, alternateHook, "");
    }

    // 对抗性动作：尝试在已有 Validator 的情况下安装第二个 Validator，预期被拒绝
    function tryInstallSecondValidator() external {
        account.installModule(1, validatorMock, "");
    }
}
