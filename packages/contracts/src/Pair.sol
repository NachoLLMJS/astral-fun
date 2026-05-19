// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// ─────────────────────────────────────────────────────────────────────────────
// Pair.sol
//
// Per-token state storage for Astral.fun. One Pair is deployed per meme token
// via EIP-1167 minimal proxy from Factory.sol.
//
// ── Isolation guarantee ──────────────────────────────────────────────────────
//   Each Pair is an island. Position data, USDC reserves, and lifecycle state
//   are NEVER aggregated across tokens. This prevents cross-token bleeding
//   (the M-02 bug in alt.fun).
//
// ── Who can write ────────────────────────────────────────────────────────────
//   Only Bonding.sol (BONDING_ROLE). No external contract can write directly.
//   Router.sol reads Pair state but never writes.
//
// ── State machine ────────────────────────────────────────────────────────────
//   CURVE → GRADUATING → GRADUATED
//   See Bonding.sol for transition logic.
// ─────────────────────────────────────────────────────────────────────────────

import {Initializable} from "@openzeppelin/contracts/proxy/utils/Initializable.sol";
import {Token} from "./Token.sol";

contract Pair is Initializable {
    // ─── Types ───────────────────────────────────────────────────────────────

    enum State { CURVE, GRADUATING, GRADUATED }

    enum Direction { LONG, SHORT }

    // ─── Immutable config (set at launch, never changes) ─────────────────────

    address public token;          // meme token address
    address public creator;        // wallet that launched this token
    address public underlyingAsset;// ApolloX pairBase (BNB, NVDA, etc.)
    Direction public direction;    // LONG or SHORT
    uint8   public leverageTenths; // 10 = 1x, 15 = 1.5x

    // ─── Curve state (written by Bonding on every buy/sell) ──────────────────

    /// @dev Virtual USDC reserve — shapes the bonding curve price.
    ///      Set at launch from the oracle price and never changed.
    ///      virtualUsdcReserve * tokenReserve = k (constant product)
    uint256 public virtualUsdcReserve;

    /// @dev Actual tokens remaining in the curve (starts at CURVE_SUPPLY = 750M).
    uint256 public tokenReserve;

    /// @dev Real USDC raised from buyers (does NOT include virtual seed).
    ///      Used to compute graduation progress and LP seed amount.
    uint256 public usdcRealRaised;

    // ─── Graduation state ────────────────────────────────────────────────────

    /// @dev Amount of USDC reserved for PancakeSwap LP seeding.
    ///      Held in Bonding.sol — never sent to AsterAdapter.
    ///      Set during _enterGraduating(), immutable after that.
    uint256 public lpUsdcReserve;

    /// @dev Tokens reserved for LP (always 250_000_000e18 = LP_SUPPLY).
    uint256 public lpTokenReserve;

    /// @dev Amount of unsold curve tokens burned at graduation.
    uint256 public unsoldBurned;

    /// @dev ApolloX tradeHash for the perp position backing this token.
    ///      Set by AsterAdapter.confirmTrade() after oracle confirmation.
    bytes32 public perpTradeHash;

    // ─── Lifecycle ───────────────────────────────────────────────────────────

    State public state;

    // ─── Access control ──────────────────────────────────────────────────────

    address public bonding; // only address allowed to write

    // ─── Events ──────────────────────────────────────────────────────────────

    event StateChanged(State from, State to);
    event ReservesUpdated(uint256 tokenReserve, uint256 usdcRealRaised);

    // ─── Errors ──────────────────────────────────────────────────────────────

    error NotBonding();
    error ZeroAddress();
    error AlreadyInitialized();

    // ─── Modifier ────────────────────────────────────────────────────────────

    modifier onlyBonding() {
        if (msg.sender != bonding) revert NotBonding();
        _;
    }

    // ─── Constructor ─────────────────────────────────────────────────────────

    constructor() {
        _disableInitializers();
    }

    // ─── Initializer ─────────────────────────────────────────────────────────

    /// @notice Initialize a new Pair clone at token launch.
    /// @param _token             Meme token address.
    /// @param _creator           Creator wallet.
    /// @param _underlyingAsset   ApolloX pairBase address.
    /// @param _direction         LONG or SHORT.
    /// @param _leverageTenths    10 = 1x, 15 = 1.5x.
    /// @param _virtualUsdcReserve Virtual USDC seed (shapes opening price).
    /// @param _bonding           Bonding.sol address (only writer).
    function initialize(
        address   _token,
        address   _creator,
        address   _underlyingAsset,
        Direction _direction,
        uint8     _leverageTenths,
        uint256   _virtualUsdcReserve,
        address   _bonding
    ) external initializer {
        if (_token == address(0) || _creator == address(0) ||
            _underlyingAsset == address(0) || _bonding == address(0)) {
            revert ZeroAddress();
        }

        token             = _token;
        creator           = _creator;
        underlyingAsset   = _underlyingAsset;
        direction         = _direction;
        leverageTenths    = _leverageTenths;
        virtualUsdcReserve = _virtualUsdcReserve;
        bonding           = _bonding;

        // Curve starts with the full 750M token reserve
        tokenReserve = 750_000_000e18;
        state        = State.CURVE;

        // Give Bonding infinite allowance to move curve tokens on behalf of this Pair.
        // Bonding uses transferFrom(pair, buyer, tokensOut) on every buy and
        // transferFrom(pair, bonding, tokenReserve) at graduation burn.
        // Note: called before Token.initialize (safe — approve() needs no balance).
        Token(_token).approve(_bonding, type(uint256).max);
    }

    // ─── Write functions (onlyBonding) ───────────────────────────────────────

    /// @notice Update reserves after a buy or sell on the curve.
    function updateReserves(uint256 _tokenReserve, uint256 _usdcRealRaised) external onlyBonding {
        tokenReserve  = _tokenReserve;
        usdcRealRaised = _usdcRealRaised;
        emit ReservesUpdated(_tokenReserve, _usdcRealRaised);
    }

    /// @notice Transition to GRADUATING state and snapshot graduation data.
    function enterGraduating(uint256 _lpUsdcReserve, uint256 _lpTokenReserve) external onlyBonding {
        require(state == State.CURVE, "Pair: wrong state");
        lpUsdcReserve  = _lpUsdcReserve;
        lpTokenReserve = _lpTokenReserve;
        state          = State.GRADUATING;
        emit StateChanged(State.CURVE, State.GRADUATING);
    }

    /// @notice Finalize graduation: record burn amount, perp hash, move to GRADUATED.
    function finalizeGraduation(uint256 _unsoldBurned, bytes32 _perpTradeHash) external onlyBonding {
        require(state == State.GRADUATING, "Pair: wrong state");
        unsoldBurned  = _unsoldBurned;
        perpTradeHash = _perpTradeHash;
        state         = State.GRADUATED;
        emit StateChanged(State.GRADUATING, State.GRADUATED);
    }

    /// @notice Update the perp trade hash (called by AsterAdapter.confirmTrade).
    function setPerpTradeHash(bytes32 _hash) external onlyBonding {
        perpTradeHash = _hash;
    }

    // ─── View helpers ────────────────────────────────────────────────────────

    /// @notice The current bonding curve price in USDC per token (1e18 precision).
    ///         price = (virtualUsdcReserve + usdcRealRaised) / tokenReserve
    function currentPrice() external view returns (uint256) {
        if (tokenReserve == 0) return 0;
        return (virtualUsdcReserve + usdcRealRaised) * 1e18 / tokenReserve;
    }

    /// @notice Progress toward graduation threshold (in USDC, 18 decimals).
    function graduationProgress() external view returns (uint256 raised, uint256 threshold) {
        raised    = usdcRealRaised;
        threshold = 12_000e18; // $12,000 USDC — matches GRADUATION_THRESHOLD in Bonding
    }
}
