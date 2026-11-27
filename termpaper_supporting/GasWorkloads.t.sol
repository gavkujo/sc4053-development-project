// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {Test} from "forge-std/Test.sol";
import {DutchAuction} from "../src/DutchAuction.sol";

/*
 * Settlement gas of the unmodified DutchAuction for different workloads.
 *
 * One call measures one point. The workload is chosen with environment variables so that a driver
 * (run_gas_workloads.py) can sweep sizes and search for the size at which gas crosses a limit.
 *
 *   N          number of commitments (also used as the commitment cap, so sizes above the factory's 64 can be measured)
 *   BIDDERS    number of distinct bidder addresses, spread round-robin over the commitments
 *   REALISTIC  1 for the reference prices (100 tokens, 0.01 to 0.004 ETH), 0 for the repository benchmark's micro prices
 *
 * With micro prices about 7% of the accepted ETH is surplus and is trimmed from the newest commitments, so
 * refund-bearing claims are included. With reference prices the auction closes at the exact second the committed ETH
 * covers the supply, so almost nothing is trimmed.
 *
 * Gas is measured as gasleft() before and after the call, with metering paused during setup. This excludes the 21,000
 * intrinsic gas and calldata of a transaction, which the driver adds when comparing with a per-transaction limit.
 */
contract GasWorkloadTest is Test {
    address private constant ADMIN = address(0xA11CE);

    function _build(uint256 n, uint256 k, bool realistic, uint256 salt) internal returns (DutchAuction a, address[] memory bidders) {
        DutchAuction.Config memory c = DutchAuction.Config({
            admin: ADMIN,
            startTime: uint64(block.timestamp),
            commitmentCap: uint32(n),
            startingPriceWeiPerToken: realistic ? 0.01 ether : 7,
            reservePriceWeiPerToken: realistic ? 0.004 ether : 3,
            wholeTokenSupply: realistic ? 100 : n * 31,
            curve: DutchAuction.Curve.Linear,
            tokenName: "Gas",
            tokenSymbol: "GAS"
        });
        a = new DutchAuction(c);
        uint256 each = realistic ? 6e17 / n : 100;
        bidders = new address[](k);
        uint256[] memory count = new uint256[](k);
        for (uint256 j; j < n; ++j) ++count[j % k];
        for (uint256 b; b < k; ++b) {
            bidders[b] = address(uint160(0x100000 + salt * 0x1000000 + b));
            vm.deal(bidders[b], count[b] * each);
        }
        for (uint256 j; j < n; ++j) {
            vm.prank(bidders[j % k]);
            a.bid{value: each}();
        }
    }

    function test_gasWorkload() public {
        uint256 n = vm.envOr("N", uint256(0));
        if (n == 0) return; // parameters are supplied by run_gas_workloads.py
        uint256 k = vm.envUint("BIDDERS");
        bool realistic = vm.envUint("REALISTIC") == 1;
        require(k >= 1 && k <= n, "bidders out of range");

        vm.pauseGasMetering();
        (DutchAuction a1,) = _build(n, k, realistic, 1);
        vm.warp(block.timestamp + 1200);
        (DutchAuction a2, address[] memory b2) = _build(n, k, realistic, 2);
        // The second auction started at the earlier timestamp, so move it to its own deadline as well.
        vm.warp(a2.startTime() + 1200);
        vm.resumeGasMetering();

        uint256 g = gasleft();
        a1.finalize();
        uint256 finalizeGas = g - gasleft();

        vm.prank(b2[0]);
        g = gasleft();
        a2.claim();
        uint256 firstClaimGas = g - gasleft();

        assertTrue(a1.finalized());
        assertTrue(a2.finalized());
        assertEq(a1.commitmentCount(), n);
        assertEq(a1.bidderCount(), k);
        // Conservation holds at every size.
        assertEq(a1.totalSaleProceeds() + a1.totalRefundLiability(), a1.totalEthReceived());

        emit log_string(
            string.concat(
                "CSV,GW,",
                vm.toString(realistic ? 1 : 0), ",", vm.toString(k), ",", vm.toString(n), ",", vm.toString(finalizeGas), ",", vm.toString(firstClaimGas), ",",
                vm.toString(a1.totalBurnedTokens() > 0 ? 1 : 0), ",", vm.toString(a1.refundEntitlement(b2[0]) > 0 ? 1 : 0)
            )
        );
    }
}
