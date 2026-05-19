import ABIS from "./abis.json";

// ── Contract addresses from env ──────────────────────────────────────────────

export const ADDRESSES = {
  zap:       (process.env.NEXT_PUBLIC_ZAP_ADDRESS       ?? "") as `0x${string}`,
  bonding:   (process.env.NEXT_PUBLIC_BONDING_ADDRESS   ?? "") as `0x${string}`,
  factory:   (process.env.NEXT_PUBLIC_FACTORY_ADDRESS   ?? "") as `0x${string}`,
  router:    (process.env.NEXT_PUBLIC_ROUTER_ADDRESS    ?? "") as `0x${string}`,
  feeVault:  (process.env.NEXT_PUBLIC_FEEVAULT_ADDRESS  ?? "") as `0x${string}`,
  insurance: (process.env.NEXT_PUBLIC_INSURANCE_ADDRESS ?? "") as `0x${string}`,
  usdc:         "0x8AC76a51cc950d9822D68b83fE1Ad97B32Cd580d" as `0x${string}`,
  asterAdapter: (process.env.NEXT_PUBLIC_ASTER_ADAPTER_ADDRESS ?? "") as `0x${string}`,
} as const;

// ── ABI exports ──────────────────────────────────────────────────────────────

export const ZapABI          = ABIS.Zap          as readonly unknown[];
export const BondingABI      = ABIS.Bonding      as readonly unknown[];
export const FactoryABI      = ABIS.Factory      as readonly unknown[];
export const RouterABI       = ABIS.Router       as readonly unknown[];
export const PairABI         = ABIS.Pair         as readonly unknown[];
export const TokenABI        = ABIS.Token        as readonly unknown[];
export const FeeVaultABI     = ABIS.FeeVault     as readonly unknown[];
export const InsuranceABI    = ABIS.InsuranceFund as readonly unknown[];

export const ChainlinkFeedABI = [
  { name: "latestRoundData", type: "function", stateMutability: "view", inputs: [], outputs: [{ name: "roundId", type: "uint80" }, { name: "answer", type: "int256" }, { name: "startedAt", type: "uint256" }, { name: "updatedAt", type: "uint256" }, { name: "answeredInRound", type: "uint80" }] },
] as const;

export const PancakeV2PairABI = [
  { name: "getReserves", type: "function", stateMutability: "view", inputs: [], outputs: [{ name: "reserve0", type: "uint112" }, { name: "reserve1", type: "uint112" }, { name: "blockTimestampLast", type: "uint32" }] },
  { name: "token0",      type: "function", stateMutability: "view", inputs: [], outputs: [{ type: "address" }] },
  { name: "token1",      type: "function", stateMutability: "view", inputs: [], outputs: [{ type: "address" }] },
] as const;

export const AsterAdapterABI = [
  { name: "getMarginRatio", type: "function", stateMutability: "view", inputs: [{ name: "token", type: "address" }], outputs: [{ name: "ratioBps", type: "uint256" }] },
] as const;

export const ERC20ABI = [
  { name: "approve",     type: "function", stateMutability: "nonpayable", inputs: [{ name: "spender", type: "address" }, { name: "amount", type: "uint256" }], outputs: [{ type: "bool" }] },
  { name: "allowance",   type: "function", stateMutability: "view",       inputs: [{ name: "owner",   type: "address" }, { name: "spender", type: "address" }], outputs: [{ type: "uint256" }] },
  { name: "balanceOf",   type: "function", stateMutability: "view",       inputs: [{ name: "account", type: "address" }], outputs: [{ type: "uint256" }] },
  { name: "decimals",    type: "function", stateMutability: "view",       inputs: [], outputs: [{ type: "uint8" }] },
] as const;

// ── Protocol constants (mirror Solidity) ─────────────────────────────────────

export const GRADUATION_THRESHOLD = 12_000n * 10n ** 18n; // $12,000
export const MIN_SEED_USDC        = 20n    * 10n ** 18n;  // $20
export const CREATION_FEE_BNB     = 10n    ** 16n;        // 0.01 BNB

// Supported underlying assets (BSC)
export const ASSETS = {
  DEMO: { symbol: "DEMO", address: "0x00000000000000000000000000000000cafebabe" as `0x${string}`, icon: "✦" },
  BNB:  { symbol: "BNB",  address: "0xEeeeeEeeeEeEeeEeEeEeeEEEeeeeEeeeeeeeEEeE" as `0x${string}`, icon: "🟡" },
  BTC:  { symbol: "BTC",  address: "0x7130d2A12B9BCbFAe4f2634d864A1Ee1Ce3Ead9c" as `0x${string}`, icon: "🟠" },
  ETH:  { symbol: "ETH",  address: "0x2170Ed0880ac9A755fd29B2688956BD959F933F8" as `0x${string}`, icon: "🔷" },
  NVDA: { symbol: "NVDA", address: "0x0000000000000000000000000000000000000001" as `0x${string}`, icon: "🟢" },
  TSLA: { symbol: "TSLA", address: "0x0000000000000000000000000000000000000002" as `0x${string}`, icon: "🔴" },
  AAPL: { symbol: "AAPL", address: "0x0000000000000000000000000000000000000003" as `0x${string}`, icon: "⚪" },
} as const;

export type AssetKey = keyof typeof ASSETS;

export function assetByAddress(addr: string) {
  return Object.values(ASSETS).find(a => a.address.toLowerCase() === addr.toLowerCase());
}

// ── Formatting helpers ────────────────────────────────────────────────────────

export function formatUsdc(amount: bigint, decimals = 2): string {
  const n = Number(amount) / 1e18;
  return "$" + n.toLocaleString("en-US", { minimumFractionDigits: decimals, maximumFractionDigits: decimals });
}

export function formatTokenPrice(amount: bigint): string {
  const n = Number(amount) / 1e18;
  if (n < 0.000001) return n.toExponential(3);
  return "$" + n.toFixed(6);
}

export function formatGradProgress(raised: bigint): number {
  const pct = Number(raised * 100n / GRADUATION_THRESHOLD);
  return Math.min(pct, 100);
}
