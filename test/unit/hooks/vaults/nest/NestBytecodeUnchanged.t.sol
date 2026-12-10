// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.30;

import { Test } from "forge-std/Test.sol";

/// @title NestBytecodeUnchangedTest
/// @notice SUP-22110: pins the shipping Nest hook bytecode to the current source.
/// @dev The deploy path (`DeployV2OtherHooks.runNest` and the generic `run`) reads `script/locked-bytecode/`,
///      while every behavioural Nest suite builds from source with `new`. A fix in `src/` without a re-lock
///      would leave those suites green and ship the old hook. Same pattern as `GyldBytecodeUnchanged.t.sol`.
/// @dev `foundry.toml` sets `bytecode_hash = "none"`, so creation code is a deterministic function of the
///      source. Requires a current `forge build`, since it reads the fresh artifact from `out/`.
contract NestBytecodeUnchangedTest is Test {
    function _names() internal pure returns (string[2] memory) {
        return ["ApproveAndDepositNestVaultHook", "UpdateRedeemNestVaultHook"];
    }

    /// @dev Read from `out/` rather than `type(X).creationCode`, as in the Gyld suite
    function _freshCode(string memory name) internal view returns (bytes memory) {
        return vm.getCode(string.concat("out/", name, ".sol/", name, ".json"));
    }

    function _assertDirMatchesSource(string memory dir) internal view {
        string[2] memory names = _names();
        for (uint256 i; i < names.length; ++i) {
            bytes memory artifact = vm.getCode(string.concat(dir, names[i], ".json"));
            assertEq(
                keccak256(artifact),
                keccak256(_freshCode(names[i])),
                string.concat(dir, " is STALE for ", names[i], ": re-run regenerate_bytecode.sh and re-lock")
            );
        }
    }

    /// @dev The directory the deploy path reads for every environment
    function test_LockedBytecodeMatchesSource() public view {
        _assertDirMatchesSource("script/locked-bytecode/");
    }

    function test_DevLockedBytecodeMatchesSource() public view {
        _assertDirMatchesSource("script/locked-bytecode-dev/");
    }

    function test_GeneratedBytecodeMatchesSource() public view {
        _assertDirMatchesSource("script/generated-bytecode/");
    }
}
