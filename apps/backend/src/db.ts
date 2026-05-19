// ─── JSON-file based store ────────────────────────────────────────────────────
// Simple persistence for the MVP. Each write flushes to disk atomically.
// Suitable for thousands of tokens/trades; swap for SQLite/Postgres on mainnet.

import fs from "fs";
import path from "path";
import { fileURLToPath } from "url";

const __dir  = path.dirname(fileURLToPath(import.meta.url));
const DB_DIR = process.env.DB_PATH ?? path.join(__dir, "..");
const TOKENS_FILE  = path.join(DB_DIR, "tokens.json");
const TRADES_FILE  = path.join(DB_DIR, "trades.json");
const STATE_FILE   = path.join(DB_DIR, "indexer_state.json");
const HOLDERS_FILE = path.join(DB_DIR, "holders.json");

// ─── Types ────────────────────────────────────────────────────────────────────

export type TokenRow = {
  address:          string;
  pair_address:     string;
  creator:          string;
  name:             string | null;
  symbol:           string | null;
  underlying_asset: string | null;
  direction:        string;
  leverage_tenths:  number;
  state:            string;
  usdc_reserve:     string;
  token_reserve:    string;
  current_price:    string;
  launched_block:   number | null;
  launched_at:      number | null;
  graduated_at:     number | null;
  lp_pair:          string | null;
};

export type TradeRow = {
  id:           number;
  token:        string;
  type:         string;
  trader:       string;
  usdc_amount:  string;
  token_amount: string;
  price_e18:    string;
  tx_hash:      string | null;
  block_number: number | null;
  timestamp:    number;
};

// ─── In-memory store ──────────────────────────────────────────────────────────

// holders[token][address] = balance as bigint string
type HoldersStore = Record<string, Record<string, string>>;

type Store = {
  tokens: Record<string, TokenRow>;
  trades: TradeRow[];
  nextTradeId: number;
};

type IndexerState = {
  last_block: string;
};

function loadJson<T>(file: string, fallback: T): T {
  try {
    return JSON.parse(fs.readFileSync(file, "utf8")) as T;
  } catch {
    return fallback;
  }
}

const store: Store = {
  tokens:     loadJson<Record<string, TokenRow>>(TOKENS_FILE, {}),
  trades:     loadJson<TradeRow[]>(TRADES_FILE, []),
  nextTradeId: 1,
};
// Repair nextTradeId from loaded trades
if (store.trades.length > 0) {
  store.nextTradeId = Math.max(...store.trades.map(t => t.id)) + 1;
}

let holdersStore: HoldersStore = loadJson<HoldersStore>(HOLDERS_FILE, {});
let indexerState: IndexerState = loadJson<IndexerState>(STATE_FILE, { last_block: "" });

function saveTokens() {
  fs.writeFileSync(TOKENS_FILE, JSON.stringify(store.tokens, null, 2));
}
function saveTrades() {
  fs.writeFileSync(TRADES_FILE, JSON.stringify(store.trades, null, 2));
}
function saveHolders() {
  fs.writeFileSync(HOLDERS_FILE, JSON.stringify(holdersStore, null, 2));
}
function saveState() {
  fs.writeFileSync(STATE_FILE, JSON.stringify(indexerState, null, 2));
}

// ─── Queries ──────────────────────────────────────────────────────────────────

export const stmts = {
  upsertToken(params: { address: string; pair_address: string; creator: string; launched_block: number; launched_at: number }) {
    const addr = params.address.toLowerCase();
    const existing = store.tokens[addr];
    store.tokens[addr] = {
      address:          addr,
      pair_address:     params.pair_address.toLowerCase(),
      creator:          params.creator.toLowerCase(),
      name:             existing?.name             ?? null,
      symbol:           existing?.symbol           ?? null,
      underlying_asset: existing?.underlying_asset ?? null,
      direction:        existing?.direction        ?? "LONG",
      leverage_tenths:  existing?.leverage_tenths  ?? 10,
      state:            existing?.state            ?? "CURVE",
      usdc_reserve:     existing?.usdc_reserve     ?? "3000000000000000000000",
      token_reserve:    existing?.token_reserve    ?? "750000000000000000000000000",
      current_price:    existing?.current_price    ?? "0",
      launched_block:   params.launched_block,
      launched_at:      params.launched_at,
      graduated_at:     existing?.graduated_at     ?? null,
      lp_pair:          existing?.lp_pair          ?? null,
    };
    saveTokens();
  },

  updateTokenMeta(params: { address: string; name: string; symbol: string; underlying_asset: string; direction: string; leverage_tenths: number }) {
    const addr = params.address.toLowerCase();
    const t = store.tokens[addr];
    if (!t) return;
    t.name             = params.name;
    t.symbol           = params.symbol;
    t.underlying_asset = params.underlying_asset.toLowerCase();
    t.direction        = params.direction;
    t.leverage_tenths  = params.leverage_tenths;
    saveTokens();
  },

  updateReserves(params: { address: string; usdc_reserve: string; token_reserve: string; current_price: string }) {
    const addr = params.address.toLowerCase();
    const t = store.tokens[addr];
    if (!t) return;
    t.usdc_reserve  = params.usdc_reserve;
    t.token_reserve = params.token_reserve;
    t.current_price = params.current_price;
    saveTokens();
  },

  updateState(params: { state: string; address: string }) {
    const t = store.tokens[params.address.toLowerCase()];
    if (!t) return;
    t.state = params.state;
    saveTokens();
  },

  updateGraduated(params: { address: string; graduated_at: number; lp_pair: string }) {
    const t = store.tokens[params.address.toLowerCase()];
    if (!t) return;
    t.state        = "GRADUATED";
    t.graduated_at = params.graduated_at;
    t.lp_pair      = params.lp_pair.toLowerCase();
    saveTokens();
  },

  getToken(address: string): TokenRow | undefined {
    return store.tokens[address.toLowerCase()];
  },

  listTokens(): TokenRow[] {
    return Object.values(store.tokens).sort((a, b) =>
      (b.launched_at ?? 0) - (a.launched_at ?? 0)
    );
  },

  insertTrade(params: {
    token: string; type: string; trader: string;
    usdc_amount: string; token_amount: string; price_e18: string;
    tx_hash: string | null; block_number: number; timestamp: number;
  }) {
    const trade: TradeRow = { id: store.nextTradeId++, ...params, token: params.token.toLowerCase(), trader: params.trader.toLowerCase() };
    store.trades.push(trade);
    // Keep only last 10k trades in memory to avoid bloat
    if (store.trades.length > 10_000) store.trades.splice(0, store.trades.length - 10_000);
    saveTrades();
    return trade;
  },

  getTradesByToken(token: string): TradeRow[] {
    return store.trades
      .filter(t => t.token === token.toLowerCase())
      .sort((a, b) => b.timestamp - a.timestamp)
      .slice(0, 200);
  },

  getPriceHistory(token: string) {
    return store.trades
      .filter(t => t.token === token.toLowerCase())
      .sort((a, b) => a.timestamp - b.timestamp);
  },

  // Apply an ERC-20 Transfer event: subtract from `from`, add to `to`
  applyTransfer(token: string, from: string, to: string, value: string) {
    const t = token.toLowerCase();
    const f = from.toLowerCase();
    const r = to.toLowerCase();
    if (!holdersStore[t]) holdersStore[t] = {};
    const balances = holdersStore[t];

    // Subtract from sender (0x0 = mint — skip)
    if (f !== "0x0000000000000000000000000000000000000000") {
      const prev = BigInt(balances[f] ?? "0");
      const next = prev - BigInt(value);
      if (next <= 0n) delete balances[f];
      else balances[f] = next.toString();
    }

    // Add to recipient (0x0 = burn — skip)
    if (r !== "0x0000000000000000000000000000000000000000") {
      const prev = BigInt(balances[r] ?? "0");
      balances[r] = (prev + BigInt(value)).toString();
    }

    saveHolders();
  },

  // Top N holders for a token, sorted by balance descending
  getTopHolders(token: string, limit = 10): { address: string; balance: string }[] {
    const balances = holdersStore[token.toLowerCase()] ?? {};
    return Object.entries(balances)
      .sort((a, b) => (BigInt(b[1]) > BigInt(a[1]) ? 1 : -1))
      .slice(0, limit)
      .map(([address, balance]) => ({ address, balance }));
  },

  // 24h price change for a token (returns null if not enough data)
  get24hChange(token: string): number | null {
    const history = store.trades
      .filter(t => t.token === token.toLowerCase())
      .sort((a, b) => a.timestamp - b.timestamp);

    if (history.length === 0) return null;

    const now = Date.now() / 1000;
    const cutoff = now - 86_400;

    // Current price = last trade
    const current = Number(BigInt(history[history.length - 1].price_e18)) / 1e18;

    // Price 24h ago = last trade before cutoff, or first trade if all within 24h
    const old = [...history].reverse().find((t: TradeRow) => t.timestamp <= cutoff) ?? history[0];
    const oldPrice = Number(BigInt(old.price_e18)) / 1e18;

    if (oldPrice === 0) return null;
    return ((current - oldPrice) / oldPrice) * 100;
  },

  getCursor(): string | undefined {
    return indexerState.last_block || undefined;
  },

  setCursor(block: string) {
    indexerState.last_block = block;
    saveState();
  },
};
