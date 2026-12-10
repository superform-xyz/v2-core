// SPDX-License-Identifier: Apache-2.0
pragma solidity 0.8.30;

/// @title INestVault
/// @author Superform Labs
/// @notice The subset of a Nest vault the Nest hooks rely on.
/// @dev A Nest vault is an ERC-7540 async-redeem entrypoint in front of a BoringVault. The share token is the
///      BoringVault itself, a separate contract from the vault, so balances are read on `share()`.
/// @dev The deployed vault on Arc (`0xd258029cf5a177e3306e09fbea63424543a505c0`) is an unverified upgradeable
///      proxy, so these signatures were recovered from its live transactions and exercised on a fork. A unit
///      test pins `updateRedeem.selector` to `0x2df1360c`.
interface INestVault {
    /// @notice Set the pending redeem request of `controller` to `shares`, returning the difference to `owner`.
    /// @dev `shares` is the new pending total, not a delta. It can only reduce: a value above the current
    ///      pending reverts, the same value is a no-op and zero cancels the request.
    /// @dev It is compared against the current pending only and never touches the claimable balance.
    /// @param shares The new pending amount of shares
    /// @param controller The controller of the request
    /// @param owner The account that receives the shares released from the request
    function updateRedeem(uint256 shares, address controller, address owner) external;

    /// @notice The amount of shares `controller` has requested to redeem that is not yet fulfilled.
    /// @param requestId Always zero, Nest discriminates requests by controller only
    /// @param controller The controller of the request
    /// @return shares The pending amount of shares
    function pendingRedeemRequest(uint256 requestId, address controller) external view returns (uint256 shares);

    /// @notice The amount of shares `controller` has requested to redeem that is fulfilled and claimable.
    /// @param requestId Always zero, Nest discriminates requests by controller only
    /// @param controller The controller of the request
    /// @return shares The claimable amount of shares
    function claimableRedeemRequest(uint256 requestId, address controller) external view returns (uint256 shares);

    /// @notice The share token of the vault, which is the BoringVault and not the vault itself.
    /// @return shareToken The address of the share token
    function share() external view returns (address shareToken);
}
