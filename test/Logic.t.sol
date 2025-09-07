// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import "forge-std/Test.sol";
import "../src/Logic.sol";
import "../src/mockUSDC.sol";

contract MockPriceFeed {
    int256 private price;
    
    constructor(int256 _price) {
        price = _price;
    }
    
    function latestRoundData() external view returns (
        uint80 roundId,
        int256 answer,
        uint256 startedAt,
        uint256 updatedAt,
        uint80 answeredInRound
    ) {
        return (1, price, block.timestamp, block.timestamp, 1);
    }
    
    function setPrice(int256 _price) external {
        price = _price;
    }
}

contract LogicTest is Test {
    Logic logic;
    MockUSDC usdc;
    MockPriceFeed btcFeed;
    MockPriceFeed ethFeed;

    address owner = address(0xA11CE);
    address user = address(0xB0B);
    address user2 = address(0xC0C);

    function setUp() public {
        // Deploy mock USDC (test contract is the owner)
        usdc = new MockUSDC();

        // Deploy mock price feeds with initial prices
        btcFeed = new MockPriceFeed(50000 * 1e8); // $50,000 BTC
        ethFeed = new MockPriceFeed(3000 * 1e8);  // $3,000 ETH

        // Label addresses
        vm.label(owner, "Owner");
        vm.label(user, "User");
        vm.label(user2, "User2");

        // Deploy Logic contract
        vm.prank(owner);
        logic = new Logic(address(usdc), address(btcFeed), address(ethFeed));

        // Mint USDC to users and owner
        usdc.mint(user, 1000 * 1e6);
        usdc.mint(user2, 1000 * 1e6);
        usdc.mint(owner, 10000 * 1e6);
        
        // Owner approves and funds the pool
        vm.startPrank(owner);
        usdc.approve(address(logic), 5000 * 1e6);
        logic.fundPool(5000 * 1e6);
        vm.stopPrank();
    }

    // Test 1: Basic Premium Payment (Your existing test)
    function testPremiumPaymentAndWithdraw() public {
        vm.startPrank(user);
        uint256 dueDate = block.timestamp + 91 days;
        logic.registry(user, Logic.Asset.BTC, dueDate);
        usdc.approve(address(logic), 500 * 1e6);
        logic.premiumPayment(500 * 1e6);
        vm.stopPrank();

        assertEq(usdc.balanceOf(address(logic)), 5500 * 1e6);
        assertEq(logic.userShares(user), 500 * 1e6);
        assertEq(logic.totalShares(), 500 * 1e6);
        
        (address wallet,,,uint256 premiumPaid, bool isActive, bool hasClaimed) = logic.cooperatives(user);
        assertEq(wallet, user);
        assertEq(premiumPaid, 500 * 1e6);
        assertTrue(isActive);
        assertFalse(hasClaimed);
    }

    // Test 2: Complete Payout Flow - 15% Crash
    function testWithdrawPayout15PercentCrash() public {
        // Setup
        vm.startPrank(user);
        uint256 dueDate = block.timestamp + 91 days;
        logic.registry(user, Logic.Asset.BTC, dueDate);
        usdc.approve(address(logic), 500 * 1e6);
        logic.premiumPayment(500 * 1e6);
        vm.stopPrank();

        // Simulate 15% price crash
        btcFeed.setPrice(42500 * 1e8); // 15% drop from $50,000 to $42,500

        // Verify crash detection
        (uint256 crashPercentage, bool isCrashed, bool canClaim, bool isActive) = logic.getCrashStatus(user);
        assertEq(crashPercentage, 15);
        assertTrue(isCrashed);
        assertTrue(canClaim);
        assertTrue(isActive);

        // Test coverage percentage calculation
        uint256 coverage = logic.getCoveragePercentage(user);
        assertEq(coverage, 65); // 15% crash should get 65% coverage

        // Execute withdrawal
        uint256 initialBalance = usdc.balanceOf(user);
        vm.prank(user);
        logic.withdrawPayout();
        uint256 finalBalance = usdc.balanceOf(user);

        // Calculate expected payout: user gets their share of pool * coverage
        // userShare = (500 * 5500) / 500 = 5500 (user gets full share since they're only user)
        // payout = 5500 * 65% = 3575
        uint256 expectedPayout = (5500 * 1e6 * 65) / 100;
        assertEq(finalBalance - initialBalance, expectedPayout);

        // Verify user status after claim
        (,,,, bool isActiveAfter, bool hasClaimed) = logic.cooperatives(user);
        assertFalse(isActiveAfter);
        assertTrue(hasClaimed);
    }

    // Test 3: 50%+ Crash - Lower Coverage
    function testWithdrawPayout50PercentCrash() public {
        // Setup
        vm.startPrank(user);
        uint256 dueDate = block.timestamp + 91 days;
        logic.registry(user, Logic.Asset.BTC, dueDate);
        usdc.approve(address(logic), 500 * 1e6);
        logic.premiumPayment(500 * 1e6);
        vm.stopPrank();

        // Simulate 50% price crash
        btcFeed.setPrice(25000 * 1e8); // 50% drop from $50,000 to $25,000

        // Verify crash detection
        (uint256 crashPercentage,,,) = logic.getCrashStatus(user);
        assertEq(crashPercentage, 50);

        // Test coverage percentage - should be 40% for 50%+ crash
        uint256 coverage = logic.getCoveragePercentage(user);
        assertEq(coverage, 40);

        // Execute withdrawal
        uint256 initialBalance = usdc.balanceOf(user);
        vm.prank(user);
        logic.withdrawPayout();
        uint256 finalBalance = usdc.balanceOf(user);

        // Expected payout: 5500 * 40% = 2200
        uint256 expectedPayout = (5500 * 1e6 * 40) / 100;
        assertEq(finalBalance - initialBalance, expectedPayout);
    }

    // Test 4: Cannot Withdraw Without Crash
    function testCannotWithdrawWithoutCrash() public {
        // Setup
        vm.startPrank(user);
        uint256 dueDate = block.timestamp + 91 days;
        logic.registry(user, Logic.Asset.BTC, dueDate);
        usdc.approve(address(logic), 500 * 1e6);
        logic.premiumPayment(500 * 1e6);
        vm.stopPrank();

        // No price crash - price stays same
        (uint256 crashPercentage, bool isCrashed, bool canClaim,) = logic.getCrashStatus(user);
        assertEq(crashPercentage, 0);
        assertFalse(isCrashed);
        assertFalse(canClaim);

        // Attempt withdrawal should fail
        vm.prank(user);
        vm.expectRevert(Logic.NoPayoutEligible.selector);
        logic.withdrawPayout();
    }

    // Test 5: Cannot Withdraw Below 15% Threshold
    function testCannotWithdrawBelowThreshold() public {
        // Setup
        vm.startPrank(user);
        uint256 dueDate = block.timestamp + 91 days;
        logic.registry(user, Logic.Asset.BTC, dueDate);
        usdc.approve(address(logic), 500 * 1e6);
        logic.premiumPayment(500 * 1e6);
        vm.stopPrank();

        // Simulate 10% crash (below 15% threshold)
        btcFeed.setPrice(45000 * 1e8); // 10% drop from $50,000 to $45,000

        (uint256 crashPercentage, bool isCrashed, bool canClaim,) = logic.getCrashStatus(user);
        assertEq(crashPercentage, 10);
        assertFalse(isCrashed); // Below 15% threshold
        assertFalse(canClaim);

        uint256 coverage = logic.getCoveragePercentage(user);
        assertEq(coverage, 0); // No coverage below threshold

        vm.prank(user);
        vm.expectRevert(Logic.NoPayoutEligible.selector);
        logic.withdrawPayout();
    }

    // Test 6: Cannot Pay Premium Without Registration
    function testCannotPayPremiumWithoutRegistration() public {
        vm.startPrank(user);
        usdc.approve(address(logic), 500 * 1e6);
        
        vm.expectRevert(Logic.NotRegistered.selector);
        logic.premiumPayment(500 * 1e6);
        
        vm.stopPrank();
    }

    // Test 7: Registration Requirements
    function testRegistrationRequirements() public {
        vm.startPrank(user);
        
        // Should fail with due date less than 90 days
        uint256 shortDueDate = block.timestamp + 89 days;
        vm.expectRevert(Logic.InvalidDueDate.selector);
        logic.registry(user, Logic.Asset.BTC, shortDueDate);
        
        // Should fail with zero address
        vm.expectRevert(Logic.InvalidAddress.selector);
        logic.registry(address(0), Logic.Asset.BTC, block.timestamp + 91 days);
        
        // Should succeed with valid parameters
        uint256 validDueDate = block.timestamp + 91 days;
        logic.registry(user, Logic.Asset.BTC, validDueDate);
        
        // Should fail if already registered
        vm.expectRevert(Logic.AlreadyRegistered.selector);
        logic.registry(user, Logic.Asset.BTC, validDueDate);
        
        vm.stopPrank();
    }

    // Test 8: Expired Policy
    function testExpiredPolicy() public {
        // Setup with short due date for testing
        vm.startPrank(user);
        uint256 dueDate = block.timestamp + 91 days;
        logic.registry(user, Logic.Asset.BTC, dueDate);
        usdc.approve(address(logic), 500 * 1e6);
        logic.premiumPayment(500 * 1e6);
        vm.stopPrank();

        // Fast forward time past due date
        vm.warp(dueDate + 1);

        // Simulate crash after expiration
        btcFeed.setPrice(42500 * 1e8); // 15% crash

        // Should not be able to claim after expiration
        vm.prank(user);
        vm.expectRevert(Logic.DueDateExpired.selector);
        logic.withdrawPayout();
    }

    // Test 9: Already Claimed
    function testAlreadyClaimed() public {
        // Setup and execute first claim
        vm.startPrank(user);
        uint256 dueDate = block.timestamp + 91 days;
        logic.registry(user, Logic.Asset.BTC, dueDate);
        usdc.approve(address(logic), 500 * 1e6);
        logic.premiumPayment(500 * 1e6);
        vm.stopPrank();

        btcFeed.setPrice(42500 * 1e8); // 15% crash

        vm.prank(user);
        logic.withdrawPayout(); // First claim succeeds

        // Try to claim again
        vm.prank(user);
        vm.expectRevert(Logic.AlreadyClaimed.selector);
        logic.withdrawPayout();
    }

    // Test 10: Multiple Users - Pool Distribution
    function testMultipleUsers() public {
        // User 1 setup
        vm.startPrank(user);
        uint256 dueDate = block.timestamp + 91 days;
        logic.registry(user, Logic.Asset.BTC, dueDate);
        usdc.approve(address(logic), 500 * 1e6);
        logic.premiumPayment(500 * 1e6);
        vm.stopPrank();

        // User 2 setup
        vm.startPrank(user2);
        logic.registry(user2, Logic.Asset.BTC, dueDate);
        usdc.approve(address(logic), 300 * 1e6);
        logic.premiumPayment(300 * 1e6);
        vm.stopPrank();

        // Check total shares
        assertEq(logic.totalShares(), 800 * 1e6); // 500 + 300
        assertEq(usdc.balanceOf(address(logic)), 5800 * 1e6); // 5000 + 500 + 300

        // Simulate crash
        btcFeed.setPrice(42500 * 1e8); // 15% crash

        // User 1 claims (has 500/800 = 62.5% of shares)
        uint256 user1InitialBalance = usdc.balanceOf(user);
        vm.prank(user);
        logic.withdrawPayout();
        uint256 user1FinalBalance = usdc.balanceOf(user);

        // User 1 should get: (500/800 * 5800 * 65%) = 2356.25
        uint256 user1ExpectedPayout = (500 * 5800 * 65) / (800 * 100) * 1e6;
        assertEq(user1FinalBalance - user1InitialBalance, user1ExpectedPayout);

        // User 2 claims (has 300/800 = 37.5% of remaining shares)
        uint256 user2InitialBalance = usdc.balanceOf(user2);
        vm.prank(user2);
        logic.withdrawPayout();
        uint256 user2FinalBalance = usdc.balanceOf(user2);

        // Note: After user1 claims, the pool balance changes, affecting user2's calculation
        // This tests the dynamic pool calculation
        assertTrue(user2FinalBalance > user2InitialBalance); // User2 should receive something
    }

    // Test 11: ETH Asset Testing
    function testETHAsset() public {
        // Setup with ETH instead of BTC
        vm.startPrank(user);
        uint256 dueDate = block.timestamp + 91 days;
        logic.registry(user, Logic.Asset.ETH, dueDate);
        usdc.approve(address(logic), 500 * 1e6);
        logic.premiumPayment(500 * 1e6);
        vm.stopPrank();

        // Simulate ETH crash
        ethFeed.setPrice(2550 * 1e8); // 15% drop from $3,000 to $2,550

        (uint256 crashPercentage, bool isCrashed, bool canClaim,) = logic.getCrashStatus(user);
        assertEq(crashPercentage, 15);
        assertTrue(isCrashed);
        assertTrue(canClaim);

        // Execute withdrawal
        uint256 initialBalance = usdc.balanceOf(user);
        vm.prank(user);
        logic.withdrawPayout();
        uint256 finalBalance = usdc.balanceOf(user);

        assertTrue(finalBalance > initialBalance); // Should receive payout
    }

    // Test 12: Empty Pool
    function testEmptyPool() public {
        // Deploy new logic without owner funding
        vm.prank(owner);
        Logic emptyLogic = new Logic(address(usdc), address(btcFeed), address(ethFeed));

        // User setup
        vm.startPrank(user);
        uint256 dueDate = block.timestamp + 91 days;
        emptyLogic.registry(user, Logic.Asset.BTC, dueDate);
        usdc.approve(address(emptyLogic), 500 * 1e6);
        emptyLogic.premiumPayment(500 * 1e6);
        vm.stopPrank();

        // Simulate crash
        btcFeed.setPrice(42500 * 1e8);

        // Should still work with user premium only
        vm.prank(user);
        emptyLogic.withdrawPayout(); // Should succeed with user's own premium
    }

    // Test 13: Price Feed Edge Cases
    function testPriceFeedEdgeCases() public {
        // Setup
        vm.startPrank(user);
        uint256 dueDate = block.timestamp + 91 days;
        logic.registry(user, Logic.Asset.BTC, dueDate);
        usdc.approve(address(logic), 500 * 1e6);
        logic.premiumPayment(500 * 1e6);
        vm.stopPrank();

        // Test negative price (should handle gracefully)
        btcFeed.setPrice(-1000 * 1e8);
        (uint256 crashPercentage,,,) = logic.getCrashStatus(user);
        assertEq(crashPercentage, 0); // Should return 0 for invalid price

        // Test zero price
        btcFeed.setPrice(0);
        (crashPercentage,,,) = logic.getCrashStatus(user);
        assertEq(crashPercentage, 0); // Should return 0 for zero price

        // Test price increase (no crash)
        btcFeed.setPrice(60000 * 1e8); // Price increase
        (crashPercentage,,,) = logic.getCrashStatus(user);
        assertEq(crashPercentage, 0); // Should return 0 for price increase
    }

    // Test 14: Owner Functions
    function testOwnerFunctions() public {
        // Test fund pool (already tested in setup, but explicitly test here)
        vm.startPrank(owner);
        usdc.approve(address(logic), 1000 * 1e6);
        logic.fundPool(1000 * 1e6);
        vm.stopPrank();

        assertEq(usdc.balanceOf(address(logic)), 6000 * 1e6); // 5000 + 1000

        // Test non-owner cannot fund pool
        vm.startPrank(user);
        usdc.approve(address(logic), 1000 * 1e6);
        vm.expectRevert("You are not the owner");
        logic.fundPool(1000 * 1e6);
        vm.stopPrank();
    }

    // Test 15: Coverage Percentage Boundaries
    function testCoveragePercentageBoundaries() public {
        // Setup
        vm.startPrank(user);
        uint256 dueDate = block.timestamp + 91 days;
        logic.registry(user, Logic.Asset.BTC, dueDate);
        vm.stopPrank();

        // Test exactly 15% (should get 65% coverage)
        btcFeed.setPrice(42500 * 1e8); // Exactly 15%
        assertEq(logic.getCoveragePercentage(user), 65);

        // Test 49% (should still get 65% coverage)
        btcFeed.setPrice(25500 * 1e8); // 49% drop
        assertEq(logic.getCoveragePercentage(user), 65);

        // Test exactly 50% (should get 40% coverage)
        btcFeed.setPrice(25000 * 1e8); // Exactly 50%
        assertEq(logic.getCoveragePercentage(user), 40);

        // Test 14.99% (should get 0% coverage)
        btcFeed.setPrice(42505 * 1e8); // Just under 15%
        assertEq(logic.getCoveragePercentage(user), 0);
    }
}