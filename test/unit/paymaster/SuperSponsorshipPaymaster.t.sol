// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.30;

import { IEntryPoint } from "@ERC4337/account-abstraction/contracts/interfaces/IEntryPoint.sol";
import { IPaymaster } from "@ERC4337/account-abstraction/contracts/interfaces/IPaymaster.sol";
import { PackedUserOperation } from "modulekit/external/ERC4337.sol";
import { IAccessControl } from "@openzeppelin/contracts/access/IAccessControl.sol";
import { IERC165 } from "@openzeppelin/contracts/utils/introspection/IERC165.sol";

import { SuperSponsorshipPaymaster } from "../../../src/paymaster/SuperSponsorshipPaymaster.sol";
import { ISuperSponsorshipPaymaster } from "../../../src/interfaces/ISuperSponsorshipPaymaster.sol";
import { MockEntryPoint } from "../../mocks/MockEntryPoint.sol";
import { MockSuperVaultAggregator } from "../../mocks/MockSuperVaultAggregator.sol";
import { Vm } from "forge-std/Vm.sol";

/// @dev A contract funder (a Safe, a vault factory, a keeper bot). Funding needs no EOA.
contract FunderContract {
    function fund(SuperSponsorshipPaymaster p, address strategy) external payable {
        p.fundStrategy{ value: msg.value }(strategy);
    }
}
import { Helpers } from "../../utils/Helpers.sol";

contract SuperSponsorshipPaymasterTest is Helpers {
    SuperSponsorshipPaymaster public paymaster;
    MockEntryPoint public mockEntryPoint;
    MockSuperVaultAggregator public aggregator;

    address public admin;
    address public funder;
    address public manager;
    address public strategy1;
    address public strategy2;
    address public strategy3;
    address public recipient;
    address public randomUser;

    bytes32 public constant FUNDING_ROLE = keccak256("FUNDING_ROLE");
    bytes32 public constant MANAGER_ROLE = keccak256("MANAGER_ROLE");

    receive() external payable { }

    function setUp() public {
        mockEntryPoint = new MockEntryPoint();
        aggregator = new MockSuperVaultAggregator();

        admin = makeAddr("admin");
        funder = makeAddr("funder");
        manager = makeAddr("manager");
        strategy1 = makeAddr("strategy1");
        strategy2 = makeAddr("strategy2");
        strategy3 = makeAddr("strategy3");
        recipient = makeAddr("recipient");
        randomUser = makeAddr("randomUser");

        paymaster = new SuperSponsorshipPaymaster(IEntryPoint(address(mockEntryPoint)), admin, address(aggregator));

        // Grant roles
        vm.startPrank(admin);
        paymaster.grantRole(FUNDING_ROLE, funder);
        paymaster.grantRole(MANAGER_ROLE, manager);
        vm.stopPrank();

        // Set allowed senders for all strategies (default-deny requires explicit setup)
        vm.startPrank(manager);
        paymaster.setAllowedSender(strategy1, address(0xACC));
        paymaster.setAllowedSender(strategy2, address(0xACC));
        paymaster.setAllowedSender(strategy3, address(0xACC));
        vm.stopPrank();

        // Fund accounts
        vm.deal(admin, 100 ether);
        vm.deal(funder, 100 ether);
        vm.deal(randomUser, 100 ether);
        vm.deal(address(mockEntryPoint), 100 ether);
    }

    /*//////////////////////////////////////////////////////////////
                        CONSTRUCTOR TESTS
    //////////////////////////////////////////////////////////////*/

    function test_Constructor() public view {
        assertEq(address(paymaster.entryPoint()), address(mockEntryPoint));
        assertTrue(paymaster.hasRole(paymaster.DEFAULT_ADMIN_ROLE(), admin));
        assertTrue(paymaster.hasRole(FUNDING_ROLE, admin));
        assertTrue(paymaster.hasRole(MANAGER_ROLE, admin));
    }

    function test_Constructor_RevertsZeroAdmin() public {
        vm.expectRevert(ISuperSponsorshipPaymaster.ZERO_ADDRESS.selector);
        new SuperSponsorshipPaymaster(IEntryPoint(address(mockEntryPoint)), address(0), address(aggregator));
    }

    function test_Constructor_RevertsZeroEntryPoint() public {
        vm.expectRevert();
        new SuperSponsorshipPaymaster(IEntryPoint(address(0)), admin, address(aggregator));
    }

    function test_Constructor_RevertsZeroAggregator() public {
        vm.expectRevert(ISuperSponsorshipPaymaster.ZERO_ADDRESS.selector);
        new SuperSponsorshipPaymaster(IEntryPoint(address(mockEntryPoint)), admin, address(0));
    }

    function test_Constructor_SetsAggregator() public view {
        assertEq(address(paymaster.SUPER_VAULT_AGGREGATOR()), address(aggregator));
    }

    function test_Constructor_GrantsAllRolesToAdmin() public view {
        assertTrue(paymaster.hasRole(paymaster.DEFAULT_ADMIN_ROLE(), admin));
        assertTrue(paymaster.hasRole(FUNDING_ROLE, admin));
        assertTrue(paymaster.hasRole(MANAGER_ROLE, admin));
    }

    function test_Constructor_SetsDefaultPostOpOverhead() public view {
        assertEq(paymaster.postOpGasOverhead(), paymaster.MIN_POST_OP_OVERHEAD());
        assertEq(paymaster.postOpGasOverhead(), 10_000);
    }

    /*//////////////////////////////////////////////////////////////
                        FUND STRATEGY TESTS
    //////////////////////////////////////////////////////////////*/

    function test_FundStrategy() public {
        uint256 amount = 1 ether;

        vm.prank(funder);
        paymaster.fundStrategy{ value: amount }(strategy1);

        ISuperSponsorshipPaymaster.StrategyBudget memory budget = paymaster.getStrategyBudget(strategy1);
        assertEq(budget.balance, amount);
        assertEq(paymaster.totalAllocated(), amount);
    }

    function test_FundStrategy_EmitsEvent() public {
        uint256 amount = 1 ether;

        vm.expectEmit(true, false, false, true);
        emit ISuperSponsorshipPaymaster.StrategyFunded(strategy1, amount);

        vm.prank(funder);
        paymaster.fundStrategy{ value: amount }(strategy1);
    }

    function test_FundStrategy_DepositsToEntryPoint() public {
        uint256 amount = 1 ether;

        vm.prank(funder);
        paymaster.fundStrategy{ value: amount }(strategy1);

        assertEq(mockEntryPoint.balanceOf(address(paymaster)), amount);
    }

    function test_FundStrategy_MultipleStrategies() public {
        vm.startPrank(funder);
        paymaster.fundStrategy{ value: 1 ether }(strategy1);
        paymaster.fundStrategy{ value: 2 ether }(strategy2);
        paymaster.fundStrategy{ value: 3 ether }(strategy3);
        vm.stopPrank();

        assertEq(paymaster.getStrategyBudget(strategy1).balance, 1 ether);
        assertEq(paymaster.getStrategyBudget(strategy2).balance, 2 ether);
        assertEq(paymaster.getStrategyBudget(strategy3).balance, 3 ether);
        assertEq(paymaster.totalAllocated(), 6 ether);
    }

    function test_FundStrategy_AdditiveFunding() public {
        vm.startPrank(funder);
        paymaster.fundStrategy{ value: 1 ether }(strategy1);
        paymaster.fundStrategy{ value: 2 ether }(strategy1);
        vm.stopPrank();

        assertEq(paymaster.getStrategyBudget(strategy1).balance, 3 ether);
        assertEq(paymaster.totalAllocated(), 3 ether);
    }

    function test_FundStrategy_RevertsZeroAddress() public {
        vm.prank(funder);
        vm.expectRevert(ISuperSponsorshipPaymaster.ZERO_ADDRESS.selector);
        paymaster.fundStrategy{ value: 1 ether }(address(0));
    }

    function test_FundStrategy_RevertsZeroAmount() public {
        vm.prank(funder);
        vm.expectRevert(ISuperSponsorshipPaymaster.ZERO_AMOUNT.selector);
        paymaster.fundStrategy{ value: 0 }(strategy1);
    }

    /// @notice Funding needs no role. A vault manager funds at creation; a keeper can top up.
    function test_FundStrategy_IsPermissionless() public {
        assertFalse(paymaster.hasRole(FUNDING_ROLE, randomUser), "precondition: no role");

        vm.prank(randomUser);
        paymaster.fundStrategy{ value: 1 ether }(strategy1);

        assertEq(paymaster.getStrategyBudget(strategy1).balance, 1 ether);
        assertEq(paymaster.totalAllocated(), 1 ether);
        assertEq(mockEntryPoint.balanceOf(address(paymaster)), 1 ether, "lands in the EntryPoint deposit");
    }

    /// @notice A funder cannot take it back: withdrawal stays with FUNDING_ROLE.
    function test_FundStrategy_FunderCannotWithdraw() public {
        vm.prank(randomUser);
        paymaster.fundStrategy{ value: 1 ether }(strategy1);

        vm.prank(randomUser);
        vm.expectRevert(
            abi.encodeWithSelector(
                IAccessControl.AccessControlUnauthorizedAccount.selector, randomUser, FUNDING_ROLE
            )
        );
        paymaster.withdrawStrategyFunds(strategy1, randomUser, 1 ether);
    }

    /*//////////////////////////////////////////////////////////////
                FIRST FUNDING APPLIES THE DEFAULT SENDER
    //////////////////////////////////////////////////////////////*/

    /// @notice A never-configured strategy gets the canonical executor as sender on first funding,
    ///         so a fresh vault is usable with no MANAGER_ROLE transaction.
    function test_FundStrategy_FirstFundingAppliesDefaultSender() public {
        address fresh = makeAddr("freshStrategy"); // setUp never touched it
        assertEq(paymaster.allowedSender(fresh), address(0), "default-deny before funding");
        assertFalse(paymaster.senderInitialized(fresh));

        vm.expectEmit(true, true, false, false);
        emit ISuperSponsorshipPaymaster.AllowedSenderSet(fresh, paymaster.DEFAULT_ALLOWED_SENDER());
        vm.prank(randomUser);
        paymaster.fundStrategy{ value: 1 ether }(fresh);

        assertEq(paymaster.allowedSender(fresh), paymaster.DEFAULT_ALLOWED_SENDER());
        assertTrue(paymaster.senderInitialized(fresh));
    }

    /// @notice Only the first funding touches the sender; later top-ups are pure accounting.
    function test_FundStrategy_SecondFundingDoesNotTouchSender() public {
        address fresh = makeAddr("freshStrategy");
        vm.prank(randomUser);
        paymaster.fundStrategy{ value: 1 ether }(fresh);

        vm.recordLogs();
        vm.prank(randomUser);
        paymaster.fundStrategy{ value: 1 ether }(fresh);
        Vm.Log[] memory logs = vm.getRecordedLogs();
        bytes32 senderSet = keccak256("AllowedSenderSet(address,address)");
        for (uint256 i; i < logs.length; ++i) {
            assertTrue(logs[i].topics[0] != senderSet, "no second AllowedSenderSet");
        }
        assertEq(paymaster.getStrategyBudget(fresh).balance, 2 ether);
    }

    /// @notice A sender a manager chose is never overwritten by funding.
    function test_FundStrategy_DoesNotOverrideManagerSetSender() public {
        // strategy1's sender was set by the manager in setUp
        vm.prank(randomUser);
        paymaster.fundStrategy{ value: 1 ether }(strategy1);
        assertEq(paymaster.allowedSender(strategy1), address(0xACC), "manager's choice stands");
    }

    /// @notice The reset-to-zero block survives funding. Without the initialized flag, a stranger
    ///         sending 1 wei would re-arm sponsorship for a strategy a manager had blocked.
    function test_FundStrategy_CannotReArmAManagerResetToZero() public {
        vm.prank(manager);
        paymaster.setAllowedSender(strategy1, address(0)); // the block
        assertTrue(paymaster.senderInitialized(strategy1));

        vm.prank(randomUser);
        paymaster.fundStrategy{ value: 1 wei }(strategy1);

        assertEq(paymaster.allowedSender(strategy1), address(0), "still blocked");
        PackedUserOperation memory op =
            _createUserOpWithSenderAndGas(strategy1, paymaster.DEFAULT_ALLOWED_SENDER(), 150_000);
        vm.prank(address(mockEntryPoint));
        vm.expectRevert(ISuperSponsorshipPaymaster.UNAUTHORIZED_SENDER.selector);
        paymaster.validatePaymasterUserOp(op, bytes32(0), 0.1 ether);
    }

    /// @notice The whole point: fund a fresh strategy and a UserOp from the canonical executor
    ///         validates, with no setAllowedSender call anywhere.
    function test_FundStrategy_FreshStrategyValidatesFromDefaultSenderWithNoManagerStep() public {
        address fresh = makeAddr("freshStrategy");
        vm.prank(randomUser);
        paymaster.fundStrategy{ value: 1 ether }(fresh);

        PackedUserOperation memory op =
            _createUserOpWithSenderAndGas(fresh, paymaster.DEFAULT_ALLOWED_SENDER(), 150_000);
        vm.prank(address(mockEntryPoint));
        (bytes memory context,) = paymaster.validatePaymasterUserOp(op, bytes32(0), 0.1 ether);
        (address decodedStrategy,) = abi.decode(context, (address, uint256));
        assertEq(decodedStrategy, fresh);

        // and a non-executor sender is still rejected for that same strategy
        PackedUserOperation memory bad = _createUserOpWithSenderAndGas(fresh, address(0xBAD), 150_000);
        vm.prank(address(mockEntryPoint));
        vm.expectRevert(ISuperSponsorshipPaymaster.UNAUTHORIZED_SENDER.selector);
        paymaster.validatePaymasterUserOp(bad, bytes32(0), 0.1 ether);
    }

    /// @notice setAllowedSender marks the strategy configured, whatever value it sets.
    function test_SetAllowedSender_MarksInitialized() public {
        address fresh = makeAddr("freshStrategy");
        vm.prank(manager);
        paymaster.setAllowedSender(fresh, address(0xACC));
        assertTrue(paymaster.senderInitialized(fresh));

        vm.prank(randomUser);
        paymaster.fundStrategy{ value: 1 ether }(fresh);
        assertEq(paymaster.allowedSender(fresh), address(0xACC), "not replaced by the default");
    }

    function testFuzz_FundStrategy(uint256 amount) public {
        amount = bound(amount, 1, 50 ether);
        vm.deal(funder, amount);

        vm.prank(funder);
        paymaster.fundStrategy{ value: amount }(strategy1);

        assertEq(paymaster.getStrategyBudget(strategy1).balance, amount);
        assertEq(paymaster.totalAllocated(), amount);
    }

    /*//////////////////////////////////////////////////////////////
                        CREDIT STRATEGY TESTS
    //////////////////////////////////////////////////////////////*/

    function test_CreditStrategy() public {
        vm.deal(address(paymaster), 5 ether);
        vm.prank(address(paymaster));
        mockEntryPoint.depositTo{ value: 5 ether }(address(paymaster));

        vm.prank(funder);
        paymaster.creditStrategy(strategy1, 3 ether);

        assertEq(paymaster.getStrategyBudget(strategy1).balance, 3 ether);
        assertEq(paymaster.totalAllocated(), 3 ether);
        assertEq(paymaster.unallocatedBalance(), 2 ether);
    }

    function test_CreditStrategy_EmitsEvent() public {
        vm.deal(address(paymaster), 5 ether);
        vm.prank(address(paymaster));
        mockEntryPoint.depositTo{ value: 5 ether }(address(paymaster));

        vm.expectEmit(true, false, false, true);
        emit ISuperSponsorshipPaymaster.StrategyCredited(strategy1, 3 ether);

        vm.prank(funder);
        paymaster.creditStrategy(strategy1, 3 ether);
    }

    function test_CreditStrategy_FromFundedThenCredited() public {
        vm.prank(funder);
        paymaster.fundStrategy{ value: 5 ether }(strategy1);

        vm.deal(address(paymaster), 3 ether);
        vm.prank(address(paymaster));
        mockEntryPoint.depositTo{ value: 3 ether }(address(paymaster));

        vm.prank(funder);
        paymaster.creditStrategy(strategy2, 2 ether);

        assertEq(paymaster.getStrategyBudget(strategy1).balance, 5 ether);
        assertEq(paymaster.getStrategyBudget(strategy2).balance, 2 ether);
        assertEq(paymaster.totalAllocated(), 7 ether);
        assertEq(paymaster.unallocatedBalance(), 1 ether);
    }

    function test_CreditStrategy_RevertsZeroAddress() public {
        vm.deal(address(paymaster), 5 ether);
        vm.prank(address(paymaster));
        mockEntryPoint.depositTo{ value: 5 ether }(address(paymaster));

        vm.prank(funder);
        vm.expectRevert(ISuperSponsorshipPaymaster.ZERO_ADDRESS.selector);
        paymaster.creditStrategy(address(0), 1 ether);
    }

    function test_CreditStrategy_RevertsZeroAmount() public {
        vm.prank(funder);
        vm.expectRevert(ISuperSponsorshipPaymaster.ZERO_AMOUNT.selector);
        paymaster.creditStrategy(strategy1, 0);
    }

    function test_CreditStrategy_RevertsInsufficientUnallocated() public {
        vm.prank(funder);
        vm.expectRevert(ISuperSponsorshipPaymaster.INSUFFICIENT_UNALLOCATED_BALANCE.selector);
        paymaster.creditStrategy(strategy1, 1 ether);
    }

    function test_CreditStrategy_RevertsNonFundingRole() public {
        vm.prank(randomUser);
        vm.expectRevert(
            abi.encodeWithSelector(
                IAccessControl.AccessControlUnauthorizedAccount.selector, randomUser, FUNDING_ROLE
            )
        );
        paymaster.creditStrategy(strategy1, 1 ether);
    }

    /*//////////////////////////////////////////////////////////////
                    WITHDRAW STRATEGY FUNDS TESTS
    //////////////////////////////////////////////////////////////*/

    function test_WithdrawStrategyFunds() public {
        vm.prank(funder);
        paymaster.fundStrategy{ value: 5 ether }(strategy1);

        uint256 recipientBefore = recipient.balance;

        vm.prank(funder);
        paymaster.withdrawStrategyFunds(strategy1, recipient, 3 ether);

        assertEq(paymaster.getStrategyBudget(strategy1).balance, 2 ether);
        assertEq(paymaster.totalAllocated(), 2 ether);
        assertEq(recipient.balance - recipientBefore, 3 ether);
    }

    function test_WithdrawStrategyFunds_EmitsEvent() public {
        vm.prank(funder);
        paymaster.fundStrategy{ value: 5 ether }(strategy1);

        vm.expectEmit(true, true, false, true);
        emit ISuperSponsorshipPaymaster.StrategyWithdrawn(strategy1, recipient, 3 ether);

        vm.prank(funder);
        paymaster.withdrawStrategyFunds(strategy1, recipient, 3 ether);
    }

    function test_WithdrawStrategyFunds_FullBalance() public {
        vm.prank(funder);
        paymaster.fundStrategy{ value: 5 ether }(strategy1);

        vm.prank(funder);
        paymaster.withdrawStrategyFunds(strategy1, recipient, 5 ether);

        assertEq(paymaster.getStrategyBudget(strategy1).balance, 0);
        assertEq(paymaster.totalAllocated(), 0);
    }

    function test_WithdrawStrategyFunds_RevertsZeroRecipient() public {
        vm.prank(funder);
        paymaster.fundStrategy{ value: 5 ether }(strategy1);

        vm.prank(funder);
        vm.expectRevert(ISuperSponsorshipPaymaster.ZERO_ADDRESS.selector);
        paymaster.withdrawStrategyFunds(strategy1, address(0), 1 ether);
    }

    function test_WithdrawStrategyFunds_RevertsZeroAmount() public {
        vm.prank(funder);
        paymaster.fundStrategy{ value: 5 ether }(strategy1);

        vm.prank(funder);
        vm.expectRevert(ISuperSponsorshipPaymaster.ZERO_AMOUNT.selector);
        paymaster.withdrawStrategyFunds(strategy1, recipient, 0);
    }

    function test_WithdrawStrategyFunds_RevertsExceedsBalance() public {
        vm.prank(funder);
        paymaster.fundStrategy{ value: 1 ether }(strategy1);

        vm.prank(funder);
        vm.expectRevert(ISuperSponsorshipPaymaster.WITHDRAW_EXCEEDS_BALANCE.selector);
        paymaster.withdrawStrategyFunds(strategy1, recipient, 2 ether);
    }

    function test_WithdrawStrategyFunds_RevertsInsufficientEntryPointDeposit() public {
        vm.prank(funder);
        paymaster.fundStrategy{ value: 5 ether }(strategy1);

        // Simulate EP deposit being lower than internal balance (drift scenario)
        // Set EP deposit to 2 ETH while internal balance is 5 ETH
        mockEntryPoint.setDeposit(address(paymaster), 2 ether);

        vm.prank(funder);
        vm.expectRevert(ISuperSponsorshipPaymaster.INSUFFICIENT_ENTRYPOINT_DEPOSIT.selector);
        paymaster.withdrawStrategyFunds(strategy1, recipient, 3 ether);
    }

    function test_WithdrawStrategyFunds_RevertsNonFundingRole() public {
        vm.prank(funder);
        paymaster.fundStrategy{ value: 5 ether }(strategy1);

        vm.prank(randomUser);
        vm.expectRevert(
            abi.encodeWithSelector(
                IAccessControl.AccessControlUnauthorizedAccount.selector, randomUser, FUNDING_ROLE
            )
        );
        paymaster.withdrawStrategyFunds(strategy1, recipient, 1 ether);
    }

    /*//////////////////////////////////////////////////////////////
                WITHDRAW AS PRIMARY MANAGER TESTS
    //////////////////////////////////////////////////////////////*/

    function test_WithdrawAsManager_PrimaryManagerReclaims() public {
        aggregator.setMainManager(manager, strategy1, true);
        vm.prank(funder);
        paymaster.fundStrategy{ value: 5 ether }(strategy1);

        uint256 managerBefore = manager.balance;

        vm.prank(manager);
        paymaster.withdrawStrategyFundsAsManager(strategy1, 3 ether);

        assertEq(paymaster.getStrategyBudget(strategy1).balance, 2 ether, "budget debited");
        assertEq(paymaster.totalAllocated(), 2 ether, "totalAllocated debited");
        assertEq(manager.balance - managerBefore, 3 ether, "funds go to the manager");
    }

    function test_WithdrawAsManager_FullBalance_CloseShop() public {
        aggregator.setMainManager(manager, strategy1, true);
        vm.prank(funder);
        paymaster.fundStrategy{ value: 5 ether }(strategy1);

        vm.prank(manager);
        paymaster.withdrawStrategyFundsAsManager(strategy1, 5 ether);

        assertEq(paymaster.getStrategyBudget(strategy1).balance, 0);
        assertEq(paymaster.totalAllocated(), 0);
    }

    function test_WithdrawAsManager_EmitsEvent() public {
        aggregator.setMainManager(manager, strategy1, true);
        vm.prank(funder);
        paymaster.fundStrategy{ value: 5 ether }(strategy1);

        vm.expectEmit(true, true, false, true);
        emit ISuperSponsorshipPaymaster.StrategyWithdrawnByManager(strategy1, manager, 3 ether);

        vm.prank(manager);
        paymaster.withdrawStrategyFundsAsManager(strategy1, 3 ether);
    }

    /// @notice A funder/donor is NOT the primary manager, so cannot reclaim — matches the permissionless
    ///         funding model (funds exit only to the strategy's primary manager).
    function test_WithdrawAsManager_RevertsNonManager() public {
        vm.prank(funder);
        paymaster.fundStrategy{ value: 5 ether }(strategy1);

        vm.prank(randomUser);
        vm.expectRevert(ISuperSponsorshipPaymaster.NOT_PRIMARY_MANAGER.selector);
        paymaster.withdrawStrategyFundsAsManager(strategy1, 1 ether);
    }

    /// @notice Being the primary manager of strategy1 does not authorize draining strategy2's budget.
    function test_WithdrawAsManager_RevertsManagerOfDifferentStrategy() public {
        aggregator.setMainManager(manager, strategy1, true);
        vm.prank(funder);
        paymaster.fundStrategy{ value: 5 ether }(strategy2);

        vm.prank(manager);
        vm.expectRevert(ISuperSponsorshipPaymaster.NOT_PRIMARY_MANAGER.selector);
        paymaster.withdrawStrategyFundsAsManager(strategy2, 1 ether);
    }

    function test_WithdrawAsManager_RevertsExceedsBalance() public {
        aggregator.setMainManager(manager, strategy1, true);
        vm.prank(funder);
        paymaster.fundStrategy{ value: 1 ether }(strategy1);

        vm.prank(manager);
        vm.expectRevert(ISuperSponsorshipPaymaster.WITHDRAW_EXCEEDS_BALANCE.selector);
        paymaster.withdrawStrategyFundsAsManager(strategy1, 2 ether);
    }

    function test_WithdrawAsManager_RevertsZeroAmount() public {
        aggregator.setMainManager(manager, strategy1, true);
        vm.prank(funder);
        paymaster.fundStrategy{ value: 1 ether }(strategy1);

        vm.prank(manager);
        vm.expectRevert(ISuperSponsorshipPaymaster.ZERO_AMOUNT.selector);
        paymaster.withdrawStrategyFundsAsManager(strategy1, 0);
    }

    function test_WithdrawAsManager_RevertsZeroStrategy() public {
        vm.prank(manager);
        vm.expectRevert(ISuperSponsorshipPaymaster.ZERO_ADDRESS.selector);
        paymaster.withdrawStrategyFundsAsManager(address(0), 1 ether);
    }

    /// @notice The reconcile() freeze (globalPaused) must halt the untrusted manager exit too, so a manager
    ///         cannot realize an inflated recorded balance during a deposit/accounting desync.
    function test_WithdrawAsManager_RevertsWhenGlobalPaused() public {
        aggregator.setMainManager(manager, strategy1, true);
        vm.prank(funder);
        paymaster.fundStrategy{ value: 5 ether }(strategy1);

        vm.prank(admin);
        paymaster.setGlobalPause(true);

        vm.prank(manager);
        vm.expectRevert(ISuperSponsorshipPaymaster.GLOBAL_PAUSED.selector);
        paymaster.withdrawStrategyFundsAsManager(strategy1, 1 ether);
    }

    function test_WithdrawAsManager_RevertsInsufficientEntryPointDeposit() public {
        aggregator.setMainManager(manager, strategy1, true);
        vm.prank(funder);
        paymaster.fundStrategy{ value: 5 ether }(strategy1);

        mockEntryPoint.setDeposit(address(paymaster), 2 ether);

        vm.prank(manager);
        vm.expectRevert(ISuperSponsorshipPaymaster.INSUFFICIENT_ENTRYPOINT_DEPOSIT.selector);
        paymaster.withdrawStrategyFundsAsManager(strategy1, 3 ether);
    }

    /*//////////////////////////////////////////////////////////////
                    VALIDATE PAYMASTER USER OP TESTS
    //////////////////////////////////////////////////////////////*/

    function test_ValidatePaymasterUserOp_Success() public {
        vm.prank(funder);
        paymaster.fundStrategy{ value: 10 ether }(strategy1);

        PackedUserOperation memory userOp = _createUserOp(strategy1);
        uint256 maxCost = 1 ether;

        vm.prank(address(mockEntryPoint));
        (bytes memory context, uint256 validationData) =
            paymaster.validatePaymasterUserOp(userOp, bytes32(0), maxCost);

        assertEq(validationData, 0);
        (address decodedStrategy, uint256 decodedMaxCost) = abi.decode(context, (address, uint256));
        assertEq(decodedStrategy, strategy1);
        assertEq(decodedMaxCost, maxCost);
    }

    function test_ValidatePaymasterUserOp_ReturnsStrategyInContext() public {
        vm.prank(funder);
        paymaster.fundStrategy{ value: 10 ether }(strategy2);

        PackedUserOperation memory userOp = _createUserOp(strategy2);

        vm.prank(address(mockEntryPoint));
        (bytes memory context,) = paymaster.validatePaymasterUserOp(userOp, bytes32(0), 1 ether);

        (address decodedStrategy,) = abi.decode(context, (address, uint256));
        assertEq(decodedStrategy, strategy2);
    }

    function test_ValidatePaymasterUserOp_ExactBudgetMatch() public {
        vm.prank(funder);
        paymaster.fundStrategy{ value: 1 ether }(strategy1);

        PackedUserOperation memory userOp = _createUserOp(strategy1);

        vm.prank(address(mockEntryPoint));
        (, uint256 validationData) = paymaster.validatePaymasterUserOp(userOp, bytes32(0), 1 ether);

        assertEq(validationData, 0);
    }

    function test_ValidatePaymasterUserOp_PreChargesBalance() public {
        vm.prank(funder);
        paymaster.fundStrategy{ value: 10 ether }(strategy1);

        PackedUserOperation memory userOp = _createUserOp(strategy1);
        uint256 maxCost = 1.5 ether;

        vm.prank(address(mockEntryPoint));
        paymaster.validatePaymasterUserOp(userOp, bytes32(0), maxCost);

        // Balance should be reduced by maxCost after validation
        assertEq(paymaster.getStrategyBudget(strategy1).balance, 8.5 ether);
        assertEq(paymaster.totalAllocated(), 8.5 ether);
    }

    function test_ValidatePaymasterUserOp_BundleOverCommitmentPrevented() public {
        // Fund strategy with 1 ETH
        vm.prank(funder);
        paymaster.fundStrategy{ value: 1 ether }(strategy1);

        PackedUserOperation memory userOp = _createUserOp(strategy1);
        uint256 maxCost = 0.5 ether;

        // First validation: pre-charges 0.5 ETH, balance = 0.5 ETH
        vm.prank(address(mockEntryPoint));
        paymaster.validatePaymasterUserOp(userOp, bytes32(0), maxCost);
        assertEq(paymaster.getStrategyBudget(strategy1).balance, 0.5 ether);

        // Second validation: pre-charges 0.5 ETH, balance = 0 ETH
        vm.prank(address(mockEntryPoint));
        paymaster.validatePaymasterUserOp(userOp, bytes32(0), maxCost);
        assertEq(paymaster.getStrategyBudget(strategy1).balance, 0);

        // Third validation: should revert (balance = 0 < 0.5 maxCost)
        vm.prank(address(mockEntryPoint));
        vm.expectRevert(ISuperSponsorshipPaymaster.INSUFFICIENT_STRATEGY_BUDGET.selector);
        paymaster.validatePaymasterUserOp(userOp, bytes32(0), maxCost);
    }

    function test_ValidatePaymasterUserOp_RevertsGlobalPaused() public {
        vm.prank(funder);
        paymaster.fundStrategy{ value: 10 ether }(strategy1);

        vm.prank(admin);
        paymaster.setGlobalPause(true);

        PackedUserOperation memory userOp = _createUserOp(strategy1);

        vm.prank(address(mockEntryPoint));
        vm.expectRevert(ISuperSponsorshipPaymaster.GLOBAL_PAUSED.selector);
        paymaster.validatePaymasterUserOp(userOp, bytes32(0), 1 ether);
    }

    function test_ValidatePaymasterUserOp_RevertsStrategyPaused() public {
        vm.prank(funder);
        paymaster.fundStrategy{ value: 10 ether }(strategy1);

        vm.prank(manager);
        paymaster.pauseStrategy(strategy1);

        PackedUserOperation memory userOp = _createUserOp(strategy1);

        vm.prank(address(mockEntryPoint));
        vm.expectRevert(ISuperSponsorshipPaymaster.STRATEGY_PAUSED.selector);
        paymaster.validatePaymasterUserOp(userOp, bytes32(0), 1 ether);
    }

    function test_ValidatePaymasterUserOp_RevertsInsufficientBudget() public {
        vm.prank(funder);
        paymaster.fundStrategy{ value: 0.5 ether }(strategy1);

        PackedUserOperation memory userOp = _createUserOp(strategy1);

        vm.prank(address(mockEntryPoint));
        vm.expectRevert(ISuperSponsorshipPaymaster.INSUFFICIENT_STRATEGY_BUDGET.selector);
        paymaster.validatePaymasterUserOp(userOp, bytes32(0), 1 ether);
    }

    function test_ValidatePaymasterUserOp_RevertsExceedsSingleOpCap() public {
        vm.prank(funder);
        paymaster.fundStrategy{ value: 10 ether }(strategy1);

        vm.prank(manager);
        paymaster.setMaxSingleOpCost(strategy1, 0.5 ether);

        PackedUserOperation memory userOp = _createUserOp(strategy1);

        vm.prank(address(mockEntryPoint));
        vm.expectRevert(ISuperSponsorshipPaymaster.EXCEEDS_SINGLE_OP_CAP.selector);
        paymaster.validatePaymasterUserOp(userOp, bytes32(0), 1 ether);
    }

    function test_ValidatePaymasterUserOp_WithinSingleOpCap() public {
        vm.prank(funder);
        paymaster.fundStrategy{ value: 10 ether }(strategy1);

        vm.prank(manager);
        paymaster.setMaxSingleOpCost(strategy1, 2 ether);

        PackedUserOperation memory userOp = _createUserOp(strategy1);

        vm.prank(address(mockEntryPoint));
        (, uint256 validationData) = paymaster.validatePaymasterUserOp(userOp, bytes32(0), 1 ether);
        assertEq(validationData, 0);
    }

    function test_ValidatePaymasterUserOp_DefaultCapWhenZeroMaxSingleOpCost() public {
        vm.prank(funder);
        paymaster.fundStrategy{ value: 10 ether }(strategy1);

        PackedUserOperation memory userOp = _createUserOp(strategy1);

        // DEFAULT_MAX_GAS * maxFeePerGas = 3_000_000 * 500 gwei = 1.5 ether — at boundary, should pass
        vm.prank(address(mockEntryPoint));
        (, uint256 validationData) = paymaster.validatePaymasterUserOp(userOp, bytes32(0), 1.5 ether);
        assertEq(validationData, 0);
    }

    function test_ValidatePaymasterUserOp_RevertsNotEntryPoint() public {
        vm.prank(funder);
        paymaster.fundStrategy{ value: 10 ether }(strategy1);

        PackedUserOperation memory userOp = _createUserOp(strategy1);

        vm.prank(randomUser);
        vm.expectRevert("Sender not EntryPoint");
        paymaster.validatePaymasterUserOp(userOp, bytes32(0), 1 ether);
    }

    /*//////////////////////////////////////////////////////////////
                            POST OP TESTS
    //////////////////////////////////////////////////////////////*/

    function test_PostOp_DebitsStrategy() public {
        vm.prank(funder);
        paymaster.fundStrategy{ value: 10 ether }(strategy1);

        uint256 actualGasCost = 0.01 ether;
        uint256 maxCost = 1 ether;

        // Validate first (pre-charges maxCost)
        bytes memory context = _validateOp(strategy1, maxCost);

        vm.prank(address(mockEntryPoint));
        paymaster.postOp(IPaymaster.PostOpMode.opSucceeded, context, actualGasCost, 0);

        ISuperSponsorshipPaymaster.StrategyBudget memory budget = paymaster.getStrategyBudget(strategy1);
        // Net effect: balance decreased by actualGasCost (overhead * 0 = 0)
        assertEq(budget.balance, 10 ether - actualGasCost);
        assertEq(budget.totalDebited, actualGasCost);
        assertEq(paymaster.totalAllocated(), 10 ether - actualGasCost);
    }

    function test_PostOp_EmitsEvent() public {
        vm.prank(funder);
        paymaster.fundStrategy{ value: 10 ether }(strategy1);

        uint256 actualGasCost = 0.01 ether;
        bytes memory context = _validateOp(strategy1, 1 ether);

        vm.expectEmit(true, false, false, true);
        emit ISuperSponsorshipPaymaster.StrategyDebited(strategy1, actualGasCost);

        vm.prank(address(mockEntryPoint));
        paymaster.postOp(IPaymaster.PostOpMode.opSucceeded, context, actualGasCost, 0);
    }

    function test_PostOp_WithOverhead() public {
        vm.prank(funder);
        paymaster.fundStrategy{ value: 10 ether }(strategy1);

        vm.prank(admin);
        paymaster.setPostOpGasOverhead(50_000);

        uint256 actualGasCost = 0.01 ether;
        uint256 actualUserOpFeePerGas = 10 gwei;
        // 1M gas so far - 250k preOp limit = 750k used > 200k execution limit: no penalty bound.
        // untracked bound = postOpGasLimit 50k + penalty 0 + overhead 50k
        uint256 expectedCost = actualGasCost + ((50_000 + 50_000) * actualUserOpFeePerGas);

        bytes memory context = _validateOp(strategy1, 1.5 ether);

        vm.prank(address(mockEntryPoint));
        paymaster.postOp(IPaymaster.PostOpMode.opSucceeded, context, actualGasCost, actualUserOpFeePerGas);

        ISuperSponsorshipPaymaster.StrategyBudget memory budget = paymaster.getStrategyBudget(strategy1);
        assertEq(budget.balance, 10 ether - expectedCost);
        assertEq(budget.totalDebited, expectedCost);
    }

    function test_PostOp_WithDefaultOverhead() public {
        vm.prank(funder);
        paymaster.fundStrategy{ value: 10 ether }(strategy1);

        // Default overhead is MIN_POST_OP_OVERHEAD (10_000)
        // untracked bound = postOpGasLimit 50k + penalty 0 (execution limit fully used) + overhead 10k
        uint256 actualGasCost = 0.01 ether;
        uint256 actualUserOpFeePerGas = 10 gwei;
        uint256 expectedCost = actualGasCost + ((50_000 + 10_000) * actualUserOpFeePerGas);

        bytes memory context = _validateOp(strategy1, 1.5 ether);

        vm.prank(address(mockEntryPoint));
        paymaster.postOp(IPaymaster.PostOpMode.opSucceeded, context, actualGasCost, actualUserOpFeePerGas);

        ISuperSponsorshipPaymaster.StrategyBudget memory budget = paymaster.getStrategyBudget(strategy1);
        assertEq(budget.balance, 10 ether - expectedCost);
    }

    function test_PostOp_CapsToMaxCostWhenTotalCostExceeds() public {
        vm.prank(funder);
        paymaster.fundStrategy{ value: 10 ether }(strategy1);

        // Set high overhead so totalCost > maxCost
        vm.prank(admin);
        paymaster.setPostOpGasOverhead(500_000);

        uint256 actualGasCost = 0.9 ether;
        uint256 feePerGas = 1 gwei;
        uint256 maxCost = 1 ether;

        // totalCost would be 0.9 ETH + (500_000 * 1 gwei) = 0.9 ETH + 0.0005 ETH = 0.9005 ETH
        // Which is < maxCost, so let's use a scenario where it actually exceeds
        // Use maxCost = 0.5 ETH, actualGasCost = 0.4 ETH, overhead = 500_000 * 1 gwei = 0.0005 ETH
        // totalCost = 0.4005 ETH < 0.5 ETH... still doesn't exceed

        // Let's use: maxCost small, overhead large
        maxCost = 0.01 ether;
        actualGasCost = 0.005 ether;
        feePerGas = 200 gwei;
        // totalCost = 0.005 + 500_000 * 200 gwei = 0.005 + 0.1 = 0.105 ETH > 0.01 maxCost

        bytes memory context = _validateOp(strategy1, maxCost);

        vm.prank(address(mockEntryPoint));
        paymaster.postOp(IPaymaster.PostOpMode.opSucceeded, context, actualGasCost, feePerGas);

        // totalCost should be capped to maxCost
        ISuperSponsorshipPaymaster.StrategyBudget memory budget = paymaster.getStrategyBudget(strategy1);
        assertEq(budget.totalDebited, maxCost); // capped to maxCost
        assertEq(budget.balance, 10 ether - maxCost); // full maxCost debited
    }

    function test_PostOp_NeverRevertsWhenTotalCostExceedsMaxCost() public {
        vm.prank(funder);
        paymaster.fundStrategy{ value: 1 ether }(strategy1);

        vm.prank(admin);
        paymaster.setPostOpGasOverhead(500_000);

        uint256 maxCost = 0.5 ether;
        uint256 actualGasCost = 0.4 ether;
        uint256 feePerGas = 500 gwei;
        // totalCost = 0.4 + 500_000 * 500 gwei = 0.4 + 0.25 = 0.65 ETH > 0.5 maxCost

        bytes memory context = _validateOp(strategy1, maxCost);

        // Should NOT revert — totalCost is capped
        vm.prank(address(mockEntryPoint));
        paymaster.postOp(IPaymaster.PostOpMode.opSucceeded, context, actualGasCost, feePerGas);

        // Verify capped behavior
        assertEq(paymaster.getStrategyBudget(strategy1).totalDebited, maxCost);
    }

    function test_PostOp_RefundsExcessAfterPreCharge() public {
        vm.prank(funder);
        paymaster.fundStrategy{ value: 10 ether }(strategy1);

        // Set explicit maxSingleOpCost to bypass DEFAULT_MAX_GAS cap
        vm.prank(manager);
        paymaster.setMaxSingleOpCost(strategy1, 5 ether);

        uint256 maxCost = 5 ether;
        uint256 actualGasCost = 0.01 ether;

        // After validate: balance = 10 - 5 = 5 ETH
        bytes memory context = _validateOp(strategy1, maxCost);
        assertEq(paymaster.getStrategyBudget(strategy1).balance, 5 ether);

        // After postOp: refund = 5 - 0.01 = 4.99, balance = 5 + 4.99 = 9.99 ETH
        vm.prank(address(mockEntryPoint));
        paymaster.postOp(IPaymaster.PostOpMode.opSucceeded, context, actualGasCost, 0);

        assertEq(paymaster.getStrategyBudget(strategy1).balance, 9.99 ether);
        assertEq(paymaster.totalAllocated(), 9.99 ether);
    }

    function test_PostOp_AccumulatesTotalDebited() public {
        vm.prank(funder);
        paymaster.fundStrategy{ value: 10 ether }(strategy1);

        vm.startPrank(address(mockEntryPoint));

        bytes memory ctx1 = _validateOpPranked(strategy1, 1 ether);
        paymaster.postOp(IPaymaster.PostOpMode.opSucceeded, ctx1, 0.01 ether, 0);

        bytes memory ctx2 = _validateOpPranked(strategy1, 1 ether);
        paymaster.postOp(IPaymaster.PostOpMode.opSucceeded, ctx2, 0.02 ether, 0);

        bytes memory ctx3 = _validateOpPranked(strategy1, 1 ether);
        paymaster.postOp(IPaymaster.PostOpMode.opSucceeded, ctx3, 0.03 ether, 0);

        vm.stopPrank();

        ISuperSponsorshipPaymaster.StrategyBudget memory budget = paymaster.getStrategyBudget(strategy1);
        assertEq(budget.totalDebited, 0.06 ether);
        assertEq(budget.balance, 10 ether - 0.06 ether);
    }

    function test_PostOp_OpReverted_StillDebits() public {
        vm.prank(funder);
        paymaster.fundStrategy{ value: 10 ether }(strategy1);

        uint256 actualGasCost = 0.01 ether;
        bytes memory context = _validateOp(strategy1, 1 ether);

        // Even on opReverted, the paymaster pays
        vm.prank(address(mockEntryPoint));
        paymaster.postOp(IPaymaster.PostOpMode.opReverted, context, actualGasCost, 0);

        assertEq(paymaster.getStrategyBudget(strategy1).balance, 10 ether - actualGasCost);
    }

    function test_PostOp_RevertsNotEntryPoint() public {
        vm.prank(funder);
        paymaster.fundStrategy{ value: 10 ether }(strategy1);
        bytes memory context = _validateOp(strategy1, 1 ether);

        vm.prank(randomUser);
        vm.expectRevert("Sender not EntryPoint");
        paymaster.postOp(IPaymaster.PostOpMode.opSucceeded, context, 0.01 ether, 0);
    }

    function testFuzz_PostOp(uint256 gasCost) public {
        vm.prank(funder);
        paymaster.fundStrategy{ value: 50 ether }(strategy1);

        // Set explicit maxSingleOpCost to bypass DEFAULT_MAX_GAS cap for high maxCost
        vm.prank(manager);
        paymaster.setMaxSingleOpCost(strategy1, 11 ether);

        gasCost = bound(gasCost, 1, 10 ether);
        bytes memory context = _validateOp(strategy1, 11 ether);

        vm.prank(address(mockEntryPoint));
        paymaster.postOp(IPaymaster.PostOpMode.opSucceeded, context, gasCost, 0);

        assertEq(paymaster.getStrategyBudget(strategy1).balance, 50 ether - gasCost);
        assertEq(paymaster.getStrategyBudget(strategy1).totalDebited, gasCost);
    }

    /*//////////////////////////////////////////////////////////////
                    MANAGEMENT FUNCTION TESTS
    //////////////////////////////////////////////////////////////*/

    function test_SetMaxSingleOpCost() public {
        vm.prank(manager);
        paymaster.setMaxSingleOpCost(strategy1, 0.5 ether);

        assertEq(paymaster.getStrategyBudget(strategy1).maxSingleOpCost, 0.5 ether);
    }

    function test_SetMaxSingleOpCost_EmitsEvent() public {
        vm.expectEmit(true, false, false, true);
        emit ISuperSponsorshipPaymaster.MaxSingleOpCostSet(strategy1, 0.5 ether);

        vm.prank(manager);
        paymaster.setMaxSingleOpCost(strategy1, 0.5 ether);
    }

    function test_SetMaxSingleOpCost_ResetToZero() public {
        vm.startPrank(manager);
        paymaster.setMaxSingleOpCost(strategy1, 0.5 ether);
        paymaster.setMaxSingleOpCost(strategy1, 0);
        vm.stopPrank();

        assertEq(paymaster.getStrategyBudget(strategy1).maxSingleOpCost, 0);
    }

    function test_SetMaxSingleOpCost_RevertsNonManagerRole() public {
        vm.prank(randomUser);
        vm.expectRevert(
            abi.encodeWithSelector(
                IAccessControl.AccessControlUnauthorizedAccount.selector, randomUser, MANAGER_ROLE
            )
        );
        paymaster.setMaxSingleOpCost(strategy1, 0.5 ether);
    }

    function test_SetMaxSingleOpCost_RevertsZeroAddress() public {
        vm.prank(manager);
        vm.expectRevert(ISuperSponsorshipPaymaster.ZERO_ADDRESS.selector);
        paymaster.setMaxSingleOpCost(address(0), 0.5 ether);
    }

    function test_PauseStrategy() public {
        vm.prank(manager);
        paymaster.pauseStrategy(strategy1);

        assertTrue(paymaster.getStrategyBudget(strategy1).paused);
    }

    function test_PauseStrategy_EmitsEvent() public {
        vm.expectEmit(true, false, false, false);
        emit ISuperSponsorshipPaymaster.StrategyPaused(strategy1);

        vm.prank(manager);
        paymaster.pauseStrategy(strategy1);
    }

    function test_PauseStrategy_RevertsZeroAddress() public {
        vm.prank(manager);
        vm.expectRevert(ISuperSponsorshipPaymaster.ZERO_ADDRESS.selector);
        paymaster.pauseStrategy(address(0));
    }

    function test_UnpauseStrategy() public {
        vm.startPrank(manager);
        paymaster.pauseStrategy(strategy1);
        assertTrue(paymaster.getStrategyBudget(strategy1).paused);

        paymaster.unpauseStrategy(strategy1);
        assertFalse(paymaster.getStrategyBudget(strategy1).paused);
        vm.stopPrank();
    }

    function test_UnpauseStrategy_EmitsEvent() public {
        vm.prank(manager);
        paymaster.pauseStrategy(strategy1);

        vm.expectEmit(true, false, false, false);
        emit ISuperSponsorshipPaymaster.StrategyUnpaused(strategy1);

        vm.prank(manager);
        paymaster.unpauseStrategy(strategy1);
    }

    function test_UnpauseStrategy_RevertsZeroAddress() public {
        vm.prank(manager);
        vm.expectRevert(ISuperSponsorshipPaymaster.ZERO_ADDRESS.selector);
        paymaster.unpauseStrategy(address(0));
    }

    function test_PauseStrategy_RevertsNonManagerRole() public {
        vm.prank(randomUser);
        vm.expectRevert(
            abi.encodeWithSelector(
                IAccessControl.AccessControlUnauthorizedAccount.selector, randomUser, MANAGER_ROLE
            )
        );
        paymaster.pauseStrategy(strategy1);
    }

    function test_UnpauseStrategy_RevertsNonManagerRole() public {
        vm.prank(randomUser);
        vm.expectRevert(
            abi.encodeWithSelector(
                IAccessControl.AccessControlUnauthorizedAccount.selector, randomUser, MANAGER_ROLE
            )
        );
        paymaster.unpauseStrategy(strategy1);
    }

    /*//////////////////////////////////////////////////////////////
                        ADMIN FUNCTION TESTS
    //////////////////////////////////////////////////////////////*/

    function test_SetPostOpGasOverhead() public {
        vm.prank(admin);
        paymaster.setPostOpGasOverhead(50_000);

        assertEq(paymaster.postOpGasOverhead(), 50_000);
    }

    function test_SetPostOpGasOverhead_EmitsEvent() public {
        vm.expectEmit(false, false, false, true);
        emit ISuperSponsorshipPaymaster.PostOpGasOverheadSet(50_000);

        vm.prank(admin);
        paymaster.setPostOpGasOverhead(50_000);
    }

    function test_SetPostOpGasOverhead_AcceptsMinValue() public {
        vm.prank(admin);
        paymaster.setPostOpGasOverhead(10_000);
        assertEq(paymaster.postOpGasOverhead(), 10_000);
    }

    function test_SetPostOpGasOverhead_AcceptsMaxValue() public {
        vm.prank(admin);
        paymaster.setPostOpGasOverhead(500_000);
        assertEq(paymaster.postOpGasOverhead(), 500_000);
    }

    function test_MaxGasPerOp_DefaultsTo3M() public view {
        assertEq(paymaster.DEFAULT_MAX_GAS(), 3_000_000);
        assertEq(paymaster.maxGasPerOp(), 3_000_000);
    }

    function test_SetMaxGasPerOp_ChangesTheDefaultCap() public {
        vm.prank(funder);
        paymaster.fundStrategy{ value: 10 ether }(strategy1);

        // 1.5 ether + 1 is above 3M * 500 gwei: rejected under the default
        PackedUserOperation memory userOp = _createUserOp(strategy1);
        vm.prank(address(mockEntryPoint));
        vm.expectRevert(ISuperSponsorshipPaymaster.EXCEEDS_SINGLE_OP_CAP.selector);
        paymaster.validatePaymasterUserOp(userOp, bytes32(0), 1.5 ether + 1);

        vm.expectEmit(false, false, false, true);
        emit ISuperSponsorshipPaymaster.MaxGasPerOpSet(4_000_000);
        vm.prank(admin);
        paymaster.setMaxGasPerOp(4_000_000);
        assertEq(paymaster.maxGasPerOp(), 4_000_000);

        // 4M * 500 gwei = 2 ether now passes
        vm.prank(address(mockEntryPoint));
        (, uint256 validationData) = paymaster.validatePaymasterUserOp(userOp, bytes32(0), 2 ether);
        assertEq(validationData, 0);
    }

    function test_SetMaxGasPerOp_ZeroResetsToDefault() public {
        vm.startPrank(admin);
        paymaster.setMaxGasPerOp(1_000_000);
        assertEq(paymaster.maxGasPerOp(), 1_000_000);
        paymaster.setMaxGasPerOp(0);
        vm.stopPrank();
        assertEq(paymaster.maxGasPerOp(), paymaster.DEFAULT_MAX_GAS());
    }

    function test_SetMaxGasPerOp_RevertsAboveLimit() public {
        uint256 limit = paymaster.MAX_GAS_PER_OP_LIMIT();
        vm.prank(admin);
        vm.expectRevert(ISuperSponsorshipPaymaster.INVALID_MAX_GAS_PER_OP.selector);
        paymaster.setMaxGasPerOp(limit + 1);

        vm.prank(admin);
        paymaster.setMaxGasPerOp(limit);
        assertEq(paymaster.maxGasPerOp(), limit);
    }

    function test_SetMaxGasPerOp_RevertsNonAdmin() public {
        bytes32 adminRole = paymaster.DEFAULT_ADMIN_ROLE();
        vm.prank(manager);
        vm.expectRevert(
            abi.encodeWithSelector(IAccessControl.AccessControlUnauthorizedAccount.selector, manager, adminRole)
        );
        paymaster.setMaxGasPerOp(2_000_000);
    }

    function test_SetPostOpGasOverhead_RevertsBelowMinimum() public {
        vm.prank(admin);
        vm.expectRevert(ISuperSponsorshipPaymaster.POST_OP_OVERHEAD_BELOW_MINIMUM.selector);
        paymaster.setPostOpGasOverhead(9999);
    }

    function test_SetPostOpGasOverhead_RevertsExceedsMax() public {
        vm.prank(admin);
        vm.expectRevert(ISuperSponsorshipPaymaster.EXCEEDS_MAX_POST_OP_OVERHEAD.selector);
        paymaster.setPostOpGasOverhead(500_001);
    }

    function test_SetPostOpGasOverhead_RevertsNonAdmin() public {
        vm.prank(randomUser);
        vm.expectRevert(
            abi.encodeWithSelector(
                IAccessControl.AccessControlUnauthorizedAccount.selector, randomUser, bytes32(0)
            )
        );
        paymaster.setPostOpGasOverhead(50_000);
    }

    function test_SetGlobalPause_On() public {
        vm.prank(admin);
        paymaster.setGlobalPause(true);

        assertTrue(paymaster.globalPaused());
    }

    function test_SetGlobalPause_Off() public {
        vm.startPrank(admin);
        paymaster.setGlobalPause(true);
        paymaster.setGlobalPause(false);
        vm.stopPrank();

        assertFalse(paymaster.globalPaused());
    }

    function test_SetGlobalPause_EmitsEvent() public {
        vm.expectEmit(false, false, false, true);
        emit ISuperSponsorshipPaymaster.GlobalPauseSet(true);

        vm.prank(admin);
        paymaster.setGlobalPause(true);
    }

    function test_SetGlobalPause_RevertsNonAdmin() public {
        vm.prank(randomUser);
        vm.expectRevert(
            abi.encodeWithSelector(
                IAccessControl.AccessControlUnauthorizedAccount.selector, randomUser, bytes32(0)
            )
        );
        paymaster.setGlobalPause(true);
    }

    function test_SweepETH() public {
        vm.deal(address(paymaster), 2 ether);

        uint256 recipientBefore = recipient.balance;

        vm.prank(admin);
        paymaster.sweepETH(recipient);

        assertEq(recipient.balance - recipientBefore, 2 ether);
        assertEq(address(paymaster).balance, 0);
    }

    function test_SweepETH_EmitsEvent() public {
        vm.deal(address(paymaster), 2 ether);

        vm.expectEmit(true, false, false, true);
        emit ISuperSponsorshipPaymaster.ETHSwept(recipient, 2 ether);

        vm.prank(admin);
        paymaster.sweepETH(recipient);
    }

    function test_SweepETH_NoOpWhenZeroBalance() public {
        assertEq(address(paymaster).balance, 0);

        uint256 recipientBefore = recipient.balance;

        vm.prank(admin);
        paymaster.sweepETH(recipient);

        assertEq(recipient.balance, recipientBefore);
    }

    function test_SweepETH_RevertsZeroAddress() public {
        vm.deal(address(paymaster), 1 ether);

        vm.prank(admin);
        vm.expectRevert(ISuperSponsorshipPaymaster.ZERO_ADDRESS.selector);
        paymaster.sweepETH(address(0));
    }

    function test_SweepETH_RevertsNonAdmin() public {
        vm.prank(randomUser);
        vm.expectRevert(
            abi.encodeWithSelector(
                IAccessControl.AccessControlUnauthorizedAccount.selector, randomUser, bytes32(0)
            )
        );
        paymaster.sweepETH(recipient);
    }

    /*//////////////////////////////////////////////////////////////
                        RECONCILE TESTS
    //////////////////////////////////////////////////////////////*/

    function test_Reconcile_AdjustsTotalAllocated() public {
        vm.prank(funder);
        paymaster.fundStrategy{ value: 10 ether }(strategy1);

        // Simulate drift: reduce EP deposit below totalAllocated
        mockEntryPoint.setDeposit(address(paymaster), 8 ether);

        assertEq(paymaster.totalAllocated(), 10 ether);

        vm.prank(admin);
        paymaster.reconcile();

        assertEq(paymaster.totalAllocated(), 8 ether);
        // Auto-pauses when drift is corrected
        assertTrue(paymaster.globalPaused());
    }

    function test_Reconcile_EmitsEvent() public {
        vm.prank(funder);
        paymaster.fundStrategy{ value: 10 ether }(strategy1);

        mockEntryPoint.setDeposit(address(paymaster), 7 ether);

        vm.expectEmit(false, false, false, true);
        emit ISuperSponsorshipPaymaster.GlobalPauseSet(true);
        vm.expectEmit(false, false, false, true);
        emit ISuperSponsorshipPaymaster.Reconciled(3 ether);

        vm.prank(admin);
        paymaster.reconcile();
    }

    function test_Reconcile_NoOpWhenNoDrift() public {
        vm.prank(funder);
        paymaster.fundStrategy{ value: 10 ether }(strategy1);

        // No drift: EP deposit == totalAllocated
        uint256 allocatedBefore = paymaster.totalAllocated();

        vm.prank(admin);
        paymaster.reconcile();

        assertEq(paymaster.totalAllocated(), allocatedBefore);
        // No drift → no auto-pause
        assertFalse(paymaster.globalPaused());
    }

    function test_Reconcile_RevertsNonAdmin() public {
        vm.prank(randomUser);
        vm.expectRevert(
            abi.encodeWithSelector(
                IAccessControl.AccessControlUnauthorizedAccount.selector, randomUser, bytes32(0)
            )
        );
        paymaster.reconcile();
    }

    /*//////////////////////////////////////////////////////////////
                EMERGENCY WITHDRAW FROM ENTRYPOINT TESTS
    //////////////////////////////////////////////////////////////*/

    function test_EmergencyWithdrawFromEntryPoint() public {
        vm.prank(funder);
        paymaster.fundStrategy{ value: 10 ether }(strategy1);

        uint256 recipientBefore = recipient.balance;

        vm.prank(admin);
        paymaster.emergencyWithdrawFromEntryPoint(recipient, 3 ether);

        assertEq(recipient.balance - recipientBefore, 3 ether);
        assertEq(paymaster.totalAllocated(), 7 ether);
    }

    function test_EmergencyWithdrawFromEntryPoint_EmitsEvent() public {
        vm.prank(funder);
        paymaster.fundStrategy{ value: 10 ether }(strategy1);

        vm.expectEmit(true, false, false, true);
        emit ISuperSponsorshipPaymaster.EmergencyWithdrawn(recipient, 3 ether);

        vm.prank(admin);
        paymaster.emergencyWithdrawFromEntryPoint(recipient, 3 ether);
    }

    function test_EmergencyWithdrawFromEntryPoint_CapsToTotalAllocated() public {
        vm.prank(funder);
        paymaster.fundStrategy{ value: 5 ether }(strategy1);

        // Add extra unallocated deposit
        vm.deal(address(paymaster), 3 ether);
        vm.prank(address(paymaster));
        mockEntryPoint.depositTo{ value: 3 ether }(address(paymaster));

        // Withdraw more than totalAllocated (5 ETH) but within EP deposit (8 ETH)
        vm.prank(admin);
        paymaster.emergencyWithdrawFromEntryPoint(recipient, 7 ether);

        // totalAllocated should be 0 (capped)
        assertEq(paymaster.totalAllocated(), 0);
    }

    function test_EmergencyWithdrawFromEntryPoint_RevertsZeroAddress() public {
        vm.prank(admin);
        vm.expectRevert(ISuperSponsorshipPaymaster.ZERO_ADDRESS.selector);
        paymaster.emergencyWithdrawFromEntryPoint(address(0), 1 ether);
    }

    function test_EmergencyWithdrawFromEntryPoint_RevertsZeroAmount() public {
        vm.prank(admin);
        vm.expectRevert(ISuperSponsorshipPaymaster.ZERO_AMOUNT.selector);
        paymaster.emergencyWithdrawFromEntryPoint(recipient, 0);
    }

    function test_EmergencyWithdrawFromEntryPoint_RevertsNonAdmin() public {
        vm.prank(randomUser);
        vm.expectRevert(
            abi.encodeWithSelector(
                IAccessControl.AccessControlUnauthorizedAccount.selector, randomUser, bytes32(0)
            )
        );
        paymaster.emergencyWithdrawFromEntryPoint(recipient, 1 ether);
    }

    /*//////////////////////////////////////////////////////////////
                        VIEW FUNCTION TESTS
    //////////////////////////////////////////////////////////////*/

    function test_GetStrategyBudget_DefaultValues() public view {
        ISuperSponsorshipPaymaster.StrategyBudget memory budget = paymaster.getStrategyBudget(strategy1);
        assertEq(budget.balance, 0);
        assertEq(budget.totalDebited, 0);
        assertEq(budget.maxSingleOpCost, 0);
        assertFalse(budget.paused);
    }

    function test_GetStrategyBudget_AfterOperations() public {
        vm.prank(funder);
        paymaster.fundStrategy{ value: 5 ether }(strategy1);

        vm.prank(manager);
        paymaster.setMaxSingleOpCost(strategy1, 1 ether);

        bytes memory context = _validateOp(strategy1, 1 ether);
        vm.prank(address(mockEntryPoint));
        paymaster.postOp(IPaymaster.PostOpMode.opSucceeded, context, 0.1 ether, 0);

        ISuperSponsorshipPaymaster.StrategyBudget memory budget = paymaster.getStrategyBudget(strategy1);
        assertEq(budget.balance, 4.9 ether);
        assertEq(budget.totalDebited, 0.1 ether);
        assertEq(budget.maxSingleOpCost, 1 ether);
        assertFalse(budget.paused);
    }

    function test_UnallocatedBalance_NoDeposits() public view {
        assertEq(paymaster.unallocatedBalance(), 0);
    }

    function test_UnallocatedBalance_AllAllocated() public {
        vm.prank(funder);
        paymaster.fundStrategy{ value: 5 ether }(strategy1);

        assertEq(paymaster.unallocatedBalance(), 0);
    }

    function test_UnallocatedBalance_Partial() public {
        vm.prank(funder);
        paymaster.fundStrategy{ value: 5 ether }(strategy1);

        vm.deal(address(paymaster), 3 ether);
        vm.prank(address(paymaster));
        mockEntryPoint.depositTo{ value: 3 ether }(address(paymaster));

        assertEq(paymaster.unallocatedBalance(), 3 ether);
    }

    function test_UnallocatedBalance_AfterPostOpDebit() public {
        vm.prank(funder);
        paymaster.fundStrategy{ value: 5 ether }(strategy1);

        bytes memory context = _validateOp(strategy1, 1.5 ether);
        vm.prank(address(mockEntryPoint));
        paymaster.postOp(IPaymaster.PostOpMode.opSucceeded, context, 1 ether, 0);

        // EP still has 5 ether deposit (mock doesn't auto-debit)
        // totalAllocated = 5 - 1 = 4
        // unallocated = 5 - 4 = 1
        assertEq(paymaster.unallocatedBalance(), 1 ether);
    }

    function test_TotalAllocated_TracksFundAndWithdraw() public {
        vm.startPrank(funder);
        paymaster.fundStrategy{ value: 3 ether }(strategy1);
        paymaster.fundStrategy{ value: 2 ether }(strategy2);
        assertEq(paymaster.totalAllocated(), 5 ether);

        paymaster.withdrawStrategyFunds(strategy1, recipient, 1 ether);
        assertEq(paymaster.totalAllocated(), 4 ether);
        vm.stopPrank();
    }

    function test_Receive_AcceptsETH() public {
        vm.deal(randomUser, 1 ether);
        vm.prank(randomUser);
        (bool success,) = address(paymaster).call{ value: 1 ether }("");
        assertTrue(success);
        assertEq(address(paymaster).balance, 1 ether);
    }

    function test_GetDeposit() public {
        vm.prank(funder);
        paymaster.fundStrategy{ value: 5 ether }(strategy1);

        assertEq(paymaster.getDeposit(), 5 ether);
    }

    /*//////////////////////////////////////////////////////////////
                    SUPPORTS INTERFACE TESTS
    //////////////////////////////////////////////////////////////*/

    function test_SupportsInterface_IPaymaster() public view {
        assertTrue(paymaster.supportsInterface(type(IPaymaster).interfaceId));
    }

    function test_SupportsInterface_IAccessControl() public view {
        assertTrue(paymaster.supportsInterface(type(IAccessControl).interfaceId));
    }

    function test_SupportsInterface_IERC165() public view {
        assertTrue(paymaster.supportsInterface(type(IERC165).interfaceId));
    }

    function test_SupportsInterface_RandomInterfaceFails() public view {
        assertFalse(paymaster.supportsInterface(bytes4(0xdeadbeef)));
    }

    /*//////////////////////////////////////////////////////////////
                    ROLE MANAGEMENT TESTS
    //////////////////////////////////////////////////////////////*/

    function test_AdminCanGrantFundingRole() public {
        address newFunder = makeAddr("newFunder");

        vm.prank(admin);
        paymaster.grantRole(FUNDING_ROLE, newFunder);

        assertTrue(paymaster.hasRole(FUNDING_ROLE, newFunder));
    }

    function test_AdminCanGrantManagerRole() public {
        address newManager = makeAddr("newManager");

        vm.prank(admin);
        paymaster.grantRole(MANAGER_ROLE, newManager);

        assertTrue(paymaster.hasRole(MANAGER_ROLE, newManager));
    }

    function test_AdminCanRevokeRoles() public {
        vm.startPrank(admin);
        paymaster.revokeRole(FUNDING_ROLE, funder);
        paymaster.revokeRole(MANAGER_ROLE, manager);
        vm.stopPrank();

        assertFalse(paymaster.hasRole(FUNDING_ROLE, funder));
        assertFalse(paymaster.hasRole(MANAGER_ROLE, manager));
    }

    function test_NonAdminCannotGrantRoles() public {
        address newFunder = makeAddr("newFunder");

        vm.prank(funder);
        vm.expectRevert(
            abi.encodeWithSelector(
                IAccessControl.AccessControlUnauthorizedAccount.selector, funder, bytes32(0)
            )
        );
        paymaster.grantRole(FUNDING_ROLE, newFunder);
    }

    /*//////////////////////////////////////////////////////////////
                    MULTI-STRATEGY FLOW TESTS
    //////////////////////////////////////////////////////////////*/

    function test_MultiStrategy_IndependentBudgets() public {
        vm.startPrank(funder);
        paymaster.fundStrategy{ value: 5 ether }(strategy1);
        paymaster.fundStrategy{ value: 3 ether }(strategy2);
        vm.stopPrank();

        // Debit strategy1
        bytes memory ctx1 = _validateOp(strategy1, 1.5 ether);
        vm.prank(address(mockEntryPoint));
        paymaster.postOp(IPaymaster.PostOpMode.opSucceeded, ctx1, 1 ether, 0);

        // strategy1 affected, strategy2 untouched
        assertEq(paymaster.getStrategyBudget(strategy1).balance, 4 ether);
        assertEq(paymaster.getStrategyBudget(strategy2).balance, 3 ether);
        assertEq(paymaster.totalAllocated(), 7 ether);
    }

    function test_MultiStrategy_PauseIsolation() public {
        vm.startPrank(funder);
        paymaster.fundStrategy{ value: 5 ether }(strategy1);
        paymaster.fundStrategy{ value: 5 ether }(strategy2);
        vm.stopPrank();

        vm.prank(manager);
        paymaster.pauseStrategy(strategy1);

        PackedUserOperation memory userOp1 = _createUserOp(strategy1);
        vm.prank(address(mockEntryPoint));
        vm.expectRevert(ISuperSponsorshipPaymaster.STRATEGY_PAUSED.selector);
        paymaster.validatePaymasterUserOp(userOp1, bytes32(0), 1 ether);

        PackedUserOperation memory userOp2 = _createUserOp(strategy2);
        vm.prank(address(mockEntryPoint));
        (, uint256 validationData) = paymaster.validatePaymasterUserOp(userOp2, bytes32(0), 1 ether);
        assertEq(validationData, 0);
    }

    function test_MultiStrategy_GlobalPauseAffectsAll() public {
        vm.startPrank(funder);
        paymaster.fundStrategy{ value: 5 ether }(strategy1);
        paymaster.fundStrategy{ value: 5 ether }(strategy2);
        vm.stopPrank();

        vm.prank(admin);
        paymaster.setGlobalPause(true);

        PackedUserOperation memory userOp1 = _createUserOp(strategy1);
        vm.prank(address(mockEntryPoint));
        vm.expectRevert(ISuperSponsorshipPaymaster.GLOBAL_PAUSED.selector);
        paymaster.validatePaymasterUserOp(userOp1, bytes32(0), 1 ether);

        PackedUserOperation memory userOp2 = _createUserOp(strategy2);
        vm.prank(address(mockEntryPoint));
        vm.expectRevert(ISuperSponsorshipPaymaster.GLOBAL_PAUSED.selector);
        paymaster.validatePaymasterUserOp(userOp2, bytes32(0), 1 ether);
    }

    function test_MultiStrategy_ConcurrentOps() public {
        vm.startPrank(funder);
        paymaster.fundStrategy{ value: 5 ether }(strategy1);
        paymaster.fundStrategy{ value: 5 ether }(strategy2);
        paymaster.fundStrategy{ value: 5 ether }(strategy3);
        vm.stopPrank();

        vm.startPrank(address(mockEntryPoint));
        bytes memory ctx1 = _validateOpPranked(strategy1, 1 ether);
        paymaster.postOp(IPaymaster.PostOpMode.opSucceeded, ctx1, 0.1 ether, 0);
        bytes memory ctx2 = _validateOpPranked(strategy2, 1 ether);
        paymaster.postOp(IPaymaster.PostOpMode.opSucceeded, ctx2, 0.2 ether, 0);
        bytes memory ctx3 = _validateOpPranked(strategy3, 1 ether);
        paymaster.postOp(IPaymaster.PostOpMode.opSucceeded, ctx3, 0.3 ether, 0);
        vm.stopPrank();

        assertEq(paymaster.getStrategyBudget(strategy1).balance, 4.9 ether);
        assertEq(paymaster.getStrategyBudget(strategy2).balance, 4.8 ether);
        assertEq(paymaster.getStrategyBudget(strategy3).balance, 4.7 ether);
        assertEq(paymaster.totalAllocated(), 14.4 ether);
    }

    function test_FullLifecycle_FundValidatePostOpWithdraw() public {
        // 1. Fund
        vm.prank(funder);
        paymaster.fundStrategy{ value: 10 ether }(strategy1);

        // 2. Validate (pre-charges)
        PackedUserOperation memory userOp = _createUserOp(strategy1);
        vm.prank(address(mockEntryPoint));
        (bytes memory context, uint256 validationData) =
            paymaster.validatePaymasterUserOp(userOp, bytes32(0), 1 ether);
        assertEq(validationData, 0);

        // 3. PostOp (refunds excess)
        vm.prank(address(mockEntryPoint));
        paymaster.postOp(IPaymaster.PostOpMode.opSucceeded, context, 0.05 ether, 0);

        // 4. Check state
        assertEq(paymaster.getStrategyBudget(strategy1).balance, 9.95 ether);
        assertEq(paymaster.getStrategyBudget(strategy1).totalDebited, 0.05 ether);
        assertEq(paymaster.totalAllocated(), 9.95 ether);

        // 5. Withdraw remaining
        vm.prank(funder);
        paymaster.withdrawStrategyFunds(strategy1, recipient, 9.95 ether);

        assertEq(paymaster.getStrategyBudget(strategy1).balance, 0);
        assertEq(paymaster.totalAllocated(), 0);
    }

    /*//////////////////////////////////////////////////////////////
                    BOUNDARY CONDITION TESTS
    //////////////////////////////////////////////////////////////*/

    function test_ValidatePaymasterUserOp_BudgetExactlyEqualsCost() public {
        vm.prank(funder);
        paymaster.fundStrategy{ value: 1 ether }(strategy1);

        PackedUserOperation memory userOp = _createUserOp(strategy1);

        vm.prank(address(mockEntryPoint));
        (, uint256 validationData) = paymaster.validatePaymasterUserOp(userOp, bytes32(0), 1 ether);
        assertEq(validationData, 0);
    }

    function test_ValidatePaymasterUserOp_BudgetOneLessThanCost() public {
        vm.prank(funder);
        paymaster.fundStrategy{ value: 1 ether - 1 }(strategy1);

        PackedUserOperation memory userOp = _createUserOp(strategy1);

        vm.prank(address(mockEntryPoint));
        vm.expectRevert(ISuperSponsorshipPaymaster.INSUFFICIENT_STRATEGY_BUDGET.selector);
        paymaster.validatePaymasterUserOp(userOp, bytes32(0), 1 ether);
    }

    function test_ValidatePaymasterUserOp_MaxSingleOpCostExactlyEqualsCost() public {
        vm.prank(funder);
        paymaster.fundStrategy{ value: 10 ether }(strategy1);

        vm.prank(manager);
        paymaster.setMaxSingleOpCost(strategy1, 1 ether);

        PackedUserOperation memory userOp = _createUserOp(strategy1);

        vm.prank(address(mockEntryPoint));
        (, uint256 validationData) = paymaster.validatePaymasterUserOp(userOp, bytes32(0), 1 ether);
        assertEq(validationData, 0);
    }

    function test_ValidatePaymasterUserOp_MaxSingleOpCostOneLessThanCost() public {
        vm.prank(funder);
        paymaster.fundStrategy{ value: 10 ether }(strategy1);

        vm.prank(manager);
        paymaster.setMaxSingleOpCost(strategy1, 1 ether - 1);

        PackedUserOperation memory userOp = _createUserOp(strategy1);

        vm.prank(address(mockEntryPoint));
        vm.expectRevert(ISuperSponsorshipPaymaster.EXCEEDS_SINGLE_OP_CAP.selector);
        paymaster.validatePaymasterUserOp(userOp, bytes32(0), 1 ether);
    }

    function test_WithdrawStrategyFunds_ExactBalanceWithdraw() public {
        vm.prank(funder);
        paymaster.fundStrategy{ value: 5 ether }(strategy1);

        vm.prank(funder);
        paymaster.withdrawStrategyFunds(strategy1, recipient, 5 ether);

        assertEq(paymaster.getStrategyBudget(strategy1).balance, 0);
        assertEq(paymaster.totalAllocated(), 0);
    }

    function test_WithdrawStrategyFunds_OneMoreThanBalance() public {
        vm.prank(funder);
        paymaster.fundStrategy{ value: 5 ether }(strategy1);

        vm.prank(funder);
        vm.expectRevert(ISuperSponsorshipPaymaster.WITHDRAW_EXCEEDS_BALANCE.selector);
        paymaster.withdrawStrategyFunds(strategy1, recipient, 5 ether + 1);
    }

    function test_CreditStrategy_ExactUnallocatedBalance() public {
        vm.deal(address(paymaster), 5 ether);
        vm.prank(address(paymaster));
        mockEntryPoint.depositTo{ value: 5 ether }(address(paymaster));

        vm.prank(funder);
        paymaster.creditStrategy(strategy1, 5 ether);

        assertEq(paymaster.unallocatedBalance(), 0);
        assertEq(paymaster.getStrategyBudget(strategy1).balance, 5 ether);
    }

    function test_CreditStrategy_OneMoreThanUnallocated() public {
        vm.deal(address(paymaster), 5 ether);
        vm.prank(address(paymaster));
        mockEntryPoint.depositTo{ value: 5 ether }(address(paymaster));

        vm.prank(funder);
        vm.expectRevert(ISuperSponsorshipPaymaster.INSUFFICIENT_UNALLOCATED_BALANCE.selector);
        paymaster.creditStrategy(strategy1, 5 ether + 1);
    }

    /*//////////////////////////////////////////////////////////////
                    ARITHMETIC EDGE CASES
    //////////////////////////////////////////////////////////////*/

    function test_PostOp_MinimalGasCost() public {
        vm.prank(funder);
        paymaster.fundStrategy{ value: 10 ether }(strategy1);

        bytes memory context = _validateOp(strategy1, 1 ether);

        // 1 wei gas cost
        vm.prank(address(mockEntryPoint));
        paymaster.postOp(IPaymaster.PostOpMode.opSucceeded, context, 1, 0);

        assertEq(paymaster.getStrategyBudget(strategy1).balance, 10 ether - 1);
        assertEq(paymaster.getStrategyBudget(strategy1).totalDebited, 1);
    }

    function test_PostOp_OverheadWithLargeFeePerGas() public {
        vm.prank(funder);
        paymaster.fundStrategy{ value: 100 ether }(strategy1);

        vm.prank(admin);
        paymaster.setPostOpGasOverhead(100_000);

        // Set explicit maxSingleOpCost to bypass DEFAULT_MAX_GAS cap for high maxCost
        vm.prank(manager);
        paymaster.setMaxSingleOpCost(strategy1, 10 ether);

        uint256 actualGasCost = 0.5 ether;
        uint256 feePerGas = 100 gwei;
        // untracked bound = postOpGasLimit 50k + penalty 0 (execution limit fully used) + overhead 100k
        uint256 expectedCost = actualGasCost + ((50_000 + 100_000) * feePerGas);

        bytes memory context = _validateOp(strategy1, 10 ether);

        vm.prank(address(mockEntryPoint));
        paymaster.postOp(IPaymaster.PostOpMode.opSucceeded, context, actualGasCost, feePerGas);

        assertEq(paymaster.getStrategyBudget(strategy1).balance, 100 ether - expectedCost);
    }

    function test_PostOp_ZeroGasCost() public {
        vm.prank(funder);
        paymaster.fundStrategy{ value: 10 ether }(strategy1);

        bytes memory context = _validateOp(strategy1, 1 ether);

        vm.prank(address(mockEntryPoint));
        paymaster.postOp(IPaymaster.PostOpMode.opSucceeded, context, 0, 0);

        // Balance unchanged (0 gas cost + 0 overhead effect)
        assertEq(paymaster.getStrategyBudget(strategy1).balance, 10 ether);
        assertEq(paymaster.getStrategyBudget(strategy1).totalDebited, 0);
    }

    function test_PostOp_ZeroGasCostWithOverhead() public {
        vm.prank(funder);
        paymaster.fundStrategy{ value: 10 ether }(strategy1);

        vm.prank(admin);
        paymaster.setPostOpGasOverhead(50_000);

        uint256 feePerGas = 10 gwei;
        // Nothing used: the whole 200k execution limit is unused, penalty bound = 20k.
        // untracked bound = postOpGasLimit 50k + penalty 20k + overhead 50k
        uint256 expectedCost = (50_000 + 20_000 + 50_000) * feePerGas;

        bytes memory context = _validateOp(strategy1, 1 ether);

        vm.prank(address(mockEntryPoint));
        paymaster.postOp(IPaymaster.PostOpMode.opSucceeded, context, 0, feePerGas);

        assertEq(paymaster.getStrategyBudget(strategy1).balance, 10 ether - expectedCost);
    }

    function test_FundStrategy_SmallAmount() public {
        vm.prank(funder);
        paymaster.fundStrategy{ value: 1 }(strategy1);

        assertEq(paymaster.getStrategyBudget(strategy1).balance, 1);
        assertEq(paymaster.totalAllocated(), 1);
    }

    function testFuzz_FundAndWithdraw(uint256 fundAmount, uint256 withdrawAmount) public {
        fundAmount = bound(fundAmount, 1, 50 ether);
        withdrawAmount = bound(withdrawAmount, 1, fundAmount);

        vm.deal(funder, fundAmount);

        vm.prank(funder);
        paymaster.fundStrategy{ value: fundAmount }(strategy1);

        vm.prank(funder);
        paymaster.withdrawStrategyFunds(strategy1, recipient, withdrawAmount);

        assertEq(paymaster.getStrategyBudget(strategy1).balance, fundAmount - withdrawAmount);
        assertEq(paymaster.totalAllocated(), fundAmount - withdrawAmount);
    }

    function testFuzz_CreditStrategy(uint256 depositAmount, uint256 creditAmount) public {
        depositAmount = bound(depositAmount, 1, 50 ether);
        creditAmount = bound(creditAmount, 1, depositAmount);

        vm.deal(address(paymaster), depositAmount);
        vm.prank(address(paymaster));
        mockEntryPoint.depositTo{ value: depositAmount }(address(paymaster));

        vm.prank(funder);
        paymaster.creditStrategy(strategy1, creditAmount);

        assertEq(paymaster.getStrategyBudget(strategy1).balance, creditAmount);
        assertEq(paymaster.unallocatedBalance(), depositAmount - creditAmount);
    }

    /*//////////////////////////////////////////////////////////////
                    MULTI-OP SEQUENTIAL TESTS
    //////////////////////////////////////////////////////////////*/

    function test_MultipleValidateAndPostOp_SameStrategy() public {
        vm.prank(funder);
        paymaster.fundStrategy{ value: 10 ether }(strategy1);

        // Op 1: validate + postOp
        bytes memory ctx1 = _validateOp(strategy1, 1.5 ether);
        vm.prank(address(mockEntryPoint));
        paymaster.postOp(IPaymaster.PostOpMode.opSucceeded, ctx1, 0.05 ether, 0);

        // Op 2: validate + postOp
        bytes memory ctx2 = _validateOp(strategy1, 1.5 ether);
        vm.prank(address(mockEntryPoint));
        paymaster.postOp(IPaymaster.PostOpMode.opSucceeded, ctx2, 0.03 ether, 0);

        // Op 3: validate + postOp
        bytes memory ctx3 = _validateOp(strategy1, 1.5 ether);
        vm.prank(address(mockEntryPoint));
        paymaster.postOp(IPaymaster.PostOpMode.opSucceeded, ctx3, 0.07 ether, 0);

        ISuperSponsorshipPaymaster.StrategyBudget memory budget = paymaster.getStrategyBudget(strategy1);
        assertEq(budget.totalDebited, 0.15 ether);
        assertEq(budget.balance, 9.85 ether);
        assertEq(paymaster.totalAllocated(), 9.85 ether);
    }

    /*//////////////////////////////////////////////////////////////
                    ROLE TRANSITION TESTS
    //////////////////////////////////////////////////////////////*/

    function test_PauseUnpauseFlowWithOps() public {
        vm.prank(funder);
        paymaster.fundStrategy{ value: 10 ether }(strategy1);

        PackedUserOperation memory userOp = _createUserOp(strategy1);

        // Can validate
        vm.prank(address(mockEntryPoint));
        (, uint256 vd) = paymaster.validatePaymasterUserOp(userOp, bytes32(0), 1 ether);
        assertEq(vd, 0);

        // Pause
        vm.prank(manager);
        paymaster.pauseStrategy(strategy1);

        // Cannot validate (budget was reduced by pre-charge above, but pause check comes first)
        vm.prank(address(mockEntryPoint));
        vm.expectRevert(ISuperSponsorshipPaymaster.STRATEGY_PAUSED.selector);
        paymaster.validatePaymasterUserOp(userOp, bytes32(0), 1 ether);

        // Unpause
        vm.prank(manager);
        paymaster.unpauseStrategy(strategy1);

        // Can validate again
        vm.prank(address(mockEntryPoint));
        (, vd) = paymaster.validatePaymasterUserOp(userOp, bytes32(0), 1 ether);
        assertEq(vd, 0);
    }

    function test_GlobalPauseUnpauseFlowWithOps() public {
        vm.prank(funder);
        paymaster.fundStrategy{ value: 10 ether }(strategy1);

        PackedUserOperation memory userOp = _createUserOp(strategy1);

        // Global pause
        vm.prank(admin);
        paymaster.setGlobalPause(true);

        vm.prank(address(mockEntryPoint));
        vm.expectRevert(ISuperSponsorshipPaymaster.GLOBAL_PAUSED.selector);
        paymaster.validatePaymasterUserOp(userOp, bytes32(0), 1 ether);

        // Global unpause
        vm.prank(admin);
        paymaster.setGlobalPause(false);

        vm.prank(address(mockEntryPoint));
        (, uint256 vd) = paymaster.validatePaymasterUserOp(userOp, bytes32(0), 1 ether);
        assertEq(vd, 0);
    }

    /// @dev fundStrategy is permissionless, so the role's gate is exercised on withdrawal instead.
    function test_RevokeRolePreventsAccess() public {
        vm.prank(funder);
        paymaster.fundStrategy{ value: 1 ether }(strategy1);

        vm.prank(admin);
        paymaster.revokeRole(FUNDING_ROLE, funder);

        vm.prank(funder);
        vm.expectRevert(
            abi.encodeWithSelector(IAccessControl.AccessControlUnauthorizedAccount.selector, funder, FUNDING_ROLE)
        );
        paymaster.withdrawStrategyFunds(strategy1, funder, 1 ether);
    }

    function test_RevokeManagerRolePreventsManagement() public {
        vm.prank(admin);
        paymaster.revokeRole(MANAGER_ROLE, manager);

        vm.prank(manager);
        vm.expectRevert(
            abi.encodeWithSelector(IAccessControl.AccessControlUnauthorizedAccount.selector, manager, MANAGER_ROLE)
        );
        paymaster.pauseStrategy(strategy1);
    }

    /*//////////////////////////////////////////////////////////////
                    STATE INVARIANT TESTS
    //////////////////////////////////////////////////////////////*/

    function test_Invariant_TotalAllocatedEqualsSumOfBalances() public {
        vm.startPrank(funder);
        paymaster.fundStrategy{ value: 3 ether }(strategy1);
        paymaster.fundStrategy{ value: 2 ether }(strategy2);
        paymaster.fundStrategy{ value: 1 ether }(strategy3);
        vm.stopPrank();

        // Debit some
        vm.startPrank(address(mockEntryPoint));
        bytes memory ctx1 = _validateOpPranked(strategy1, 1 ether);
        paymaster.postOp(IPaymaster.PostOpMode.opSucceeded, ctx1, 0.5 ether, 0);
        bytes memory ctx2 = _validateOpPranked(strategy2, 1 ether);
        paymaster.postOp(IPaymaster.PostOpMode.opSucceeded, ctx2, 0.3 ether, 0);
        vm.stopPrank();

        // Withdraw some
        vm.prank(funder);
        paymaster.withdrawStrategyFunds(strategy3, recipient, 0.5 ether);

        uint256 s1 = paymaster.getStrategyBudget(strategy1).balance;
        uint256 s2 = paymaster.getStrategyBudget(strategy2).balance;
        uint256 s3 = paymaster.getStrategyBudget(strategy3).balance;

        assertEq(paymaster.totalAllocated(), s1 + s2 + s3);
    }

    function test_Invariant_BalancePlusTotalDebitedEqualsOriginalFunding() public {
        uint256 fundAmount = 10 ether;

        vm.prank(funder);
        paymaster.fundStrategy{ value: fundAmount }(strategy1);

        // Set explicit maxSingleOpCost to bypass DEFAULT_MAX_GAS cap
        vm.prank(manager);
        paymaster.setMaxSingleOpCost(strategy1, 10 ether);

        // Multiple debits
        vm.startPrank(address(mockEntryPoint));
        bytes memory ctx1 = _validateOpPranked(strategy1, 2 ether);
        paymaster.postOp(IPaymaster.PostOpMode.opSucceeded, ctx1, 1 ether, 0);
        bytes memory ctx2 = _validateOpPranked(strategy1, 3 ether);
        paymaster.postOp(IPaymaster.PostOpMode.opSucceeded, ctx2, 2 ether, 0);
        bytes memory ctx3 = _validateOpPranked(strategy1, 1 ether);
        paymaster.postOp(IPaymaster.PostOpMode.opSucceeded, ctx3, 0.5 ether, 0);
        vm.stopPrank();

        ISuperSponsorshipPaymaster.StrategyBudget memory budget = paymaster.getStrategyBudget(strategy1);
        assertEq(budget.balance + budget.totalDebited, fundAmount);
    }

    function testFuzz_Invariant_BalancePlusTotalDebitedEqualsOriginal(
        uint256 fundAmount,
        uint256 debit1,
        uint256 debit2
    )
        public
    {
        fundAmount = bound(fundAmount, 1 ether, 50 ether);
        debit1 = bound(debit1, 0, fundAmount / 3);
        debit2 = bound(debit2, 0, fundAmount / 3);

        vm.deal(funder, fundAmount);
        vm.prank(funder);
        paymaster.fundStrategy{ value: fundAmount }(strategy1);

        // Set explicit maxSingleOpCost to bypass DEFAULT_MAX_GAS cap for fuzzed values
        vm.prank(manager);
        paymaster.setMaxSingleOpCost(strategy1, 50 ether);

        vm.startPrank(address(mockEntryPoint));
        bytes memory ctx1 = _validateOpPranked(strategy1, debit1 + 1);
        paymaster.postOp(IPaymaster.PostOpMode.opSucceeded, ctx1, debit1, 0);
        bytes memory ctx2 = _validateOpPranked(strategy1, debit2 + 1);
        paymaster.postOp(IPaymaster.PostOpMode.opSucceeded, ctx2, debit2, 0);
        vm.stopPrank();

        ISuperSponsorshipPaymaster.StrategyBudget memory budget = paymaster.getStrategyBudget(strategy1);
        assertEq(budget.balance + budget.totalDebited, fundAmount);
    }

    function test_Invariant_UnallocatedBalancePlusTotalAllocatedEqualsDeposit() public {
        vm.prank(funder);
        paymaster.fundStrategy{ value: 5 ether }(strategy1);

        vm.deal(address(paymaster), 3 ether);
        vm.prank(address(paymaster));
        mockEntryPoint.depositTo{ value: 3 ether }(address(paymaster));

        vm.prank(funder);
        paymaster.creditStrategy(strategy2, 1 ether);

        uint256 deposit = mockEntryPoint.balanceOf(address(paymaster));
        assertEq(paymaster.unallocatedBalance() + paymaster.totalAllocated(), deposit);
    }

    /*//////////////////////////////////////////////////////////////
                    SWEEP ETH EDGE CASES
    //////////////////////////////////////////////////////////////*/

    function test_SweepETH_DoesNotAffectEntryPointDeposit() public {
        vm.prank(funder);
        paymaster.fundStrategy{ value: 5 ether }(strategy1);

        vm.deal(address(paymaster), 2 ether);

        uint256 epDepositBefore = mockEntryPoint.balanceOf(address(paymaster));

        vm.prank(admin);
        paymaster.sweepETH(recipient);

        assertEq(mockEntryPoint.balanceOf(address(paymaster)), epDepositBefore);
        assertEq(paymaster.getStrategyBudget(strategy1).balance, 5 ether);
        assertEq(recipient.balance, 2 ether);
    }

    function test_SweepETH_MultipleCallsWithNewDeposits() public {
        vm.deal(address(paymaster), 1 ether);
        vm.prank(admin);
        paymaster.sweepETH(recipient);
        assertEq(recipient.balance, 1 ether);

        vm.deal(address(paymaster), 0.5 ether);
        vm.prank(admin);
        paymaster.sweepETH(recipient);
        assertEq(recipient.balance, 1.5 ether);
    }

    /*//////////////////////////////////////////////////////////////
                    FUND + CREDIT COMBINED TESTS
    //////////////////////////////////////////////////////////////*/

    function test_FundThenCredit_DifferentStrategies() public {
        vm.prank(funder);
        paymaster.fundStrategy{ value: 10 ether }(strategy1);

        // Set explicit maxSingleOpCost to bypass DEFAULT_MAX_GAS cap
        vm.prank(manager);
        paymaster.setMaxSingleOpCost(strategy1, 10 ether);

        // Debit some from strategy1 (creates unallocated in mock)
        bytes memory context = _validateOp(strategy1, 4 ether);
        vm.prank(address(mockEntryPoint));
        paymaster.postOp(IPaymaster.PostOpMode.opSucceeded, context, 3 ether, 0);

        // Now unallocated = EP deposit - totalAllocated = 10 - 7 = 3
        assertEq(paymaster.unallocatedBalance(), 3 ether);

        // Credit strategy2 from unallocated
        vm.prank(funder);
        paymaster.creditStrategy(strategy2, 2 ether);

        assertEq(paymaster.getStrategyBudget(strategy2).balance, 2 ether);
        assertEq(paymaster.unallocatedBalance(), 1 ether);
    }

    function test_FundMultipleThenWithdrawAll() public {
        vm.startPrank(funder);
        paymaster.fundStrategy{ value: 3 ether }(strategy1);
        paymaster.fundStrategy{ value: 2 ether }(strategy2);
        paymaster.fundStrategy{ value: 1 ether }(strategy3);

        paymaster.withdrawStrategyFunds(strategy1, recipient, 3 ether);
        paymaster.withdrawStrategyFunds(strategy2, recipient, 2 ether);
        paymaster.withdrawStrategyFunds(strategy3, recipient, 1 ether);
        vm.stopPrank();

        assertEq(paymaster.totalAllocated(), 0);
        assertEq(paymaster.getStrategyBudget(strategy1).balance, 0);
        assertEq(paymaster.getStrategyBudget(strategy2).balance, 0);
        assertEq(paymaster.getStrategyBudget(strategy3).balance, 0);
    }

    /*//////////////////////////////////////////////////////////////
                    MANAGEMENT STATE TESTS
    //////////////////////////////////////////////////////////////*/

    function test_PauseAlreadyPausedStrategy() public {
        vm.startPrank(manager);
        paymaster.pauseStrategy(strategy1);
        paymaster.pauseStrategy(strategy1);
        vm.stopPrank();

        assertTrue(paymaster.getStrategyBudget(strategy1).paused);
    }

    function test_UnpauseAlreadyUnpausedStrategy() public {
        vm.prank(manager);
        paymaster.unpauseStrategy(strategy1);

        assertFalse(paymaster.getStrategyBudget(strategy1).paused);
    }

    function test_SetMaxSingleOpCost_UpdateExistingValue() public {
        vm.startPrank(manager);
        paymaster.setMaxSingleOpCost(strategy1, 1 ether);
        assertEq(paymaster.getStrategyBudget(strategy1).maxSingleOpCost, 1 ether);

        paymaster.setMaxSingleOpCost(strategy1, 2 ether);
        assertEq(paymaster.getStrategyBudget(strategy1).maxSingleOpCost, 2 ether);
        vm.stopPrank();
    }

    function test_SetPostOpGasOverhead_UpdateValue() public {
        vm.startPrank(admin);
        paymaster.setPostOpGasOverhead(50_000);
        assertEq(paymaster.postOpGasOverhead(), 50_000);

        paymaster.setPostOpGasOverhead(100_000);
        assertEq(paymaster.postOpGasOverhead(), 100_000);

        paymaster.setPostOpGasOverhead(10_000);
        assertEq(paymaster.postOpGasOverhead(), 10_000);
        vm.stopPrank();
    }

    /*//////////////////////////////////////////////////////////////
                    RECEIVE + UNALLOCATED TESTS
    //////////////////////////////////////////////////////////////*/

    function test_Receive_IncreasesContractBalanceNotDeposit() public {
        vm.deal(randomUser, 5 ether);
        vm.prank(randomUser);
        (bool success,) = address(paymaster).call{ value: 5 ether }("");
        assertTrue(success);

        assertEq(address(paymaster).balance, 5 ether);
        assertEq(mockEntryPoint.balanceOf(address(paymaster)), 0);
        assertEq(paymaster.unallocatedBalance(), 0);
    }

    function test_UnallocatedBalance_AfterWithdraw() public {
        vm.prank(funder);
        paymaster.fundStrategy{ value: 10 ether }(strategy1);

        vm.prank(funder);
        paymaster.withdrawStrategyFunds(strategy1, recipient, 4 ether);

        assertEq(paymaster.unallocatedBalance(), 0);
    }

    /*//////////////////////////////////////////////////////////////
                    FULL LIFECYCLE COMPLEX TESTS
    //////////////////////////////////////////////////////////////*/

    function test_ComplexLifecycle_FundCreditDebitWithdraw() public {
        // 1. Fund strategy1 with 10 ETH
        vm.prank(funder);
        paymaster.fundStrategy{ value: 10 ether }(strategy1);

        // Set explicit maxSingleOpCost to bypass DEFAULT_MAX_GAS cap
        vm.prank(manager);
        paymaster.setMaxSingleOpCost(strategy1, 10 ether);

        // 2. Debit 2 ETH from strategy1 (creates unallocated in mock)
        bytes memory ctx = _validateOp(strategy1, 3 ether);
        vm.prank(address(mockEntryPoint));
        paymaster.postOp(IPaymaster.PostOpMode.opSucceeded, ctx, 2 ether, 0);

        // 3. Credit 1 ETH to strategy2 from unallocated
        vm.prank(funder);
        paymaster.creditStrategy(strategy2, 1 ether);

        // 4. Fund strategy3 with 3 ETH
        vm.prank(funder);
        paymaster.fundStrategy{ value: 3 ether }(strategy3);

        // 5. Verify state
        assertEq(paymaster.getStrategyBudget(strategy1).balance, 8 ether);
        assertEq(paymaster.getStrategyBudget(strategy2).balance, 1 ether);
        assertEq(paymaster.getStrategyBudget(strategy3).balance, 3 ether);
        assertEq(paymaster.totalAllocated(), 12 ether);
        assertEq(paymaster.unallocatedBalance(), 1 ether); // 10 + 3 EP deposit - 12 allocated

        // 6. Withdraw from strategy1
        vm.prank(funder);
        paymaster.withdrawStrategyFunds(strategy1, recipient, 3 ether);

        assertEq(paymaster.getStrategyBudget(strategy1).balance, 5 ether);
        assertEq(paymaster.totalAllocated(), 9 ether);
    }

    function test_FundSameStrategyFromMultipleFunders() public {
        address funder2 = makeAddr("funder2");
        vm.deal(funder2, 100 ether);

        vm.prank(admin);
        paymaster.grantRole(FUNDING_ROLE, funder2);

        vm.prank(funder);
        paymaster.fundStrategy{ value: 3 ether }(strategy1);

        vm.prank(funder2);
        paymaster.fundStrategy{ value: 2 ether }(strategy1);

        assertEq(paymaster.getStrategyBudget(strategy1).balance, 5 ether);
        assertEq(paymaster.totalAllocated(), 5 ether);
    }

    /*//////////////////////////////////////////////////////////////
                    ATTACK REPRODUCTION TESTS
    //////////////////////////////////////////////////////////////*/

    /// @dev Reproduces the real attack: no-op UserOp (empty callData).
    ///      With the calldata validation, empty callData is rejected.
    function test_Attack_NoOpCallDataBlocked() public {
        vm.prank(funder);
        paymaster.fundStrategy{ value: 5 ether }(strategy1);

        // Attacker submits a no-op UserOp (empty callData, mimicking the real attack)
        PackedUserOperation memory attackOp = _createUserOpFull(strategy1, address(0xACC), 150_000, "");

        vm.prank(address(mockEntryPoint));
        vm.expectRevert(ISuperSponsorshipPaymaster.INVALID_CALLDATA.selector);
        paymaster.validatePaymasterUserOp(attackOp, bytes32(0), 1 ether);

        // Verify no funds were drained
        assertEq(paymaster.getStrategyBudget(strategy1).balance, 5 ether);
    }

    /// @dev Attacker uses wrong selector (not Nexus.execute)
    function test_Attack_WrongSelectorBlocked() public {
        vm.prank(funder);
        paymaster.fundStrategy{ value: 5 ether }(strategy1);

        // Build calldata with wrong outer selector
        bytes memory badCallData = abi.encodeWithSelector(bytes4(0xdeadbeef), bytes32(0), bytes("dummy"));
        PackedUserOperation memory attackOp = _createUserOpFull(strategy1, address(0xACC), 150_000, badCallData);

        vm.prank(address(mockEntryPoint));
        vm.expectRevert(ISuperSponsorshipPaymaster.INVALID_CALLDATA.selector);
        paymaster.validatePaymasterUserOp(attackOp, bytes32(0), 1 ether);
    }

    /// @dev Attacker uses correct Nexus selector but wrong execution target
    function test_Attack_WrongExecutionTargetBlocked() public {
        vm.prank(funder);
        paymaster.fundStrategy{ value: 5 ether }(strategy1);

        // Build calldata targeting a random address instead of the executor
        address fakeTarget = makeAddr("fakeTarget");
        bytes memory innerCallData = abi.encodeWithSelector(bytes4(0x09c5eabe), bytes(""));
        bytes memory executionCalldata = abi.encodePacked(fakeTarget, uint256(0), innerCallData);
        bytes memory badCallData = abi.encodeWithSelector(bytes4(0xe9ae5c53), bytes32(0), executionCalldata);

        PackedUserOperation memory attackOp = _createUserOpFull(strategy1, address(0xACC), 150_000, badCallData);

        vm.prank(address(mockEntryPoint));
        vm.expectRevert(ISuperSponsorshipPaymaster.INVALID_CALLDATA.selector);
        paymaster.validatePaymasterUserOp(attackOp, bytes32(0), 1 ether);
    }

    /// @dev Attacker uses correct target but wrong inner selector (not SuperExecutor.execute)
    function test_Attack_WrongInnerSelectorBlocked() public {
        vm.prank(funder);
        paymaster.fundStrategy{ value: 5 ether }(strategy1);

        address executor = paymaster.DEFAULT_ALLOWED_SENDER();
        bytes memory innerCallData = abi.encodeWithSelector(bytes4(0xdeadbeef), bytes(""));
        bytes memory executionCalldata = abi.encodePacked(executor, uint256(0), innerCallData);
        bytes memory badCallData = abi.encodeWithSelector(bytes4(0xe9ae5c53), bytes32(0), executionCalldata);

        PackedUserOperation memory attackOp = _createUserOpFull(strategy1, address(0xACC), 150_000, badCallData);

        vm.prank(address(mockEntryPoint));
        vm.expectRevert(ISuperSponsorshipPaymaster.INVALID_CALLDATA.selector);
        paymaster.validatePaymasterUserOp(attackOp, bytes32(0), 1 ether);
    }

    /// @dev Reproduces the real attack: inflated total gas with valid calldata.
    ///      DEFAULT_MAX_GAS * maxFeePerGas = 4M * 500 gwei = 2 ether cap.
    function test_Attack_InflatedGasLimitBlocked() public {
        // Fund the strategy (no maxSingleOpCost set, so DEFAULT_MAX_GAS applies)
        vm.prank(funder);
        paymaster.fundStrategy{ value: 5 ether }(strategy1);

        // Attacker inflates total gas so maxCost exceeds DEFAULT_MAX_GAS * maxFeePerGas
        PackedUserOperation memory attackOp =
            _createUserOpWithSenderAndGas(strategy1, address(0xACC), 12_000_000);

        vm.prank(address(mockEntryPoint));
        vm.expectRevert(ISuperSponsorshipPaymaster.EXCEEDS_SINGLE_OP_CAP.selector);
        paymaster.validatePaymasterUserOp(attackOp, bytes32(0), 3 ether);

        // Verify no funds were drained
        assertEq(paymaster.getStrategyBudget(strategy1).balance, 5 ether);
    }

    /// @dev Ensures maxCost at exactly DEFAULT_MAX_GAS * maxFeePerGas is allowed (boundary)
    function test_Attack_ExactDefaultMaxCostAllowed() public {
        vm.prank(funder);
        paymaster.fundStrategy{ value: 5 ether }(strategy1);

        PackedUserOperation memory op =
            _createUserOpWithSenderAndGas(strategy1, address(0xACC), 150_000);

        // DEFAULT_MAX_GAS * maxFeePerGas = 3_000_000 * 500 gwei = 1.5 ether (exact boundary)
        vm.prank(address(mockEntryPoint));
        (, uint256 validationData) = paymaster.validatePaymasterUserOp(op, bytes32(0), 1.5 ether);
        assertEq(validationData, 0);
    }

    /// @dev Ensures maxCost at DEFAULT_MAX_GAS * maxFeePerGas + 1 is rejected (boundary)
    function test_Attack_OneOverDefaultMaxCostRejected() public {
        vm.prank(funder);
        paymaster.fundStrategy{ value: 5 ether }(strategy1);

        PackedUserOperation memory op =
            _createUserOpWithSenderAndGas(strategy1, address(0xACC), 150_000);

        vm.prank(address(mockEntryPoint));
        vm.expectRevert(ISuperSponsorshipPaymaster.EXCEEDS_SINGLE_OP_CAP.selector);
        paymaster.validatePaymasterUserOp(op, bytes32(0), 1.5 ether + 1);
    }

    /// @dev When maxSingleOpCost is set, the DEFAULT_MAX_GAS check is bypassed
    ///      and the cost-based cap is used instead.
    function test_Attack_InflatedGasWithMaxSingleOpCostSet() public {
        vm.prank(funder);
        paymaster.fundStrategy{ value: 5 ether }(strategy1);

        // Set an explicit maxSingleOpCost — this disables the callGasLimit check
        vm.prank(manager);
        paymaster.setMaxSingleOpCost(strategy1, 2 ether);

        // High callGasLimit is allowed since maxSingleOpCost is set and maxCost is within cap
        PackedUserOperation memory op =
            _createUserOpWithSenderAndGas(strategy1, address(0xACC), 12_000_000);

        vm.prank(address(mockEntryPoint));
        (, uint256 validationData) = paymaster.validatePaymasterUserOp(op, bytes32(0), 1 ether);
        assertEq(validationData, 0);

        // But if maxCost exceeds the cap, it reverts
        vm.prank(address(mockEntryPoint));
        vm.expectRevert(ISuperSponsorshipPaymaster.EXCEEDS_SINGLE_OP_CAP.selector);
        paymaster.validatePaymasterUserOp(op, bytes32(0), 3 ether);
    }

    /// @dev The legitimate sender with valid calldata can submit UserOps
    function test_Attack_LegitimateCallSucceeds() public {
        vm.prank(funder);
        paymaster.fundStrategy{ value: 5 ether }(strategy1);

        // Valid calldata + allowed sender (set in setUp)
        PackedUserOperation memory op = _createUserOp(strategy1);

        vm.prank(address(mockEntryPoint));
        (, uint256 validationData) = paymaster.validatePaymasterUserOp(op, bytes32(0), 1 ether);
        assertEq(validationData, 0);
    }

    /// @dev Per-strategy sender override restricts userOp.sender
    function test_Attack_PerStrategySenderOverride() public {
        address allowedAccount = makeAddr("allowedAccount");

        vm.prank(funder);
        paymaster.fundStrategy{ value: 5 ether }(strategy1);

        vm.prank(manager);
        paymaster.setAllowedSender(strategy1, allowedAccount);

        // Wrong sender with valid calldata — rejected by sender check
        PackedUserOperation memory op = _createUserOpFull(strategy1, address(0xACC), 150_000, _validCallData(strategy1));

        vm.prank(address(mockEntryPoint));
        vm.expectRevert(ISuperSponsorshipPaymaster.UNAUTHORIZED_SENDER.selector);
        paymaster.validatePaymasterUserOp(op, bytes32(0), 1 ether);

        // Correct sender — passes
        PackedUserOperation memory op2 =
            _createUserOpFull(strategy1, allowedAccount, 150_000, _validCallData(strategy1));

        vm.prank(address(mockEntryPoint));
        (, uint256 validationData) = paymaster.validatePaymasterUserOp(op2, bytes32(0), 1 ether);
        assertEq(validationData, 0);
    }

    /// @dev Full attack scenario: all three defenses (calldata, sender, gas cap)
    function test_Attack_FullScenario_AllDefensesBlock() public {
        address allowedAccount = makeAddr("allowedAccount");

        vm.prank(funder);
        paymaster.fundStrategy{ value: 5 ether }(strategy1);

        vm.prank(manager);
        paymaster.setAllowedSender(strategy1, allowedAccount);

        // Attack vector 1: empty calldata (calldata check fires first)
        PackedUserOperation memory op1 = _createUserOpFull(strategy1, allowedAccount, 150_000, "");
        vm.prank(address(mockEntryPoint));
        vm.expectRevert(ISuperSponsorshipPaymaster.INVALID_CALLDATA.selector);
        paymaster.validatePaymasterUserOp(op1, bytes32(0), 1 ether);

        // Attack vector 2: valid calldata, wrong sender (sender check fires)
        PackedUserOperation memory op2 =
            _createUserOpFull(strategy1, makeAddr("attacker"), 150_000, _validCallData(strategy1));
        vm.prank(address(mockEntryPoint));
        vm.expectRevert(ISuperSponsorshipPaymaster.UNAUTHORIZED_SENDER.selector);
        paymaster.validatePaymasterUserOp(op2, bytes32(0), 1 ether);

        // Attack vector 3: valid calldata, correct sender, inflated maxCost (gas cap fires)
        PackedUserOperation memory op3 =
            _createUserOpFull(strategy1, allowedAccount, 12_000_000, _validCallData(strategy1));
        vm.prank(address(mockEntryPoint));
        vm.expectRevert(ISuperSponsorshipPaymaster.EXCEEDS_SINGLE_OP_CAP.selector);
        paymaster.validatePaymasterUserOp(op3, bytes32(0), 3 ether);

        // No funds drained in any case
        assertEq(paymaster.getStrategyBudget(strategy1).balance, 5 ether);
    }

    /// @dev Strategy isolation: calldata targeting strategy2 can't burn strategy1's budget
    function test_Attack_StrategyIsolation_MismatchReverts() public {
        vm.startPrank(funder);
        paymaster.fundStrategy{ value: 5 ether }(strategy1);
        paymaster.fundStrategy{ value: 5 ether }(strategy2);
        vm.stopPrank();

        // Build calldata targeting strategy2, but bill to strategy1 via paymasterAndData
        bytes memory wrongCallData = _validCallData(strategy2);
        PackedUserOperation memory op = _createUserOpFull(strategy1, address(0xACC), 150_000, wrongCallData);

        vm.prank(address(mockEntryPoint));
        vm.expectRevert(ISuperSponsorshipPaymaster.INVALID_CALLDATA.selector);
        paymaster.validatePaymasterUserOp(op, bytes32(0), 1 ether);

        // Both budgets untouched
        assertEq(paymaster.getStrategyBudget(strategy1).balance, 5 ether);
        assertEq(paymaster.getStrategyBudget(strategy2).balance, 5 ether);
    }

    /*//////////////////////////////////////////////////////////////
                    ALLOWED SENDER MANAGEMENT TESTS
    //////////////////////////////////////////////////////////////*/

    function test_SetAllowedSender() public {
        address executor = makeAddr("executor");

        vm.prank(manager);
        vm.expectEmit(true, true, false, false);
        emit ISuperSponsorshipPaymaster.AllowedSenderSet(strategy1, executor);
        paymaster.setAllowedSender(strategy1, executor);

        assertEq(paymaster.allowedSender(strategy1), executor);
    }

    function test_SetAllowedSender_ResetToZeroBlocksAllOps() public {
        address executor = makeAddr("executor");

        vm.startPrank(manager);
        paymaster.setAllowedSender(strategy1, executor);
        assertEq(paymaster.allowedSender(strategy1), executor);

        // Setting to address(0) blocks all UserOps for this strategy (default-deny)
        paymaster.setAllowedSender(strategy1, address(0));
        assertEq(paymaster.allowedSender(strategy1), address(0));
        vm.stopPrank();
    }

    function test_SetAllowedSender_RevertsZeroStrategy() public {
        vm.prank(manager);
        vm.expectRevert(ISuperSponsorshipPaymaster.ZERO_ADDRESS.selector);
        paymaster.setAllowedSender(address(0), makeAddr("executor"));
    }

    function test_SetAllowedSender_RevertsUnauthorized() public {
        vm.prank(randomUser);
        vm.expectRevert();
        paymaster.setAllowedSender(strategy1, makeAddr("executor"));
    }

    /*//////////////////////////////////////////////////////////////
          PERMISSIONLESS FUNDING: WHO CAN, WHAT HAPPENS, WHAT CANNOT
    //////////////////////////////////////////////////////////////*/

    bytes32 internal constant SIG_SENDER_SET = keccak256("AllowedSenderSet(address,address)");
    bytes32 internal constant SIG_FUNDED = keccak256("StrategyFunded(address,uint256)");

    /// @dev Pure, so it can appear in an argument position after vm.prank/expectRevert without
    ///      consuming them. An external view call there consumes the prank, and the call under
    ///      test then runs unpranked. Pinned to the contract constant in
    ///      test_PF_DefaultSenderIsTheCanonicalExecutor.
    function _default() internal pure returns (address) {
        return 0x183e3171EEf801cE2A29FD48B3b21188f241875d;
    }

    function _fresh(string memory label) internal returns (address s) {
        s = makeAddr(label);
        assertFalse(paymaster.senderInitialized(s), "fresh strategy must be unconfigured");
    }

    function _opFrom(address strategy, address sender) internal view returns (PackedUserOperation memory) {
        return _createUserOpWithSenderAndGas(strategy, sender, 150_000);
    }

    /// @notice Any address can fund any strategy with any positive amount.
    function testFuzz_PF_AnyAddressCanFund(address who, uint96 amount) public {
        vm.assume(who > address(0xff) && who != address(paymaster) && who != address(mockEntryPoint));
        amount = uint96(bound(amount, 1, 1000 ether));
        address s = _fresh("fuzzFresh");
        vm.deal(who, amount);

        vm.prank(who);
        paymaster.fundStrategy{ value: amount }(s);

        assertEq(paymaster.getStrategyBudget(s).balance, amount);
        assertEq(paymaster.totalAllocated(), amount);
        assertEq(mockEntryPoint.balanceOf(address(paymaster)), amount, "every wei lands in the EntryPoint deposit");
    }

    /// @notice A contract can fund: a Safe, a vault factory, a keeper.
    function test_PF_ContractCanFund() public {
        FunderContract f = new FunderContract();
        address s = _fresh("viaContract");
        vm.deal(address(this), 1 ether);

        f.fund{ value: 1 ether }(paymaster, s);

        assertEq(paymaster.getStrategyBudget(s).balance, 1 ether);
        assertEq(paymaster.allowedSender(s), _default());
    }

    function test_PF_ZeroAmountRejectedForAnyone() public {
        vm.prank(randomUser);
        vm.expectRevert(ISuperSponsorshipPaymaster.ZERO_AMOUNT.selector);
        paymaster.fundStrategy{ value: 0 }(strategy1);
    }

    function test_PF_ZeroStrategyRejectedForAnyone() public {
        vm.prank(randomUser);
        vm.expectRevert(ISuperSponsorshipPaymaster.ZERO_ADDRESS.selector);
        paymaster.fundStrategy{ value: 1 ether }(address(0));
    }

    /// @notice Dust from many funders accumulates exactly; no rounding, no minimum.
    function test_PF_ManyDustFundingsAccumulateExactly() public {
        address s = _fresh("dust");
        for (uint256 i = 1; i <= 50; ++i) {
            address who = address(uint160(0x10000 + i));
            vm.deal(who, 1);
            vm.prank(who);
            paymaster.fundStrategy{ value: 1 }(s);
        }
        assertEq(paymaster.getStrategyBudget(s).balance, 50);
        assertEq(paymaster.totalAllocated(), 50);
        assertEq(mockEntryPoint.balanceOf(address(paymaster)), 50);
    }

    /// @notice Funding moves deposit and allocation together, so the unallocated pool is untouched.
    function test_PF_FundingDoesNotChangeUnallocatedBalance() public {
        mockEntryPoint.setDeposit(address(paymaster), 3 ether); // unallocated 3
        assertEq(paymaster.unallocatedBalance(), 3 ether);

        vm.prank(randomUser);
        paymaster.fundStrategy{ value: 1 ether }(strategy1);

        assertEq(paymaster.unallocatedBalance(), 3 ether, "still 3: deposit +1, allocated +1");
    }

    /// @notice A stranger's ETH is spendable only by the allowed sender, through the full
    ///         validate/postOp cycle, and a non-sender is rejected for that same strategy.
    function test_PF_StrangerFundsAreSpendableOnlyByAllowedSender() public {
        address s = _fresh("spend");
        vm.prank(randomUser);
        paymaster.fundStrategy{ value: 2 ether }(s);

        vm.prank(address(mockEntryPoint));
        vm.expectRevert(ISuperSponsorshipPaymaster.UNAUTHORIZED_SENDER.selector);
        paymaster.validatePaymasterUserOp(_opFrom(s, address(0xBAD)), bytes32(0), 1 ether);

        vm.prank(address(mockEntryPoint));
        (bytes memory ctx,) =
            paymaster.validatePaymasterUserOp(_opFrom(s, _default()), bytes32(0), 1 ether);
        vm.prank(address(mockEntryPoint));
        paymaster.postOp(IPaymaster.PostOpMode.opSucceeded, ctx, 0.25 ether, 0);

        ISuperSponsorshipPaymaster.StrategyBudget memory b = paymaster.getStrategyBudget(s);
        assertEq(b.balance, 2 ether - 0.25 ether, "debited the actual cost, refunded the rest");
        assertEq(b.totalDebited, 0.25 ether);
    }

    /// @notice Donation semantics: FUNDING_ROLE can withdraw what a stranger sent.
    function test_PF_FundingRoleCanWithdrawAStrangersDonation() public {
        vm.prank(randomUser);
        paymaster.fundStrategy{ value: 1 ether }(strategy1);

        uint256 before = recipient.balance;
        vm.prank(funder);
        paymaster.withdrawStrategyFunds(strategy1, recipient, 1 ether);

        assertEq(recipient.balance - before, 1 ether);
        assertEq(paymaster.getStrategyBudget(strategy1).balance, 0);
    }

    function test_PF_StrangerCannotCredit() public {
        mockEntryPoint.setDeposit(address(paymaster), 1 ether);
        vm.prank(randomUser);
        vm.expectRevert(
            abi.encodeWithSelector(IAccessControl.AccessControlUnauthorizedAccount.selector, randomUser, FUNDING_ROLE)
        );
        paymaster.creditStrategy(strategy1, 1 ether);
    }

    /// @notice On a first funding the sender event precedes the funding event, exactly once each.
    function test_PF_EventOrderOnFirstFunding() public {
        address s = _fresh("events");
        vm.recordLogs();
        vm.prank(randomUser);
        paymaster.fundStrategy{ value: 1 ether }(s);

        Vm.Log[] memory logs = vm.getRecordedLogs();
        uint256 senderIdx = type(uint256).max;
        uint256 fundedIdx = type(uint256).max;
        uint256 senderCount;
        uint256 fundedCount;
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].emitter != address(paymaster)) continue;
            if (logs[i].topics[0] == SIG_SENDER_SET) {
                senderIdx = i;
                senderCount++;
            }
            if (logs[i].topics[0] == SIG_FUNDED) {
                fundedIdx = i;
                fundedCount++;
            }
        }
        assertEq(senderCount, 1);
        assertEq(fundedCount, 1);
        assertLt(senderIdx, fundedIdx, "sender is configured before the funding is announced");
    }

    /// @notice Funding a paused strategy is accepted (accounting) but not spendable until unpaused.
    function test_PF_FundingAPausedStrategyIsAcceptedButNotSpendable() public {
        vm.prank(manager);
        paymaster.pauseStrategy(strategy1);

        vm.prank(randomUser);
        paymaster.fundStrategy{ value: 1 ether }(strategy1);
        assertEq(paymaster.getStrategyBudget(strategy1).balance, 1 ether);

        vm.prank(address(mockEntryPoint));
        vm.expectRevert(ISuperSponsorshipPaymaster.STRATEGY_PAUSED.selector);
        paymaster.validatePaymasterUserOp(_createUserOp(strategy1), bytes32(0), 0.1 ether);

        vm.prank(manager);
        paymaster.unpauseStrategy(strategy1);
        _validateOp(strategy1, 0.1 ether);
    }

    /// @notice Funding under a global pause is accepted; it cannot lift the pause.
    function test_PF_FundingUnderGlobalPauseIsAcceptedButCannotUnpause() public {
        vm.prank(admin);
        paymaster.setGlobalPause(true);

        vm.prank(randomUser);
        paymaster.fundStrategy{ value: 1 ether }(strategy1);

        assertTrue(paymaster.globalPaused());
        vm.prank(address(mockEntryPoint));
        vm.expectRevert(ISuperSponsorshipPaymaster.GLOBAL_PAUSED.selector);
        paymaster.validatePaymasterUserOp(_createUserOp(strategy1), bytes32(0), 0.1 ether);
    }

    /// @notice Pins the default to the canonical executor address, identical on every chain.
    function test_PF_DefaultSenderIsTheCanonicalExecutor() public {
        address s = _fresh("pin");
        vm.prank(randomUser);
        paymaster.fundStrategy{ value: 1 }(s);
        assertEq(paymaster.allowedSender(s), 0x183e3171EEf801cE2A29FD48B3b21188f241875d);
        assertEq(paymaster.DEFAULT_ALLOWED_SENDER(), _default(), "test accessor pinned to the contract constant");
    }

    /// @notice A block set before any funding survives the funding.
    function test_PF_ZeroSetBeforeFirstFunding_StaysZero() public {
        address s = _fresh("preBlocked");
        vm.prank(manager);
        paymaster.setAllowedSender(s, address(0));
        assertTrue(paymaster.senderInitialized(s), "explicit zero counts as configured");

        vm.prank(randomUser);
        paymaster.fundStrategy{ value: 1 ether }(s);

        assertEq(paymaster.allowedSender(s), address(0));
        vm.prank(address(mockEntryPoint));
        vm.expectRevert(ISuperSponsorshipPaymaster.UNAUTHORIZED_SENDER.selector);
        paymaster.validatePaymasterUserOp(_opFrom(s, _default()), bytes32(0), 0.1 ether);
    }

    /// @notice The manager can still move the sender after the default was applied.
    function test_PF_ManagerCanOverrideAfterDefaultApplied() public {
        address s = _fresh("override");
        vm.prank(randomUser);
        paymaster.fundStrategy{ value: 1 ether }(s);

        vm.prank(manager);
        paymaster.setAllowedSender(s, address(0xACC));

        vm.prank(address(mockEntryPoint));
        vm.expectRevert(ISuperSponsorshipPaymaster.UNAUTHORIZED_SENDER.selector);
        paymaster.validatePaymasterUserOp(_opFrom(s, _default()), bytes32(0), 0.1 ether);
        vm.prank(address(mockEntryPoint));
        paymaster.validatePaymasterUserOp(_opFrom(s, address(0xACC)), bytes32(0), 0.1 ether);
    }

    /// @notice The manager can block after the default was applied, and more funding cannot undo it.
    function test_PF_ManagerCanBlockAfterDefaultApplied_FundingCannotUndo() public {
        address s = _fresh("lateBlock");
        vm.prank(randomUser);
        paymaster.fundStrategy{ value: 1 ether }(s);
        vm.prank(manager);
        paymaster.setAllowedSender(s, address(0));

        for (uint256 i; i < 3; ++i) {
            address who = address(uint160(0x20000 + i));
            vm.deal(who, 1 ether);
            vm.prank(who);
            paymaster.fundStrategy{ value: 1 wei }(s);
        }
        assertEq(paymaster.allowedSender(s), address(0), "blocked stays blocked");
    }

    /// @notice creditStrategy applies the same first-configuration rule as fundStrategy.
    function test_PF_CreditStrategy_AppliesDefaultOnFirstConfiguration() public {
        address s = _fresh("credited");
        mockEntryPoint.setDeposit(address(paymaster), 2 ether);

        vm.expectEmit(true, true, false, false);
        emit ISuperSponsorshipPaymaster.AllowedSenderSet(s, _default());
        vm.prank(funder);
        paymaster.creditStrategy(s, 1 ether);

        assertTrue(paymaster.senderInitialized(s));
        assertEq(paymaster.allowedSender(s), _default());
    }

    function test_PF_CreditStrategy_DoesNotOverrideManagerSender() public {
        mockEntryPoint.setDeposit(address(paymaster), 2 ether);
        vm.prank(funder);
        paymaster.creditStrategy(strategy1, 1 ether); // strategy1 set to 0xACC in setUp
        assertEq(paymaster.allowedSender(strategy1), address(0xACC));
    }

    function test_PF_CreditAfterFund_NoSecondSenderEvent() public {
        address s = _fresh("fundThenCredit");
        vm.prank(randomUser);
        paymaster.fundStrategy{ value: 1 ether }(s);
        mockEntryPoint.setDeposit(address(paymaster), 5 ether);

        vm.recordLogs();
        vm.prank(funder);
        paymaster.creditStrategy(s, 1 ether);
        Vm.Log[] memory logs = vm.getRecordedLogs();
        for (uint256 i; i < logs.length; ++i) {
            assertTrue(logs[i].topics[0] != SIG_SENDER_SET, "already configured: no sender event");
        }
    }

    /// @notice Initialization is per strategy.
    function test_PF_TwoStrategiesInitializeIndependently() public {
        address a = _fresh("indepA");
        address b = _fresh("indepB");
        vm.prank(randomUser);
        paymaster.fundStrategy{ value: 1 ether }(a);

        assertTrue(paymaster.senderInitialized(a));
        assertFalse(paymaster.senderInitialized(b));
        assertEq(paymaster.allowedSender(b), address(0));
    }

    /// @notice Strategy isolation holds on a stranger-funded budget: the calldata strategy must
    ///         match the paymaster-data strategy.
    function test_PF_StrangerFundedBudgetCannotBeSpentByAnotherStrategysOp() public {
        address a = _fresh("isoA");
        address b = _fresh("isoB");
        vm.prank(randomUser);
        paymaster.fundStrategy{ value: 1 ether }(a);

        PackedUserOperation memory op =
            _createUserOpFull(a, _default(), 150_000, _validCallData(b));
        vm.prank(address(mockEntryPoint));
        vm.expectRevert(ISuperSponsorshipPaymaster.INVALID_CALLDATA.selector);
        paymaster.validatePaymasterUserOp(op, bytes32(0), 0.1 ether);
    }

    /// @notice Draining a budget does not reset its configuration; refunding it later is silent.
    function test_PF_WithdrawAllThenFundAgain_ConfigurationPersists() public {
        address s = _fresh("drain");
        vm.prank(randomUser);
        paymaster.fundStrategy{ value: 1 ether }(s);
        vm.prank(funder);
        paymaster.withdrawStrategyFunds(s, recipient, 1 ether);
        assertEq(paymaster.getStrategyBudget(s).balance, 0);

        address another = makeAddr("anotherFunder");
        vm.deal(another, 1 ether);
        vm.recordLogs();
        vm.prank(another);
        paymaster.fundStrategy{ value: 1 ether }(s);
        Vm.Log[] memory logs = vm.getRecordedLogs();
        for (uint256 i; i < logs.length; ++i) {
            assertTrue(logs[i].topics[0] != SIG_SENDER_SET);
        }
        assertEq(paymaster.allowedSender(s), _default());
    }

    /// @notice Permissionless funding never creates drift, so reconcile finds nothing to do.
    function test_PF_ReconcileSeesNoDriftAfterStrangerFunding() public {
        vm.prank(randomUser);
        paymaster.fundStrategy{ value: 1 ether }(strategy1);
        vm.prank(admin);
        paymaster.reconcile();
        assertFalse(paymaster.globalPaused(), "no drift, no auto-pause");
        assertEq(paymaster.totalAllocated(), 1 ether);
    }

    function test_PF_VersionBumpedForTheNewBehaviour() public view {
        assertEq(paymaster.VERSION(), 8);
    }

    /// @notice Funding grants nothing.
    function test_PF_FundingGrantsNoRole() public {
        vm.prank(randomUser);
        paymaster.fundStrategy{ value: 1 ether }(strategy1);
        assertFalse(paymaster.hasRole(FUNDING_ROLE, randomUser));
        assertFalse(paymaster.hasRole(MANAGER_ROLE, randomUser));
        assertFalse(paymaster.hasRole(paymaster.DEFAULT_ADMIN_ROLE(), randomUser));
    }

    /// @notice A revoked funder can still fund (anyone can) but can no longer withdraw.
    function test_PF_RevokedFunderCanStillFundButNotWithdraw() public {
        vm.prank(admin);
        paymaster.revokeRole(FUNDING_ROLE, funder);

        vm.prank(funder);
        paymaster.fundStrategy{ value: 1 ether }(strategy1);

        vm.prank(funder);
        vm.expectRevert(
            abi.encodeWithSelector(IAccessControl.AccessControlUnauthorizedAccount.selector, funder, FUNDING_ROLE)
        );
        paymaster.withdrawStrategyFunds(strategy1, funder, 1 ether);
    }

    /// @notice After accounting drift and reconcile, the paymaster is globally paused.
    ///         A stranger's funding is accepted into the accounting but does not lift the pause.
    function test_PF_FundingAfterDrift_DoesNotLiftTheAutoPause() public {
        vm.prank(funder);
        paymaster.fundStrategy{ value: 2 ether }(strategy1);
        // Drift from outside the contract's own accounting (emergencyWithdraw keeps the two in
        // step by design): the EntryPoint deposit drops below what is allocated.
        mockEntryPoint.setDeposit(address(paymaster), 1 ether); // deposit 1, allocated 2
        vm.prank(admin);
        paymaster.reconcile();
        assertTrue(paymaster.globalPaused());
        uint256 allocatedAfterReconcile = paymaster.totalAllocated();

        vm.prank(randomUser);
        paymaster.fundStrategy{ value: 0.5 ether }(strategy1);

        assertTrue(paymaster.globalPaused(), "funding is not an unpause");
        assertEq(paymaster.totalAllocated(), allocatedAfterReconcile + 0.5 ether);
        assertGe(mockEntryPoint.balanceOf(address(paymaster)), paymaster.totalAllocated(), "deposit covers allocation again");
    }

    /// @notice Plain ETH sent to the contract is not funding: no budget, no deposit, no sender.
    function test_PF_PlainTransferIsNotFunding() public {
        address s = _fresh("plain");
        uint256 depositBefore = mockEntryPoint.balanceOf(address(paymaster));
        vm.prank(randomUser);
        (bool ok,) = address(paymaster).call{ value: 1 ether }("");
        assertTrue(ok);

        assertEq(paymaster.getStrategyBudget(s).balance, 0);
        assertEq(mockEntryPoint.balanceOf(address(paymaster)), depositBefore);
        assertFalse(paymaster.senderInitialized(s));
        assertEq(address(paymaster).balance, 1 ether, "sits on the contract, for sweepETH");
    }

    /// @notice The per-strategy cap set by a manager applies to a stranger-funded budget.
    function test_PF_SingleOpCapAppliesToStrangerFundedBudget() public {
        address s = _fresh("capped");
        vm.prank(randomUser);
        paymaster.fundStrategy{ value: 5 ether }(s);
        vm.prank(manager);
        paymaster.setMaxSingleOpCost(s, 0.5 ether);

        vm.prank(address(mockEntryPoint));
        vm.expectRevert(ISuperSponsorshipPaymaster.EXCEEDS_SINGLE_OP_CAP.selector);
        paymaster.validatePaymasterUserOp(_opFrom(s, _default()), bytes32(0), 1 ether);
    }

    /// @notice The post-op refund lands back in the stranger-funded budget.
    function test_PF_PostOpRefundReturnsToStrangerFundedBudget() public {
        address s = _fresh("refund");
        vm.prank(randomUser);
        paymaster.fundStrategy{ value: 1 ether }(s);

        vm.prank(address(mockEntryPoint));
        (bytes memory ctx,) =
            paymaster.validatePaymasterUserOp(_opFrom(s, _default()), bytes32(0), 0.8 ether);
        assertEq(paymaster.getStrategyBudget(s).balance, 0.2 ether, "pre-charged");
        vm.prank(address(mockEntryPoint));
        paymaster.postOp(IPaymaster.PostOpMode.opSucceeded, ctx, 0.1 ether, 0);
        assertEq(paymaster.getStrategyBudget(s).balance, 0.9 ether, "refunded 0.7");
    }

    /*//////////////////////////////////////////////////////////////
                MODEL-BASED FUZZ: THE SENDER STATE MACHINE
    //////////////////////////////////////////////////////////////*/

    /// @notice Interleave funding, crediting and manager writes in random order; the sender must
    ///         always equal the model: explicit value if the manager ever wrote, else the default
    ///         if ever funded/credited, else zero.
    function testFuzz_PF_InterleavedWrites_SenderMatchesModel(uint256 seed, uint8 steps) public {
        steps = uint8(bound(steps, 1, 24));
        address s = _fresh("model");
        mockEntryPoint.setDeposit(address(paymaster), 100 ether); // unallocated pool for credits

        bool initialized;
        bool explicitSet;
        address explicitValue;
        address[4] memory choices = [address(0), address(0xACC), _default(), makeAddr("x")];

        for (uint256 i; i < steps; ++i) {
            uint256 r = uint256(keccak256(abi.encode(seed, i)));
            uint256 action = r % 3;
            if (action == 0) {
                address who = address(uint160(0x30000 + (r >> 8) % 1000));
                uint256 amt = 1 + (r >> 32) % 1 ether;
                vm.deal(who, amt);
                vm.prank(who);
                paymaster.fundStrategy{ value: amt }(s);
                initialized = true;
            } else if (action == 1) {
                uint256 amt = 1 + (r >> 32) % 0.01 ether;
                vm.prank(funder);
                paymaster.creditStrategy(s, amt);
                initialized = true;
            } else {
                address v = choices[(r >> 16) % 4];
                vm.prank(manager);
                paymaster.setAllowedSender(s, v);
                initialized = true;
                explicitSet = true;
                explicitValue = v;
            }

            address expected = explicitSet ? explicitValue : (initialized ? _default() : address(0));
            assertEq(paymaster.senderInitialized(s), initialized, "flag matches model");
            assertEq(paymaster.allowedSender(s), expected, "sender matches model");
        }
    }

    /// @notice Accounting identity under random funds and role withdrawals.
    function testFuzz_PF_AccountingIdentity(uint96[4] memory amounts, uint96 withdrawSeed) public {
        address s = _fresh("acct");
        uint256 total;
        for (uint256 i; i < 4; ++i) {
            uint256 amt = bound(uint256(amounts[i]), 1, 100 ether);
            address who = address(uint160(0x40000 + i));
            vm.deal(who, amt);
            vm.prank(who);
            paymaster.fundStrategy{ value: amt }(s);
            total += amt;
        }
        uint256 w = bound(uint256(withdrawSeed), 0, total);
        if (w > 0) {
            vm.prank(funder);
            paymaster.withdrawStrategyFunds(s, recipient, w);
        }
        assertEq(paymaster.getStrategyBudget(s).balance, total - w);
        assertEq(paymaster.totalAllocated(), total - w);
        assertEq(mockEntryPoint.balanceOf(address(paymaster)), total - w);
        assertEq(paymaster.unallocatedBalance(), 0);
    }

    /// @notice Once initialized, never un-initialized, whatever happens next.
    function testFuzz_PF_InitializedIsMonotonic(uint256 seed) public {
        address s = _fresh("mono");
        vm.prank(randomUser);
        paymaster.fundStrategy{ value: 1 }(s);
        assertTrue(paymaster.senderInitialized(s));

        for (uint256 i; i < 6; ++i) {
            uint256 r = uint256(keccak256(abi.encode(seed, i)));
            if (r % 2 == 0) {
                vm.prank(manager);
                paymaster.setAllowedSender(s, r % 4 == 0 ? address(0) : address(uint160(r)));
            } else if (paymaster.getStrategyBudget(s).balance > 0) {
                vm.prank(funder);
                paymaster.withdrawStrategyFunds(s, recipient, 1);
            }
            assertTrue(paymaster.senderInitialized(s), "monotonic");
        }
    }

    /*//////////////////////////////////////////////////////////////
                          HELPERS
    //////////////////////////////////////////////////////////////*/

    /// @dev Validates a UserOp and returns the context (already pranked as EP)
    function _validateOp(address strategy, uint256 maxCost) internal returns (bytes memory context) {
        PackedUserOperation memory userOp = _createUserOp(strategy);
        vm.prank(address(mockEntryPoint));
        (context,) = paymaster.validatePaymasterUserOp(userOp, bytes32(0), maxCost);
    }

    /// @dev Validates a UserOp without setting prank (caller must be already pranked as EP)
    function _validateOpPranked(address strategy, uint256 maxCost) internal returns (bytes memory context) {
        PackedUserOperation memory userOp = _createUserOp(strategy);
        (context,) = paymaster.validatePaymasterUserOp(userOp, bytes32(0), maxCost);
    }

    function _createUserOp(address strategy) internal view returns (PackedUserOperation memory) {
        return _createUserOpFull(strategy, address(0xACC), 150_000, _validCallData(strategy));
    }

    /// @dev Creates a UserOp with custom sender and callGasLimit for attack reproduction tests
    function _createUserOpWithSenderAndGas(
        address strategy,
        address sender,
        uint128 callGasLimit
    )
        internal
        view
        returns (PackedUserOperation memory)
    {
        return _createUserOpFull(strategy, sender, callGasLimit, _validCallData(strategy));
    }

    /// @dev Creates a UserOp with custom sender, callGasLimit, and callData
    function _createUserOpFull(
        address strategy,
        address sender,
        uint128 callGasLimit,
        bytes memory callData
    )
        internal
        view
        returns (PackedUserOperation memory)
    {
        PackedUserOperation memory op;
        op.sender = sender;
        op.nonce = 0;
        op.initCode = "";
        op.callData = callData;
        op.accountGasLimits = bytes32(abi.encodePacked(uint128(100_000), callGasLimit));
        op.preVerificationGas = 50_000;
        op.gasFees = bytes32(abi.encodePacked(uint128(10 gwei), uint128(500 gwei)));
        op.paymasterAndData = abi.encodePacked(
            address(paymaster),
            uint128(100_000),
            uint128(50_000),
            strategy
        );
        op.signature = "";
        return op;
    }

    /// @dev Builds valid executeFromEntryPoint(address strategy, bytes args) callData
    ///      that passes the paymaster's calldata validation.
    ///      Layout: [0:4] selector, [4:36] strategy address
    function _validCallData(address strategy) internal pure returns (bytes memory) {
        return abi.encodeWithSelector(bytes4(0x4fb2fbd5), strategy, bytes(""));
    }
}
