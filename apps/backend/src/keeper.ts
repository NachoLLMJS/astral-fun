// ─────────────────────────────────────────────────────────────────────────────
// keeper.ts — Margin monitoring + InsuranceFund top-up
//
// Periodically checks AsterAdapter.getMarginRatio() for all GRADUATED tokens.
// If margin ratio drops below MIN_MARGIN_RATIO, calls InsuranceFund.topUp()
// using the keeper wallet (KEEPER_PRIVATE_KEY env var).
// ─────────────────────────────────────────────────────────────────────────────

import { createWalletClient, http, type Address } from "viem";
import { privateKeyToAccount } from "viem/accounts";
import { client } from "./indexer.js";
import { ADDRESSES, KEEPER_INTERVAL_MS, MIN_MARGIN_RATIO } from "./config.js";
import { stmts, type TokenRow } from "./db.js";
import { AsterAdapterABI, InsuranceFundABI, BondingKeeperABI, ChainlinkFeedABI } from "./abis.js";

// ─── Wallet (optional — keeper won't run without key) ────────────────────────

function buildWalletClient() {
  const pk = process.env.KEEPER_PRIVATE_KEY as `0x${string}` | undefined;
  if (!pk) return null;
  const account = privateKeyToAccount(pk);
  return createWalletClient({ account, transport: http(process.env.RPC_URL ?? "http://127.0.0.1:8545") });
}

const wallet = buildWalletClient();

// ─── Auto-graduation ──────────────────────────────────────────────────────────

async function autoGraduate(token: TokenRow) {
  if (!wallet) {
    console.warn("[keeper] KEEPER_PRIVATE_KEY not set — cannot auto-graduate");
    return;
  }

  try {
    // 1. Get the chainlink feed for the underlying asset
    const feedAddr = await client.readContract({
      address: ADDRESSES.bonding as Address,
      abi: BondingKeeperABI,
      functionName: "chainlinkFeed",
      args: [token.underlying_asset as Address],
    }) as Address;

    if (!feedAddr || feedAddr === "0x0000000000000000000000000000000000000000") {
      console.warn(`[keeper] no chainlink feed for ${token.underlying_asset}`);
      return;
    }

    // 2. Read oracle price
    const [, answer] = await client.readContract({
      address: feedAddr,
      abi: ChainlinkFeedABI,
      functionName: "latestRoundData",
    }) as [bigint, bigint, bigint, bigint, bigint];

    if (!answer || answer <= 0n) {
      console.warn(`[keeper] oracle answer is 0 for ${token.address}`);
      return;
    }

    const deadline = BigInt(Math.floor(Date.now() / 1000) + 300);

    const hash = await wallet.writeContract({
      address: ADDRESSES.bonding as Address,
      abi: BondingKeeperABI,
      functionName: "finalizeGraduation",
      args: [token.address as Address, answer, 0n, deadline],
      chain: null,
    } as Parameters<typeof wallet.writeContract>[0]);

    console.log(`[keeper] finalizeGraduation sent for ${token.symbol ?? token.address}: ${hash}`);
  } catch (e) {
    console.error(`[keeper] autoGraduate failed for ${token.address}:`, e);
  }
}

// ─── Main keeper tick ─────────────────────────────────────────────────────────

async function keeperTick() {
  // Auto-graduate tokens stuck in GRADUATING state
  const graduatingTokens = stmts.listTokens().filter(t => t.state === "GRADUATING");
  for (const token of graduatingTokens) {
    console.log(`[keeper] auto-graduating ${token.symbol ?? token.address}…`);
    await autoGraduate(token);
  }

  const graduatedTokens = stmts.listTokens().filter(t => t.state === "GRADUATED");

  if (graduatedTokens.length === 0) return;

  if (!ADDRESSES.asterAdapter) {
    console.warn("[keeper] ASTER_ADAPTER_ADDRESS not set — skipping margin monitoring");
    return;
  }

  for (const token of graduatedTokens) {
    try {
      const [ratio, isActive] = await client.readContract({
        address: ADDRESSES.asterAdapter as Address,
        abi: AsterAdapterABI,
        functionName: "getMarginRatio",
        args: [token.address as Address],
      }) as [bigint, boolean];

      if (!isActive) continue;

      const ratioNum = Number(ratio) / 1e18;

      if (ratioNum < MIN_MARGIN_RATIO) {
        console.warn(`[keeper] ${token.symbol ?? token.address}: margin ratio ${(ratioNum * 100).toFixed(2)}% < ${MIN_MARGIN_RATIO * 100}% — topping up`);
        await topUp(token.address as Address);
      }
    } catch (e) {
      console.warn(`[keeper] getMarginRatio failed for ${token.address}:`, e);
    }
  }
}

async function topUp(token: Address) {
  if (!wallet) {
    console.warn("[keeper] KEEPER_PRIVATE_KEY not set — cannot top up");
    return;
  }

  try {
    // Check InsuranceFund balance for this token
    const balance = await client.readContract({
      address: ADDRESSES.insuranceFund as Address,
      abi: InsuranceFundABI,
      functionName: "balanceOf",
      args: [token],
    }) as bigint;

    if (balance === 0n) {
      console.warn(`[keeper] InsuranceFund balance is 0 for ${token} — cannot top up`);
      return;
    }

    const hash = await wallet.writeContract({
      address: ADDRESSES.insuranceFund as Address,
      abi: InsuranceFundABI,
      functionName: "topUp",
      args: [token, balance],
      chain: null,
    } as Parameters<typeof wallet.writeContract>[0]);

    console.log(`[keeper] topUp tx sent for ${token}: ${hash}`);
  } catch (e) {
    console.error(`[keeper] topUp failed for ${token}:`, e);
  }
}

// ─── Start keeper loop ────────────────────────────────────────────────────────

export function startKeeper() {
  if (!wallet) {
    console.warn("[keeper] KEEPER_PRIVATE_KEY not set — keeper disabled (monitoring only)");
  } else {
    console.log(`[keeper] running every ${KEEPER_INTERVAL_MS / 1000}s`);
  }

  setInterval(() => {
    keeperTick().catch(e => console.error("[keeper] tick error:", e));
  }, KEEPER_INTERVAL_MS);

  // Run once immediately
  keeperTick().catch(e => console.error("[keeper] initial tick error:", e));
}
