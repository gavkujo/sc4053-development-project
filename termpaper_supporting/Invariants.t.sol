// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {Test} from "forge-std/Test.sol";
import {DutchAuction} from "../src/DutchAuction.sol";
import {AuctionToken} from "../src/AuctionToken.sol";

/*
 * Stateful invariant testing of the unmodified DutchAuction.
 *
 * A handler drives random sequences of bids (1 wei to 1.5 ETH), time advances, finalization,
 * all three claim paths, proceeds withdrawal and cancellation from six addresses. After every call
 * Foundry checks the invariants below. Reference prices and curve; cap 16 so that the capacity
 * limit is reached in many runs.
 */
contract AuctionHandler is Test {
    DutchAuction public immutable auction;
    AuctionToken public immutable token;
    address public immutable admin;
    address[] public actors;

    // Ghost state, maintained from observed balance changes only.
    uint256 public ghostIn; // ETH accepted by bid() calls (msg.value)
    uint256 public ghostOut; // ETH that left the auction
    uint256 public ghostProceedsOut; // ETH withdrawn by the admin
    mapping(address => uint256) public deposits; // total msg.value of accepted bids per actor
    mapping(address => uint256) public tokensGot;
    mapping(address => uint256) public refundGot;

    // Entitlements recorded the first time finalization is observed.
    bool public snapshotTaken;
    mapping(address => uint256) public snapTokens;
    mapping(address => uint256) public snapRefund;

    uint256 public calls;
    uint256 public bidsAccepted;
    uint256 public capacityRejections;
    uint256 public finalizations;
    uint256 public claimsPaid;

    constructor(DutchAuction auction_, address admin_) {
        auction = auction_;
        token = auction_.token();
        admin = admin_;
        for (uint256 i; i < 6; ++i) {
            address a = address(uint160(0xC0DE00 + i));
            actors.push(a);
            vm.deal(a, 1_000 ether);
        }
    }

    function actorCount() external view returns (uint256) {
        return actors.length;
    }

    function _actor(uint256 seed) internal view returns (address) {
        return actors[seed % actors.length];
    }

    function _snapshot() internal {
        ++calls;
        if (!snapshotTaken && auction.finalized()) {
            snapshotTaken = true;
            ++finalizations;
            for (uint256 i; i < actors.length; ++i) {
                snapTokens[actors[i]] = auction.tokenEntitlement(actors[i]);
                snapRefund[actors[i]] = auction.refundEntitlement(actors[i]);
            }
        }
    }

    function bid(uint256 actorSeed, uint256 amount) external {
        address who = _actor(actorSeed);
        amount = bound(amount, 1, 1.5 ether);
        vm.prank(who);
        try auction.bid{value: amount}() {
            ghostIn += amount;
            deposits[who] += amount;
            ++bidsAccepted;
        } catch (bytes memory reason) {
            if (reason.length >= 4 && bytes4(reason) == DutchAuction.CommitmentCapReached.selector) ++capacityRejections;
        }
        _snapshot();
    }

    /// Several small bids in a row, so that the commitment cap is reached without selling the supply out.
    function bidBurst(uint256 seed, uint256 n) external {
        n = bound(n, 2, 20);
        for (uint256 i; i < n; ++i) {
            address who = _actor(uint256(keccak256(abi.encode(seed, i))));
            uint256 amount = bound(uint256(keccak256(abi.encode(seed, i, "amt"))), 1, 1e12);
            vm.prank(who);
            try auction.bid{value: amount}() {
                ghostIn += amount;
                deposits[who] += amount;
                ++bidsAccepted;
            } catch (bytes memory reason) {
                if (reason.length >= 4 && bytes4(reason) == DutchAuction.CommitmentCapReached.selector) ++capacityRejections;
            }
        }
        _snapshot();
    }

    function warp(uint256 dt) external {
        vm.warp(block.timestamp + bound(dt, 1, 400));
        _snapshot();
    }

    function finalize() external {
        try auction.finalize() {} catch {}
        _snapshot();
    }

    function _measuredCall(address who, uint8 kind) internal {
        uint256 balBefore = address(auction).balance;
        uint256 ethBefore = who.balance;
        uint256 tokBefore = token.balanceOf(who);
        vm.prank(who);
        bool ok = true;
        if (kind == 0) {
            try auction.claim() {} catch {
                ok = false;
            }
        } else if (kind == 1) {
            try auction.claimTokens() {} catch {
                ok = false;
            }
        } else {
            try auction.withdrawRefund(payable(who)) {} catch {
                ok = false;
            }
        }
        if (ok) {
            ++claimsPaid;
            uint256 out = balBefore - address(auction).balance;
            ghostOut += out;
            refundGot[who] += who.balance - ethBefore;
            tokensGot[who] += token.balanceOf(who) - tokBefore;
        }
        _snapshot();
    }

    function claim(uint256 actorSeed) external {
        _measuredCall(_actor(actorSeed), 0);
    }

    function claimTokens(uint256 actorSeed) external {
        _measuredCall(_actor(actorSeed), 1);
    }

    function withdrawRefund(uint256 actorSeed) external {
        _measuredCall(_actor(actorSeed), 2);
    }

    function withdrawProceeds() external {
        uint256 balBefore = address(auction).balance;
        uint256 adminBefore = admin.balance;
        vm.prank(admin);
        try auction.withdrawProceeds() {
            uint256 out = balBefore - address(auction).balance;
            ghostOut += out;
            ghostProceedsOut += out;
            // The admin must receive exactly what left the contract.
            assertEq(admin.balance - adminBefore, out);
        } catch {}
        _snapshot();
    }

    function cancel() external {
        vm.prank(admin);
        try auction.cancel() {} catch {}
        _snapshot();
    }
}

contract AuctionInvariantTest is Test {
    address private constant ADMIN = address(0xA11CE);
    uint32 private constant CAP = 16;

    DutchAuction private auction;
    AuctionToken private token;
    AuctionHandler private handler;

    function setUp() public {
        vm.warp(1_700_000_000);
        DutchAuction.Config memory c = DutchAuction.Config({
            admin: ADMIN,
            startTime: uint64(block.timestamp),
            commitmentCap: CAP,
            startingPriceWeiPerToken: 0.01 ether,
            reservePriceWeiPerToken: 0.004 ether,
            wholeTokenSupply: 100,
            curve: DutchAuction.Curve.QuadraticFastInitial,
            tokenName: "Invariant Token",
            tokenSymbol: "INV"
        });
        auction = new DutchAuction(c);
        token = auction.token();
        handler = new AuctionHandler(auction, ADMIN);
        vm.deal(ADMIN, 1 ether);
        targetContract(address(handler));
    }

    /// Every wei received is either still held or has been paid out; the contract's own counter agrees.
    function invariant_ethIsConserved() public view {
        assertEq(address(auction).balance + handler.ghostOut(), handler.ghostIn());
        assertEq(auction.totalEthReceived(), handler.ghostIn());
    }

    /// After settlement the balance covers every unpaid refund plus the unwithdrawn proceeds.
    function invariant_contractIsSolvent() public view {
        if (!auction.finalized()) return;
        assertGe(
            address(auction).balance,
            auction.totalRefundLiability() + (auction.totalSaleProceeds() - auction.proceedsWithdrawn())
        );
    }

    /// Sale proceeds are paid at most once and only to the admin.
    function invariant_proceedsPaidAtMostOnce() public view {
        assertLe(auction.proceedsWithdrawn(), auction.totalSaleProceeds());
        assertEq(auction.proceedsWithdrawn(), handler.ghostProceedsOut());
    }

    /// Tokens are only ever escrowed, held by bidders or burned.
    function invariant_tokenSupplyIsConserved() public view {
        assertEq(token.totalSupply() + auction.totalBurnedTokens(), auction.tokenSupply());
        assertLe(auction.totalAllocatedTokens(), auction.tokenSupply());
        uint256 held = token.balanceOf(address(auction));
        for (uint256 i; i < handler.actorCount(); ++i) {
            held += token.balanceOf(handler.actors(i));
        }
        assertEq(held, token.totalSupply());
    }

    /// Each actor receives exactly its entitlement, once, through any of the claim paths.
    function invariant_payoutsMatchEntitlementsExactlyOnce() public view {
        for (uint256 i; i < handler.actorCount(); ++i) {
            address a = handler.actors(i);
            assertEq(handler.tokensGot(a), auction.tokensClaimed(a) ? auction.tokenEntitlement(a) : 0);
            assertEq(handler.refundGot(a), auction.refundClaimed(a) ? auction.refundEntitlement(a) : 0);
        }
    }

    /// The refund liability equals the refunds that remain unpaid.
    function invariant_refundLiabilityMatchesUnpaidRefunds() public view {
        if (!auction.finalized()) {
            assertEq(auction.totalRefundLiability(), 0);
            return;
        }
        uint256 unpaid;
        for (uint256 i; i < handler.actorCount(); ++i) {
            address a = handler.actors(i);
            if (!auction.refundClaimed(a)) unpaid += auction.refundEntitlement(a);
        }
        assertEq(auction.totalRefundLiability(), unpaid);
    }

    /// Entitlements never change after finalization, whatever the claim order.
    function invariant_entitlementsAreFrozenAfterFinalization() public view {
        if (!handler.snapshotTaken()) return;
        for (uint256 i; i < handler.actorCount(); ++i) {
            address a = handler.actors(i);
            assertEq(auction.tokenEntitlement(a), handler.snapTokens(a));
            assertEq(auction.refundEntitlement(a), handler.snapRefund(a));
        }
    }

    /// For every bidder, what was deposited equals the charge for its tokens plus its refund, so each wei
    /// is accounted for exactly once and the charge is the rounded-up price times the tokens.
    function invariant_everyDepositIsChargedOrRefunded() public view {
        if (!auction.finalized()) return;
        uint256 price = auction.finalPriceWeiPerToken();
        for (uint256 i; i < handler.actorCount(); ++i) {
            address a = handler.actors(i);
            uint256 t = auction.tokenEntitlement(a);
            uint256 charge = t == 0 ? 0 : (t * price - 1) / 1e18 + 1;
            assertEq(handler.deposits(a), auction.refundEntitlement(a) + charge);
        }
    }

    /// The commitment cap is never exceeded.
    function invariant_capIsRespected() public view {
        assertLe(auction.commitmentCount(), CAP);
    }

    /// Reported once at the end of the run so the results file records how much was exercised.
    function invariant_zzCoverageReport() public {
        emit log_string(
            string.concat(
                "CSV,INV,calls_in_last_run,", vm.toString(handler.calls()), ",bids_accepted,", vm.toString(handler.bidsAccepted()),
                ",capacity_rejections,", vm.toString(handler.capacityRejections()), ",finalizations,", vm.toString(handler.finalizations()),
                ",claims_paid,", vm.toString(handler.claimsPaid())
            )
        );
    }
}
