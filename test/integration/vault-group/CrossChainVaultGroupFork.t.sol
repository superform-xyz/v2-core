// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import { IERC20 } from "@openzeppelin/contracts/interfaces/IERC20.sol";
import { IERC4626 } from "@openzeppelin/contracts/interfaces/IERC4626.sol";
import { MessageHashUtils } from "@openzeppelin/contracts/utils/cryptography/MessageHashUtils.sol";
import { Vm } from "forge-std/Vm.sol";
import { console2 } from "forge-std/console2.sol";

import { ApproveAndCCIPSendTokenHook } from "../../../src/hooks/bridges/ccip/ApproveAndCCIPSendTokenHook.sol";
import { Client } from "../../../src/vendor/bridges/ccip/Client.sol";
import { IRouterClient } from "../../../src/vendor/bridges/ccip/IRouterClient.sol";
import { CcipV2Helper } from "@pigeon/ccip-v2/CcipV2Helper.sol";
import { CCIPPigeonRelay, ICCIPRouterRamps } from "../ccip/CCIPPigeonRelay.sol";

/// @dev The deployed SuperVaultStrategy (v2-periphery), as far as these tests drive it
interface IGroupStrategy {
    struct ExecuteArgs {
        address[] hooks;
        bytes[] hookCalldata;
        uint256[] expectedAssetsOrSharesOut;
        bytes32[][] globalProofs;
        bytes32[][] strategyProofs;
    }

    enum PPSExpirationAction {
        Propose,
        Execute,
        Cancel
    }

    error HOOK_VALIDATION_FAILED();
    error INSUFFICIENT_LIQUIDITY();
    error PPS_EXPIRED();
    error STALE_PPS();
    error STRATEGY_PAUSED();
    error BOUNDS_EXCEEDED(uint256 minAllowed, uint256 maxAllowed, uint256 actual);
    error NOT_ENOUGH_FREE_ASSETS_FEE_SKIM();
    error SKIM_TIMELOCK_ACTIVE();
    error MANAGER_NOT_AUTHORIZED();

    function skimPerformanceFee() external;
    function fulfillCancelRedeemRequests(address[] calldata controllers) external;
    /// @dev Called by the controller: the loss it accepts between its request and the fulfilment
    function setRedeemSlippage(uint16 slippageBps) external;
    /// @dev `action` 0 adds the source
    function manageYieldSource(address source, address oracle, uint8 action) external;
    function getYieldSources() external view returns (address[] memory);
    function getYieldSource(address source) external view returns (address oracle);
    function vaultHwmPps() external view returns (uint256);
    function vaultUnrealizedProfit() external view returns (uint256);
    function getConfigInfo() external view returns (IGroupAggregator.FeeConfig memory);
    function executeHooks(ExecuteArgs calldata args) external payable;
    function fulfillRedeemRequests(address[] calldata controllers, uint256[] calldata totalAssetsOut) external;
    function managePPSExpiration(PPSExpirationAction action, uint256 ppsExpiration) external;
    function ppsExpiration() external view returns (uint256);
    function getStoredPPS() external view returns (uint256);
    function pendingRedeemRequest(address controller) external view returns (uint256);
    function claimableWithdraw(address controller) external view returns (uint256);
}

/// @dev The deployed SuperVaultAggregator: vault creation, the strategy root lifecycle and the stored PPS
interface IGroupAggregator {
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

    error UNAUTHORIZED_UPDATE_AUTHORITY();

    function createVault(VaultCreationParams calldata params)
        external
        returns (address superVault, address strategy, address escrow);
    function proposeStrategyHooksRoot(address strategy, bytes32 newRoot) external;
    function executeStrategyHooksRootUpdate(address strategy) external;
    function getHooksRootUpdateTimelock() external view returns (uint256);
    function getStrategyHooksRoot(address strategy) external view returns (bytes32);
    function getPPS(address strategy) external view returns (uint256);
    function getLastUpdateTimestamp(address strategy) external view returns (uint256);
    function depositUpkeep(address strategy, uint256 amount) external;
    function getUpkeepBalance(address strategy) external view returns (uint256);
    function isStrategyPaused(address strategy) external view returns (bool);
    function isPPSStale(address strategy) external view returns (bool);
    function getMinUpdateInterval(address strategy) external view returns (uint256);
    function getMaxStaleness(address strategy) external view returns (uint256);
    function getDeviationThreshold(address strategy) external view returns (uint256);
    function updateDeviationThreshold(address strategy, uint256 deviationThreshold) external;
    function getMainManager(address strategy) external view returns (address);
    function getSecondaryManagers(address strategy) external view returns (address[] memory);
    function pauseStrategy(address strategy) external;
    function unpauseStrategy(address strategy) external;
    function isAnyManager(address manager, address strategy) external view returns (bool);
}

/// @dev The deployed SuperGovernor: hook registry, validator set and PPS oracle pointer
interface IGroupGovernor {
    function isHookRegistered(address hook) external view returns (bool);
    function registerHook(address hook) external;
    function hasRole(bytes32 role, address account) external view returns (bool);
    function getMinStaleness() external view returns (uint256);
    function getActivePPSOracle() external view returns (address);
    function getUpkeepCostPerSingleUpdate(address oracle) external view returns (uint256);
    function getAddress(bytes32 key) external view returns (address);
    function UPKEEP_TOKEN() external view returns (bytes32);
    function TREASURY() external view returns (bytes32);
    /// @dev `feeType` 1 is the share of a performance fee that goes to the treasury, in bps
    function getFee(uint8 feeType) external view returns (uint256);
    function setValidatorConfig(
        uint256 version,
        address[] calldata validators,
        bytes[] calldata validatorPublicKeys,
        uint256 quorum,
        bytes calldata offchainConfig
    )
        external;
}

/// @dev The deployed ECDSAPPSOracle: validators sign (strategy, pps, timestamp, nonce), anyone relays
interface IGroupPpsOracle {
    struct UpdatePPSArgs {
        address[] strategies;
        bytes[][] proofsArray;
        uint256[] ppss;
        uint256[] timestamps;
    }

    function updatePPS(UpdatePPSArgs calldata args) external;
    function noncePerStrategy(address strategy) external view returns (uint256);
    function domainSeparator() external view returns (bytes32);
    function UPDATE_PPS_TYPEHASH() external view returns (bytes32);
}

interface IGroupVault {
    function escrow() external view returns (address);
    function requestRedeem(uint256 shares, address controller, address owner) external returns (uint256);
    function cancelRedeemRequest(uint256 requestId, address controller) external;
    function claimCancelRedeemRequest(
        uint256 requestId,
        address receiver,
        address controller
    )
        external
        returns (uint256 shares);
}

interface IGroupHookInspect {
    function inspect(bytes calldata data) external view returns (bytes memory);
}

/// @title CrossChainVaultGroupBase
/// @notice Fork e2e of a cross-chain vault group: one GHO SuperVault on Ethereum and one on Base, with local shares
///         and ONE price per share for the whole group. The curator moves GHO between the two strategies over CCIP
///         and deploys it into sGHO on Ethereum; depositors on either chain are priced the same and Base redemptions
///         are paid from Base once the assets are there
/// @dev LIVE on both forks: SuperGovernor, SuperVaultAggregator, ECDSAPPSOracle, the SuperVault/Strategy clones
///      `createVault` makes, the deployed ERC-4626 hooks, the strategy root propose/timelock/execute, the real sGHO
///      vault, and the CCIP Router, OnRamp and GHO token pool on the sending side.
///      SIMULATED: (1) the validator network. The test installs one validator key (through the address holding
///      GOVERNOR_ROLE) and plays the off-chain service: it computes the group NAV over both forks, signs the same
///      (pps, timestamp) for each member and relays it through the real oracle. (2) CCIP delivery, done by pigeon's
///      CcipV2Helper (see CCIPPigeonRelay). (3) The in-transit ledger, which in production lives in the validators'
///      NAV computation: the harness adds an amount when a send is seen and removes it when it is delivered.
///      (4) The CCIP hook is deployed and registered by the test, it is not live yet.
///      Vault settings come from `_creationParams`, so each suite states its own. Yield is real sGHO accrual, except
///      where a test says it uses a labelled `deal`
abstract contract CrossChainVaultGroupBase is CCIPPigeonRelay {
    /*//////////////////////////////////////////////////////////////
                                CONSTANTS
    //////////////////////////////////////////////////////////////*/
    uint256 internal constant ETH_FORK_BLOCK = 26_628_000;
    uint256 internal constant BASE_FORK_BLOCK = 70_330_000;

    address internal constant CCIP_ROUTER_ETH = 0x80226fc0Ee2b096224EeAc085Bb9a8cba1146f7D;
    address internal constant CCIP_ROUTER_BASE = 0x881e3A65B4d4a04dD529061dd0071cf975F58bCD;
    uint64 internal constant CCIP_SELECTOR_ETH = 5_009_297_550_715_157_269;
    uint64 internal constant CCIP_SELECTOR_BASE = 15_971_525_489_660_198_786;

    address internal constant GHO_ETH = 0x40D16FC0246aD3160Ccc09B8D0D3A2cD28aE6C2f;
    address internal constant GHO_BASE = 0x6Bb7a212910682DCFdbd5BCBb3e28FB4E8da10Ee;
    /// @dev sGHO on Ethereum, an ERC-4626 vault over GHO
    address internal constant SGHO = 0xE1753F2e00940cC31213dd92013cF019DFE4ca1d;

    /// @dev v2-periphery and v2-core, same addresses on Ethereum and Base
    address internal constant SV_GOVERNOR = 0xB5396ef2bF8CA360cEB4166b77AFb2bed20e74d4;
    address internal constant SV_AGGREGATOR = 0x10AC0b33e1C4501CF3ec1cB1AE51ebfdbd2d4698;
    address internal constant GOVERNOR_ROLE_HOLDER = 0x9e01f41da2212C1FBc32A041CfAEF72479FA48eC;
    address internal constant DEPOSIT_4626_HOOK = 0xba687c9D5113a3B2692fd87b0F389dD5fF402808;
    address internal constant REDEEM_4626_HOOK = 0x95C61fE513885E23Bd7DA1f27B1ad9B16AE29f81;

    uint256 internal constant VALIDATOR_KEY = 0xA11CE;
    uint256 internal constant UNIT = 1e18;
    uint256 internal constant MAX_FEE = 0.01 ether;
    /// @dev Round cadence used by the expiry guard test
    uint256 internal constant CADENCE = 1 hours;

    /*//////////////////////////////////////////////////////////////
                                 STATE
    //////////////////////////////////////////////////////////////*/
    struct Member {
        string name;
        uint256 fork;
        address asset;
        address router;
        uint64 selector;
        address vault;
        address strategy;
        address ccipHook;
        uint256 ccipLeaf;
        bytes32[] leaves;
    }

    struct GroupState {
        uint256 idleEth;
        uint256 deployedEth;
        uint256 idleBase;
        uint256 inTransit;
        uint256 supplyEth;
        uint256 supplyBase;
    }

    Member internal eth;
    Member internal base;

    /// @dev Main manager: owns the root, the expiry and the pause switches
    address internal manager = makeAddr("curator");
    /// @dev Runs hooks and fulfils redemptions. The main manager unless a suite sets a secondary manager
    address internal operator;
    address internal alice = makeAddr("alice");
    address internal bob = makeAddr("bob");
    address internal carol = makeAddr("carol");
    address internal dave = makeAddr("dave");
    address internal erin = makeAddr("erin");
    address internal frank = makeAddr("frank");

    /// @dev One wall clock for both forks
    uint256 internal clock;
    /// @dev GHO sent over CCIP and not delivered yet, as the validators would track it
    uint256 internal inTransit;
    uint256 internal round;
    uint256 internal lastRoundTs;

    uint256 internal constant ETH_LEAF_DEPOSIT = 0;
    uint256 internal constant ETH_LEAF_REDEEM = 1;
    uint256 internal constant ETH_LEAF_CCIP = 2;
    uint256 internal constant BASE_LEAF_CCIP = 0;

    /*//////////////////////////////////////////////////////////////
                                 SETUP
    //////////////////////////////////////////////////////////////*/
    function setUp() public virtual {
        eth.name = "Ethereum";
        eth.fork = vm.createSelectFork(vm.envString("ETHEREUM_RPC_URL"), ETH_FORK_BLOCK);
        eth.asset = GHO_ETH;
        eth.router = CCIP_ROUTER_ETH;
        eth.selector = CCIP_SELECTOR_ETH;
        uint256 tEth = block.timestamp;

        base.name = "Base";
        base.fork = vm.createSelectFork(vm.envString("BASE_RPC_URL"), BASE_FORK_BLOCK);
        base.asset = GHO_BASE;
        base.router = CCIP_ROUTER_BASE;
        base.selector = CCIP_SELECTOR_BASE;
        uint256 tBase = block.timestamp;

        _deployCcipHelper();
        clock = tEth > tBase ? tEth : tBase;
        _warpAll();

        _configure();
        if (operator == address(0)) operator = manager;

        _initMember(eth);
        _initMember(base);

        // Each strategy may only bridge GHO to its peer; Ethereum may also enter and leave sGHO
        _select(eth);
        assertTrue(IGroupGovernor(SV_GOVERNOR).isHookRegistered(DEPOSIT_4626_HOOK), "4626 deposit hook registered");
        assertTrue(IGroupGovernor(SV_GOVERNOR).isHookRegistered(REDEEM_4626_HOOK), "4626 redeem hook registered");
        eth.leaves.push(_leafOf(DEPOSIT_4626_HOOK, _sghoDepositData(1)));
        eth.leaves.push(_leafOf(REDEEM_4626_HOOK, _sghoRedeemData(1)));
        eth.leaves.push(_leafOf(eth.ccipHook, _ccipData(eth, base.strategy, base.selector, 1)));
        eth.ccipLeaf = ETH_LEAF_CCIP;

        _select(base);
        base.leaves.push(_leafOf(base.ccipHook, _ccipData(base, eth.strategy, eth.selector, 1)));
        base.leaves.push(keccak256("unrelated leaf"));
        base.ccipLeaf = BASE_LEAF_CCIP;

        _proposeRoot(eth);
        _proposeRoot(base);
        _select(eth);
        _tick(IGroupAggregator(SV_AGGREGATOR).getHooksRootUpdateTimelock() + 1);
        _executeRoot(eth);
        _executeRoot(base);

        // The curator pays the CCIP fee in native on whichever chain sends
        _select(eth);
        vm.deal(operator, 10 ether);
        _select(base);
        vm.deal(operator, 10 ether);
    }

    /// @dev Pays for `updates` PPS updates of the member, at the chain's current cost. `m`'s fork is selected
    function _fundUpkeep(Member storage m, uint256 updates) internal {
        IGroupGovernor gov = IGroupGovernor(SV_GOVERNOR);
        uint256 upkeep = updates * gov.getUpkeepCostPerSingleUpdate(gov.getActivePPSOracle());
        if (upkeep > 0) {
            address upkeepToken = gov.getAddress(gov.UPKEEP_TOKEN());
            deal(upkeepToken, manager, upkeep);
            vm.startPrank(manager);
            IERC20(upkeepToken).approve(SV_AGGREGATOR, upkeep);
            IGroupAggregator(SV_AGGREGATOR).depositUpkeep(m.strategy, upkeep);
            vm.stopPrank();
        }
    }

    /// @dev Runs once both forks exist and before the vaults are created
    function _configure() internal virtual { }

    /// @dev The settings each member is created with. `m`'s fork is selected
    function _creationParams(Member storage m) internal virtual returns (IGroupAggregator.VaultCreationParams memory) {
        uint256 minStaleness = IGroupGovernor(SV_GOVERNOR).getMinStaleness();
        return IGroupAggregator.VaultCreationParams({
            asset: m.asset,
            name: string.concat("Group GHO Vault ", m.name),
            symbol: "svGHO",
            mainManager: manager,
            secondaryManagers: new address[](0),
            minUpdateInterval: 0,
            maxStaleness: minStaleness > 1 days ? minStaleness : 1 days,
            feeConfig: IGroupAggregator.FeeConfig({
                performanceFeeBps: 0, managementFeeBps: 0, recipient: makeAddr("fees")
            })
        });
    }

    /// @dev Per-member settings applied right after creation. `m`'s fork is selected
    function _afterCreate(Member storage m) internal virtual {
        // Proposed now so the expiry guard test can execute it after the 1-week timelock; other tests ignore it
        vm.prank(manager);
        IGroupStrategy(m.strategy).managePPSExpiration(IGroupStrategy.PPSExpirationAction.Propose, CADENCE);
    }

    function _initMember(Member storage m) internal {
        _select(m);
        IGroupGovernor gov = IGroupGovernor(SV_GOVERNOR);
        assertTrue(gov.hasRole(keccak256("GOVERNOR_ROLE"), GOVERNOR_ROLE_HOLDER), "role holder drift");

        // The test's validator becomes the only signer (quorum 1)
        address[] memory validators = new address[](1);
        validators[0] = vm.addr(VALIDATOR_KEY);
        vm.prank(GOVERNOR_ROLE_HOLDER);
        gov.setValidatorConfig(1, validators, new bytes[](1), 1, "");

        (m.vault, m.strategy,) = IGroupAggregator(SV_AGGREGATOR).createVault(_creationParams(m));
        vm.label(m.vault, string.concat("vault-", m.name));
        vm.label(m.strategy, string.concat("strategy-", m.name));

        m.ccipHook = address(new ApproveAndCCIPSendTokenHook(m.router));
        vm.prank(GOVERNOR_ROLE_HOLDER);
        gov.registerHook(m.ccipHook);

        // PPS updates cost upkeep where payments are on; an unfunded strategy would be paused by its first update
        _fundUpkeep(m, 1000);

        _afterCreate(m);
    }

    /*//////////////////////////////////////////////////////////////
                          VALIDATOR / GROUP HARNESS
    //////////////////////////////////////////////////////////////*/

    /// @dev Round 0 plus 10,000 GHO on Ethereum (alice) and 5,000 GHO on Base (bob)
    function _seed() internal virtual {
        _postRound();
        _deposit(eth, alice, 10_000 * UNIT);
        _deposit(base, bob, 5000 * UNIT);
    }

    /// @dev What the validators would read: idle GHO on both strategies, the sGHO position at its redeemable value,
    ///      GHO in flight, and both share supplies. Restores the selected fork
    function _state() internal returns (GroupState memory g) {
        uint256 active = vm.activeFork();
        _select(eth);
        g.idleEth = IERC20(GHO_ETH).balanceOf(eth.strategy);
        g.deployedEth = IERC4626(SGHO).convertToAssets(IERC20(SGHO).balanceOf(eth.strategy));
        g.supplyEth = IERC20(eth.vault).totalSupply();
        _select(base);
        g.idleBase = IERC20(GHO_BASE).balanceOf(base.strategy);
        g.supplyBase = IERC20(base.vault).totalSupply();
        g.inTransit = inTransit;
        vm.selectFork(active);
        vm.warp(clock);
    }

    function _nav(GroupState memory g) internal pure returns (uint256) {
        return g.idleEth + g.deployedEth + g.idleBase + g.inTransit;
    }

    function _pps(GroupState memory g) internal pure returns (uint256) {
        uint256 supply = g.supplyEth + g.supplyBase;
        return supply == 0 ? UNIT : _nav(g) * UNIT / supply;
    }

    /// @dev One group round: the same (pps, timestamp) signed for each member and relayed on its chain
    function _postRound() internal returns (uint256 pps) {
        if (clock <= lastRoundTs) _tick(1);
        pps = _pps(_state());
        _postRoundOn(eth, pps, clock);
        _postRoundOn(base, pps, clock);
        _select(eth);
        uint256 onEth = IGroupStrategy(eth.strategy).getStoredPPS();
        _select(base);
        assertEq(IGroupStrategy(base.strategy).getStoredPPS(), onEth, "both members store the same PPS");
        ++round;
    }

    /// @dev Signs (strategy, pps, ts, nonce) with the validator key and relays it through the real oracle
    function _postRoundOn(Member storage m, uint256 pps, uint256 ts) internal {
        _relayRound(m, pps, ts);
        IGroupAggregator agg = IGroupAggregator(SV_AGGREGATOR);
        assertEq(agg.getPPS(m.strategy), pps, "PPS stored");
        assertEq(agg.getLastUpdateTimestamp(m.strategy), ts, "round timestamp stored");
        assertFalse(agg.isStrategyPaused(m.strategy), "strategy not paused by the update");
        if (ts > lastRoundTs) lastRoundTs = ts;
    }

    /// @dev The relay alone, with no expectation on the outcome: the aggregator may store, skip or pause
    function _relayRound(Member storage m, uint256 pps, uint256 ts) internal {
        _relaySigned(m, pps, ts, _signRound(m, pps, ts));
    }

    /// @dev The validator's signature over (strategy, pps, ts) at the member's current oracle nonce
    function _signRound(Member storage m, uint256 pps, uint256 ts) internal returns (bytes memory) {
        _select(m);
        IGroupPpsOracle oracle = IGroupPpsOracle(IGroupGovernor(SV_GOVERNOR).getActivePPSOracle());
        bytes32 structHash = keccak256(
            abi.encodePacked(oracle.UPDATE_PPS_TYPEHASH(), m.strategy, pps, ts, oracle.noncePerStrategy(m.strategy))
        );
        (uint8 v, bytes32 r, bytes32 s) =
            vm.sign(VALIDATOR_KEY, MessageHashUtils.toTypedDataHash(oracle.domainSeparator(), structHash));
        return abi.encodePacked(r, s, v);
    }

    /// @dev Relays a signature on the member's chain, whatever it was signed for
    function _relaySigned(Member storage m, uint256 pps, uint256 ts, bytes memory signature) internal {
        _select(m);
        IGroupPpsOracle oracle = IGroupPpsOracle(IGroupGovernor(SV_GOVERNOR).getActivePPSOracle());
        bytes[][] memory proofs = new bytes[][](1);
        proofs[0] = new bytes[](1);
        proofs[0][0] = signature;
        oracle.updatePPS(
            IGroupPpsOracle.UpdatePPSArgs({
                strategies: _one(m.strategy), proofsArray: proofs, ppss: _oneUint(pps), timestamps: _oneUint(ts)
            })
        );
    }

    function _log(string memory label) internal {
        GroupState memory g = _state();
        console2.log("--", label);
        console2.log("   rounds posted / group PPS (1e18):", round, _pps(g));
        console2.log("   Ethereum idle / in sGHO (GHO):", g.idleEth / UNIT, g.deployedEth / UNIT);
        console2.log("   Base idle / in flight (GHO):", g.idleBase / UNIT, g.inTransit / UNIT);
        console2.log("   supply Ethereum / Base (shares):", g.supplyEth / UNIT, g.supplyBase / UNIT);
    }

    /*//////////////////////////////////////////////////////////////
                             CURATOR ACTIONS
    //////////////////////////////////////////////////////////////*/

    /// @dev `from` strategy bridges `amount` GHO to the `to` strategy through the real hook, Router and token pool
    function _send(Member storage from, Member storage to, uint256 amount) internal returns (Vm.Log[] memory logs) {
        _select(from);
        uint256 fee = _quote(from, to, amount);
        uint256 before = IERC20(from.asset).balanceOf(from.strategy);

        vm.recordLogs();
        _exec(from, from.ccipHook, _ccipData(from, to.strategy, to.selector, amount), from.ccipLeaf, 0, fee);
        logs = vm.getRecordedLogs();

        assertEq(before - IERC20(from.asset).balanceOf(from.strategy), amount, "GHO left the sending strategy");
        assertEq(IERC20(from.asset).allowance(from.strategy, from.router), 0, "router allowance reset");
        CcipV2Helper.Message memory s = _singleCcipSend(logs);
        assertEq(s.sender, from.strategy, "sender is the sending strategy");
        assertEq(s.tokenReceiver, to.strategy, "token receiver is the peer strategy");
        assertEq(s.destChainSelector, to.selector, "destination chain");
        assertEq(s.sourceToken, from.asset, "source token");
        assertEq(s.destToken, to.asset, "destination token");
        assertEq(s.amount, amount, "amount");
        inTransit += amount;
    }

    function _deliver(Member storage from, Member storage to, Vm.Log[] memory logs, uint256 amount) internal {
        _select(to);
        uint256 before = IERC20(to.asset).balanceOf(to.strategy);
        _select(from);
        address onRamp = ICCIPRouterRamps(from.router).getOnRamp(to.selector);
        _deliverCcip(logs, onRamp, to.fork, to.router, to.selector);
        vm.warp(clock);
        assertEq(IERC20(to.asset).balanceOf(to.strategy) - before, amount, "peer strategy credited");
        inTransit -= amount;
    }

    function _deployToSgho(uint256 amount) internal {
        _select(eth);
        uint256 minShares = IERC4626(SGHO).previewDeposit(amount);
        _exec(eth, DEPOSIT_4626_HOOK, _sghoDepositData(amount), ETH_LEAF_DEPOSIT, minShares, 0);
        assertEq(IERC20(GHO_ETH).allowance(eth.strategy, SGHO), 0, "sGHO allowance reset");
    }

    function _withdrawFromSgho(uint256 assets) internal {
        _select(eth);
        uint256 shares = IERC4626(SGHO).previewWithdraw(assets);
        uint256 before = IERC20(GHO_ETH).balanceOf(eth.strategy);
        _exec(eth, REDEEM_4626_HOOK, _sghoRedeemData(shares), ETH_LEAF_REDEEM, IERC4626(SGHO).previewRedeem(shares), 0);
        assertGe(IERC20(GHO_ETH).balanceOf(eth.strategy) - before, assets, "GHO back from sGHO");
    }

    function _exec(
        Member storage m,
        address hook,
        bytes memory data,
        uint256 leafIndex,
        uint256 minOut,
        uint256 value
    )
        internal
    {
        IGroupStrategy.ExecuteArgs memory a;
        a.hooks = _one(hook);
        a.hookCalldata = new bytes[](1);
        a.hookCalldata[0] = data;
        a.expectedAssetsOrSharesOut = _oneUint(minOut);
        a.globalProofs = new bytes32[][](1);
        a.strategyProofs = new bytes32[][](1);
        a.strategyProofs[0] = _proof(m.leaves, leafIndex);
        vm.prank(operator);
        IGroupStrategy(m.strategy).executeHooks{ value: value }(a);
    }

    /// @dev External wrapper so a test can `expectRevert` the strategy call itself (the fork must be selected)
    function execExternal(
        bool onEth,
        address hook,
        bytes calldata data,
        uint256 leafIndex,
        uint256 minOut,
        uint256 value
    )
        external
    {
        _exec(onEth ? eth : base, hook, data, leafIndex, minOut, value);
    }

    function _executeCadenceExpiry(Member storage m) internal {
        _select(m);
        vm.prank(manager);
        IGroupStrategy(m.strategy).managePPSExpiration(IGroupStrategy.PPSExpirationAction.Execute, 0);
        assertEq(IGroupStrategy(m.strategy).ppsExpiration(), CADENCE, "expiry = cadence");
    }

    /*//////////////////////////////////////////////////////////////
                               LP ACTIONS
    //////////////////////////////////////////////////////////////*/
    function _deposit(Member storage m, address who, uint256 assets) internal returns (uint256 shares) {
        _select(m);
        deal(m.asset, who, IERC20(m.asset).balanceOf(who) + assets);
        vm.startPrank(who);
        IERC20(m.asset).approve(m.vault, assets);
        shares = IERC4626(m.vault).deposit(assets, who);
        vm.stopPrank();
    }

    function _requestRedeem(Member storage m, address who, uint256 shares) internal {
        _select(m);
        vm.prank(who);
        IGroupVault(m.vault).requestRedeem(shares, who, who);
        assertEq(IGroupStrategy(m.strategy).pendingRedeemRequest(who), shares, "request recorded");
    }

    function _fulfil(Member storage m, address who, uint256 assetsOut) internal {
        _select(m);
        vm.prank(operator);
        IGroupStrategy(m.strategy).fulfillRedeemRequests(_one(who), _oneUint(assetsOut));
        assertEq(IGroupStrategy(m.strategy).claimableWithdraw(who), assetsOut, "claimable");
    }

    function _expectFulfilRevert(Member storage m, address who, uint256 assetsOut, bytes4 err) internal {
        _select(m);
        vm.prank(operator);
        vm.expectRevert(err);
        IGroupStrategy(m.strategy).fulfillRedeemRequests(_one(who), _oneUint(assetsOut));
    }

    function _claim(Member storage m, address who, uint256 assets) internal returns (uint256 received) {
        _select(m);
        uint256 before = IERC20(m.asset).balanceOf(who);
        vm.prank(who);
        IERC4626(m.vault).withdraw(assets, who, who);
        received = IERC20(m.asset).balanceOf(who) - before;
        assertEq(IGroupStrategy(m.strategy).claimableWithdraw(who), 0, "nothing left to claim");
    }

    function _expectClaimRevert(Member storage m, address who) internal {
        _select(m);
        vm.prank(who);
        vm.expectRevert();
        IERC4626(m.vault).withdraw(1, who, who);
    }

    /*//////////////////////////////////////////////////////////////
                                HELPERS
    //////////////////////////////////////////////////////////////*/
    function _tick(uint256 dt) internal {
        clock += dt;
        _warpAll();
    }

    /// @dev Selects the member's fork on the shared clock. A fork's warped time does not survive the per-test
    ///      state restore or a switch made by the relay helper, so every switch re-applies it
    function _select(Member storage m) internal {
        vm.selectFork(m.fork);
        vm.warp(clock);
    }

    function _warpAll() internal {
        uint256 active = vm.activeFork();
        _select(eth);
        _select(base);
        vm.selectFork(active);
        vm.warp(clock);
    }

    function _sghoDepositData(uint256 amount) internal pure returns (bytes memory) {
        return abi.encodePacked(bytes32(0), SGHO, GHO_ETH, amount, false);
    }

    function _sghoRedeemData(uint256 shares) internal view returns (bytes memory) {
        return abi.encodePacked(bytes32(0), SGHO, eth.strategy, shares, false);
    }

    function _ccipData(
        Member storage from,
        address receiver,
        uint64 selector,
        uint256 amount
    )
        internal
        view
        returns (bytes memory)
    {
        return abi.encodePacked(uint256(0), address(0), from.asset, amount, selector, receiver, MAX_FEE, false);
    }

    /// @dev The router's quote for the message the hook builds, on the selected fork
    function _quote(Member storage from, Member storage to, uint256 amount) internal view returns (uint256) {
        Client.EVMTokenAmount[] memory tokenAmounts = new Client.EVMTokenAmount[](1);
        tokenAmounts[0] = Client.EVMTokenAmount({ token: from.asset, amount: amount });
        return IRouterClient(from.router)
            .getFee(
                to.selector,
                Client.EVM2AnyMessage({
                    receiver: abi.encode(to.strategy),
                    data: "",
                    tokenAmounts: tokenAmounts,
                    feeToken: address(0),
                    extraArgs: Client._argsToBytes(
                        Client.GenericExtraArgsV2({ gasLimit: 0, allowOutOfOrderExecution: true })
                    )
                })
            );
    }

    function _proposeRoot(Member storage m) internal {
        _select(m);
        vm.prank(manager);
        IGroupAggregator(SV_AGGREGATOR).proposeStrategyHooksRoot(m.strategy, _root(m.leaves));
    }

    function _executeRoot(Member storage m) internal {
        _select(m);
        IGroupAggregator agg = IGroupAggregator(SV_AGGREGATOR);
        agg.executeStrategyHooksRootUpdate(m.strategy);
        assertEq(agg.getStrategyHooksRoot(m.strategy), _root(m.leaves), "root installed");
    }

    /// @dev == SuperVaultAggregator._createLeaf over the hook's own `inspect` output
    function _leafOf(address hook, bytes memory data) internal view returns (bytes32) {
        return keccak256(bytes.concat(keccak256(abi.encode(hook, IGroupHookInspect(hook).inspect(data)))));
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

    function _proof(bytes32[] memory layer, uint256 index) internal pure returns (bytes32[] memory proof) {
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

    function _one(address a) internal pure returns (address[] memory r) {
        r = new address[](1);
        r[0] = a;
    }

    function _oneUint(uint256 a) internal pure returns (uint256[] memory r) {
        r = new uint256[](1);
        r[0] = a;
    }
}

/// @title CrossChainVaultGroupEthBaseFork
/// @notice The group with fees off and no minimum interval between rounds, so each test isolates one mechanism: the
///         shared PPS, in-flight GHO, Base redemptions, a missed round and the bridge leaf
contract CrossChainVaultGroupEthBaseFork is CrossChainVaultGroupBase {
    /*//////////////////////////////////////////////////////////////
                                 TESTS
    //////////////////////////////////////////////////////////////*/

    /// @notice The whole life of the group: deposits on both chains, a bridge Base -> Ethereum with a round posted
    ///         while the GHO is in flight, deployment into sGHO, real yield, a second round that reprices both vaults
    ///         identically, and a Base redemption that waits for GHO to come back from Ethereum and is paid once
    function test_Group_FullCycle_OnePpsOnBothChains() public {
        // Round 0 and the first deposits: 10,000 GHO on Ethereum, 5,000 GHO on Base
        _postRound();
        assertEq(_deposit(eth, alice, 10_000 * UNIT), 10_000 * UNIT, "alice 1:1");
        assertEq(_deposit(base, bob, 5000 * UNIT), 5000 * UNIT, "bob 1:1");
        _log("after first deposits");

        // The curator moves 4,000 GHO from Base to Ethereum. While it is in flight a round is posted
        Vm.Log[] memory toEth = _send(base, eth, 4000 * UNIT);
        GroupState memory g = _state();
        assertEq(g.idleBase, 1000 * UNIT, "GHO left Base");
        assertEq(g.idleEth, 10_000 * UNIT, "GHO not on Ethereum yet");
        assertEq(g.inTransit, 4000 * UNIT, "tracked in flight");
        assertEq(_postRound(), UNIT, "in-flight GHO counted once: PPS stays 1.00");
        _log("round posted with GHO in flight");

        // Both members price deposits the same during the flight
        assertEq(_deposit(base, carol, 1000 * UNIT), 1000 * UNIT, "Base mints at the group PPS");
        assertEq(_deposit(eth, dave, 1000 * UNIT), 1000 * UNIT, "Ethereum mints at the group PPS");

        _deliver(base, eth, toEth, 4000 * UNIT);
        g = _state();
        assertEq(g.inTransit, 0, "nothing in flight");
        assertEq(g.idleEth, 15_000 * UNIT, "Ethereum credited");
        assertEq(_pps(g), UNIT, "arrival does not move the PPS");

        // Ethereum deploys 14,500 GHO into sGHO and earns for 12 hours
        _deployToSgho(14_500 * UNIT);
        g = _state();
        assertEq(g.idleEth, 500 * UNIT, "deployed");
        assertApproxEqAbs(g.deployedEth, 14_500 * UNIT, 2, "sGHO position valued at cost");
        _tick(12 hours);
        uint256 yield = _state().deployedEth - g.deployedEth;
        assertGt(yield, 0, "sGHO accrued");

        // Round 2 carries the yield to BOTH chains, although only Ethereum earned it
        uint256 pps2 = _postRound();
        assertGt(pps2, UNIT, "group PPS rose");
        assertApproxEqAbs(pps2, UNIT + yield * UNIT / (17_000 * UNIT), 1, "yield spread over the whole group supply");
        _log("after sGHO yield");

        uint256 erinShares = _deposit(base, erin, 1100 * UNIT);
        uint256 frankShares = _deposit(eth, frank, 1100 * UNIT);
        assertEq(erinShares, frankShares, "same GHO buys the same shares on either chain");
        assertLt(erinShares, 1100 * UNIT, "priced above 1.00");

        // Bob redeems all 5,000 Base shares. Base holds 3,100 GHO: the request has to wait
        _requestRedeem(base, bob, 5000 * UNIT);
        uint256 owed = 5000 * UNIT * pps2 / UNIT;
        assertGt(owed, _state().idleBase, "Base alone cannot pay");
        _expectFulfilRevert(base, bob, owed, IGroupStrategy.INSUFFICIENT_LIQUIDITY.selector);

        // The curator pulls 1,000 GHO out of sGHO and sends 2,500 GHO back to Base
        _withdrawFromSgho(1000 * UNIT);
        Vm.Log[] memory toBase = _send(eth, base, 2500 * UNIT);
        uint256 pps3 = _postRound();
        assertGe(pps3, pps2, "bridging back does not lower the PPS");
        owed = 5000 * UNIT * pps3 / UNIT;
        _expectFulfilRevert(base, bob, owed, IGroupStrategy.INSUFFICIENT_LIQUIDITY.selector);
        assertEq(IGroupStrategy(base.strategy).pendingRedeemRequest(bob), 5000 * UNIT, "still pending in flight");
        _log("return bridge in flight");

        _deliver(eth, base, toBase, 2500 * UNIT);
        uint256 navBefore = _nav(_state());
        _fulfil(base, bob, owed);
        assertEq(IGroupStrategy(base.strategy).pendingRedeemRequest(bob), 0, "request closed");
        assertEq(_claim(base, bob, owed), owed, "bob paid at the group PPS");
        _expectClaimRevert(base, bob);

        // The payment left the group NAV once, and the remaining holders keep their price
        g = _state();
        assertApproxEqAbs(_nav(g), navBefore - owed, 2, "NAV fell by exactly the payment");
        assertEq(g.supplyBase, 1000 * UNIT + erinShares, "bob's shares burned");
        assertApproxEqAbs(_pps(g), pps3, 2, "PPS unchanged by the redemption");
        _log("after the Base redemption");
    }

    /// @notice A bridge in each direction with rounds posted while GHO is in flight. Counting the in-flight amount
    ///         once keeps the PPS at 1.00; leaving it out would understate it, and both vaults would mint too many
    ///         shares until the GHO landed
    function test_Group_InTransit_CountedOnce() public {
        _seed();

        Vm.Log[] memory toEth = _send(base, eth, 3000 * UNIT);
        Vm.Log[] memory toBase = _send(eth, base, 2000 * UNIT);
        GroupState memory g = _state();
        assertEq(g.inTransit, 5000 * UNIT, "both sends in flight");
        assertEq(_nav(g), 15_000 * UNIT, "NAV whole with in-flight GHO counted once");
        uint256 naive = (g.idleEth + g.deployedEth + g.idleBase) * UNIT / (g.supplyEth + g.supplyBase);
        assertEq(naive, 10_000 * UNIT * UNIT / (15_000 * UNIT), "without the in-flight ledger the PPS would be 0.666");

        assertEq(_postRound(), UNIT, "round with both in flight");
        assertEq(_deposit(eth, carol, 300 * UNIT), 300 * UNIT, "Ethereum still mints 1:1");
        assertEq(_deposit(base, dave, 300 * UNIT), 300 * UNIT, "Base still mints 1:1");

        // One leg lands, the other is still in flight
        _deliver(base, eth, toEth, 3000 * UNIT);
        assertEq(_state().inTransit, 2000 * UNIT, "one leg left");
        assertEq(_postRound(), UNIT, "half-delivered: PPS still 1.00");

        _deliver(eth, base, toBase, 2000 * UNIT);
        g = _state();
        assertEq(g.inTransit, 0, "nothing in flight");
        assertEq(g.idleEth, 10_000 * UNIT + 300 * UNIT + 3000 * UNIT - 2000 * UNIT, "Ethereum balance");
        assertEq(g.idleBase, 5000 * UNIT + 300 * UNIT - 3000 * UNIT + 2000 * UNIT, "Base balance");
        assertEq(_postRound(), UNIT, "delivered: PPS still 1.00, nothing counted twice");
    }

    /// @notice Base redemption, path 1: Base holds enough GHO. The request is fulfilled locally at the group PPS and
    ///         claimed once
    function test_Group_BaseRedemption_PaidFromLocalGho() public {
        _seed();
        _requestRedeem(base, bob, 2000 * UNIT);
        uint256 ethBefore = _state().idleEth;

        _fulfil(base, bob, 2000 * UNIT);
        assertEq(_claim(base, bob, 2000 * UNIT), 2000 * UNIT, "paid 1:1");
        _expectClaimRevert(base, bob);

        GroupState memory g = _state();
        assertEq(g.idleEth, ethBefore, "Ethereum untouched");
        assertEq(g.idleBase, 3000 * UNIT, "paid from Base");
        assertEq(g.supplyBase, 3000 * UNIT, "shares burned");
        assertEq(_postRound(), UNIT, "PPS unchanged");
    }

    /// @notice Base redemption, path 2: Base is short because the GHO was bridged to Ethereum. The request stays
    ///         pending through the return flight and is paid once it lands
    function test_Group_BaseRedemption_WaitsForReturnBridge() public {
        _seed();
        _deliver(base, eth, _send(base, eth, 4500 * UNIT), 4500 * UNIT);
        _postRound();

        _requestRedeem(base, bob, 2000 * UNIT);
        _expectFulfilRevert(base, bob, 2000 * UNIT, IGroupStrategy.INSUFFICIENT_LIQUIDITY.selector);

        Vm.Log[] memory toBase = _send(eth, base, 1500 * UNIT);
        _postRound();
        _expectFulfilRevert(base, bob, 2000 * UNIT, IGroupStrategy.INSUFFICIENT_LIQUIDITY.selector);
        assertEq(IGroupStrategy(base.strategy).pendingRedeemRequest(bob), 2000 * UNIT, "pending during the flight");
        assertEq(IGroupStrategy(base.strategy).claimableWithdraw(bob), 0, "nothing claimable yet");

        _deliver(eth, base, toBase, 1500 * UNIT);
        _fulfil(base, bob, 2000 * UNIT);
        assertEq(_claim(base, bob, 2000 * UNIT), 2000 * UNIT, "paid after arrival");
        _expectClaimRevert(base, bob);
        assertEq(_state().idleBase, 0, "Base paid out everything it held");
    }

    /// @notice Base redemption, path 3: the GHO has arrived but Base missed the current round. With each member's
    ///         PPS expiry set to the round cadence, Base refuses to price until its round is posted, then pays at
    ///         the group PPS. Ethereum, which has the round, keeps working
    /// @dev The guard is configuration only (`ppsExpiration` = cadence, rounds signed at their scheduled time). It
    ///      also closes new redeem requests on the lagging member, which is asserted below
    function test_Group_BaseRedemption_FundsArrivedButRoundMissing_StaysPending() public {
        _tick(1 weeks + 1);
        _executeCadenceExpiry(eth);
        _executeCadenceExpiry(base);

        _seed();
        _deliver(base, eth, _send(base, eth, 4500 * UNIT), 4500 * UNIT);
        _requestRedeem(base, bob, 2000 * UNIT);
        _deliver(eth, base, _send(eth, base, 1500 * UNIT), 1500 * UNIT);
        assertEq(_state().idleBase, 2000 * UNIT, "the GHO is on Base");

        // Next scheduled round: 10% yield on Ethereum (labelled deal), posted on Ethereum only
        _select(eth);
        deal(GHO_ETH, eth.strategy, IERC20(GHO_ETH).balanceOf(eth.strategy) + 1500 * UNIT);
        _tick(CADENCE);
        uint256 pps = _pps(_state());
        assertEq(pps, 11 * UNIT / 10, "group PPS 1.10");
        _postRoundOn(eth, pps, clock);
        _tick(10 minutes);

        // Base has the GHO but not the round: fulfilment, deposits and new requests are all refused
        _expectFulfilRevert(base, bob, 2000 * UNIT, IGroupStrategy.PPS_EXPIRED.selector);
        deal(GHO_BASE, carol, 100 * UNIT);
        vm.startPrank(carol);
        IERC20(GHO_BASE).approve(base.vault, 100 * UNIT);
        vm.expectRevert(IGroupStrategy.PPS_EXPIRED.selector);
        IERC4626(base.vault).deposit(100 * UNIT, carol);
        vm.stopPrank();
        vm.prank(bob);
        vm.expectRevert(IGroupStrategy.PPS_EXPIRED.selector);
        IGroupVault(base.vault).requestRedeem(1 * UNIT, bob, bob);
        assertEq(IGroupStrategy(base.strategy).pendingRedeemRequest(bob), 2000 * UNIT, "still pending");

        // Ethereum prices at the new round meanwhile
        assertEq(_deposit(eth, dave, 110 * UNIT), 100 * UNIT, "Ethereum on 1.10");

        // Base posts the same round late: the request is now worth 2,200 GHO, Base holds 2,000, so it keeps waiting
        _postRoundOn(base, pps, clock - 10 minutes);
        assertEq(IGroupStrategy(base.strategy).getStoredPPS(), pps, "Base on the round");
        _expectFulfilRevert(base, bob, 2200 * UNIT, IGroupStrategy.INSUFFICIENT_LIQUIDITY.selector);

        // Top-up from Ethereum, then one payment at the group PPS
        _deliver(eth, base, _send(eth, base, 200 * UNIT), 200 * UNIT);
        _fulfil(base, bob, 2200 * UNIT);
        assertEq(_claim(base, bob, 2200 * UNIT), 2200 * UNIT, "2,000 shares paid 2,200 GHO");
        _expectClaimRevert(base, bob);
    }

    /// @notice What happens WITHOUT the expiry guard: with the deployed default (1 day), a member that missed a round
    ///         keeps pricing at the previous one and is not flagged stale. The same GHO buys more shares on Base
    ///         than on Ethereum until Base catches up
    function test_Group_MissedRound_DefaultExpiry_PricesAtPreviousRound() public {
        _seed();
        _select(eth);
        deal(GHO_ETH, eth.strategy, IERC20(GHO_ETH).balanceOf(eth.strategy) + 1500 * UNIT);
        _tick(CADENCE);
        uint256 pps = _pps(_state());
        assertEq(pps, 11 * UNIT / 10, "group PPS 1.10");
        _postRoundOn(eth, pps, clock);
        _tick(10 minutes);

        _select(base);
        assertEq(IGroupStrategy(base.strategy).ppsExpiration(), 1 days, "default expiry");
        assertFalse(IGroupAggregator(SV_AGGREGATOR).isPPSStale(base.strategy), "not flagged stale");
        assertEq(IGroupStrategy(base.strategy).getStoredPPS(), UNIT, "Base still on the previous round");

        assertEq(_deposit(eth, carol, 110 * UNIT), 100 * UNIT, "Ethereum: 110 GHO -> 100 shares");
        assertEq(_deposit(base, dave, 110 * UNIT), 110 * UNIT, "Base: 110 GHO -> 110 shares (10 too many)");

        // Catching up restores one price
        _postRoundOn(base, pps, clock - 10 minutes);
        assertEq(_deposit(base, erin, 110 * UNIT), 100 * UNIT, "Base back on the group PPS");
    }

    /// @notice The bridge leaf names the peer strategy and its chain: the curator cannot send GHO anywhere else
    function test_Group_Bridge_OnlyToThePeerStrategy() public {
        _seed();
        _select(base);
        bytes memory toStranger = _ccipData(base, makeAddr("stranger"), eth.selector, 1000 * UNIT);
        vm.expectRevert(IGroupStrategy.HOOK_VALIDATION_FAILED.selector);
        this.execExternal(false, base.ccipHook, toStranger, base.ccipLeaf, 0, MAX_FEE);

        bytes memory toOtherChain = _ccipData(base, eth.strategy, 4_949_039_107_694_359_620, 1000 * UNIT);
        vm.expectRevert(IGroupStrategy.HOOK_VALIDATION_FAILED.selector);
        this.execExternal(false, base.ccipHook, toOtherChain, base.ccipLeaf, 0, MAX_FEE);

        assertEq(IERC20(GHO_BASE).balanceOf(base.strategy), 5000 * UNIT, "nothing left Base");
    }
}
