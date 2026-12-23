// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {Vm} from "forge-std/Vm.sol";
import {GuardedAccountFactory} from "../../src/account/GuardedAccountFactory.sol";
import {GuardedSmartAccount} from "../../src/account/GuardedSmartAccount.sol";
import {PolicyManager} from "../../src/policies/PolicyManager.sol";
import {PolicyTypes} from "../../src/libraries/PolicyTypes.sol";
import {MockExecutor, MockTarget} from "../mocks/MockContracts.sol";
import {MockApproveTarget} from "../mocks/InvariantMocks.sol";

contract AccountHandler {
    Vm private constant VM = Vm(address(uint160(uint256(keccak256("hevm cheat code")))));
    bytes32 private constant SINGLE_MODE = bytes32(0);

    GuardedSmartAccount public immutable account;
    PolicyManager public immutable policyManager;
    MockTarget public immutable target;
    MockApproveTarget public immutable approveTarget;
    MockExecutor public immutable executor;
    address public immutable hook;
    address public immutable alternateHook;
    address public immutable validatorMock;
    bool public configured;
    uint8 public expectedRedemptionState;
    uint256 public selfCallAttempts;
    uint256 public selfCallSuccesses;
    uint256 public approveAttempts;
    uint256 public approveSuccesses;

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
        approveTarget = new MockApproveTarget();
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

    // 对抗性动作：以账户自身为目标、非治理 selector 的 self-call，预期被账户侧准入拒绝
    // 使用账户本身实现的只读 selector，确保“准入一旦失效该调用就会成功”，断言因此可证伪
    function trySelfCallNonGovernance() external {
        selfCallAttempts++;
        try account.execute(
            SINGLE_MODE, abi.encodePacked(address(account), uint256(0), abi.encodeWithSignature("redemptionState()"))
        ) {
            selfCallSuccesses++;
        } catch {}
    }

    // 对抗性动作：68 字节 approve(address,uint256) 形状，长度合法但 selector 不在准入集合内，预期被拒绝
    // approve 的 calldata 长度与 transfer 相同，因此这条动作专门证明拦截依据是 selector 而不是长度；
    // 目标 MockApproveTarget 无条件返回 true，确保“未执行”由准入保证而不是目标自身失败
    function tryApproveShape() external {
        approveAttempts++;
        try account.execute(
            SINGLE_MODE,
            abi.encodePacked(
                address(approveTarget),
                uint256(0),
                abi.encodeWithSignature("approve(address,uint256)", address(this), uint256(1))
            )
        ) {
            approveSuccesses++;
        } catch {}
    }
}
