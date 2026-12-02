// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import { HyperCoreAddApiWalletHook } from "../../../../src/hooks/hypercore/HyperCoreAddApiWalletHook.sol";
import { HyperCoreSetUnifiedAccountHook } from "../../../../src/hooks/hypercore/HyperCoreSetUnifiedAccountHook.sol";
import {
    HyperCoreSetPortfolioMarginAccountHook
} from "../../../../src/hooks/hypercore/HyperCoreSetPortfolioMarginAccountHook.sol";
import { HyperCoreSetStandardAccountHook } from "../../../../src/hooks/hypercore/HyperCoreSetStandardAccountHook.sol";
import { HyperCoreLendSupplyHook } from "../../../../src/hooks/hypercore/HyperCoreLendSupplyHook.sol";
import { HyperCoreLendWithdrawHook } from "../../../../src/hooks/hypercore/HyperCoreLendWithdrawHook.sol";
import { HyperCoreSpotOracle } from "../../../../src/accounting/oracles/HyperCoreSpotOracle.sol";
import { HyperCoreGasTopUpHook } from "../../../../src/hooks/hypercore/HyperCoreGasTopUpHook.sol";
import { HyperCoreApproveBuilderFeeHook } from "../../../../src/hooks/hypercore/HyperCoreApproveBuilderFeeHook.sol";
import { ApproveAndHyperCoreDepositHook } from "../../../../src/hooks/hypercore/ApproveAndHyperCoreDepositHook.sol";
import { HyperCorePerpPositionOracle } from "../../../../src/accounting/oracles/HyperCorePerpPositionOracle.sol";
import { HyperCoreReadLib } from "../../../../src/vendor/hyperliquid/HyperCoreReadLib.sol";
import { DeployV2OtherHooks } from "../../../../script/DeployV2OtherHooks.s.sol";
import { Helpers } from "../../../utils/Helpers.sol";

/// @notice Exposes the deploy script's shipped builder-fee cap constant and HyperCore hook keys.
contract FeeCapHarness is DeployV2OtherHooks {
    function shippedPerpFeeCap() external pure returns (uint64) {
        return HYPERCORE_MAX_BUILDER_FEE_RATE_PERPS;
    }

    /// @dev Salt exactly as a real deploy derives it: `_setConfiguration(env, "")` substitutes the
    ///      per-environment namespace (0 = production, 2 = staging) before `__getSalt`.
    function saltFor(uint256 env, string memory key) external returns (bytes32) {
        _setConfiguration(env, "");
        return __getSalt(key);
    }

    function hyperCoreHookKeys() external pure returns (string[] memory keys) {
        keys = new string[](14);
        keys[0] = HYPERCORE_ADD_API_WALLET_HOOK_KEY;
        keys[1] = HYPERCORE_USD_CLASS_TRANSFER_HOOK_KEY;
        keys[2] = HYPERCORE_SEND_ASSET_HOOK_KEY;
        keys[3] = HYPERCORE_APPROVE_BUILDER_FEE_HOOK_KEY;
        keys[4] = APPROVE_AND_HYPERCORE_DEPOSIT_USDC_PERP_HOOK_KEY;
        keys[5] = HYPERCORE_PERP_POSITION_ORACLE_KEY;
        keys[6] = HYPERCORE_GAS_TOP_UP_HOOK_KEY;
        keys[7] = HYPERCORE_SET_UNIFIED_ACCOUNT_HOOK_KEY;
        keys[8] = HYPERCORE_SET_PORTFOLIO_MARGIN_ACCOUNT_HOOK_KEY;
        keys[9] = HYPERCORE_SET_STANDARD_ACCOUNT_HOOK_KEY;
        keys[10] = HYPERCORE_LEND_SUPPLY_HOOK_KEY;
        keys[11] = HYPERCORE_LEND_WITHDRAW_HOOK_KEY;
        keys[12] = HYPERCORE_SPOT_ORACLE_KEY;
        keys[13] = APPROVE_AND_HYPERCORE_DEPOSIT_USDC_SPOT_HOOK_KEY;
    }

    function spotDepositArgs(uint64 chainId) external returns (bytes memory) {
        _setConfiguration(0, "");
        return _hyperCoreDepositArgsForChain(chainId, HYPERCORE_DESTINATION_DEX_SPOT);
    }

    function perpDepositArgs(uint64 chainId) external returns (bytes memory) {
        _setConfiguration(0, "");
        return _hyperCoreDepositArgsForChain(chainId, HYPERCORE_DESTINATION_DEX_PERP);
    }
}

/// @notice Exercises the deploy path: locked bytecode + constructor args, exactly as
///         DeployV2OtherHooks assembles them.
/// @dev A mis-encoded constructor argument produces a contract that deploys successfully and is
///      wrong forever. This is the only place that can catch it before mainnet.
contract HyperCoreDeploymentTest is Helpers {
    address internal constant CORE_WRITER = 0x3333333333333333333333333333333333333333;
    address internal constant USDC = 0xb88339CB7199b77E23DB6E890353E22632Ba630f;
    address internal constant GATEWAY = 0x6B9E773128f453f5c2C60935Ee2DE2CBc5390A24;
    /// @dev destinationDex 0 == perp dex 0 (perp margin); type(uint32).max is spot.
    uint32 internal constant DESTINATION_DEX = 0;
    uint32 internal constant DESTINATION_DEX_SPOT = type(uint32).max;
    uint64 internal constant MAX_BUILDER_FEE_RATE = 100; // decibps: 0.1%, the perp maximum

    function _deploy(string memory contractName, bytes memory args) internal returns (address addr) {
        bytes memory code = vm.getCode(string(abi.encodePacked("script/locked-bytecode/", contractName, ".json")));
        bytes memory creation = abi.encodePacked(code, args);
        assembly {
            addr := create(0, add(creation, 0x20), mload(creation))
        }
        require(addr != address(0), "deploy failed");
    }

    function test_LockedBytecode_GasTopUpDeploysWithoutArgsAndMatchesSource() public {
        bytes memory locked = vm.getCode("script/locked-bytecode/HyperCoreGasTopUpHook.json");
        assertEq(locked, type(HyperCoreGasTopUpHook).creationCode, "top-up locked bytecode drifted from source");
        HyperCoreGasTopUpHook topUp = HyperCoreGasTopUpHook(_deploy("HyperCoreGasTopUpHook", ""));
        assertEq(topUp.HYPE_SYSTEM_ADDRESS(), 0x2222222222222222222222222222222222222222);
        assertEq(topUp.inspect(""), abi.encodePacked(topUp.HYPE_SYSTEM_ADDRESS()));
    }

    /// @dev Single-arg leaves: the arg the deploy script encodes must land on CORE_WRITER.
    function test_LockedBytecode_SingleArgLeafSetsCoreWriter() public {
        address a = _deploy("HyperCoreAddApiWalletHook", abi.encode(CORE_WRITER));
        assertEq(HyperCoreAddApiWalletHook(a).CORE_WRITER(), CORE_WRITER, "CORE_WRITER immutable");
    }

    function test_LockedBytecode_SetUnifiedMatchesSource() public {
        assertEq(
            vm.getCode("script/locked-bytecode/HyperCoreSetUnifiedAccountHook.json"),
            type(HyperCoreSetUnifiedAccountHook).creationCode
        );
        address hook = _deploy("HyperCoreSetUnifiedAccountHook", abi.encode(CORE_WRITER));
        assertEq(HyperCoreSetUnifiedAccountHook(hook).CORE_WRITER(), CORE_WRITER);
    }

    function test_LockedBytecode_SetPortfolioMarginMatchesSource() public {
        assertEq(
            vm.getCode("script/locked-bytecode/HyperCoreSetPortfolioMarginAccountHook.json"),
            type(HyperCoreSetPortfolioMarginAccountHook).creationCode
        );
        address hook = _deploy("HyperCoreSetPortfolioMarginAccountHook", abi.encode(CORE_WRITER));
        assertEq(HyperCoreSetPortfolioMarginAccountHook(hook).CORE_WRITER(), CORE_WRITER);
    }

    function test_LockedBytecode_SetStandardMatchesSource() public {
        assertEq(
            vm.getCode("script/locked-bytecode/HyperCoreSetStandardAccountHook.json"),
            type(HyperCoreSetStandardAccountHook).creationCode
        );
        address hook = _deploy("HyperCoreSetStandardAccountHook", abi.encode(CORE_WRITER));
        assertEq(HyperCoreSetStandardAccountHook(hook).CORE_WRITER(), CORE_WRITER);
    }

    function test_LockedBytecode_LendSupplyMatchesSource() public {
        assertEq(
            vm.getCode("script/locked-bytecode/HyperCoreLendSupplyHook.json"),
            type(HyperCoreLendSupplyHook).creationCode
        );
        address hook = _deploy("HyperCoreLendSupplyHook", abi.encode(CORE_WRITER));
        assertEq(HyperCoreLendSupplyHook(hook).CORE_WRITER(), CORE_WRITER);
    }

    function test_LockedBytecode_LendWithdrawMatchesSource() public {
        assertEq(
            vm.getCode("script/locked-bytecode/HyperCoreLendWithdrawHook.json"),
            type(HyperCoreLendWithdrawHook).creationCode
        );
        address hook = _deploy("HyperCoreLendWithdrawHook", abi.encode(CORE_WRITER));
        assertEq(HyperCoreLendWithdrawHook(hook).CORE_WRITER(), CORE_WRITER);
    }

    /// @dev No constructor args, like the perp oracle: the artifact IS the deployment.
    function test_LockedBytecode_SpotOracleMatchesSource() public {
        assertEq(vm.getCode("script/locked-bytecode/HyperCoreSpotOracle.json"), type(HyperCoreSpotOracle).creationCode);
        address a = _deploy("HyperCoreSpotOracle", "");
        assertEq(HyperCoreSpotOracle(a).NO_SPOT_INDEX(), type(uint64).max, "deployed oracle is live");
    }

    /// @dev Two-arg leaf: arg ORDER matters and a swap would still deploy cleanly.
    function test_LockedBytecode_BuilderFeeSetsBothArgsInOrder() public {
        address a = _deploy("HyperCoreApproveBuilderFeeHook", abi.encode(CORE_WRITER, MAX_BUILDER_FEE_RATE));
        assertEq(HyperCoreApproveBuilderFeeHook(a).CORE_WRITER(), CORE_WRITER, "CORE_WRITER immutable");
        assertEq(HyperCoreApproveBuilderFeeHook(a).MAX_BUILDER_FEE_RATE(), MAX_BUILDER_FEE_RATE, "fee cap immutable");
    }

    /// @dev Three-arg deposit hook. TOKEN and GATEWAY are both addresses, so a transposition
    ///      deploys fine and then approves the wrong contract forever.
    function test_LockedBytecode_DepositHookSetsTokenGatewayAndDestinationDex() public {
        address a = _deploy("ApproveAndHyperCoreDepositHook", abi.encode(USDC, GATEWAY, DESTINATION_DEX));
        ApproveAndHyperCoreDepositHook h = ApproveAndHyperCoreDepositHook(a);
        assertEq(h.TOKEN(), USDC, "TOKEN must be the real ERC-20, not the gateway");
        assertEq(h.GATEWAY(), GATEWAY, "GATEWAY must be the tokenInfo.evmContract");
        assertEq(h.DESTINATION_DEX(), DESTINATION_DEX, "perp dex 0: credits perp margin, not spot");
        assertTrue(h.TOKEN() != h.GATEWAY(), "token and gateway must never be the same address");
    }

    /// @dev The oracle ships with no constructor args: the locked artifact alone must deploy, expose the
    ///      native perp dex, and — on a chain without the precompiles (this test EVM) — fail closed by name
    ///      instead of returning zeros. Pins the deploy path the HyperCore family uses for it.
    /// @dev The spot instance is the same locked artifact with a different third constructor word.
    function test_LockedBytecode_SpotDepositInstanceCreditsSpot() public {
        address a = _deploy("ApproveAndHyperCoreDepositHook", abi.encode(USDC, GATEWAY, DESTINATION_DEX_SPOT));
        ApproveAndHyperCoreDepositHook h = ApproveAndHyperCoreDepositHook(a);
        assertEq(h.TOKEN(), USDC);
        assertEq(h.GATEWAY(), GATEWAY);
        assertEq(h.DESTINATION_DEX(), DESTINATION_DEX_SPOT, "spot sentinel: credits the spot balance");
        address p = _deploy("ApproveAndHyperCoreDepositHook", abi.encode(USDC, GATEWAY, DESTINATION_DEX));
        assertTrue(a != p && a.code.length == p.code.length, "two instances, one bytecode");
    }

    /// @dev The deploy script encodes both instances from the same chain config; only the dex word differs.
    function test_DepositArgs_PerpAndSpotDifferOnlyInDex() public {
        FeeCapHarness harness = new FeeCapHarness();
        bytes memory perp = harness.perpDepositArgs(999);
        bytes memory spot = harness.spotDepositArgs(999);
        (address pt, address pg, uint32 pd) = abi.decode(perp, (address, address, uint32));
        (address st, address sg, uint32 sd) = abi.decode(spot, (address, address, uint32));
        assertEq(pt, st, "same token");
        assertEq(pg, sg, "same gateway");
        assertEq(pt, USDC);
        assertEq(pg, GATEWAY);
        assertEq(pd, DESTINATION_DEX);
        assertEq(sd, DESTINATION_DEX_SPOT);
    }

    function test_LockedBytecode_PerpOracleDeploysWithoutArgsAndFailsClosedOnWrongChain() public {
        address a = _deploy("HyperCorePerpPositionOracle", "");
        HyperCorePerpPositionOracle oracle = HyperCorePerpPositionOracle(a);

        assertEq(oracle.PERP_DEX(), 0, "margin figures are reported for the native perp dex");

        vm.expectRevert(
            abi.encodeWithSelector(
                HyperCoreReadLib.PRECOMPILE_BAD_RETURN.selector, HyperCoreReadLib.PERP_ASSET_INFO_PRECOMPILE, uint256(0)
            )
        );
        oracle.getPerpPosition(address(this), 0);
    }

    /// @dev The locked artifact is the compiled source, byte for byte. A source edit without regenerating
    ///      the artifact (or vice versa) fails here before it can ship a stale oracle.
    function test_LockedBytecode_PerpOracleMatchesSource() public {
        bytes memory locked = vm.getCode("script/locked-bytecode/HyperCorePerpPositionOracle.json");
        assertEq(locked, type(HyperCorePerpPositionOracle).creationCode, "locked bytecode drifted from source");
    }

    /// @dev Pins the deterministic addresses the HyperCore family deploy produces for the oracle, from the LOCKED
    ///      artifact and the deploy script's own salt derivation for each environment. Both are the addresses
    ///      actually deployed on HyperEVM (chain 999) on 2026-10-27; any bytecode or salt drift moves them and must
    ///      be a conscious decision. 0x4e59b4… is the CREATE2 deployer DeployV2Base uses.
    function test_PerpOracle_DeterministicAddressFromLockedArtifact() public {
        FeeCapHarness harness = new FeeCapHarness();
        bytes memory locked = vm.getCode("script/locked-bytecode/HyperCorePerpPositionOracle.json");
        bytes32 initHash = keccak256(locked);
        address deployer = 0x4e59b44847b379578588920cA78FbF26c0B4956C;

        address prod = vm.computeCreate2Address(harness.saltFor(0, "HyperCorePerpPositionOracle"), initHash, deployer);
        address staging =
            vm.computeCreate2Address(harness.saltFor(2, "HyperCorePerpPositionOracle"), initHash, deployer);

        assertEq(prod, 0xB493FDebc1b5758A24680ac691e6349dE12f95cd, "production CREATE2 address drifted");
        assertEq(staging, 0x1423f256b28980F5cE1f5D12Fd923f33aC2D6633, "staging CREATE2 address drifted");
        assertTrue(prod != staging, "environments must not share an address");
        // No constructor args: the init code IS the locked artifact.
        assertEq(initHash, keccak256(type(HyperCorePerpPositionOracle).creationCode));
    }

    /// @dev The oracle key names the contract (one instance per chain), unlike the deposit hook's
    ///      instance-scoped key, and it is the sixth entry the deploy block assigns.
    function test_PerpOracleKeyNamesTheContract() public {
        string[] memory keys = new FeeCapHarness().hyperCoreHookKeys();
        assertEq(keys.length, 14);
        assertEq(keys[5], "HyperCorePerpPositionOracle", "oracle key is the contract name");
        assertEq(keys[6], "HyperCoreGasTopUpHook", "funding hook is appended after existing contracts");
        assertEq(keys[7], "HyperCoreSetUnifiedAccountHook");
        assertEq(keys[8], "HyperCoreSetPortfolioMarginAccountHook");
        assertEq(keys[9], "HyperCoreSetStandardAccountHook");
        assertEq(keys[10], "HyperCoreLendSupplyHook");
        assertEq(keys[11], "HyperCoreLendWithdrawHook");
        assertEq(keys[12], "HyperCoreSpotOracle", "spot oracle key is the contract name");
        assertEq(keys[13], "ApproveAndHyperCoreDepositUsdcSpotHook", "second deposit instance, appended last");
    }

    /// @dev Guards the single most confusable pair in this whole integration.
    function test_TokenIsNotTheGatewayAddress() public pure {
        assertTrue(USDC != GATEWAY, "tokenInfo.evmContract is the gateway, not the token");
    }

    /// @dev Binds the shipped deploy constant to the tested value. The builder-fee tests use a local
    ///      100; without this, a regression of HYPERCORE_MAX_BUILDER_FEE_RATE_PERPS back to the spot
    ///      maximum (1000, the exact 10x bug fixed in 563ee53f) would deploy a 10x-too-permissive cap
    ///      while every other test stayed green.
    function test_ShippedPerpFeeCapIsPointOnePercent() public {
        FeeCapHarness h = new FeeCapHarness();
        assertEq(h.shippedPerpFeeCap(), MAX_BUILDER_FEE_RATE, "shipped perp cap must be 100 decibps (0.1%)");
    }

    /// @dev Hook keys are the deployment record's map keys, and __deployContract overwrites on
    ///      collision rather than reverting. ApproveAndHyperCoreDepositHook ships one instance per
    ///      (token, destinationDex), so the next token added here is the realistic moment for a
    ///      copy-pasted key to silently drop a deployment. Asserted on the constants the deploy path
    ///      actually reads, not on a local copy of them.
    function test_HookKeysAreUnique() public {
        string[] memory keys = new FeeCapHarness().hyperCoreHookKeys();
        for (uint256 i = 0; i < keys.length; ++i) {
            for (uint256 j = i + 1; j < keys.length; ++j) {
                assertTrue(
                    keccak256(bytes(keys[i])) != keccak256(bytes(keys[j])),
                    string.concat("duplicate hook key: ", keys[i])
                );
            }
        }
    }

    /// @dev The deposit hook's key names its instance; the locked-bytecode lookup names its
    ///      contract. Conflating them is what reintroduces the shared-key collision, so the two are
    ///      pinned as deliberately different rather than left to look like a typo.
    function test_DepositHookKeyIsInstanceScopedNotContractScoped() public {
        string[] memory keys = new FeeCapHarness().hyperCoreHookKeys();
        assertEq(keys[4], "ApproveAndHyperCoreDepositUsdcPerpHook", "deposit key names token and destination");
        assertTrue(
            keccak256(bytes(keys[4])) != keccak256("ApproveAndHyperCoreDepositHook"),
            "instance key must not collide with the contract name"
        );
    }

    /*//////////////////////////////////////////////////////////////
                    DEPOSIT KEY SHAPE
    //////////////////////////////////////////////////////////////*/

    /// @dev register_hypercore_hooks.sh derives the resolution selection tag by parsing the deposit
    ///      key as ApproveAndHyperCoreDeposit<Token>(Perp|Spot)Hook. A key that does not match the
    ///      shape fails at registration time — which happens once, by hand, under deploy pressure.
    ///      This asserts the SHAPE (not the tag string, which the shell owns) so a malformed key
    ///      fails at `forge test` on every PR instead. Shares the convention with the shell, not the
    ///      derivation code, so the two cannot drift into two parsers that disagree.
    function test_DepositHookKeysMatchTokenDexShape() public {
        string[] memory keys = new FeeCapHarness().hyperCoreHookKeys();
        uint256 checked;
        for (uint256 i = 0; i < keys.length; ++i) {
            if (_hasPrefix(keys[i], "ApproveAndHyperCoreDeposit")) {
                assertTrue(_isValidDepositKeyShape(keys[i]), string.concat("malformed deposit key: ", keys[i]));
                ++checked;
            }
        }
        assertGt(checked, 0, "expected at least one deposit instance key to validate");
    }

    /// @dev The exact keys the shell rejects (mirrors its failure path): a token with no destination
    ///      segment, and the bare contract-name key. Keeps this test honest — it must have teeth.
    function test_DepositKeyShape_RejectsMalformed() public pure {
        assertFalse(_isValidDepositKeyShape("ApproveAndHyperCoreDepositUbtcHook"), "no destination segment");
        assertFalse(_isValidDepositKeyShape("ApproveAndHyperCoreDepositHook"), "bare contract name, no token/dex");
        assertFalse(_isValidDepositKeyShape("ApproveAndHyperCoreDepositPerpHook"), "no token before destination");
        assertTrue(_isValidDepositKeyShape("ApproveAndHyperCoreDepositUsdcSpotHook"), "spot instance is valid");
    }

    /// @dev ApproveAndHyperCoreDeposit<Token>(Perp|Spot)Hook, token segment non-empty. Mirrors the
    ///      shell parser's acceptance rule without reproducing its tag-string derivation.
    function _isValidDepositKeyShape(string memory key) internal pure returns (bool) {
        if (!_hasPrefix(key, "ApproveAndHyperCoreDeposit") || !_hasSuffix(key, "Hook")) return false;
        uint256 prefixLen = bytes("ApproveAndHyperCoreDeposit").length;
        uint256 suffixLen = 4; // "Hook"
        if (bytes(key).length <= prefixLen + suffixLen) return false;
        bytes memory middle = _slice(key, prefixLen, bytes(key).length - suffixLen);
        bool destOk = _hasSuffix(string(middle), "Perp") || _hasSuffix(string(middle), "Spot");
        // token segment is what precedes the 4-char destination word; it must be non-empty
        return destOk && middle.length > 4;
    }

    function _hasPrefix(string memory s, string memory p) internal pure returns (bool) {
        bytes memory sb = bytes(s);
        bytes memory pb = bytes(p);
        if (sb.length < pb.length) return false;
        for (uint256 i = 0; i < pb.length; ++i) {
            if (sb[i] != pb[i]) return false;
        }
        return true;
    }

    function _hasSuffix(string memory s, string memory suf) internal pure returns (bool) {
        bytes memory sb = bytes(s);
        bytes memory fb = bytes(suf);
        if (sb.length < fb.length) return false;
        uint256 off = sb.length - fb.length;
        for (uint256 i = 0; i < fb.length; ++i) {
            if (sb[off + i] != fb[i]) return false;
        }
        return true;
    }

    function _slice(string memory s, uint256 start, uint256 end) internal pure returns (bytes memory out) {
        bytes memory sb = bytes(s);
        out = new bytes(end - start);
        for (uint256 i = start; i < end; ++i) {
            out[i - start] = sb[i];
        }
    }
}
