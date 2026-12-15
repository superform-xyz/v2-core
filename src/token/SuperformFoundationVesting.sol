// SPDX-License-Identifier: Apache-2.0
pragma solidity 0.8.30;

import { Ownable } from "@openzeppelin/contracts/access/Ownable.sol";
import { Ownable2Step } from "@openzeppelin/contracts/access/Ownable2Step.sol";
import { IERC20, SafeERC20 } from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import { ReentrancyGuard } from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

/// @title SuperformFoundationVesting
/// @author Superform Labs
/// @notice 25 monthly UP installments (Jan 10 2027 - Jan 10 2029, 00:00 UTC) to the sUP rewards wallet.
/// @dev Releases are capped at 244,139,285 UP. The only other outflow is the delayed, terminal
///      emergency exit (and the post-exit sweep), which always pays the treasury.
contract SuperformFoundationVesting is Ownable2Step, ReentrancyGuard {
    using SafeERC20 for IERC20;

    /*//////////////////////////////////////////////////////////////
                                 ERRORS
    //////////////////////////////////////////////////////////////*/

    /// @notice Nothing is releasable.
    error NOTHING_TO_RELEASE();
    /// @notice Installment index must be in [0, 24].
    error INVALID_INSTALLMENT();
    /// @notice The exit was executed.
    error VESTING_EXITED();
    /// @notice An exit is already pending.
    error EXIT_ALREADY_PENDING();
    /// @notice No exit is pending.
    error NO_PENDING_EXIT();
    /// @notice The exit delay has not elapsed.
    error EXIT_DELAY_NOT_ELAPSED();
    /// @notice The exit window has passed; initiate again.
    error EXIT_EXPIRED();
    /// @notice The exit has not been executed.
    error NOT_EXITED();
    /// @notice No UP to sweep.
    error NOTHING_TO_SWEEP();
    /// @notice Renouncing ownership is disabled.
    error RENOUNCE_OWNERSHIP_DISABLED();

    /*//////////////////////////////////////////////////////////////
                                 EVENTS
    //////////////////////////////////////////////////////////////*/

    /// @notice Scheduled UP was paid.
    event Released(address indexed recipient, uint256 amount);
    /// @notice An exit was initiated.
    event ExitInitiated(uint256 executableAt);
    /// @notice The pending exit was cancelled.
    event ExitCancelled();
    /// @notice The exit paid the full balance to the treasury.
    event Exited(address indexed treasury, uint256 amount);
    /// @notice UP received after the exit was sent to the treasury.
    event Swept(address indexed treasury, uint256 amount);

    /*//////////////////////////////////////////////////////////////
                                 STORAGE
    //////////////////////////////////////////////////////////////*/

    /// @notice UP on Ethereum mainnet.
    address public constant TOKEN = 0x1D926bbE67425C9F507b9A0E8030eEdc7880BF33;
    /// @notice sUP rewards wallet; receives every installment.
    address public constant RECIPIENT = 0x7B1ef3016db22f65b40817b74705aB455Ad572D6;
    /// @notice superformfoundation.eth; receives the exit balance.
    address public constant TREASURY = 0x0027Eea9e867845182c407d51adcaE77fb906cE2;
    /// @notice UP unlocked per month.
    uint256 public constant INSTALLMENT_AMOUNT = 9_765_571.4 ether;
    /// @notice Number of monthly installments.
    uint256 public constant INSTALLMENT_COUNT = 25;
    /// @notice January 10, 2027 at 00:00 UTC.
    uint256 public constant FIRST_UNLOCK = 1_799_539_200;
    /// @notice January 10, 2029 at 00:00 UTC.
    uint256 public constant FINAL_UNLOCK = 1_862_697_600;
    /// @notice Delay between initiating and executing the exit.
    uint256 public constant EXIT_DELAY = 48 hours;
    /// @notice Time after the delay during which the exit can execute.
    uint256 public constant EXIT_WINDOW = 7 days;

    /// @notice Scheduled UP paid so far.
    uint256 public totalReleased;
    /// @notice When the pending exit can execute; zero if none.
    uint256 public exitExecutableAt;
    /// @notice True once the exit executed; the contract is closed.
    bool public exited;

    /// @notice Owner starts as the sUP rewards wallet.
    constructor() Ownable(RECIPIENT) { }

    /*//////////////////////////////////////////////////////////////
                            EXTERNAL FUNCTIONS
    //////////////////////////////////////////////////////////////*/

    /// @notice Pays all releasable UP to the recipient. Permissionless.
    function release() external nonReentrant {
        if (exited) revert VESTING_EXITED();
        uint256 amount = releasable();
        if (amount == 0) revert NOTHING_TO_RELEASE();
        totalReleased += amount;
        IERC20(TOKEN).safeTransfer(RECIPIENT, amount);
        emit Released(RECIPIENT, amount);
    }

    /// @notice Starts the exit delay. Releases keep working meanwhile.
    /// @dev An expired exit can be replaced without cancelling it first.
    function initiateExit() external onlyOwner {
        if (exited) revert VESTING_EXITED();
        uint256 pendingAt = exitExecutableAt;
        if (pendingAt != 0 && block.timestamp <= pendingAt + EXIT_WINDOW) revert EXIT_ALREADY_PENDING();
        uint256 executableAt = block.timestamp + EXIT_DELAY;
        exitExecutableAt = executableAt;
        emit ExitInitiated(executableAt);
    }

    /// @notice Cancels the pending exit.
    function cancelExit() external onlyOwner {
        if (exitExecutableAt == 0) revert NO_PENDING_EXIT();
        delete exitExecutableAt;
        emit ExitCancelled();
    }

    /// @notice Closes the contract and sends the full UP balance to the treasury.
    /// @dev Only executable within EXIT_WINDOW after the delay, so an old initiation
    ///      cannot be held and executed later without fresh 48h notice.
    function executeExit() external onlyOwner nonReentrant {
        uint256 executableAt = exitExecutableAt;
        if (executableAt == 0) revert NO_PENDING_EXIT();
        if (block.timestamp < executableAt) revert EXIT_DELAY_NOT_ELAPSED();
        if (block.timestamp > executableAt + EXIT_WINDOW) revert EXIT_EXPIRED();
        exited = true;
        delete exitExecutableAt;
        uint256 amount = IERC20(TOKEN).balanceOf(address(this));
        if (amount != 0) IERC20(TOKEN).safeTransfer(TREASURY, amount);
        emit Exited(TREASURY, amount);
    }

    /// @notice Sends UP received after the exit to the treasury. Permissionless.
    /// @dev Releases are closed after the exit, so UP arriving later (e.g. funding sent
    ///      to an already-exited contract) would otherwise be locked forever.
    function sweepToTreasury() external nonReentrant {
        if (!exited) revert NOT_EXITED();
        uint256 amount = IERC20(TOKEN).balanceOf(address(this));
        if (amount == 0) revert NOTHING_TO_SWEEP();
        IERC20(TOKEN).safeTransfer(TREASURY, amount);
        emit Swept(TREASURY, amount);
    }

    /// @notice Starts a two-step ownership change; rejects this contract as owner.
    /// @param newOwner Proposed owner.
    function transferOwnership(address newOwner) public override onlyOwner {
        if (newOwner == address(this)) revert OwnableInvalidOwner(newOwner);
        super.transferOwnership(newOwner);
    }

    /// @notice Always reverts.
    function renounceOwnership() public view override onlyOwner {
        revert RENOUNCE_OWNERSHIP_DISABLED();
    }

    /*//////////////////////////////////////////////////////////////
                              VIEW FUNCTIONS
    //////////////////////////////////////////////////////////////*/

    /// @notice Unpaid scheduled UP, capped by balance; zero after exit.
    function releasable() public view returns (uint256) {
        if (exited) return 0;
        uint256 unpaid = scheduledAmount(block.timestamp) - totalReleased;
        uint256 balance = IERC20(TOKEN).balanceOf(address(this));
        return unpaid < balance ? unpaid : balance;
    }

    /// @notice Cumulative scheduled UP at `timestamp`.
    function scheduledAmount(uint256 timestamp) public pure returns (uint256) {
        uint256[25] memory timestamps = _unlockTimestamps();
        for (uint256 i; i < INSTALLMENT_COUNT; ++i) {
            if (timestamp < timestamps[i]) return i * INSTALLMENT_AMOUNT;
        }
        return INSTALLMENT_COUNT * INSTALLMENT_AMOUNT;
    }

    /// @notice Unlock timestamp of installment `index` (0-24).
    function unlockTimestamp(uint256 index) public pure returns (uint256) {
        if (index >= INSTALLMENT_COUNT) revert INVALID_INSTALLMENT();
        return _unlockTimestamps()[index];
    }

    /*//////////////////////////////////////////////////////////////
                            INTERNAL FUNCTIONS
    //////////////////////////////////////////////////////////////*/

    function _unlockTimestamps() internal pure returns (uint256[25] memory) {
        // 10th of each month, 00:00 UTC.
        return [
            uint256(1_799_539_200),
            1_802_217_600,
            1_804_636_800,
            1_807_315_200,
            1_809_907_200,
            1_812_585_600,
            1_815_177_600,
            1_817_856_000,
            1_820_534_400,
            1_823_126_400,
            1_825_804_800,
            1_828_396_800,
            1_831_075_200,
            1_833_753_600,
            1_836_259_200,
            1_838_937_600,
            1_841_529_600,
            1_844_208_000,
            1_846_800_000,
            1_849_478_400,
            1_852_156_800,
            1_854_748_800,
            1_857_427_200,
            1_860_019_200,
            1_862_697_600
        ];
    }
}
