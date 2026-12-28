// SPDX-License-Identifier: Apache-2.0
pragma solidity 0.8.30;

import { IEntryPoint } from "@ERC4337/account-abstraction/contracts/interfaces/IEntryPoint.sol";
import { IPaymaster } from "@ERC4337/account-abstraction/contracts/interfaces/IPaymaster.sol";
import { PackedUserOperation } from "modulekit/external/ERC4337.sol";
import { AccessControl } from "@openzeppelin/contracts/access/AccessControl.sol";
import { BasePaymaster } from "../vendor/account-abstraction/BasePaymaster.sol";
import { ISuperSponsorshipPaymaster } from "../interfaces/ISuperSponsorshipPaymaster.sol";
import { ISuperVaultAggregator } from "../interfaces/ISuperVaultAggregator.sol";

/// @title SuperSponsorshipPaymaster
/// @author Superform Labs
/// @notice Paymaster with per-strategy gas sponsorship budgets.
///         Anyone may fund a strategy's budget (a vault manager at creation, treasury, a keeper
///         topping up), FUNDING_ROLE moves already-deposited balance between buckets and
///         withdraws, and gas costs are debited from the relevant strategy's budget.
///
/// @dev Funding is permissionless because adding ETH to a budget can only ever benefit that
///      strategy: the budget is spendable solely by UserOps from the strategy's allowed sender,
///      which the SuperVaultExecutor further gates by that strategy's own session keys. A
///      third-party funder cannot reclaim WHAT THEY SENT: a budget exits only via FUNDING_ROLE
///      (`withdrawStrategyFunds`, to any recipient) or the strategy's PRIMARY MANAGER
///      (`withdrawStrategyFundsAsManager`, to themselves). The primary manager can therefore reclaim
///      the whole remaining budget — including donor/treasury top-ups — to wind the strategy down.
///      That is intended: the manager already controls where the budget is spent (allowed sender +
///      session keys), so a donor is trusting that manager when they fund.
///
/// @dev Accounting model (pre-charge / refund):
///      - `_validatePaymasterUserOp` reserves `maxCost` from the strategy balance upfront,
///        preventing over-commitment when multiple UserOps target the same strategy in a bundle.
///      - `_postOp` debits `actualGasCost` plus an upper bound of the gas the EntryPoint charges
///        after postOp returns (postOp limit, unused-gas penalty bound, `postOpGasOverhead`), caps it
///        to `maxCost`, and refunds the rest to the strategy balance. A strategy is therefore always
///        debited at least what its UserOp takes from the shared deposit, whatever gas price it picks.
///      - If `_postOp` runs out of gas, the EntryPoint rolls its changes back and charges the deposit
///        without calling it again; the full `maxCost` reserved at validation then stays debited.
contract SuperSponsorshipPaymaster is BasePaymaster, AccessControl, ISuperSponsorshipPaymaster {
    /*//////////////////////////////////////////////////////////////
                              CONSTANTS
    //////////////////////////////////////////////////////////////*/
    bytes32 public constant FUNDING_ROLE = keccak256("FUNDING_ROLE");
    bytes32 public constant MANAGER_ROLE = keccak256("MANAGER_ROLE");

    // deployment version
    uint256 public constant VERSION = 8;

    /// @notice Initial value of `maxGasPerOp`, the UserOp gas cap applied when a strategy has no explicit
    ///         maxSingleOpCost. 3M covers keeper ops (mainnet keepers use < 1.1M in total limits) with headroom.
    uint256 public constant DEFAULT_MAX_GAS = 3_000_000;

    /// @notice Upper bound for `setMaxGasPerOp`, so a compromised admin cannot lift the cap arbitrarily.
    uint256 public constant MAX_GAS_PER_OP_LIMIT = 15_000_000;

    /// @notice Canonical SuperVaultExecutor address, identical on every chain (CREATE2).
    ///         Applied automatically the first time a strategy is funded, unless a manager has
    ///         already configured that strategy's sender. After that, only setAllowedSender
    ///         changes it, so a manager's explicit reset to address(0) is never undone by funding.
    address public constant DEFAULT_ALLOWED_SENDER = 0x183e3171EEf801cE2A29FD48B3b21188f241875d;

    /// @notice Expected selector for SuperVaultExecutor.executeFromEntryPoint(address, bytes) = 0x4fb2fbd5
    bytes4 internal constant EXECUTE_FROM_ENTRYPOINT_SELECTOR = 0x4fb2fbd5;

    /// @notice Minimum callData length for a valid executeFromEntryPoint UserOp.
    ///         Layout: [0:4] selector, [4:36] strategy address
    uint256 internal constant MIN_CALLDATA_LENGTH = 36;

    /// @notice Offsets into paymasterAndData.
    ///         Layout: [0:20] paymaster, [20:36] verificationGasLimit, [36:52] postOpGasLimit, [52:72] strategy
    uint256 internal constant PAYMASTER_VERIFICATION_GAS_OFFSET = 20;
    uint256 internal constant PAYMASTER_POST_OP_GAS_OFFSET = 36;
    uint256 internal constant STRATEGY_DATA_OFFSET = 52;

    /// @notice EntryPoint v0.7 charges this percentage of unused execution gas
    ///         (`callGasLimit + paymasterPostOpGasLimit - executionGasUsed`) after `postOp` returns.
    uint256 internal constant UNUSED_GAS_PENALTY_PERCENT = 10;

    /// @notice Minimum slack, in gas units, for the EntryPoint's own bookkeeping around the postOp call
    ///         (call overhead, context copy, event emission) that no UserOp gas limit bounds. The postOp call
    ///         itself is covered by `paymasterPostOpGasLimit`; the sender-inflatable part of the bookkeeping
    ///         (memory expansion) is ~1.5k even with 1 MB of callData, and the bound holds with zero slack in
    ///         the fuzz suite, so 10k is a conservative floor.
    uint256 public constant MIN_POST_OP_OVERHEAD = 10_000;

    /// @notice Maximum allowed gas overhead to prevent a compromised admin from setting an
    ///         astronomically high value that would cause every _postOp to cap at maxCost.
    uint256 public constant MAX_POST_OP_GAS_OVERHEAD = 500_000;

    /*//////////////////////////////////////////////////////////////
                                STATE
    //////////////////////////////////////////////////////////////*/

    mapping(address strategy => StrategyBudget) internal _budgets;

    /// @notice Per-strategy allowed sender. Must be set (non-zero) for UserOps to be accepted (default-deny).
    mapping(address strategy => address) public allowedSender;

    /// @notice Whether a strategy's sender has ever been set, by a manager or by first funding.
    /// @dev Distinguishes "never configured" from "a manager deliberately reset it to address(0)".
    ///      Only the former lets fundStrategy apply DEFAULT_ALLOWED_SENDER, so the reset-to-zero
    ///      block cannot be re-armed by a stranger sending 1 wei.
    mapping(address strategy => bool) public senderInitialized;

    /// @notice Sum of all strategy balances
    uint256 public totalAllocated;

    /// @notice Gas units of EntryPoint bookkeeping slack added on top of the bounded postOp charge.
    /// @dev `_postOp` debits an upper bound of everything the EntryPoint charges after it returns:
    ///      the full `paymasterPostOpGasLimit`, the unused-gas penalty bound, and this slack. See
    ///      `_maxUntrackedGas`.
    uint256 public postOpGasOverhead;

    /// @notice Global pause flag
    bool public globalPaused;

    /// @notice Admin-set gas cap (sum of all five UserOp gas limits) for strategies without maxSingleOpCost.
    ///         0 (never set, or reset) means DEFAULT_MAX_GAS applies; read the cap in force via `maxGasPerOp()`.
    /// @dev Appended after the VERSION 7 layout (slot 7) so existing slots keep their positions.
    uint256 internal _maxGasPerOp;

    /// @notice SuperVaultAggregator used to authorize a strategy's primary manager for self-withdrawal.
    /// @dev Immutable and environment-specific (the aggregator has a different address on staging than prod),
    ///      so it is passed at construction rather than hardcoded. Only `withdrawStrategyFundsAsManager`
    ///      reads it; a misconfigured address fails that call closed (no manager can withdraw) and never
    ///      affects funding, sponsorship, or the FUNDING_ROLE withdrawal path.
    ISuperVaultAggregator public immutable SUPER_VAULT_AGGREGATOR;

    /*//////////////////////////////////////////////////////////////
                            CONSTRUCTOR
    //////////////////////////////////////////////////////////////*/

    /// @param entryPoint_ The ERC-4337 EntryPoint contract
    /// @param admin_ Initial admin granted DEFAULT_ADMIN_ROLE, FUNDING_ROLE, and MANAGER_ROLE
    /// @param aggregator_ The SuperVaultAggregator that resolves a strategy's primary manager
    constructor(IEntryPoint entryPoint_, address admin_, address aggregator_) payable BasePaymaster(entryPoint_) {
        if (admin_ == address(0)) revert ZERO_ADDRESS();
        if (aggregator_ == address(0)) revert ZERO_ADDRESS();
        _grantRole(DEFAULT_ADMIN_ROLE, admin_);
        _grantRole(FUNDING_ROLE, admin_);
        _grantRole(MANAGER_ROLE, admin_);

        SUPER_VAULT_AGGREGATOR = ISuperVaultAggregator(aggregator_);
        postOpGasOverhead = MIN_POST_OP_OVERHEAD;
    }

    /*//////////////////////////////////////////////////////////////
            FUNDING (fundStrategy: anyone; credit/withdraw: FUNDING_ROLE)
    //////////////////////////////////////////////////////////////*/

    /// @inheritdoc ISuperSponsorshipPaymaster
    function fundStrategy(address strategy) external payable {
        if (strategy == address(0)) revert ZERO_ADDRESS();
        if (msg.value == 0) revert ZERO_AMOUNT();

        _budgets[strategy].balance += msg.value;
        totalAllocated += msg.value;

        _applyDefaultSenderIfNeverConfigured(strategy);

        // Deposit to EntryPoint so the paymaster has sufficient deposit for UserOps
        entryPoint.depositTo{ value: msg.value }(address(this));

        emit StrategyFunded(strategy, msg.value);
    }

    /// @inheritdoc ISuperSponsorshipPaymaster
    function creditStrategy(address strategy, uint256 amount) external onlyRole(FUNDING_ROLE) {
        if (strategy == address(0)) revert ZERO_ADDRESS();
        if (amount == 0) revert ZERO_AMOUNT();
        if (amount > unallocatedBalance()) revert INSUFFICIENT_UNALLOCATED_BALANCE();

        _budgets[strategy].balance += amount;
        totalAllocated += amount;

        // Same rule as fundStrategy. FUNDING_ROLE and MANAGER_ROLE are held by different
        // governance accounts after role transfer, so a credit must not leave the budget unusable
        // until a second account acts.
        _applyDefaultSenderIfNeverConfigured(strategy);

        emit StrategyCredited(strategy, amount);
    }

    /// @dev First funding or credit of a never-configured strategy: apply the canonical executor
    ///      as sender so a freshly created vault can execute without a separate MANAGER_ROLE
    ///      transaction. Never touches a strategy a manager has configured, including one
    ///      deliberately reset to address(0) as a block.
    function _applyDefaultSenderIfNeverConfigured(address strategy) internal {
        if (senderInitialized[strategy]) return;
        senderInitialized[strategy] = true;
        allowedSender[strategy] = DEFAULT_ALLOWED_SENDER;
        emit AllowedSenderSet(strategy, DEFAULT_ALLOWED_SENDER);
    }

    /// @inheritdoc ISuperSponsorshipPaymaster
    function withdrawStrategyFunds(address strategy, address to, uint256 amount) external onlyRole(FUNDING_ROLE) {
        if (to == address(0)) revert ZERO_ADDRESS();
        if (amount == 0) revert ZERO_AMOUNT();
        if (amount > _budgets[strategy].balance) revert WITHDRAW_EXCEEDS_BALANCE();
        if (amount > entryPoint.balanceOf(address(this))) revert INSUFFICIENT_ENTRYPOINT_DEPOSIT();

        _budgets[strategy].balance -= amount;
        totalAllocated -= amount;

        entryPoint.withdrawTo(payable(to), amount);

        emit StrategyWithdrawn(strategy, to, amount);
    }

    /// @inheritdoc ISuperSponsorshipPaymaster
    /// @dev Permissionless funding (anyone can top up) is matched by a manager-gated exit: the strategy's
    ///      primary manager can reclaim its remaining gas budget to themselves so a vault can wind down
    ///      without waiting on FUNDING_ROLE. Authority is the SuperVaultAggregator's `isMainManager`, the
    ///      same check SuperVaultExecutor uses; funds go to the verified caller (never an arbitrary address),
    ///      so a non-manager cannot redirect them. Donors/keepers who funded do not get refunds by design —
    ///      the budget belongs to the strategy and exits only to its primary manager. Checks-effects-
    ///      interactions: balances are updated before the EntryPoint withdrawal.
    ///
    ///      Deliberately immediate and without a cancel-on-handover timelock (unlike the aggregator's upkeep
    ///      withdrawal). An outgoing manager can front-run a `changePrimaryManager` to drain the budget, but
    ///      that is bounded by the remaining gas-only budget and is economically equivalent to the manager's
    ///      pre-existing power to burn it through legitimate UserOps while still in office — so the budget does
    ///      NOT transition to a new manager the way upkeep does, by design.
    ///
    ///      Gated on `globalPaused` so a `reconcile()` desync freeze also halts this untrusted exit; the
    ///      authorizing aggregator is an immutable, fail-closed dependency (a wrong/migrated address only
    ///      disables this path, never funding, sponsorship, or the FUNDING_ROLE withdrawal).
    function withdrawStrategyFundsAsManager(address strategy, uint256 amount) external {
        if (strategy == address(0)) revert ZERO_ADDRESS();
        if (amount == 0) revert ZERO_AMOUNT();
        // Respect the reconcile() freeze. When totalAllocated drifts above the real EntryPoint deposit,
        // reconcile() snaps totalAllocated down but leaves per-strategy balances inflated and sets
        // globalPaused. Unlike the FUNDING_ROLE path (trusted governance that coordinates the budget fix),
        // this is an untrusted first-come exit, so it must not let a manager realize an inflated balance and
        // socialize the shortfall onto strategies that withdraw later.
        if (globalPaused) revert GLOBAL_PAUSED();
        if (!SUPER_VAULT_AGGREGATOR.isMainManager(msg.sender, strategy)) revert NOT_PRIMARY_MANAGER();
        if (amount > _budgets[strategy].balance) revert WITHDRAW_EXCEEDS_BALANCE();
        if (amount > entryPoint.balanceOf(address(this))) revert INSUFFICIENT_ENTRYPOINT_DEPOSIT();

        _budgets[strategy].balance -= amount;
        totalAllocated -= amount;

        entryPoint.withdrawTo(payable(msg.sender), amount);

        emit StrategyWithdrawnByManager(strategy, msg.sender, amount);
    }

    /*//////////////////////////////////////////////////////////////
                        MANAGEMENT (MANAGER_ROLE)
    //////////////////////////////////////////////////////////////*/

    /// @inheritdoc ISuperSponsorshipPaymaster
    function setMaxSingleOpCost(address strategy, uint128 maxCost) external onlyRole(MANAGER_ROLE) {
        if (strategy == address(0)) revert ZERO_ADDRESS();
        _budgets[strategy].maxSingleOpCost = maxCost;
        emit MaxSingleOpCostSet(strategy, maxCost);
    }

    /// @inheritdoc ISuperSponsorshipPaymaster
    function pauseStrategy(address strategy) external onlyRole(MANAGER_ROLE) {
        if (strategy == address(0)) revert ZERO_ADDRESS();
        if (_budgets[strategy].paused) return;
        _budgets[strategy].paused = true;
        emit StrategyPaused(strategy);
    }

    /// @inheritdoc ISuperSponsorshipPaymaster
    function unpauseStrategy(address strategy) external onlyRole(MANAGER_ROLE) {
        if (strategy == address(0)) revert ZERO_ADDRESS();
        if (!_budgets[strategy].paused) return;
        _budgets[strategy].paused = false;
        emit StrategyUnpaused(strategy);
    }

    /// @inheritdoc ISuperSponsorshipPaymaster
    function setAllowedSender(address strategy, address sender) external onlyRole(MANAGER_ROLE) {
        if (strategy == address(0)) revert ZERO_ADDRESS();
        // A manager's choice is final with respect to funding: once set here, even to address(0),
        // fundStrategy will not apply the default over it.
        senderInitialized[strategy] = true;
        allowedSender[strategy] = sender;
        emit AllowedSenderSet(strategy, sender);
    }

    /*//////////////////////////////////////////////////////////////
                        ADMIN (DEFAULT_ADMIN_ROLE)
    //////////////////////////////////////////////////////////////*/

    /// @inheritdoc ISuperSponsorshipPaymaster
    function setPostOpGasOverhead(uint256 overhead) external onlyRole(DEFAULT_ADMIN_ROLE) {
        if (overhead < MIN_POST_OP_OVERHEAD) revert POST_OP_OVERHEAD_BELOW_MINIMUM();
        if (overhead > MAX_POST_OP_GAS_OVERHEAD) revert EXCEEDS_MAX_POST_OP_OVERHEAD();
        postOpGasOverhead = overhead;
        emit PostOpGasOverheadSet(overhead);
    }

    /// @inheritdoc ISuperSponsorshipPaymaster
    /// @dev `maxGas = 0` resets to DEFAULT_MAX_GAS.
    function setMaxGasPerOp(uint256 maxGas) external onlyRole(DEFAULT_ADMIN_ROLE) {
        if (maxGas > MAX_GAS_PER_OP_LIMIT) revert INVALID_MAX_GAS_PER_OP();
        _maxGasPerOp = maxGas;
        emit MaxGasPerOpSet(maxGas);
    }

    /// @inheritdoc ISuperSponsorshipPaymaster
    function setGlobalPause(bool paused) external onlyRole(DEFAULT_ADMIN_ROLE) {
        if (globalPaused == paused) return;
        globalPaused = paused;
        emit GlobalPauseSet(paused);
    }

    /// @inheritdoc ISuperSponsorshipPaymaster
    function sweepETH(address to) external onlyRole(DEFAULT_ADMIN_ROLE) {
        if (to == address(0)) revert ZERO_ADDRESS();
        uint256 bal = address(this).balance;
        if (bal == 0) return;
        bool success;
        /// @solidity memory-safe-assembly
        assembly {
            success := call(gas(), to, bal, 0, 0, 0, 0)
        }
        if (!success) revert ETH_TRANSFER_FAILED();
        emit ETHSwept(to, bal);
    }

    /// @inheritdoc ISuperSponsorshipPaymaster
    /// @dev `_postOp` debits an upper bound of the EntryPoint charge, so UserOps can only leave the
    ///      deposit ABOVE `totalAllocated` (the over-debit becomes unallocated balance that
    ///      FUNDING_ROLE can credit back). The deposit can still fall below `totalAllocated` through
    ///      out-of-band paths (e.g. a pre-v8 deployment's history, or EntryPoint behaviour changes).
    ///      This function corrects such drift by snapping `totalAllocated` down to the actual
    ///      deposit value and auto-pauses the paymaster to prevent UserOps from validating against
    ///      stale budgets.
    ///
    ///      **Note**: Individual strategy balances are NOT modified. Admin must adjust budgets
    ///      separately and then call `setGlobalPause(false)` to resume operations.
    function reconcile() external onlyRole(DEFAULT_ADMIN_ROLE) {
        uint256 deposit = entryPoint.balanceOf(address(this));
        if (totalAllocated > deposit) {
            uint256 drift = totalAllocated - deposit;
            totalAllocated = deposit;

            // Auto-pause to prevent UserOps against desynchronized budgets
            globalPaused = true;
            emit GlobalPauseSet(true);

            emit Reconciled(drift);
        }
    }

    /// @inheritdoc ISuperSponsorshipPaymaster
    /// @dev Bypasses per-strategy accounting. Use when `withdrawStrategyFunds` fails because the
    ///      real EntryPoint deposit is below the internal `totalAllocated` due to accounting drift.
    ///      Reduces `totalAllocated` by the withdrawn amount (capped at current value to prevent
    ///      underflow). Does NOT adjust individual strategy balances — call `reconcile()` or adjust
    ///      budgets manually after using this function.
    function emergencyWithdrawFromEntryPoint(address to, uint256 amount) external onlyRole(DEFAULT_ADMIN_ROLE) {
        if (to == address(0)) revert ZERO_ADDRESS();
        if (amount == 0) revert ZERO_AMOUNT();

        if (amount >= totalAllocated) {
            totalAllocated = 0;
        } else {
            totalAllocated -= amount;
        }

        entryPoint.withdrawTo(payable(to), amount);
        emit EmergencyWithdrawn(to, amount);
    }

    /*//////////////////////////////////////////////////////////////
                            VIEW FUNCTIONS
    //////////////////////////////////////////////////////////////*/

    /// @inheritdoc ISuperSponsorshipPaymaster
    function maxGasPerOp() public view returns (uint256) {
        uint256 maxGas = _maxGasPerOp;
        return maxGas == 0 ? DEFAULT_MAX_GAS : maxGas;
    }

    /// @inheritdoc ISuperSponsorshipPaymaster
    function getStrategyBudget(address strategy) external view returns (StrategyBudget memory) {
        return _budgets[strategy];
    }

    /// @inheritdoc ISuperSponsorshipPaymaster
    function unallocatedBalance() public view returns (uint256) {
        uint256 deposit = entryPoint.balanceOf(address(this));
        if (deposit <= totalAllocated) return 0;
        return deposit - totalAllocated;
    }

    /*//////////////////////////////////////////////////////////////
                        INTERNAL OVERRIDES
    //////////////////////////////////////////////////////////////*/

    /// @dev Validates the UserOp against the strategy's sponsorship budget and pre-charges maxCost.
    ///      Strategy address is encoded in paymasterAndData[52:72].
    ///
    ///      Pre-charge model: The full `maxCost` is reserved (debited) from the strategy balance
    ///      during validation. This prevents over-commitment when the EntryPoint validates multiple
    ///      UserOps targeting the same strategy within a single bundle (all validations run before
    ///      any execution). The excess is refunded in `_postOp` after the actual cost is known.
    function _validatePaymasterUserOp(
        PackedUserOperation calldata userOp,
        bytes32,
        /* userOpHash */
        uint256 maxCost
    )
        internal
        virtual
        override
        returns (bytes memory context, uint256 validationData)
    {
        if (globalPaused) revert GLOBAL_PAUSED();

        address strategy = address(bytes20(userOp.paymasterAndData[STRATEGY_DATA_OFFSET:STRATEGY_DATA_OFFSET + 20]));

        // Sender restriction: per-strategy sender must be set (default-deny).
        // Strategies without an allowedSender reject all UserOps.
        address allowed = allowedSender[strategy];
        if (allowed == address(0) || userOp.sender != allowed) revert UNAUTHORIZED_SENDER();

        // Calldata validation: ensure the UserOp calls executeFromEntryPoint(address, bytes)
        // on the SuperVaultExecutor, and that the strategy in calldata matches the strategy
        // in paymasterAndData (strategy isolation — prevents vault A from burning vault B's budget).
        {
            bytes calldata cd = userOp.callData;
            if (cd.length < MIN_CALLDATA_LENGTH) revert INVALID_CALLDATA();
            if (bytes4(cd[0:4]) != EXECUTE_FROM_ENTRYPOINT_SELECTOR) revert INVALID_CALLDATA();
            // Strategy isolation: calldata strategy must match paymasterAndData strategy
            address calldataStrategy = address(uint160(uint256(bytes32(cd[4:36]))));
            if (calldataStrategy != strategy) revert INVALID_CALLDATA();
        }

        StrategyBudget storage budget = _budgets[strategy];

        if (budget.paused) revert STRATEGY_PAUSED();

        // Gas cap: use per-strategy maxSingleOpCost if set, otherwise enforce maxGasPerOp
        // on the total gas budget. maxCost = totalGas * maxFeePerGas (computed by EntryPoint),
        // so checking maxCost <= maxGasPerOp * maxFeePerGas covers all five gas fields.
        if (budget.maxSingleOpCost != 0) {
            if (maxCost > budget.maxSingleOpCost) revert EXCEEDS_SINGLE_OP_CAP();
        } else {
            uint128 maxFeePerGas = uint128(uint256(userOp.gasFees));
            if (maxCost > maxGasPerOp() * uint256(maxFeePerGas)) revert EXCEEDS_SINGLE_OP_CAP();
        }

        if (budget.balance < maxCost) revert INSUFFICIENT_STRATEGY_BUDGET();

        // Pre-charge: reserve maxCost to prevent over-commitment in bundled UserOps.
        // The excess will be refunded in _postOp after actual gas cost is known.
        budget.balance -= maxCost;
        totalAllocated -= maxCost;

        // Gas limits `_postOp` needs to bound what the EntryPoint charges after it returns.
        uint256 postOpGasLimit =
            uint128(bytes16(userOp.paymasterAndData[PAYMASTER_POST_OP_GAS_OFFSET:STRATEGY_DATA_OFFSET]));
        uint256 executionGasLimit = uint128(uint256(userOp.accountGasLimits)) + postOpGasLimit;
        // AA26 / AA36 cap account and paymaster validation at their limits, so preOpGas exceeds this
        // only by a few hundred gas of unmeasured EntryPoint glue around the paymaster call (fixed:
        // our context has a constant size). That excess moves the penalty bound by a tenth of itself,
        // far less than the postOp gas the bound already over-counts (it ignores the ~28k postOp
        // usage when sizing the penalty) and the `postOpGasOverhead` slack.
        uint256 preOpGasLimit = userOp.preVerificationGas + uint128(bytes16(userOp.accountGasLimits))
            + uint128(bytes16(userOp.paymasterAndData[PAYMASTER_VERIFICATION_GAS_OFFSET:PAYMASTER_POST_OP_GAS_OFFSET]));

        return (abi.encode(strategy, maxCost, executionGasLimit, postOpGasLimit, preOpGasLimit), 0);
    }

    /// @dev Upper bound, in gas units, of what the EntryPoint v0.7 charges the deposit AFTER the
    ///      `actualGasCost` it hands to `postOp`:
    ///        - the postOp call itself: at most `postOpGasLimit` (the EntryPoint caps the call);
    ///        - the unused-gas penalty: 10% of `executionGasLimit - executionGasUsed`, where
    ///          executionGasUsed >= gasSoFar - preOpGas >= gasSoFar - preOpGasLimit;
    ///        - EntryPoint bookkeeping around the call: `postOpGasOverhead`.
    ///      Debiting this bound (not an estimate) keeps the strategy's debit >= the real charge.
    function _maxUntrackedGas(
        uint256 actualGasCost,
        uint256 feePerGas,
        uint256 executionGasLimit,
        uint256 postOpGasLimit,
        uint256 preOpGasLimit
    )
        internal
        view
        returns (uint256)
    {
        uint256 gasSoFar = actualGasCost / feePerGas;
        uint256 executionGasUsedMin = gasSoFar > preOpGasLimit ? gasSoFar - preOpGasLimit : 0;
        uint256 unusedGasMax = executionGasLimit > executionGasUsedMin ? executionGasLimit - executionGasUsedMin : 0;
        // Round the penalty up so integer division never under-counts.
        uint256 penaltyMax = (unusedGasMax * UNUSED_GAS_PENALTY_PERCENT + 99) / 100;
        return postOpGasLimit + penaltyMax + postOpGasOverhead;
    }

    /// @dev Debits the gas cost from the strategy's budget and refunds the excess.
    ///
    ///      The debit is `actualGasCost` plus an upper bound of the gas the EntryPoint charges after
    ///      this call returns (`_maxUntrackedGas`), so a strategy always pays at least what its
    ///      UserOp costs the shared deposit.
    ///
    ///      `totalCost` is capped to `maxCost` so this function never reverts on underflow. The cap never
    ///      under-debits: on every path the EntryPoint charges at most the prefund, which is `maxCost`.
    ///      If this call reverts anyway (out of gas: size `paymasterPostOpGasLimit` for the first debit of a
    ///      strategy, ~22k of which is a fresh `totalDebited` slot), the EntryPoint undoes it and settles
    ///      the op under `postOpReverted` without calling postOp again; the full `maxCost` pre-charge
    ///      stays debited, which over-debits the strategy but never the shared deposit.
    function _postOp(
        PostOpMode,
        /* mode */
        bytes calldata context,
        uint256 actualGasCost,
        uint256 actualUserOpFeePerGas
    )
        internal
        virtual
        override
    {
        (address strategy, uint256 maxCost, uint256 executionGasLimit, uint256 postOpGasLimit, uint256 preOpGasLimit) =
            abi.decode(context, (address, uint256, uint256, uint256, uint256));

        uint256 totalCost = actualGasCost;
        if (actualUserOpFeePerGas != 0) {
            totalCost += _maxUntrackedGas(
                actualGasCost, actualUserOpFeePerGas, executionGasLimit, postOpGasLimit, preOpGasLimit
            ) * actualUserOpFeePerGas;
        }

        // Cap totalCost to maxCost to prevent underflow. _postOp must never revert.
        // The cap never under-debits: the EntryPoint charges at most the prefund, which is maxCost.
        if (totalCost > maxCost) {
            totalCost = maxCost;
        }

        StrategyBudget storage budget = _budgets[strategy];

        // Refund unused portion back to strategy balance
        uint256 refund = maxCost - totalCost;
        budget.balance += refund;
        budget.totalDebited += totalCost;
        totalAllocated += refund;

        emit StrategyDebited(strategy, totalCost);
    }

    /*//////////////////////////////////////////////////////////////
                        ERC-165 SUPPORT
    //////////////////////////////////////////////////////////////*/

    /// @inheritdoc AccessControl
    /// @dev Also reports IPaymaster interface support for ERC-165 compliance.
    function supportsInterface(bytes4 interfaceId) public view override(AccessControl) returns (bool) {
        return interfaceId == type(IPaymaster).interfaceId || super.supportsInterface(interfaceId);
    }

    /*//////////////////////////////////////////////////////////////
                              RECEIVE
    //////////////////////////////////////////////////////////////*/

    /// @dev Accept ETH directly. This ETH sits on the contract, NOT in the EntryPoint deposit,
    ///      and therefore cannot be used for gas sponsorship. To make it usable:
    ///      - Admin calls `sweepETH` to send it to a recipient, OR
    ///      - Anyone calls `fundStrategy` to deposit it into a strategy budget (requires the ETH
    ///        to be at the caller's address, not on this contract; funding needs no role).
    ///      ETH received here does NOT appear in `unallocatedBalance()` (which only tracks
    ///      the EntryPoint deposit).
    receive() external payable {
        emit ETHReceived(msg.sender, msg.value);
    }
}
