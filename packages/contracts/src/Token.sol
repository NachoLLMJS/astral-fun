// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// ─────────────────────────────────────────────────────────────────────────────
// Token.sol
//
// ERC-20 meme token for Astral.fun. Deployed as EIP-1167 minimal proxies
// (clones) — one implementation, many cheap instances.
//
// ── Supply ───────────────────────────────────────────────────────────────────
//   Total: 1,000,000,000 (1B) tokens, all minted at initialization.
//   Distribution at mint:
//     750,000,000 (75%) → Pair contract  (bonding curve reserve)
//     250,000,000 (25%) → Bonding contract (held for graduation LP)
//
// ── Proxy pattern ────────────────────────────────────────────────────────────
//   The implementation contract calls _disableInitializers() in its constructor
//   to prevent direct use. Each clone is initialized exactly once via initialize().
//
// ── Ownership ────────────────────────────────────────────────────────────────
//   Owner = Bonding.sol. No admin functions post-initialization — the owner
//   is set once and has no privileged ERC-20 operations (no mint, no pause).
//   Ownership is recorded for off-chain indexing only.
// ─────────────────────────────────────────────────────────────────────────────

import {Initializable} from "@openzeppelin/contracts/proxy/utils/Initializable.sol";

contract Token is Initializable {
    // ─── ERC-20 state ────────────────────────────────────────────────────────

    string  public name;
    string  public symbol;
    uint8   public constant decimals = 18;
    uint256 public totalSupply;

    mapping(address => uint256)                     public balanceOf;
    mapping(address => mapping(address => uint256)) public allowance;

    // ─── Astral metadata ─────────────────────────────────────────────────────

    address public owner; // Bonding.sol — for off-chain indexing

    // ─── Constants ───────────────────────────────────────────────────────────

    uint256 public constant TOTAL_SUPPLY      = 1_000_000_000e18; // 1B
    uint256 public constant CURVE_SUPPLY      =   750_000_000e18; // 75% → Pair
    uint256 public constant LP_SUPPLY         =   250_000_000e18; // 25% → Bonding (for LP)

    // ─── Events ──────────────────────────────────────────────────────────────

    event Transfer(address indexed from, address indexed to, uint256 value);
    event Approval(address indexed owner_, address indexed spender, uint256 value);

    // ─── Errors ──────────────────────────────────────────────────────────────

    error InsufficientBalance(uint256 have, uint256 want);
    error InsufficientAllowance(uint256 have, uint256 want);
    error ZeroAddress();

    // ─── Constructor (implementation only) ───────────────────────────────────

    constructor() {
        // Prevent the implementation contract from being initialized directly.
        // Each clone must call initialize() instead.
        _disableInitializers();
    }

    // ─── Initializer (called once per clone) ─────────────────────────────────

    /// @notice Initialize a new token clone.
    /// @param _name        Token name (e.g. "BullBNB LONG 1.5x")
    /// @param _symbol      Token symbol (e.g. "BULLBNB")
    /// @param _owner       Bonding.sol address
    /// @param _pair        Pair contract address — receives 75% of supply
    /// @param _bonding     Bonding contract address — receives 25% for LP
    function initialize(
        string calldata _name,
        string calldata _symbol,
        address _owner,
        address _pair,
        address _bonding
    ) external initializer {
        if (_owner == address(0) || _pair == address(0) || _bonding == address(0)) {
            revert ZeroAddress();
        }

        name   = _name;
        symbol = _symbol;
        owner  = _owner;

        // Mint full supply split between curve and LP reserves
        totalSupply = TOTAL_SUPPLY;

        balanceOf[_pair]    = CURVE_SUPPLY;
        balanceOf[_bonding] = LP_SUPPLY;

        emit Transfer(address(0), _pair,    CURVE_SUPPLY);
        emit Transfer(address(0), _bonding, LP_SUPPLY);
    }

    // ─── ERC-20 ──────────────────────────────────────────────────────────────

    function transfer(address to, uint256 amount) external returns (bool) {
        _transfer(msg.sender, to, amount);
        return true;
    }

    function transferFrom(address from, address to, uint256 amount) external returns (bool) {
        uint256 allowed = allowance[from][msg.sender];
        if (allowed != type(uint256).max) {
            if (allowed < amount) revert InsufficientAllowance(allowed, amount);
            allowance[from][msg.sender] = allowed - amount;
        }
        _transfer(from, to, amount);
        return true;
    }

    function approve(address spender, uint256 amount) external returns (bool) {
        allowance[msg.sender][spender] = amount;
        emit Approval(msg.sender, spender, amount);
        return true;
    }

    // ─── Internal ────────────────────────────────────────────────────────────

    function _transfer(address from, address to, uint256 amount) internal {
        if (to == address(0)) revert ZeroAddress();
        uint256 fromBalance = balanceOf[from];
        if (fromBalance < amount) revert InsufficientBalance(fromBalance, amount);
        unchecked {
            balanceOf[from] = fromBalance - amount;
            balanceOf[to]  += amount;
        }
        emit Transfer(from, to, amount);
    }

    // ─── Burn (used at graduation for unsold curve tokens) ───────────────────

    /// @notice Burn tokens from the caller's balance.
    ///         Called by Bonding.sol to burn unsold curve tokens at graduation.
    function burn(uint256 amount) external {
        uint256 bal = balanceOf[msg.sender];
        if (bal < amount) revert InsufficientBalance(bal, amount);
        unchecked { balanceOf[msg.sender] = bal - amount; }
        totalSupply -= amount;
        emit Transfer(msg.sender, address(0), amount);
    }
}
