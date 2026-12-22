// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {GuardedAccountFactory} from "../../src/account/GuardedAccountFactory.sol";
import {GuardedSmartAccount} from "../../src/account/GuardedSmartAccount.sol";
import {AccountExecutionGuard} from "../../src/account/AccountExecutionGuard.sol";
import {OwnerValidator} from "../../src/validators/OwnerValidator.sol";
import {PolicyManager} from "../../src/policies/PolicyManager.sol";
import {RiskControlHook} from "../../src/hooks/RiskControlHook.sol";
import {IAccountExecute, PackedUserOperation} from "../../src/interfaces/AccountInterfaces.sol";
import {PolicyTypes} from "../../src/libraries/PolicyTypes.sol";
import {ForkFixture, IRealEntryPointV07} from "../fixtures/ForkFixture.sol";
import {MockRevertingTarget, MockTarget, MockValidationDataValidator} from "../mocks/MockContracts.sol";

contract UserOperationForkTest is ForkFixture {
    struct OwnerScenario {
        IRealEntryPointV07 entryPoint;
        GuardedSmartAccount account;
        MockTarget target;
        uint256 ownerKey;
        address beneficiary;
    }

    event UserOperationRevertReason(
        bytes32 indexed userOpHash, address indexed sender, uint256 nonce, bytes revertReason
    );

    // 测试真实 EntryPoint 可以完整执行一笔带 Owner 签名的 UserOperation
    function test_ForkHandleOpsUsesRealEntryPoint() public {
        OwnerScenario memory scenario = _deployOwnerScenario(702);
        PackedUserOperation memory userOp = _nativeUserOp(scenario.entryPoint, scenario.account, scenario.target);
        userOp.signature = _sign(scenario.ownerKey, scenario.entryPoint.getUserOpHash(userOp));

        PackedUserOperation[] memory ops = new PackedUserOperation[](1);
        ops[0] = userOp;
        scenario.entryPoint.handleOps(ops, payable(scenario.beneficiary));

        assertEq(scenario.target.received(), 0.1 ether);
        assertEq(scenario.entryPoint.getNonce(address(scenario.account), 0), userOp.nonce + 1);
    }

    // 测试真实 EntryPoint 拒绝无效签名且不执行目标、不推进 nonce
    function test_ForkRealEntryPointRejectsInvalidSignature() public {
        OwnerScenario memory scenario = _deployOwnerScenario(703);
        PackedUserOperation memory userOp = _nativeUserOp(scenario.entryPoint, scenario.account, scenario.target);
        userOp.signature = _sign(scenario.ownerKey + 1, scenario.entryPoint.getUserOpHash(userOp));

        PackedUserOperation[] memory ops = new PackedUserOperation[](1);
        ops[0] = userOp;
        (bool success, bytes memory revertData) = address(scenario.entryPoint)
            .call(abi.encodeWithSelector(IRealEntryPointV07.handleOps.selector, ops, payable(scenario.beneficiary)));

        assertFalse(success);
        assertGt(revertData.length, 0);
        assertEq(scenario.target.received(), 0);
        assertEq(scenario.entryPoint.getNonce(address(scenario.account), 0), userOp.nonce);
    }

    // 测试真实 EntryPoint 拒绝没有部署代码且没有 initCode 的 sender；账户内部的 sender
    // 不匹配由单元测试覆盖，因为真实 EntryPoint 总是按 userOp.sender dispatch 到该地址。
    function test_ForkRealEntryPointRejectsUndeployedSender() public {
        address entryPointAddress = _selectConfiguredFork();
        IRealEntryPointV07 entryPoint = IRealEntryPointV07(entryPointAddress);
        (, address undeployedSender) = _findUnusedOwnerKey();
        assertEq(undeployedSender.code.length, 0);

        PackedUserOperation memory userOp =
            _forkUserOp(undeployedSender, bytes(""), entryPoint.getNonce(undeployedSender, 0));
        PackedUserOperation[] memory ops = new PackedUserOperation[](1);
        ops[0] = userOp;
        (bool success,) = address(entryPoint)
            .call(abi.encodeWithSelector(IRealEntryPointV07.handleOps.selector, ops, payable(address(this))));

        assertFalse(success);
        assertEq(entryPoint.getNonce(undeployedSender, 0), userOp.nonce);
    }

    // 测试真实 EntryPoint 拒绝同一 nonce 的 UserOperation 重放
    function test_ForkRealEntryPointRejectsNonceReplay() public {
        OwnerScenario memory scenario = _deployOwnerScenario(704);
        PackedUserOperation memory userOp = _nativeUserOp(scenario.entryPoint, scenario.account, scenario.target);
        userOp.signature = _sign(scenario.ownerKey, scenario.entryPoint.getUserOpHash(userOp));

        PackedUserOperation[] memory ops = new PackedUserOperation[](1);
        ops[0] = userOp;
        scenario.entryPoint.handleOps(ops, payable(scenario.beneficiary));

        (bool success, bytes memory revertData) = address(scenario.entryPoint)
            .call(abi.encodeWithSelector(IRealEntryPointV07.handleOps.selector, ops, payable(scenario.beneficiary)));

        assertFalse(success);
        assertGt(revertData.length, 0);
        assertEq(scenario.target.received(), 0.1 ether);
        assertEq(scenario.entryPoint.getNonce(address(scenario.account), 0), userOp.nonce + 1);
    }

    // 测试真实 EntryPoint 捕获执行阶段失败，并保留 UserOperation 的 nonce 消耗
    function test_ForkRealEntryPointReportsExecutionFailureAfterValidation() public {
        OwnerScenario memory scenario = _deployOwnerScenario(708);
        MockRevertingTarget revertingTarget = new MockRevertingTarget();
        PackedUserOperation memory userOp =
            _nativeUserOpForTarget(scenario.entryPoint, scenario.account, address(revertingTarget), 0.1 ether);
        bytes32 userOpHash = scenario.entryPoint.getUserOpHash(userOp);
        userOp.signature = _sign(scenario.ownerKey, userOpHash);

        PackedUserOperation[] memory ops = new PackedUserOperation[](1);
        ops[0] = userOp;
        vm.expectEmit(true, true, false, true, address(scenario.entryPoint));
        emit UserOperationRevertReason(
            userOpHash,
            address(scenario.account),
            userOp.nonce,
            abi.encodeWithSelector(
                AccountExecutionGuard.CallFailed.selector, abi.encodeWithSignature("Error(string)", "target failure")
            )
        );
        scenario.entryPoint.handleOps(ops, payable(scenario.beneficiary));

        assertEq(scenario.entryPoint.getNonce(address(scenario.account), 0), userOp.nonce + 1);
    }

    // 测试真实 EntryPoint 对 Validator 返回的 validAfter/validUntil 时间窗执行边界检查
    function test_ForkRealEntryPointEnforcesValidationDataTimeRange() public {
        address entryPointAddress = _selectConfiguredFork();
        IRealEntryPointV07 entryPoint = IRealEntryPointV07(entryPointAddress);
        MockValidationDataValidator validator = new MockValidationDataValidator();
        RiskControlHook hook = new RiskControlHook();
        PolicyManager policyManager = new PolicyManager(address(hook));
        GuardedAccountFactory factory =
            new GuardedAccountFactory(entryPointAddress, address(validator), address(hook), address(policyManager));
        (, address owner) = _findUnusedOwnerKey();
        GuardedSmartAccount account = factory.createAccount(owner, address(this), 1 days, 1 hours, "", 705);
        MockTarget target = new MockTarget();
        vm.deal(address(account), 10 ether);
        vm.deal(address(this), 1 ether);
        policyManager.queueLimitPolicyUpdate(
            address(account),
            address(0),
            true,
            PolicyTypes.AmountInput({
                maxSingleAmount: 1 ether, maxWindowAmount: 2 ether, windowSeconds: uint32(1 days)
            }),
            PolicyTypes.FrequencyInput({maxTxCount: 2, windowSeconds: uint32(1 days)})
        );
        vm.warp(block.timestamp + 1 hours + 1);
        policyManager.executeLimitPolicyUpdate(address(account), address(0));
        entryPoint.depositTo{value: 1 ether}(address(account));

        uint48 validAfter = uint48(block.timestamp + 100);
        uint48 validUntil = uint48(block.timestamp + 1_000);
        validator.setValidationData((uint256(validUntil) << 160) | (uint256(validAfter) << 208));

        PackedUserOperation memory userOp = _nativeUserOp(entryPoint, account, target);
        PackedUserOperation[] memory ops = new PackedUserOperation[](1);
        ops[0] = userOp;
        (bool beforeWindow, bytes memory beforeWindowRevertData) = address(entryPoint)
            .call(abi.encodeWithSelector(IRealEntryPointV07.handleOps.selector, ops, payable(vm.addr(0xCAFE))));
        assertFalse(beforeWindow);
        assertGt(beforeWindowRevertData.length, 0);
        assertEq(target.received(), 0);
        assertEq(entryPoint.getNonce(address(account), 0), userOp.nonce);

        vm.warp(uint256(validAfter) + 1);
        entryPoint.handleOps(ops, payable(vm.addr(0xCAFE)));
        assertEq(target.received(), 0.1 ether);
        assertEq(entryPoint.getNonce(address(account), 0), userOp.nonce + 1);
        assertLe(block.timestamp, validUntil);

        vm.warp(uint256(validUntil) + 1);
        userOp = _nativeUserOp(entryPoint, account, target);
        ops[0] = userOp;
        (bool afterWindow,) = address(entryPoint)
            .call(abi.encodeWithSelector(IRealEntryPointV07.handleOps.selector, ops, payable(vm.addr(0xCAFE))));
        assertFalse(afterWindow);
        assertEq(target.received(), 0.1 ether);
        assertEq(entryPoint.getNonce(address(account), 0), userOp.nonce);
    }

    // 生成测试用的 ECDSA 签名
    function _sign(uint256 privateKey, bytes32 digest) private pure returns (bytes memory) {
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(privateKey, digest);
        return abi.encodePacked(r, s, v);
    }

    // 部署一套使用真实 EntryPoint、OwnerValidator 和风控模块的 Fork 账户场景。
    function _deployOwnerScenario(uint256 salt) private returns (OwnerScenario memory scenario) {
        address entryPointAddress = _selectConfiguredFork();
        scenario.entryPoint = IRealEntryPointV07(entryPointAddress);
        OwnerValidator validator = new OwnerValidator();
        RiskControlHook hook = new RiskControlHook();
        PolicyManager policyManager = new PolicyManager(address(hook));
        GuardedAccountFactory factory =
            new GuardedAccountFactory(entryPointAddress, address(validator), address(hook), address(policyManager));
        address owner;
        (scenario.ownerKey, owner) = _findUnusedOwnerKey();
        scenario.account = factory.createAccount(owner, address(this), 1 days, 1 hours, "", salt);
        scenario.target = new MockTarget();
        vm.deal(address(scenario.account), 10 ether);
        scenario.beneficiary = vm.addr(0xBEEF);
        vm.deal(scenario.beneficiary, 1 ether);
        policyManager.queueLimitPolicyUpdate(
            address(scenario.account),
            address(0),
            true,
            PolicyTypes.AmountInput({
                maxSingleAmount: 1 ether, maxWindowAmount: 2 ether, windowSeconds: uint32(1 days)
            }),
            PolicyTypes.FrequencyInput({maxTxCount: 2, windowSeconds: uint32(1 days)})
        );
        vm.warp(block.timestamp + 1 hours + 1);
        policyManager.executeLimitPolicyUpdate(address(scenario.account), address(0));
        scenario.entryPoint.depositTo{value: 1 ether}(address(scenario.account));
    }

    // 构造一笔经过账户 executeUserOp 包装的原生资产 UserOperation。
    function _nativeUserOp(IRealEntryPointV07 entryPoint, GuardedSmartAccount account, MockTarget target)
        private
        view
        returns (PackedUserOperation memory userOp)
    {
        return _nativeUserOpForTarget(entryPoint, account, address(target), 0.1 ether);
    }

    // 构造一笔发送原生资产到指定目标的 UserOperation。
    function _nativeUserOpForTarget(
        IRealEntryPointV07 entryPoint,
        GuardedSmartAccount account,
        address target,
        uint256 amount
    ) private view returns (PackedUserOperation memory userOp) {
        bytes memory execution = abi.encodePacked(target, amount, bytes(""));
        userOp = _forkUserOp(
            address(account),
            abi.encodePacked(IAccountExecute.executeUserOp.selector, abi.encode(bytes32(0), execution)),
            entryPoint.getNonce(address(account), 0)
        );
    }

    // 在 Fork 上避开恰好已有合约代码的测试地址，确保走 ECDSA Owner 路径。
    function _findUnusedOwnerKey() private view returns (uint256 ownerKey, address owner) {
        ownerKey = 0xA11CE;
        owner = vm.addr(ownerKey);
        while (owner.code.length != 0) {
            ++ownerKey;
            owner = vm.addr(ownerKey);
        }
    }
}
