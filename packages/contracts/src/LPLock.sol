// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// ─────────────────────────────────────────────────────────────────────────────
// LPLock.sol — Permanent LP lock
//
// Receives PancakeSwap V2 LP tokens (ERC-20) at graduation and locks them
// permanently. There is NO withdraw function in v1.
//
// ── Why permanent? ───────────────────────────────────────────────────────────
//   Locked LP prevents rug pulls. The protocol backing (Aster perp position)
//   provides value even after graduation, so there is no need to unlock LP.
//
// ── Invariant ────────────────────────────────────────────────────────────────
//   locks[token].amount == actual LP token balance at this address.
//   Monitored off-chain — alerts if they diverge.
// ─────────────────────────────────────────────────────────────────────────────

import {Ownable2Step, Ownable} from "@openzeppelin/contracts/access/Ownable2Step.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";

contract LPLock is Ownable2Step {
    using SafeERC20 for IERC20;

    // ─── Types ───────────────────────────────────────────────────────────────

    struct LockRecord {
        address lpToken;   // PancakeSwap V2 pair address (ERC-20 LP token)
        uint256 amount;    // LP tokens locked (immutable after recordLock)
        uint256 lockedAt;  // block.timestamp of lock
    }

    // ─── State ───────────────────────────────────────────────────────────────

    address public bonding; // only address that can call recordLock

    /// @dev meme token address → lock record
    mapping(address => LockRecord) public locks;

    // ─── Events ──────────────────────────────────────────────────────────────

    event LPLocked(address indexed token, address indexed lpToken, uint256 amount);

    // ─── Errors ──────────────────────────────────────────────────────────────

    error NotBonding();
    error ZeroAddress();
    error AlreadyLocked();
    error ZeroAmount();

    // ─── Constructor ─────────────────────────────────────────────────────────

    constructor(address _bonding, address _owner) Ownable(_owner) {
        if (_bonding == address(0)) revert ZeroAddress();
        bonding = _bonding;
    }

    // ─── Core ────────────────────────────────────────────────────────────────

    /// @notice Record and accept LP tokens for permanent lock.
    ///         Bonding must transfer LP tokens here BEFORE calling this function.
    ///
    /// @param token    Meme token address (key for the lock record).
    /// @param lpToken  PancakeSwap V2 pair contract (the LP token ERC-20).
    /// @param amount   Amount of LP tokens to lock.
    function recordLock(address token, address lpToken, uint256 amount) external {
        if (msg.sender != bonding) revert NotBonding();
        if (token == address(0) || lpToken == address(0)) revert ZeroAddress();
        if (amount == 0) revert ZeroAmount();
        if (locks[token].lockedAt != 0) revert AlreadyLocked();

        locks[token] = LockRecord({
            lpToken:  lpToken,
            amount:   amount,
            lockedAt: block.timestamp
        });

        emit LPLocked(token, lpToken, amount);
    }

    // ─── View ────────────────────────────────────────────────────────────────

    /// @notice Verify the invariant: recorded amount == actual balance.
    function verifyLock(address token) external view returns (bool ok) {
        LockRecord storage rec = locks[token];
        if (rec.lockedAt == 0) return false;
        ok = IERC20(rec.lpToken).balanceOf(address(this)) >= rec.amount;
    }

    // ─── Admin ───────────────────────────────────────────────────────────────

    function setBonding(address newBonding) external onlyOwner {
        if (newBonding == address(0)) revert ZeroAddress();
        bonding = newBonding;
    }
}
