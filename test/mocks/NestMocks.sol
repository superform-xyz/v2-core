// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import { IERC20 } from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import { Math } from "@openzeppelin/contracts/utils/math/Math.sol";
import { Execution } from "modulekit/accounts/erc7579/lib/ExecutionLib.sol";

import { BaseHook } from "../../src/hooks/BaseHook.sol";
import { MockERC20 } from "./MockERC20.sol";

/// @notice Publishes a fixed outAmount/outToken so a hook under test can read a previous hook
contract NestPrevHookStub is BaseHook {
    constructor() BaseHook(HookType.NONACCOUNTING, bytes32(0)) { }

    function name() external pure override returns (string memory) {
        return "prev";
    }

    function description() external pure override returns (string memory) {
        return "prev";
    }

    function publish(uint256 amount, address token, address account) external {
        _setOutAmount(amount, account);
        _setOutToken(token, account);
    }

    function _buildHookExecutions(address, address, bytes calldata)
        internal
        pure
        override
        returns (Execution[] memory)
    {
        return new Execution[](0);
    }
}

/// @notice A contract that re-enters a hook's `preExecute` as its own account. It models a third account whose
///         execution is nested inside another account's hook run, which is the only way to reach the hook's
///         contract-wide transient fields mid-run.
contract NestPreExecuteReenterer {
    function reenter(address hook, bytes calldata data) external {
        BaseHook(hook).preExecute(address(0), address(this), data);
    }
}

/// @notice A Nest vault reduced to its redeem queue, with the `updateRedeem` behaviour measured on Arc:
///         the new total is compared against pending only, it cannot grow, zero with nothing pending reverts,
///         the claimable balance is never touched and a caller that is neither controller nor owner is refused.
/// @dev Operators are not modelled. `requestRedeem` takes the shares from `owner`, who must be the caller, and
///      credits any `controller`, as the real vault does: any share holder can add to another controller's
///      pending.
/// @dev `setReentrantCall` is a test-only mode, off by default, and is not Nest behaviour.
contract MockNestVault {
    error InsufficientBalance();
    error NoPendingRedeem();
    error Unauthorized();

    MockERC20 public immutable shareToken;

    mapping(address controller => uint256) public pending;
    mapping(address controller => uint256) public claimable;

    /// @dev When set, `updateRedeem` makes this call before it returns the shares
    address public reentrantTarget;
    bytes public reentrantData;

    constructor(MockERC20 shareToken_) {
        shareToken = shareToken_;
    }

    function setReentrantCall(address target, bytes calldata data) external {
        reentrantTarget = target;
        reentrantData = data;
    }

    function share() external view returns (address) {
        return address(shareToken);
    }

    function pendingRedeemRequest(uint256, address controller) external view returns (uint256) {
        return pending[controller];
    }

    function claimableRedeemRequest(uint256, address controller) external view returns (uint256) {
        return claimable[controller];
    }

    function requestRedeem(uint256 shares, address controller, address owner) external returns (uint256) {
        if (msg.sender != owner) revert Unauthorized();
        shareToken.transferFrom(owner, address(this), shares);
        pending[controller] += shares;
        return 0;
    }

    /// @dev Fulfilled shares leave escrow, as Nest burns them
    function fulfil(address controller, uint256 shares) external {
        pending[controller] -= shares;
        claimable[controller] += shares;
        shareToken.transfer(address(0xdead), shares);
    }

    /// @dev Claimed shares leave the claimable balance; the assets paid out are not modelled
    function claim(address controller, uint256 shares) external {
        claimable[controller] -= shares;
    }

    function updateRedeem(uint256 shares, address controller, address owner) external {
        if (msg.sender != controller && msg.sender != owner) revert Unauthorized();
        uint256 current = pending[controller];
        if (current == 0) revert NoPendingRedeem();
        if (shares > current) revert InsufficientBalance();
        pending[controller] = shares;

        if (reentrantTarget != address(0)) {
            (bool ok,) = reentrantTarget.call(reentrantData);
            require(ok, "reentrant call failed");
        }

        shareToken.transfer(owner, current - shares);
    }
}

/// @notice A compliance proxy that pulls the asset from the caller and mints shares to the recipient, 1:1 unless
///         a rate is set. It records the last call so a test can assert what was forwarded.
/// @dev The real proxy pulls the full amount, mints at the vault's rate and returns the minted shares. The
///      remaining knobs are test-only modes, all off by default, and are not Nest behaviour:
///      `setPullShortfall` leaves part of the allowance unspent, `setSharesBurnedFromCaller` makes the caller's
///      share balance fall during the deposit, and `setReentrantCall` makes a call in the middle of it.
contract MockNestComplianceProxy {
    uint256 internal constant WAD = 1e18;

    MockERC20 public immutable shareToken;

    address public lastCaller;
    address public lastNestVault;
    address public lastRecipient;
    bytes public lastComplianceData;

    /// @dev Shares minted per asset unit, in WAD. 1e18 is 1:1
    uint256 public shareRate = WAD;
    /// @dev Asset units left unpulled out of `amount`
    uint256 public pullShortfall;
    /// @dev Share units burned from the caller during the deposit
    uint256 public sharesBurnedFromCaller;
    /// @dev When set, `deposit` makes this call after pulling the asset and before minting
    address public reentrantTarget;
    bytes public reentrantData;

    constructor(MockERC20 shareToken_) {
        shareToken = shareToken_;
    }

    function setShareRate(uint256 shareRate_) external {
        shareRate = shareRate_;
    }

    function setPullShortfall(uint256 pullShortfall_) external {
        pullShortfall = pullShortfall_;
    }

    function setSharesBurnedFromCaller(uint256 sharesBurnedFromCaller_) external {
        sharesBurnedFromCaller = sharesBurnedFromCaller_;
    }

    function setReentrantCall(address target, bytes calldata data) external {
        reentrantTarget = target;
        reentrantData = data;
    }

    function deposit(
        address depositAsset,
        uint256 amount,
        address recipient,
        address nestVault,
        bytes calldata complianceData
    )
        external
        returns (uint256 shares)
    {
        IERC20(depositAsset).transferFrom(msg.sender, address(this), amount - pullShortfall);

        if (reentrantTarget != address(0)) {
            (bool ok,) = reentrantTarget.call(reentrantData);
            require(ok, "reentrant call failed");
        }

        shares = Math.mulDiv(amount, shareRate, WAD);
        shareToken.mint(recipient, shares);
        if (sharesBurnedFromCaller != 0) shareToken.burn(msg.sender, sharesBurnedFromCaller);

        lastCaller = msg.sender;
        lastNestVault = nestVault;
        lastRecipient = recipient;
        lastComplianceData = complianceData;
    }
}
