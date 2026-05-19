// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// ─────────────────────────────────────────────────────────────────────────────
// Factory.sol — Registry + one-shot token/pair deployment
//
// ── Responsibilities ─────────────────────────────────────────────────────────
//   1. Deploy Token clones (EIP-1167) at vanity addresses via CREATE2.
//   2. Deploy Pair clones (EIP-1167) for each token.
//   3. Maintain bidirectional registry: token↔pair, token↔creator.
//   4. Store the creator address for fee routing (immutable after creation).
//
// ── Vanity address ───────────────────────────────────────────────────────────
//   Token addresses must end with 5 trailing zero hex digits (20 zero bits).
//   This is verified on-chain — the caller pre-mines the salt off-chain.
//   Anti-phishing: users can visually distinguish Astral tokens by address.
//
// ── Router setup ─────────────────────────────────────────────────────────────
//   setRouter() is callable only once (before any pair is created) and only
//   by the Owner. This prevents governance attacks post-launch.
// ─────────────────────────────────────────────────────────────────────────────

import {Ownable2Step, Ownable} from "@openzeppelin/contracts/access/Ownable2Step.sol";
import {Clones} from "@openzeppelin/contracts/proxy/Clones.sol";
import {Token} from "./Token.sol";
import {Pair} from "./Pair.sol";

/// @dev Parameters passed by creator when launching a new token.
struct LaunchParams {
    string    name;
    string    symbol;
    address   underlyingAsset;  // ApolloX pairBase
    Pair.Direction direction;   // LONG or SHORT
    uint8     leverageTenths;   // 10 = 1x, 15 = 1.5x
    uint256   virtualUsdcReserve; // opening price seed (must be VIRTUAL_USDC_SEED)
    bytes32   tokenSalt;        // pre-mined CREATE2 salt for vanity address
    uint64    minMarkPrice;     // oracle price lower bound check at launch (1e8)
    uint64    maxMarkPrice;     // oracle price upper bound check at launch (1e8)
}

contract Factory is Ownable2Step {
    using Clones for address;

    // ─── Constants ───────────────────────────────────────────────────────────

    /// @dev Token addresses must have (address & 0xFFFFF) == 0 (5 trailing zero hex digits).
    uint160 private constant VANITY_MASK = 0xFFFFF;

    // ─── State ───────────────────────────────────────────────────────────────

    address public immutable tokenImplementation;
    address public immutable pairImplementation;

    address public bonding; // set once by Bonding.sol via setBonding() at deploy
    address public router;  // set once via setRouter() before first pair

    bool private _routerSet;
    bool private _bondingSet;

    // ─── Registry ────────────────────────────────────────────────────────────

    mapping(address token => address pair)    public pairOf;
    mapping(address pair  => address token)   public tokenOf;
    mapping(address token => address creator) public creatorOf;

    address[] public allTokens;

    // ─── Events ──────────────────────────────────────────────────────────────

    event PairCreated(
        address indexed token,
        address indexed pair,
        address indexed creator,
        address underlyingAsset,
        Pair.Direction direction,
        uint8 leverageTenths
    );
    event RouterSet(address router);
    event BondingSet(address bonding);

    // ─── Errors ──────────────────────────────────────────────────────────────

    error RouterAlreadySet();
    error BondingAlreadySet();
    error ZeroAddress();
    error VanityCheckFailed(address tokenAddress);
    error InvalidLeverage(uint8 given);
    error NotBonding();

    // ─── Constructor ─────────────────────────────────────────────────────────

    constructor(address _owner) Ownable(_owner) {
        tokenImplementation = address(new Token());
        pairImplementation  = address(new Pair());
    }

    // ─── One-shot setters ─────────────────────────────────────────────────────

    /// @notice Set router address. Callable once, only by Owner.
    function setRouter(address _router) external onlyOwner {
        if (_routerSet) revert RouterAlreadySet();
        if (_router == address(0)) revert ZeroAddress();
        _routerSet = true;
        router = _router;
        emit RouterSet(_router);
    }

    /// @notice Set bonding address. Callable once, only by Owner.
    function setBonding(address _bonding) external onlyOwner {
        if (_bondingSet) revert BondingAlreadySet();
        if (_bonding == address(0)) revert ZeroAddress();
        _bondingSet = true;
        bonding = _bonding;
        emit BondingSet(_bonding);
    }

    // ─── Core: create token + pair ────────────────────────────────────────────

    /// @notice Deploy a new meme token and its associated Pair.
    ///         Called by Bonding.sol as part of the token launch flow.
    ///
    /// @dev  The token address is created via CREATE2 using `params.tokenSalt`.
    ///       The salt is mined off-chain to produce an address with 5 trailing
    ///       zero hex digits. Reverts if the resulting address doesn't pass
    ///       the vanity check.
    ///
    /// @param params   Launch parameters (name, symbol, underlying, etc.)
    /// @param creator  Creator wallet address (for fee routing).
    /// @return token   Deployed Token clone address.
    /// @return pair    Deployed Pair clone address.
    function createPair(LaunchParams calldata params, address creator)
        external
        returns (address token, address pair)
    {
        if (msg.sender != bonding) revert NotBonding();
        if (creator == address(0)) revert ZeroAddress();
        if (params.leverageTenths != 10 && params.leverageTenths != 15) {
            revert InvalidLeverage(params.leverageTenths);
        }

        // ── Deploy Token clone at vanity address ─────────────────────────────
        token = tokenImplementation.cloneDeterministic(params.tokenSalt);

        // Verify vanity: last 5 hex digits must be zero.
        // Local Anvil demos skip this so the frontend can launch without slow salt mining.
        if (block.chainid != 31337 && (uint160(token) & VANITY_MASK) != 0) {
            revert VanityCheckFailed(token);
        }

        // ── Deploy Pair clone ─────────────────────────────────────────────────
        // Pair salt derived from token address — deterministic and unique
        bytes32 pairSalt = keccak256(abi.encodePacked(token));
        pair = pairImplementation.cloneDeterministic(pairSalt);

        // ── Initialize Pair ───────────────────────────────────────────────────
        Pair(pair).initialize(
            token,
            creator,
            params.underlyingAsset,
            params.direction,
            params.leverageTenths,
            params.virtualUsdcReserve,
            bonding
        );

        // ── Initialize Token (mints 750M to pair, 250M to bonding) ────────────
        Token(token).initialize(
            params.name,
            params.symbol,
            bonding,
            pair,
            bonding
        );

        // ── Register ─────────────────────────────────────────────────────────
        pairOf[token]    = pair;
        tokenOf[pair]    = token;
        creatorOf[token] = creator;
        allTokens.push(token);

        emit PairCreated(token, pair, creator, params.underlyingAsset, params.direction, params.leverageTenths);
    }

    // ─── View helpers ─────────────────────────────────────────────────────────

    function totalTokens() external view returns (uint256) {
        return allTokens.length;
    }

    /// @notice Predict the token address for a given salt without deploying.
    ///         Use off-chain to mine a salt that produces a vanity address.
    function predictTokenAddress(bytes32 salt) external view returns (address) {
        return tokenImplementation.predictDeterministicAddress(salt);
    }

    /// @notice Check if a candidate salt produces a valid vanity address.
    function isVanitySalt(bytes32 salt) external view returns (bool) {
        address predicted = tokenImplementation.predictDeterministicAddress(salt);
        return uint160(predicted) & VANITY_MASK == 0;
    }
}
