// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

// external
import { IERC20 } from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import { IERC4626 } from "@openzeppelin/contracts/interfaces/IERC4626.sol";
import { Test } from "forge-std/Test.sol";
import { console2 } from "forge-std/console2.sol";

// Superform
import { ApproveAndSwapBinanceHook } from "../../../src/hooks/swappers/binance/ApproveAndSwapBinanceHook.sol";
import { BinanceAPIParser } from "../../utils/parsers/BinanceAPIParser.sol";
import { MakerFillEvidence } from "./MakerFillEvidence.sol";

/// @dev The deployed SuperVaultStrategy (v2-periphery): hook execution and redeem fulfilment
interface IBscSuperVaultStrategy {
    struct ExecuteArgs {
        address[] hooks;
        bytes[] hookCalldata;
        uint256[] expectedAssetsOrSharesOut;
        bytes32[][] globalProofs;
        bytes32[][] strategyProofs;
    }

    error HOOK_VALIDATION_FAILED();
    error MANAGER_NOT_AUTHORIZED();
    error OPERATION_FAILED();
    error MINIMUM_OUTPUT_AMOUNT_ASSETS_NOT_MET();
    error INSUFFICIENT_LIQUIDITY();
    error BOUNDS_EXCEEDED(uint256 minAllowed, uint256 maxAllowed, uint256 actual);

    function executeHooks(ExecuteArgs calldata args) external payable;
    function fulfillRedeemRequests(address[] calldata controllers, uint256[] calldata totalAssetsOut) external;
    function setRedeemSlippage(uint16 slippageBps) external;
}

/// @dev The deployed SuperVaultAggregator on BSC: vault creation, root lifecycle and the PPS path
interface IBscSuperVaultAggregator {
    struct FeeConfig {
        uint256 performanceFeeBps;
        uint256 managementFeeBps;
        address recipient;
    }

    struct VaultCreationParams {
        address asset;
        string name;
        string symbol;
        address mainManager;
        address[] secondaryManagers;
        uint256 minUpdateInterval;
        uint256 maxStaleness;
        FeeConfig feeConfig;
    }

    struct ForwardPPSArgs {
        address[] strategies;
        uint256[] ppss;
        uint256[] timestamps;
        address updateAuthority;
    }

    function createVault(VaultCreationParams calldata params)
        external
        returns (address superVault, address strategy, address escrow);
    function proposeStrategyHooksRoot(address strategy, bytes32 newRoot) external;
    function executeStrategyHooksRootUpdate(address strategy) external;
    function getHooksRootUpdateTimelock() external view returns (uint256);
    function getStrategyHooksRoot(address strategy) external view returns (bytes32);
    function forwardPPS(ForwardPPSArgs calldata args) external;
    function getPPS(address strategy) external view returns (uint256);
    function getLastUpdateTimestamp(address strategy) external view returns (uint256);
    function depositUpkeep(address strategy, uint256 amount) external;
    function isStrategyPaused(address strategy) external view returns (bool);
    function pauseStrategy(address strategy) external;
    function unpauseStrategy(address strategy) external;
    function setStrategyHooksRootVetoStatus(address strategy, bool vetoed) external;
    function addSecondaryManager(address strategy, address manager) external;
    function removeSecondaryManager(address strategy, address manager) external;
    function getDeviationThreshold(address strategy) external view returns (uint256);
}

interface IBscSuperGovernor {
    function isHookRegistered(address hook) external view returns (bool);
    function registerHook(address hook) external;
    function hasRole(bytes32 role, address account) external view returns (bool);
    function getMinStaleness() external view returns (uint256);
    function getActivePPSOracle() external view returns (address);
    function getUpkeepCostPerSingleUpdate(address oracle) external view returns (uint256);
    function getAddress(bytes32 key) external view returns (address);
    function UPKEEP_TOKEN() external view returns (bytes32);
}

interface ISuperVaultRedeemRequest {
    function requestRedeem(uint256 shares, address controller, address owner) external returns (uint256);
}

/// @title BStocksSuperVaultHarness
/// @author Superform Labs
/// @notice What the live and the pinned bStocks suites share: a SuperVault created on a BSC fork through the
///         deployed SuperVaultAggregator, a Strategy root with a buy and a sell leaf per MAG7 bStock, an LP
///         deposit, and one swap through `executeHooks` given a quote. Where the quote comes from is the
///         suite's business: the live API, or a recorded fixture.
/// @dev THE HOOK UNDER TEST IS THIS REVISION'S. `setUp` deploys `ApproveAndSwapBinanceHook` from this repo's
///      source on the fork, with the prod constructor arguments, and every leaf and every batch uses that
///      instance. A change to the hook is therefore exercised here before it is deployed, and the suite cannot
///      pass against bytecode other than the commit it runs on. Whether the prod deployment IS this revision
///      is a separate, asserted fact: `test_Live_ProdHookIsTheRevisionUnderTest`.
///      FORK-ONLY (pranks): `registerHook` from the GOVERNOR_ROLE holder, the manager's strategy root after
///      the real timelock, the PPS oracle's `forwardPPS`, and `deal` for the LP's USDT, the manager's upkeep
///      token and prefunded positions.
///      OPT-IN: without its inputs every test skips. An acceptance run sets `BSTOCKS_LIVE_REQUIRED=true`, which
///      turns missing inputs into a failure, so a run of skips cannot read as a pass.
abstract contract BStocksSuperVaultHarness is Test, BinanceAPIParser, MakerFillEvidence {
    /*//////////////////////////////////////////////////////////////
                                ADDRESSES
    //////////////////////////////////////////////////////////////*/

    address internal constant SV_AGGREGATOR = 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698;
    address internal constant SV_GOVERNOR = 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4;
    address internal constant GOVERNOR_ROLE_HOLDER = 0x9e01f41da2212C1FBc32A041CfAEF72479FA48eC;

    /// @dev script/output/prod/56/BNB-latest.json. Compared with the revision under test, never executed
    address internal constant PROD_BINANCE_HOOK = 0x77591499Eb266d9142FcF33d9e1C2A880493327b;
    uint256 internal constant PROD_MAX_INPUT_AMOUNT = 10_000_000e18;
    address internal constant LIQUIDMESH_ROUTER = 0xB44446b0c8E56988c34f7Ff73Ae904982b5FdDA5;
    /// @dev Settles the market-maker legs of a route: the taker is LiquidMesh's own adapter and the maker signs
    ///      the order, so the Strategy signs nothing (traces 2026-12-21 and 2026-12-22, US market hours).
    ///      Storage layout: see `MakerFillEvidence`
    address internal constant MAKER_SETTLEMENT = 0x8a0366806eF817DB5fb7Ce78244b0Bbb9Ab93cE0;

    address internal constant USDT = 0x55d398326f99059fF775485246999027B3197955; // Binance-Peg, 18 dp

    /// @dev MAG7 bStocks (18 dp). Enumerated on-chain 2026-12-21 from the `BeaconUpgraded` logs of the bStock
    ///      beacon 0x156D6dce9a4f6139a3406F1f021F1A4880De93a3; symbols read from the tokens.
    address internal constant AAPLB = 0x431a3BEE82E2ca41e49895CbECE5bB0F76A89b7A;
    address internal constant MSFTB = 0x80106cb3EAD06659A5ad19DF39D9b4733863B9b0;
    address internal constant NVDAB = 0x02Fca66C1D1aFB4E2A7884261eB00F63598a7436;
    address internal constant GOOGLB = 0x3F53De71c126BdaBAe20f9cD64848d317f6C3238;
    address internal constant AMZNB = 0x1a4b499833A79A09ad7Cf1D42D7DacF71e92eb00;
    address internal constant METAB = 0x7425889FE94F9d693E8daefE88BCCed6AcFEf4c0;
    address internal constant TSLAB = 0x5b1910eAaD6450E50f816082Aa078C41F10C292f;
    /// @dev A bStock behind the same beacon that is NOT in the Strategy's root (unless a suite adds it as
    ///      `extraStock`)
    address internal constant AMDB = 0x75Fd4cF6f8392E41E70391D60c90C0D5211603a1;

    /// @dev AAPLB's pause manager and compliance contract, read from the token
    address internal constant AAPLB_PAUSE_MANAGER = 0x9fc74Be63f3589485B2423984a7a0557e0CF700a;
    address internal constant AAPLB_COMPLIANCE = 0x53dBa7AaBDe774787A1F57236B235567dA8e14F4;

    uint256 internal constant LP_DEPOSIT = 70_000e18;
    uint256 internal constant PER_STOCK = 10_000e18;
    /// @dev A route may leave a few wei of its input unspent: a maker order's taker amount is rounded, and the
    ///      router pulls only what the route uses (seen: up to 109 wei of 10,000 USDT, 2026-12-28). The hook's
    ///      approval is `inputAmount`, so MORE is never spent; this is how much LESS a single swap may spend
    uint256 internal constant INPUT_DUST = 1e9;

    /*//////////////////////////////////////////////////////////////
                                  STATE
    //////////////////////////////////////////////////////////////*/

    /// @dev The revision under test, deployed on the fork by `_deployHook`
    address internal hook;
    address internal superVault;
    address internal strategy;
    address internal manager = makeAddr("bStocksManager");
    address internal lp = makeAddr("bStocksLp");

    address[7] internal stocks = [AAPLB, MSFTB, NVDAB, GOOGLB, AMZNB, METAB, TSLAB];
    string[7] internal symbols = ["AAPLB", "MSFTB", "NVDAB", "GOOGLB", "AMZNB", "METAB", "TSLAB"];
    /// @dev Optional eighth bStock in the root: leaves 14 (buy) and 15 (sell). Set in a suite's constructor
    address internal extraStock;

    /// @dev leaf 2i = buy stocks[i] with USDT, leaf 2i+1 = sell stocks[i] for USDT
    bytes32[] internal leaves;
    bool internal live;
    /// @dev The block the fork was taken at and its timestamp, before any clock sync
    uint256 internal forkBlock;
    uint256 internal forkTimestamp;

    /*//////////////////////////////////////////////////////////////
                           WHAT A SUITE DECIDES
    //////////////////////////////////////////////////////////////*/

    /// @dev 0: fork the chain head (live quotes cannot be replayed on an old block). Otherwise a pinned block
    function _forkBlock() internal view virtual returns (uint256) {
        return 0;
    }

    /// @dev What the suite needs besides `BSC_RPC_URL`
    function _prerequisitesPresent() internal view virtual returns (bool);

    function setUp() public virtual {
        if (bytes(vm.envOr("BSC_RPC_URL", string(""))).length == 0 || !_prerequisitesPresent()) {
            if (vm.envOr("BSTOCKS_LIVE_REQUIRED", false)) {
                revert("BSTOCKS_LIVE_REQUIRED is set and BSC_RPC_URL or the Binance Web3 credentials are missing");
            }
            return;
        }
        _forkAndSetUp(_forkBlock());
        live = true;
    }

    /// @dev A new fork (the chain head when `pinned` is 0) with the suite's whole setup on it: this revision's
    ///      hook registered, a vault with its root, upkeep, the LP's deposit. `setUp` calls it once; a test
    ///      calls it again when it wants an ISOLATED fork, seconds old and untouched, instead of reusing one.
    ///      Earlier forks are left as they are. The test contract's storage (`hook`, `strategy`, `leaves`, ...)
    ///      is shared by all forks and now points at the new one
    function _forkAndSetUp(uint256 pinned) internal {
        string memory rpc = vm.envString("BSC_RPC_URL");
        if (pinned == 0) vm.createSelectFork(rpc);
        else vm.createSelectFork(rpc, pinned);
        forkBlock = block.number;
        forkTimestamp = block.timestamp;
        console2.log("fork block:", forkBlock, "timestamp:", forkTimestamp);

        delete leaves;
        _deployHook();
        _registerHook();
        _createVaultAndRoot();
        _fundUpkeep();

        deal(USDT, lp, LP_DEPOSIT);
        vm.startPrank(lp);
        IERC20(USDT).approve(superVault, LP_DEPOSIT);
        IERC4626(superVault).deposit(LP_DEPOSIT, lp);
        vm.stopPrank();
        assertEq(IERC20(USDT).balanceOf(strategy), LP_DEPOSIT, "the deposit sits in the Strategy");
    }

    function _requireLive() internal {
        if (!live) vm.skip(true, "opt-in suite: BSC_RPC_URL or the Binance Web3 credentials are not set");
    }

    /*//////////////////////////////////////////////////////////////
                           ONE QUOTE, EXECUTED
    //////////////////////////////////////////////////////////////*/

    /// @dev `q` through `executeHooks` as the manager: the API's own `minReceiveAmount` is the hook's
    ///      `outputMin` and the Strategy's expected output. A refused batch is RETURNED (`ok == false` with the
    ///      revert data), never swallowed: the caller decides what a refusal means. On success the spend (never
    ///      above `amountIn`, below it by `INPUT_DUST` at most), the minimum and the cleared allowance are
    ///      asserted.
    function _executeQuote(
        address from,
        address to,
        uint256 amountIn,
        uint256 leafIndex,
        BinanceSwapTx memory q
    )
        internal
        returns (bool ok, bytes memory reason, uint256 out)
    {
        assertEq(q.to, LIQUIDMESH_ROUTER, "API targets the pinned router");
        assertEq(q.value, 0, "token route carries no native value");
        assertGt(q.minReceiveAmount, 0, "API returns a minimum");

        uint256 fromBefore = IERC20(from).balanceOf(strategy);
        uint256 toBefore = IERC20(to).balanceOf(strategy);
        IBscSuperVaultStrategy.ExecuteArgs memory args =
            _args(_hookData(from, to, amountIn, q.minReceiveAmount, q.to, q.data), leafIndex, q.minReceiveAmount);

        vm.prank(manager);
        (ok, reason) = strategy.call(abi.encodeCall(IBscSuperVaultStrategy.executeHooks, (args)));
        if (!ok) return (false, reason, 0);

        out = IERC20(to).balanceOf(strategy) - toBefore;
        uint256 spent = fromBefore - IERC20(from).balanceOf(strategy);
        assertLe(spent, amountIn, "never spends more than inputAmount");
        assertGe(spent + INPUT_DUST, amountIn, "spends inputAmount, less route dust at most");
        assertGe(out, q.minReceiveAmount, "received >= the API minimum");
        assertEq(IERC20(from).allowance(strategy, LIQUIDMESH_ROUTER), 0, "allowance cleared");
    }

    function _word(bytes memory data, uint256 index) internal pure returns (uint256 w) {
        uint256 offset = 4 + 32 * index;
        require(data.length >= offset + 32, "calldata too short");
        assembly {
            w := mload(add(add(data, 0x20), offset))
        }
    }

    function _deposit(address who, uint256 amount) internal returns (uint256 shares) {
        deal(USDT, who, IERC20(USDT).balanceOf(who) + amount);
        vm.startPrank(who);
        IERC20(USDT).approve(superVault, amount);
        shares = IERC4626(superVault).deposit(amount, who);
        vm.stopPrank();
    }

    /// @dev The Strategy holds `expected` of `token`, or more by route dust at most (unspent input stays in the
    ///      Strategy: see `INPUT_DUST`; the allowance covers a batch of up to eight swaps)
    function _assertHeld(address token, uint256 expected, string memory what) internal view {
        uint256 balance = IERC20(token).balanceOf(strategy);
        assertGe(balance, expected, what);
        assertLe(balance - expected, 8 * INPUT_DUST, what);
    }

    function _tryExec(IBscSuperVaultStrategy.ExecuteArgs memory args) internal returns (bool ok, bytes4 sel) {
        bytes memory reason;
        (ok, reason) = _tryExecRaw(args);
        if (!ok && reason.length >= 4) sel = bytes4(reason);
    }

    function _tryExecRaw(IBscSuperVaultStrategy.ExecuteArgs memory args)
        internal
        returns (bool ok, bytes memory reason)
    {
        vm.prank(manager);
        (ok, reason) = strategy.call(abi.encodeCall(IBscSuperVaultStrategy.executeHooks, (args)));
    }

    /// @dev The batch must fail and leave every balance and the router allowance exactly as they were
    function _expectRefused(IBscSuperVaultStrategy.ExecuteArgs memory args) internal returns (bytes4 sel) {
        uint256 usdtBefore = IERC20(USDT).balanceOf(strategy);
        uint256[7] memory before_;
        for (uint256 i; i < 7; ++i) {
            before_[i] = IERC20(stocks[i]).balanceOf(strategy);
        }
        bool ok;
        (ok, sel) = _tryExec(args);
        assertFalse(ok, "the batch must be refused");
        assertEq(IERC20(USDT).balanceOf(strategy), usdtBefore, "USDT untouched");
        assertEq(IERC20(USDT).allowance(strategy, LIQUIDMESH_ROUTER), 0, "no USDT allowance left");
        for (uint256 i; i < 7; ++i) {
            assertEq(IERC20(stocks[i]).balanceOf(strategy), before_[i], "bStock untouched");
            assertEq(IERC20(stocks[i]).allowance(strategy, LIQUIDMESH_ROUTER), 0, "no bStock allowance left");
        }
    }

    /// @dev forwardPPS without asserting the mark was stored (it may pause instead)
    function _forwardPpsRaw(uint256 pps) internal {
        IBscSuperVaultAggregator agg = IBscSuperVaultAggregator(SV_AGGREGATOR);
        if (agg.getLastUpdateTimestamp(strategy) >= block.timestamp) vm.warp(block.timestamp + 1);
        address ppsOracle = IBscSuperGovernor(SV_GOVERNOR).getActivePPSOracle();
        IBscSuperVaultAggregator.ForwardPPSArgs memory a = IBscSuperVaultAggregator.ForwardPPSArgs({
            strategies: _one(strategy),
            ppss: _oneUint(pps),
            timestamps: _oneUint(block.timestamp),
            updateAuthority: ppsOracle
        });
        vm.prank(ppsOracle);
        agg.forwardPPS(a);
    }

    /// @dev `SwapCalldataLayout`: 52-byte header, layer 1, then
    ///      `abi.encode(router, txData)`. Mirrors `InternalHelpers._createBinanceSwapHookData`.
    function _hookData(
        address from,
        address to,
        uint256 amountIn,
        uint256 minOut,
        address router,
        bytes memory txData
    )
        internal
        pure
        returns (bytes memory)
    {
        bytes memory payload = abi.encode(router, txData);
        return abi.encodePacked(
            bytes32(0), bytes20(0), from, to, amountIn, uint256(0), minOut, false, payload.length, payload
        );
    }

    /*//////////////////////////////////////////////////////////////
                                  SETUP
    //////////////////////////////////////////////////////////////*/

    /// @dev Deploys the revision under test and records whether the prod deployment is byte-identical to it
    function _deployHook() internal {
        hook = address(new ApproveAndSwapBinanceHook(LIQUIDMESH_ROUTER, PROD_MAX_INPUT_AMOUNT));
        console2.log("hook under test (this revision):", hook);
        console2.log("prod hook bytecode == this revision:", keccak256(PROD_BINANCE_HOOK.code) == keccak256(hook.code));
    }

    /// @dev A governance transaction on prod; the fork replays it for the revision under test
    function _registerHook() internal {
        IBscSuperGovernor gov = IBscSuperGovernor(SV_GOVERNOR);
        if (gov.isHookRegistered(hook)) return;
        assertTrue(gov.hasRole(keccak256("GOVERNOR_ROLE"), GOVERNOR_ROLE_HOLDER), "role holder drift");
        vm.prank(GOVERNOR_ROLE_HOLDER);
        gov.registerHook(hook);
    }

    function _createVaultAndRoot() internal {
        IBscSuperVaultAggregator agg = IBscSuperVaultAggregator(SV_AGGREGATOR);
        (superVault, strategy,) = agg.createVault(
            IBscSuperVaultAggregator.VaultCreationParams({
                asset: USDT,
                name: "SuperMAG7 Fork",
                symbol: "svMAG7",
                mainManager: manager,
                secondaryManagers: new address[](0),
                minUpdateInterval: 0,
                maxStaleness: IBscSuperGovernor(SV_GOVERNOR).getMinStaleness() * 1000,
                feeConfig: IBscSuperVaultAggregator.FeeConfig({
                    performanceFeeBps: 0, managementFeeBps: 0, recipient: makeAddr("mag7Fees")
                })
            })
        );

        // == ApproveAndSwapBinanceHook.inspect: abi.encodePacked(inputToken, outputToken)
        for (uint256 i; i < 7; ++i) {
            leaves.push(_leaf(hook, abi.encodePacked(USDT, stocks[i])));
            leaves.push(_leaf(hook, abi.encodePacked(stocks[i], USDT)));
        }
        if (extraStock != address(0)) {
            leaves.push(_leaf(hook, abi.encodePacked(USDT, extraStock)));
            leaves.push(_leaf(hook, abi.encodePacked(extraStock, USDT)));
        }

        bytes32 root = _root(leaves);
        uint256 t0 = block.timestamp;
        vm.prank(manager);
        agg.proposeStrategyHooksRoot(strategy, root);
        vm.warp(t0 + agg.getHooksRootUpdateTimelock() + 1);
        agg.executeStrategyHooksRootUpdate(strategy);
        assertEq(agg.getStrategyHooksRoot(strategy), root, "root installed");
        // Back to the chain's real time: live quotes carry real-time deadlines
        vm.warp(t0);
    }

    /// @dev PPS updates cost upkeep on BSC; an unfunded Strategy is paused by its first update
    function _fundUpkeep() internal {
        IBscSuperGovernor gov = IBscSuperGovernor(SV_GOVERNOR);
        address upkeepToken = gov.getAddress(gov.UPKEEP_TOKEN());
        uint256 amount = 100 * gov.getUpkeepCostPerSingleUpdate(gov.getActivePPSOracle());
        if (amount == 0) return;
        deal(upkeepToken, manager, amount);
        vm.startPrank(manager);
        IERC20(upkeepToken).approve(SV_AGGREGATOR, amount);
        IBscSuperVaultAggregator(SV_AGGREGATOR).depositUpkeep(strategy, amount);
        vm.stopPrank();
    }

    /// @dev Replays the validator network's PPS update from the live PPS oracle address
    function _forwardPps(uint256 pps) internal {
        IBscSuperVaultAggregator agg = IBscSuperVaultAggregator(SV_AGGREGATOR);
        if (agg.getLastUpdateTimestamp(strategy) >= block.timestamp) vm.warp(block.timestamp + 1);
        address ppsOracle = IBscSuperGovernor(SV_GOVERNOR).getActivePPSOracle();
        IBscSuperVaultAggregator.ForwardPPSArgs memory a = IBscSuperVaultAggregator.ForwardPPSArgs({
            strategies: _one(strategy),
            ppss: _oneUint(pps),
            timestamps: _oneUint(block.timestamp),
            updateAuthority: ppsOracle
        });
        vm.prank(ppsOracle);
        agg.forwardPPS(a);
        assertEq(agg.getPPS(strategy), pps, "PPS stored");
    }

    function _args(
        bytes memory data,
        uint256 leafIndex,
        uint256 minOut
    )
        internal
        view
        returns (IBscSuperVaultStrategy.ExecuteArgs memory a)
    {
        a.hooks = _one(hook);
        a.hookCalldata = new bytes[](1);
        a.hookCalldata[0] = data;
        a.expectedAssetsOrSharesOut = _oneUint(minOut);
        a.globalProofs = new bytes32[][](1);
        a.strategyProofs = new bytes32[][](1);
        a.strategyProofs[0] = _proof(leafIndex);
    }

    function _one(address a) internal pure returns (address[] memory r) {
        r = new address[](1);
        r[0] = a;
    }

    function _oneUint(uint256 a) internal pure returns (uint256[] memory r) {
        r = new uint256[](1);
        r[0] = a;
    }

    /*//////////////////////////////////////////////////////////////
                                 MERKLE
    //////////////////////////////////////////////////////////////*/

    /// @dev == SuperVaultAggregator._createLeaf
    function _leaf(address hook_, bytes memory args) internal pure returns (bytes32) {
        return keccak256(bytes.concat(keccak256(abi.encode(hook_, args))));
    }

    function _root(bytes32[] memory layer) internal pure returns (bytes32) {
        while (layer.length > 1) {
            layer = _next(layer);
        }
        return layer[0];
    }

    function _next(bytes32[] memory layer) internal pure returns (bytes32[] memory n) {
        n = new bytes32[]((layer.length + 1) / 2);
        for (uint256 i; i < n.length; ++i) {
            uint256 l = 2 * i;
            if (l + 1 < layer.length) {
                (bytes32 a, bytes32 b) = layer[l] < layer[l + 1] ? (layer[l], layer[l + 1]) : (layer[l + 1], layer[l]);
                n[i] = keccak256(abi.encodePacked(a, b));
            } else {
                n[i] = layer[l];
            }
        }
    }

    function _proof(uint256 index) internal view returns (bytes32[] memory proof) {
        bytes32[] memory layer = leaves;
        bytes32[] memory buf = new bytes32[](16);
        uint256 k;
        while (layer.length > 1) {
            uint256 sibling = index ^ 1;
            if (sibling < layer.length) buf[k++] = layer[sibling];
            layer = _next(layer);
            index /= 2;
        }
        proof = new bytes32[](k);
        for (uint256 i; i < k; ++i) {
            proof[i] = buf[i];
        }
    }
}

/// @title BStocksSuperVaultCycle
/// @author Superform Labs
/// @notice The whole life of a position, written once: the LP's USDT buys all seven bStocks, every one is sold
///         back, the PPS oracle marks the vault at what is left, and the LP redeems it. The live suite runs it
///         against live quotes; the pinned suite replays a recorded run of the same body.
abstract contract BStocksSuperVaultCycle is BStocksSuperVaultHarness {
    /// @dev One swap of `amountIn` through `executeHooks` with the leaf at `leafIndex`; returns what arrived
    function _swap(address from, address to, uint256 amountIn, uint256 leafIndex) internal virtual returns (uint256);

    function _fullCycle() internal {
        uint256[7] memory held;
        for (uint256 i; i < 7; ++i) {
            held[i] = _swap(USDT, stocks[i], PER_STOCK, 2 * i);
            console2.log(symbols[i], "bought (1e18):", held[i]);
            assertEq(IERC20(stocks[i]).balanceOf(strategy), held[i], "bStock is held by the Strategy");
        }
        _assertHeld(USDT, LP_DEPOSIT - 7 * PER_STOCK, "the header amounts spent, less route dust at most");
        uint256 usdtAfterBuys = IERC20(USDT).balanceOf(strategy);

        uint256 back;
        for (uint256 i; i < 7; ++i) {
            uint256 out = _swap(stocks[i], USDT, held[i], 2 * i + 1);
            console2.log(symbols[i], "sold for USDT:", out);
            _assertHeld(stocks[i], 0, "position closed");
            // A round trip pays the pool fees and spread twice; 3% is far outside anything observed
            assertGt(out, PER_STOCK * 97 / 100, "round trip loses less than 3%");
            back += out;
        }
        uint256 usdtLeft = IERC20(USDT).balanceOf(strategy);
        assertEq(usdtLeft, usdtAfterBuys + back, "all proceeds are in the Strategy");
        // NOT a cost estimate: each sell here hits the pools its own buy just pushed up, so it recovers its own
        // impact. Against untouched pools a 10k round trip costs up to ~3.6% (static quotes, 2026-12-21).
        console2.log("same-block round-trip cost on 70k USDT (bps):", (LP_DEPOSIT - usdtLeft) * 10_000 / LP_DEPOSIT);

        // The validator network marks the vault at its real NAV, then the LP leaves
        uint256 shares = IERC20(superVault).balanceOf(lp);
        uint256 pps = usdtLeft * 1e18 / IERC20(superVault).totalSupply();
        _forwardPps(pps);
        assertFalse(IBscSuperVaultAggregator(SV_AGGREGATOR).isStrategyPaused(strategy), "mark accepted, not paused");

        vm.prank(lp);
        ISuperVaultRedeemRequest(superVault).requestRedeem(shares, lp, lp);
        // The Strategy bounds the fulfilment by shares x PPS; the PPS rounds down, so that is dust below usdtLeft
        uint256 owed = shares * pps / 1e18;
        vm.prank(manager);
        IBscSuperVaultStrategy(strategy).fulfillRedeemRequests(_one(lp), _oneUint(owed));

        uint256 claimable = IERC4626(superVault).maxWithdraw(lp);
        vm.prank(lp);
        IERC4626(superVault).withdraw(claimable, lp, lp);
        assertEq(IERC20(USDT).balanceOf(lp), claimable, "LP holds the proceeds");
        assertApproxEqAbs(claimable, usdtLeft, 1e12, "LP receives the vault's whole NAV, less rounding dust");
        assertEq(IERC20(superVault).balanceOf(lp), 0, "no shares left");
    }
}
