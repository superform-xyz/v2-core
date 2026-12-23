// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import { Test } from "forge-std/Test.sol";
import { IERC20 } from "@openzeppelin/contracts/interfaces/IERC20.sol";

import { ApproveAndSwapBinanceHook } from "../../../../../src/hooks/swappers/binance/ApproveAndSwapBinanceHook.sol";
import { SuperVaultSupplyPin } from "../../../../../src/hooks/swappers/SuperVaultSupplyPin.sol";
import { ISuperHook, ISuperHookInspector } from "../../../../../src/interfaces/ISuperHook.sol";
import { ISuperHookSwap } from "../../../../../src/interfaces/ISuperHookSwap.sol";

import { MockERC20 } from "../../../../mocks/MockERC20.sol";
import { MockSuperVaultStrategy } from "../../../../mocks/MockSuperVaultStrategy.sol";
import { MockPinSuperVault } from "../../../../mocks/MockPinSuperVault.sol";

/// @dev Stand-in for the router diamond: any calldata lands in the fallback. HONEST pulls the input and pays the
///      output. POISONED pulls the input, pays NOTHING for it, and instead deposits its own cash into the vault,
///      which lands in the strategy as "output" while the shares go to the attacker.
contract PinTestBinanceRouter {
    IERC20 public tokenIn;
    IERC20 public tokenOut;
    uint256 public amountIn;
    uint256 public amountOut;
    MockPinSuperVault public vault;
    address public attacker;

    function configure(IERC20 tokenIn_, uint256 amountIn_, IERC20 tokenOut_, uint256 amountOut_) external {
        tokenIn = tokenIn_;
        amountIn = amountIn_;
        tokenOut = tokenOut_;
        amountOut = amountOut_;
    }

    function poison(MockPinSuperVault vault_, address attacker_) external {
        vault = vault_;
        attacker = attacker_;
    }

    fallback() external {
        tokenIn.transferFrom(msg.sender, address(this), amountIn);
        if (address(vault) == address(0)) {
            tokenOut.transfer(msg.sender, amountOut);
        } else {
            tokenOut.approve(address(vault), amountOut);
            vault.deposit(amountOut, attacker);
        }
    }
}

/// @title BinanceSupplyPin
/// @notice SUP-21772 on `ApproveAndSwapBinanceHook`: a bStock -> USDT leg on a USDT SuperVault measures its
///         output as the strategy's USDT balance delta, so a nested `SuperVault.deposit` could stand in for the
///         swap's output. The hook pins the vault's share supply across the leg.
contract BinanceSupplyPin is Test {
    uint256 internal constant CAP = 10_000_000e18;
    uint256 internal constant SELL = 40e18; // bStock in
    uint256 internal constant FLOOR = 9900e18; // USDT out

    MockERC20 internal bStock;
    MockERC20 internal usdt;
    MockPinSuperVault internal vault;
    MockSuperVaultStrategy internal strategy;
    PinTestBinanceRouter internal router;
    ApproveAndSwapBinanceHook internal hook;
    address internal attacker = makeAddr("attacker");

    function setUp() public {
        bStock = new MockERC20("AAPLB", "AAPLB", 18);
        usdt = new MockERC20("USDT", "USDT", 18);
        strategy = new MockSuperVaultStrategy(address(this));
        vault = new MockPinSuperVault(address(usdt), address(strategy));
        vault.mint(makeAddr("lp"), 1_000_000e18);
        strategy.setVault(address(vault));
        router = new PinTestBinanceRouter();
        hook = new ApproveAndSwapBinanceHook(address(router), CAP);

        bStock.mint(address(strategy), SELL);
        usdt.mint(address(router), 100_000e18);
        router.configure(IERC20(address(bStock)), SELL, IERC20(address(usdt)), FLOOR);
    }

    function _data() internal view returns (bytes memory) {
        return hook.encodeSwapData(
            ISuperHookSwap.SwapHeader({
                inputToken: address(bStock),
                outputToken: address(usdt),
                inputAmount: SELL,
                outputQuote: FLOOR,
                outputMin: FLOOR,
                usePrevHookAmount: false
            }),
            abi.encode(address(router), hex"ad43f73d00000000")
        );
    }

    function _args() internal view returns (MockSuperVaultStrategy.ExecuteArgs memory args) {
        args.hooks = new address[](1);
        args.hooks[0] = address(hook);
        args.hookCalldata = new bytes[](1);
        args.hookCalldata[0] = _data();
        args.expectedAssetsOrSharesOut = new uint256[](1);
        args.expectedAssetsOrSharesOut[0] = FLOOR;
    }

    function _pre(address account, bytes memory data) internal {
        ISuperHook(address(hook)).setExecutionContext(account);
        vm.prank(account);
        hook.preExecute(address(0), account, data);
    }

    /*//////////////////////////////////////////////////////////////
                        THROUGH executeHooks
    //////////////////////////////////////////////////////////////*/

    /// @notice An honest sell through the strategy is untouched by the pin
    function test_ExecuteHooks_HonestSell_Passes() public {
        strategy.executeHooks(_args());
        assertEq(usdt.balanceOf(address(strategy)), FLOOR, "swap paid");
        assertEq(bStock.balanceOf(address(strategy)), 0, "bStock sold");
        assertEq(hook.getOutAmount(address(strategy)), FLOOR);
        assertEq(vault.balanceOf(attacker), 0);
    }

    /// @notice THE FINDING, closed. The route keeps the bStock and deposits its own USDT into the vault instead
    ///         of paying for it: the strategy's USDT delta, the hook's `outputMin` and the strategy's expected
    ///         output would all pass, the attacker would hold shares for the cash it "paid". The pin fails the
    ///         batch.
    function test_ExecuteHooks_DepositMidSwap_FailsTheBatch() public {
        router.poison(vault, attacker);
        MockSuperVaultStrategy.ExecuteArgs memory args = _args(); // built first: expectRevert must land on
        // executeHooks
        vm.expectRevert(MockSuperVaultStrategy.OPERATION_FAILED.selector);
        strategy.executeHooks(args);
    }

    /// @notice The same poisoned route really does clear every OTHER check: with the pin's reading held still,
    ///         the whole batch goes through, the bStock is gone, the deposited cash is reported as the swap's
    ///         output and the attacker holds shares for it. This is what the pin is for
    function test_PoisonedRoute_ClearsEveryOtherCheck() public {
        router.poison(vault, attacker);
        vm.mockCall(address(vault), abi.encodeCall(IERC20.totalSupply, ()), abi.encode(vault.totalSupply()));
        strategy.executeHooks(_args());
        vm.clearMockedCalls();

        assertEq(bStock.balanceOf(address(strategy)), 0, "the bStock was taken");
        assertEq(usdt.balanceOf(address(strategy)), FLOOR, "the deposit's cash sits where the output should");
        assertEq(hook.getOutAmount(address(strategy)), FLOOR, "and is measured as the swap's output");
        assertEq(vault.balanceOf(attacker), FLOOR, "and the attacker was paid in shares for it");
    }

    /// @notice At hook level the poisoned leg fails on the pin's own error, not on another check
    function test_PoisonedLeg_RevertsWithThePinError() public {
        router.poison(vault, attacker);
        bytes memory data = _data();
        _pre(address(strategy), data);
        vm.startPrank(address(strategy));
        bStock.approve(address(router), SELL);
        (bool ok,) = address(router).call(hex"ad43f73d00000000");
        bStock.approve(address(router), 0);
        vm.stopPrank();
        assertTrue(ok);

        vm.prank(address(strategy));
        vm.expectRevert(SuperVaultSupplyPin.SUPERVAULT_SUPPLY_CHANGED_DURING_SWAP.selector);
        hook.postExecute(address(0), address(strategy), data);
    }

    /*//////////////////////////////////////////////////////////////
                           PRE / POST EDGES
    //////////////////////////////////////////////////////////////*/

    /// @notice One wei of supply, minted or burned, fails the leg; an unchanged supply does not
    function testFuzz_AnySupplyDeltaReverts(uint96 delta, bool burn) public {
        bytes memory data = _data();
        _pre(address(strategy), data);
        usdt.mint(address(strategy), FLOOR);
        if (burn) {
            delta = uint96(bound(uint256(delta), 0, 1_000_000e18));
            if (delta != 0) vault.burn(makeAddr("lp"), delta);
        } else if (delta != 0) {
            vault.mint(attacker, delta);
        }
        vm.prank(address(strategy));
        if (delta != 0) vm.expectRevert(SuperVaultSupplyPin.SUPERVAULT_SUPPLY_CHANGED_DURING_SWAP.selector);
        hook.postExecute(address(0), address(strategy), data);
        if (delta == 0) assertEq(hook.getOutAmount(address(strategy)), FLOOR);
    }

    /// @notice `setExecutionContext` is unpermissioned: a route bumping the context mid-leg cannot blank the pin.
    ///         The pin is checked before the hook's own snapshot flag, so this is the error that surfaces
    function test_ContextBumpMidLeg_DoesNotDisableThePin() public {
        bytes memory data = _data();
        _pre(address(strategy), data);
        vm.prank(address(0xBAD));
        ISuperHook(address(hook)).setExecutionContext(address(strategy));
        usdt.mint(address(strategy), FLOOR);
        vault.mint(attacker, 1);
        vm.prank(address(strategy));
        vm.expectRevert(SuperVaultSupplyPin.SUPERVAULT_SUPPLY_CHANGED_DURING_SWAP.selector);
        hook.postExecute(address(0), address(strategy), data);
    }

    /// @notice Plain accounts (the 4337 path) are not pinned: vault supply moves freely around their swaps
    function test_PlainAccounts_Unaffected() public {
        MockSuperVaultStrategy noVault = new MockSuperVaultStrategy(address(this)); // getVaultInfo reverts
        address[3] memory accounts = [address(this), makeAddr("eoa"), address(noVault)];
        bytes memory data = _data();
        for (uint256 a; a < accounts.length; ++a) {
            _pre(accounts[a], data);
            vault.mint(attacker, 1e18);
            usdt.mint(accounts[a], FLOOR);
            vm.prank(accounts[a]);
            hook.postExecute(address(0), accounts[a], data);
            assertEq(hook.getOutAmount(accounts[a]), FLOOR);
        }
    }

    /// @notice The fix does not touch what the Merkle leaf commits to: existing leaves stay valid for a redeploy
    ///         only in shape (the hook address in the leaf changes with the new deployment)
    function test_InspectUnchanged() public view {
        assertEq(ISuperHookInspector(address(hook)).inspect(_data()), abi.encodePacked(address(bStock), address(usdt)));
    }
}
