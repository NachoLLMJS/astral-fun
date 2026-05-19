// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// ─────────────────────────────────────────────────────────────────────────────
// Zap.sol — User-facing entry point
//
// ALL user interactions go through Zap. It handles:
//   1. Collecting gross USDC from the user.
//   2. Splitting the 1% fee into insurance, protocol (FeeVault), and creator shares.
//   3. Forwarding net USDC to Bonding.
//
// ── Fee flow ─────────────────────────────────────────────────────────────────
//   Gross USDC from user  = netUsdcIn + fees
//   Total fee             = 1%  of gross
//   Insurance cut         = 0.10% of gross → InsuranceFund
//   Creator share         = 0.15% of gross → FeeVault (accrues per token)
//   Protocol share        = 0.75% of gross → FeeVault (global pool)
//   Net to Bonding        = 99% of gross
//
// ── Security model ───────────────────────────────────────────────────────────
//   Zap never holds funds between calls. Collect, split, forward — in one tx.
//   Bonding validates all business logic (pauses, thresholds, slippage).
//   Zap only validates that USDC amounts are correct.
//
// ── Immutable addresses ───────────────────────────────────────────────────────
//   All protocol contract addresses are immutable after deployment. There is
//   no admin upgrade path in v1. A new Zap is deployed for any future changes.
// ─────────────────────────────────────────────────────────────────────────────

import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";

import {Bonding} from "./Bonding.sol";
import {FeeVault} from "./FeeVault.sol";
import {InsuranceFund} from "./InsuranceFund.sol";
import {Factory, LaunchParams} from "./Factory.sol";

contract Zap is ReentrancyGuard {
    using SafeERC20 for IERC20;

    // ─── Constants ───────────────────────────────────────────────────────────

    address public constant USDC = 0x8AC76a51cc950d9822D68b83fE1Ad97B32Cd580d;

    /// @dev Basis points for fee components (all relative to grossUsdcIn).
    ///      Total fee = 100 bps = 1%
    uint256 public constant TOTAL_FEE_BPS      = 100;
    uint256 public constant INSURANCE_FEE_BPS  = 10;   // 0.10% → InsuranceFund
    uint256 public constant CREATOR_FEE_BPS    = 15;   // 0.15% → FeeVault creator
    uint256 public constant PROTOCOL_FEE_BPS   = 75;   // 0.75% → FeeVault protocol
    uint256 public constant BPS_DENOMINATOR    = 10_000;

    // ─── Immutable protocol contracts ────────────────────────────────────────

    Bonding       public immutable bonding;
    FeeVault      public immutable feeVault;
    InsuranceFund public immutable insuranceFund;
    Factory       public immutable factory;

    // ─── Events ──────────────────────────────────────────────────────────────

    event BuyExecuted(
        address indexed token,
        address indexed buyer,
        uint256 grossUsdc,
        uint256 netUsdc,
        uint256 tokensOut
    );
    event SellExecuted(
        address indexed token,
        address indexed seller,
        uint256 tokensIn,
        uint256 grossUsdc,
        uint256 netUsdc
    );
    event LaunchExecuted(
        address indexed token,
        address indexed creator,
        uint256 seedGrossUsdc
    );

    // ─── Errors ──────────────────────────────────────────────────────────────

    error ZeroAddress();
    error ZeroAmount();
    error GrossAmountTooSmall(uint256 given, uint256 minimum);

    // ─── Constructor ─────────────────────────────────────────────────────────

    constructor(
        address _bonding,
        address _feeVault,
        address _insuranceFund,
        address _factory
    ) {
        if (_bonding == address(0) || _feeVault == address(0) ||
            _insuranceFund == address(0) || _factory == address(0)) {
            revert ZeroAddress();
        }
        bonding       = Bonding(payable(_bonding));
        feeVault      = FeeVault(_feeVault);
        insuranceFund = InsuranceFund(_insuranceFund);
        factory       = Factory(_factory);
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Launch
    // ─────────────────────────────────────────────────────────────────────────

    /// @notice Launch a new meme token.
    ///
    /// @dev Creator pays:
    ///        - 0.01 BNB creation fee (msg.value, forwarded to Bonding)
    ///        - seedGrossUsdc USDC (taken from creator, 1% fee deducted, rest = seed buy)
    ///
    /// @param params         Launch parameters (see Factory.LaunchParams).
    /// @param seedGrossUsdc  Gross USDC for the seed buy (before 1% fee).
    ///                       Minimum: Bonding.MIN_SEED_USDC / 0.99 ≈ $21 gross.
    function launchToken(LaunchParams calldata params, uint256 seedGrossUsdc)
        external
        payable
        nonReentrant
    {
        if (seedGrossUsdc == 0) revert ZeroAmount();

        // Pull gross USDC from creator
        IERC20(USDC).safeTransferFrom(msg.sender, address(this), seedGrossUsdc);

        // Split fee from gross seed amount
        (uint256 netUsdc, uint256 insuranceFee, uint256 protocolFee, uint256 creatorFee) =
            _splitFee(seedGrossUsdc);

        // Transfer insurance USDC now (InsuranceFund.deposit is called after token is known)
        IERC20(USDC).safeTransfer(address(insuranceFund), insuranceFee);

        // Forward fee vault share (protocol + creator)
        uint256 feeVaultTotal = protocolFee + creatorFee;
        IERC20(USDC).safeTransfer(address(feeVault), feeVaultTotal);

        // Allow Bonding to pull the net USDC seed buy.
        // Bonding.launchToken uses transferFrom(msg.sender, ...) where msg.sender is Zap.
        IERC20(USDC).forceApprove(address(bonding), netUsdc);

        // Launch: Bonding deploys token+pair and executes seed buy.
        // msg.value (0.01 BNB creation fee) is forwarded to Bonding.
        bonding.launchToken{value: msg.value}(params, netUsdc, msg.sender);
        IERC20(USDC).forceApprove(address(bonding), 0);

        // Now we know the token address (deterministic CREATE2 from salt)
        address token = factory.predictTokenAddress(params.tokenSalt);

        // Register creator before any fee accrual (one-shot, must come first)
        feeVault.registerCreator(token, msg.sender);

        // Complete insurance deposit now that token address is known
        insuranceFund.deposit(token, insuranceFee);

        // Accrue seed-buy fees in FeeVault
        feeVault.accrue(token, protocolFee, creatorFee);

        emit LaunchExecuted(token, msg.sender, seedGrossUsdc);
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Buy
    // ─────────────────────────────────────────────────────────────────────────

    /// @notice Buy meme tokens on the bonding curve.
    ///
    /// @param token          Meme token address.
    /// @param grossUsdcIn    USDC the user pays (before the 1% fee, 18 decimals).
    /// @param minTokensOut   Minimum tokens out (slippage protection).
    /// @param deadline       Unix timestamp deadline.
    function buy(
        address token,
        uint256 grossUsdcIn,
        uint256 minTokensOut,
        uint256 deadline
    ) external nonReentrant {
        if (token == address(0)) revert ZeroAddress();
        if (grossUsdcIn == 0) revert ZeroAmount();

        // Pull gross USDC from user
        IERC20(USDC).safeTransferFrom(msg.sender, address(this), grossUsdcIn);

        // Split fee
        (uint256 netUsdc, uint256 insuranceFee, uint256 protocolFee, uint256 creatorFee) =
            _splitFee(grossUsdcIn);

        // Forward insurance fee
        IERC20(USDC).safeTransfer(address(insuranceFund), insuranceFee);
        insuranceFund.deposit(token, insuranceFee);

        // Forward fee vault shares
        uint256 feeVaultTotal = protocolFee + creatorFee;
        IERC20(USDC).safeTransfer(address(feeVault), feeVaultTotal);
        feeVault.accrue(token, protocolFee, creatorFee);

        // Forward net USDC to Bonding and execute buy
        IERC20(USDC).safeTransfer(address(bonding), netUsdc);
        bonding.buy(token, netUsdc, minTokensOut, deadline, msg.sender);

        emit BuyExecuted(token, msg.sender, grossUsdcIn, netUsdc, 0);
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Sell
    // ─────────────────────────────────────────────────────────────────────────

    /// @notice Sell meme tokens back to the bonding curve.
    ///
    /// @dev Fee is deducted from USDC output (seller receives net).
    ///
    /// @param token          Meme token address.
    /// @param tokensIn       Amount of meme tokens to sell.
    /// @param minUsdcOut     Minimum USDC after fees (slippage protection).
    /// @param deadline       Unix timestamp deadline.
    function sell(
        address token,
        uint256 tokensIn,
        uint256 minUsdcOut,
        uint256 deadline
    ) external nonReentrant {
        if (token == address(0)) revert ZeroAddress();
        if (tokensIn == 0) revert ZeroAmount();

        // Pull tokens from seller to Zap, then approve Bonding to pull from Zap.
        // Bonding.sell(seller=address(this)) will:
        //   1. transferFrom(zap, bonding, tokensIn)  — uses approval below
        //   2. compute usdcOut
        //   3. transfer USDC to seller=address(zap)  — Zap receives gross USDC
        IERC20(token).safeTransferFrom(msg.sender, address(this), tokensIn);
        IERC20(token).forceApprove(address(bonding), tokensIn);
        bonding.sell(token, tokensIn, 0, deadline, address(this));
        IERC20(token).forceApprove(address(bonding), 0);

        // Zap now holds the gross USDC returned from Bonding
        uint256 grossUsdc = IERC20(USDC).balanceOf(address(this));

        // Split fee from gross output
        (uint256 netUsdc, uint256 insuranceFee, uint256 protocolFee, uint256 creatorFee) =
            _splitFee(grossUsdc);

        require(netUsdc >= minUsdcOut, "Zap: sell slippage");

        // Forward insurance fee
        IERC20(USDC).safeTransfer(address(insuranceFund), insuranceFee);
        insuranceFund.deposit(token, insuranceFee);

        // Forward fee vault shares
        uint256 feeVaultTotal = protocolFee + creatorFee;
        IERC20(USDC).safeTransfer(address(feeVault), feeVaultTotal);
        feeVault.accrue(token, protocolFee, creatorFee);

        // Send net USDC to seller
        IERC20(USDC).safeTransfer(msg.sender, netUsdc);

        emit SellExecuted(token, msg.sender, tokensIn, grossUsdc, netUsdc);
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Internal helpers
    // ─────────────────────────────────────────────────────────────────────────

    /// @dev Split a gross USDC amount into net + fee components.
    ///      All values are in 18-decimal USDC.
    ///      Net  = gross * 99 / 100   (= gross - totalFee)
    ///      Insurance = gross * 0.10%
    ///      Creator   = gross * 0.15%
    ///      Protocol  = gross * 0.75%
    ///      (insurance + creator + protocol = 1.00% = totalFee)
    function _splitFee(uint256 grossUsdc)
        internal pure
        returns (
            uint256 netUsdc,
            uint256 insuranceFee,
            uint256 protocolFee,
            uint256 creatorFee
        )
    {
        insuranceFee = grossUsdc * INSURANCE_FEE_BPS / BPS_DENOMINATOR;
        creatorFee   = grossUsdc * CREATOR_FEE_BPS   / BPS_DENOMINATOR;
        protocolFee  = grossUsdc * PROTOCOL_FEE_BPS  / BPS_DENOMINATOR;
        netUsdc      = grossUsdc - insuranceFee - creatorFee - protocolFee;
    }
}
