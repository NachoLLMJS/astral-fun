// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// ─────────────────────────────────────────────────────────────────────────────
// External protocol interfaces used by Astral.fun
// ─────────────────────────────────────────────────────────────────────────────

// ─── Chainlink ───────────────────────────────────────────────────────────────

interface IChainlinkFeed {
    /// @notice Returns the latest round data.
    /// @return roundId       The round ID.
    /// @return answer        Price in 1e8 (e.g. BNB/USD = 60000_0000_0000 for $600).
    /// @return startedAt     Timestamp when the round started.
    /// @return updatedAt     Timestamp of last oracle update — MUST be checked for staleness.
    /// @return answeredInRound The round in which the answer was computed.
    function latestRoundData()
        external
        view
        returns (
            uint80  roundId,
            int256  answer,
            uint256 startedAt,
            uint256 updatedAt,
            uint80  answeredInRound
        );

    function decimals() external view returns (uint8);
}

// ─── PancakeSwap V2 ──────────────────────────────────────────────────────────
// Used for: graduation LP (Token/USDC pair, permanent lock) + BNB→USDC swaps.
// V2 ONLY for graduation LP — do not use V3 for LP seeding.

interface IPancakeV2Factory {
    function createPair(address tokenA, address tokenB) external returns (address pair);
    function getPair(address tokenA, address tokenB)    external view returns (address pair);
}

interface IPancakeV2Router {
    function factory() external pure returns (address);
    function WETH()    external pure returns (address); // WBNB on BSC

    /// @notice Add liquidity for a token/USDC pair. Used at graduation.
    function addLiquidity(
        address tokenA,
        address tokenB,
        uint256 amountADesired,
        uint256 amountBDesired,
        uint256 amountAMin,
        uint256 amountBMin,
        address to,
        uint256 deadline
    ) external returns (uint256 amountA, uint256 amountB, uint256 liquidity);

    /// @notice Swap exact BNB for USDC. Used in Zap for BNB-paying users.
    function swapExactETHForTokens(
        uint256        amountOutMin,
        address[] calldata path,
        address        to,
        uint256        deadline
    ) external payable returns (uint256[] memory amounts);

    /// @notice Preview: given exact tokenIn, how much tokenOut?
    function getAmountsOut(uint256 amountIn, address[] calldata path)
        external view returns (uint256[] memory amounts);
}

interface IPancakeV2Pair {
    function token0()                  external view returns (address);
    function token1()                  external view returns (address);
    function getReserves()             external view returns (uint112, uint112, uint32);
    function totalSupply()             external view returns (uint256);
    function balanceOf(address owner)  external view returns (uint256);
    function transfer(address to, uint256 value) external returns (bool);
}
