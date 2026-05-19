import Fastify from "fastify";
import { PORT } from "./config.js";
import { stmts, type TokenRow } from "./db.js";

const app = Fastify({ logger: false });

// ─── CORS ─────────────────────────────────────────────────────────────────────

app.addHook("onSend", async (req, reply) => {
  reply.header("Access-Control-Allow-Origin", "*");
  reply.header("Access-Control-Allow-Methods", "GET,OPTIONS");
  reply.header("Access-Control-Allow-Headers", "Content-Type");
});
app.options("*", async (req, reply) => reply.code(204).send());

// ─── Helpers ──────────────────────────────────────────────────────────────────

function formatToken(t: TokenRow) {
  const usdcRes  = BigInt(t.usdc_reserve  ?? "0");
  const tokRes   = BigInt(t.token_reserve ?? "0");
  const price    = BigInt(t.current_price ?? "0");

  // Graduation progress: (usdcReserve - virtualSeed) / (threshold - virtualSeed)
  const VIRTUAL   = 3_000n  * 10n ** 18n;
  const THRESHOLD = 12_000n * 10n ** 18n;
  const raised    = usdcRes > VIRTUAL ? usdcRes - VIRTUAL : 0n;
  const progress  = Number(raised) / Number(THRESHOLD - VIRTUAL);

  return {
    address:         t.address,
    pairAddress:     t.pair_address,
    creator:         t.creator,
    name:            t.name,
    symbol:          t.symbol,
    underlyingAsset: t.underlying_asset,
    direction:       t.direction,
    leverageTenths:  t.leverage_tenths,
    state:           t.state,
    usdcReserve:     t.usdc_reserve,
    tokenReserve:    t.token_reserve,
    currentPrice:    t.current_price,
    graduationProgress: Math.min(progress, 1),
    change24h:       stmts.get24hChange(t.address),
    launchedAt:      t.launched_at,
    graduatedAt:     t.graduated_at,
    lpPair:          t.lp_pair,
  };
}

// ─── Routes ───────────────────────────────────────────────────────────────────

// GET /tokens — list all tokens, newest first
app.get("/tokens", async (req, reply) => {
  const query = (req.query as Record<string, string>);
  const rows = stmts.listTokens();

  let filtered = rows;

  // ?state=CURVE|GRADUATING|GRADUATED
  if (query.state) {
    filtered = filtered.filter(t => t.state === query.state.toUpperCase());
  }
  // ?asset=0x...
  if (query.asset) {
    filtered = filtered.filter(t =>
      t.underlying_asset?.toLowerCase() === query.asset.toLowerCase()
    );
  }

  return filtered.map(formatToken);
});

// GET /tokens/:address — single token
app.get<{ Params: { address: string } }>("/tokens/:address", async (req, reply) => {
  const row = stmts.getToken(req.params.address.toLowerCase());
  if (!row) return reply.code(404).send({ error: "token not found" });
  return formatToken(row);
});

// GET /tokens/:address/trades — recent trades (max 200)
app.get<{ Params: { address: string } }>("/tokens/:address/trades", async (req, reply) => {
  const token = req.params.address.toLowerCase();
  const trades = stmts.getTradesByToken(token) as Array<{
    id: number; type: string; trader: string;
    usdc_amount: string; token_amount: string; price_e18: string;
    tx_hash: string | null; block_number: number | null; timestamp: number;
  }>;

  return trades.map(t => ({
    id:          t.id,
    type:        t.type,
    trader:      t.trader,
    usdcAmount:  t.usdc_amount,
    tokenAmount: t.token_amount,
    priceE18:    t.price_e18,
    txHash:      t.tx_hash,
    blockNumber: t.block_number,
    timestamp:   t.timestamp,
  }));
});

// GET /tokens/:address/chart — price history for charting
app.get<{ Params: { address: string } }>("/tokens/:address/chart", async (req, reply) => {
  const token = req.params.address.toLowerCase();
  const rows = stmts.getPriceHistory(token) as Array<{
    timestamp: number; price_e18: string; type: string;
  }>;

  return rows.map(r => ({
    t: r.timestamp,
    p: Number(BigInt(r.price_e18)) / 1e18,  // price in USDC per token
    side: r.type,
  }));
});

// GET /tokens/:address/holders — top 10 holders by balance
app.get<{ Params: { address: string } }>("/tokens/:address/holders", async (req, reply) => {
  const token = req.params.address.toLowerCase();
  const row = stmts.getToken(token);
  if (!row) return reply.code(404).send({ error: "token not found" });
  return stmts.getTopHolders(token, 10);
});

// GET /health
app.get("/health", async () => ({ ok: true, ts: Date.now() }));

// ─── Start ────────────────────────────────────────────────────────────────────

export async function startApi() {
  await app.listen({ port: PORT, host: "0.0.0.0" });
  console.log(`[api] listening on http://0.0.0.0:${PORT}`);
}
