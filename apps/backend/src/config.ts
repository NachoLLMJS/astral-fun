// ─── Chain & RPC ─────────────────────────────────────────────────────────────

export const RPC_URL = process.env.RPC_URL ?? "http://127.0.0.1:8545";
export const CHAIN_ID = Number(process.env.CHAIN_ID ?? 31337);
export const PORT = Number(process.env.PORT ?? 4000);

// ─── Contract addresses ───────────────────────────────────────────────────────
// Loaded from env (same as frontend .env.local, minus NEXT_PUBLIC_ prefix).

function addr(key: string, fallback = ""): `0x${string}` {
  return (process.env[key] ?? fallback) as `0x${string}`;
}

export const ADDRESSES = {
  bonding:       addr("BONDING_ADDRESS"),
  factory:       addr("FACTORY_ADDRESS"),
  router:        addr("ROUTER_ADDRESS"),
  zap:           addr("ZAP_ADDRESS"),
  feeVault:      addr("FEEVAULT_ADDRESS"),
  insuranceFund: addr("INSURANCE_ADDRESS"),
  asterAdapter:  addr("ASTER_ADAPTER_ADDRESS"),
  usdc:          "0x8AC76a51cc950d9822D68b83fE1Ad97B32Cd580d" as `0x${string}`,
} as const;

// ─── Protocol constants ───────────────────────────────────────────────────────

export const GRADUATION_THRESHOLD = 12_000n * 10n ** 18n; // $12,000 USDC (18 dec)
export const VIRTUAL_USDC_SEED    =  3_000n * 10n ** 18n; // $3,000 virtual
export const KEEPER_INTERVAL_MS   = 60_000;               // check margin every 60s
export const MIN_MARGIN_RATIO     = 0.15;                  // 15% → trigger top-up
export const POLL_BLOCK_BATCH     = 2_000n;               // blocks per getLogs call
