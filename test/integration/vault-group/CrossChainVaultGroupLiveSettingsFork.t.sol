// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import { IERC20 } from "@openzeppelin/contracts/interfaces/IERC20.sol";
import { IERC4626 } from "@openzeppelin/contracts/interfaces/IERC4626.sol";
import { StdStorage, stdStorage } from "forge-std/StdStorage.sol";
import { Vm } from "forge-std/Vm.sol";
import { console2 } from "forge-std/console2.sol";

import {
    CrossChainVaultGroupBase,
    IGroupAggregator,
    IGroupGovernor,
    IGroupPpsOracle,
    IGroupStrategy,
    IGroupVault
} from "./CrossChainVaultGroupFork.t.sol";
import { ICCIPRouterRamps } from "../ccip/CCIPPigeonRelay.sol";

/// @title CrossChainVaultGroupLiveSettingsFork
/// @notice The two-chain GHO group, with both vaults created with the settings of the SuperVaults that are live on
///         Ethereum and Base today. The settings are read from the two live Flagship USDC SuperVaults on the forks,
///         not typed in: performance fee and its recipient, management fee, minimum interval between PPS updates,
///         maximum staleness, deviation threshold, PPS expiry, main manager and secondary managers. sGHO is
///         registered as a yield source with the oracle the live Ethereum vault uses for its ERC-4626 sources
/// @dev What these settings mean for a group, one test each: rounds are at most hourly; a performance fee must be
///      skimmed on both members in the same round; a member that falls more than the deviation threshold behind is
///      paused by its catch-up round; a member that misses rounds trades at the old price until the expiry.
///      Still simulated, as in the base: the validator key, CCIP delivery, the in-flight ledger and the CCIP hook
///      registration. Yield is real sGHO accrual in the full cycle; the other tests use a labelled `deal`
contract CrossChainVaultGroupLiveSettingsFork is CrossChainVaultGroupBase {
    using stdStorage for StdStorage;

    /// @dev Strategies of the live Flagship USDC SuperVaults (superUSDC)
    address internal constant LIVE_STRATEGY_ETH = 0x41A9Eb398518D2487301c61D2b33E4e966A9F1DD;
    address internal constant LIVE_STRATEGY_BASE = 0x5bE8c059A8E101d24B107aFb5A013feF505280b9;

    uint256 internal constant BPS = 10_000;
    uint8 internal constant PERFORMANCE_FEE_SHARE = 1;

    struct Settings {
        uint256 performanceFeeBps;
        uint256 managementFeeBps;
        address feeRecipient;
        uint256 minUpdateInterval;
        uint256 maxStaleness;
        uint256 deviationThreshold;
        uint256 ppsExpiration;
        address mainManager;
        address[] secondaryManagers;
    }

    Settings internal live;
    /// @dev The oracle the live Ethereum vault uses for its first (ERC-4626) yield source
    address internal liveYieldSourceOracle;

    /*//////////////////////////////////////////////////////////////
                                 SETUP
    //////////////////////////////////////////////////////////////*/
    function _configure() internal override {
        _select(eth);
        Settings memory onEth = _read(LIVE_STRATEGY_ETH);
        liveYieldSourceOracle =
            IGroupStrategy(LIVE_STRATEGY_ETH).getYieldSource(IGroupStrategy(LIVE_STRATEGY_ETH).getYieldSources()[0]);
        _select(base);
        Settings memory onBase = _read(LIVE_STRATEGY_BASE);
        assertEq(keccak256(abi.encode(onEth)), keccak256(abi.encode(onBase)), "the two live vaults are set up alike");

        live = onEth;
        manager = live.mainManager;
        // Hooks and fulfilment are run by a secondary manager
        operator = live.secondaryManagers[0];
    }

    function _creationParams(Member storage m)
        internal
        view
        override
        returns (IGroupAggregator.VaultCreationParams memory)
    {
        return IGroupAggregator.VaultCreationParams({
            asset: m.asset,
            name: string.concat("Group GHO Vault ", m.name),
            symbol: "svGHO",
            mainManager: live.mainManager,
            secondaryManagers: live.secondaryManagers,
            minUpdateInterval: live.minUpdateInterval,
            maxStaleness: live.maxStaleness,
            feeConfig: IGroupAggregator.FeeConfig({
                performanceFeeBps: live.performanceFeeBps,
                managementFeeBps: live.managementFeeBps,
                recipient: live.feeRecipient
            })
        });
    }

    function _afterCreate(Member storage m) internal override {
        // The deviation threshold is not a creation parameter; the main manager sets it afterwards
        IGroupAggregator agg = IGroupAggregator(SV_AGGREGATOR);
        if (agg.getDeviationThreshold(m.strategy) != live.deviationThreshold) {
            vm.prank(manager);
            agg.updateDeviationThreshold(m.strategy, live.deviationThreshold);
        }
        if (m.fork == eth.fork) {
            vm.prank(manager);
            IGroupStrategy(m.strategy).manageYieldSource(SGHO, liveYieldSourceOracle, 0);
        }
        // A vault's PPS clock starts at creation, so its first round is one minimum interval later
        lastRoundTs = clock;
    }

    function _read(address strategy) internal view returns (Settings memory s) {
        IGroupAggregator agg = IGroupAggregator(SV_AGGREGATOR);
        IGroupAggregator.FeeConfig memory fees = IGroupStrategy(strategy).getConfigInfo();
        s.performanceFeeBps = fees.performanceFeeBps;
        s.managementFeeBps = fees.managementFeeBps;
        s.feeRecipient = fees.recipient;
        s.minUpdateInterval = agg.getMinUpdateInterval(strategy);
        s.maxStaleness = agg.getMaxStaleness(strategy);
        s.deviationThreshold = agg.getDeviationThreshold(strategy);
        s.ppsExpiration = IGroupStrategy(strategy).ppsExpiration();
        s.mainManager = agg.getMainManager(strategy);
        s.secondaryManagers = agg.getSecondaryManagers(strategy);
    }

    /*//////////////////////////////////////////////////////////////
                                 TESTS
    //////////////////////////////////////////////////////////////*/

    /// @notice Both group vaults carry exactly the settings of the live vaults
    function test_LiveSettings_GroupVaultsMatchTheLiveVaults() public {
        // Guards against the live vaults being reconfigured to something these tests do not cover
        assertGt(live.performanceFeeBps, 0, "live vaults charge a performance fee");
        assertEq(live.managementFeeBps, 0, "live vaults charge no management fee");
        assertGt(live.minUpdateInterval, 0, "live vaults rate-limit PPS updates");
        assertLt(live.deviationThreshold, 1e18, "live vaults bound the PPS move per update");
        assertGt(live.secondaryManagers.length, 0, "live vaults have secondary managers");

        _select(eth);
        Settings memory onEth = _read(eth.strategy);
        assertEq(keccak256(abi.encode(onEth)), keccak256(abi.encode(live)), "Ethereum member = live settings");
        assertEq(IGroupStrategy(eth.strategy).getYieldSource(SGHO), liveYieldSourceOracle, "sGHO oracle");
        _select(base);
        assertEq(
            keccak256(abi.encode(_read(base.strategy))), keccak256(abi.encode(live)), "Base member = live settings"
        );

        console2.log("performance fee bps / management fee bps:", live.performanceFeeBps, live.managementFeeBps);
        console2.log("min update interval / max staleness (s):", live.minUpdateInterval, live.maxStaleness);
        console2.log("deviation threshold (1e18) / PPS expiry (s):", live.deviationThreshold, live.ppsExpiration);
        console2.log("secondary managers:", live.secondaryManagers.length);
    }

    /// @notice The whole life of the group under live settings: hourly rounds, a bridge with a round posted while
    ///         GHO is in flight, real sGHO yield, the performance fee skimmed on both members in the same round,
    ///         and a Base redemption paid after a return bridge
    function test_LiveSettings_FullCycle_HourlyRounds_FeeSkimmedOnBothMembers() public {
        _round();
        assertEq(_deposit(eth, alice, 10_000 * UNIT), 10_000 * UNIT, "alice 1:1, no entry fee");
        assertEq(_deposit(base, bob, 5000 * UNIT), 5000 * UNIT, "bob 1:1, no entry fee");

        // 4,000 GHO Base -> Ethereum; the next hourly round lands while it is in flight
        Vm.Log[] memory toEth = _send(base, eth, 4000 * UNIT);
        assertEq(_round(), UNIT, "in-flight GHO counted once");
        _deliver(base, eth, toEth, 4000 * UNIT);

        // 12,000 GHO into sGHO, 2,000 stay idle on Ethereum and 1,000 on Base (the fee is paid from idle GHO)
        _deployToSgho(12_000 * UNIT);
        _tick(12 hours);
        uint256 grossPps = _round();
        assertGt(grossPps, UNIT, "sGHO yield lifted the group PPS");
        _log("after 12h in sGHO, before the fee");

        // The fee is taken per member, on that member's shares, from that member's idle GHO
        GroupState memory g = _state();
        uint256 feeEth = _skim(eth);
        uint256 feeBase = _skim(base);
        uint256 groupProfit = (grossPps - UNIT) * (g.supplyEth + g.supplyBase) / UNIT;
        assertApproxEqAbs(feeEth + feeBase, groupProfit * live.performanceFeeBps / BPS, 2, "fee on the group profit");
        assertApproxEqAbs(feeEth * g.supplyBase, feeBase * g.supplyEth, g.supplyEth, "split by local supply");

        // Each skim wrote its own member's PPS down. Skimmed in the same round, they land on the same number,
        // which is also what the group NAV now gives
        uint256 netPps = _storedPps(eth);
        assertApproxEqAbs(_storedPps(base), netPps, 1, "both members at the same net PPS");
        assertApproxEqAbs(_pps(_state()), netPps, 1, "net PPS = group NAV after fees / group supply");
        assertLt(netPps, grossPps, "fee came out of the PPS");
        _log("after the fee on both members");

        // Base redemption of 2,000 shares against 1,000 idle GHO: Ethereum sends GHO back first
        _requestRedeem(base, bob, 2000 * UNIT);
        _withdrawFromSgho(1500 * UNIT);
        Vm.Log[] memory toBase = _send(eth, base, 1500 * UNIT);
        _deliver(eth, base, toBase, 1500 * UNIT);
        uint256 pps = _round();
        assertGe(pps, netPps, "next round starts from the net PPS");

        // 2,000 shares at the stored PPS
        uint256 owed = 2000 * pps;
        _fulfil(base, bob, owed);
        assertEq(_claim(base, bob, owed), owed, "bob paid on Base at the group PPS");
        _expectClaimRevert(base, bob);
        assertApproxEqAbs(_pps(_state()), pps, 1, "redemption left the group PPS unchanged");
        _log("after the Base redemption");
    }

    /// @notice A round relayed inside the minimum interval is dropped on both members without a revert. The group
    ///         cannot reprice more often than the interval, whatever happened to its assets in between
    function test_LiveSettings_RoundInsideTheMinimumInterval_IsDroppedOnBothMembers() public {
        _seed();
        uint256 seededAt = lastRoundTs;

        // Labelled `deal`: +1% on the group NAV, 30 minutes after the last round
        _addYield(150 * UNIT);
        _tick(live.minUpdateInterval / 2);
        uint256 pps = _pps(_state());
        assertEq(pps, 1.01e18, "group PPS moved");

        _relayRound(eth, pps, clock);
        _relayRound(base, pps, clock);
        _assertRound(eth, UNIT, seededAt, false);
        _assertRound(base, UNIT, seededAt, false);
        assertEq(_previewDeposit(eth, 101 * UNIT), 101 * UNIT, "Ethereum still mints at the old PPS");
        assertEq(_previewDeposit(base, 101 * UNIT), 101 * UNIT, "Base still mints at the old PPS");

        // Once the interval has passed since the last stored round, the same PPS is accepted
        assertEq(_round(), pps, "accepted at the interval");
        assertEq(_previewDeposit(base, 101 * UNIT), 100 * UNIT, "Base mints at the new PPS");
    }

    /// @notice A fee skim writes down the PPS of the member it runs on and restarts that member's update clock.
    ///         Skimmed on one member only, the two prices differ, the next scheduled round is dropped on that
    ///         member, and after they meet again the skimmed member shows a profit it never made
    function test_LiveSettings_SkimOnOneMemberOnly_SplitsThePrice() public {
        _seed();
        // Labelled `deal`: +3% on the group NAV (450 GHO on 15,000)
        _addYield(450 * UNIT);
        assertEq(_round(), 1.03e18, "both members at 1.03");
        uint256 roundAt = lastRoundTs;

        // 45 minutes later the fee is skimmed on Ethereum only: 10% of 300 GHO profit on 10,000 shares
        _tick(45 minutes);
        _select(eth);
        vm.prank(operator);
        IGroupStrategy(eth.strategy).skimPerformanceFee();
        uint256 skimAt = clock;
        assertEq(_storedPps(eth), 1.027e18, "Ethereum written down by the fee");
        assertEq(_storedPps(base), 1.03e18, "Base untouched");
        assertGt(
            _previewDeposit(eth, 1000 * UNIT), _previewDeposit(base, 1000 * UNIT), "same GHO, more shares on Ethereum"
        );

        // The scheduled round, one interval after the last one: Base takes it, Ethereum drops it because its clock
        // restarted at the skim
        _tick(roundAt + live.minUpdateInterval - clock);
        uint256 pps = _pps(_state());
        assertEq(pps, 1.028e18, "group PPS: 30 GHO of fee over 15,000 shares");
        _relayRound(eth, pps, clock);
        _relayRound(base, pps, clock);
        _assertRound(eth, 1.027e18, skimAt, false);
        _assertRound(base, pps, clock, false);

        // They only meet again one interval after that
        lastRoundTs = clock;
        assertEq(_round(), pps, "both members at the group PPS again");
        assertEq(lastRoundTs - skimAt, 75 minutes, "prices differed for 75 minutes");

        // Ethereum's high-water mark is its own post-skim PPS, below the group PPS: it shows profit with no new
        // yield. Base, never skimmed, still owes its fee from 1.00
        _select(eth);
        assertEq(IGroupStrategy(eth.strategy).vaultHwmPps(), 1.027e18, "Ethereum high-water mark");
        assertEq(IGroupStrategy(eth.strategy).vaultUnrealizedProfit(), 10 * UNIT, "phantom profit on Ethereum");
        _select(base);
        assertEq(IGroupStrategy(base.strategy).vaultUnrealizedProfit(), 140 * UNIT, "Base profit, 150 before");
    }

    /// @notice The deviation check compares a round with the PPS the member has stored. A member that missed
    ///         rounds while the group moved more than the threshold is paused by its catch-up round, while the other
    ///         member carries on. A manager unpauses it and the next round brings it back
    function test_LiveSettings_LaggingMemberBeyondTheThreshold_PausedByCatchUp_ThenRecovers() public {
        _seed();
        uint256 seededAt = lastRoundTs;

        // Labelled `deal`s: two steps of 3% of the starting NAV. Ethereum gets both rounds, Base gets neither
        _addYield(450 * UNIT);
        _tick(live.minUpdateInterval);
        _postRoundOn(eth, 1.03e18, clock);
        _addYield(450 * UNIT);
        _tick(live.minUpdateInterval);
        uint256 pps = _pps(_state());
        assertEq(pps, 1.06e18, "group PPS");
        assertGt((pps - UNIT) * 1e18 / UNIT, live.deviationThreshold, "further from Base's PPS than the threshold");

        // The same round on both: a small step for Ethereum, too large a step for Base
        _postRoundOn(eth, pps, clock);
        _relayRound(base, pps, clock);
        _assertRound(base, UNIT, seededAt, true);
        assertTrue(IGroupAggregator(SV_AGGREGATOR).isPPSStale(base.strategy), "Base PPS marked stale");

        _expectDepositRevert(base, carol, 100 * UNIT, IGroupStrategy.STRATEGY_PAUSED.selector);
        assertEq(_deposit(eth, dave, 106 * UNIT), 100 * UNIT, "Ethereum carries on at the group PPS");

        // Unpausing is not enough: the PPS stays stale until a round signed after the unpause is stored
        _select(base);
        vm.prank(operator);
        IGroupAggregator(SV_AGGREGATOR).unpauseStrategy(base.strategy);
        _expectDepositRevert(base, carol, 100 * UNIT, IGroupStrategy.STALE_PPS.selector);

        assertEq(_round(), pps, "next round stored on both; no deviation check on a stale PPS");
        assertEq(_deposit(base, carol, 106 * UNIT), 100 * UNIT, "Base back at the group PPS");
    }

    /// @notice With the live 1-day expiry, a member that misses rounds keeps trading at its old PPS for up to a
    ///         day and then stops. A round older than the maximum staleness cannot bring it back; a fresh one does
    function test_LiveSettings_MissedRounds_OldPriceForADay_ThenHalt() public {
        _seed();
        uint256 seededAt = lastRoundTs;

        // Labelled `deal`: +3%. The round reaches Ethereum only
        _addYield(450 * UNIT);
        _tick(live.minUpdateInterval);
        uint256 missedTs = clock;
        _postRoundOn(eth, 1.03e18, missedTs);

        // Base still mints at 1.00: 103 GHO buys 103 shares there and 100 on Ethereum
        _tick(1 hours);
        assertEq(_deposit(eth, carol, 103 * UNIT), 100 * UNIT, "Ethereum at 1.03");
        assertEq(_deposit(base, dave, 103 * UNIT), 103 * UNIT, "Base at the old 1.00");

        // Past the expiry of Base's last round, Base stops; Ethereum's round is an hour younger
        _tick(seededAt + live.ppsExpiration + 1 - clock);
        _expectDepositRevert(base, erin, 100 * UNIT, IGroupStrategy.PPS_EXPIRED.selector);
        assertEq(_deposit(eth, erin, 103 * UNIT), 100 * UNIT, "Ethereum still open");

        // The missed round, relayed once it is older than the maximum staleness, is dropped
        _tick(missedTs + live.maxStaleness + 1 - clock);
        _relayRound(base, 1.03e18, missedTs);
        _assertRound(base, UNIT, seededAt, false);
        _expectDepositRevert(base, erin, 100 * UNIT, IGroupStrategy.PPS_EXPIRED.selector);
        // By now Ethereum's round has expired too: the whole group waits for a fresh round
        _expectDepositRevert(eth, frank, 100 * UNIT, IGroupStrategy.PPS_EXPIRED.selector);

        uint256 pps = _round();
        assertEq(_previewDeposit(base, pps), UNIT, "Base open again at the group PPS");
        assertEq(_previewDeposit(eth, pps), UNIT, "Ethereum open again at the group PPS");
    }

    /*//////////////////////////////////////////////////////////////
                               EDGE CASES
    //////////////////////////////////////////////////////////////*/

    /// @notice A loss between a redeem request and its fulfilment, larger than the 0.5% the request tolerates by
    ///         default, leaves no amount the manager is allowed to pay. The LP either accepts a wider loss or cancels
    function test_LiveSettings_Edge_LossAfterRedeemRequest_BeyondTheSlippageFloor() public {
        _seed();
        _deposit(base, carol, 1000 * UNIT);
        _requestRedeem(base, bob, 1000 * UNIT);
        _requestRedeem(base, carol, 1000 * UNIT);

        // Labelled `deal`: the group loses 2% (320 GHO on 16,000). Inside the threshold, so both members take it
        _removeAssets(320 * UNIT);
        assertEq(_round(), 0.98e18, "loss shared by both members");

        // 1,000 shares are worth 980 GHO now; the request was made at 1.00 and tolerates 995
        _select(base);
        vm.prank(operator);
        vm.expectRevert(
            abi.encodeWithSelector(IGroupStrategy.BOUNDS_EXCEEDED.selector, 995 * UNIT, 980 * UNIT, 980 * UNIT)
        );
        IGroupStrategy(base.strategy).fulfillRedeemRequests(_one(bob), _oneUint(980 * UNIT));

        // bob accepts up to 3% and is paid at the group PPS
        vm.prank(bob);
        IGroupStrategy(base.strategy).setRedeemSlippage(300);
        _fulfil(base, bob, 980 * UNIT);
        assertEq(_claim(base, bob, 980 * UNIT), 980 * UNIT, "bob paid at 0.98");

        // carol cancels and gets her shares back
        _cancelAndReclaim(base, carol, 1000 * UNIT);
        assertApproxEqAbs(_pps(_state()), 0.98e18, 1, "group PPS unchanged by either exit");
    }

    /// @notice The fee is charged above each member's high-water mark only. After a loss, no fee is taken on either
    ///         member until the group PPS is back above the mark both members share
    function test_LiveSettings_Edge_NoFeeBelowTheHighWaterMark() public {
        _seed();
        // Labelled `deal`s throughout. +3%, fee skimmed on both: PPS and high-water mark at 1.027
        _addYield(450 * UNIT);
        assertEq(_round(), 1.03e18, "gross PPS");
        assertEq(_skim(eth), 30 * UNIT, "Ethereum fee");
        assertEq(_skim(base), 15 * UNIT, "Base fee");
        assertEq(_storedPps(eth), 1.027e18, "net PPS");

        // Loss down to 1.01: nothing to skim
        _removeAssets(255 * UNIT);
        assertEq(_round(), 1.01e18, "after the loss");
        _skimTakesNothing(eth);
        _skimTakesNothing(base);

        // Partial recovery to 1.02, still under the mark: nothing to skim
        _addYield(150 * UNIT);
        assertEq(_round(), 1.02e18, "partial recovery");
        _skimTakesNothing(eth);
        _skimTakesNothing(base);

        // Back to 1.03: the fee is 10% of the 0.003 above the mark, on each member's shares
        _addYield(150 * UNIT);
        assertEq(_round(), 1.03e18, "above the mark again");
        assertEq(_skim(eth), 3 * UNIT, "Ethereum fee on the new profit only");
        assertEq(_skim(base), 1.5e18, "Base fee on the new profit only");
        assertEq(_storedPps(eth), _storedPps(base), "same net PPS on both members");
    }

    /// @notice The fee is paid from idle GHO on the member being skimmed. With everything deployed on Ethereum the
    ///         Ethereum skim reverts while the Base one succeeds, which leaves the two members at different prices
    ///         until the curator frees GHO on Ethereum
    function test_LiveSettings_Edge_SkimNeedsIdleGhoOnThatMember() public {
        _seed();
        _deployToSgho(10_000 * UNIT);
        // Labelled `deal`: +3% of the group NAV, landing on Base
        _addYieldOn(base, 450 * UNIT);
        uint256 gross = _round();
        // 1.03 plus the hour of real sGHO yield on the 10,000 GHO deployed
        assertApproxEqAbs(gross, 1.03e18, 1e14, "gross PPS");

        _select(eth);
        assertEq(IERC20(GHO_ETH).balanceOf(eth.strategy), 0, "no idle GHO on Ethereum");
        vm.prank(operator);
        vm.expectRevert(IGroupStrategy.NOT_ENOUGH_FREE_ASSETS_FEE_SKIM.selector);
        IGroupStrategy(eth.strategy).skimPerformanceFee();

        assertApproxEqAbs(_skim(base), 15 * UNIT, 1e16, "Base fee paid from Base's idle GHO");
        assertLt(_storedPps(base), _storedPps(eth), "members at different prices");

        // The curator frees the fee on Ethereum and skims there too
        _withdrawFromSgho(31 * UNIT);
        assertApproxEqAbs(_skim(eth), 30 * UNIT, 1e16, "Ethereum fee");
        assertApproxEqAbs(_storedPps(eth), _storedPps(base), 1, "same net PPS again");
    }

    /// @notice One round further than the threshold from the stored PPS pauses every member at once: no deposits
    ///         and no new redeem requests anywhere. After the unpause and a fresh round, the fee cannot be skimmed
    ///         for another 12 hours
    function test_LiveSettings_Edge_GroupJumpBeyondTheThreshold_PausesBothMembers() public {
        _seed();
        uint256 seededAt = lastRoundTs;
        // Labelled `deal`: +6% in one step
        _addYield(900 * UNIT);
        _tick(live.minUpdateInterval);
        uint256 pps = _pps(_state());
        assertEq(pps, 1.06e18, "group PPS");

        _relayRound(eth, pps, clock);
        _relayRound(base, pps, clock);
        _assertRound(eth, UNIT, seededAt, true);
        _assertRound(base, UNIT, seededAt, true);

        _expectDepositRevert(eth, carol, 100 * UNIT, IGroupStrategy.STRATEGY_PAUSED.selector);
        _expectDepositRevert(base, carol, 100 * UNIT, IGroupStrategy.STRATEGY_PAUSED.selector);
        _expectRequestRedeemRevert(eth, alice, 100 * UNIT, IGroupStrategy.STRATEGY_PAUSED.selector);
        _expectRequestRedeemRevert(base, bob, 100 * UNIT, IGroupStrategy.STRATEGY_PAUSED.selector);

        // A manager unpauses each member; the round must be signed after the unpause
        _unpause(eth);
        _unpause(base);
        uint256 unpausedAt = clock;
        _tick(1);
        assertEq(_postRound(), pps, "both members reopened at the group PPS");
        assertEq(_deposit(base, carol, 106 * UNIT), 100 * UNIT, "deposits open");

        _expectSkimRevert(eth, IGroupStrategy.SKIM_TIMELOCK_ACTIVE.selector);
        _expectSkimRevert(base, IGroupStrategy.SKIM_TIMELOCK_ACTIVE.selector);
        _tick(unpausedAt + 12 hours - clock);
        assertEq(_skim(eth), 60 * UNIT, "Ethereum fee once the timelock has passed");
        assertEq(_skim(base), 30.6e18, "Base fee once the timelock has passed");
        assertEq(_storedPps(eth), _storedPps(base), "same net PPS on both members");
    }

    /// @notice Rounds are matched against each chain's own clock and history. A round dated ahead of a chain's
    ///         latest block is dropped there, and so is a round older than the one already stored
    function test_LiveSettings_Edge_FutureDatedAndOutOfOrderRounds_AreDropped() public {
        _seed();
        uint256 seededAt = lastRoundTs;
        // Labelled `deal`: +1%
        _addYield(150 * UNIT);
        _tick(live.minUpdateInterval + 10 minutes);
        uint256 pps = _pps(_state());

        // Signed 12 seconds ahead of the chain's clock (one Ethereum block): dropped. Once time has caught up, a new
        // signature for the same round is accepted (the replay test shows the first signature is spent)
        uint256 ts = clock + 12;
        _relayRound(eth, pps, ts);
        _assertRound(eth, UNIT, seededAt, false);
        _tick(12);
        _relayRound(eth, pps, ts);
        _assertRound(eth, pps, ts, false);

        // Base receives this round first and an older one afterwards: the older one is dropped
        _relayRound(base, pps, ts);
        _relayRound(base, 1.005e18, ts - 10 minutes);
        _assertRound(base, pps, ts, false);
    }

    /// @notice A member whose LPs have all left keeps receiving the group PPS, has nothing to skim, and prices its
    ///         next depositor at the group PPS, not at 1.00
    function test_LiveSettings_Edge_MemberWithNoSharesLeft_StillFollowsTheGroup() public {
        _seed();
        _requestRedeem(base, bob, 5000 * UNIT);
        _fulfil(base, bob, 5000 * UNIT);
        assertEq(_claim(base, bob, 5000 * UNIT), 5000 * UNIT, "bob fully out");
        _select(base);
        assertEq(IERC20(base.vault).totalSupply(), 0, "Base has no shares");
        assertEq(IERC20(GHO_BASE).balanceOf(base.strategy), 0, "Base has no GHO");

        // Labelled `deal`: +3% on what is left (300 GHO on 10,000)
        _addYield(300 * UNIT);
        assertEq(_round(), 1.03e18, "the empty member stores the group PPS too");
        _skimTakesNothing(base);

        assertEq(_deposit(base, carol, 103 * UNIT), 100 * UNIT, "new Base LP enters at the group PPS");
        assertApproxEqAbs(_pps(_state()), 1.03e18, 1, "group PPS unchanged by the deposit");
    }

    /// @notice The oracle nonce is per strategy and moves on every relayed round the aggregator handles, stored or
    ///         dropped. A signature works once, on one chain, for one member: a dropped round has to be signed
    ///         again, and a member's signature means nothing on the other chain
    function test_LiveSettings_Edge_ReplayedRoundSignatures_AreIgnored() public {
        _seed();
        // Labelled `deal`: +1%
        _addYield(150 * UNIT);
        _tick(live.minUpdateInterval + 10 minutes);
        uint256 pps = _pps(_state());
        uint256 seededAt = lastRoundTs;

        // A round dated 12 seconds ahead is dropped on Ethereum, and the drop spends its signature
        uint256 ts = clock + 12;
        uint256 nonce = _nonce(eth);
        bytes memory early = _signRound(eth, pps, ts);
        _relaySigned(eth, pps, ts, early);
        _assertRound(eth, UNIT, seededAt, false);
        assertEq(_nonce(eth), nonce + 1, "the dropped round moved the nonce");

        // Time catches up. The same signature no longer verifies; nothing is stored and the nonce stays
        _tick(12);
        _relaySigned(eth, pps, ts, early);
        _assertRound(eth, UNIT, seededAt, false);
        assertEq(_nonce(eth), nonce + 1, "spent signature ignored");

        // Signed again at the new nonce, the round is stored
        bytes memory fresh = _signRound(eth, pps, ts);
        _relaySigned(eth, pps, ts, fresh);
        _assertRound(eth, pps, ts, false);
        assertEq(_nonce(eth), nonce + 2, "stored round moved the nonce");

        // Replayed on Ethereum: ignored
        _relaySigned(eth, pps, ts, fresh);
        assertEq(_nonce(eth), nonce + 2, "replay ignored on Ethereum");

        // Relayed on Base for the Base member: ignored, Base needs its own signature
        uint256 baseNonce = _nonce(base);
        _relaySigned(base, pps, ts, fresh);
        _assertRound(base, UNIT, seededAt, false);
        assertEq(_nonce(base), baseNonce, "Ethereum's signature ignored on Base");
        _relayRound(base, pps, ts);
        _assertRound(base, pps, ts, false);
    }

    /// @notice Upkeep is paid per member, in each chain's own balance. A member whose balance runs out is paused by
    ///         the next round while the other member carries on. Unpausing without topping up pauses it again
    function test_LiveSettings_Edge_UpkeepRunsOutOnOneMember_PausesThatMemberOnly() public {
        _seed();
        uint256 seededAt = lastRoundTs;
        IGroupAggregator agg = IGroupAggregator(SV_AGGREGATOR);
        IGroupGovernor gov = IGroupGovernor(SV_GOVERNOR);

        // Labelled storage write: Base's upkeep balance is set to zero, standing in for a balance that was spent.
        // (The manager's own withdrawal takes 24h, and that far past the fork block the upkeep price feeds are
        // stale, which makes updates free.)
        _select(base);
        assertGt(gov.getUpkeepCostPerSingleUpdate(gov.getActivePPSOracle()), 0, "updates cost upkeep on Base");
        stdstore.target(SV_AGGREGATOR).sig("getUpkeepBalance(address)").with_key(base.strategy)
            .checked_write(uint256(0));
        assertEq(agg.getUpkeepBalance(base.strategy), 0, "Base upkeep empty");
        _tick(live.minUpdateInterval);

        // Labelled `deal`: +1%. The round is stored on Ethereum and pauses Base
        _addYield(150 * UNIT);
        uint256 pps = _pps(_state());
        _postRoundOn(eth, pps, clock);
        _relayRound(base, pps, clock);
        _assertRound(base, UNIT, seededAt, true);
        _expectDepositRevert(base, carol, 100 * UNIT, IGroupStrategy.STRATEGY_PAUSED.selector);
        assertEq(_deposit(eth, carol, 101 * UNIT), 100 * UNIT, "Ethereum carries on at the group PPS");

        // Unpaused but not topped up: the next round pauses it again
        _unpause(base);
        _tick(1);
        _relayRound(base, pps, clock);
        _assertRound(base, UNIT, seededAt, true);

        // Topped up and unpaused: the next scheduled round is stored on both members
        _select(base);
        _fundUpkeep(base, 10);
        _unpause(base);
        assertEq(_round(), pps, "both members at the group PPS");
        assertEq(_deposit(base, dave, 101 * UNIT), 100 * UNIT, "Base open again");
    }

    /// @notice The fee is taken on whoever holds shares at the skim, on the growth since the high-water mark. An
    ///         LP who enters after the profit and before the skim pays fee on profit that was never theirs; an LP
    ///         who is redeemed in that window leaves at the gross PPS and pays none
    function test_LiveSettings_Edge_EntryAndExitBetweenRoundAndSkim_FeeFallsOnWhoIsThereAtTheSkim() public {
        _seed();
        // Labelled `deal`: +3% (450 GHO on 15,000). Fee owed on it: 30 GHO on Ethereum, 15 GHO on Base
        _addYield(450 * UNIT);
        assertEq(_round(), 1.03e18, "gross PPS");

        // Before the skim: carol enters on Ethereum and 1,000 of bob's shares are redeemed on Base, both at 1.03
        assertEq(_deposit(eth, carol, 1030 * UNIT), 1000 * UNIT, "carol enters at the gross PPS");
        _requestRedeem(base, bob, 1000 * UNIT);
        _fulfil(base, bob, 1030 * UNIT);
        assertEq(_claim(base, bob, 1030 * UNIT), 1030 * UNIT, "bob's 1,000 shares leave at the gross PPS");

        // Ethereum: 10% of 0.03 on 11,000 shares, 3 GHO more than the profit made there calls for
        assertEq(_skim(eth), 33 * UNIT, "Ethereum fee includes carol's new shares");
        // Base: 10% of 0.03 on the 4,000 shares left, 3 GHO less: bob's redeemed shares paid nothing
        assertEq(_skim(base), 12 * UNIT, "Base fee leaves out the redeemed shares");
        assertEq(_storedPps(eth), 1.027e18, "net PPS on Ethereum");
        assertEq(_storedPps(base), 1.027e18, "net PPS on Base");
        assertApproxEqAbs(_pps(_state()), 1.027e18, 1, "group NAV agrees");

        // carol paid 1,030 GHO an instant ago for shares now worth 1,027
        _select(eth);
        assertEq(IERC4626(eth.vault).convertToAssets(1000 * UNIT), 1027 * UNIT, "carol carried 3 GHO of the fee");
    }

    /// @notice A redemption may be paid anywhere between the floor set at request time and the current PPS, at the
    ///         manager's choice. Requests made at different prices are averaged into one floor. What the manager
    ///         does not pay stays in the group and lifts the PPS of every LP on both chains
    function test_LiveSettings_Edge_FulfilmentBand_FromTheRequestFloorToTheCurrentPps() public {
        _seed();
        _requestRedeem(base, bob, 1000 * UNIT);
        // Labelled `deal`: +3%
        _addYield(450 * UNIT);
        assertEq(_round(), 1.03e18, "group PPS");
        // A second request for 1,000 shares joins the first; 2,000 shares pending at an average of 1.015
        _select(base);
        vm.prank(bob);
        IGroupVault(base.vault).requestRedeem(1000 * UNIT, bob, bob);
        assertEq(IGroupStrategy(base.strategy).pendingRedeemRequest(bob), 2000 * UNIT, "one request of 2,000 shares");

        // Floor: 2,000 x 1.015 less 0.5%. Ceiling: 2,000 x 1.03
        uint256 floor = 2019.85e18;
        uint256 ceiling = 2060 * UNIT;
        _expectBounds(base, bob, floor - 1, floor, ceiling);
        _expectBounds(base, bob, ceiling + 1, floor, ceiling);

        // Paid at the floor: bob receives 40.15 GHO less than his shares were worth
        _fulfil(base, bob, floor);
        assertEq(_claim(base, bob, floor), floor, "bob paid the floor");

        // The 40.15 GHO stay in the group: 13,430.15 GHO over 13,000 shares
        uint256 pps = _round();
        assertEq(pps, uint256(13_430.15e18) / 13_000, "next round: the unpaid GHO lifted the group PPS");
        assertGt(pps, 1.03e18, "every remaining LP gained, on both chains");
    }

    /// @notice A manager pauses one member by hand. That member takes no deposits, no new redeem requests, no
    ///         fulfilments and no rounds. Claims of redemptions already fulfilled, cancellations and the curator's
    ///         hooks still work there, so GHO can be bridged out of a paused member
    function test_LiveSettings_Edge_ManuallyPausedMember_ClaimsCancelsAndBridgingStillWork() public {
        _seed();
        uint256 seededAt = lastRoundTs;
        _deposit(base, carol, 1000 * UNIT);
        _requestRedeem(base, bob, 1000 * UNIT);
        _fulfil(base, bob, 1000 * UNIT);
        _requestRedeem(base, carol, 1000 * UNIT);

        // A secondary manager pauses Base
        _select(base);
        vm.prank(operator);
        IGroupAggregator(SV_AGGREGATOR).pauseStrategy(base.strategy);
        assertTrue(IGroupAggregator(SV_AGGREGATOR).isPPSStale(base.strategy), "a manual pause marks the PPS stale");

        // Closed on Base
        _expectDepositRevert(base, dave, 100 * UNIT, IGroupStrategy.STRATEGY_PAUSED.selector);
        _expectRequestRedeemRevert(base, bob, 100 * UNIT, IGroupStrategy.STRATEGY_PAUSED.selector);
        _expectFulfilRevert(base, carol, 1000 * UNIT, IGroupStrategy.STRATEGY_PAUSED.selector);

        // Still open on Base: bob claims what was fulfilled before the pause, carol cancels and takes her shares back
        assertEq(_claim(base, bob, 1000 * UNIT), 1000 * UNIT, "bob's claim paid while paused");
        _cancelAndReclaim(base, carol, 1000 * UNIT);

        // The curator's hooks are not paused: 2,000 GHO leave Base for Ethereum
        Vm.Log[] memory toEth = _send(base, eth, 2000 * UNIT);
        _deliver(base, eth, toEth, 2000 * UNIT);

        // Labelled `deal`: +1%. The round is stored on Ethereum and skipped on Base
        _addYield(150 * UNIT);
        _tick(live.minUpdateInterval);
        uint256 pps = _pps(_state());
        assertEq(pps, 1.01e18, "group PPS, Base's shares included");
        _postRoundOn(eth, pps, clock);
        _relayRound(base, pps, clock);
        _assertRound(base, UNIT, seededAt, true);
        assertEq(_deposit(eth, dave, 101 * UNIT), 100 * UNIT, "Ethereum open at the group PPS");

        // Unpaused, Base waits for the next round and then prices at the group PPS
        _unpause(base);
        _expectDepositRevert(base, erin, 100 * UNIT, IGroupStrategy.STALE_PPS.selector);
        assertEq(_round(), pps, "both members at the group PPS");
        assertEq(_deposit(base, erin, 101 * UNIT), 100 * UNIT, "Base open again");
    }

    /// @notice Where exactly the three limits sit: a round is stored at the minimum interval and dropped one second
    ///         inside it; stored when it is exactly the maximum staleness old and dropped one second older; stored
    ///         at exactly the deviation threshold and pausing one wei beyond it
    function test_LiveSettings_Edge_Boundaries_IntervalStalenessAndThreshold() public {
        _seed();
        uint256 seededAt = lastRoundTs;

        // Interval: one second short is dropped on both members, the exact interval is stored on Ethereum
        _tick(seededAt + live.minUpdateInterval - 1 - clock);
        _relayRound(eth, UNIT, clock);
        _relayRound(base, UNIT, clock);
        _assertRound(eth, UNIT, seededAt, false);
        _assertRound(base, UNIT, seededAt, false);
        _tick(1);
        uint256 onTime = clock;
        _relayRound(eth, UNIT, onTime);
        _assertRound(eth, UNIT, onTime, false);

        // Staleness, on Base: that round is one second too old by now; a round one second younger is stored
        _tick(live.maxStaleness + 1);
        _relayRound(base, UNIT, onTime);
        _assertRound(base, UNIT, seededAt, false);
        _relayRound(base, UNIT, onTime + 1);
        _assertRound(base, UNIT, onTime + 1, false);

        // Threshold: exactly 5% above the stored PPS is stored, one wei more pauses. (The two members are given
        // different numbers here to show the limit; a real round carries one number)
        _tick(live.minUpdateInterval);
        uint256 atThreshold = UNIT + live.deviationThreshold;
        _relayRound(eth, atThreshold, clock);
        _assertRound(eth, atThreshold, clock, false);
        _relayRound(base, atThreshold + 1, clock);
        _assertRound(base, UNIT, onTime + 1, true);
    }

    /// @notice GHO in flight that a round leaves out lowers the group PPS. Inside the deviation threshold nothing
    ///         stops it: both members store the low PPS, a depositor buys shares cheap, and once the GHO lands the
    ///         difference has moved from the existing LPs to that depositor
    function test_LiveSettings_Edge_InFlightGhoLeftOutOfARound_InsideTheThreshold_MispricesDeposits() public {
        _seed();
        Vm.Log[] memory toEth = _send(base, eth, 600 * UNIT);

        // Simulated validator fault: the round counts 14,400 GHO, without the 600 in flight. 4% is inside the 5%
        // threshold, so both members store it
        _tick(live.minUpdateInterval);
        GroupState memory g = _state();
        uint256 lowPps = (_nav(g) - g.inTransit) * UNIT / (g.supplyEth + g.supplyBase);
        assertEq(lowPps, 0.96e18, "PPS without the GHO in flight");
        _postRoundOn(eth, lowPps, clock);
        _postRoundOn(base, lowPps, clock);

        assertEq(_deposit(eth, carol, 960 * UNIT), 1000 * UNIT, "carol buys at 0.96");

        // The GHO lands and the next round counts everything: 15,960 GHO over 16,000 shares
        _deliver(base, eth, toEth, 600 * UNIT);
        assertEq(_round(), 0.9975e18, "group PPS after delivery");
        _select(eth);
        assertEq(IERC4626(eth.vault).convertToAssets(1000 * UNIT), 997.5e18, "carol gained 37.5 GHO");
        assertEq(IERC4626(eth.vault).convertToAssets(10_000 * UNIT), 9975 * UNIT, "alice lost 25 GHO");
        _select(base);
        assertEq(IERC4626(base.vault).convertToAssets(5000 * UNIT), 4987.5e18, "bob lost 12.5 GHO");
    }

    /// @notice Each member pays upkeep on its own chain for every round the aggregator takes as far as its checks:
    ///         a stored round, and also a round that ends in a deviation pause. A round dropped for arriving inside
    ///         the minimum interval costs nothing
    function test_LiveSettings_Edge_Upkeep_ChargedForStoredAndPausingRounds_NotForDroppedOnes() public {
        uint256 ethBalance = _upkeepBalance(eth);
        uint256 baseBalance = _upkeepBalance(base);

        // A stored round
        _seed();
        uint256 seededAt = lastRoundTs;
        uint256 ethCost = _upkeepCost(eth);
        uint256 baseCost = _upkeepCost(base);
        assertEq(ethBalance - _upkeepBalance(eth), ethCost, "Ethereum paid for the stored round");
        assertEq(baseBalance - _upkeepBalance(base), baseCost, "Base paid for the stored round");
        console2.log("upkeep per round, Ethereum / Base (1e18 upkeep tokens):", ethCost, baseCost);

        // A round inside the interval: dropped, free
        _tick(live.minUpdateInterval / 2);
        _relayRound(eth, UNIT, clock);
        _relayRound(base, UNIT, clock);
        assertEq(_upkeepBalance(eth), ethBalance - ethCost, "Ethereum not charged for the dropped round");
        assertEq(_upkeepBalance(base), baseBalance - baseCost, "Base not charged for the dropped round");

        // A round 6% away: both members paused, nothing stored, and both charged
        _tick(seededAt + live.minUpdateInterval - clock);
        ethCost += _upkeepCost(eth);
        baseCost += _upkeepCost(base);
        _relayRound(eth, 1.06e18, clock);
        _relayRound(base, 1.06e18, clock);
        _assertRound(eth, UNIT, seededAt, true);
        _assertRound(base, UNIT, seededAt, true);
        assertEq(_upkeepBalance(eth), ethBalance - ethCost, "Ethereum charged for the pausing round");
        assertEq(_upkeepBalance(base), baseBalance - baseCost, "Base charged for the pausing round");
    }

    /// @notice Who can do what under the live manager set. Any secondary manager can run the group day to day on
    ///         both chains: hooks, fulfilment, fee skim, pause and unpause. The settings that decide what the group
    ///         is allowed to do stay with the main manager. Anyone else can do neither
    function test_LiveSettings_Roles_SecondaryManagersOperate_MainManagerOwnsTheSettings() public {
        _seed();
        address stranger = makeAddr("stranger");
        IGroupStrategy.ExecuteArgs memory noHooks;

        Member[2] memory members = [eth, base];
        for (uint256 i; i < members.length; ++i) {
            Member memory m = members[i];
            vm.selectFork(m.fork);
            vm.warp(clock);
            IGroupAggregator agg = IGroupAggregator(SV_AGGREGATOR);
            IGroupStrategy strategy = IGroupStrategy(m.strategy);

            for (uint256 j; j < live.secondaryManagers.length; ++j) {
                assertTrue(agg.isAnyManager(live.secondaryManagers[j], m.strategy), "secondary manager on the member");
            }
            assertFalse(agg.isAnyManager(stranger, m.strategy), "stranger is no manager");

            // A secondary manager cannot touch the settings
            vm.startPrank(operator);
            vm.expectRevert(IGroupAggregator.UNAUTHORIZED_UPDATE_AUTHORITY.selector);
            agg.updateDeviationThreshold(m.strategy, type(uint256).max);
            vm.expectRevert(IGroupAggregator.UNAUTHORIZED_UPDATE_AUTHORITY.selector);
            agg.proposeStrategyHooksRoot(m.strategy, keccak256("any root"));
            vm.expectRevert(IGroupStrategy.MANAGER_NOT_AUTHORIZED.selector);
            strategy.manageYieldSource(makeAddr("source"), liveYieldSourceOracle, 0);
            vm.expectRevert(IGroupStrategy.MANAGER_NOT_AUTHORIZED.selector);
            strategy.managePPSExpiration(IGroupStrategy.PPSExpirationAction.Propose, 1 hours);
            vm.stopPrank();

            // A stranger cannot operate (the manager check comes before anything else in each call)
            vm.startPrank(stranger);
            vm.expectRevert(IGroupStrategy.MANAGER_NOT_AUTHORIZED.selector);
            strategy.skimPerformanceFee();
            vm.expectRevert(IGroupStrategy.MANAGER_NOT_AUTHORIZED.selector);
            strategy.executeHooks(noHooks);
            vm.expectRevert(IGroupStrategy.MANAGER_NOT_AUTHORIZED.selector);
            strategy.fulfillRedeemRequests(_one(alice), _oneUint(1));
            vm.expectRevert(IGroupStrategy.MANAGER_NOT_AUTHORIZED.selector);
            strategy.fulfillCancelRedeemRequests(_one(alice));
            vm.expectRevert(IGroupAggregator.UNAUTHORIZED_UPDATE_AUTHORITY.selector);
            agg.pauseStrategy(m.strategy);
            vm.stopPrank();
        }

        // A secondary manager other than the one the suite operates with pauses and unpauses Base
        address other = live.secondaryManagers[live.secondaryManagers.length - 1];
        assertTrue(other != operator, "a different secondary manager");
        _select(base);
        vm.startPrank(other);
        IGroupAggregator(SV_AGGREGATOR).pauseStrategy(base.strategy);
        IGroupAggregator(SV_AGGREGATOR).unpauseStrategy(base.strategy);
        vm.stopPrank();
    }

    /// @notice A transfer that has landed but is still on the in-flight ledger is counted twice, so the round
    ///         overstates the group PPS. Inside the deviation threshold both members store it, and a redemption
    ///         fulfilled at that price is overpaid by the LPs who stay
    function test_LiveSettings_Edge_DeliveredGhoStillCountedInFlight_OverpaysARedemption() public {
        _seed();
        Vm.Log[] memory toBase = _send(eth, base, 600 * UNIT);
        _deliver(eth, base, toBase, 600 * UNIT);
        assertEq(_state().idleBase, 5600 * UNIT, "the GHO is on Base");

        // Simulated validator fault: the delivery is not reconciled, so the round counts the 600 GHO on Base and
        // in flight. 4% is inside the 5% threshold and both members store it
        _tick(live.minUpdateInterval);
        GroupState memory g = _state();
        uint256 highPps = (_nav(g) + 600 * UNIT) * UNIT / (g.supplyEth + g.supplyBase);
        assertEq(highPps, 1.04e18, "PPS with the delivered GHO counted twice");
        _postRoundOn(eth, highPps, clock);
        _postRoundOn(base, highPps, clock);

        // 2,500 of bob's Base shares are redeemed at 1.04
        _requestRedeem(base, bob, 2500 * UNIT);
        _fulfil(base, bob, 2600 * UNIT);
        assertEq(_claim(base, bob, 2600 * UNIT), 2600 * UNIT, "bob paid 100 GHO more than his shares were worth");

        // The next round counts the GHO once: 12,400 GHO over 12,500 shares
        assertEq(_round(), 0.992e18, "group PPS once the ledger is right");
        _select(eth);
        assertEq(IERC4626(eth.vault).convertToAssets(10_000 * UNIT), 9920 * UNIT, "alice lost 80 GHO");
        _select(base);
        assertEq(IERC4626(base.vault).convertToAssets(2500 * UNIT), 2480 * UNIT, "bob's other shares lost 20 GHO");
    }

    /// @notice The same fault with a larger redemption. All of bob's Base shares leave at the overstated 1.04, and
    ///         the true PPS is then more than the deviation threshold below the stored one. The round that would
    ///         correct the price pauses both members instead, so the group stays shut at the wrong price until a
    ///         manager unpauses each member and a further round is stored
    function test_LiveSettings_Edge_DeliveredGhoStillCountedInFlight_FullRedemption_CorrectionPausesBothMembers()
        public
    {
        _seed();
        Vm.Log[] memory toBase = _send(eth, base, 600 * UNIT);
        _deliver(eth, base, toBase, 600 * UNIT);

        // Simulated validator fault, as above: the delivered 600 GHO are counted twice
        _tick(live.minUpdateInterval);
        uint256 inflatedAt = clock;
        _postRoundOn(eth, 1.04e18, inflatedAt);
        _postRoundOn(base, 1.04e18, inflatedAt);

        // All 5,000 of bob's shares are redeemed at 1.04: 200 GHO more than they were worth
        _requestRedeem(base, bob, 5000 * UNIT);
        _fulfil(base, bob, 5200 * UNIT);
        assertEq(_claim(base, bob, 5200 * UNIT), 5200 * UNIT, "bob paid 5,200 GHO for 5,000 shares");

        // The right PPS is 9,800 GHO over alice's 10,000 shares: 5.77% under the stored 1.04
        _tick(live.minUpdateInterval);
        uint256 pps = _pps(_state());
        assertEq(pps, 0.98e18, "group PPS once the ledger is right");
        assertGt((1.04e18 - pps) * 1e18 / 1.04e18, live.deviationThreshold, "correction is beyond the threshold");
        _relayRound(eth, pps, clock);
        _relayRound(base, pps, clock);
        _assertRound(eth, 1.04e18, inflatedAt, true);
        _assertRound(base, 1.04e18, inflatedAt, true);

        // Both members are shut, still showing 1.04
        _expectDepositRevert(eth, carol, 100 * UNIT, IGroupStrategy.STRATEGY_PAUSED.selector);
        _expectDepositRevert(base, carol, 100 * UNIT, IGroupStrategy.STRATEGY_PAUSED.selector);
        _expectRequestRedeemRevert(eth, alice, 100 * UNIT, IGroupStrategy.STRATEGY_PAUSED.selector);

        // Unpausing is not enough; the next round is stored with no deviation check and reopens the group
        _unpause(eth);
        _unpause(base);
        _expectDepositRevert(eth, carol, 100 * UNIT, IGroupStrategy.STALE_PPS.selector);
        lastRoundTs = clock;
        assertEq(_round(), pps, "both members at the right PPS");
        _select(eth);
        assertEq(IERC4626(eth.vault).convertToAssets(10_000 * UNIT), 9800 * UNIT, "alice carries the whole 200 GHO");
        assertEq(_deposit(eth, carol, 98 * UNIT), 100 * UNIT, "Ethereum open again");
        assertEq(_deposit(base, dave, 98 * UNIT), 100 * UNIT, "Base open again");
    }

    /// @notice Three transfers in flight at once. One lands ahead of an earlier one, the earlier one stays
    ///         unresolved over several rounds, and deliveries already seen are observed again. Each amount is on
    ///         the ledger from its send to its first delivery and never after, so the group NAV and the PPS do not
    ///         move at any point
    function test_LiveSettings_Edge_DelayedOutOfOrderAndRepeatedDeliveries_NavConserved() public {
        _seed();
        Vm.Log[] memory first = _send(base, eth, 1000 * UNIT);
        Vm.Log[] memory second = _send(base, eth, 2000 * UNIT);
        Vm.Log[] memory back = _send(eth, base, 500 * UNIT);
        _assertConserved(3500 * UNIT, 15_000 * UNIT);
        assertEq(_round(), UNIT, "three transfers in flight");

        // The second transfer lands before the first
        _deliver(base, eth, second, 2000 * UNIT);
        _assertConserved(1500 * UNIT, 15_000 * UNIT);
        assertEq(_round(), UNIT, "delivered out of order");

        // The first one stays unresolved for three more rounds; both members keep pricing at 1.00
        for (uint256 i; i < 3; ++i) {
            assertEq(_round(), UNIT, "unresolved transfer still counted once");
        }
        assertEq(_deposit(eth, carol, 300 * UNIT), 300 * UNIT, "Ethereum mints 1:1 meanwhile");
        assertEq(_deposit(base, dave, 300 * UNIT), 300 * UNIT, "Base mints 1:1 meanwhile");

        // The second transfer's delivery is observed again: nothing is credited and the ledger does not move
        _redeliverCreditsNothing(base, eth, second);
        _assertConserved(1500 * UNIT, 15_600 * UNIT);

        // The return leg lands, then the first transfer
        _deliver(eth, base, back, 500 * UNIT);
        assertEq(_round(), UNIT, "return leg delivered");
        _deliver(base, eth, first, 1000 * UNIT);
        _redeliverCreditsNothing(base, eth, first);
        _redeliverCreditsNothing(eth, base, back);

        GroupState memory g = _state();
        assertEq(g.inTransit, 0, "nothing in flight");
        assertEq(g.idleEth, 10_000 * UNIT + 300 * UNIT + 3000 * UNIT - 500 * UNIT, "Ethereum balance");
        assertEq(g.idleBase, 5000 * UNIT + 300 * UNIT - 3000 * UNIT + 500 * UNIT, "Base balance");
        assertEq(_round(), UNIT, "all delivered: PPS still 1.00");
    }

    /// @notice What a fulfilment fixes. The shares are burned and the GHO leaves the strategy for the vault's escrow
    ///         in the same call, so neither is in the group NAV afterwards. Rounds posted before the claim, up or
    ///         down, reprice only the LPs who stayed; the claim pays the fulfilled amount and moves nothing
    function test_LiveSettings_Edge_PpsMovesBetweenFulfilmentAndClaim_ClaimPaysTheFulfilledAmount() public {
        _seed();
        _requestRedeem(base, bob, 2000 * UNIT);
        _requestRedeem(eth, alice, 1000 * UNIT);
        _fulfil(base, bob, 2000 * UNIT);
        _fulfil(eth, alice, 1000 * UNIT);

        GroupState memory g = _state();
        assertEq(g.supplyBase, 3000 * UNIT, "bob's shares burned at fulfilment");
        assertEq(g.supplyEth, 9000 * UNIT, "alice's shares burned at fulfilment");
        assertEq(_nav(g), 12_000 * UNIT, "the 3,000 GHO owed left the strategies");
        assertEq(_escrowed(base), 2000 * UNIT, "bob's GHO waits in the Base escrow");
        assertEq(_escrowed(eth), 1000 * UNIT, "alice's GHO waits in the Ethereum escrow");
        assertEq(_pps(g), UNIT, "fulfilment at the PPS leaves the PPS unchanged");

        // Labelled `deal`: +3% on what is left. The round does not touch what is already fulfilled
        _addYield(360 * UNIT);
        assertEq(_round(), 1.03e18, "the yield goes to the 12,000 shares left");
        assertEq(IGroupStrategy(base.strategy).claimableWithdraw(bob), 2000 * UNIT, "bob still owed 2,000 GHO");
        assertEq(_claim(base, bob, 2000 * UNIT), 2000 * UNIT, "bob paid the fulfilled amount, not 2,060");
        _expectClaimRevert(base, bob);
        assertEq(_pps(_state()), 1.03e18, "the claim does not move the group PPS");

        // Labelled `deal`: a loss of 240 GHO. alice's fulfilled 1,000 GHO do not share it
        _removeAssets(240 * UNIT);
        assertEq(_round(), 1.01e18, "the loss falls on the 12,000 shares left");
        assertEq(_claim(eth, alice, 1000 * UNIT), 1000 * UNIT, "alice paid the fulfilled amount, not 1,010");
        _expectClaimRevert(eth, alice);

        g = _state();
        assertEq(_escrowed(eth) + _escrowed(base), 0, "escrows empty");
        assertEq(_nav(g), 12_120 * UNIT, "group NAV untouched by the claims");
        assertEq(g.supplyEth + g.supplyBase, 12_000 * UNIT, "no shares burned at claim");
        assertEq(_round(), 1.01e18, "next round: same PPS");
    }

    /// @notice A deposit on a member that missed the round. Base still mints at the old PPS while the group is
    ///         worth more, so the depositor gets too many shares. The next group round spreads that over every LP:
    ///         what the depositor gains is what the LPs on both chains lose
    function test_LiveSettings_Edge_DepositOnAMemberThatMissedARound_TakesValueFromBothChains() public {
        _seed();
        // Labelled `deal`: +3.2% (480 GHO on 15,000). The round reaches Ethereum only
        _addYield(480 * UNIT);
        _tick(live.minUpdateInterval);
        _postRoundOn(eth, 1.032e18, clock);
        _select(base);
        assertFalse(IGroupAggregator(SV_AGGREGATOR).isPPSStale(base.strategy), "Base is not flagged stale");
        assertEq(_storedPps(base), UNIT, "Base still on the previous round");

        // dave pays 1,000 GHO on Base and gets 1,000 shares; at the group PPS he would get about 969
        assertEq(_previewDeposit(eth, 1000 * UNIT), uint256(1000 * UNIT) * UNIT / 1.032e18, "Ethereum: about 969");
        assertEq(_deposit(base, dave, 1000 * UNIT), 1000 * UNIT, "Base: 1,000 shares");

        // A fresh group round: 16,480 GHO over 16,000 shares
        assertEq(_round(), 1.03e18, "group PPS diluted from 1.032 to 1.03");
        _select(base);
        assertEq(IERC4626(base.vault).convertToAssets(1000 * UNIT), 1030 * UNIT, "dave gained 30 GHO");
        assertEq(IERC4626(base.vault).convertToAssets(5000 * UNIT), 5150 * UNIT, "bob: 5,160 before, lost 10 GHO");
        _select(eth);
        assertEq(IERC4626(eth.vault).convertToAssets(10_000 * UNIT), 10_300 * UNIT, "alice: 10,320 before, lost 20 GHO");
    }

    /// @notice A fee cycle left half done, with LPs trading before the members meet again. The skimmed member sells
    ///         shares below the group PPS, the other one above it, and a redemption there leaves at the pre-fee
    ///         price. Skimming the second member later does not close the cycle: the two high-water marks differ, so
    ///         the two prices differ again until the next round
    function test_LiveSettings_Edge_PartialSkimCycle_DepositsAndRedemptionBeforeTheMembersMeetAgain() public {
        _seed();
        // Labelled `deal`: +3% (450 GHO on 15,000)
        _addYield(450 * UNIT);
        assertEq(_round(), 1.03e18, "both members at 1.03");
        uint256 roundAt = lastRoundTs;

        // 45 minutes later the fee is skimmed on Ethereum only. The group is now worth 15,420 GHO: 1.028 a share
        _tick(45 minutes);
        assertEq(_skim(eth), 30 * UNIT, "Ethereum fee");
        uint256 skimAt = clock;
        assertEq(_storedPps(eth), 1.027e18, "Ethereum after its skim");
        assertEq(_storedPps(base), 1.03e18, "Base not skimmed");
        assertEq(_pps(_state()), 1.028e18, "group PPS");

        // Before they meet again: carol buys on Ethereum at 1.027, dave buys on Base at 1.03, and 1,000 of bob's
        // Base shares are redeemed at 1.03
        assertEq(_deposit(eth, carol, 1027 * UNIT), 1000 * UNIT, "carol: 1,000 shares for 1,027 GHO");
        assertEq(_deposit(base, dave, 1030 * UNIT), 1000 * UNIT, "dave: 1,000 shares for 1,030 GHO");
        _requestRedeem(base, bob, 1000 * UNIT);
        _fulfil(base, bob, 1030 * UNIT);
        assertEq(_claim(base, bob, 1030 * UNIT), 1030 * UNIT, "bob's 1,000 shares leave at the pre-fee price");

        // The scheduled round: 16,447 GHO over 16,000 shares. Base takes it; Ethereum drops it because its clock
        // restarted at the skim, and takes the next one
        _tick(roundAt + live.minUpdateInterval - clock);
        uint256 pps = _pps(_state());
        assertEq(pps, 1.0279375e18, "group PPS");
        _relayRound(eth, pps, clock);
        _relayRound(base, pps, clock);
        _assertRound(eth, 1.027e18, skimAt, false);
        _assertRound(base, pps, clock, false);
        lastRoundTs = clock;
        assertEq(_round(), pps, "both members at the group PPS again");

        // Same 1,000 shares, 3 GHO apart in cost; bob left with 2.0625 GHO more than the group PPS gives
        _select(eth);
        assertEq(IERC4626(eth.vault).convertToAssets(1000 * UNIT), 1027.9375e18, "carol up 0.9375 GHO");
        _select(base);
        assertEq(IERC4626(base.vault).convertToAssets(1000 * UNIT), 1027.9375e18, "dave down 2.0625 GHO");

        // Closing the cycle on Base: its high-water mark is still 1.00, so dave's shares, bought at 1.03, pay fee
        // on 0.0279375 a share. Ethereum's mark is 1.027: it owes fee on 0.0009375 a share it never earned
        assertApproxEqAbs(_skim(base), 13.96875e18, 1, "Base fee: 10% of 0.0279375 on 5,000 shares");
        assertApproxEqAbs(_skim(eth), 1.03125e18, 1, "Ethereum fee: 10% of 0.0009375 on 11,000 shares");
        assertApproxEqAbs(_storedPps(base), 1.02514375e18, 1, "Base after its skim");
        assertApproxEqAbs(_storedPps(eth), 1.02784375e18, 1, "Ethereum after its second skim");

        // Only a round puts them back on one price
        pps = _round();
        assertEq(_storedPps(eth), pps, "Ethereum on the group PPS");
        assertEq(_storedPps(base), pps, "Base on the group PPS");
        assertApproxEqAbs(pps, uint256(16_432e18) * UNIT / (16_000 * UNIT), 1, "16,432 GHO over 16,000 shares");
    }

    /*//////////////////////////////////////////////////////////////
                                HELPERS
    //////////////////////////////////////////////////////////////*/
    /// @dev The in-flight ledger and the group NAV, and the PPS they give
    function _assertConserved(uint256 inFlight, uint256 nav) internal {
        GroupState memory g = _state();
        assertEq(g.inTransit, inFlight, "in-flight ledger");
        assertEq(_nav(g), nav, "group NAV");
        assertEq(_pps(g), UNIT, "group PPS");
    }

    /// @dev Relays logs whose message was already delivered: the receiver's balance and the ledger stay put
    function _redeliverCreditsNothing(Member storage from, Member storage to, Vm.Log[] memory logs) internal {
        _select(to);
        uint256 before = IERC20(to.asset).balanceOf(to.strategy);
        _select(from);
        address onRamp = ICCIPRouterRamps(from.router).getOnRamp(to.selector);
        _deliverCcip(logs, onRamp, to.fork, to.router, to.selector);
        vm.warp(clock);
        assertEq(IERC20(to.asset).balanceOf(to.strategy), before, string.concat(to.name, ": credited once only"));
    }

    /// @dev GHO fulfilled and not claimed yet, held by the member vault's escrow
    function _escrowed(Member storage m) internal returns (uint256) {
        _select(m);
        return IERC20(m.asset).balanceOf(IGroupVault(m.vault).escrow());
    }

    /// @dev Expects the fulfilment to revert on the bounds, naming the floor and the ceiling
    function _expectBounds(Member storage m, address who, uint256 assetsOut, uint256 floor, uint256 ceiling) internal {
        _select(m);
        vm.prank(operator);
        vm.expectRevert(abi.encodeWithSelector(IGroupStrategy.BOUNDS_EXCEEDED.selector, floor, ceiling, assetsOut));
        IGroupStrategy(m.strategy).fulfillRedeemRequests(_one(who), _oneUint(assetsOut));
    }

    /// @dev The LP cancels a pending request, a manager processes it, the LP takes the shares back
    function _cancelAndReclaim(Member storage m, address who, uint256 shares) internal {
        _select(m);
        uint256 sharesBefore = IERC20(m.vault).balanceOf(who);
        vm.prank(who);
        IGroupVault(m.vault).cancelRedeemRequest(0, who);
        vm.prank(operator);
        IGroupStrategy(m.strategy).fulfillCancelRedeemRequests(_one(who));
        vm.prank(who);
        IGroupVault(m.vault).claimCancelRedeemRequest(0, who, who);
        assertEq(IERC20(m.vault).balanceOf(who) - sharesBefore, shares, "shares returned");
        assertEq(IGroupStrategy(m.strategy).pendingRedeemRequest(who), 0, "no request left");
    }

    function _upkeepBalance(Member storage m) internal returns (uint256) {
        _select(m);
        return IGroupAggregator(SV_AGGREGATOR).getUpkeepBalance(m.strategy);
    }

    /// @dev What one PPS update costs the member right now. Non-zero, or the round would be free
    function _upkeepCost(Member storage m) internal returns (uint256 cost) {
        _select(m);
        IGroupGovernor gov = IGroupGovernor(SV_GOVERNOR);
        cost = gov.getUpkeepCostPerSingleUpdate(gov.getActivePPSOracle());
        assertGt(cost, 0, string.concat(m.name, ": updates cost upkeep"));
    }

    /// @dev A group round on schedule: never sooner than the minimum interval after the last one
    function _round() internal returns (uint256) {
        uint256 next = lastRoundTs + live.minUpdateInterval;
        if (clock < next) _tick(next - clock);
        return _postRound();
    }

    /// @dev Round 0 plus 10,000 GHO on Ethereum (alice) and 5,000 GHO on Base (bob), on the live schedule
    function _seed() internal override {
        _round();
        _deposit(eth, alice, 10_000 * UNIT);
        _deposit(base, bob, 5000 * UNIT);
    }

    /// @dev Labelled `deal`: GHO appears on the Ethereum strategy, standing in for yield
    function _addYield(uint256 amount) internal {
        _addYieldOn(eth, amount);
    }

    function _addYieldOn(Member storage m, uint256 amount) internal {
        _select(m);
        deal(m.asset, m.strategy, IERC20(m.asset).balanceOf(m.strategy) + amount);
    }

    /// @dev Labelled `deal`: GHO disappears from the Ethereum strategy, standing in for a loss
    function _removeAssets(uint256 amount) internal {
        _select(eth);
        deal(GHO_ETH, eth.strategy, IERC20(GHO_ETH).balanceOf(eth.strategy) - amount);
    }

    /// @dev A skim with no profit above the high-water mark returns without moving GHO or the PPS
    function _skimTakesNothing(Member storage m) internal {
        _select(m);
        uint256 balance = IERC20(m.asset).balanceOf(m.strategy);
        uint256 pps = IGroupStrategy(m.strategy).getStoredPPS();
        uint256 hwm = IGroupStrategy(m.strategy).vaultHwmPps();
        vm.prank(operator);
        IGroupStrategy(m.strategy).skimPerformanceFee();
        assertEq(IERC20(m.asset).balanceOf(m.strategy), balance, string.concat(m.name, ": no fee taken"));
        assertEq(IGroupStrategy(m.strategy).getStoredPPS(), pps, string.concat(m.name, ": PPS untouched"));
        assertEq(IGroupStrategy(m.strategy).vaultHwmPps(), hwm, string.concat(m.name, ": high-water mark untouched"));
    }

    function _expectSkimRevert(Member storage m, bytes4 err) internal {
        _select(m);
        vm.prank(operator);
        vm.expectRevert(err);
        IGroupStrategy(m.strategy).skimPerformanceFee();
    }

    function _expectRequestRedeemRevert(Member storage m, address who, uint256 shares, bytes4 err) internal {
        _select(m);
        vm.prank(who);
        vm.expectRevert(err);
        IGroupVault(m.vault).requestRedeem(shares, who, who);
    }

    function _nonce(Member storage m) internal returns (uint256) {
        _select(m);
        return IGroupPpsOracle(IGroupGovernor(SV_GOVERNOR).getActivePPSOracle()).noncePerStrategy(m.strategy);
    }

    function _unpause(Member storage m) internal {
        _select(m);
        vm.prank(operator);
        IGroupAggregator(SV_AGGREGATOR).unpauseStrategy(m.strategy);
    }

    /// @dev Skims the member's performance fee and checks who received it. Returns the total fee
    function _skim(Member storage m) internal returns (uint256 fee) {
        _select(m);
        IGroupGovernor gov = IGroupGovernor(SV_GOVERNOR);
        address treasury = gov.getAddress(gov.TREASURY());
        uint256 recipientBefore = IERC20(m.asset).balanceOf(live.feeRecipient);
        uint256 treasuryBefore = IERC20(m.asset).balanceOf(treasury);
        uint256 strategyBefore = IERC20(m.asset).balanceOf(m.strategy);

        vm.prank(operator);
        IGroupStrategy(m.strategy).skimPerformanceFee();

        fee = strategyBefore - IERC20(m.asset).balanceOf(m.strategy);
        uint256 toTreasury = IERC20(m.asset).balanceOf(treasury) - treasuryBefore;
        assertGt(fee, 0, "fee taken from the member's idle GHO");
        assertEq(toTreasury, fee * gov.getFee(PERFORMANCE_FEE_SHARE) / BPS, "treasury share");
        assertEq(IERC20(m.asset).balanceOf(live.feeRecipient) - recipientBefore, fee - toTreasury, "recipient share");
        assertEq(IGroupStrategy(m.strategy).vaultHwmPps(), IGroupStrategy(m.strategy).getStoredPPS(), "HWM moved");
        // The skim stamps the member's PPS with the current time
        lastRoundTs = clock;
    }

    function _storedPps(Member storage m) internal returns (uint256) {
        _select(m);
        return IGroupStrategy(m.strategy).getStoredPPS();
    }

    function _previewDeposit(Member storage m, uint256 assets) internal returns (uint256) {
        _select(m);
        return IERC4626(m.vault).previewDeposit(assets);
    }

    function _assertRound(Member storage m, uint256 pps, uint256 ts, bool paused) internal {
        _select(m);
        IGroupAggregator agg = IGroupAggregator(SV_AGGREGATOR);
        assertEq(agg.getPPS(m.strategy), pps, string.concat(m.name, ": stored PPS"));
        assertEq(agg.getLastUpdateTimestamp(m.strategy), ts, string.concat(m.name, ": stored timestamp"));
        assertEq(agg.isStrategyPaused(m.strategy), paused, string.concat(m.name, ": paused"));
    }

    function _expectDepositRevert(Member storage m, address who, uint256 assets, bytes4 err) internal {
        _select(m);
        deal(m.asset, who, assets);
        vm.startPrank(who);
        IERC20(m.asset).approve(m.vault, assets);
        vm.expectRevert(err);
        IERC4626(m.vault).deposit(assets, who);
        vm.stopPrank();
    }
}
