// SPDX-License-Identifier: Apache-2.0
pragma solidity 0.8.30;

import { Test } from "forge-std/Test.sol";
import { IERC20 } from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import { IUnlockCallback } from "v4-core/interfaces/callback/IUnlockCallback.sol";
import { IPoolManager } from "v4-core/interfaces/IPoolManager.sol";
import { PoolKey } from "v4-core/types/PoolKey.sol";
import { BalanceDelta, toBalanceDelta } from "v4-core/types/BalanceDelta.sol";
import { Currency } from "v4-core/types/Currency.sol";

import { BaseHook } from "../../../../src/hooks/BaseHook.sol";
import { ISuperHook } from "../../../../src/interfaces/ISuperHook.sol";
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

import { ISwapRouter02 } from "../../../../src/vendor/everlong/ISwapRouter02.sol";
import { IPancakeSwapRouter } from "../../../../src/vendor/pancakeswap/IPancakeSwapRouter.sol";
import {
    IPendleRouterV4,
    TokenOutput,
    LimitOrderData,
    FillOrderParams,
    SwapData,
    SwapType
} from "../../../../src/vendor/pendle/IPendleRouterV4.sol";
import { SpectraCommands } from "../../../../src/vendor/spectra/SpectraCommands.sol";
import { IRedSnwapper } from "../../../../src/vendor/sushiswap/IRedSnwapper.sol";
import { IRouteProcessor7 } from "../../../../src/vendor/sushiswap/IRouteProcessor7.sol";

import { IAerodromeUniversalRouter } from "../../../../src/vendor/aerodrome/IAerodromeUniversalRouter.sol";
import { IAlgebraSwapRouter } from "../../../../src/vendor/algebra-integral/IAlgebraSwapRouter.sol";
import { IPSM3 } from "../../../../src/vendor/spark/IPSM3.sol";
import { IUniswapV2Router } from "../../../../src/hooks/swappers/uniswap-v2/interfaces/IUniswapV2Router.sol";
import { ISwapRouter } from "../../../../src/hooks/swappers/uniswap-v3/interfaces/ISwapRouter.sol";
import { IV3SwapRouter } from "../../../../src/hooks/swappers/uniswap-v3/interfaces/IV3SwapRouter.sol";

import { MockERC20 } from "../../../mocks/MockERC20.sol";
import { MockHook } from "../../../mocks/MockHook.sol";
import { MockPinSuperVault } from "../../../mocks/MockPinSuperVault.sol";
import { MockPendleMarket } from "../../../mocks/MockPendleMarket.sol";
import { MockStandardizedYield } from "../../../mocks/MockStandardizedYield.sol";
import { MockSuperVaultStrategy } from "../../../mocks/MockSuperVaultStrategy.sol";
import { MockYieldToken } from "../../../mocks/MockYieldToken.sol";

/// @dev What every venue in this file shares. HONEST pays the output for the input it took. POISONED keeps the
///      input, pays nothing for it, and deposits its own cash into the vault instead: the cash lands in the
///      strategy as "output" while the shares go to the attacker. `poisonFromCall` lets a later leg be the
///      poisoned one
abstract contract PinE2EVenueBase {
    IERC20 public tokenIn; // zero = native input
    IERC20 public tokenOut;
    uint256 public amountIn;
    uint256 public amountOut;
    address public recipient;
    MockPinSuperVault public vault;
    address public attacker;
    uint256 public poisonFromCall;
    uint256 public calls;

    function configure(
        IERC20 tokenIn_,
        uint256 amountIn_,
        IERC20 tokenOut_,
        uint256 amountOut_,
        address recipient_
    )
        external
    {
        tokenIn = tokenIn_;
        amountIn = amountIn_;
        tokenOut = tokenOut_;
        amountOut = amountOut_;
        recipient = recipient_;
    }

    function poison(MockPinSuperVault vault_, address attacker_, uint256 fromCall_) external {
        vault = vault_;
        attacker = attacker_;
        poisonFromCall = fromCall_;
    }

    /// @dev True when this call is a poisoned one; counts the call either way
    function _poisonedCall() internal returns (bool) {
        return address(vault) != address(0) && calls++ >= poisonFromCall;
    }

    function _depositForAttacker() internal {
        tokenOut.approve(address(vault), amountOut);
        vault.deposit(amountOut, attacker);
    }
}

/// @dev Stand-in for every router-shaped venue (Aerodrome, Algebra, Everlong, PancakeSwap, Pendle, Spark PSM,
///      Spectra, SushiSwap, Uniswap v2/v3). It does not decode each venue's ABI, but it refuses calldata that is
///      not the selector the test expects or that does not carry the expected words (the recipient and the
///      amounts), so a hook that built the wrong call fails here. The input is pulled from the caller unless the
///      hook already pushed it; native input must arrive as value
contract PinE2ERouter is PinE2EVenueBase {
    error WRONG_SELECTOR(bytes4 got, bytes4 want);
    error WORD_NOT_IN_CALLDATA(bytes32 word);
    error WRONG_VALUE(uint256 got, uint256 want);

    bytes4 public selector;
    bytes32[] public words;
    uint256 internal held;

    function expectCalldata(bytes4 selector_, bytes32[] calldata words_) external {
        selector = selector_;
        words = words_;
    }

    /// @dev Plain value with no calldata is never a swap
    receive() external payable {
        revert WRONG_SELECTOR(bytes4(0), selector);
    }

    fallback() external payable {
        if (msg.sig != selector) revert WRONG_SELECTOR(msg.sig, selector);
        for (uint256 i; i < words.length; ++i) {
            if (!_carries(msg.data, words[i])) revert WORD_NOT_IN_CALLDATA(words[i]);
        }
        if (address(tokenIn) == address(0)) {
            if (msg.value != amountIn) revert WRONG_VALUE(msg.value, amountIn);
        } else {
            uint256 pushed = tokenIn.balanceOf(address(this)) - held;
            if (pushed < amountIn) tokenIn.transferFrom(msg.sender, address(this), amountIn - pushed);
            held = tokenIn.balanceOf(address(this));
        }
        if (_poisonedCall()) _depositForAttacker();
        else tokenOut.transfer(recipient, amountOut);
    }

    function _carries(bytes calldata blob, bytes32 word) private pure returns (bool) {
        if (blob.length < 32) return false;
        for (uint256 i; i <= blob.length - 32; ++i) {
            if (bytes32(blob[i:i + 32]) == word) return true;
        }
        return false;
    }
}

/// @dev Stand-in for the Uniswap v4 PoolManager, driven by the hook's own `unlockCallback`. As on the real one,
///      `take` always pays what `swap` reported. Poisoned, `swap` also plays a pool whose `hooks` contract
///      deposits into the vault on top of that payout
contract PinE2EPoolManager is PinE2EVenueBase {
    function unlock(bytes calldata data) external returns (bytes memory) {
        return IUnlockCallback(msg.sender).unlockCallback(data);
    }

    function swap(
        PoolKey memory,
        IPoolManager.SwapParams memory params,
        bytes calldata
    )
        external
        returns (BalanceDelta)
    {
        require(params.amountSpecified == -int256(amountIn), "v4 amountSpecified");
        if (_poisonedCall()) _depositForAttacker();
        int128 spent = -int128(int256(amountIn));
        int128 bought = int128(int256(amountOut));
        return params.zeroForOne ? toBalanceDelta(spent, bought) : toBalanceDelta(bought, spent);
    }

    function sync(Currency) external { }

    function settle() external payable returns (uint256) {
        return amountIn;
    }

    function take(Currency currency, address to, uint256 amount) external {
        require(Currency.unwrap(currency) == address(tokenOut) && to == recipient && amount == amountOut, "v4 take");
        tokenOut.transfer(to, amount);
    }
}

/// @dev An input token that deposits into the vault while it is being moved, once: the way in when the venue
///      itself is fixed and honest (a PSM, a canonical router) but a token on the path is not
contract PinE2ECallbackToken is MockERC20 {
    MockPinSuperVault public vault;
    IERC20 public cash;
    address public attacker;
    uint256 public amount;

    constructor() MockERC20("Callback Token", "CBK", 18) { }

    function arm(MockPinSuperVault vault_, IERC20 cash_, address attacker_, uint256 amount_) external {
        vault = vault_;
        cash = cash_;
        attacker = attacker_;
        amount = amount_;
    }

    function transfer(address to, uint256 value) public override returns (bool) {
        _fire();
        return super.transfer(to, value);
    }

    function transferFrom(address from, address to, uint256 value) public override returns (bool) {
        _fire();
        return super.transferFrom(from, to, value);
    }

    function _fire() private {
        if (address(vault) == address(0)) return;
        MockPinSuperVault v = vault;
        vault = MockPinSuperVault(address(0));
        cash.approve(address(v), amount);
        v.deposit(amount, attacker);
    }
}

/// @title SuperVaultSupplyPinVenuesE2ETest
/// @notice SUP-21772 end to end on the 27 swap hooks pinned after the first pass. Every hook runs through
///         `executeHooks` on a strategy that belongs to a vault, with calldata its own `build` accepts and the
///         venue stand-in recognises: an honest swap; a route that deposits into the vault instead of paying;
///         and that same route with the pin's reading held still, which shows the route clears every other
///         check the hook and the strategy make, so the revert is the pin's and nothing else's. Then the same
///         for a poisoned second leg, a leg sized from the previous hook, a callback input token and native
///         input. Uniswap v4 is the exception throughout: its pool-delta equality check already refuses a nested
///         deposit, so there the pin is a second line and it has its own tests
contract SuperVaultSupplyPinVenuesE2ETest is Test {
    address internal constant NATIVE = 0xEeeeeEeeeEeEeeEeEeEeeEEEeeeeEeeeeeeeEEeE;
    address internal constant ROUTE_PROCESSOR = address(0xC10E);
    address internal constant FEE_RECIPIENT = address(0xFEE);
    address internal constant ADDRESS_THIS = address(2); // SwapRouter02's "keep it in the router" sentinel
    bytes4 internal constant PANCAKE_SWAP_EXACT_IN = 0xedad400c;
    bytes4 internal constant SPECTRA_EXECUTE = bytes4(keccak256("execute(bytes,bytes[])"));
    uint256 internal constant HOOKS = 27;
    uint256 internal constant UNISWAP_V4 = 26; // last index; the only hook with a second guard of its own
    uint256 internal constant IN = 40e18;
    uint256 internal constant OUT = 9900e18;
    uint256 internal constant DEADLINE = 4_000_000_000;

    // options for the next `_world`
    uint256 internal optLegs = 1;
    bool internal optCallbackToken;
    bool internal optNative;

    // one fresh world per hook, built by `_world`
    MockERC20 internal tokenIn;
    MockERC20 internal tokenOut; // the vault's asset
    MockPinSuperVault internal vault;
    MockSuperVaultStrategy internal strategy;
    PinE2EVenueBase internal venue;
    address internal market;
    address internal weth9;
    MockYieldToken internal yt;
    address internal attacker = makeAddr("attacker");

    BaseHook internal hook;
    string internal name;
    bytes internal data;
    uint256 internal floor; // what the strategy is told to expect at least

    /*//////////////////////////////////////////////////////////////
                              ONE LEG
    //////////////////////////////////////////////////////////////*/

    /// @notice An honest swap through the strategy is untouched by the pin, on every hook
    function test_ExecuteHooks_HonestSwap_Passes() public {
        for (uint256 i; i < HOOKS; ++i) {
            _world(i);
            strategy.executeHooks(_args());
            _assertSwapped(OUT, 0);
            assertEq(vault.balanceOf(attacker), 0, name);
        }
    }

    /// @notice THE FINDING, closed on every hook: the route keeps the input and deposits its own cash into the
    ///         vault instead of paying for it. The batch fails
    function test_ExecuteHooks_DepositMidSwap_FailsTheBatch() public {
        for (uint256 i; i < HOOKS; ++i) {
            _world(i);
            venue.poison(vault, attacker, 0);
            _expectBatchFails(_args());
        }
    }

    /// @notice The same poisoned route with the pin's reading held still goes through: the input is gone, the
    ///         deposited cash is reported as the swap's output and the attacker holds shares for it. No other
    ///         check stands in the way, which is what the pin is for. Uniswap v4 excluded, see below
    function test_PoisonedRoute_ClearsEveryOtherCheck() public {
        for (uint256 i; i < UNISWAP_V4; ++i) {
            _world(i);
            venue.poison(vault, attacker, 0);
            _holdPinStill();
            strategy.executeHooks(_args());
            vm.clearMockedCalls();
            _assertSwapped(OUT, 0);
            assertEq(vault.balanceOf(attacker), OUT, string.concat(name, ": attacker paid in shares"));
        }
    }

    /// @notice An account that names no vault is a plain account to the pin, whether `getVaultInfo` reverts or
    ///         answers with a zero vault: the same route is not refused. Guards against the pin firing on
    ///         something other than the vault's share supply. Uniswap v4 excluded
    function test_ExecuteHooks_NoVaultNamed_PinIsANoOp() public {
        for (uint256 i; i < UNISWAP_V4; ++i) {
            _world(i);
            venue.poison(vault, attacker, 0);
            strategy.setVault(address(0)); // getVaultInfo reverts
            strategy.executeHooks(_args());
            assertEq(vault.balanceOf(attacker), OUT, name);

            _world(i);
            venue.poison(vault, attacker, 0);
            vm.mockCall(
                address(strategy),
                abi.encodeCall(MockSuperVaultStrategy.getVaultInfo, ()),
                abi.encode(address(0), address(0), uint8(0))
            );
            strategy.executeHooks(_args());
            vm.clearMockedCalls();
            assertEq(vault.balanceOf(attacker), OUT, name);
        }
    }

    /*//////////////////////////////////////////////////////////////
                              UNISWAP V4
    //////////////////////////////////////////////////////////////*/

    /// @notice Uniswap v4, pin first: with a pool whose `hooks` contract deposits into the vault mid-swap, the
    ///         leg fails on the pin, which is checked straight after `unlock`
    function test_UniswapV4_DepositMidSwap_PinFiresFirst() public {
        _world(UNISWAP_V4);
        venue.poison(vault, attacker, 0);
        _runV4LegUpToPost();
        vm.prank(address(strategy));
        vm.expectRevert(SuperVaultSupplyPin.SUPERVAULT_SUPPLY_CHANGED_DURING_SWAP.selector);
        hook.postExecute(address(0), address(strategy), data);
    }

    /// @notice Uniswap v4, pin held still: the same leg is still refused, by the hook's own check that the
    ///         pool's reported output equals the receiver's balance delta. On v4 the pin is defence in depth
    function test_UniswapV4_DepositMidSwap_PinHeldStill_OwnCheckStillRefuses() public {
        _world(UNISWAP_V4);
        venue.poison(vault, attacker, 0);
        _runV4LegUpToPost();
        _holdPinStill();
        vm.prank(address(strategy));
        vm.expectRevert(SwapUniswapV4Hook.OUTPUT_AMOUNT_DIFFERENT_THAN_TRUE.selector);
        hook.postExecute(address(0), address(strategy), data);
        vm.clearMockedCalls();

        // and through the strategy the batch fails either way
        _world(UNISWAP_V4);
        venue.poison(vault, attacker, 0);
        _holdPinStill();
        _expectBatchFails(_args());
        vm.clearMockedCalls();
    }

    /// @dev What the strategy does for a v4 leg before `postExecute`: context, pre, input pushed to the hook
    function _runV4LegUpToPost() internal {
        ISuperHook(address(hook)).setExecutionContext(address(strategy));
        vm.startPrank(address(strategy));
        hook.preExecute(address(0), address(strategy), data);
        tokenIn.transfer(address(hook), IN);
        vm.stopPrank();
    }

    /*//////////////////////////////////////////////////////////////
                         TWO LEGS, ONE BATCH
    //////////////////////////////////////////////////////////////*/

    /// @notice Two honest legs of the same hook in one batch both go through: the pin of the first leg does not
    ///         leak into the second
    function test_TwoLegs_BothHonest_Pass() public {
        optLegs = 2;
        for (uint256 i; i < HOOKS; ++i) {
            _world(i);
            strategy.executeHooks(_args());
            assertEq(tokenOut.balanceOf(address(strategy)), 2 * OUT, string.concat(name, ": both legs paid"));
            assertEq(tokenIn.balanceOf(address(strategy)), 0, string.concat(name, ": both inputs spent"));
        }
    }

    /// @notice An honest first leg does not buy the second one a pass: a deposit during leg two fails the batch
    function test_TwoLegs_SecondPoisoned_FailsTheBatch() public {
        optLegs = 2;
        for (uint256 i; i < HOOKS; ++i) {
            _world(i);
            venue.poison(vault, attacker, 1);
            _expectBatchFails(_args());
        }
    }

    /*//////////////////////////////////////////////////////////////
                     SIZED FROM THE PREVIOUS HOOK
    //////////////////////////////////////////////////////////////*/

    /// @notice A leg that takes its input amount from the previous hook is pinned like any other. Covers every
    ///         hook whose calldata is unchanged when the previous amount equals the quoted one
    function test_UsePrevHookAmount_Chain_IsPinned() public {
        uint256 covered;
        for (uint256 i; i < HOOKS; ++i) {
            if (!_chainsFromPrev(i)) continue;
            ++covered;
            _world(i);
            strategy.executeHooks(_chainArgs());
            _assertSwapped(OUT, 0);

            _world(i);
            venue.poison(vault, attacker, 0);
            _expectBatchFails(_chainArgs());
        }
        assertEq(covered, 21, "hooks covered by the chain test");
    }

    /// @dev Left out: the deprecated Pendle swap hook, Pendle redeem and the two Spectra hooks size from their own
    ///      payload fields; Spark exact-out reads the previous amount as the OUTPUT wanted, which changes the call
    function _chainsFromPrev(uint256 i) internal pure returns (bool) {
        return i != 8 && i != 10 && i != 13 && i != 15 && i != 16 && i != 17;
    }

    function _chainArgs() internal returns (MockSuperVaultStrategy.ExecuteArgs memory args) {
        MockHook prev = new MockHook(ISuperHook.HookType.INFLOW, address(tokenIn));
        prev.setOutAmount(IN, address(strategy)); // "the previous leg produced IN of the input token"
        prev.setOutToken(address(tokenIn));
        bytes memory chained = data;
        chained[188] = bytes1(uint8(1)); // usePrevHookAmount
        args.hooks = new address[](2);
        args.hooks[0] = address(prev);
        args.hooks[1] = address(hook);
        args.hookCalldata = new bytes[](2);
        args.hookCalldata[1] = chained;
        args.expectedAssetsOrSharesOut = new uint256[](2);
        args.expectedAssetsOrSharesOut[1] = floor;
    }

    /*//////////////////////////////////////////////////////////////
                         CALLBACK INPUT TOKEN
    //////////////////////////////////////////////////////////////*/

    /// @notice The venue is honest but the input token deposits into the vault while it is being moved. This is
    ///         the realistic way in for fixed venues (Spark PSM, canonical Uniswap routers). Refused on every hook
    function test_CallbackInputToken_DepositsWhileMoved_FailsTheBatch() public {
        optCallbackToken = true;
        for (uint256 i; i < HOOKS; ++i) {
            _world(i);
            strategy.executeHooks(_args()); // unarmed: an ordinary token
            _assertSwapped(OUT, 0);

            _world(i);
            _armCallbackToken();
            _expectBatchFails(_args());

            if (i == UNISWAP_V4) continue;
            // pin held still: the swap is honestly paid AND the deposit's cash is counted on top of it
            _world(i);
            _armCallbackToken();
            _holdPinStill();
            strategy.executeHooks(_args());
            vm.clearMockedCalls();
            _assertSwapped(2 * OUT, 0);
            assertEq(vault.balanceOf(attacker), OUT, string.concat(name, ": attacker paid in shares"));
        }
    }

    function _armCallbackToken() internal {
        tokenOut.mint(address(tokenIn), OUT);
        PinE2ECallbackToken(address(tokenIn)).arm(vault, IERC20(address(tokenOut)), attacker, OUT);
    }

    /*//////////////////////////////////////////////////////////////
                             NATIVE INPUT
    //////////////////////////////////////////////////////////////*/

    /// @notice Native in, vault asset out, on the hooks that take native input through a router (Everlong,
    ///         PancakeSwap, SushiSwap, Uniswap v2): honest passes, a nested deposit fails the batch, and with
    ///         the pin held still the deposit is taken for the swap's output
    function test_NativeInput_HonestPasses_DepositFailsTheBatch() public {
        optNative = true;
        uint8[8] memory nativeHooks = [4, 5, 6, 7, 18, 19, 20, 21];
        for (uint256 k; k < nativeHooks.length; ++k) {
            uint256 i = nativeHooks[k];
            _world(i);
            strategy.executeHooks(_args());
            _assertSwapped(OUT, 0);
            assertEq(address(venue).balance, IN, string.concat(name, ": native reached the venue"));

            _world(i);
            venue.poison(vault, attacker, 0);
            _expectBatchFails(_args());

            _world(i);
            venue.poison(vault, attacker, 0);
            _holdPinStill();
            strategy.executeHooks(_args());
            vm.clearMockedCalls();
            _assertSwapped(OUT, 0);
            assertEq(vault.balanceOf(attacker), OUT, string.concat(name, ": attacker paid in shares"));
        }
    }

    /*//////////////////////////////////////////////////////////////
                                 WORLD
    //////////////////////////////////////////////////////////////*/

    function _holdPinStill() internal {
        vm.mockCall(address(vault), abi.encodeCall(IERC20.totalSupply, ()), abi.encode(vault.totalSupply()));
    }

    function _expectBatchFails(MockSuperVaultStrategy.ExecuteArgs memory args) internal {
        vm.expectRevert(MockSuperVaultStrategy.OPERATION_FAILED.selector);
        strategy.executeHooks(args);
    }

    function _assertSwapped(uint256 expectedOut, uint256 expectedInputLeft) internal view {
        uint256 inputLeft = optNative ? address(strategy).balance : tokenIn.balanceOf(address(strategy));
        assertEq(tokenOut.balanceOf(address(strategy)), expectedOut, string.concat(name, ": output at the strategy"));
        assertEq(inputLeft, expectedInputLeft, string.concat(name, ": input spent"));
        assertEq(hook.getOutAmount(address(strategy)), expectedOut, string.concat(name, ": measured output"));
    }

    function _args() internal view returns (MockSuperVaultStrategy.ExecuteArgs memory args) {
        args.hooks = new address[](optLegs);
        args.hookCalldata = new bytes[](optLegs);
        args.expectedAssetsOrSharesOut = new uint256[](optLegs);
        for (uint256 l; l < optLegs; ++l) {
            args.hooks[l] = address(hook);
            args.hookCalldata[l] = data;
            args.expectedAssetsOrSharesOut[l] = floor;
        }
    }

    function _in() internal view returns (address) {
        return optNative ? NATIVE : address(tokenIn);
    }

    function _world(uint256 i) internal {
        tokenIn = optCallbackToken ? MockERC20(address(new PinE2ECallbackToken())) : new MockERC20("Input", "IN", 18);
        tokenOut = new MockERC20("Vault Asset", "OUT", 18);
        strategy = new MockSuperVaultStrategy(address(this));
        vault = new MockPinSuperVault(address(tokenOut), address(strategy));
        vault.mint(makeAddr("lp"), 1_000_000e18);
        strategy.setVault(address(vault));
        venue = i == UNISWAP_V4 ? PinE2EVenueBase(new PinE2EPoolManager()) : PinE2EVenueBase(new PinE2ERouter());
        venue.configure(
            IERC20(optNative ? address(0) : address(tokenIn)), IN, IERC20(address(tokenOut)), OUT, address(strategy)
        );
        tokenOut.mint(address(venue), 100_000e18);
        if (optNative) {
            vm.deal(address(strategy), IN * optLegs);
        } else {
            tokenIn.mint(address(strategy), IN * optLegs);
            // the Swap* variants expect a standing allowance; the ApproveAndSwap* ones set and clear their own
            vm.prank(address(strategy));
            tokenIn.approve(address(venue), type(uint256).max);
        }
        floor = OUT;

        if (i < 2) _aerodrome(i);
        else if (i < 4) _algebra(i);
        else if (i < 6) _everlong(i);
        else if (i < 8) _pancake(i);
        else if (i < 12) _pendle(i);
        else if (i < 16) _spark(i);
        else if (i < 18) _spectra(i);
        else if (i < 20) _sushi(i);
        else if (i < 22) _uniV2(i);
        else if (i < 26) _uniV3(i);
        else _uniV4();
    }

    /// @dev The call the venue must receive: this selector, carrying the strategy as a word and these amounts
    function _expect(bytes4 selector, uint256 a, uint256 b) internal {
        bytes32[] memory words = new bytes32[](b == 0 ? 2 : 3);
        words[0] = bytes32(uint256(uint160(address(strategy))));
        words[1] = bytes32(a);
        if (b != 0) words[2] = bytes32(b);
        PinE2ERouter(payable(address(venue))).expectCalldata(selector, words);
    }

    function _header(
        address yieldSource,
        address input,
        address output,
        uint256 amount,
        uint256 minimum,
        bytes memory payload
    )
        internal
        pure
        returns (bytes memory)
    {
        return bytes.concat(
            bytes32(0),
            bytes20(yieldSource),
            bytes20(input),
            bytes20(output),
            bytes32(amount),
            bytes32(minimum), // outputQuote
            bytes32(minimum), // outputMin
            bytes1(0),
            bytes32(payload.length),
            payload
        );
    }

    function _swapHeader(bytes memory payload) internal view returns (bytes memory) {
        return _header(address(0), _in(), address(tokenOut), IN, OUT, payload);
    }

    /*//////////////////////////////////////////////////////////////
                              PER VENUE
    //////////////////////////////////////////////////////////////*/

    function _aerodrome(uint256 i) internal {
        address r = address(venue);
        (hook, name) = i == 0
            ? (
                BaseHook(new ApproveAndSwapAerodromeUniversalRouterHook(r)),
                "ApproveAndSwapAerodromeUniversalRouterHook"
            )
            : (BaseHook(new SwapAerodromeUniversalRouterHook(r)), "SwapAerodromeUniversalRouterHook");
        // classic route, one volatile hop
        bytes memory path = abi.encodePacked(address(tokenIn), bytes1(0), address(tokenOut));
        data = _swapHeader(abi.encode(uint8(0), DEADLINE, path));
        _expect(IAerodromeUniversalRouter.execute.selector, IN, OUT);
    }

    function _algebra(uint256 i) internal {
        address r = address(venue);
        (hook, name) = i == 2
            ? (BaseHook(new ApproveAndSwapAlgebraIntegralHook(r)), "ApproveAndSwapAlgebraIntegralHook")
            : (BaseHook(new SwapAlgebraIntegralHook(r)), "SwapAlgebraIntegralHook");
        data = _swapHeader(abi.encode(address(0), DEADLINE, uint160(0)));
        _expect(IAlgebraSwapRouter.exactInputSingle.selector, IN, OUT);
    }

    function _everlong(uint256 i) internal {
        address r = address(venue);
        weth9 = address(new MockERC20("Wrapped Native", "WETH9", 18));
        (hook, name) = i == 4
            ? (BaseHook(new ApproveAndSwapEverlongHook(r, weth9, NATIVE)), "ApproveAndSwapEverlongHook")
            : (BaseHook(new SwapEverlongHook(r, weth9, NATIVE)), "SwapEverlongHook");
        // two legs (60/40) into the router, then a fee-taking sweep to the strategy; native adds a refund
        bytes[] memory calls = new bytes[](optNative ? 4 : 3);
        calls[0] = _everlongLeg(IN * 6 / 10);
        calls[1] = _everlongLeg(IN - IN * 6 / 10);
        calls[2] = abi.encodeWithSelector(
            ISwapRouter02.sweepTokenWithFee.selector,
            address(tokenOut),
            OUT,
            address(strategy),
            uint256(4),
            FEE_RECIPIENT
        );
        if (optNative) calls[3] = abi.encodeWithSelector(ISwapRouter02.refundETH.selector);
        bytes memory txData = abi.encodeWithSelector(ISwapRouter02.multicall.selector, DEADLINE, calls);
        floor = OUT * 9996 / 10_000; // the sweep's 4 bips
        data = _header(address(0), _in(), address(tokenOut), IN, floor, abi.encode(txData));
        _expect(ISwapRouter02.multicall.selector, IN * 6 / 10, IN - IN * 6 / 10);
    }

    function _everlongLeg(uint256 amount) internal view returns (bytes memory) {
        address legIn = optNative ? weth9 : address(tokenIn);
        return abi.encodeWithSelector(
            ISwapRouter02.exactInputSingle.selector,
            ISwapRouter02.ExactInputSingleParams(legIn, address(tokenOut), 500, ADDRESS_THIS, amount, 0, 0)
        );
    }

    function _pancake(uint256 i) internal {
        address r = address(venue);
        (hook, name) = i == 6
            ? (BaseHook(new ApproveAndSwapPancakeSwapHook(r, NATIVE, NATIVE)), "ApproveAndSwapPancakeSwapHook")
            : (BaseHook(new SwapPancakeSwapHook(r, NATIVE, NATIVE)), "SwapPancakeSwapHook");
        IPancakeSwapRouter.BaseExactInRequest memory req = IPancakeSwapRouter.BaseExactInRequest({
            inputToken: _in(), outputToken: address(tokenOut), minOutputAmount: OUT, deadline: DEADLINE
        });
        uint256[] memory routesAmount = new uint256[](1);
        routesAmount[0] = IN;
        IPancakeSwapRouter.RouterPath[][] memory routes = new IPancakeSwapRouter.RouterPath[][](1);
        routes[0] = new IPancakeSwapRouter.RouterPath[](1);
        routes[0][0] = IPancakeSwapRouter.RouterPath({
            mixAdapters: new uint256[](0),
            assetTo: new address[](0),
            rawData: new uint256[](0),
            extraData: new bytes[](0),
            fromToken: _in()
        });
        bytes memory txData = abi.encodeWithSelector(
            PANCAKE_SWAP_EXACT_IN, uint256(1), req, routesAmount, routes, uint256(0), address(strategy)
        );
        data = _swapHeader(abi.encode(txData));
        _expect(PANCAKE_SWAP_EXACT_IN, IN, OUT);
    }

    /// @dev All four sell (or redeem) PT for the vault's asset: tokenIn plays the PT
    function _pendle(uint256 i) internal {
        MockStandardizedYield sy = new MockStandardizedYield(address(tokenOut), address(tokenIn), address(0));
        address[] memory valid = new address[](1);
        valid[0] = address(tokenOut);
        sy.setTokensOut(valid);
        yt = new MockYieldToken("YT", "YT", 18);
        yt.setSY(address(sy));
        yt.setPT(address(tokenIn));
        market = address(new MockPendleMarket(address(sy), address(tokenIn), address(yt)));
        address r = address(venue);
        LimitOrderData memory limit = LimitOrderData({
            limitRouter: address(0),
            epsSkipMarket: 0,
            normalFills: new FillOrderParams[](0),
            flashFills: new FillOrderParams[](0),
            optData: ""
        });
        SwapData memory none =
            SwapData({ swapType: SwapType.NONE, extRouter: address(0), extCalldata: "", needScale: false });

        if (i == 8) {
            hook = new PendleRouterSwapHook(r);
            name = "PendleRouterSwapHook";
            TokenOutput memory output = TokenOutput({
                tokenOut: address(tokenOut),
                minTokenOut: OUT,
                tokenRedeemSy: address(tokenOut),
                pendleSwap: address(0xBEEF),
                swapData: none
            });
            bytes memory txData = abi.encodeWithSelector(
                IPendleRouterV4.swapExactPtForToken.selector, address(strategy), market, IN, output, limit
            );
            data = _header(address(0), address(0), address(tokenOut), 0, 0, abi.encode(market, uint256(0), txData));
            _expect(IPendleRouterV4.swapExactPtForToken.selector, IN, OUT);
        } else if (i == 9) {
            hook = new PendlePTHook(r);
            name = "PendlePTHook";
            data = _header(market, address(tokenIn), address(tokenOut), IN, OUT, abi.encode(limit));
            _expect(IPendleRouterV4.swapExactPtForToken.selector, IN, OUT);
        } else if (i == 10) {
            hook = new PendleRouterRedeemHook(r);
            name = "PendleRouterRedeemHook";
            TokenOutput memory output = TokenOutput({
                tokenOut: address(tokenOut),
                minTokenOut: OUT,
                tokenRedeemSy: address(0),
                pendleSwap: address(0),
                swapData: none
            });
            data = _header(
                address(0),
                address(0),
                address(tokenOut),
                IN,
                0,
                abi.encode(address(0), address(yt), address(tokenIn), address(tokenOut), OUT, output)
            );
            _expect(IPendleRouterV4.redeemPyToToken.selector, IN, OUT);
        } else {
            hook = new PendleUnifiedHook(r);
            name = "PendleUnifiedHook";
            bytes memory routing = abi.encode(address(tokenOut), address(0xBEEF), none, limit);
            data = _header(
                market,
                address(0),
                address(tokenOut),
                IN,
                OUT,
                abi.encode(IPendleRouterV4.swapExactPtForToken.selector, routing)
            );
            _expect(IPendleRouterV4.swapExactPtForToken.selector, IN, OUT);
        }
    }

    function _spark(uint256 i) internal {
        address r = address(venue);
        bytes memory payload = abi.encode(address(strategy), uint256(0));
        if (i == 12 || i == 14) {
            (hook, name) = i == 12
                ? (BaseHook(new ApproveAndSwapSparkPSMExactInHook(r)), "ApproveAndSwapSparkPSMExactInHook")
                : (BaseHook(new SwapSparkPSMExactInHook(r)), "SwapSparkPSMExactInHook");
            data = _swapHeader(payload);
            _expect(IPSM3.swapExactIn.selector, IN, OUT);
        } else {
            (hook, name) = i == 13
                ? (BaseHook(new ApproveAndSwapSparkPSMExactOutHook(r)), "ApproveAndSwapSparkPSMExactOutHook")
                : (BaseHook(new SwapSparkPSMExactOutHook(r)), "SwapSparkPSMExactOutHook");
            // exact out: the amount slot carries the output wanted, the min slot the most input to spend
            data = _header(address(0), address(tokenIn), address(tokenOut), OUT, IN, payload);
            _expect(IPSM3.swapExactOut.selector, IN, OUT);
        }
    }

    function _spectra(uint256 i) internal {
        address r = address(venue);
        if (i == 16) {
            // deposit: the PT minted is what the hook measures, so the vault's asset plays the PT
            hook = new SpectraExchangeDepositHook(r);
            name = "SpectraExchangeDepositHook";
            bytes memory commands = new bytes(1);
            commands[0] = bytes1(uint8(SpectraCommands.DEPOSIT_ASSET_IN_PT));
            bytes[] memory inputs = new bytes[](1);
            inputs[0] = abi.encode(address(tokenOut), IN, address(strategy), address(strategy), uint256(1));
            bytes memory txData = abi.encodeWithSelector(SPECTRA_EXECUTE, commands, inputs);
            data = _header(
                address(0), address(0), address(tokenOut), 0, 0, abi.encode(address(tokenOut), uint256(0), txData)
            );
            _expect(SPECTRA_EXECUTE, IN, 0);
        } else {
            // redeem: the asset received sits in the INPUT slot and the PT burned in the output slot
            hook = new SpectraExchangeRedeemHook(r);
            name = "SpectraExchangeRedeemHook";
            data = _header(
                address(0),
                address(tokenOut),
                address(tokenIn),
                IN,
                0,
                abi.encode(address(strategy), OUT, bytes1(uint8(SpectraCommands.REDEEM_PT_FOR_ASSET)))
            );
            _expect(SPECTRA_EXECUTE, IN, OUT);
        }
    }

    function _sushi(uint256 i) internal {
        address r = address(venue);
        (hook, name) = i == 18
            ? (BaseHook(new ApproveAndSwapSushiSwapHook(r, ROUTE_PROCESSOR, NATIVE)), "ApproveAndSwapSushiSwapHook")
            : (BaseHook(new SwapSushiSwapHook(r, ROUTE_PROCESSOR, NATIVE)), "SwapSushiSwapHook");
        bytes memory inner = abi.encodeWithSelector(
            IRouteProcessor7.processRoute.selector,
            _in(),
            IN,
            address(tokenOut),
            OUT,
            address(strategy),
            hex"01aa",
            true,
            uint32(0)
        );
        bytes memory txData = abi.encodeWithSelector(
            IRedSnwapper.snwap.selector,
            _in(),
            IN,
            address(strategy),
            address(tokenOut),
            OUT * 90 / 100,
            ROUTE_PROCESSOR,
            inner
        );
        floor = OUT * 95 / 100;
        data = _header(address(0), _in(), address(tokenOut), IN, floor, abi.encode(txData));
        _expect(IRedSnwapper.snwap.selector, IN, OUT * 90 / 100);
    }

    function _uniV2(uint256 i) internal {
        address r = address(venue);
        (hook, name) = i == 20
            ? (BaseHook(new ApproveAndSwapUniswapV2Hook(r, NATIVE)), "ApproveAndSwapUniswapV2Hook")
            : (BaseHook(new SwapUniswapV2Hook(r, NATIVE)), "SwapUniswapV2Hook");
        address[] memory path = new address[](2);
        path[0] = optNative ? address(0xE77) : address(tokenIn); // native legs route through the wrapped token
        path[1] = address(tokenOut);
        data = _swapHeader(abi.encode(DEADLINE, path));
        if (optNative) _expect(IUniswapV2Router.swapExactETHForTokens.selector, OUT, 0);
        else _expect(IUniswapV2Router.swapExactTokensForTokens.selector, IN, OUT);
    }

    function _uniV3(uint256 i) internal {
        address r = address(venue);
        if (i == 22 || i == 24) {
            (hook, name) = i == 22
                ? (BaseHook(new ApproveAndSwapUniswapV3Hook(r)), "ApproveAndSwapUniswapV3Hook")
                : (BaseHook(new SwapUniswapV3Hook(r)), "SwapUniswapV3Hook");
            data = _swapHeader(abi.encode(uint24(3000), DEADLINE, uint160(0)));
            _expect(ISwapRouter.exactInputSingle.selector, IN, OUT);
        } else {
            (hook, name) = i == 23
                ? (BaseHook(new ApproveAndSwapUniswapV3Router02Hook(r)), "ApproveAndSwapUniswapV3Router02Hook")
                : (BaseHook(new SwapUniswapV3Router02Hook(r)), "SwapUniswapV3Router02Hook");
            data = _swapHeader(abi.encode(uint24(3000), uint160(0)));
            _expect(IV3SwapRouter.exactInputSingle.selector, IN, OUT);
        }
    }

    function _uniV4() internal {
        hook = new SwapUniswapV4Hook(address(venue));
        name = "SwapUniswapV4Hook";
        // (zeroForOne, fee, tickSpacing, hooks, dstReceiver, sqrtPriceLimitX96, maxSlippageDeviationBps, extra)
        data = _swapHeader(
            abi.encode(
                address(tokenIn) < address(tokenOut),
                uint24(3000),
                int24(60),
                address(0),
                address(strategy),
                uint160(0),
                uint256(0),
                bytes("")
            )
        );
    }
}
