// SPDX-License-Identifier: Apache-2.0
pragma solidity 0.8.30;

/// @title ISuperSponsorshipPaymaster
/// @author Superform Labs
/// @notice Interface for a paymaster with per-strategy gas sponsorship budgets
interface ISuperSponsorshipPaymaster {
    /*//////////////////////////////////////////////////////////////
                                STRUCTS
    //////////////////////////////////////////////////////////////*/

    /// @param balance Available budget for this strategy
    /// @param totalDebited Cumulative gas spent (accounting)
    /// @param maxSingleOpCost Cap per UserOp (0 = no cap)
    /// @param paused Whether sponsorship is paused for this strategy
    struct StrategyBudget {
        uint256 balance;
        uint256 totalDebited;
        uint128 maxSingleOpCost;
        bool paused;
    }

    /*//////////////////////////////////////////////////////////////
                                ERRORS
    //////////////////////////////////////////////////////////////*/

    error ZERO_ADDRESS();
    error ZERO_AMOUNT();
    error STRATEGY_PAUSED();
    error GLOBAL_PAUSED();
    error INSUFFICIENT_STRATEGY_BUDGET();
    error EXCEEDS_SINGLE_OP_CAP();
    error INSUFFICIENT_UNALLOCATED_BALANCE();
    error WITHDRAW_EXCEEDS_BALANCE();
    error INSUFFICIENT_ENTRYPOINT_DEPOSIT();
    error ETH_TRANSFER_FAILED();
    error EXCEEDS_MAX_POST_OP_OVERHEAD();
    error POST_OP_OVERHEAD_BELOW_MINIMUM();
    error UNAUTHORIZED_SENDER();
    error INVALID_CALLDATA();
    error NOT_PRIMARY_MANAGER();
    error INVALID_MAX_GAS_PER_OP();

    /*//////////////////////////////////////////////////////////////
                                EVENTS
    //////////////////////////////////////////////////////////////*/

    event StrategyFunded(address indexed strategy, uint256 amount);
    event StrategyCredited(address indexed strategy, uint256 amount);
    event StrategyDebited(address indexed strategy, uint256 amount);
    event StrategyWithdrawn(address indexed strategy, address indexed to, uint256 amount);
    event StrategyWithdrawnByManager(address indexed strategy, address indexed manager, uint256 amount);
    event StrategyPaused(address indexed strategy);
    event StrategyUnpaused(address indexed strategy);
    event MaxSingleOpCostSet(address indexed strategy, uint128 maxCost);
    event PostOpGasOverheadSet(uint256 overhead);
    event MaxGasPerOpSet(uint256 maxGas);
    event AllowedSenderSet(address indexed strategy, address indexed sender);
    event GlobalPauseSet(bool paused);
    event ETHSwept(address indexed to, uint256 amount);
    event Reconciled(uint256 drift);
    event ETHReceived(address indexed from, uint256 amount);
    event EmergencyWithdrawn(address indexed to, uint256 amount);

    /*//////////////////////////////////////////////////////////////
            FUNDING (fundStrategy: anyone; credit/withdraw: FUNDING_ROLE)
    //////////////////////////////////////////////////////////////*/

    /// @notice Deposit new ETH into a strategy's gas budget. PERMISSIONLESS.
    ///         The sent ETH is forwarded to the EntryPoint deposit and assigned to the strategy's
    ///         balance. A vault manager can fund their strategy at creation; nobody needs a role.
    ///
    ///         The first time a never-configured strategy is funded, its allowed sender is set to
    ///         DEFAULT_ALLOWED_SENDER (the canonical SuperVaultExecutor) and AllowedSenderSet is
    ///         emitted, so the budget is usable without a separate MANAGER_ROLE transaction. A
    ///         strategy whose sender a manager has set, including one reset to address(0) as a
    ///         block, is left exactly as the manager left it.
    ///
    ///         Funding is a donation to the strategy's gas budget: it is spendable only by UserOps
    ///         from that strategy's allowed sender, and the funder cannot withdraw it. Withdrawal
    ///         stays with FUNDING_ROLE.
    /// @param strategy The strategy to fund
    function fundStrategy(address strategy) external payable;

    /// @notice Assign already-deposited but unallocated EntryPoint balance to a strategy's budget.
    ///         Applies DEFAULT_ALLOWED_SENDER on the first configuration of a strategy, exactly as
    ///         fundStrategy does, so a credit never leaves a budget unusable pending MANAGER_ROLE.
    ///         No ETH is transferred — this is a bookkeeping operation that moves unallocated
    ///         EntryPoint deposit (e.g. from direct deposits or gas refunds) into a strategy bucket.
    /// @param strategy The strategy to credit
    /// @param amount The amount to credit from the unallocated pool
    function creditStrategy(address strategy, uint256 amount) external;

    /// @notice Withdraw from a strategy's budget via EntryPoint
    /// @param strategy The strategy to withdraw from
    /// @param to The recipient address
    /// @param amount The amount to withdraw
    function withdrawStrategyFunds(address strategy, address to, uint256 amount) external;

    /// @notice Reclaim a strategy's remaining gas budget, callable by the strategy's primary manager.
    /// @dev Authorized via the SuperVaultAggregator's `isMainManager`; funds are sent to the caller (the
    ///      verified primary manager), not an arbitrary address. Lets a vault wind down without FUNDING_ROLE.
    /// @param strategy The strategy to withdraw from
    /// @param amount The amount to withdraw (must not exceed the strategy's balance)
    function withdrawStrategyFundsAsManager(address strategy, uint256 amount) external;

    /*//////////////////////////////////////////////////////////////
                        MANAGEMENT (MANAGER_ROLE)
    //////////////////////////////////////////////////////////////*/

    /// @notice Set the max cost per single UserOp for a strategy (0 = use default gas cap)
    /// @param strategy The strategy address
    /// @param maxCost The max cost in wei
    function setMaxSingleOpCost(address strategy, uint128 maxCost) external;

    /// @notice Pause sponsorship for a strategy
    /// @param strategy The strategy to pause
    function pauseStrategy(address strategy) external;

    /// @notice Unpause sponsorship for a strategy
    /// @param strategy The strategy to unpause
    function unpauseStrategy(address strategy) external;

    /// @notice Set the allowed UserOp sender for a strategy.
    ///         Only UserOps from this sender will be sponsored.
    ///         Must be non-zero for UserOps to be accepted (default-deny). Setting it here, to any
    ///         value including address(0), marks the strategy as manager-configured, after which
    ///         fundStrategy never applies the default sender over it.
    /// @param strategy The strategy address
    /// @param sender The allowed smart account address
    function setAllowedSender(address strategy, address sender) external;

    /*//////////////////////////////////////////////////////////////
                        ADMIN (DEFAULT_ADMIN_ROLE)
    //////////////////////////////////////////////////////////////*/

    /// @notice Set the EntryPoint bookkeeping slack added to the postOp debit bound.
    ///         Must be within [MIN_POST_OP_OVERHEAD, MAX_POST_OP_GAS_OVERHEAD].
    /// @param overhead Gas units added on top of the postOp gas limit and the unused-gas penalty bound
    function setPostOpGasOverhead(uint256 overhead) external;

    /// @notice Set the UserOp gas cap (sum of all five gas limits) applied to strategies without maxSingleOpCost.
    ///         Must be <= MAX_GAS_PER_OP_LIMIT; 0 resets to DEFAULT_MAX_GAS.
    /// @param maxGas Gas units, or 0 for the default
    function setMaxGasPerOp(uint256 maxGas) external;

    /// @notice Set global pause state for all strategies
    /// @param paused Whether to pause
    function setGlobalPause(bool paused) external;

    /// @notice Sweep stuck ETH from the contract (not EntryPoint deposit).
    ///         ETH on the contract is NOT usable for gas sponsorship — it must be swept
    ///         and re-deposited via fundStrategy to enter the EntryPoint deposit.
    /// @param to The recipient address
    function sweepETH(address to) external;

    /// @notice Reconcile internal accounting with actual EntryPoint deposit.
    ///         Snaps `totalAllocated` down to match the real deposit when drift has accumulated.
    ///         Auto-pauses the paymaster when drift is corrected. Admin must unpause after
    ///         adjusting individual strategy budgets.
    function reconcile() external;

    /// @notice Emergency withdraw from EntryPoint deposit, bypassing per-strategy accounting.
    ///         Use when withdrawStrategyFunds fails due to accounting drift.
    /// @param to Recipient address
    /// @param amount Amount to withdraw from EntryPoint deposit
    function emergencyWithdrawFromEntryPoint(address to, uint256 amount) external;

    /*//////////////////////////////////////////////////////////////
                            VIEW FUNCTIONS
    //////////////////////////////////////////////////////////////*/

    /// @notice Get the budget data for a strategy
    /// @param strategy The strategy address
    /// @return The StrategyBudget struct
    function getStrategyBudget(address strategy) external view returns (StrategyBudget memory);

    /// @notice Total ETH allocated across all strategy budgets
    function totalAllocated() external view returns (uint256);

    /// @notice Unallocated ETH in the EntryPoint deposit
    function unallocatedBalance() external view returns (uint256);

    /// @notice EntryPoint bookkeeping slack (gas units) added to the postOp debit bound
    function postOpGasOverhead() external view returns (uint256);

    /// @notice UserOp gas cap in force (sum of all five gas limits) for strategies without maxSingleOpCost:
    ///         the admin-set value, or DEFAULT_MAX_GAS when unset
    function maxGasPerOp() external view returns (uint256);

    /// @notice Get the per-strategy allowed sender (must be non-zero for UserOps to be accepted)
    /// @param strategy The strategy address
    function allowedSender(address strategy) external view returns (address);

    /// @notice Whether a strategy's allowed sender has ever been set, by a manager or by its first
    ///         funding or credit. Once true, neither fundStrategy nor creditStrategy applies
    ///         DEFAULT_ALLOWED_SENDER to it.
    /// @param strategy The strategy address
    function senderInitialized(address strategy) external view returns (bool);

    /// @notice Canonical SuperVaultExecutor address (convenience constant, not auto-applied)
    function DEFAULT_ALLOWED_SENDER() external view returns (address);

    /// @notice Whether the paymaster is globally paused
    function globalPaused() external view returns (bool);

    /// @notice Role for funding operations
    function FUNDING_ROLE() external view returns (bytes32);

    /// @notice Role for management operations
    function MANAGER_ROLE() external view returns (bytes32);

    /// @notice Minimum allowed postOp gas overhead
    function MIN_POST_OP_OVERHEAD() external pure returns (uint256);

    /// @notice Maximum allowed postOp gas overhead
    function MAX_POST_OP_GAS_OVERHEAD() external pure returns (uint256);
}
