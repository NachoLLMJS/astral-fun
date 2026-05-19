import {
  createPublicClient, http, decodeEventLog, toEventHash, parseAbi,
  type Address, type Log,
} from "viem";
import { RPC_URL, ADDRESSES, POLL_BLOCK_BATCH } from "./config.js";
import { stmts } from "./db.js";
import { PairABI, TokenABI } from "./abis.js";

// ─── viem client ─────────────────────────────────────────────────────────────

export const client = createPublicClient({ transport: http(RPC_URL) });

// ─── ABI (full, for decodeEventLog) ──────────────────────────────────────────

const BONDING_ABI = parseAbi([
  "event TokenLaunched(address indexed token, address indexed pair, address indexed creator)",
  "event Buy(address indexed token, address indexed buyer, uint256 usdcIn, uint256 tokensOut)",
  "event Sell(address indexed token, address indexed seller, uint256 tokensIn, uint256 usdcOut)",
  "event GraduationTriggered(address indexed token)",
  "event GraduationFinalized(address indexed token, address lpPair, uint256 lpAmount)",
]);

const TRANSFER_ABI = parseAbi([
  "event Transfer(address indexed from, address indexed to, uint256 value)",
]);

const TRANSFER_TOPIC = toEventHash("event Transfer(address indexed from, address indexed to, uint256 value)");

const TOPIC: Record<string, `0x${string}`> = {
  TokenLaunched:       toEventHash("event TokenLaunched(address indexed token, address indexed pair, address indexed creator)"),
  Buy:                 toEventHash("event Buy(address indexed token, address indexed buyer, uint256 usdcIn, uint256 tokensOut)"),
  Sell:                toEventHash("event Sell(address indexed token, address indexed seller, uint256 tokensIn, uint256 usdcOut)"),
  GraduationTriggered: toEventHash("event GraduationTriggered(address indexed token)"),
  GraduationFinalized: toEventHash("event GraduationFinalized(address indexed token, address lpPair, uint256 lpAmount)"),
};

function eventName(log: Log): string | null {
  for (const [name, hash] of Object.entries(TOPIC)) {
    if (log.topics[0] === hash) return name;
  }
  return null;
}

// ─── On-chain reads ───────────────────────────────────────────────────────────

async function enrichToken(token: Address, pair: Address) {
  try {
    const [name, symbol, direction, leverageTenths, underlyingAsset] =
      await Promise.all([
        client.readContract({ address: token, abi: TokenABI, functionName: "name" }),
        client.readContract({ address: token, abi: TokenABI, functionName: "symbol" }),
        client.readContract({ address: pair,  abi: PairABI,  functionName: "direction" }),
        client.readContract({ address: pair,  abi: PairABI,  functionName: "leverageTenths" }),
        client.readContract({ address: pair,  abi: PairABI,  functionName: "underlyingAsset" }),
      ]);

    stmts.updateTokenMeta({
      address:          token,
      name:             name as string,
      symbol:           symbol as string,
      direction:        (direction as number) === 0 ? "LONG" : "SHORT",
      leverage_tenths:  leverageTenths as number,
      underlying_asset: underlyingAsset as string,
    });
  } catch (e) {
    console.warn(`[indexer] enrichToken failed for ${token}:`, e);
  }
}

async function refreshReserves(token: Address, pair: Address) {
  try {
    const [usdcReserve, tokenReserve, currentPrice] = await Promise.all([
      client.readContract({ address: pair, abi: PairABI, functionName: "usdcReserve" }),
      client.readContract({ address: pair, abi: PairABI, functionName: "tokenReserve" }),
      client.readContract({ address: pair, abi: PairABI, functionName: "currentPrice" }),
    ]);
    stmts.updateReserves({
      address:       token,
      usdc_reserve:  (usdcReserve  as bigint).toString(),
      token_reserve: (tokenReserve as bigint).toString(),
      current_price: (currentPrice as bigint).toString(),
    });
  } catch (e) {
    console.warn(`[indexer] refreshReserves failed for ${token}:`, e);
  }
}

// ─── Block timestamp cache ────────────────────────────────────────────────────

const tsCache = new Map<bigint, number>();

async function getBlockTs(blockNumber: bigint): Promise<number> {
  const cached = tsCache.get(blockNumber);
  if (cached !== undefined) return cached;
  const block = await client.getBlock({ blockNumber });
  const ts = Number(block.timestamp);
  tsCache.set(blockNumber, ts);
  if (tsCache.size > 500) tsCache.delete([...tsCache.keys()][0]);
  return ts;
}

// ─── Event handlers ───────────────────────────────────────────────────────────

function onTokenLaunched(token: Address, pair: Address, creator: Address, blockNumber: bigint, ts: number) {
  stmts.upsertToken({ address: token, pair_address: pair, creator, launched_block: Number(blockNumber), launched_at: ts });
  console.log(`[indexer] TokenLaunched ${token}`);
  enrichToken(token, pair).catch(() => null);
}

function onBuy(token: Address, buyer: Address, usdcIn: bigint, tokensOut: bigint, blockNumber: bigint, ts: number, txHash: string) {
  const price = tokensOut > 0n ? (usdcIn * 10n ** 18n) / tokensOut : 0n;
  stmts.insertTrade({ token, type: "buy", trader: buyer, usdc_amount: usdcIn.toString(), token_amount: tokensOut.toString(), price_e18: price.toString(), tx_hash: txHash, block_number: Number(blockNumber), timestamp: ts });
  const row = stmts.getToken(token);
  if (row) refreshReserves(token, row.pair_address as Address).catch(() => null);
}

function onSell(token: Address, seller: Address, tokensIn: bigint, usdcOut: bigint, blockNumber: bigint, ts: number, txHash: string) {
  const price = tokensIn > 0n ? (usdcOut * 10n ** 18n) / tokensIn : 0n;
  stmts.insertTrade({ token, type: "sell", trader: seller, usdc_amount: usdcOut.toString(), token_amount: tokensIn.toString(), price_e18: price.toString(), tx_hash: txHash, block_number: Number(blockNumber), timestamp: ts });
  const row = stmts.getToken(token);
  if (row) refreshReserves(token, row.pair_address as Address).catch(() => null);
}

// ─── Transfer event processing ────────────────────────────────────────────────

async function processTransfers(fromBlock: bigint, toBlock: bigint) {
  const tokens = stmts.listTokens();
  if (tokens.length === 0) return;

  const addresses = tokens.map(t => t.address as Address);

  // Fetch Transfer events for all known token contracts at once
  const logs = await client.getLogs({
    address: addresses,
    event: {
      type: "event",
      name: "Transfer",
      inputs: [
        { name: "from",  type: "address", indexed: true  },
        { name: "to",    type: "address", indexed: true  },
        { name: "value", type: "uint256", indexed: false },
      ],
    },
    fromBlock,
    toBlock,
  });

  logs.sort((a, b) =>
    Number(a.blockNumber! - b.blockNumber!) || Number(a.logIndex! - b.logIndex!)
  );

  for (const log of logs) {
    if (log.topics[0] !== TRANSFER_TOPIC) continue;
    try {
      const { args } = decodeEventLog({
        abi: TRANSFER_ABI,
        eventName: "Transfer",
        topics: log.topics as [`0x${string}`, ...`0x${string}`[]],
        data: log.data,
      }) as { args: { from: Address; to: Address; value: bigint } };

      // log.address is the token contract that emitted this event
      stmts.applyTransfer(log.address, args.from, args.to, args.value.toString());
    } catch (e) {
      console.warn("[indexer] Transfer decode error:", e);
    }
  }
}

// ─── Log processing ───────────────────────────────────────────────────────────

async function processLogs(fromBlock: bigint, toBlock: bigint) {
  const logs = await client.getLogs({
    address: ADDRESSES.bonding as Address,
    fromBlock,
    toBlock,
  });

  logs.sort((a, b) =>
    Number(a.blockNumber! - b.blockNumber!) || Number(a.logIndex! - b.logIndex!)
  );

  for (const log of logs) {
    const name = eventName(log);
    if (!name) continue;

    const bn = log.blockNumber!;
    const ts = await getBlockTs(bn);
    const hash = log.transactionHash ?? "0x";

    try {
      const { args } = decodeEventLog({ abi: BONDING_ABI, eventName: name as never, topics: log.topics as [`0x${string}`, ...`0x${string}`[]], data: log.data }) as { args: Record<string, unknown> };

      if (name === "TokenLaunched") {
        onTokenLaunched(args.token as Address, args.pair as Address, args.creator as Address, bn, ts);
      } else if (name === "Buy") {
        onBuy(args.token as Address, args.buyer as Address, args.usdcIn as bigint, args.tokensOut as bigint, bn, ts, hash);
      } else if (name === "Sell") {
        onSell(args.token as Address, args.seller as Address, args.tokensIn as bigint, args.usdcOut as bigint, bn, ts, hash);
      } else if (name === "GraduationTriggered") {
        stmts.updateState({ state: "GRADUATING", address: args.token as string });
        console.log(`[indexer] GraduationTriggered ${args.token}`);
      } else if (name === "GraduationFinalized") {
        stmts.updateGraduated({ address: args.token as string, graduated_at: ts, lp_pair: args.lpPair as string });
        console.log(`[indexer] GraduationFinalized ${args.token}`);
      }
    } catch (e) {
      console.warn(`[indexer] decode error (${name}):`, e);
    }
  }
}

// ─── Main loop ────────────────────────────────────────────────────────────────

export async function startIndexer() {
  console.log(`[indexer] RPC: ${RPC_URL}`);
  console.log(`[indexer] Bonding: ${ADDRESSES.bonding}`);

  const cursor = stmts.getCursor();
  let fromBlock = cursor ? BigInt(cursor) + 1n : 0n;

  const sleep = (ms: number) => new Promise(r => setTimeout(r, ms));

  while (true) {
    try {
      const latest = await client.getBlockNumber();

      if (fromBlock <= latest) {
        const to = fromBlock + POLL_BLOCK_BATCH - 1n < latest
          ? fromBlock + POLL_BLOCK_BATCH - 1n
          : latest;

        await Promise.all([
          processLogs(fromBlock, to),
          processTransfers(fromBlock, to),
        ]);
        fromBlock = to + 1n;
        stmts.setCursor(to.toString());
      } else {
        await sleep(3_000);
      }
    } catch (e) {
      console.error("[indexer] tick error:", e);
      await sleep(5_000);
    }
  }
}
