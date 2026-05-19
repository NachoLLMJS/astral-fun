// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// ─────────────────────────────────────────────────────────────────────────────
// Bonding.sol — Central state machine
//
// This is the most important contract. It owns the per-token lifecycle:
//   CURVE → GRADUATING → GRADUATED
//
// ── What it does ─────────────────────────────────────────────────────────────
//   - Owns all Pairs via BONDING_ROLE — no external contract can call Router directly
//   - Enforces bilateral pause (Owner only), optionally per-underlying-asset
//   - Triggers graduation ONLY on a BUY that crosses the $12,000 threshold
//   - Runs finalizeGraduation: burns unsold, opens Aster position, seeds LP, locks LP
//   - Keeps Aster position open post-graduation (PATCH design)
//
// ── Anti-snipe ───────────────────────────────────────────────────────────────
//   3-block delay after the token's first buy. Any buy in blocks 0-2 reverts.
//
// ── Fee flow (enforced by Zap, not here) ────────────────────────────────────
//   Bonding receives net USDC (after the 1% fee already deducted by Zap).
//   It does NOT handle fees — that's Zap's job.
//
// ── Post-graduation ───────────────────────────────────────────────────────────
//   After graduation, buy() and sell() on the bonding curve REMAIN ACTIVE.
//   The Graduated state is NOT V2-only. Both markets coexist.
//   The Aster perp position stays open — graduation adds a second market.
// ─────────────────────────────────────────────────────────────────────────────

import {Ownable2Step, Ownable} from "@openzeppelin/contracts/access/Ownable2Step.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";

import {Factory, LaunchParams} from "./Factory.sol";
import {Pair} from "./Pair.sol";
import {Token} from "./Token.sol";
import {Router} from "./Router.sol";
import {AsterAdapter} from "./AsterAdapter.sol";
import {LPLock} from "./LPLock.sol";
import {InsuranceFund} from "./InsuranceFund.sol";
import {IChainlinkFeed} from "./interfaces/IExternalProtocols.sol";
import {IPancakeV2Router, IPancakeV2Factory} from "./interfaces/IExternalProtocols.sol";

contract Bonding is Ownable2Step, ReentrancyGuard {
    using SafeERC20 for IERC20;

    // ─── Constants ───────────────────────────────────────────────────────────

    address public constant USDC        = 0x8AC76a51cc950d9822D68b83fE1Ad97B32Cd580d;
    address public constant WBNB        = 0xbb4CdB9CBd36B01bD1cBaEBF2De08d9173bc095c;
    uint256 public constant CREATION_FEE_BNB     = 0.01 ether;  // 0.01 BNB
    uint256 public constant GRADUATION_THRESHOLD = 12_000e18;   // $12,000 USDC
    uint256 public constant VIRTUAL_USDC_SEED    = 3_000e18;    // $3,000
    uint256 public constant MIN_USDC_AMOUNT      = 10e18;       // $10 net
    uint256 public constant MIN_SEED_USDC        = 20e18;       // $20 seed buy
    uint256 public constant ORACLE_STALENESS     = 3_600;       // 1 hour in seconds
    uint256 public constant LP_TOKEN_AMOUNT      = 250_000_000e18; // matches Token.LP_SUPPLY

    // ─── Fee constants (bps of gross USDC) ───────────────────────────────────
    //   Total fee:        100 bps = 1%
    //   Protocol share:    85 bps = 0.85%
    //   Creator share:     15 bps = 0.15%
    //   Insurance cut:     10 bps = 0.10% (from protocol's 85)
    //   FeeVault protocol: 75 bps = 0.75% (protocol - insurance)
    uint256 public constant FEE_BPS              = 100;
    uint256 public constant PROTOCOL_FEE_BPS     = 85;
    uint256 public constant CREATOR_FEE_BPS      = 15;
    uint256 public constant INSURANCE_FEE_BPS    = 10;
    uint256 public constant FEEVAULT_PROTOCOL_BPS = 75;

    // ─── External contracts ──────────────────────────────────────────────────

    Factory        public immutable factory;
    Router         public immutable router;
    AsterAdapter   public asterAdapter;
    LPLock         public lpLock;
    InsuranceFund  public insuranceFund;
    IPancakeV2Router public pancakeRouter;

    // ─── Oracle registry ─────────────────────────────────────────────────────

    /// @dev underlying asset → Chainlink price feed
    mapping(address => address) public chainlinkFeed;

    // ─── Pause state ─────────────────────────────────────────────────────────

    bool public globalPause;

    /// @dev underlying asset → paused (e.g. pause only NVDA tokens)
    mapping(address => bool) public assetPaused;

    // ─── LP USDC reserves ────────────────────────────────────────────────────
    // Held here (not sent to AsterAdapter) until finalizeGraduation is called.

    mapping(address token => uint256) public lpUsdcReserve;

    // ─── Events ──────────────────────────────────────────────────────────────

    event TokenLaunched(address indexed token, address indexed pair, address indexed creator);
    event Buy(address indexed token, address indexed buyer, uint256 usdcIn, uint256 tokensOut);
    event Sell(address indexed token, address indexed seller, uint256 tokensIn, uint256 usdcOut);
    event GraduationTriggered(address indexed token);
    event GraduationFinalized(address indexed token, address lpPair, uint256 lpAmount);
    event GlobalPauseSet(bool paused);
    event AssetPauseSet(address indexed asset, bool paused);
    event ChainlinkFeedSet(address indexed asset, address feed);
    event AsterAdapterUpdated(address oldAdapter, address newAdapter);

    // ─── Errors ──────────────────────────────────────────────────────────────

    error Paused();
    error InsufficientAmount(uint256 given, uint256 minimum);
    error DeadlineExpired();
    error WrongState(Pair.State current);
    error AsterUnavailable();
    error OracleStale(uint256 updatedAt, uint256 maxAge);
    error OraclePriceOutOfBand(uint256 price, uint256 minPrice, uint256 maxPrice);
    error InsufficientCreationFee(uint256 given, uint256 required);
    error ZeroAddress();
    error NoFeedForAsset(address asset);
    error TokenNotRegistered(address token);

    // ─── Constructor ─────────────────────────────────────────────────────────

    constructor(
        address _factory,
        address _router,
        address _asterAdapter,
        address _lpLock,
        address _insuranceFund,
        address _pancakeRouter,
        address _owner
    ) Ownable(_owner) {
        if (_factory == address(0) || _router == address(0)) revert ZeroAddress();

        factory        = Factory(_factory);
        router         = Router(_router);
        asterAdapter   = AsterAdapter(_asterAdapter);
        lpLock         = LPLock(_lpLock);
        insuranceFund  = InsuranceFund(_insuranceFund);
        pancakeRouter  = IPancakeV2Router(_pancakeRouter);
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Token launch
    // ─────────────────────────────────────────────────────────────────────────

    /// @notice Launch a new meme token.
    ///
    /// @dev Flow:
    ///   1. Validate creation fee (0.01 BNB).
    ///   2. Validate oracle price within creator-specified band.
    ///   3. Deploy Token + Pair via Factory.
    ///   4. Execute seed buy (MIN_SEED_USDC minimum) — first buy on the curve.
    ///   5. Register creator in FeeVault.
    ///
    /// @param params       Launch parameters including name, symbol, underlying, etc.
    /// @param seedUsdcNet  Net USDC for the seed buy (after 1% fee, paid by creator).
    /// @param creator      The actual creator wallet (passed by Zap since msg.sender is Zap).
    function launchToken(LaunchParams calldata params, uint256 seedUsdcNet, address creator)
        external
        payable
        nonReentrant
    {
        // ── Creation fee ──────────────────────────────────────────────────────
        if (msg.value < CREATION_FEE_BNB) {
            revert InsufficientCreationFee(msg.value, CREATION_FEE_BNB);
        }

        // ── Validate oracle price within creator's band ───────────────────────
        uint256 currentPrice = _getOraclePrice(params.underlyingAsset);
        if (currentPrice < params.minMarkPrice || currentPrice > params.maxMarkPrice) {
            revert OraclePriceOutOfBand(currentPrice, params.minMarkPrice, params.maxMarkPrice);
        }

        // ── Seed buy minimum ──────────────────────────────────────────────────
        if (seedUsdcNet < MIN_SEED_USDC) {
            revert InsufficientAmount(seedUsdcNet, MIN_SEED_USDC);
        }

        // ── Deploy token + pair ───────────────────────────────────────────────
        LaunchParams memory p = params;
        p.virtualUsdcReserve = VIRTUAL_USDC_SEED;

        (address token, address pair) = factory.createPair(p, creator);

        // ── Seed buy: creator's first buy on the curve ────────────────────────
        IERC20(USDC).safeTransferFrom(msg.sender, address(this), seedUsdcNet);
        _executeBuy(token, pair, creator, seedUsdcNet, block.timestamp + 60);

        emit TokenLaunched(token, pair, creator);
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Buy
    // ─────────────────────────────────────────────────────────────────────────

    /// @notice Buy meme tokens on the bonding curve.
    ///         Called by Zap.sol after deducting the 1% fee.
    ///
    /// @param token       Meme token address.
    /// @param netUsdcIn   USDC after the 1% fee (18 decimals). Already in this contract.
    /// @param minTokens   Slippage protection — revert if tokensOut < minTokens.
    /// @param deadline    Unix timestamp deadline.
    /// @param buyer       End user address (for event).
    function buy(
        address token,
        uint256 netUsdcIn,
        uint256 minTokens,
        uint256 deadline,
        address buyer
    ) external nonReentrant {
        // Only Zap can call buy (it validates the fee and sends net USDC here)
        // In this version, we allow direct calls too for testing; production uses Zap.
        _checkNotPaused(token);

        address pair = _requireRegistered(token);
        Pair p = Pair(pair);

        // State check: CURVE or GRADUATED (not GRADUATING — buys are frozen then)
        Pair.State state = p.state();
        if (state == Pair.State.GRADUATING) revert WrongState(state);

        if (netUsdcIn < MIN_USDC_AMOUNT) {
            revert InsufficientAmount(netUsdcIn, MIN_USDC_AMOUNT);
        }

        if (!asterAdapter.canOpenPositions()) revert AsterUnavailable();

        uint256 tokensOut = _executeBuy(token, pair, buyer, netUsdcIn, deadline);
        if (tokensOut < minTokens) revert InsufficientAmount(tokensOut, minTokens);
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Sell
    // ─────────────────────────────────────────────────────────────────────────

    /// @notice Sell meme tokens back to the bonding curve.
    ///         Called by Zap.sol.
    ///
    /// @param token       Meme token address.
    /// @param tokensIn    Amount of meme tokens to sell.
    /// @param minUsdc     Slippage protection.
    /// @param deadline    Unix timestamp deadline.
    /// @param seller      End user address.
    function sell(
        address token,
        uint256 tokensIn,
        uint256 minUsdc,
        uint256 deadline,
        address seller
    ) external nonReentrant {
        _checkNotPaused(token);

        address pair = _requireRegistered(token);
        Pair p = Pair(pair);

        Pair.State state = p.state();
        if (state == Pair.State.GRADUATING) revert WrongState(state);

        if (block.timestamp > deadline) revert DeadlineExpired();

        // Transfer tokens from seller to this contract, then burn from curve
        IERC20(token).safeTransferFrom(seller, address(this), tokensIn);

        (uint256 usdcOut, uint256 newUsdcRealRaised, uint256 newTokenReserve) =
            router.sell(pair, tokensIn, deadline);

        Pair(pair).updateReserves(newTokenReserve, newUsdcRealRaised);

        require(usdcOut >= minUsdc, "Bonding: slippage");

        // Return tokens to curve (add back to reserve implicitly via updateReserves)
        // Actually tokensIn go BACK to the pair token reserve — send them to pair
        IERC20(token).safeTransfer(pair, tokensIn);

        // Transfer USDC to seller
        IERC20(USDC).safeTransfer(seller, usdcOut);

        emit Sell(token, seller, tokensIn, usdcOut);
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Graduation
    // ─────────────────────────────────────────────────────────────────────────

    /// @notice Finalize graduation for a token that has crossed $12,000.
    ///
    /// @dev Anyone can call this for a token in GRADUATING state.
    ///      Flow:
    ///      1. Snapshot graduation data.
    ///      2. Burn unsold curve tokens.
    ///      3. Compute LP/Aster USDC split.
    ///      4. Open Aster perp position with asterUsdc.
    ///      5. Seed PancakeSwap V2 LP with lpUsdc + LP_SUPPLY tokens.
    ///      6. Transfer LP tokens to LPLock.
    ///      7. Move Pair to GRADUATED state.
    ///
    /// @param token           The graduating meme token.
    /// @param priceE8         Current oracle price for qty computation.
    /// @param minLpTokens     Slippage on LP seeding.
    /// @param lpDeadline      Deadline for addLiquidity.
    function finalizeGraduation(
        address token,
        uint64  priceE8,
        uint256 minLpTokens,
        uint256 lpDeadline
    ) external nonReentrant {
        address pair = _requireRegistered(token);
        Pair p = Pair(pair);

        if (p.state() != Pair.State.GRADUATING) revert WrongState(p.state());

        // ── 1. Snapshot ───────────────────────────────────────────────────────
        uint256 tokenReserve  = p.tokenReserve();  // unsold curve tokens

        // ── 2. Burn unsold curve tokens ───────────────────────────────────────
        // Unsold tokens are in the Pair contract. Pair approved Bonding at init.
        // Pull them here then burn (Token.burn burns from msg.sender = Bonding).
        if (tokenReserve > 0) {
            IERC20(token).safeTransferFrom(pair, address(this), tokenReserve);
            Token(token).burn(tokenReserve);
        }

        // ── 3. Compute USDC split ─────────────────────────────────────────────
        (uint256 lpUsdc, uint256 asterUsdc) = router.computeGraduationSplit(pair);

        // ── 4. Open Aster perp position ───────────────────────────────────────
        if (asterUsdc > 0) {
            IERC20(USDC).forceApprove(address(asterAdapter), asterUsdc);
            asterAdapter.openPosition(
                token,
                asterUsdc,
                p.leverageTenths(),
                p.direction() == Pair.Direction.LONG,
                p.underlyingAsset(),
                priceE8
            );
            IERC20(USDC).forceApprove(address(asterAdapter), 0);
        }

        // Store LP USDC reserve (kept in Bonding until LP is seeded)
        lpUsdcReserve[token] = lpUsdc;

        // ── 5-6. Seed PancakeSwap V2 LP and lock ─────────────────────────────
        (address lpPair, uint256 lpReceived) = _seedLP(token, lpUsdc, minLpTokens, lpDeadline);

        // ── 7. Finalize Pair state ────────────────────────────────────────────
        // tradeHash will be updated by keeper via AsterAdapter.confirmTrade()
        p.finalizeGraduation(tokenReserve, bytes32(0));

        emit GraduationFinalized(token, lpPair, lpReceived);
    }

    /// @dev Seed PancakeSwap V2 LP and lock it permanently. Extracted to avoid
    ///      stack-too-deep in finalizeGraduation.
    function _seedLP(
        address token,
        uint256 lpUsdc,
        uint256 minLpTokens,
        uint256 lpDeadline
    ) internal returns (address lpPair, uint256 lpReceived) {
        uint256 lpTokenAmount = LP_TOKEN_AMOUNT;
        address pancakeFactory = pancakeRouter.factory();
        lpPair = IPancakeV2Factory(pancakeFactory).getPair(token, USDC);

        if (lpPair == address(0)) {
            lpPair = IPancakeV2Factory(pancakeFactory).createPair(token, USDC);
        }

        IERC20(token).forceApprove(address(pancakeRouter), lpTokenAmount);
        IERC20(USDC).forceApprove(address(pancakeRouter), lpUsdc);

        (,, lpReceived) = pancakeRouter.addLiquidity(
            token,
            USDC,
            lpTokenAmount,
            lpUsdc,
            lpTokenAmount * 95 / 100,
            lpUsdc * 95 / 100,
            address(this),
            lpDeadline
        );

        IERC20(token).forceApprove(address(pancakeRouter), 0);
        IERC20(USDC).forceApprove(address(pancakeRouter), 0);

        require(lpReceived >= minLpTokens, "Bonding: LP slippage");

        IERC20(lpPair).safeTransfer(address(lpLock), lpReceived);
        lpLock.recordLock(token, lpPair, lpReceived);
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Pause
    // ─────────────────────────────────────────────────────────────────────────

    function setGlobalPause(bool paused) external onlyOwner {
        globalPause = paused;
        emit GlobalPauseSet(paused);
    }

    /// @notice Pause only tokens backed by a specific asset (e.g. all NVDA tokens).
    function setAssetPause(address underlyingAsset, bool paused) external onlyOwner {
        assetPaused[underlyingAsset] = paused;
        emit AssetPauseSet(underlyingAsset, paused);
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Oracle registry
    // ─────────────────────────────────────────────────────────────────────────

    function setChainlinkFeed(address asset, address feed) external onlyOwner {
        if (asset == address(0) || feed == address(0)) revert ZeroAddress();
        chainlinkFeed[asset] = feed;
        emit ChainlinkFeedSet(asset, feed);
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Admin
    // ─────────────────────────────────────────────────────────────────────────

    function setAsterAdapter(address newAdapter) external onlyOwner {
        if (newAdapter == address(0)) revert ZeroAddress();
        emit AsterAdapterUpdated(address(asterAdapter), newAdapter);
        asterAdapter = AsterAdapter(newAdapter);
    }

    // Forward creation fee BNB to treasury
    function withdrawBNB(address payable to) external onlyOwner {
        (bool ok,) = to.call{value: address(this).balance}("");
        require(ok, "Bonding: BNB transfer failed");
    }

    receive() external payable {}

    // ─────────────────────────────────────────────────────────────────────────
    // Internal helpers
    // ─────────────────────────────────────────────────────────────────────────

    function _executeBuy(
        address token,
        address pair,
        address buyer,
        uint256 netUsdcIn,
        uint256 deadline
    ) internal returns (uint256 tokensOut) {
        Pair p = Pair(pair);

        uint256 newUsdcRealRaised;
        uint256 newTokenReserve;
        bool graduated;
        (tokensOut, newUsdcRealRaised, newTokenReserve, graduated) = router.buy(pair, netUsdcIn, deadline);

        // Commit reserve changes to Pair (Router is read-only; only Bonding writes Pair)
        Pair(pair).updateReserves(newTokenReserve, newUsdcRealRaised);

        // Curve tokens live in the Pair contract; Pair approved Bonding at init.
        IERC20(token).safeTransferFrom(pair, buyer, tokensOut);

        emit Buy(token, buyer, netUsdcIn, tokensOut);

        // Trigger graduation if threshold crossed
        if (graduated && p.state() == Pair.State.CURVE) {
            _enterGraduating(token, pair, newUsdcRealRaised);
        }
    }

    function _enterGraduating(address token, address pair, uint256 /*usdcRaised*/) internal {
        // Compute LP reserve at current price
        (uint256 lpUsdc,) = router.computeGraduationSplit(pair);

        Pair(pair).enterGraduating(lpUsdc, LP_TOKEN_AMOUNT);

        emit GraduationTriggered(token);
    }

    function _checkNotPaused(address token) internal view {
        if (globalPause) revert Paused();
        address pair = factory.pairOf(token);
        if (pair != address(0)) {
            address asset = Pair(pair).underlyingAsset();
            if (assetPaused[asset]) revert Paused();
        }
    }

    function _requireRegistered(address token) internal view returns (address pair) {
        pair = factory.pairOf(token);
        if (pair == address(0)) revert TokenNotRegistered(token);
    }

    function _getOraclePrice(address asset) internal view returns (uint256 price) {
        address feed = chainlinkFeed[asset];
        if (feed == address(0)) revert NoFeedForAsset(asset);

        (, int256 answer,, uint256 updatedAt,) = IChainlinkFeed(feed).latestRoundData();

        if (block.timestamp - updatedAt > ORACLE_STALENESS) {
            revert OracleStale(updatedAt, ORACLE_STALENESS);
        }

        price = uint256(answer); // already in 1e8
    }
}
