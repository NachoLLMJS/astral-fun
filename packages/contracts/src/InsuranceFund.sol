// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// ─────────────────────────────────────────────────────────────────────────────
// InsuranceFund.sol — Liquidation protection
//
// Accumulates 0.10% of every buy (taken from the protocol's 0.85% share,
// NOT additional from the user). When a token's ApolloX margin ratio drops
// below a threshold, the keeper calls topUpMargin() to add collateral.
//
// ── v1 design ────────────────────────────────────────────────────────────────
//   Manual trigger: keeper monitors margin ratios and calls topUpMargin().
//   Auto top-up is a v2 feature.
//
// ── Invariant ────────────────────────────────────────────────────────────────
//   balance[token] > 0 for all ACTIVE tokens.
//   Alerts fire if any active token's balance reaches 0.
// ─────────────────────────────────────────────────────────────────────────────

import {Ownable2Step, Ownable} from "@openzeppelin/contracts/access/Ownable2Step.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {AsterAdapter} from "./AsterAdapter.sol";

contract InsuranceFund is Ownable2Step {
    using SafeERC20 for IERC20;

    // ─── Constants ───────────────────────────────────────────────────────────

    address public constant USDC = 0x8AC76a51cc950d9822D68b83fE1Ad97B32Cd580d;

    /// @dev Margin ratio below which the keeper should top up (in bps).
    ///      5000 bps = 50%. At 1.5x leverage, entry ratio is 6666 bps.
    ///      Trigger before reaching the liquidation zone (~3333 bps).
    uint256 public constant TOP_UP_THRESHOLD_BPS = 5_000;

    // ─── State ───────────────────────────────────────────────────────────────

    address public zap;           // only address that can call deposit()
    AsterAdapter public adapter;  // for topUpMargin calls + margin ratio reads

    /// @dev Per-token USDC balance accumulated from the 0.10% insurance cut.
    mapping(address token => uint256) public balance;

    // ─── Events ──────────────────────────────────────────────────────────────

    event Deposited(address indexed token, uint256 amount);
    event ToppedUp(address indexed token, uint256 amount, uint256 marginRatioAfter);
    event AdapterUpdated(address oldAdapter, address newAdapter);

    // ─── Errors ──────────────────────────────────────────────────────────────

    error NotZap();
    error ZeroAddress();
    error ZeroAmount();
    error InsufficientFunds(uint256 available, uint256 requested);
    error MarginRatioHealthy(uint256 current, uint256 threshold);

    // ─── Constructor ─────────────────────────────────────────────────────────

    constructor(address _zap, address _adapter, address _owner) Ownable(_owner) {
        if (_zap == address(0) || _adapter == address(0)) revert ZeroAddress();
        zap     = _zap;
        adapter = AsterAdapter(_adapter);
    }

    // ─── Core ────────────────────────────────────────────────────────────────

    /// @notice Deposit insurance USDC for a token.
    ///         Zap must transfer `amount` to this contract BEFORE calling.
    /// @param token  The meme token this USDC backs.
    /// @param amount USDC amount (18 decimals).
    function deposit(address token, uint256 amount) external {
        if (msg.sender != zap) revert NotZap();
        if (amount == 0) revert ZeroAmount();
        balance[token] += amount;
        emit Deposited(token, amount);
    }

    /// @notice Keeper: top up the ApolloX margin for a token.
    ///
    /// @dev Checks that the margin ratio is at or below TOP_UP_THRESHOLD_BPS
    ///      before adding collateral. Uses the full available balance.
    ///      Keeper specifies an explicit `amount` to allow partial top-ups
    ///      (e.g. when funds are low across many tokens).
    ///
    /// @param token  The meme token whose position needs top-up.
    /// @param amount USDC to add as collateral (must be <= balance[token]).
    function topUpMargin(address token, uint256 amount) external onlyOwner {
        if (amount == 0) revert ZeroAmount();

        uint256 avail = balance[token];
        if (amount > avail) revert InsufficientFunds(avail, amount);

        // Allow top-up if ratio is at or below threshold, OR if it's 0
        // (position not yet confirmed — pre-emptive top-up allowed)
        uint256 ratio = adapter.getMarginRatio(token);
        if (ratio > TOP_UP_THRESHOLD_BPS && ratio != 0) {
            revert MarginRatioHealthy(ratio, TOP_UP_THRESHOLD_BPS);
        }

        balance[token] -= amount;

        // Approve adapter, then call addCollateral
        IERC20(USDC).forceApprove(address(adapter), amount);
        adapter.addCollateral(token, amount);
        IERC20(USDC).forceApprove(address(adapter), 0);

        uint256 ratioAfter = adapter.getMarginRatio(token);
        emit ToppedUp(token, amount, ratioAfter);
    }

    // ─── View ────────────────────────────────────────────────────────────────

    /// @notice Returns true if the token's position needs a top-up.
    function needsTopUp(address token) external view returns (bool) {
        uint256 ratio = adapter.getMarginRatio(token);
        return ratio <= TOP_UP_THRESHOLD_BPS && balance[token] > 0;
    }

    // ─── Admin ───────────────────────────────────────────────────────────────

    function setAdapter(address newAdapter) external onlyOwner {
        if (newAdapter == address(0)) revert ZeroAddress();
        emit AdapterUpdated(address(adapter), newAdapter);
        adapter = AsterAdapter(newAdapter);
    }

    function setZap(address newZap) external onlyOwner {
        if (newZap == address(0)) revert ZeroAddress();
        zap = newZap;
    }
}
