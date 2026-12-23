// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {Test} from "forge-std/Test.sol";
import {OwnerValidator} from "../../../src/validators/OwnerValidator.sol";
import {PackedUserOperation} from "../../../src/interfaces/AccountInterfaces.sol";
import {CommonErrors} from "../../../src/libraries/CommonErrors.sol";
import {MockERC1271Owner} from "../../mocks/MockContracts.sol";

contract OwnerValidatorTest is Test {
    uint256 private constant OWNER_KEY = 0xA11CE;
    uint256 private constant OTHER_KEY = 0xB0B;
    uint256 private constant SECP256K1N = 0xFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFEBAAEDCE6AF48A03BBFD25E8CD0364141;

    OwnerValidator private validator;
    address private account = address(0xA1);
    address private secondAccount = address(0xA2);

    // 初始化测试账户、模块和策略配置
    function setUp() public {
        validator = new OwnerValidator();
    }

    // 测试模块安装和卸载按账户隔离
    function test_InstallAndUninstallIsAccountScoped() public {
        assertTrue(validator.isModuleType(1));
        assertFalse(validator.isModuleType(2));

        vm.prank(account);
        validator.onInstall(abi.encode(vm.addr(OWNER_KEY)));
        vm.prank(secondAccount);
        validator.onInstall(abi.encode(vm.addr(OTHER_KEY)));

        assertTrue(validator.isInitialized(account));
        assertEq(validator.ownerOf(account), vm.addr(OWNER_KEY));
        assertEq(validator.ownerOf(secondAccount), vm.addr(OTHER_KEY));

        vm.prank(account);
        validator.onUninstall("");
        assertFalse(validator.isInitialized(account));
        assertTrue(validator.isInitialized(secondAccount));
    }

    // 测试无效安装数据和重复安装均被拒绝
    function test_RevertWhen_InvalidInstallDataOrDuplicate() public {
        vm.expectRevert(CommonErrors.InvalidInitializationData.selector);
        vm.prank(account);
        validator.onInstall("");

        vm.expectRevert(CommonErrors.InvalidInitializationData.selector);
        vm.prank(account);
        validator.onInstall(abi.encode(address(0)));

        vm.prank(account);
        validator.onInstall(abi.encode(vm.addr(OWNER_KEY)));
        vm.expectRevert(abi.encodeWithSelector(CommonErrors.AlreadyInitialized.selector, account));
        vm.prank(account);
        validator.onInstall(abi.encode(vm.addr(OWNER_KEY)));

        vm.expectRevert(abi.encodeWithSelector(CommonErrors.NotInitialized.selector, address(0xA3)));
        vm.prank(address(0xA3));
        validator.onUninstall("");
    }

    // 测试有效签名和 UserOperation
    function test_ValidSignatureAndUserOperation() public {
        address signer = vm.addr(OWNER_KEY);
        vm.prank(account);
        validator.onInstall(abi.encode(signer));
        bytes32 digest = keccak256("validator-test");
        bytes memory signature = _sign(OWNER_KEY, digest);

        assertEq(validator.isValidSignature(account, digest, signature), bytes4(0x1626ba7e));
        vm.prank(account);
        assertEq(validator.isValidSignatureWithSender(address(this), digest, signature), bytes4(0x1626ba7e));
        assertEq(validator.isValidSignature(account, keccak256("wrong"), signature), bytes4(0xffffffff));

        PackedUserOperation memory userOp;
        userOp.sender = account;
        userOp.signature = signature;
        vm.prank(account);
        assertEq(validator.validateUserOp(userOp, digest), 0);
    }

    // 测试 Owner 为合约钱包时通过 ERC-1271 验证签名
    function test_ContractOwnerUsesERC1271() public {
        MockERC1271Owner contractOwner = new MockERC1271Owner();
        bytes32 digest = keccak256("erc1271-owner");
        bytes memory signature = hex"010203";

        vm.prank(account);
        validator.onInstall(abi.encode(address(contractOwner)));
        contractOwner.configure(digest, signature, true);

        assertEq(validator.isValidSignature(account, digest, signature), bytes4(0x1626ba7e));
        vm.prank(account);
        assertEq(validator.isValidSignatureWithSender(address(this), digest, signature), bytes4(0x1626ba7e));

        PackedUserOperation memory userOp;
        userOp.sender = account;
        userOp.signature = signature;
        vm.prank(account);
        assertEq(validator.validateUserOp(userOp, digest), 0);

        contractOwner.configure(digest, signature, false);
        assertEq(validator.isValidSignature(account, digest, signature), bytes4(0xffffffff));
        vm.prank(account);
        assertEq(validator.validateUserOp(userOp, digest), 1);
    }

    // 测试合约 Owner 的 ERC-1271 验签本身 revert 时，只降级为无效签名而不向外抛出
    function test_ContractOwnerERC1271RevertBecomesInvalidSignature() public {
        MockERC1271Owner contractOwner = new MockERC1271Owner();
        bytes32 digest = keccak256("erc1271-revert");
        bytes memory signature = hex"010203";

        vm.prank(account);
        validator.onInstall(abi.encode(address(contractOwner)));
        contractOwner.configure(digest, signature, true);
        contractOwner.setRevert(true);

        assertEq(validator.isValidSignature(account, digest, signature), bytes4(0xffffffff));

        PackedUserOperation memory userOp;
        userOp.sender = account;
        userOp.signature = signature;
        vm.prank(account);
        assertEq(validator.validateUserOp(userOp, digest), 1);
    }

    // 测试无效 UserOperation 或签名验证结果
    function test_InvalidUserOperationOrSignatureValidationData() public {
        vm.prank(account);
        validator.onInstall(abi.encode(vm.addr(OWNER_KEY)));
        bytes32 digest = keccak256("invalid");
        PackedUserOperation memory userOp;
        userOp.sender = account;

        vm.prank(account);
        assertEq(validator.validateUserOp(userOp, digest), 1);

        userOp.signature = _sign(OTHER_KEY, digest);
        vm.prank(account);
        assertEq(validator.validateUserOp(userOp, digest), 1);

        userOp.sender = secondAccount;
        userOp.signature = _sign(OWNER_KEY, digest);
        vm.expectRevert(CommonErrors.InvalidUserOperationSender.selector);
        vm.prank(account);
        validator.validateUserOp(userOp, digest);

        vm.expectRevert(abi.encodeWithSelector(CommonErrors.NotInitialized.selector, secondAccount));
        vm.prank(secondAccount);
        validator.validateUserOp(userOp, digest);
    }

    // 测试签名格式拒绝高 s 值和无效 v 值
    function test_SignatureFormatRejectsHighSAndBadV() public {
        vm.prank(account);
        validator.onInstall(abi.encode(vm.addr(OWNER_KEY)));
        bytes32 digest = keccak256("format");
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(OWNER_KEY, digest);
        bytes memory highS = abi.encodePacked(r, bytes32(SECP256K1N - uint256(s)), v == 27 ? uint8(28) : uint8(27));
        assertEq(validator.isValidSignature(account, digest, highS), bytes4(0xffffffff));

        bytes memory badV = abi.encodePacked(r, s, uint8(29));
        assertEq(validator.isValidSignature(account, digest, badV), bytes4(0xffffffff));

        bytes memory shortSignature = abi.encodePacked(r, s);
        assertEq(validator.isValidSignature(account, digest, shortSignature), bytes4(0xffffffff));

        bytes memory compactV = abi.encodePacked(r, s, uint8(v - 27));
        assertEq(validator.isValidSignature(account, digest, compactV), bytes4(0x1626ba7e));
    }

    // 生成测试用的 ECDSA 签名
    function _sign(uint256 key, bytes32 digest) private pure returns (bytes memory) {
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(key, digest);
        return abi.encodePacked(r, s, v);
    }
}
