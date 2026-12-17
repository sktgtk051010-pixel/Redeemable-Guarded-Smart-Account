// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {Script} from "forge-std/Script.sol";
import {VmSafe} from "forge-std/Vm.sol";
import {GuardedAccountFactory} from "../../src/account/GuardedAccountFactory.sol";
import {GuardedSmartAccount} from "../../src/account/GuardedSmartAccount.sol";
import {OwnerValidator} from "../../src/validators/OwnerValidator.sol";
import {RiskControlHook} from "../../src/hooks/RiskControlHook.sol";
import {PolicyManager} from "../../src/policies/PolicyManager.sol";
import {SepoliaConfig} from "./SepoliaConfig.sol";
import {DeploymentRegistry} from "../utils/DeploymentRegistry.sol";
import {DeploymentValidator} from "../utils/DeploymentValidator.sol";

/// @notice 为全部部署脚本提供共享配置和部署操作。
abstract contract DeploymentConfig is Script, DeploymentRegistry {
    struct Parameters {
        address entryPoint;
        address owner;
        address policyAdmin;
        uint64 redemptionDelay;
        uint64 policyDelay;
        uint256 userNonce;
    }

    struct Addresses {
        address entryPoint;
        address validator;
        address riskHook;
        address policyManager;
        address denylistPolicy;
        address amountLimitPolicy;
        address frequencyLimitPolicy;
        address factory;
        address account;
    }

    /**
     * @notice 读取并校验部署参数；Owner 可以是 EOA，也可以是已部署并支持 ERC-1271 的合约钱包。
     *         PRIVATE_KEY 只用于广播脚本，不要求与账户 Owner 相同。
     * @return params 读取并校验后的部署参数
     */
    function _loadParameters() internal view returns (Parameters memory params) {
        uint256 privateKey = vm.envOr("PRIVATE_KEY", uint256(0));
        address defaultOwner = privateKey == 0 ? address(0xA11CE) : vm.addr(privateKey);

        params.entryPoint = vm.envOr("ENTRYPOINT_ADDRESS", SepoliaConfig.ENTRY_POINT_V07);
        params.owner = vm.envOr("ACCOUNT_OWNER_ADDRESS", defaultOwner);
        params.policyAdmin = vm.envOr("ACCOUNT_POLICY_ADMIN_ADDRESS", params.owner);
        params.redemptionDelay = uint64(vm.envOr("REDEMPTION_DELAY", uint256(1 days)));
        params.policyDelay = uint64(vm.envOr("POLICY_DELAY", uint256(1 days)));
        if (vm.envExists("ACCOUNT_USER_NONCE")) {
            params.userNonce = vm.envOr("ACCOUNT_USER_NONCE", uint256(0));
        } else {
            params.userNonce = vm.envOr("ACCOUNT_SALT", uint256(0));
        }

        DeploymentValidator.requireAddress(params.owner, "ACCOUNT_OWNER_ADDRESS");
        DeploymentValidator.requireAddress(params.policyAdmin, "ACCOUNT_POLICY_ADMIN_ADDRESS");
        require(params.redemptionDelay != 0, "Redemption delay must be greater than zero");
        require(params.policyDelay != 0, "Policy delay must be greater than zero");
    }

    /**
     * @notice 校验当前网络为 Sepolia 且 EntryPoint 地址和代码正确。
     * @param params 部署参数
     */
    function _validateSepolia(Parameters memory params) internal view {
        SepoliaConfig.requireSepolia();
        SepoliaConfig.requireEntryPoint(params.entryPoint);
    }

    /**
     * @notice 在配置了部署私钥时启动 Foundry 广播上下文。
     * @return started 是否已启动广播
     */
    function _startBroadcastIfConfigured() internal returns (bool started) {
        uint256 privateKey = vm.envOr("PRIVATE_KEY", uint256(0));
        if (privateKey == 0) return false;
        vm.startBroadcast(privateKey);
        return true;
    }

    /**
     * @notice 在本次脚本启动过广播时停止广播上下文。
     * @param started 本次脚本是否启动了广播
     */
    function _stopBroadcastIfStarted(bool started) internal {
        if (started) vm.stopBroadcast();
    }

    /**
     * @notice 部署 OwnerValidator 和 RiskControlHook 核心模块。
     * @return validator Validator 地址
     * @return riskHook Risk Hook 地址
     */
    function _deployCore() internal returns (address validator, address riskHook) {
        validator = address(new OwnerValidator());
        riskHook = address(new RiskControlHook());
    }

    /**
     * @notice 部署 PolicyManager 及其策略模块。
     * @param riskHook 受信任的共享 Risk Hook 地址
     * @return policyManager PolicyManager 地址
     */
    function _deployPolicies(address riskHook) internal returns (address policyManager) {
        policyManager = address(new PolicyManager(riskHook));
    }

    /**
     * @notice 校验核心模块代码后部署账户工厂。
     * @param params 部署参数
     * @param validator Validator 地址
     * @param riskHook Risk Hook 地址
     * @param policyManager PolicyManager 地址
     * @return factory 工厂地址
     */
    function _deployFactory(Parameters memory params, address validator, address riskHook, address policyManager)
        internal
        returns (address factory)
    {
        DeploymentValidator.requireCode(validator, "validator");
        DeploymentValidator.requireCode(riskHook, "riskHook");
        DeploymentValidator.requireCode(policyManager, "policyManager");
        factory = address(new GuardedAccountFactory(params.entryPoint, validator, riskHook, policyManager));
    }

    /**
     * @notice 校验工厂代码并创建或返回账户。
     * @param params 部署参数
     * @param factory 账户工厂地址
     * @return account 账户地址
     */
    function _createAccount(Parameters memory params, address factory) internal returns (address account) {
        DeploymentValidator.requireCode(factory, "factory");
        account = address(
            GuardedAccountFactory(factory)
                .createAccount(
                    params.owner, params.policyAdmin, params.redemptionDelay, params.policyDelay, "", params.userNonce
                )
        );
    }

    /**
     * @notice 读取并校验必需的部署地址配置。
     * @param name 环境变量或地址配置名称
     * @return value 读取到的地址配置值
     */
    function _loadAddress(string memory name) internal view returns (address value) {
        value = vm.envOr(name, address(0));
        DeploymentValidator.requireAddress(value, name);
    }

    /**
     * @notice 根据当前部署结果组装公开部署清单。
     * @param params 部署参数
     * @param addresses 部署得到的合约地址集合
     * @return manifest 公开部署清单
     */
    function _manifest(Parameters memory params, Addresses memory addresses)
        internal
        view
        returns (Manifest memory manifest)
    {
        manifest.chainId = block.chainid;
        manifest.deploymentBlock = block.number;
        uint256 privateKey = vm.envOr("PRIVATE_KEY", uint256(0));
        manifest.deployer = privateKey == 0 ? address(0) : vm.addr(privateKey);
        manifest.entryPoint = addresses.entryPoint;
        manifest.validator = addresses.validator;
        manifest.riskHook = addresses.riskHook;
        manifest.policyManager = addresses.policyManager;
        manifest.denylistPolicy = addresses.denylistPolicy;
        manifest.amountLimitPolicy = addresses.amountLimitPolicy;
        manifest.frequencyLimitPolicy = addresses.frequencyLimitPolicy;
        manifest.factory = addresses.factory;
        manifest.account = addresses.account;
        manifest.owner = params.owner;
        manifest.policyAdmin = params.policyAdmin;
        manifest.redemptionDelay = params.redemptionDelay;
        manifest.policyDelay = params.policyDelay;
        manifest.userNonce = params.userNonce;
        manifest.effectiveSalt = GuardedAccountFactory(addresses.factory)
            .deriveSalt(
                params.owner, params.policyAdmin, params.redemptionDelay, params.policyDelay, "", params.userNonce
            );
        manifest.factoryDeploymentTxHash = _broadcastHash("GuardedAccountFactory", VmSafe.BroadcastTxType.Create);
        manifest.accountCreationTxHash = _broadcastHash("GuardedAccountFactory", VmSafe.BroadcastTxType.Call);
        manifest.compilerVersion = "0.8.27";
        manifest.foundryVersion = vm.envOr("FOUNDRY_VERSION", string("unknown"));
        manifest.gitCommit = vm.envOr("GIT_COMMIT", string("unknown"));
    }
}
