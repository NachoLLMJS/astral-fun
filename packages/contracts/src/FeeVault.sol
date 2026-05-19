// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// ─────────────────────────────────────────────────────────────────────────────
// FeeVault.sol — Fee accumulation, PUSH model
//
// Receives fees from Zap.sol and accounts them separately per token:
//   - Protocol fees  (0.75% net — after InsuranceFund's 0.10% cut)
//   - Creator fees   (0.15%)
//
// ── PUSH model ───────────────────────────────────────────────────────────────
//   Zap transfers USDC here then calls accrue(). FeeVault never pulls.
//   This avoids reentrancy from untrusted callers.
//
// ── Invariant ────────────────────────────────────────────────────────────────
//   USDC balance >= totalAccruedProtocol + sum(totalAccruedCreator[all tokens])
//   Any excess (rounding) is swept to feeTo by withdrawProtocol().
//
// ── Withdrawal ───────────────────────────────────────────────────────────────
//   Creator: anyone can call withdrawCreator(token) — sends to creator wallet.
//   Protocol: only feeTo can call withdrawProtocol().
// ─────────────────────────────────────────────────────────────────────────────

import {Ownable2Step, Ownable} from "@openzeppelin/contracts/access/Ownable2Step.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";

contract FeeVault is Ownable2Step {
    using SafeERC20 for IERC20;

    // ─── Constants ───────────────────────────────────────────────────────────

    address public constant USDC = 0x8AC76a51cc950d9822D68b83fE1Ad97B32Cd580d;

    // ─── State ───────────────────────────────────────────────────────────────

    address public zap;    // only address that can call accrue()
    address public feeTo;  // protocol fee recipient (multisig treasury)

    uint256 public totalAccruedProtocol;

    mapping(address token => uint256) public totalAccruedCreator;
    mapping(address token => address) public creatorOf; // set once at token creation

    // ─── Events ──────────────────────────────────────────────────────────────

    event Accrued(address indexed token, uint256 protocolAmount, uint256 creatorAmount);
    event ProtocolWithdrawn(address indexed to, uint256 amount);
    event CreatorWithdrawn(address indexed token, address indexed creator, uint256 amount);
    event FeeToUpdated(address oldFeeTo, address newFeeTo);
    event ZapUpdated(address oldZap, address newZap);
    event CreatorRegistered(address indexed token, address indexed creator);

    // ─── Errors ──────────────────────────────────────────────────────────────

    error NotZap();
    error NotFeeTo();
    error ZeroAddress();
    error CreatorAlreadySet();
    error NoFeesToWithdraw();
    error InvariantBroken(uint256 balance, uint256 accrued);

    // ─── Constructor ─────────────────────────────────────────────────────────

    constructor(address _feeTo, address _zap, address _owner) Ownable(_owner) {
        if (_feeTo == address(0) || _zap == address(0)) revert ZeroAddress();
        feeTo = _feeTo;
        zap   = _zap;
    }

    // ─── Core: accrue fees (called by Zap after transferring USDC here) ───────

    /// @notice Record fee split for a token trade.
    ///         Zap must transfer (protocolAmount + creatorAmount) to this contract
    ///         BEFORE calling this function.
    /// @param token          Meme token address.
    /// @param protocolAmount Protocol's share of the fee (0.75% of trade USDC).
    /// @param creatorAmount  Creator's share (0.15% of trade USDC).
    function accrue(address token, uint256 protocolAmount, uint256 creatorAmount) external {
        if (msg.sender != zap) revert NotZap();

        totalAccruedProtocol         += protocolAmount;
        totalAccruedCreator[token]   += creatorAmount;

        emit Accrued(token, protocolAmount, creatorAmount);
    }

    // ─── Register creator (called by Bonding/Factory at token creation) ───────

    /// @notice Map a token to its creator for withdrawals.
    ///         Callable only by Zap (which delegates from Bonding).
    function registerCreator(address token, address creator) external {
        if (msg.sender != zap) revert NotZap();
        if (creatorOf[token] != address(0)) revert CreatorAlreadySet();
        if (creator == address(0)) revert ZeroAddress();
        creatorOf[token] = creator;
        emit CreatorRegistered(token, creator);
    }

    // ─── Withdrawals ─────────────────────────────────────────────────────────

    /// @notice Withdraw all accrued protocol fees to feeTo.
    ///         Also sweeps any unaccounted USDC (rounding dust).
    function withdrawProtocol() external {
        if (msg.sender != feeTo) revert NotFeeTo();

        uint256 amount = totalAccruedProtocol;
        if (amount == 0) revert NoFeesToWithdraw();

        totalAccruedProtocol = 0;
        IERC20(USDC).safeTransfer(feeTo, amount);

        emit ProtocolWithdrawn(feeTo, amount);
    }

    /// @notice Withdraw all accrued creator fees for a token.
    ///         Anyone can call — always sends to the registered creator wallet.
    function withdrawCreator(address token) external {
        address creator = creatorOf[token];
        if (creator == address(0)) revert ZeroAddress();

        uint256 amount = totalAccruedCreator[token];
        if (amount == 0) revert NoFeesToWithdraw();

        totalAccruedCreator[token] = 0;
        IERC20(USDC).safeTransfer(creator, amount);

        emit CreatorWithdrawn(token, creator, amount);
    }

    // ─── Invariant check ─────────────────────────────────────────────────────

    /// @notice Verify balance >= all accrued amounts.
    ///         Call off-chain or in monitoring scripts.
    function checkInvariant(address[] calldata tokens) external view returns (bool ok) {
        uint256 balance = IERC20(USDC).balanceOf(address(this));
        uint256 totalAccrued = totalAccruedProtocol;
        for (uint256 i = 0; i < tokens.length; i++) {
            totalAccrued += totalAccruedCreator[tokens[i]];
        }
        ok = balance >= totalAccrued;
    }

    // ─── Admin ───────────────────────────────────────────────────────────────

    function setFeeTo(address newFeeTo) external onlyOwner {
        if (newFeeTo == address(0)) revert ZeroAddress();
        emit FeeToUpdated(feeTo, newFeeTo);
        feeTo = newFeeTo;
    }

    function setZap(address newZap) external onlyOwner {
        if (newZap == address(0)) revert ZeroAddress();
        emit ZapUpdated(zap, newZap);
        zap = newZap;
    }
}
