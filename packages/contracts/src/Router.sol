// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// ─────────────────────────────────────────────────────────────────────────────
// Router.sol — Pure bonding curve math, zero side effects
//
// Constant-product AMM: x * y = k
//   x = tokenReserve  (tokens in curve)
//   y = usdcReserve   (virtualUsdcReserve + usdcRealRaised)
//   k = x * y (constant)
//
// ── Why virtual reserve? ─────────────────────────────────────────────────────
//   The virtual USDC seed ($3,000) sets the opening price without requiring
//   actual USDC to be locked. It permanently shapes the curve — the creator
//   specifies it at launch time and it never changes.
//
//   Opening price = virtualUsdcReserve / CURVE_SUPPLY
//                 = 3000e18 / 750_000_000e18
//                 = $0.000004 per token
//
// ── No fees here ─────────────────────────────────────────────────────────────
//   Fees are deducted ONLY in Zap.sol before calling Router. Router always
//   receives net USDC (after the 1% fee). This keeps math clean and testable.
//
// ── Invariant ────────────────────────────────────────────────────────────────
//   tokenReserve * (virtualUsdcReserve + usdcRealRaised) = k (constant)
//   After a buy:  newTokenReserve * newUsdcReserve = k
//   After a sell: newTokenReserve * newUsdcReserve = k
// ─────────────────────────────────────────────────────────────────────────────

import {Pair} from "./Pair.sol";

contract Router {
    // ─── Constants ───────────────────────────────────────────────────────────

    uint256 public constant CURVE_SUPPLY        = 750_000_000e18;
    uint256 public constant LP_SUPPLY           = 250_000_000e18;
    uint256 public constant VIRTUAL_USDC_SEED   = 3_000e18;       // $3,000
    uint256 public constant GRADUATION_THRESHOLD = 12_000e18;     // $12,000 real USDC

    // ─── Access control ──────────────────────────────────────────────────────

    address public immutable bonding;

    modifier onlyBonding() {
        require(msg.sender == bonding, "Router: not bonding");
        _;
    }

    constructor(address _bonding) {
        require(_bonding != address(0), "Router: zero address");
        bonding = _bonding;
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Preview functions (read-only, callable by anyone)
    // ─────────────────────────────────────────────────────────────────────────

    /// @notice Preview: how many tokens does a buyer receive for `netUsdcIn`?
    /// @param pair       The Pair contract.
    /// @param netUsdcIn  USDC after the 1% fee (18 decimals).
    /// @return tokensOut Number of tokens the buyer receives.
    /// @return newUsdcRealRaised Updated real USDC total after this buy.
    /// @return newTokenReserve   Updated token reserve after this buy.
    function previewBuy(address pair, uint256 netUsdcIn)
        external view
        returns (uint256 tokensOut, uint256 newUsdcRealRaised, uint256 newTokenReserve)
    {
        return _computeBuy(pair, netUsdcIn);
    }

    /// @notice Preview: how much USDC does a seller receive for `tokensIn`?
    /// @param pair      The Pair contract.
    /// @param tokensIn  Tokens the seller wants to sell.
    /// @return usdcOut          USDC the seller receives (before any fee — Router is fee-free).
    /// @return newUsdcRealRaised Updated real USDC total after this sell.
    /// @return newTokenReserve   Updated token reserve after this sell.
    function previewSell(address pair, uint256 tokensIn)
        external view
        returns (uint256 usdcOut, uint256 newUsdcRealRaised, uint256 newTokenReserve)
    {
        return _computeSell(pair, tokensIn);
    }

    /// @notice Returns the current spot price (USDC per token, 1e18 precision).
    function spotPrice(address pair) external view returns (uint256) {
        Pair p = Pair(pair);
        uint256 usdcReserve = p.virtualUsdcReserve() + p.usdcRealRaised();
        if (p.tokenReserve() == 0) return 0;
        return usdcReserve * 1e18 / p.tokenReserve();
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Execute functions (onlyBonding)
    // ─────────────────────────────────────────────────────────────────────────

    /// @notice Execute a buy on the bonding curve.
    ///         Bonding.sol has already collected and validated netUsdcIn.
    /// @return tokensOut            Tokens to transfer to the buyer.
    /// @return newUsdcRealRaised    Written back to Pair.
    /// @return newTokenReserve      Written back to Pair.
    /// @return graduationTriggered  True if this buy crossed the $12,000 threshold.
    /// @dev Router computes the math and returns values; Bonding calls Pair.updateReserves.
    function buy(address pair, uint256 netUsdcIn, uint256 deadline)
        external
        view
        onlyBonding
        returns (
            uint256 tokensOut,
            uint256 newUsdcRealRaised,
            uint256 newTokenReserve,
            bool    graduationTriggered
        )
    {
        require(block.timestamp <= deadline, "Router: expired");

        (tokensOut, newUsdcRealRaised, newTokenReserve) = _computeBuy(pair, netUsdcIn);

        graduationTriggered = newUsdcRealRaised >= GRADUATION_THRESHOLD;
    }

    /// @notice Execute a sell on the bonding curve.
    /// @return usdcOut           USDC to transfer back to the seller (pre-fee).
    /// @return newUsdcRealRaised Written back to Pair.
    /// @return newTokenReserve   Written back to Pair.
    /// @dev Router computes the math and returns values; Bonding calls Pair.updateReserves.
    function sell(address pair, uint256 tokensIn, uint256 deadline)
        external
        view
        onlyBonding
        returns (uint256 usdcOut, uint256 newUsdcRealRaised, uint256 newTokenReserve)
    {
        require(block.timestamp <= deadline, "Router: expired");

        (usdcOut, newUsdcRealRaised, newTokenReserve) = _computeSell(pair, tokensIn);
    }

    /// @notice Compute the LP USDC reserve amount to hold back at graduation.
    ///
    /// @dev LP is seeded with 250M tokens at the current bonding curve price.
    ///      The USDC amount must match that price to avoid first-block arbitrage.
    ///
    ///      lpUsdcReserve = LP_SUPPLY * spotPrice / 1e18
    ///
    ///      Bonding holds this USDC back (never sends to AsterAdapter).
    ///      AsterAdapter receives: usdcRealRaised - lpUsdcReserve.
    ///
    /// @return lpUsdcReserve  USDC to reserve for PancakeSwap LP seeding.
    /// @return asterUsdc      USDC to send to AsterAdapter for the perp position.
    /// @notice Compute LP/Aster USDC split at graduation.
    ///
    /// @dev Uses the REAL average price (raised / tokensSold), not the virtual-inflated
    ///      bonding-curve spot price. This avoids the situation where the virtual seed
    ///      makes lpUsdcReserve > raised (which would leave nothing for Aster).
    ///
    ///      realAvgPrice = usdcRealRaised / tokensSold
    ///      lpUsdcReserve = LP_SUPPLY * realAvgPrice   (clamped to raised)
    ///      asterUsdc = raised - lpUsdcReserve
    function computeGraduationSplit(address pair)
        external view
        returns (uint256 lpUsdcReserve, uint256 asterUsdc)
    {
        Pair p = Pair(pair);
        uint256 raised      = p.usdcRealRaised();
        uint256 tokensSold  = CURVE_SUPPLY - p.tokenReserve(); // tokens bought during curve phase

        if (tokensSold == 0) {
            // Edge case: nothing sold — all USDC to LP, none to Aster
            return (raised, 0);
        }

        // Average real price paid per token (excludes virtual seed inflation)
        uint256 realAvgPrice = raised * 1e18 / tokensSold;

        // USDC needed to match 250M LP tokens at real average price
        lpUsdcReserve = LP_SUPPLY * realAvgPrice / 1e18;

        // Clamp: LP can't get more than what was raised
        if (lpUsdcReserve > raised) lpUsdcReserve = raised;

        asterUsdc = raised - lpUsdcReserve;
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Internal math
    // ─────────────────────────────────────────────────────────────────────────

    /// @dev Constant-product buy:
    ///      k = tokenReserve * usdcReserve
    ///      newUsdcReserve = usdcReserve + netUsdcIn
    ///      newTokenReserve = k / newUsdcReserve
    ///      tokensOut = tokenReserve - newTokenReserve
    function _computeBuy(address pair, uint256 netUsdcIn)
        internal view
        returns (uint256 tokensOut, uint256 newUsdcRealRaised, uint256 newTokenReserve)
    {
        Pair p = Pair(pair);
        uint256 tokenReserve = p.tokenReserve();
        uint256 usdcReserve  = p.virtualUsdcReserve() + p.usdcRealRaised();

        require(tokenReserve > 0, "Router: empty curve");

        uint256 k = tokenReserve * usdcReserve;
        uint256 newUsdcReserve = usdcReserve + netUsdcIn;

        newTokenReserve   = k / newUsdcReserve;
        tokensOut         = tokenReserve - newTokenReserve;
        newUsdcRealRaised = p.usdcRealRaised() + netUsdcIn;
    }

    /// @dev Constant-product sell:
    ///      k = tokenReserve * usdcReserve
    ///      newTokenReserve = tokenReserve + tokensIn
    ///      newUsdcReserve = k / newTokenReserve
    ///      usdcOut = usdcReserve - newUsdcReserve
    ///
    ///      Note: usdcOut can only come from usdcRealRaised (not virtual seed).
    ///      If usdcOut > usdcRealRaised, cap at usdcRealRaised.
    function _computeSell(address pair, uint256 tokensIn)
        internal view
        returns (uint256 usdcOut, uint256 newUsdcRealRaised, uint256 newTokenReserve)
    {
        Pair p = Pair(pair);
        uint256 tokenReserve = p.tokenReserve();
        uint256 usdcReserve  = p.virtualUsdcReserve() + p.usdcRealRaised();
        uint256 realRaised   = p.usdcRealRaised();

        require(tokenReserve > 0, "Router: empty curve");

        uint256 k = tokenReserve * usdcReserve;
        newTokenReserve     = tokenReserve + tokensIn;
        uint256 newUsdcReserve = k / newTokenReserve;
        usdcOut             = usdcReserve - newUsdcReserve;

        // Cap: seller can only receive real USDC, not the virtual seed
        if (usdcOut > realRaised) usdcOut = realRaised;
        newUsdcRealRaised = realRaised - usdcOut;
    }
}
