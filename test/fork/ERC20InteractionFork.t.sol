// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {GuardedAccountFactory} from "../../src/account/GuardedAccountFactory.sol";
import {GuardedSmartAccount} from "../../src/account/GuardedSmartAccount.sol";
import {OwnerValidator} from "../../src/validators/OwnerValidator.sol";
import {PolicyManager} from "../../src/policies/PolicyManager.sol";
import {RiskControlHook} from "../../src/hooks/RiskControlHook.sol";
import {PolicyTypes} from "../../src/libraries/PolicyTypes.sol";
import {ForkFixture} from "../fixtures/ForkFixture.sol";

interface IERC20MetadataFork {
    // 提供测试用的辅助接口或模拟调用
    function decimals() external view returns (uint8);
    // 提供测试用的辅助接口或模拟调用
    function totalSupply() external view returns (uint256);
    // 提供测试用的辅助接口或模拟调用
    function balanceOf(address account) external view returns (uint256);
}

contract ERC20InteractionForkTest is ForkFixture {
    // 测试 Fork 校验配置的真实 Token 接口
    function test_ForkChecksConfiguredRealToken() public {
        _selectConfiguredFork();
        bool mainnet =
            keccak256(bytes(vm.envOr("AA_WALLET_FORK_NETWORK", string("sepolia")))) == keccak256(bytes("mainnet"));
        address token = mainnet
            ? vm.envOr("MAINNET_FORK_ERC20_ADDRESS", address(0))
            : vm.envOr("SEPOLIA_FORK_ERC20_ADDRESS", address(0));
        if (token == address(0)) {
            vm.skip(
                true,
                mainnet
                    ? "MAINNET_FORK_ERC20_ADDRESS is not configured"
                    : "SEPOLIA_FORK_ERC20_ADDRESS is not configured"
            );
            return;
        }

        assertGt(token.code.length, 0, "configured token has no code");
        uint8 decimals = IERC20MetadataFork(token).decimals();
        assertLe(decimals, 36, "token decimals are outside supported sanity range");
        assertGt(IERC20MetadataFork(token).totalSupply(), 0, "configured token has no supply");
    }

    // 测试真实 ERC-20 经 Account -> Hook -> Policy -> Token 的完整转账链路
    function test_ForkExecutesRealERC20TransferThroughAccount() public {
        address entryPointAddress = _selectConfiguredFork();
        address token = _configuredToken();
        if (token == address(0)) {
            vm.skip(true, "configured Fork ERC20 address is missing");
            return;
        }
        assertGt(token.code.length, 0, "configured token has no code");

        uint8 decimals = IERC20MetadataFork(token).decimals();
        assertLe(decimals, 36, "configured token decimals are outside supported sanity range");
        uint256 amount = 10 ** uint256(decimals);
        (GuardedSmartAccount account, PolicyManager policyManager) =
            _deployTokenScenario(entryPointAddress, token, amount);
        address recipient = address(0xD00D);
        {
            uint256 recipientBefore = IERC20MetadataFork(token).balanceOf(recipient);
            uint256 accountBefore = IERC20MetadataFork(token).balanceOf(address(account));

            // deal 只用于在固定 Fork 区块给账户准备真实 Token 余额；转账本身走真实 Token 合约。
            deal(token, address(account), accountBefore + amount);

            bytes memory transferCall = abi.encodeWithSignature("transfer(address,uint256)", recipient, amount);
            bytes memory execution = abi.encodePacked(token, uint256(0), transferCall);
            account.execute(bytes32(0), execution);

            assertEq(IERC20MetadataFork(token).balanceOf(recipient), recipientBefore + amount);
            assertEq(IERC20MetadataFork(token).balanceOf(address(account)), accountBefore);
        }
        (PolicyTypes.AmountPolicy memory amountPolicy, PolicyTypes.FrequencyPolicy memory frequencyPolicy) =
            policyManager.assetPolicies(address(account), token);
        assertEq(amountPolicy.spentInWindow, amount);
        assertEq(frequencyPolicy.txCount, 1);
    }

    // 部署真实 EntryPoint 绑定的账户并配置该真实 Token 的延迟生效策略。
    function _deployTokenScenario(address entryPointAddress, address token, uint256 amount)
        private
        returns (GuardedSmartAccount account, PolicyManager policyManager)
    {
        OwnerValidator validator = new OwnerValidator();
        RiskControlHook hook = new RiskControlHook();
        policyManager = new PolicyManager(address(hook));
        GuardedAccountFactory factory =
            new GuardedAccountFactory(entryPointAddress, address(validator), address(hook), address(policyManager));
        account = factory.createAccount(address(this), address(this), 1 days, 1 hours, "", 801);
        // decimals is bounded to 36 above, so both values fit in uint128.
        // forge-lint: disable-next-line(unsafe-typecast)
        uint128 maxSingleAmount = uint128(amount);
        // forge-lint: disable-next-line(unsafe-typecast)
        uint128 maxWindowAmount = uint128(amount * 2);
        policyManager.queueLimitPolicyUpdate(
            address(account),
            token,
            true,
            PolicyTypes.AmountInput({
                maxSingleAmount: maxSingleAmount,
                maxWindowAmount: maxWindowAmount,
                windowSeconds: uint32(1 days)
            }),
            PolicyTypes.FrequencyInput({maxTxCount: 2, windowSeconds: uint32(1 days)})
        );
        vm.warp(block.timestamp + 1 hours + 1);
        policyManager.executeLimitPolicyUpdate(address(account), token);
    }

    // 读取当前 Fork 网络配置的真实 ERC-20 地址。
    function _configuredToken() private view returns (address token) {
        bool mainnet =
            keccak256(bytes(vm.envOr("AA_WALLET_FORK_NETWORK", string("sepolia")))) == keccak256(bytes("mainnet"));
        return mainnet
            ? vm.envOr("MAINNET_FORK_ERC20_ADDRESS", address(0))
            : vm.envOr("SEPOLIA_FORK_ERC20_ADDRESS", address(0));
    }
}
