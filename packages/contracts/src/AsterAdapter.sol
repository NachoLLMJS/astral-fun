// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// ─────────────────────────────────────────────────────────────────────────────
// AsterAdapter.sol
//
// Bridges Astral.fun's internal position interface to ApolloX/Aster Finance's
// real Diamond Proxy contract on BSC Mainnet.
//
// ── Key design decisions ─────────────────────────────────────────────────────
//
// 1. POSITION IDENTIFIER
//    ApolloX uses bytes32 tradeHash (not uint256 positionId).
//    Each meme token maps to exactly one tradeHash.
//
// 2. ASYNC ORACLE MODEL
//    openMarketTrade() creates a PENDING trade. An ApolloX keeper calls
//    marketTradeCallback() to finalize it. The tradeHash is emitted in the
//    MarketPendingTrade event. Our keeper reads that event and calls
//    confirmTrade(token, tradeHash) to move the token to ACTIVE state.
//
// 3. NO withdrawPartialCollateral ON APOLLOX
//    ApolloX has addMargin() but no partial withdrawal. The LP USDC reserve
//    is handled upstream in Bonding.sol — a portion of usdcFromCurve is held
//    back at graduation and never sent here. This avoids the need for partial
//    withdrawal entirely.
//
// 4. POSITION OPENS AT GRADUATION (not at curve launch)
//    During the bonding curve phase, USDC is held in Bonding.sol.
//    At graduation Bonding calls openPosition() with:
//      usdcForAster = usdcFromCurve - lpUsdcReserve
//    The LP reserve stays in Bonding to seed PancakeSwap V2.
//
// 5. UPGRADEABLE ASTER ADDRESS
//    When Aster migrates to Aster Chain, Owner (3/5 multisig) updates
//    asterTrading via setAsterTrading(). All position mappings stay intact.
//
// 6. MARGIN RATIO FORMULA
//    marginRatio [bps] = margin_1e18 * 10000 * 1e18 / (qty_1e10 * entryPrice_1e8)
//    At 1.5x: initial ratio ≈ 6667 bps (66.67%)
//    Liquidation zone: ~3333 bps (33.33%) — requires ~66% price drop
//
// ─────────────────────────────────────────────────────────────────────────────

import {Ownable2Step, Ownable} from "@openzeppelin/contracts/access/Ownable2Step.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {IApolloXTradingPortal, IApolloXTradingReader, OpenDataInput, ApolloXPosition} from "./interfaces/IApolloX.sol";

contract AsterAdapter is Ownable2Step, ReentrancyGuard {
    using SafeERC20 for IERC20;

    // ─── Constants ───────────────────────────────────────────────────────────

    /// @dev USDC on BSC Mainnet (18 decimals — different from Ethereum USDC's 6).
    address public constant USDC = 0x8AC76a51cc950d9822D68b83fE1Ad97B32Cd580d;

    /// @dev ApolloX Diamond Proxy on BSC ("Aster: Trading" on BSCScan).
    ///      Mutable so Owner can update if Aster migrates to Aster Chain.
    address public asterTrading;

    /// @dev Only Bonding.sol can open/close positions.
    address public bonding;

    // ─── Types ───────────────────────────────────────────────────────────────

    enum PositionState {
        NONE,       // no position exists for this token
        PENDING,    // openMarketTrade submitted, waiting for oracle confirmation
        ACTIVE,     // tradeHash confirmed, position live on ApolloX
        CLOSED      // position closed (emergency path only in normal operation)
    }

    struct TokenPosition {
        bytes32       tradeHash;    // ApolloX trade identifier (set after confirmTrade)
        address       pairBase;     // underlying asset address on ApolloX
        bool          isLong;
        uint8         leverageTenths; // 10 = 1x, 15 = 1.5x
        PositionState state;
    }

    /// @dev meme token address => position data
    mapping(address => TokenPosition) public positions;

    // ─── Events ──────────────────────────────────────────────────────────────

    event PositionPending(address indexed token, address indexed pairBase, bool isLong, uint256 usdcAmount);
    event PositionConfirmed(address indexed token, bytes32 tradeHash);
    event PositionClosed(address indexed token, bytes32 tradeHash, uint256 usdcReceived);
    event CollateralAdded(address indexed token, bytes32 tradeHash, uint256 amount);
    event AsterTradingUpdated(address oldAddress, address newAddress);
    event BondingUpdated(address oldAddress, address newAddress);

    // ─── Errors ──────────────────────────────────────────────────────────────

    error NotBonding();
    error NotBondingOrOwner();
    error InvalidState(PositionState current, PositionState required);
    error ZeroAddress();
    error InvalidLeverage(uint8 given);
    error AmountExceedsUint96(uint256 amount);
    error TradeHashMismatch(address pairBase, bool isLong);
    error PositionNotFoundOnApolloX(bytes32 tradeHash);

    // ─── Modifiers ───────────────────────────────────────────────────────────

    modifier onlyBonding() {
        if (msg.sender != bonding) revert NotBonding();
        _;
    }

    modifier onlyBondingOrOwner() {
        if (msg.sender != bonding && msg.sender != owner()) revert NotBondingOrOwner();
        _;
    }

    // ─── Constructor ─────────────────────────────────────────────────────────

    constructor(address _asterTrading, address _bonding, address _owner) Ownable(_owner) {
        if (_asterTrading == address(0) || _bonding == address(0) || _owner == address(0)) {
            revert ZeroAddress();
        }
        asterTrading = _asterTrading;
        bonding = _bonding;
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Core interface — called by Bonding.sol
    // ─────────────────────────────────────────────────────────────────────────

    /// @notice Open a perpetual position on ApolloX for a given meme token.
    ///
    /// @dev Called by Bonding.sol during finalizeGraduation() with:
    ///        usdcAmount = usdcFromCurve - lpUsdcReserve
    ///      Bonding must approve this contract to spend usdcAmount of USDC first.
    ///
    ///      The trade will be PENDING until the ApolloX oracle keeper confirms it.
    ///      After the MarketPendingTrade event is emitted, our keeper must call
    ///      confirmTrade(token, tradeHash) to activate the position.
    ///
    /// @param token           Meme token address (used as the unique position key).
    /// @param usdcAmount      Collateral in USDC (18 decimals). Must fit in uint96.
    /// @param leverageTenths  10 = 1x leverage, 15 = 1.5x leverage.
    /// @param isLong          true = LONG, false = SHORT.
    /// @param pairBase        ApolloX pairBase for the underlying asset.
    /// @param priceE8         Current oracle price in 1e8 (used to compute qty).
    ///                        Bonding already validates this against min/maxMarkPrice.
    function openPosition(
        address token,
        uint256 usdcAmount,
        uint8   leverageTenths,
        bool    isLong,
        address pairBase,
        uint64  priceE8
    ) external onlyBonding nonReentrant {
        // ── Validation ───────────────────────────────────────────────────────
        if (positions[token].state != PositionState.NONE) {
            revert InvalidState(positions[token].state, PositionState.NONE);
        }
        if (leverageTenths != 10 && leverageTenths != 15) revert InvalidLeverage(leverageTenths);
        if (pairBase == address(0)) revert ZeroAddress();
        if (priceE8 == 0) revert ZeroAddress(); // reusing ZeroAddress for zero price
        if (usdcAmount > type(uint96).max) revert AmountExceedsUint96(usdcAmount);

        // ── Pull USDC from Bonding ────────────────────────────────────────────
        IERC20(USDC).safeTransferFrom(msg.sender, address(this), usdcAmount);

        // ── Compute qty in ApolloX's 1e10 unit ───────────────────────────────
        //
        //   Derivation (see IApolloX.sol for full explanation):
        //     notional_1e18 = usdcAmount * leverageTenths / 10
        //     qty_1e10      = notional_1e18 / priceE8
        //
        //   Example: $1,000 USDC, 1.5x, BNB @ $600 (priceE8 = 600e8):
        //     notional = 1000e18 * 15 / 10 = 1500e18
        //     qty      = 1500e18 / 600e8   = 2.5e10  (= 2.5 BNB) ✓
        //
        //   NOTE: If ApolloX's minimum qty per pair is not met, this call will
        //   revert inside openMarketTrade. Test this on testnet for each pairBase.
        uint256 qty = (usdcAmount * leverageTenths) / 10 / priceE8;

        // ── Approve ApolloX and open ──────────────────────────────────────────
        IERC20(USDC).forceApprove(asterTrading, usdcAmount);

        IApolloXTradingPortal(asterTrading).openMarketTrade(
            OpenDataInput({
                pairBase:   pairBase,
                isLong:     isLong,
                tokenIn:    USDC,
                amountIn:   usdcAmount,
                qty:        qty,
                price:      0,    // market order — oracle sets execution price
                stopLoss:   0,    // no auto stop-loss; keeper + InsuranceFund handles this
                takeProfit: 0,    // no auto take-profit; position stays open indefinitely
                broker:     0     // direct — no broker fee split
            })
        );

        // Clear any leftover approval (safety)
        IERC20(USDC).forceApprove(asterTrading, 0);

        // ── Store pending state ───────────────────────────────────────────────
        positions[token] = TokenPosition({
            tradeHash:      bytes32(0), // filled by confirmTrade() after oracle confirmation
            pairBase:       pairBase,
            isLong:         isLong,
            leverageTenths: leverageTenths,
            state:          PositionState.PENDING
        });

        emit PositionPending(token, pairBase, isLong, usdcAmount);
    }

    /// @notice Confirm the trade hash after ApolloX's oracle keeper fires.
    ///
    /// @dev Keeper workflow:
    ///   1. Listen for IApolloXTradingPortal.MarketPendingTrade(user=address(this), tradeHash, ...)
    ///   2. Wait for IApolloXTradingPortal.OpenMarketTrade confirming the trade.
    ///   3. Call this function with the confirmed tradeHash.
    ///
    ///   Verifies the tradeHash belongs to the expected pairBase + direction
    ///   by reading the live position from ApolloX before storing it.
    ///
    /// @param token     The meme token address associated with this position.
    /// @param tradeHash The bytes32 hash from the MarketPendingTrade event.
    function confirmTrade(address token, bytes32 tradeHash) external onlyBondingOrOwner {
        TokenPosition storage pos = positions[token];
        if (pos.state != PositionState.PENDING) {
            revert InvalidState(pos.state, PositionState.PENDING);
        }

        // Verify the position actually exists on ApolloX and matches what we opened
        ApolloXPosition memory apolloPos = IApolloXTradingReader(asterTrading)
            .getPositionByHashV2(tradeHash);

        if (apolloPos.positionHash == bytes32(0)) {
            revert PositionNotFoundOnApolloX(tradeHash);
        }
        if (apolloPos.pairBase != pos.pairBase || apolloPos.isLong != pos.isLong) {
            revert TradeHashMismatch(apolloPos.pairBase, apolloPos.isLong);
        }

        pos.tradeHash = tradeHash;
        pos.state     = PositionState.ACTIVE;

        emit PositionConfirmed(token, tradeHash);
    }

    /// @notice Close the ApolloX position for a token entirely.
    ///
    /// @dev In the PATCHED design this is an EMERGENCY-ONLY path.
    ///      Normal operation keeps the position open indefinitely post-graduation.
    ///      Governance (multisig + timelock) must authorize this via bilateral pause
    ///      before calling. Any returned USDC is forwarded to Bonding.
    ///
    /// @return usdcReceived Amount of USDC returned by ApolloX after closing.
    function closePosition(address token)
        external
        onlyBonding
        nonReentrant
        returns (uint256 usdcReceived)
    {
        TokenPosition storage pos = positions[token];
        if (pos.state != PositionState.ACTIVE) {
            revert InvalidState(pos.state, PositionState.ACTIVE);
        }

        uint256 balanceBefore = IERC20(USDC).balanceOf(address(this));

        IApolloXTradingPortal(asterTrading).closeTrade(pos.tradeHash);

        usdcReceived = IERC20(USDC).balanceOf(address(this)) - balanceBefore;

        pos.state = PositionState.CLOSED;

        if (usdcReceived > 0) {
            IERC20(USDC).safeTransfer(bonding, usdcReceived);
        }

        emit PositionClosed(token, pos.tradeHash, usdcReceived);
    }

    /// @notice Add collateral to a position to avoid liquidation.
    ///
    /// @dev Called by the InsuranceFund keeper when marginRatio drops below
    ///      the configured threshold. Caller must approve this contract first.
    ///      Accepts calls from Bonding or Owner (keeper uses owner key in v1).
    ///
    /// @param token      Meme token address.
    /// @param usdcAmount Collateral to add in USDC (18 decimals). Must fit in uint96.
    function addCollateral(address token, uint256 usdcAmount)
        external
        onlyBondingOrOwner
        nonReentrant
    {
        TokenPosition storage pos = positions[token];
        if (pos.state != PositionState.ACTIVE) {
            revert InvalidState(pos.state, PositionState.ACTIVE);
        }
        if (usdcAmount > type(uint96).max) revert AmountExceedsUint96(usdcAmount);

        IERC20(USDC).safeTransferFrom(msg.sender, address(this), usdcAmount);
        IERC20(USDC).forceApprove(asterTrading, usdcAmount);

        IApolloXTradingPortal(asterTrading).addMargin(pos.tradeHash, uint96(usdcAmount));

        IERC20(USDC).forceApprove(asterTrading, 0);

        emit CollateralAdded(token, pos.tradeHash, usdcAmount);
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Read functions
    // ─────────────────────────────────────────────────────────────────────────

    /// @notice Returns the current margin ratio in basis points (10000 = 100%).
    ///
    /// @dev Formula derivation:
    ///   From ApolloXPosition:
    ///     margin     = collateral in USDC (uint96, 18 decimals)
    ///     qty        = position size in ApolloX's 1e10 unit (uint80)
    ///     entryPrice = average entry price in 1e8 (uint64)
    ///
    ///   Notional value (in 1e18 precision):
    ///     notional = qty_1e10 * entryPrice_1e8
    ///              = 2.5e10 * 600e8 = 1.5e21  (== $1500 in 1e18 USDC) ✓
    ///
    ///   Margin ratio in bps:
    ///     ratioBps = margin * 10000 * 1e18 / notional
    ///   At 1.5x with $1000 collateral, $1500 notional:
    ///     ratioBps = 1000e18 * 10000 * 1e18 / 1.5e21 = 6667 bps ✓
    ///
    ///   IMPORTANT: Uses entryPrice, not current market price. This gives the
    ///   ratio at entry (stable). For real-time ratio, pass current price to
    ///   a view function or use the keeper to monitor ApolloX's own risk engine.
    ///
    /// @return ratioBps Margin ratio in basis points. 0 if position is not ACTIVE.
    function getMarginRatio(address token) external view returns (uint256 ratioBps) {
        TokenPosition storage pos = positions[token];
        if (pos.state != PositionState.ACTIVE) return 0;

        ApolloXPosition memory p = IApolloXTradingReader(asterTrading)
            .getPositionByHashV2(pos.tradeHash);

        if (p.qty == 0 || p.entryPrice == 0) return 0;

        // notional = qty_1e10 * entryPrice_1e8  (result has 18 implicit decimals)
        uint256 notional = uint256(p.qty) * uint256(p.entryPrice);

        // ratioBps = margin * 10000 / notional
        // margin [USDC 18-dec] and notional [qty_1e10 * price_1e8] share implicit 1e18 scale,
        // so they cancel — no extra factor needed.
        // e.g. $1000 collateral, 1.5x, BNB@$600:
        //   notional = 2.5e10 * 6e10 = 1.5e21
        //   ratioBps = 1000e18 * 10000 / 1.5e21 = 6666 bps ✓
        ratioBps = (uint256(p.margin) * 10_000) / notional;
    }

    /// @notice Returns false if ApolloX trading is unavailable or this contract
    ///         is misconfigured. Uses try/catch to detect a paused/broken protocol.
    ///
    /// @dev Bonding.sol checks this on every buy(). If false, buys revert.
    ///      The check is a lightweight read call — it does not consume significant gas.
    function canOpenPositions() external view returns (bool) {
        if (asterTrading == address(0)) return false;

        // Solidity 0.8 inserts an extcodesize check before external calls that reverts
        // with no data if the target has no code — this is NOT caught by try/catch.
        // Check explicitly to handle misconfigured or migrated addresses.
        if (asterTrading.code.length == 0) return false;

        // A call to getPositionByHashV2 with a zero hash returns an empty struct
        // on a live protocol. If ApolloX is paused or broken, this will revert
        // and the catch block returns false.
        try IApolloXTradingReader(asterTrading).getPositionByHashV2(bytes32(0))
            returns (ApolloXPosition memory)
        {
            return true;
        } catch {
            return false;
        }
    }

    /// @notice Get the ApolloX tradeHash for a meme token.
    function getTradeHash(address token) external view returns (bytes32) {
        return positions[token].tradeHash;
    }

    /// @notice Get the full internal position state for a token.
    function getPositionState(address token) external view returns (TokenPosition memory) {
        return positions[token];
    }

    /// @notice Get the live ApolloX position data directly.
    ///         Returns empty struct if not ACTIVE.
    function getLivePosition(address token) external view returns (ApolloXPosition memory result) {
        TokenPosition storage pos = positions[token];
        if (pos.state != PositionState.ACTIVE) return result; // default zero-value struct
        return IApolloXTradingReader(asterTrading).getPositionByHashV2(pos.tradeHash);
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Owner / governance functions
    // ─────────────────────────────────────────────────────────────────────────

    /// @notice Update the ApolloX/Aster trading contract address.
    ///
    /// @dev Used when Aster migrates to Aster Chain or upgrades their Diamond.
    ///      Protected by Ownable2Step — requires 2-step ownership transfer.
    ///      Owner is the 3/5 multisig (Safe on BSC).
    function setAsterTrading(address newAddress) external onlyOwner {
        if (newAddress == address(0)) revert ZeroAddress();
        emit AsterTradingUpdated(asterTrading, newAddress);
        asterTrading = newAddress;
    }

    /// @notice Update the Bonding contract address.
    function setBonding(address newBonding) external onlyOwner {
        if (newBonding == address(0)) revert ZeroAddress();
        emit BondingUpdated(bonding, newBonding);
        bonding = newBonding;
    }

    /// @notice Emergency USDC rescue.
    ///
    /// @dev This contract should never hold USDC during normal operation — USDC
    ///      flows through atomically (receive from Bonding → forward to ApolloX).
    ///      If USDC gets stuck (e.g. failed openMarketTrade), Owner can rescue it.
    function rescueUSDC(address to, uint256 amount) external onlyOwner {
        if (to == address(0)) revert ZeroAddress();
        IERC20(USDC).safeTransfer(to, amount);
    }
}
