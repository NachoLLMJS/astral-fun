#!/usr/bin/env node
// Refreshes the local MockChainlink oracle every 30 minutes so it never goes stale.
// Usage: node scripts/refresh-oracle.mjs
// Requires: MOCK_FEED_ADDRESS env var, or defaults to the known Anvil address.

const RPC = process.env.RPC_URL ?? "http://127.0.0.1:8545";
// Both mock feeds deployed by DeployLocal.s.sol
const MOCK_FEEDS = (process.env.MOCK_FEED_ADDRESS ?? "").split(",").filter(Boolean).length > 0
  ? (process.env.MOCK_FEED_ADDRESS ?? "").split(",").filter(Boolean)
  : [
      "0x998abeb3e57409262ae5b751f60747921b33613e",
      "0x0165878a594ca255338adfa4d48449f69242eb8f",
    ];
const INTERVAL_MS = 30 * 60 * 1000; // 30 min

async function rpc(method, params) {
  const res = await fetch(RPC, {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ jsonrpc: "2.0", id: 1, method, params }),
  });
  return res.json();
}

async function refreshOracle() {
  const block = await rpc("eth_getBlockByNumber", ["latest", false]);
  const now = parseInt(block.result.timestamp, 16);
  const tsHex = "0x" + now.toString(16).padStart(64, "0");

  for (const feed of MOCK_FEEDS) {
    const result = await rpc("anvil_setStorageAt", [feed, "0x1", tsHex]);
    if (result.result === true) {
      console.log(`[oracle-refresh] ${feed} updatedAt=${now}`);
    } else {
      console.warn("[oracle-refresh] failed for", feed, result);
    }
  }
}

console.log(`[oracle-refresh] Watching ${MOCK_FEEDS.length} mock feeds`);
console.log(`[oracle-refresh] Refreshing every 30 minutes...`);

// Refresh immediately + every 30 min
refreshOracle();
setInterval(refreshOracle, INTERVAL_MS);
