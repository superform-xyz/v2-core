// SPDX-License-Identifier: Apache-2.0
pragma solidity 0.8.30;

import { Ownable } from "@openzeppelin/contracts/access/Ownable.sol";
import { Ownable2Step } from "@openzeppelin/contracts/access/Ownable2Step.sol";
import { IERC20, SafeERC20 } from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import { ReentrancyGuard } from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

/// @title SuperformFoundationVesting
/// @author Superform Labs
/// @notice 25 fixed monthly UP installments, January 10, 2027 through January 10, 2029, at 00:00 UTC.
/// @dev Intended only for original UP on Ethereum. No upgrades, early withdrawal, approvals or arbitrary calls.
///      Funding must transfer actual UP. Late deposits use the existing schedule, not a new vesting period.
///      Every outflow consumes the fixed 244,139,285 UP entitlement, including owner withdrawals after expiry.
///      Surplus is never permissionlessly swept; only the owner can withdraw it, to the accepted recipient.
contract SuperformFoundationVesting is Ownable2Step, ReentrancyGuard {
    using SafeERC20 for IERC20;

    /*//////////////////////////////////////////////////////////////
                                 ERRORS
    //////////////////////////////////////////////////////////////*/

    /// @notice No funded scheduled entitlement is currently available.
    error NOTHING_TO_RELEASE();
    /// @notice Installment index must be in [0, 24].
    error INVALID_INSTALLMENT();
    /// @notice Owner withdrawals are locked until the final installment.
    error VESTING_NOT_ENDED();
    /// @notice Withdrawal amount must be positive.
    error ZERO_AMOUNT();
    /// @notice Withdrawal amount exceeds the available UP balance.
    error INSUFFICIENT_BALANCE();
    /// @notice Recipient cannot be zero or this vesting contract.
    error INVALID_RECIPIENT();
    /// @notice Only the pending recipient may accept.
    error NOT_PENDING_RECIPIENT();
    /// @notice The fixed recipient-change delay has not elapsed.
    error RECIPIENT_DELAY_NOT_ELAPSED();
    /// @notice Renunciation is disabled to preserve recipient recovery and post-expiry authority.
    error RENOUNCE_OWNERSHIP_DISABLED();

    /*//////////////////////////////////////////////////////////////
                                 EVENTS
    //////////////////////////////////////////////////////////////*/

    /// @notice Scheduled UP was paid to the accepted recipient.
    event Released(address indexed recipient, uint256 amount);
    /// @notice Owner-selected UP was paid to the accepted recipient after expiry.
    event Withdrawn(address indexed recipient, uint256 amount);
    /// @notice A recipient proposal was created or replaced, restarting the delay.
    event RecipientProposed(address indexed proposedRecipient, uint256 acceptAfter);
    /// @notice The pending recipient accepted and became the payout destination.
    event RecipientAccepted(address indexed previousRecipient, address indexed newRecipient);
    /// @notice A pending recipient proposal was cancelled, including by ownership handover.
    event RecipientCancelled(address indexed proposedRecipient);

    /*//////////////////////////////////////////////////////////////
                                 STORAGE
    //////////////////////////////////////////////////////////////*/

    /// @notice Original UP on Ethereum mainnet (18 decimals).
    address public constant TOKEN = 0x1D926bbE67425C9F507b9A0E8030eEdc7880BF33;
    /// @notice UP base units unlocked per calendar month.
    uint256 public constant INSTALLMENT_AMOUNT = 9_765_571.4 ether;
    /// @notice Number of monthly installments.
    uint256 public constant INSTALLMENT_COUNT = 25;
    /// @notice January 10, 2027 at 00:00 UTC.
    uint256 public constant FIRST_UNLOCK = 1_799_539_200;
    /// @notice January 10, 2029 at 00:00 UTC; also the owner withdrawal boundary.
    uint256 public constant FINAL_UNLOCK = 1_862_697_600;
    /// @notice Minimum delay before a proposed recipient can accept.
    uint256 public constant RECIPIENT_CHANGE_DELAY = 48 hours;

    /// @notice Current accepted destination for every UP payout, independent of owner.
    address public recipient;
    /// @notice All UP paid out, including post-expiry owner withdrawals; may exceed nominal entitlement.
    uint256 public totalReleased;
    /// @notice Proposed payout destination awaiting its acceptance.
    address public pendingRecipient;
    /// @notice Earliest timestamp for acceptance; zero when no proposal exists.
    uint256 public recipientAcceptAfter;

    /// @notice Deploys the fixed Foundation configuration with no configurable vesting inputs.
    constructor() Ownable(0x7B1ef3016db22f65b40817b74705aB455Ad572D6) {
        recipient = 0x7B1ef3016db22f65b40817b74705aB455Ad572D6;
    }

    /*//////////////////////////////////////////////////////////////
                            EXTERNAL FUNCTIONS
    //////////////////////////////////////////////////////////////*/

    /// @notice Releases all funded, unpaid scheduled entitlement to the current recipient.
    function release() external nonReentrant {
        uint256 amount = releasable();
        if (amount == 0) revert NOTHING_TO_RELEASE();
        totalReleased += amount;
        address destination = recipient;
        IERC20(TOKEN).safeTransfer(destination, amount);
        emit Released(destination, amount);
    }

    /// @notice Withdraws a chosen amount of UP to the current recipient at or after expiry.
    /// @dev Consumes unpaid scheduled entitlement first. totalReleased can exceed the nominal total;
    ///      subsequent deposits never create new entitlement. There is no arbitrary destination.
    /// @param amount Positive UP amount in base units, no greater than the current balance.
    function withdraw(uint256 amount) external onlyOwner nonReentrant {
        if (block.timestamp < FINAL_UNLOCK) revert VESTING_NOT_ENDED();
        if (amount == 0) revert ZERO_AMOUNT();
        if (amount > IERC20(TOKEN).balanceOf(address(this))) revert INSUFFICIENT_BALANCE();
        totalReleased += amount;
        address destination = recipient;
        IERC20(TOKEN).safeTransfer(destination, amount);
        emit Withdrawn(destination, amount);
    }

    /// @notice Proposes a new independent payout recipient; replacement restarts the delay.
    /// @param proposedRecipient Address that must accept after the fixed 48-hour delay.
    function proposeRecipient(address proposedRecipient) external onlyOwner {
        if (proposedRecipient == address(0) || proposedRecipient == address(this)) revert INVALID_RECIPIENT();
        pendingRecipient = proposedRecipient;
        recipientAcceptAfter = block.timestamp + RECIPIENT_CHANGE_DELAY;
        emit RecipientProposed(proposedRecipient, recipientAcceptAfter);
    }

    /// @notice Accepts the pending recipient role after the delay, without changing vesting entitlement.
    function acceptRecipient() external {
        if (msg.sender != pendingRecipient) revert NOT_PENDING_RECIPIENT();
        if (block.timestamp < recipientAcceptAfter) revert RECIPIENT_DELAY_NOT_ELAPSED();
        address previousRecipient = recipient;
        recipient = msg.sender;
        delete pendingRecipient;
        delete recipientAcceptAfter;
        emit RecipientAccepted(previousRecipient, msg.sender);
    }

    /// @notice Cancels a pending recipient change; no-op when none exists.
    function cancelRecipient() external onlyOwner {
        _cancelRecipient();
    }

    /// @notice Starts a two-step ownership change and invalidates any pending recipient proposal.
    /// @dev Zero cancels a pending owner transfer, matching Ownable2Step. Recipient is unchanged.
    /// @param newOwner Proposed owner; cannot be this contract.
    function transferOwnership(address newOwner) public override onlyOwner {
        if (newOwner == address(this)) revert OwnableInvalidOwner(newOwner);
        _cancelRecipient();
        super.transferOwnership(newOwner);
    }

    /// @notice Always reverts, preserving recovery and post-expiry withdrawal authority.
    function renounceOwnership() public view override onlyOwner {
        revert RENOUNCE_OWNERSHIP_DISABLED();
    }

    /*//////////////////////////////////////////////////////////////
                              VIEW FUNCTIONS
    //////////////////////////////////////////////////////////////*/

    /// @notice Returns unpaid scheduled UP capped by the current token balance.
    /// @dev All outflows consume entitlement; subtraction saturates after owner withdrawals exceed it.
    function releasable() public view returns (uint256) {
        uint256 scheduled = scheduledAmount(block.timestamp);
        if (totalReleased >= scheduled) return 0;
        uint256 unpaid = scheduled - totalReleased;
        uint256 balance = IERC20(TOKEN).balanceOf(address(this));
        return unpaid < balance ? unpaid : balance;
    }

    /// @notice Returns cumulative scheduled UP at a timestamp, independent of funding and payouts.
    /// @param timestamp Unix timestamp in seconds.
    function scheduledAmount(uint256 timestamp) public pure returns (uint256) {
        uint256[25] memory timestamps = _unlockTimestamps();
        for (uint256 i; i < INSTALLMENT_COUNT; ++i) {
            if (timestamp < timestamps[i]) return i * INSTALLMENT_AMOUNT;
        }
        return INSTALLMENT_COUNT * INSTALLMENT_AMOUNT;
    }

    /// @notice Returns the fixed UTC unlock timestamp for a zero-based installment.
    /// @param index Installment index, from January 2027 (0) through January 2029 (24).
    function unlockTimestamp(uint256 index) public pure returns (uint256) {
        if (index >= INSTALLMENT_COUNT) revert INVALID_INSTALLMENT();
        return _unlockTimestamps()[index];
    }

    /*//////////////////////////////////////////////////////////////
                            INTERNAL FUNCTIONS
    //////////////////////////////////////////////////////////////*/

    /// @dev Also clears proposals made between ownership nomination and acceptance.
    function _transferOwnership(address newOwner) internal override {
        _cancelRecipient();
        super._transferOwnership(newOwner);
    }

    function _cancelRecipient() internal {
        address proposedRecipient = pendingRecipient;
        if (proposedRecipient == address(0)) return;
        delete pendingRecipient;
        delete recipientAcceptAfter;
        emit RecipientCancelled(proposedRecipient);
    }

    function _unlockTimestamps() internal pure returns (uint256[25] memory) {
        // The tenth at 00:00 UTC in each calendar month; February 2028 has 29 days.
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
