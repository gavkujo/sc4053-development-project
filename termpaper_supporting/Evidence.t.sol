// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {Test} from "forge-std/Test.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {AuctionFactory} from "../src/AuctionFactory.sol";
import {DutchAuction} from "../src/DutchAuction.sol";
import {AuctionToken} from "../src/AuctionToken.sol";

/*
 * Term-paper evidence suite. It exercises the unmodified production contracts.
 *
 * Parameters follow the reference Sepolia deployment: 100 whole tokens, price falling from
 * 0.01 ETH to 0.004 ETH per token, 20-minute window, 64-commitment cap pinned by the factory.
 * With the linear curve the price is exactly 0.006 ETH at second 800 and 0.0095 ETH at second 100.
 *
 * Theme 1  availability and denial of service   test_T1_*
 * Theme 2  ordering and allocation fairness      test_T2_*
 * Theme 3  administrator control and recovery    test_T3_*
 * Defences reentrancy matrix (negative controls) test_D_*
 *
 * Machine-readable output lines start with "CSV," and are parsed by run_evidence.py.
 */

// ---------------------------------------------------------------------------------------------
// Actors
// ---------------------------------------------------------------------------------------------

/// Fills commitment slots with 1-wei bids inside one transaction.
contract SlotFiller {
    DutchAuction private immutable auction;

    constructor(DutchAuction auction_) {
        auction = auction_;
    }

    function fill(uint256 n) external payable {
        for (uint256 i; i < n; ++i) {
            auction.bid{value: 1}();
        }
    }
}

/// Administrator contract. It owns a factory, so it is the fixed admin of every auction created.
contract Treasury {
    AuctionFactory public immutable factory;
    address public immutable controller;
    bool public accepting;

    constructor() {
        factory = new AuctionFactory();
        controller = msg.sender;
    }

    function create(AuctionFactory.AuctionInput calldata input) external returns (address) {
        require(msg.sender == controller, "controller only");
        return factory.createAuction(input);
    }

    function withdraw(DutchAuction auction) external {
        require(msg.sender == controller, "controller only");
        auction.withdrawProceeds();
    }

    function setAccepting(bool value) external {
        require(msg.sender == controller, "controller only");
        accepting = value;
    }

    receive() external payable {
        require(accepting, "treasury not accepting ETH");
    }
}

/// A bidder whose ETH receive hook tries to call back into the auction.
contract ReenteringBidder {
    DutchAuction private immutable auction;
    uint8 public mode;
    uint256 public attempts;
    uint256 public successes;
    bytes4[] public selectors;

    constructor(DutchAuction auction_) {
        auction = auction_;
    }

    function setMode(uint8 mode_) external {
        mode = mode_;
    }

    function bid() external payable {
        auction.bid{value: msg.value}();
    }

    function claim() external {
        auction.claim();
    }

    function withdrawRefund() external {
        auction.withdrawRefund(payable(address(this)));
    }

    function selectorCount() external view returns (uint256) {
        return selectors.length;
    }

    receive() external payable {
        if (mode == 0) return;
        ++attempts;
        bytes memory failure;
        bool ok = true;
        if (mode == 1) {
            try auction.claim() {} catch (bytes memory r) {
                ok = false;
                failure = r;
            }
        } else if (mode == 2) {
            try auction.claimTokens() {} catch (bytes memory r) {
                ok = false;
                failure = r;
            }
        } else if (mode == 3) {
            try auction.withdrawRefund(payable(address(this))) {} catch (bytes memory r) {
                ok = false;
                failure = r;
            }
        } else if (mode == 4) {
            try auction.finalize() {} catch (bytes memory r) {
                ok = false;
                failure = r;
            }
        } else if (mode == 5) {
            try auction.bid{value: 0}() {} catch (bytes memory r) {
                ok = false;
                failure = r;
            }
        } else if (mode == 6) {
            try auction.cancel() {} catch (bytes memory r) {
                ok = false;
                failure = r;
            }
        }
        if (ok) ++successes;
        else selectors.push(bytes4(failure));
    }
}

/// An administrator contract whose ETH receive hook tries to call back into the auction.
contract ReenteringAdmin {
    DutchAuction public auction;
    uint8 public mode;
    uint256 public attempts;
    uint256 public successes;
    bytes4[] public selectors;

    function setAuction(DutchAuction auction_) external {
        auction = auction_;
    }

    function setMode(uint8 mode_) external {
        mode = mode_;
    }

    function withdraw() external {
        auction.withdrawProceeds();
    }

    function selectorCount() external view returns (uint256) {
        return selectors.length;
    }

    receive() external payable {
        if (mode == 0) return;
        ++attempts;
        bytes memory failure;
        bool ok = true;
        if (mode == 1) {
            try auction.withdrawProceeds() {} catch (bytes memory r) {
                ok = false;
                failure = r;
            }
        } else if (mode == 2) {
            try auction.cancel() {} catch (bytes memory r) {
                ok = false;
                failure = r;
            }
        } else if (mode == 3) {
            try auction.finalize() {} catch (bytes memory r) {
                ok = false;
                failure = r;
            }
        } else if (mode == 4) {
            try auction.claim() {} catch (bytes memory r) {
                ok = false;
                failure = r;
            }
        }
        if (ok) ++successes;
        else selectors.push(bytes4(failure));
    }
}

// ---------------------------------------------------------------------------------------------
// Test contract
// ---------------------------------------------------------------------------------------------

contract EvidenceTest is Test {
    uint256 private constant U = 1e18;
    uint256 private constant SUPPLY = 100;
    uint256 private constant START_PRICE = 0.01 ether;
    uint256 private constant RESERVE_PRICE = 0.004 ether;
    uint256 private constant BASE = 1_700_000_000;

    address private alice = address(0xA1);
    address private bob = address(0xB0B);
    address private carol = address(0xCA201);
    address private mallory = address(0xBAD);
    address private teamKey = address(0x7EA3);

    function setUp() public {
        vm.warp(BASE);
        vm.deal(alice, 100 ether);
        vm.deal(bob, 100 ether);
        vm.deal(carol, 100 ether);
        vm.deal(mallory, 100 ether);
    }

    // ----- helpers -----------------------------------------------------------------------

    function _input(string memory name, string memory symbol, uint64 scheduled)
        internal
        pure
        returns (AuctionFactory.AuctionInput memory)
    {
        return AuctionFactory.AuctionInput({
            tokenName: name,
            tokenSymbol: symbol,
            wholeTokenSupply: SUPPLY,
            startingPriceWeiPerToken: START_PRICE,
            reservePriceWeiPerToken: RESERVE_PRICE,
            curve: DutchAuction.Curve.Linear,
            scheduledStartTime: scheduled
        });
    }

    function _create(AuctionFactory factory) internal returns (DutchAuction) {
        return DutchAuction(factory.createAuction(_input("Test Token", "TST", 0)));
    }

    function _ceilDiv(uint256 a, uint256 b) internal pure returns (uint256) {
        return a == 0 ? 0 : (a - 1) / b + 1;
    }

    function _log(string memory line) internal {
        emit log_string(line);
    }

    function _u(uint256 v) internal pure returns (string memory) {
        return vm.toString(v);
    }

    // =========================================================================================
    // THEME 1: availability and denial of service
    // =========================================================================================

    /// H1: one transaction from one address can consume every commitment slot for 1 wei each,
    /// exclude a legitimate buyer who could have sold the auction out, and force the unsold
    /// supply to be burned. Paired design: identical auction, with and without the attack.
    function test_T1_singleTransactionSlotExhaustion() public {
        AuctionFactory factory = new AuctionFactory();
        uint256 t0 = block.timestamp;
        DutchAuction control = _create(factory);
        DutchAuction treated = _create(factory);
        assertEq(uint256(treated.commitmentCap()), 64, "factory pins the cap at 64");

        vm.warp(t0 + 100);
        // Linear price at 100 s is 0.0095 ETH, so the full supply costs 0.95 ETH.
        assertEq(treated.priceAtElapsed(100), 0.0095 ether);

        // Control: an honest buyer sells the whole auction out.
        vm.prank(alice);
        control.bid{value: 1 ether}();
        assertEq(uint256(control.status()), uint256(DutchAuction.Status.Closed));

        // Treatment: attacker contract fills all 64 slots in one transaction.
        SlotFiller attacker = new SlotFiller(treated);
        uint256 gasBefore = gasleft();
        attacker.fill{value: 64}(64);
        uint256 fillGas = gasBefore - gasleft();
        assertEq(treated.commitmentCount(), 64);
        assertEq(treated.bidderCount(), 1, "one address owns every slot");
        assertEq(uint256(treated.status()), uint256(DutchAuction.Status.CapacityReached));

        // The same honest buyer is now rejected.
        vm.prank(alice);
        vm.expectRevert(DutchAuction.CommitmentCapReached.selector);
        treated.bid{value: 1 ether}();

        // Settlement of both runs at the deadline.
        vm.warp(t0 + 1200);
        control.finalize();
        treated.finalize();

        uint256 total = SUPPLY * U;
        assertEq(control.totalAllocatedTokens(), total, "control sells out");
        assertEq(control.totalBurnedTokens(), 0);
        assertEq(control.totalSaleProceeds(), 0.95 ether);

        // 64 wei buys floor(64e18 / 4e15) = 16,000 base units at the reserve.
        assertEq(treated.totalAllocatedTokens(), 16_000);
        assertEq(treated.totalBurnedTokens(), total - 16_000);
        assertEq(treated.totalSaleProceeds(), 64);
        assertEq(treated.totalRefundLiability(), 0);

        // Safety property still holds: the attack is an availability failure, not a solvency failure.
        assertEq(address(treated).balance, treated.totalSaleProceeds() + treated.totalRefundLiability());
        assertEq(address(control).balance, control.totalSaleProceeds() + control.totalRefundLiability());

        _log(string.concat("CSV,T1a,attack_gas_64_bids,", _u(fillGas), ",tx_gas_with_intrinsic,", _u(fillGas + 21_000)));
        _log(string.concat("CSV,T1a,attacker_eth_wei,64,control_proceeds_wei,", _u(control.totalSaleProceeds())));
        _log(
            string.concat(
                "CSV,T1a,tokens_sold_base_units,control,", _u(control.totalAllocatedTokens()), ",treated,", _u(treated.totalAllocatedTokens())
            )
        );
        _log(
            string.concat(
                "CSV,T1a,tokens_burned_base_units,control,", _u(control.totalBurnedTokens()), ",treated,", _u(treated.totalBurnedTokens())
            )
        );
        _log(string.concat("CSV,T1a,supply_cost_at_reserve_wei,", _u(SUPPLY * RESERVE_PRICE), ",attacker_cost_wei,64"));
    }

    /// H1 (late timing): the attacker acts in the last minutes, after real bidders have committed,
    /// and removes the only remaining chance to buy the rest of the supply at the lowest price.
    function test_T1_lateExhaustionBlocksMarginalBuyer() public {
        AuctionFactory factory = new AuctionFactory();
        uint256 t0 = block.timestamp;
        DutchAuction control = _create(factory);
        DutchAuction treated = _create(factory);

        vm.warp(t0 + 10);
        // 0.35 ETH is below the 0.4 ETH needed to buy the supply at the reserve, so the auction stays open.
        DutchAuction[2] memory both = [control, treated];
        for (uint256 i; i < 2; ++i) {
            vm.prank(alice);
            both[i].bid{value: 0.2 ether}();
            vm.prank(bob);
            both[i].bid{value: 0.15 ether}();
            assertEq(uint256(both[i].status()), uint256(DutchAuction.Status.Open));
        }

        vm.warp(t0 + 1100);
        SlotFiller attacker = new SlotFiller(treated);
        attacker.fill{value: 62}(62);
        assertEq(treated.commitmentCount(), 64);

        // One second later a third buyer arrives with 0.1 ETH at a price of about 0.0045 ETH.
        vm.warp(t0 + 1101);
        vm.prank(carol);
        control.bid{value: 0.1 ether}();
        vm.prank(carol);
        vm.expectRevert(DutchAuction.CommitmentCapReached.selector);
        treated.bid{value: 0.1 ether}();

        vm.warp(t0 + 1200);
        control.finalize();
        treated.finalize();

        assertTrue(control.soldOut());
        assertFalse(treated.soldOut());
        uint256 burnedControl = control.totalBurnedTokens();
        uint256 burnedTreated = treated.totalBurnedTokens();
        assertGt(burnedTreated, burnedControl + 12 * U, "attack burns at least 12 more tokens");

        // The attack still cost the attacker only 62 wei.
        assertEq(treated.grossAcceptedWei(address(attacker)), 62);

        _log(string.concat("CSV,T1b,burned_base_units,control,", _u(burnedControl), ",treated,", _u(burnedTreated)));
        _log(
            string.concat(
                "CSV,T1b,sold_base_units,control,", _u(control.totalAllocatedTokens()), ",treated,", _u(treated.totalAllocatedTokens())
            )
        );
        _log(
            string.concat(
                "CSV,T1b,proceeds_wei,control,", _u(control.totalSaleProceeds()), ",treated,", _u(treated.totalSaleProceeds())
            )
        );
    }

    /// H1 (cost incentive): the first claimer pays for settlement; later claimers do not.
    function test_T1_firstClaimerPaysForSettlement() public {
        (DutchAuction a, address[] memory bidders) = _build(64, true, 1);
        vm.warp(block.timestamp + 1200);

        vm.prank(bidders[0]);
        uint256 g = gasleft();
        a.claim();
        uint256 first = g - gasleft();
        assertTrue(a.finalized());

        vm.prank(bidders[1]);
        g = gasleft();
        a.claim();
        uint256 second = g - gasleft();

        assertGt(first, 20 * second, "first claim is more than 20x a later claim");
        _log(string.concat("CSV,T1c,first_claim_gas,", _u(first), ",second_claim_gas,", _u(second)));
        for (uint256 gwei_ = 1; gwei_ <= 30; gwei_ *= 5) {
            _log(string.concat("CSV,T1c,first_claim_cost_wei_at_gwei,", _u(gwei_), ",", _u(first * gwei_ * 1e9)));
        }
    }

    /// H1 (cost model): settlement gas grows linearly with the number of commitments, for two
    /// parameterisations (the repository's micro-price benchmark and reference-deployment prices).
    /// The linear fit and block-limit extrapolation are done in run_evidence.py from these rows.
    function test_T1_gasScalingSweep() public {
        uint32[7] memory caps = [uint32(8), 16, 32, 48, 64, 96, 128];
        for (uint256 v; v < 2; ++v) {
            bool realistic = v == 1;
            for (uint256 i; i < caps.length; ++i) {
                (uint256 fin, uint256 first, uint256 second) = _measure(caps[i], realistic);
                _log(
                    string.concat(
                        "CSV,T1d,", realistic ? "realistic" : "micro", ",", _u(caps[i]), ",", _u(fin), ",", _u(first), ",", _u(second)
                    )
                );
            }
        }
    }

    /// H1 (per-bid cost): each bid recomputes the projected close with a binary search.
    function test_T1_perBidGasProfile() public {
        uint256 n = 64;
        DutchAuction.Config memory c = DutchAuction.Config({
            admin: address(0xA11CE),
            startTime: uint64(block.timestamp),
            commitmentCap: uint32(n),
            startingPriceWeiPerToken: START_PRICE,
            reservePriceWeiPerToken: RESERVE_PRICE,
            wholeTokenSupply: SUPPLY,
            curve: DutchAuction.Curve.Linear,
            tokenName: "Gas",
            tokenSymbol: "GAS"
        });
        DutchAuction a = new DutchAuction(c);
        uint256 each = 6e17 / n;
        uint256 minGas = type(uint256).max;
        uint256 maxGas;
        uint256 sumGas;
        for (uint256 i; i < n; ++i) {
            address b = address(uint160(0x500000 + i));
            vm.deal(b, each);
            vm.prank(b);
            uint256 g = gasleft();
            a.bid{value: each}();
            uint256 used = g - gasleft();
            if (used < minGas) minGas = used;
            if (used > maxGas) maxGas = used;
            sumGas += used;
        }
        _log(string.concat("CSV,T1e,bid_gas_min,", _u(minGas), ",max,", _u(maxGas), ",mean,", _u(sumGas / n)));
    }

    /// H1 (recovery path): an ETH-rejecting bidder's combined claim reverts and rolls back the
    /// finalization it triggered, while claimTokens succeeds. The UI only exposes claimTokens and
    /// withdrawRefund(recipient) after settlement is recorded (web/src/ui/App.tsx).
    function test_T1_rejectingBidderRecoveryPath() public {
        AuctionFactory factory = new AuctionFactory();
        DutchAuction a = _create(factory);
        RejectingBidder bidder = new RejectingBidder(a);

        bidder.bid{value: 1.2 ether}(); // overbids, so a refund exists
        assertEq(uint256(a.status()), uint256(DutchAuction.Status.Closed));
        assertFalse(a.finalized());

        // The combined claim must send ETH and fails, which also undoes the finalization it started.
        vm.expectRevert(DutchAuction.TransferFailed.selector);
        bidder.claim();
        assertFalse(a.finalized(), "finalize was rolled back with the failed claim");

        // The token-only path still works and records settlement.
        bidder.claimTokens();
        assertTrue(a.finalized());
        assertGt(a.token().balanceOf(address(bidder)), 0);
        _log("CSV,T1f,combined_claim_reverts,1,finalize_rolled_back,1,claimTokens_succeeds,1");
    }

    // =========================================================================================
    // THEME 2: ordering and allocation fairness
    // =========================================================================================

    /// H2: with a uniform clearing price, a bot that lands one transaction ahead of a victim
    /// takes the victim's allocation at the same price. Paired design: same bids, one reordered.
    function test_T2_frontRunningDisplacesVictim() public {
        AuctionFactory factory = new AuctionFactory();
        uint256 t0 = block.timestamp;
        DutchAuction honest = _create(factory);
        DutchAuction attacked = _create(factory);
        vm.warp(t0 + 800);
        assertEq(honest.priceAtElapsed(800), 0.006 ether);

        // Honest order: Alice, then Bob.
        vm.prank(alice);
        honest.bid{value: 0.5 ether}();
        vm.prank(bob);
        honest.bid{value: 0.3 ether}();

        // Attacked order: Alice, then a bot that saw Bob's pending bid, then Bob.
        address bot = address(0xB07);
        vm.deal(bot, 1 ether);
        vm.prank(alice);
        attacked.bid{value: 0.5 ether}();
        vm.prank(bot);
        attacked.bid{value: 0.3 ether}();
        vm.prank(bob);
        vm.expectRevert(DutchAuction.AuctionClosed.selector);
        attacked.bid{value: 0.3 ether}();

        vm.warp(t0 + 1200);
        honest.finalize();
        attacked.finalize();

        uint256 price = honest.finalPriceWeiPerToken();
        assertEq(price, 0.006 ether);
        assertEq(attacked.finalPriceWeiPerToken(), price, "same clearing price");

        uint256 bobTokens = honest.tokenEntitlement(bob);
        assertEq(bobTokens, (0.1 ether * U) / price);
        assertEq(attacked.tokenEntitlement(bob), 0, "victim receives nothing");
        assertEq(attacked.tokenEntitlement(bot), bobTokens, "bot receives exactly the victim's tokens");
        assertEq(attacked.tokenEntitlement(alice), honest.tokenEntitlement(alice), "earlier bidder unaffected");
        assertEq(attacked.totalAllocatedTokens(), honest.totalAllocatedTokens());

        _log(string.concat("CSV,T2a,victim_tokens_base_units_honest,", _u(bobTokens), ",attacked,0"));
        _log(string.concat("CSV,T2a,victim_share_of_supply_ppm,", _u((bobTokens * 1e6) / (SUPPLY * U))));
        // Sensitivity of the bot's gain to an assumed secondary-market price (assumption, not a measurement).
        uint256[3] memory market = [uint256(0.006 ether), 0.008 ether, 0.012 ether];
        for (uint256 i; i < market.length; ++i) {
            uint256 gain = market[i] > price ? (bobTokens * (market[i] - price)) / U : 0;
            _log(string.concat("CSV,T2a,bot_gain_wei_at_market_price_wei,", _u(market[i]), ",", _u(gain)));
        }
    }

    struct Outcome {
        uint256[] tokens;
        uint256[] paid;
        uint256 rejected;
        uint256 allocated;
        uint256 burned;
        uint256 price;
    }

    function _run(uint256[] memory amts, uint8 mode) internal returns (Outcome memory o) {
        // mode 0: submitted order. 1: fully reversed. 2: the last two submissions swapped.
        uint256 k = amts.length;
        vm.warp(BASE);
        DutchAuction.Config memory c = DutchAuction.Config({
            admin: address(0xA11CE),
            startTime: uint64(BASE),
            commitmentCap: 64,
            startingPriceWeiPerToken: START_PRICE,
            reservePriceWeiPerToken: RESERVE_PRICE,
            wholeTokenSupply: SUPPLY,
            curve: DutchAuction.Curve.Linear,
            tokenName: "Sweep",
            tokenSymbol: "SWP"
        });
        DutchAuction a = new DutchAuction(c);
        vm.warp(BASE + 800); // price is exactly 0.006 ETH, so only ordering varies
        uint256[] memory sent = new uint256[](k);
        for (uint256 s; s < k; ++s) {
            uint256 j = s;
            if (mode == 1) j = k - 1 - s;
            else if (mode == 2 && s + 2 >= k) j = (s + 2 == k) ? k - 1 : k - 2;
            address b = address(uint160(0xB000 + j));
            vm.deal(b, amts[j]);
            vm.prank(b);
            try a.bid{value: amts[j]}() {
                sent[j] = amts[j];
            } catch {
                ++o.rejected;
            }
        }
        vm.warp(BASE + 1200);
        a.finalize();
        o.tokens = new uint256[](k);
        o.paid = new uint256[](k);
        for (uint256 j; j < k; ++j) {
            address b = address(uint160(0xB000 + j));
            o.tokens[j] = a.tokenEntitlement(b);
            o.paid[j] = sent[j] - a.refundEntitlement(b);
        }
        o.allocated = a.totalAllocatedTokens();
        o.burned = a.totalBurnedTokens();
        o.price = a.finalPriceWeiPerToken();
        // Safety invariants must hold in every run.
        assertLe(o.allocated, SUPPLY * U);
        assertEq(o.allocated + o.burned, SUPPLY * U);
        assertEq(address(a).balance, a.totalSaleProceeds() + a.totalRefundLiability());
    }

    /// H2: over many random bid sets, price uniformity holds exactly while allocation depends on
    /// order. Each set is executed in submitted order and in reverse order at the same instant.
    /// Two regimes are reported separately:
    ///   oversubscribed: total commitments reach the cost of the supply at the bid-time price, so a
    ///                   bid is cut off or split and later bids may be rejected.
    ///   decay-closed:   total commitments stay below that cost; the auction closes by price decay at a
    ///                   whole second, and the small rounding surplus is trimmed from the newest bid.
    struct Stats {
        uint256[8] count;
        uint256[8] changed;
        uint256[8] sumPpm;
        uint256[8] maxPpm;
        uint256[8] swapChanged;
        uint256[8] swapSumPpm;
        uint256[8] swapMaxPpm;
        uint256 rejected;
        uint256 priceChecks;
    }

    function _assertUniformPrice(Outcome memory o, uint256 k, Stats memory st) internal {
        for (uint256 j; j < k; ++j) {
            if (o.tokens[j] > 0) {
                assertEq(o.paid[j], _ceilDiv(o.tokens[j] * o.price, U));
                ++st.priceChecks;
            }
        }
    }

    function _displaced(Outcome memory x, Outcome memory y, uint256 k) internal pure returns (uint256 moved) {
        for (uint256 j; j < k; ++j) {
            moved += x.tokens[j] > y.tokens[j] ? x.tokens[j] - y.tokens[j] : y.tokens[j] - x.tokens[j];
        }
        moved /= 2; // each displaced token is counted once
    }

    /// Draws 2..16 bids. Class 0..3 caps an individual bid at 0.1, 0.2, 0.4, 0.6 ETH.
    function _draw(uint256 r, uint256 cls) internal pure returns (uint256[] memory amts, uint256 total) {
        uint256 hi = 0.1 ether * (cls == 3 ? 6 : (1 << cls));
        amts = new uint256[](2 + (r % 15));
        for (uint256 j; j < amts.length; ++j) {
            amts[j] = 0.02 ether + (uint256(keccak256(abi.encode(r, j))) % (hi - 0.02 ether));
            total += amts[j];
        }
    }

    function _check(uint256 regime, Outcome memory fwd, Outcome memory rev, uint256 k, uint256 decayBound) internal {
        if (regime == 1) {
            assertLe(_displaced(fwd, rev, k), decayBound, "decay-closed displacement is below one price step of surplus");
            assertEq(fwd.rejected + rev.rejected, 0, "no bid is rejected when the set is undersubscribed");
        } else {
            assertEq(fwd.price, rev.price, "bid-time clearing price does not depend on order");
        }
    }

    function _record(Stats memory st, uint256 idx, uint256 moved, uint256 swapMoved) internal pure {
        uint256 ppm = (moved * 1e6) / (SUPPLY * U);
        uint256 swapPpm = (swapMoved * 1e6) / (SUPPLY * U);
        ++st.count[idx];
        if (moved > 0) ++st.changed[idx];
        st.sumPpm[idx] += ppm;
        if (ppm > st.maxPpm[idx]) st.maxPpm[idx] = ppm;
        if (swapMoved > 0) ++st.swapChanged[idx];
        st.swapSumPpm[idx] += swapPpm;
        if (swapPpm > st.swapMaxPpm[idx]) st.swapMaxPpm[idx] = swapPpm;
    }

    function _scenario(uint256 seed, uint256 i, uint256 decayBound, Stats memory st) internal {
        (uint256[] memory amts, uint256 total) = _draw(uint256(keccak256(abi.encode(seed, i))), i % 4);
        uint256 k = amts.length;
        Outcome memory fwd = _run(amts, 0); // submitted order
        Outcome memory rev = _run(amts, 1); // fully reversed
        Outcome memory swp = _run(amts, 2); // last two submissions swapped
        _assertUniformPrice(fwd, k, st);
        _assertUniformPrice(rev, k, st);
        uint256 idx = (i % 4) * 2 + (total >= SUPPLY * 0.006 ether ? 0 : 1);
        _check(idx % 2, fwd, rev, k, decayBound);
        _record(st, idx, _displaced(fwd, rev, k), _displaced(fwd, swp, k));
        st.rejected += fwd.rejected + rev.rejected;
    }

    function test_T2_orderSensitivitySweep() public {
        vm.pauseGasMetering(); // 1,600 auction deployments exceed the default per-test gas budget
        uint256 seed = uint256(keccak256("evidence-order-sweep-v1"));
        // Upper bound on the decay-closed displacement: surplus < SUPPLY * one-second price step.
        uint256 stepWei = _ceilDiv(START_PRICE - RESERVE_PRICE, 1200) + 1;
        uint256 bound = (SUPPLY * stepWei * U) / RESERVE_PRICE + 1;
        Stats memory st;
        for (uint256 i; i < 800; ++i) {
            _scenario(seed, i, bound, st);
        }
        string[4] memory classes = ["bids_below_0.1ETH", "bids_below_0.2ETH", "bids_below_0.4ETH", "bids_below_0.6ETH"];
        string[2] memory regimes = ["oversubscribed", "decay_closed"];
        for (uint256 c; c < 4; ++c) {
            for (uint256 g; g < 2; ++g) {
                uint256 idx = c * 2 + g;
                uint256 mean = st.count[idx] == 0 ? 0 : st.sumPpm[idx] / st.count[idx];
                _log(
                    string.concat(
                        "CSV,T2b,", classes[c], ",", regimes[g], ",scenarios,", _u(st.count[idx]), ",allocation_changed,", _u(st.changed[idx]), ",mean_displaced_ppm,", _u(mean)
                    )
                );
                _log(string.concat("CSV,T2b,", classes[c], ",", regimes[g], ",max_displaced_ppm,", _u(st.maxPpm[idx])));
                uint256 swapMean = st.count[idx] == 0 ? 0 : st.swapSumPpm[idx] / st.count[idx];
                _log(
                    string.concat(
                        "CSV,T2c,", classes[c], ",", regimes[g], ",swap_changed,", _u(st.swapChanged[idx]), ",swap_mean_ppm,", _u(swapMean), ",swap_max_ppm,", _u(st.swapMaxPpm[idx])
                    )
                );
            }
        }
        _log(string.concat("CSV,T2b,uniform_price_checks_passed,", _u(st.priceChecks), ",rejected_bids_total,", _u(st.rejected), ",decay_bound_base_units,", _u(bound)));
    }

    // =========================================================================================
    // THEME 3: administrator control and proceeds recovery
    // =========================================================================================

    /// H3a: administrative authority cannot be transferred or renounced, by anyone.
    function test_T3_ownershipIsFixed() public {
        vm.prank(teamKey);
        AuctionFactory factory = new AuctionFactory();
        assertEq(factory.owner(), teamKey);

        vm.startPrank(teamKey);
        vm.expectRevert(AuctionFactory.OwnershipIsFixed.selector);
        factory.transferOwnership(address(0xBEEF));
        vm.expectRevert(AuctionFactory.OwnershipIsFixed.selector);
        factory.renounceOwnership();
        DutchAuction a = _create(factory);
        vm.stopPrank();

        assertEq(a.admin(), teamKey, "auction admin is the factory owner at creation");
        _log("CSV,T3a,transfer_reverts,1,renounce_reverts,1,auction_admin_equals_factory_owner,1");
    }

    /// H3b: if the fixed admin is a contract that cannot receive ETH, proceeds are locked for good
    /// while bidders are unaffected. If the admin contract can change its own behaviour, the
    /// proceeds are recoverable, so permanence depends on the admin's own code.
    function test_T3_proceedsLockedWhenAdminRejectsEth() public {
        Treasury treasury = new Treasury();
        DutchAuction a = DutchAuction(treasury.create(_input("Locked", "LCK", 0)));
        assertEq(a.admin(), address(treasury));

        vm.prank(alice);
        a.bid{value: 1.2 ether}(); // sells out at 1 ETH, so 0.2 ETH is refundable
        a.finalize();
        uint256 proceeds = a.totalSaleProceeds();
        assertEq(proceeds, 1 ether);

        // Bidders are unaffected by the admin's problem.
        vm.prank(alice);
        a.claim();
        assertEq(a.token().balanceOf(alice), SUPPLY * U);
        assertEq(address(a).balance, proceeds, "only the proceeds remain");

        // The admin's withdrawal fails now and a year later.
        vm.expectRevert(DutchAuction.TransferFailed.selector);
        treasury.withdraw(a);
        vm.warp(block.timestamp + 365 days);
        vm.expectRevert(DutchAuction.TransferFailed.selector);
        treasury.withdraw(a);

        // Nobody else can step in.
        vm.prank(mallory);
        vm.expectRevert(DutchAuction.OnlyAdmin.selector);
        a.withdrawProceeds();
        assertEq(address(a).balance, proceeds, "proceeds still locked");

        // Boundary: an admin contract that can flip its own behaviour recovers the funds.
        treasury.setAccepting(true);
        treasury.withdraw(a);
        assertEq(address(treasury).balance, proceeds);
        assertEq(address(a).balance, 0);
        _log(string.concat("CSV,T3b,locked_wei,", _u(proceeds), ",bidder_claim_ok,1,recovered_after_admin_change,1"));
    }

    /// H3c: what a holder of a stolen admin key can and cannot do.
    function test_T3_stolenKeyCapabilitiesAndLimits() public {
        vm.prank(teamKey);
        AuctionFactory factory = new AuctionFactory();
        uint64 later = uint64(block.timestamp + 1 hours);

        // The team schedules three sales.
        address[3] memory scheduled;
        for (uint256 i; i < 3; ++i) {
            vm.prank(teamKey);
            scheduled[i] = factory.createAuction(_input("Team Token", "TEAM", later + uint64(i)));
        }
        // The attacker (holding teamKey) cancels all of them; every escrow is burned.
        for (uint256 i; i < 3; ++i) {
            vm.prank(teamKey);
            factory.cancelAuction(scheduled[i]);
            DutchAuction a = DutchAuction(scheduled[i]);
            assertEq(uint256(a.status()), uint256(DutchAuction.Status.Cancelled));
            assertEq(a.token().totalSupply(), 0);
        }

        // The legitimate team cannot evict the attacker: ownership is fixed.
        vm.prank(teamKey);
        vm.expectRevert(AuctionFactory.OwnershipIsFixed.selector);
        factory.transferOwnership(address(0xBEEF));

        // The attacker can list a misleading auction through the official factory. The front end
        // enumerates every auction with auctionCount()/auctionAt() (web/src/chain.ts:168-171).
        uint256 before_ = factory.auctionCount();
        vm.prank(teamKey);
        DutchAuction rogue = DutchAuction(factory.createAuction(_input("Uniswap", "UNI", 0)));
        assertEq(factory.auctionCount(), before_ + 1);
        assertEq(factory.auctionAt(before_), address(rogue));
        assertEq(rogue.token().symbol(), "UNI");

        // Limits: bidder refunds stay reserved after the attacker withdraws proceeds.
        vm.prank(alice);
        rogue.bid{value: 1.2 ether}();
        rogue.finalize();
        vm.prank(teamKey);
        rogue.withdrawProceeds();
        assertEq(address(rogue).balance, rogue.totalRefundLiability());
        vm.prank(alice);
        rogue.claim();
        assertEq(rogue.token().balanceOf(alice), SUPPLY * U);
        assertEq(address(rogue).balance, 0);

        // Limits: a started auction cannot be cancelled.
        vm.prank(teamKey);
        DutchAuction live = DutchAuction(factory.createAuction(_input("Live", "LIVE", 0)));
        vm.prank(teamKey);
        vm.expectRevert(DutchAuction.NotCancellable.selector);
        factory.cancelAuction(address(live));

        _log("CSV,T3c,scheduled_auctions_cancelled,3,escrow_burned,1,eviction_possible,0,rogue_listed_by_enumeration,1,refunds_protected,1,started_auction_cancellable,0");
    }

    // =========================================================================================
    // DEFENCES: negative controls for the reentrancy claims in the paper
    // =========================================================================================

    function _singleTokenAuction(address admin_) internal returns (DutchAuction) {
        DutchAuction.Config memory c = DutchAuction.Config({
            admin: admin_,
            startTime: uint64(block.timestamp),
            commitmentCap: 64,
            startingPriceWeiPerToken: 10 ether,
            reservePriceWeiPerToken: 5 ether,
            wholeTokenSupply: 1,
            curve: DutchAuction.Curve.Linear,
            tokenName: "One",
            tokenSymbol: "ONE"
        });
        return new DutchAuction(c);
    }

    /// D1: a bidder contract re-enters from its ETH receive hook through every external
    /// state-changing entry point. Every attempt must fail with the reentrancy guard error and
    /// the bidder must receive exactly its entitlement once.
    function test_D_bidderReentrancyMatrix() public {
        bytes4 guard = ReentrancyGuard.ReentrancyGuardReentrantCall.selector;
        uint8[6] memory modes = [1, 2, 3, 4, 5, 6];
        uint256 blocked;
        for (uint256 m; m < modes.length; ++m) {
            DutchAuction a = _singleTokenAuction(address(0xA11CE));
            ReenteringBidder attacker = new ReenteringBidder(a);
            attacker.bid{value: 12 ether}(); // overbids by 2 ETH so a refund exists
            a.finalize();
            attacker.setMode(modes[m]);
            if (modes[m] == 3) attacker.withdrawRefund();
            else attacker.claim();

            assertEq(attacker.attempts(), 1, "hook ran exactly once");
            assertEq(attacker.successes(), 0, "re-entry never succeeds");
            assertEq(attacker.selectorCount(), 1);
            assertEq(attacker.selectors(0), guard, "failure is the reentrancy guard");
            assertEq(address(attacker).balance, 2 ether, "refund paid exactly once");
            assertEq(address(a).balance, a.totalSaleProceeds(), "no ETH leaked");
            ++blocked;
        }
        _log(string.concat("CSV,D1,entry_points_tested,", _u(modes.length), ",blocked_by_guard,", _u(blocked)));
    }

    /// D2: an admin contract re-enters from its ETH receive hook while proceeds are paid out.
    function test_D_adminReentrancyMatrix() public {
        bytes4 guard = ReentrancyGuard.ReentrancyGuardReentrantCall.selector;
        uint8[4] memory modes = [1, 2, 3, 4];
        uint256 blocked;
        for (uint256 m; m < modes.length; ++m) {
            ReenteringAdmin admin_ = new ReenteringAdmin();
            DutchAuction a = _singleTokenAuction(address(admin_));
            admin_.setAuction(a);
            vm.prank(alice);
            a.bid{value: 12 ether}();
            a.finalize();
            admin_.setMode(modes[m]);
            admin_.withdraw();

            assertEq(admin_.attempts(), 1);
            assertEq(admin_.successes(), 0);
            assertEq(admin_.selectors(0), guard);
            assertEq(address(admin_).balance, 10 ether, "proceeds paid exactly once");
            assertEq(address(a).balance, a.totalRefundLiability(), "refund reserve untouched");
            ++blocked;
        }
        _log(string.concat("CSV,D2,entry_points_tested,", _u(modes.length), ",blocked_by_guard,", _u(blocked)));
    }

    // =========================================================================================
    // Gas measurement helpers
    // =========================================================================================

    function _build(uint32 cap, bool realistic, uint256 salt) internal returns (DutchAuction a, address[] memory bidders) {
        DutchAuction.Config memory c = DutchAuction.Config({
            admin: address(0xA11CE),
            startTime: uint64(block.timestamp),
            commitmentCap: cap,
            startingPriceWeiPerToken: realistic ? START_PRICE : 7,
            reservePriceWeiPerToken: realistic ? RESERVE_PRICE : 3,
            wholeTokenSupply: realistic ? SUPPLY : uint256(cap) * 31,
            curve: DutchAuction.Curve.Linear,
            tokenName: "Gas",
            tokenSymbol: "GAS"
        });
        a = new DutchAuction(c);
        bidders = new address[](cap);
        uint256 each = realistic ? 6e17 / cap : 100;
        for (uint32 i; i < cap; ++i) {
            address b = address(uint160(0x100000 + salt * 0x10000 + i));
            bidders[i] = b;
            vm.deal(b, each);
            vm.prank(b);
            a.bid{value: each}();
        }
    }

    function _measure(uint32 cap, bool realistic) internal returns (uint256 fin, uint256 first, uint256 second) {
        (DutchAuction a1,) = _build(cap, realistic, 1);
        vm.warp(block.timestamp + 1200);
        uint256 g = gasleft();
        a1.finalize();
        fin = g - gasleft();

        (DutchAuction a2, address[] memory b2) = _build(cap, realistic, 2);
        vm.warp(block.timestamp + 1200);
        vm.prank(b2[cap - 1]);
        g = gasleft();
        a2.claim();
        first = g - gasleft();
        assertTrue(a2.finalized());

        vm.prank(b2[0]);
        g = gasleft();
        a2.claim();
        second = g - gasleft();
    }
}

/// A bidder contract that rejects all incoming ETH, including refunds.
contract RejectingBidder {
    DutchAuction private immutable auction;

    constructor(DutchAuction auction_) {
        auction = auction_;
    }

    function bid() external payable {
        auction.bid{value: msg.value}();
    }

    function claim() external {
        auction.claim();
    }

    function claimTokens() external {
        auction.claimTokens();
    }

    receive() external payable {
        revert("reject ETH");
    }
}
