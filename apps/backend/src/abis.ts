// Minimal ABI fragments — only what the backend needs.

export const BondingABI = [
  // Events
  {
    type: "event", name: "TokenLaunched",
    inputs: [
      { name: "token",   type: "address", indexed: true  },
      { name: "pair",    type: "address", indexed: true  },
      { name: "creator", type: "address", indexed: true  },
    ],
  },
  {
    type: "event", name: "Buy",
    inputs: [
      { name: "token",     type: "address", indexed: true  },
      { name: "buyer",     type: "address", indexed: true  },
      { name: "usdcIn",    type: "uint256", indexed: false },
      { name: "tokensOut", type: "uint256", indexed: false },
    ],
  },
  {
    type: "event", name: "Sell",
    inputs: [
      { name: "token",     type: "address", indexed: true  },
      { name: "seller",    type: "address", indexed: true  },
      { name: "tokensIn",  type: "uint256", indexed: false },
      { name: "usdcOut",   type: "uint256", indexed: false },
    ],
  },
  {
    type: "event", name: "GraduationTriggered",
    inputs: [{ name: "token", type: "address", indexed: true }],
  },
  {
    type: "event", name: "GraduationFinalized",
    inputs: [
      { name: "token",    type: "address", indexed: true  },
      { name: "lpPair",   type: "address", indexed: false },
      { name: "lpAmount", type: "uint256", indexed: false },
    ],
  },
] as const;

export const PairABI = [
  {
    type: "function", name: "usdcReserve",
    inputs: [], outputs: [{ type: "uint256" }],
    stateMutability: "view",
  },
  {
    type: "function", name: "tokenReserve",
    inputs: [], outputs: [{ type: "uint256" }],
    stateMutability: "view",
  },
  {
    type: "function", name: "currentPrice",
    inputs: [], outputs: [{ type: "uint256" }],
    stateMutability: "view",
  },
  {
    type: "function", name: "state",
    inputs: [], outputs: [{ type: "uint8" }],
    stateMutability: "view",
  },
  {
    type: "function", name: "underlyingAsset",
    inputs: [], outputs: [{ type: "address" }],
    stateMutability: "view",
  },
  {
    type: "function", name: "direction",
    inputs: [], outputs: [{ type: "uint8" }],
    stateMutability: "view",
  },
  {
    type: "function", name: "leverageTenths",
    inputs: [], outputs: [{ type: "uint8" }],
    stateMutability: "view",
  },
] as const;

export const TokenABI = [
  {
    type: "function", name: "name",
    inputs: [], outputs: [{ type: "string" }],
    stateMutability: "view",
  },
  {
    type: "function", name: "symbol",
    inputs: [], outputs: [{ type: "string" }],
    stateMutability: "view",
  },
  {
    type: "event", name: "Transfer",
    inputs: [
      { name: "from",  type: "address", indexed: true  },
      { name: "to",    type: "address", indexed: true  },
      { name: "value", type: "uint256", indexed: false },
    ],
  },
] as const;

export const FactoryABI = [
  {
    type: "function", name: "tokenCount",
    inputs: [], outputs: [{ type: "uint256" }],
    stateMutability: "view",
  },
] as const;

export const BondingKeeperABI = [
  {
    type: "function", name: "chainlinkFeed",
    inputs: [{ name: "asset", type: "address" }],
    outputs: [{ type: "address" }],
    stateMutability: "view",
  },
  {
    type: "function", name: "finalizeGraduation",
    inputs: [
      { name: "token",        type: "address" },
      { name: "priceE8",      type: "uint64"  },
      { name: "minLpTokens", type: "uint256"  },
      { name: "lpDeadline",  type: "uint256"  },
    ],
    outputs: [],
    stateMutability: "nonpayable",
  },
] as const;

export const ChainlinkFeedABI = [
  {
    type: "function", name: "latestRoundData",
    inputs: [],
    outputs: [
      { name: "roundId",         type: "uint80"  },
      { name: "answer",          type: "int256"  },
      { name: "startedAt",       type: "uint256" },
      { name: "updatedAt",       type: "uint256" },
      { name: "answeredInRound", type: "uint80"  },
    ],
    stateMutability: "view",
  },
] as const;

export const AsterAdapterABI = [
  {
    type: "function", name: "getMarginRatio",
    inputs: [{ name: "token", type: "address" }],
    outputs: [
      { name: "ratio",    type: "uint256" },
      { name: "isActive", type: "bool"    },
    ],
    stateMutability: "view",
  },
] as const;

export const InsuranceFundABI = [
  {
    type: "function", name: "topUp",
    inputs: [
      { name: "token",  type: "address" },
      { name: "amount", type: "uint256" },
    ],
    outputs: [],
    stateMutability: "nonpayable",
  },
  {
    type: "function", name: "balanceOf",
    inputs: [{ name: "token", type: "address" }],
    outputs: [{ type: "uint256" }],
    stateMutability: "view",
  },
] as const;
