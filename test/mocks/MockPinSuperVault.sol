// SPDX-License-Identifier: Apache-2.0
pragma solidity 0.8.30;

import { IERC20 } from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import { MockERC20 } from "./MockERC20.sol";

/// @title MockPinSuperVault
/// @notice The SuperVault as the SUP-21772 attack sees it: `deposit` takes the asset from the caller, forwards it
///         to the strategy and mints the receiver shares 1:1. Nothing else of the vault matters to the swap
///         hooks' supply pin, which only reads `totalSupply`
contract MockPinSuperVault is MockERC20 {
    IERC20 public immutable ASSET;
    address public immutable STRATEGY;

    constructor(address asset_, address strategy_) MockERC20("SuperVault Shares", "svOUT", 18) {
        ASSET = IERC20(asset_);
        STRATEGY = strategy_;
    }

    function deposit(uint256 assets, address receiver) external returns (uint256) {
        ASSET.transferFrom(msg.sender, STRATEGY, assets);
        _mint(receiver, assets);
        return assets;
    }
}
