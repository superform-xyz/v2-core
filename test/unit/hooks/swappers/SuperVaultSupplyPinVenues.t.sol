// SPDX-License-Identifier: Apache-2.0
pragma solidity 0.8.30;

import { Test } from "forge-std/Test.sol";
import { VmSafe } from "forge-std/Vm.sol";

import { BaseHook } from "../../../../src/hooks/BaseHook.sol";
import { ISuperHook } from "../../../../src/interfaces/ISuperHook.sol";
import { SwapCalldataLayout } from "../../../../src/libraries/SwapCalldataLayout.sol";
import { SuperVaultSupplyPin } from "../../../../src/hooks/swappers/SuperVaultSupplyPin.sol";
import {
    ApproveAndSwapAerodromeUniversalRouterHook
} from "../../../../src/hooks/swappers/aerodrome/ApproveAndSwapAerodromeUniversalRouterHook.sol";
import {
    SwapAerodromeUniversalRouterHook
} from "../../../../src/hooks/swappers/aerodrome/SwapAerodromeUniversalRouterHook.sol";
import {
    ApproveAndSwapAlgebraIntegralHook
} from "../../../../src/hooks/swappers/algebra-integral/ApproveAndSwapAlgebraIntegralHook.sol";
import { SwapAlgebraIntegralHook } from "../../../../src/hooks/swappers/algebra-integral/SwapAlgebraIntegralHook.sol";
import { ApproveAndSwapEverlongHook } from "../../../../src/hooks/swappers/everlong/ApproveAndSwapEverlongHook.sol";
import { SwapEverlongHook } from "../../../../src/hooks/swappers/everlong/SwapEverlongHook.sol";
import {
    ApproveAndSwapPancakeSwapHook
} from "../../../../src/hooks/swappers/pancakeswap/ApproveAndSwapPancakeSwapHook.sol";
import { SwapPancakeSwapHook } from "../../../../src/hooks/swappers/pancakeswap/SwapPancakeSwapHook.sol";
import { PendleRouterSwapHook } from "../../../../src/hooks/swappers/pendle/deprecated/PendleRouterSwapHook.sol";
import { PendlePTHook } from "../../../../src/hooks/swappers/pendle/PendlePTHook.sol";
import { PendleRouterRedeemHook } from "../../../../src/hooks/swappers/pendle/PendleRouterRedeemHook.sol";
import { PendleUnifiedHook } from "../../../../src/hooks/swappers/pendle/PendleUnifiedHook.sol";
import {
    ApproveAndSwapSparkPSMExactInHook
} from "../../../../src/hooks/swappers/spark-psm/ApproveAndSwapSparkPSMExactInHook.sol";
import {
    ApproveAndSwapSparkPSMExactOutHook
} from "../../../../src/hooks/swappers/spark-psm/ApproveAndSwapSparkPSMExactOutHook.sol";
import { SwapSparkPSMExactInHook } from "../../../../src/hooks/swappers/spark-psm/SwapSparkPSMExactInHook.sol";
import { SwapSparkPSMExactOutHook } from "../../../../src/hooks/swappers/spark-psm/SwapSparkPSMExactOutHook.sol";
import { SpectraExchangeDepositHook } from "../../../../src/hooks/swappers/spectra/SpectraExchangeDepositHook.sol";
import { SpectraExchangeRedeemHook } from "../../../../src/hooks/swappers/spectra/SpectraExchangeRedeemHook.sol";
import { ApproveAndSwapSushiSwapHook } from "../../../../src/hooks/swappers/sushiswap/ApproveAndSwapSushiSwapHook.sol";
import { SwapSushiSwapHook } from "../../../../src/hooks/swappers/sushiswap/SwapSushiSwapHook.sol";
import { ApproveAndSwapUniswapV2Hook } from "../../../../src/hooks/swappers/uniswap-v2/ApproveAndSwapUniswapV2Hook.sol";
import { SwapUniswapV2Hook } from "../../../../src/hooks/swappers/uniswap-v2/SwapUniswapV2Hook.sol";
import { ApproveAndSwapUniswapV3Hook } from "../../../../src/hooks/swappers/uniswap-v3/ApproveAndSwapUniswapV3Hook.sol";
import {
    ApproveAndSwapUniswapV3Router02Hook
} from "../../../../src/hooks/swappers/uniswap-v3/ApproveAndSwapUniswapV3Router02Hook.sol";
import { SwapUniswapV3Hook } from "../../../../src/hooks/swappers/uniswap-v3/SwapUniswapV3Hook.sol";
import { SwapUniswapV3Router02Hook } from "../../../../src/hooks/swappers/uniswap-v3/SwapUniswapV3Router02Hook.sol";
import { SwapUniswapV4Hook } from "../../../../src/hooks/swappers/uniswap-v4/SwapUniswapV4Hook.sol";

import { MockERC20 } from "../../../mocks/MockERC20.sol";
import { MockSuperVaultStrategy } from "../../../mocks/MockSuperVaultStrategy.sol";

/// @dev getVaultInfo answers with a zero vault: the pin must read this as "not a SuperVault strategy"
contract VenuePinStrategyWithNoVault {
    function getVaultInfo() external pure returns (address, address, uint8) {
        return (address(0), address(0), 0);
    }
}

/// @dev PendlePTHook classifies the trade from the market's tokens in `_postExecute`; neither test token is the PT
contract VenuePinPendleMarket {
    function readTokens() external pure returns (address, address, address) {
        return (address(0x51), address(0x52), address(0x53));
    }
}

/// @dev Stand-in for the Uniswap v4 PoolManager. The v4 hook swaps INSIDE `_postExecute` (through `unlock`), so
///      both the delivery and a mid-swap share mint or burn have to happen in here rather than between pre and post
contract VenuePinPoolManager {
    MockERC20 public token;
    address public receiver;
    uint256 public amount;
    MockERC20 public shares;
    address public shareHolder;
    uint256 public shareMint;
    uint256 public shareBurn;

    function armDelivery(MockERC20 token_, address receiver_, uint256 amount_) external {
        token = token_;
        receiver = receiver_;
        amount = amount_;
    }

    function armSupplyMove(MockERC20 shares_, address holder_, uint256 mint_, uint256 burn_) external {
        shares = shares_;
        shareHolder = holder_;
        shareMint = mint_;
        shareBurn = burn_;
    }

    function unlock(bytes calldata) external returns (bytes memory) {
        if (amount != 0) token.mint(receiver, amount);
        if (shareMint != 0) shares.mint(shareHolder, shareMint);
        if (shareBurn != 0) shares.burn(shareHolder, shareBurn);
        uint256 out = amount;
        amount = 0;
        shareMint = 0;
        shareBurn = 0;
        return abi.encode(out);
    }
}

/// @title SuperVaultSupplyPinVenuesTest
/// @notice SUP-21772 extended to the swap hooks that were not in the first pass: every remaining swapper refuses
///         a leg across which the executing strategy's SuperVault share supply moved, and stays a no-op for
///         plain accounts. The nine aggregator hooks are covered in `SuperVaultSupplyPin.t.sol` and Binance in
///         `binance/BinanceSupplyPin.t.sol`
contract SuperVaultSupplyPinVenuesTest is Test {
    address internal constant NATIVE = 0xEeeeeEeeeEeEeeEeEeEeeEEEeeeeEeeeeeeeEEeE;
    address internal constant HOLDER = address(0xBEEF);

    uint8 internal constant GENERIC = 0;
    uint8 internal constant SPECTRA_REDEEM = 1; // measures the INPUT-slot token at the payload's recipient
    uint8 internal constant UNISWAP_V4 = 2; // swaps inside _postExecute

    MockERC20 internal inputToken;
    MockERC20 internal outputToken;
    MockERC20 internal vaultShares;
    MockSuperVaultStrategy internal strategy;
    VenuePinPoolManager internal poolManager;
    address internal market;

    BaseHook[] internal hooks;
    string[] internal names;
    uint8[] internal kinds;

    function setUp() public {
        inputToken = new MockERC20("Input", "IN", 18);
        outputToken = new MockERC20("Output", "OUT", 6);
        vaultShares = new MockERC20("SuperVault Shares", "svOUT", 18);
        vaultShares.mint(HOLDER, 1_000_000e18);
        strategy = new MockSuperVaultStrategy(address(this));
        strategy.setVault(address(vaultShares));
        poolManager = new VenuePinPoolManager();
        market = address(new VenuePinPendleMarket());

        address r = address(0xA11CE); // any non-zero venue: pre/post never call it (v4 aside)
        address w = address(0xE77); // WETH9 stand-in, only read for native input
        _add(new ApproveAndSwapAerodromeUniversalRouterHook(r), "ApproveAndSwapAerodromeUniversalRouterHook", GENERIC);
        _add(new SwapAerodromeUniversalRouterHook(r), "SwapAerodromeUniversalRouterHook", GENERIC);
        _add(new ApproveAndSwapAlgebraIntegralHook(r), "ApproveAndSwapAlgebraIntegralHook", GENERIC);
        _add(new SwapAlgebraIntegralHook(r), "SwapAlgebraIntegralHook", GENERIC);
        _add(new ApproveAndSwapEverlongHook(r, w, NATIVE), "ApproveAndSwapEverlongHook", GENERIC);
        _add(new SwapEverlongHook(r, w, NATIVE), "SwapEverlongHook", GENERIC);
        _add(new ApproveAndSwapPancakeSwapHook(r, NATIVE, NATIVE), "ApproveAndSwapPancakeSwapHook", GENERIC);
        _add(new SwapPancakeSwapHook(r, NATIVE, NATIVE), "SwapPancakeSwapHook", GENERIC);
        _add(new PendleRouterSwapHook(r), "PendleRouterSwapHook", GENERIC);
        _add(new PendlePTHook(r), "PendlePTHook", GENERIC);
        _add(new PendleRouterRedeemHook(r), "PendleRouterRedeemHook", GENERIC);
        _add(new PendleUnifiedHook(r), "PendleUnifiedHook", GENERIC);
        _add(new ApproveAndSwapSparkPSMExactInHook(r), "ApproveAndSwapSparkPSMExactInHook", GENERIC);
        _add(new ApproveAndSwapSparkPSMExactOutHook(r), "ApproveAndSwapSparkPSMExactOutHook", GENERIC);
        _add(new SwapSparkPSMExactInHook(r), "SwapSparkPSMExactInHook", GENERIC);
        _add(new SwapSparkPSMExactOutHook(r), "SwapSparkPSMExactOutHook", GENERIC);
        _add(new SpectraExchangeDepositHook(r), "SpectraExchangeDepositHook", GENERIC);
        _add(new SpectraExchangeRedeemHook(r), "SpectraExchangeRedeemHook", SPECTRA_REDEEM);
        _add(new ApproveAndSwapSushiSwapHook(r, r, NATIVE), "ApproveAndSwapSushiSwapHook", GENERIC);
        _add(new SwapSushiSwapHook(r, r, NATIVE), "SwapSushiSwapHook", GENERIC);
        _add(new ApproveAndSwapUniswapV2Hook(r, NATIVE), "ApproveAndSwapUniswapV2Hook", GENERIC);
        _add(new SwapUniswapV2Hook(r, NATIVE), "SwapUniswapV2Hook", GENERIC);
        _add(new ApproveAndSwapUniswapV3Hook(r), "ApproveAndSwapUniswapV3Hook", GENERIC);
        _add(new ApproveAndSwapUniswapV3Router02Hook(r), "ApproveAndSwapUniswapV3Router02Hook", GENERIC);
        _add(new SwapUniswapV3Hook(r), "SwapUniswapV3Hook", GENERIC);
        _add(new SwapUniswapV3Router02Hook(r), "SwapUniswapV3Router02Hook", GENERIC);
        _add(new SwapUniswapV4Hook(address(poolManager)), "SwapUniswapV4Hook", UNISWAP_V4);
    }

    function _add(BaseHook h, string memory n, uint8 kind) internal {
        hooks.push(h);
        names.push(n);
        kinds.push(kind);
    }

    /// @dev The Layer-1 header is shared by every hook here; only Spectra redeem and v4 read their payload in pre/post
    function _data(uint256 i, address account) internal view returns (bytes memory) {
        bytes memory payload = kinds[i] == UNISWAP_V4
            // (zeroForOne, fee, tickSpacing, hooks, dstReceiver, sqrtPriceLimitX96, maxSlippageDeviationBps, extra)
            ? abi.encode(
                address(inputToken) < address(outputToken),
                uint24(3000),
                int24(60),
                address(0),
                account,
                uint160(0),
                uint256(0),
                bytes("")
            )
            // Spectra redeem: (recipient, minShares, command)
            : abi.encode(account, uint256(0), bytes1(0));
        return bytes.concat(
            bytes32(0),
            bytes20(market),
            bytes20(address(inputToken)),
            bytes20(address(outputToken)),
            bytes32(uint256(1e18)),
            bytes32(uint256(100e6)),
            bytes32(uint256(1e6)),
            bytes1(0),
            bytes32(payload.length),
            payload
        );
    }

    /// @dev As the strategy does: open a fresh execution context for the account, then pre
    function _pre(uint256 i, address account, bytes memory data) internal {
        ISuperHook(address(hooks[i])).setExecutionContext(account);
        vm.prank(account);
        hooks[i].preExecute(address(0), account, data);
    }

    function _post(uint256 i, address account, bytes memory data) internal {
        vm.prank(account);
        hooks[i].postExecute(address(0), account, data);
    }

    /// @dev What the venue would deliver
    function _deliver(uint256 i, address account, uint256 amount) internal {
        if (kinds[i] == UNISWAP_V4) poolManager.armDelivery(outputToken, account, amount);
        else if (kinds[i] == SPECTRA_REDEEM) inputToken.mint(account, amount);
        else outputToken.mint(account, amount);
    }

    /// @dev A supply move during the leg. A mint is the nested deposit; a burn is not reachable mid-leg on the
    ///      real vault and is here only because the pin is on the exact supply
    function _moveSupply(uint256 i, uint256 minted, uint256 burned) internal {
        if (kinds[i] == UNISWAP_V4) {
            poolManager.armSupplyMove(vaultShares, HOLDER, minted, burned);
        } else {
            if (minted != 0) vaultShares.mint(HOLDER, minted);
            if (burned != 0) vaultShares.burn(HOLDER, burned);
        }
    }

    function _expectPinRevert(uint256 i, bytes memory data) internal {
        vm.prank(address(strategy));
        vm.expectRevert(SuperVaultSupplyPin.SUPERVAULT_SUPPLY_CHANGED_DURING_SWAP.selector);
        hooks[i].postExecute(address(0), address(strategy), data);
    }

    function test_CoversEveryNewlyPinnedHook() public view {
        assertEq(hooks.length, 27);
    }

    /// @notice Ties the pin to the source tree rather than to a list in a test: every contract under
    ///         `src/hooks/swappers` that implements `_postExecute` either carries the pin or is one of the two
    ///         Gyld hooks (the bond hook pins through its trade policy's account-state commitment; the guard
    ///         hook makes no venue call). A new swap hook added without the pin fails here
    function test_SourceTree_EverySwapHookCarriesThePin() public {
        VmSafe.DirEntry[] memory entries = vm.readDir("src/hooks/swappers", 4);
        uint256 pinned;
        uint256 exempt;
        for (uint256 i; i < entries.length; ++i) {
            string memory path = entries[i].path;
            if (entries[i].isDir || !vm.contains(path, ".sol")) continue;
            string memory source = vm.readFile(path);
            if (!vm.contains(source, "function _postExecute(")) continue;
            if (vm.contains(path, "/gyld/")) {
                ++exempt;
                continue;
            }
            assertTrue(vm.contains(source, "_pinVaultSupply(account);"), string.concat(path, ": no pin"));
            assertTrue(vm.contains(source, "_requireVaultSupplyUnchanged(account);"), string.concat(path, ": no check"));
            ++pinned;
        }
        // 9 from the first pass + Binance + 26 files here (the Aerodrome base serves two hooks)
        assertEq(pinned, 36, "source files carrying the pin");
        assertEq(exempt, 2, "Gyld hooks");
    }

    /// @notice An unchanged supply passes on every hook and the measured delta is intact
    function test_AllHooks_UnchangedSupply_Passes() public {
        for (uint256 i; i < hooks.length; ++i) {
            bytes memory data = _data(i, address(strategy));
            _pre(i, address(strategy), data);
            _deliver(i, address(strategy), 99e6);
            _post(i, address(strategy), data);
            assertEq(hooks[i].getOutAmount(address(strategy)), 99e6, names[i]);
        }
    }

    /// @notice Shares minted mid-leg (a nested deposit) revert the leg on every hook; one wei is enough
    function test_AllHooks_MintMidLeg_Reverts() public {
        for (uint256 i; i < hooks.length; ++i) {
            bytes memory data = _data(i, address(strategy));
            _pre(i, address(strategy), data);
            _deliver(i, address(strategy), 99e6); // the "delivery" the deposit faked
            _moveSupply(i, 1, 0);
            _expectPinRevert(i, data);
        }
    }

    /// @notice A burn mid-leg is refused too: the pin is on the exact supply, not a direction
    function test_AllHooks_BurnMidLeg_Reverts() public {
        for (uint256 i; i < hooks.length; ++i) {
            bytes memory data = _data(i, address(strategy));
            _pre(i, address(strategy), data);
            _deliver(i, address(strategy), 99e6);
            _moveSupply(i, 0, 1);
            _expectPinRevert(i, data);
        }
    }

    /// @notice Plain accounts (this contract, an EOA) and strategies without a vault are no-ops: supply moves freely
    function test_AllHooks_NonStrategyAccounts_Unaffected() public {
        MockSuperVaultStrategy unset = new MockSuperVaultStrategy(address(this)); // getVaultInfo reverts
        VenuePinStrategyWithNoVault noVault = new VenuePinStrategyWithNoVault();
        address[4] memory accounts = [address(this), makeAddr("eoa"), address(unset), address(noVault)];
        for (uint256 i; i < hooks.length; ++i) {
            for (uint256 a; a < accounts.length; ++a) {
                bytes memory data = _data(i, accounts[a]);
                _pre(i, accounts[a], data);
                _deliver(i, accounts[a], 5e6);
                _moveSupply(i, 1e18, 0);
                _post(i, accounts[a], data);
                assertEq(hooks[i].getOutAmount(accounts[a]), 5e6, names[i]);
            }
        }
    }

    /// @notice setExecutionContext is unpermissioned: a route bumping the context mid-leg cannot blank the check
    function test_AllHooks_ContextBumpMidLeg_DoesNotDisableThePin() public {
        for (uint256 i; i < hooks.length; ++i) {
            bytes memory data = _data(i, address(strategy));
            _pre(i, address(strategy), data);
            _deliver(i, address(strategy), 99e6);
            vm.prank(address(0xBAD));
            ISuperHook(address(hooks[i])).setExecutionContext(address(strategy));
            _moveSupply(i, 1, 0);
            _expectPinRevert(i, data);
        }
    }

    /// @notice Any non-zero supply move across the leg reverts on every hook; zero never does. Loops all hooks
    ///         per run, so coverage does not depend on the profile's fuzz run count
    function testFuzz_AnySupplyDeltaReverts(uint96 delta, bool burn) public {
        if (burn) delta = uint96(bound(uint256(delta), 0, 1000e18));
        for (uint256 i; i < hooks.length; ++i) {
            bytes memory data = _data(i, address(strategy));
            _pre(i, address(strategy), data);
            _deliver(i, address(strategy), 99e6);
            _moveSupply(i, burn ? 0 : delta, burn ? delta : 0);
            if (delta != 0) {
                _expectPinRevert(i, data);
            } else {
                _post(i, address(strategy), data);
                assertEq(hooks[i].getOutAmount(address(strategy)), 99e6, names[i]);
            }
        }
    }

    /// @notice Zero supply move passes on every hook (the fuzz above may never draw it)
    function test_AllHooks_ZeroSupplyDelta_Passes() public {
        testFuzz_AnySupplyDeltaReverts(0, false);
        testFuzz_AnySupplyDeltaReverts(0, true);
    }

    /// @notice The header this file hand-encodes is the shared layout, field by field
    function test_HandEncodedHeaderMatchesTheSharedLayout() public view {
        bytes memory data = _data(0, address(strategy));
        assertEq(address(bytes20(_slice32(data, 32))), market, "yield source slot (PendlePTHook reads it)");
        assertEq(address(bytes20(_slice32(data, SwapCalldataLayout.INPUT_TOKEN_OFFSET))), address(inputToken));
        assertEq(address(bytes20(_slice32(data, SwapCalldataLayout.OUTPUT_TOKEN_OFFSET))), address(outputToken));
        assertEq(uint256(_slice32(data, SwapCalldataLayout.INPUT_AMOUNT_OFFSET)), 1e18);
        assertEq(uint256(_slice32(data, SwapCalldataLayout.OUTPUT_QUOTE_OFFSET)), 100e6);
        assertEq(uint256(_slice32(data, SwapCalldataLayout.OUTPUT_MIN_OFFSET)), 1e6);
        assertEq(uint8(data[SwapCalldataLayout.USE_PREV_HOOK_OFFSET]), 0);
        assertEq(uint256(_slice32(data, SwapCalldataLayout.PAYLOAD_LENGTH_OFFSET)), 96);
        assertEq(data.length, SwapCalldataLayout.PAYLOAD_DATA_OFFSET + 96);
    }

    function _slice32(bytes memory d, uint256 offset) internal pure returns (bytes32 out) {
        assembly ("memory-safe") {
            out := mload(add(add(d, 0x20), offset))
        }
    }
}
