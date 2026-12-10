// SPDX-License-Identifier: Apache-2.0
pragma solidity 0.8.30;

/// @title INestComplianceProxy
/// @author Superform Labs
/// @notice The compliance-gated deposit entrypoint in front of a Nest vault.
/// @dev The deployed proxy on Arc (`0xb65b65cff0ca1f3cc12fe58a13110e43dfa999f1`) is an unverified upgradeable
///      proxy, so this signature was recovered from its live transactions and cross-checked against the public
///      selector registry. A unit test pins `deposit.selector` to `0x16c730be`.
/// @dev The attestation in `complianceData` is single use and binds the caller only. It does not bind
///      `recipient` or `amount`, so the proxy mints to whichever recipient the caller names.
/// @dev The declared return type does not enter the selector and the hook never decodes the return value,
///      because the account performs the call through an `Execution`.
interface INestComplianceProxy {
    /// @notice Pull `amount` of `depositAsset` from the caller and mint the vault's share token
    ///         (`INestVault(nestVault).share()`) to `recipient`.
    /// @dev The caller approves this proxy, not the vault.
    /// @param depositAsset The asset to deposit, which must be the vault's asset
    /// @param amount The amount of `depositAsset` to deposit
    /// @param recipient The account that receives the minted shares
    /// @param nestVault The Nest vault to deposit into
    /// @param complianceData The opaque attestation blob the proxy validates the caller against
    /// @return shares The amount of shares minted
    function deposit(
        address depositAsset,
        uint256 amount,
        address recipient,
        address nestVault,
        bytes calldata complianceData
    )
        external
        returns (uint256 shares);
}
