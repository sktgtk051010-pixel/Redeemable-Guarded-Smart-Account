// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {Test} from "forge-std/Test.sol";
import {PackedUserOperation} from "../../src/interfaces/AccountInterfaces.sol";
import {EntryPointConfig} from "../../src/libraries/EntryPointConfig.sol";

interface IRealEntryPointV07 {
    // 提供测试用的辅助接口或模拟调用
    function getUserOpHash(PackedUserOperation calldata userOp) external view returns (bytes32);
    // 提供测试用的辅助接口或模拟调用
    function handleOps(PackedUserOperation[] calldata ops, address payable beneficiary) external;
    // 提供测试用的辅助接口或模拟调用
    function depositTo(address account) external payable;
    // 提供测试用的辅助接口或模拟调用
    function getNonce(address sender, uint192 key) external view returns (uint256 nonce);
    // 提供测试用的辅助接口或模拟调用
    function supportsInterface(bytes4 interfaceId) external view returns (bool);
}

abstract contract ForkFixture is Test {
    uint256 internal constant SEPOLIA_CHAIN_ID = 11155111;
    uint256 internal constant MAINNET_CHAIN_ID = 1;
    address internal constant CANONICAL_ENTRY_POINT_V07 = EntryPointConfig.CANONICAL_ENTRY_POINT_V07;

    // 提供测试所需的辅助处理
    function _selectConfiguredFork() internal returns (address entryPoint) {
        string memory network = vm.envOr("AA_WALLET_FORK_NETWORK", string("sepolia"));
        bool mainnet = keccak256(bytes(network)) == keccak256(bytes("mainnet"));
        bool sepolia = keccak256(bytes(network)) == keccak256(bytes("sepolia"));
        require(mainnet || sepolia, string.concat("Unsupported fork network: ", network));

        string memory legacyRpc = vm.envOr("AA_WALLET_FORK_RPC_URL", string(""));
        string memory rpcUrl = mainnet ? vm.envOr("MAINNET_RPC_URL", legacyRpc) : vm.envOr("SEPOLIA_RPC_URL", legacyRpc);
        uint256 legacyBlock = vm.envOr("AA_WALLET_FORK_BLOCK", uint256(0));
        uint256 forkBlock =
            mainnet ? vm.envOr("MAINNET_FORK_BLOCK", legacyBlock) : vm.envOr("SEPOLIA_FORK_BLOCK", legacyBlock);
        uint256 expectedChainId = mainnet ? MAINNET_CHAIN_ID : SEPOLIA_CHAIN_ID;
        address legacyEntryPoint = vm.envOr("AA_WALLET_FORK_ENTRYPOINT", CANONICAL_ENTRY_POINT_V07);
        entryPoint = vm.envOr("ENTRYPOINT_ADDRESS", legacyEntryPoint);

        require(bytes(rpcUrl).length != 0, string.concat("Fork RPC is not configured: ", network));
        require(forkBlock != 0, string.concat("Fork block is not configured: ", network));
        require(entryPoint != address(0), "Fork EntryPoint is not configured");
        require(entryPoint == CANONICAL_ENTRY_POINT_V07, "Fork EntryPoint address mismatch");

        vm.createSelectFork(rpcUrl, forkBlock);
        require(block.chainid == expectedChainId, "Fork chain ID mismatch");
        require(block.number == forkBlock, "Fork block mismatch");
        require(entryPoint.code.length != 0, "Fork EntryPoint has no code");
        require(IRealEntryPointV07(entryPoint).supportsInterface(0x01ffc9a7), "Fork EntryPoint interface unsupported");
    }

    // 构造测试用的 ERC-4337 UserOperation
    function _forkUserOp(address sender, bytes memory callData, uint256 nonce)
        internal
        pure
        returns (PackedUserOperation memory userOp)
    {
        userOp.sender = sender;
        userOp.nonce = nonce;
        userOp.callData = callData;
        userOp.accountGasLimits = bytes32((uint256(1_000_000) << 128) | 500_000);
        userOp.preVerificationGas = 100_000;
        userOp.gasFees = bytes32((uint256(1 gwei) << 128) | 1 gwei);
    }
}
