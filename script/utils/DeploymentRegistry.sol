// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {Vm, VmSafe} from "forge-std/Vm.sol";

/// @notice 仅在真实广播后写入公开部署元数据。
/// @dev 该注册表不会接收私钥、RPC URL 或 API 密钥。
abstract contract DeploymentRegistry {
    Vm internal constant registryVm = Vm(address(uint160(uint256(keccak256("hevm cheat code")))));

    struct Manifest {
        uint256 chainId;
        uint256 deploymentBlock;
        address deployer;
        address entryPoint;
        address validator;
        address riskHook;
        address policyManager;
        address denylistPolicy;
        address amountLimitPolicy;
        address frequencyLimitPolicy;
        address factory;
        address account;
        address owner;
        address policyAdmin;
        uint64 redemptionDelay;
        uint64 policyDelay;
        uint256 userNonce;
        bytes32 effectiveSalt;
        bytes32 factoryDeploymentTxHash;
        bytes32 accountCreationTxHash;
        string compilerVersion;
        string foundryVersion;
        string gitCommit;
    }

    /**
     * @notice 仅在真实广播上下文中写入公开部署清单。
     * @param manifest 公开部署清单
     */
    function _writeManifestIfBroadcast(Manifest memory manifest) internal {
        if (!_isBroadcastContext()) return;

        string memory json = registryVm.serializeUint("deployment", "chainId", manifest.chainId);
        json = registryVm.serializeUint("deployment", "deploymentBlock", manifest.deploymentBlock);
        json = registryVm.serializeAddress("deployment", "deployer", manifest.deployer);
        json = registryVm.serializeAddress("deployment", "entryPoint", manifest.entryPoint);
        json = registryVm.serializeAddress("deployment", "validator", manifest.validator);
        json = registryVm.serializeAddress("deployment", "riskHook", manifest.riskHook);
        json = registryVm.serializeAddress("deployment", "policyManager", manifest.policyManager);
        json = registryVm.serializeAddress("deployment", "denylistPolicy", manifest.denylistPolicy);
        json = registryVm.serializeAddress("deployment", "amountLimitPolicy", manifest.amountLimitPolicy);
        json = registryVm.serializeAddress("deployment", "frequencyLimitPolicy", manifest.frequencyLimitPolicy);
        json = registryVm.serializeAddress("deployment", "factory", manifest.factory);
        json = registryVm.serializeAddress("deployment", "account", manifest.account);
        json = registryVm.serializeAddress("deployment", "owner", manifest.owner);
        json = registryVm.serializeAddress("deployment", "policyAdmin", manifest.policyAdmin);
        json = registryVm.serializeUint("deployment", "redemptionDelay", manifest.redemptionDelay);
        json = registryVm.serializeUint("deployment", "policyDelay", manifest.policyDelay);
        json = registryVm.serializeUint("deployment", "userNonce", manifest.userNonce);
        json = registryVm.serializeBytes32("deployment", "effectiveSalt", manifest.effectiveSalt);
        json = registryVm.serializeBytes32("deployment", "factoryDeploymentTxHash", manifest.factoryDeploymentTxHash);
        json = registryVm.serializeBytes32("deployment", "accountCreationTxHash", manifest.accountCreationTxHash);
        json = registryVm.serializeString("deployment", "compilerVersion", manifest.compilerVersion);
        json = registryVm.serializeString("deployment", "foundryVersion", manifest.foundryVersion);
        json = registryVm.serializeString("deployment", "gitCommit", manifest.gitCommit);

        registryVm.createDir("deployments", true);
        registryVm.writeJson(json, "deployments/sepolia.json");
    }

    /**
     * @notice 读取广播交易摘要中的交易哈希。
     * @param contractName 合约名称
     * @param txType 广播交易类型
     * @return txHash 广播交易哈希
     */
    function _broadcastHash(string memory contractName, VmSafe.BroadcastTxType txType)
        internal
        view
        returns (bytes32 txHash)
    {
        if (!_isBroadcastContext()) return bytes32(0);
        try registryVm.getBroadcast(contractName, uint64(block.chainid), txType) returns (
            VmSafe.BroadcastTxSummary memory summary
        ) {
            return summary.txHash;
        } catch {
            return bytes32(0);
        }
    }

    /**
     * @notice 判断当前脚本是否处于广播或恢复广播上下文。
     * @return 检查或验证是否通过
     */
    function _isBroadcastContext() internal view returns (bool) {
        return registryVm.isContext(VmSafe.ForgeContext.ScriptBroadcast)
            || registryVm.isContext(VmSafe.ForgeContext.ScriptResume);
    }
}
