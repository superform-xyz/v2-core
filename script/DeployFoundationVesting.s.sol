// SPDX-License-Identifier: UNLICENSED
pragma solidity >=0.8.30;

import { DeployV2Base } from "./DeployV2Base.s.sol";
import { DeterministicDeployerLib } from "../src/vendor/nexus/DeterministicDeployerLib.sol";
import { SuperformFoundationVesting } from "../src/token/SuperformFoundationVesting.sol";
import { console2 } from "forge-std/console2.sol";

/// @title DeployFoundationVesting
/// @notice CREATE2 deployment of SuperformFoundationVesting on Ethereum mainnet (prod and staging)
/// @dev Locked bytecode: `script/locked-bytecode/` (prod) or `script/locked-bytecode-dev/` (staging). The salt
///      namespace differs per environment, so prod and staging land at different addresses. The contract takes no
///      constructor arguments: token, recipient, treasury and the schedule are compile-time constants, so a staging
///      instance has the same owner and payees as prod. It holds nothing until someone funds it.
contract DeployFoundationVesting is DeployV2Base {
    string internal constant FOUNDATION_VESTING_KEY = "SuperformFoundationVesting";

    /// @dev Expected values, checked against the deployed contract so a stale locked artifact cannot slip through
    address internal constant EXPECTED_TOKEN = 0x1D926bbE67425C9F507b9A0E8030eEdc7880BF33;
    address internal constant EXPECTED_RECIPIENT = 0x7B1ef3016db22f65b40817b74705aB455Ad572D6;
    address internal constant EXPECTED_TREASURY = 0x0027Eea9e867845182c407d51adcaE77fb906cE2;
    uint256 internal constant EXPECTED_INSTALLMENT_AMOUNT = 9_765_571.4 ether;
    uint256 internal constant EXPECTED_INSTALLMENT_COUNT = 25;
    uint256 internal constant EXPECTED_FIRST_UNLOCK = 1_799_539_200; // 2027-01-10 00:00 UTC
    uint256 internal constant EXPECTED_FINAL_UNLOCK = 1_862_697_600; // 2029-01-10 00:00 UTC
    uint256 internal constant EXPECTED_EXIT_DELAY = 48 hours;
    uint256 internal constant EXPECTED_EXIT_WINDOW = 7 days;

    /*//////////////////////////////////////////////////////////////
                            MAIN FUNCTIONS
    //////////////////////////////////////////////////////////////*/

    /// @notice Deploy SuperformFoundationVesting (skips if already at the CREATE2 address)
    /// @param env Environment (0 = prod, 2 = staging)
    /// @param chainId Must be 1 (Ethereum mainnet)
    function run(uint256 env, uint64 chainId) external broadcast(env) {
        _validate(env, chainId);
        _setBaseConfiguration(env, "");

        console2.log("====== Deploying SuperformFoundationVesting ======");
        console2.log("Environment:", env == 0 ? "prod" : "staging");
        console2.log("Chain ID:", chainId);

        bytes memory bytecode = __getBytecode(FOUNDATION_VESTING_KEY, env);
        require(bytecode.length > 0, "BYTECODE_NOT_FOUND");

        address vesting =
            __deployContract(FOUNDATION_VESTING_KEY, chainId, __getSalt(FOUNDATION_VESTING_KEY), bytecode);
        require(vesting == _computeAddress(env), "ADDRESS_MISMATCH");

        _verifyDeployment(vesting);
        _writeJson(env, chainId, vesting);

        console2.log("====== Deployment Complete ======");
    }

    /// @notice Print the CREATE2 address and whether it is deployed
    /// @param env Environment (0 = prod, 2 = staging)
    /// @param chainId Must be 1 (Ethereum mainnet)
    function runCheck(uint256 env, uint64 chainId) external {
        _validate(env, chainId);
        _setBaseConfiguration(env, "");

        address vesting = _computeAddress(env);
        bool isDeployed = vesting.code.length > 0;

        console2.log("====== SuperformFoundationVesting Check ======");
        console2.log("Environment:", env == 0 ? "prod" : "staging");
        console2.log("Computed address:", vesting);
        console2.log("Is deployed:", isDeployed);

        if (isDeployed) {
            SuperformFoundationVesting v = SuperformFoundationVesting(vesting);
            console2.log("Owner:", v.owner());
            console2.log("Pending owner:", v.pendingOwner());
            console2.log("Total released:", v.totalReleased());
            console2.log("Releasable:", v.releasable());
            console2.log("Exit executable at:", v.exitExecutableAt());
            console2.log("Exited:", v.exited());
        }
    }

    /*//////////////////////////////////////////////////////////////
                          INTERNAL FUNCTIONS
    //////////////////////////////////////////////////////////////*/

    function _validate(uint256 env, uint64 chainId) internal view {
        require(env == 0 || env == 2, "ENV_MUST_BE_PROD_OR_STAGING");
        require(chainId == MAINNET_CHAIN_ID, "ETHEREUM_ONLY");
        require(block.chainid == MAINNET_CHAIN_ID, "RPC_NOT_ETHEREUM");
    }

    function _computeAddress(uint256 env) internal view returns (address) {
        bytes memory bytecode = __getBytecode(FOUNDATION_VESTING_KEY, env);
        require(bytecode.length > 0, "BYTECODE_NOT_FOUND");
        return DeterministicDeployerLib.computeAddress(bytecode, __getSalt(FOUNDATION_VESTING_KEY));
    }

    /// @dev Reverts the whole run if the deployed contract is not the expected build or state
    function _verifyDeployment(address vesting) internal view {
        SuperformFoundationVesting v = SuperformFoundationVesting(vesting);

        require(v.TOKEN() == EXPECTED_TOKEN, "TOKEN_MISMATCH");
        require(v.RECIPIENT() == EXPECTED_RECIPIENT, "RECIPIENT_MISMATCH");
        require(v.TREASURY() == EXPECTED_TREASURY, "TREASURY_MISMATCH");
        require(v.INSTALLMENT_AMOUNT() == EXPECTED_INSTALLMENT_AMOUNT, "INSTALLMENT_AMOUNT_MISMATCH");
        require(v.INSTALLMENT_COUNT() == EXPECTED_INSTALLMENT_COUNT, "INSTALLMENT_COUNT_MISMATCH");
        require(v.FIRST_UNLOCK() == EXPECTED_FIRST_UNLOCK, "FIRST_UNLOCK_MISMATCH");
        require(v.FINAL_UNLOCK() == EXPECTED_FINAL_UNLOCK, "FINAL_UNLOCK_MISMATCH");
        require(v.EXIT_DELAY() == EXPECTED_EXIT_DELAY, "EXIT_DELAY_MISMATCH");
        require(v.EXIT_WINDOW() == EXPECTED_EXIT_WINDOW, "EXIT_WINDOW_MISMATCH");

        // Owner starts as the recipient wallet (Ownable2Step; a transfer would have to be accepted by the new owner)
        require(v.owner() == EXPECTED_RECIPIENT, "OWNER_MISMATCH");
        require(EXPECTED_TOKEN.code.length > 0, "TOKEN_HAS_NO_CODE");

        console2.log("");
        console2.log("=== Deployment Verification ===");
        console2.log("SuperformFoundationVesting:", vesting);
        console2.log("Token:", EXPECTED_TOKEN);
        console2.log("Recipient / owner:", EXPECTED_RECIPIENT);
        console2.log("Treasury:", EXPECTED_TREASURY);
        console2.log("Total released:", v.totalReleased());
        console2.log("Exited:", v.exited());
    }

    /// @dev Merges the address into script/output/{prod|staging}/1/Ethereum-latest.json
    function _writeJson(uint256 env, uint64 chainId, address vesting) internal {
        string memory outputFolder = string(
            abi.encodePacked(
                vm.projectRoot(), "/script/output/", env == 0 ? "prod" : "staging", "/", vm.toString(uint256(chainId)), "/"
            )
        );
        vm.createDir(outputFolder, true);

        string memory outputPath = string(abi.encodePacked(outputFolder, chainNames[chainId], "-latest.json"));
        if (!vm.exists(outputPath)) {
            vm.writeJson("{}", outputPath);
        }
        vm.writeJson(vm.toString(vesting), outputPath, string.concat(".", FOUNDATION_VESTING_KEY));

        console2.log("Address merged into:", outputPath);
    }
}
