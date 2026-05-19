// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// ─────────────────────────────────────────────────────────────────────────────
// ApolloX / Aster Finance — Real on-chain interfaces
// Contract: 0x1b6f2d3844c6ae7d56ceb3c3643b9060ba28feb0 (BSC Mainnet)
// Label:    "Aster: Trading" on BSCScan
// Pattern:  Diamond Proxy (EIP-2535) — ApolloX underlying
// Source:   github.com/apollox-finance/apollox-perp-contracts
// ─────────────────────────────────────────────────────────────────────────────

// ─── Structs ─────────────────────────────────────────────────────────────────

/// @dev Input for opening a market order on ApolloX.
///      Sourced from ITradingPortal.sol in apollox-perp-contracts.
///
///      qty precision: ApolloX uses a 1e10 unit system for position size.
///        1 BNB  == 1e10   in this field
///        1 BTC  == 1e10   in this field
///        1 NVDA == 1e10   in this field
///      Formula: qty = collateral_usdc_1e18 * leverageTenths / 10 / priceE8
///        e.g. $1000 USDC, 1.5x, BNB @$600:
///          qty = 1000e18 * 15 / 10 / 600e8 = 2.5e10  (= 2.5 BNB)
///
///      price: 0 means market order (oracle sets execution price).
///      broker: 0 means direct (no broker fee split).
struct OpenDataInput {
    address pairBase;    // underlying asset address on ApolloX (BNB, NVDA, etc.)
    bool    isLong;
    address tokenIn;     // collateral token — USDC on BSC
    uint256 amountIn;    // collateral amount (USDC, 18 decimals on BSC)
    uint256 qty;         // position size in ApolloX's 1e10 unit
    uint256 price;       // 0 = market order; limit price in 1e8 otherwise
    uint256 stopLoss;    // stop-loss price in 1e8; 0 = none
    uint256 takeProfit;  // take-profit price in 1e8; 0 = none
    uint256 broker;      // broker ID for fee routing; 0 = direct
}

/// @dev Active position returned by ITradingReader.getPositionByHashV2.
///      All monetary values use 18-decimal USDC unless noted.
struct ApolloXPosition {
    bytes32 positionHash;
    string  pair;           // human-readable pair name e.g. "BNB/USDC"
    address pairBase;       // underlying asset address
    address marginToken;    // collateral token (USDC)
    bool    isLong;
    uint96  margin;         // current collateral in USDC (18 dec)
    uint80  qty;            // position size in ApolloX's 1e10 unit
    uint64  entryPrice;     // average entry price in 1e8
    uint64  stopLoss;       // stop-loss price in 1e8; 0 = none
    uint64  takeProfit;     // take-profit price in 1e8; 0 = none
    uint96  openFee;        // fee paid at open (18 dec)
    uint96  executionFee;   // oracle execution fee (18 dec)
    int256  fundingFee;     // accrued funding fee — can be negative (18 dec)
    uint40  timestamp;      // unix timestamp of position open
    uint96  holdingFee;     // accrued holding fee (18 dec)
}

/// @dev Pending (not yet oracle-confirmed) trade from ITradingReader.getPendingTrade.
struct ApolloXPendingTrade {
    address user;
    uint24  broker;
    bool    isLong;
    uint64  price;       // requested price in 1e8 (0 for market)
    address pairBase;
    uint96  amountIn;    // collateral in USDC (18 dec)
    address tokenIn;
    uint80  qty;         // position size in 1e10
    uint64  stopLoss;
    uint64  takeProfit;
    uint40  blockNumber; // block when the pending trade was submitted
}

// ─── Interfaces ──────────────────────────────────────────────────────────────

/// @dev Trading operations — ITradingPortal facet.
interface IApolloXTradingPortal {
    /// @notice Submit a market order. Trade is PENDING until the oracle keeper
    ///         calls marketTradeCallback. Emits MarketPendingTrade with the tradeHash.
    function openMarketTrade(OpenDataInput memory openData) external;

    /// @notice Close an active position entirely.
    function closeTrade(bytes32 tradeHash) external;

    /// @notice Add collateral to an existing position.
    /// @param amount Must fit in uint96 (max ~7.9e10 USDC — more than sufficient).
    function addMargin(bytes32 tradeHash, uint96 amount) external;

    /// @notice Update both take-profit and stop-loss in a single call.
    ///         stopLoss == 0 removes the stop-loss.
    function updateTradeTpAndSl(bytes32 tradeHash, uint64 takeProfit, uint64 stopLoss) external;

    // ─── Events ──────────────────────────────────────────────────────────────

    /// @dev Emitted immediately when openMarketTrade is called.
    ///      tradeHash can be captured off-chain and passed to AsterAdapter.confirmTrade().
    event MarketPendingTrade(
        address indexed user,
        bytes32 indexed tradeHash,
        OpenDataInput trade
    );

    /// @dev Emitted by the keeper when the oracle callback confirms the position.
    event OpenMarketTrade(
        address indexed user,
        bytes32 indexed tradeHash,
        ApolloXPosition trade
    );

    event UpdateMargin(
        address indexed user,
        bytes32 indexed tradeHash,
        uint256 beforeMargin,
        uint256 margin
    );
}

/// @dev Read-only position queries — ITradingReader facet.
interface IApolloXTradingReader {
    /// @notice Get a pending (unconfirmed) trade by its hash.
    ///         Returns empty struct if the hash doesn't exist or is already confirmed.
    function getPendingTrade(bytes32 tradeHash)
        external view returns (ApolloXPendingTrade memory);

    /// @notice Get an active position by its hash.
    ///         Returns empty struct (positionHash == bytes32(0)) if not found.
    function getPositionByHashV2(bytes32 tradeHash)
        external view returns (ApolloXPosition memory);

    /// @notice Get all active positions for a user on a specific pair.
    function getPositionsV2(address user, address pairBase)
        external view returns (ApolloXPosition[] memory);
}
