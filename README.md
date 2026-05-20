# Astral.fun

> A meme token launchpad on BNB Chain where every token is backed by a **real perpetual futures position** — so its price tracks a real-world asset (BNB, ETH, BTC, TSLA, NVDA, Gold...) even without trading activity.

---

## The Problem with Meme Launchpads

Existing launchpads (pump.fun, four.meme) create tokens with zero intrinsic value. Price is driven purely by speculation — the moment hype dies, the token collapses.

**Astral.fun changes this.** Every token launched is cryptographically linked to a real perpetual futures position on a DEX. The bonding curve price tracks the Chainlink oracle price of the underlying asset. A meme token can now carry directional exposure to real-world markets.

---

## How It Works

### 1. Launch

A user launches a token by choosing:
- A **name and symbol** (e.g. `BullBNB`)
- An **underlying asset**: BNB, ETH, BTC, SOL, NVDA, TSLA, AAPL, Gold, or Silver
- A **direction**: LONG or SHORT
- A **leverage**: 1x or 1.5x (conservative by design)
- An optional **seed buy** (min $20 USDC)

On launch, the protocol deploys a new ERC-20 token via EIP-1167 proxy (1B fixed supply), opens a perpetual futures position on Aster DEX, and starts the bonding curve in **CURVE** state.

### 2. Trading on the Bonding Curve

The curve follows `x * y = k`. Users buy and sell the token directly against USDC through `Zap.sol`, which applies a **1% fee** (0.85% protocol + 0.15% creator) before routing to the curve. Price on the curve reflects the real-time Chainlink oracle price of the underlying asset.

### 3. Graduation

When cumulative real USDC raised crosses **$12,000**, the token graduates:

1. State transitions `CURVE → GRADUATING` — trading is frozen instantly
2. A Chainlink oracle snapshot is taken
3. `finalizeGraduation` is called (permissionless — anyone can trigger it):
   - Unsold curve supply is **burned**
   - $12,000 USDC seeds a **PancakeSwap V2 LP** — LP tokens are permanently locked
   - The perp position **stays open** — it does not close on graduation
4. State becomes `GRADUATED`

Post-graduation, both the bonding curve **and** PancakeSwap V2 are active simultaneously. The token now has two price sources.

### 4. Keeper

An automated keeper bot runs continuously:
- **Auto-graduation**: detects GRADUATING tokens → reads Chainlink oracle → calls `finalizeGraduation()`
- **Margin monitoring**: checks `AsterAdapter.getMarginRatio()` for all live perp positions → if margin drops below threshold, calls `InsuranceFund.topUp()` to prevent liquidation

---

## Token Lifecycle

```
                    ┌──────────────────────────────────────────────┐
                    │                   CURVE                       │
                    │                                               │
                    │  buy()  ✓   sell()  ✓                        │
                    │  x*y=k bonding curve active                   │
                    │  perp position open on Aster DEX              │
                    │  Chainlink oracle tracks price                 │
                    └──────────────────┬────────────────────────────┘
                                       │  buy() crosses $12,000 threshold
                                       ▼
                    ┌──────────────────────────────────────────────┐
                    │               GRADUATING                      │
                    │                                               │
                    │  buy()  ✗   sell()  ✗   (frozen)            │
                    │  keeper reads oracle                          │
                    │  → burns unsold supply                        │
                    │  → seeds PancakeSwap V2 LP                   │
                    │  → locks LP tokens permanently                │
                    │  → perp position stays open                   │
                    └──────────────────┬────────────────────────────┘
                                       │
                                       ▼
                    ┌──────────────────────────────────────────────┐
                    │               GRADUATED                       │
                    │                                               │
                    │  bonding curve  ✓  still active              │
                    │  PancakeSwap V2 ✓  parallel market           │
                    │  perp position  ✓  still open                │
                    │  dual price display (curve vs V2)             │
                    └──────────────────────────────────────────────┘
```

---

## Architecture

```
astral-fun/
├── packages/
│   └── contracts/              Solidity + Foundry
│       └── src/
│           ├── Bonding.sol         Central state machine
│           ├── Router.sol          AMM math (x*y=k), pure functions
│           ├── Pair.sol            Per-token state isolation
│           ├── Factory.sol         EIP-1167 proxy deployer
│           ├── Zap.sol             User entry point + fee routing
│           ├── Token.sol           ERC-20 + EIP-2612 permit
│           ├── FeeVault.sol        Fee accounting (creator / protocol)
│           ├── InsuranceFund.sol   Margin top-up for keeper
│           ├── AsterAdapter.sol    Perpetuals DEX adapter (swappable)
│           └── LPLock.sol          Permanent LP lock post-graduation
│
├── apps/
│   ├── backend/                Node.js + TypeScript
│   │   └── src/
│   │       ├── indexer.ts          On-chain event listener (RPC polling)
│   │       ├── api.ts              REST API server
│   │       ├── keeper.ts           Auto-graduation + margin monitoring
│   │       ├── db.ts               SQLite state store
│   │       └── config.ts           Addresses + constants
│   │
│   └── web/                    Next.js 14 + wagmi + viem + Tailwind
│       └── app/
│           ├── page.tsx            Token feed (price, mcap, 24h, progress)
│           ├── launch/             Token creation form
│           └── token/[addr]/       Token detail (chart, holders, trades)
│
└── docs/                       Full technical specification (6 documents)
```

---

## Smart Contracts

### `Bonding.sol` — Central State Machine

The most critical contract. It owns the full token lifecycle and is the only contract authorized to call `Router` via `BONDING_ROLE`.

Key design decisions:
- Graduation is triggered **only** by a buy that crosses the $12,000 threshold. It cannot be triggered by sells, oracle price movements, or external calls like `pokeGraduate()`
- Anti-snipe: 3-block delay on first buy — any buy in blocks 0–2 reverts
- Bilateral pause (owner-only), optionally scoped to a specific asset class
- Post-graduation: bonding curve buy/sell **remain active**. The perp position is NOT closed. Graduation adds a second market, it doesn't replace the first.

```
Key constants:
  GRADUATION_THRESHOLD  =  $12,000 USDC
  VIRTUAL_USDC_SEED     =   $3,000 USDC
  MIN_USDC_AMOUNT       =      $10 USDC (net)
  MIN_SEED_USDC         =      $20 USDC
  CREATION_FEE_BNB      =    0.01 BNB
  ORACLE_STALENESS      =    1 hour
```

### `Router.sol` — Bonding Curve Math

Pure functions, zero side effects. Implements `x * y = k`:
- `previewBuy(usdcIn)` → tokens out (read-only quote)
- `previewSell(tokensIn)` → USDC out (read-only quote)
- `computeBuy` / `computeSell` → called by Bonding during execution

### `Zap.sol` — User Entry Point

The only contract users interact with directly:
- Accepts raw USDC, deducts 1% fee before routing
- Splits fee: 0.85% protocol + 0.15% creator
- Supports EIP-2612 `permit` (in `try/catch` — falls back to standard approve)
- Enforces `deadline` on all transactions
- Routes net USDC to Bonding

### `Factory.sol` — EIP-1167 Proxy Deployer

- Creates `Pair` + `Token` as EIP-1167 minimal proxies — gas-efficient clones
- Maintains registry: `token → pair`, `pair → token`, `token → creator`
- Enforces vanity address suffix: token contract address must end in 5 zero hex digits

### `AsterAdapter.sol` — Swappable Perp Bridge

- Adapter pattern for the perpetuals DEX — the rest of the system has no direct dependency on any specific perp protocol
- `openPosition(asset, direction, leverage, collateral)`
- `getMarginRatio(positionId)` — queried by keeper for health monitoring
- Replace this contract to integrate any ApolloX-compatible perp engine

### `InsuranceFund.sol` — Margin Safety Net

- Accumulates 0.10% of all buy volume (taken from the protocol's 0.85% share)
- Keeper calls `topUp(positionId)` when `getMarginRatio()` drops below `MIN_MARGIN_RATIO`
- Prevents perp position liquidation, which would decouple the token price from its underlying

### `LPLock.sol` — Permanent LP Lock

- Receives PancakeSwap V2 LP tokens at graduation
- No withdrawal function — LP is locked permanently by design

---

## Economic Parameters

| Parameter | Value |
|---|---|
| Token supply | 1,000,000,000 |
| Bonding curve allocation | 750,000,000 (75%) |
| LP allocation (post-graduation) | 250,000,000 (25%) |
| Virtual USDC seed (curve init) | $3,000 |
| Graduation threshold | $12,000 real USDC raised |
| Creation fee | 0.01 BNB |
| Trading fee | 1% of gross USDC |
| → Protocol share | 0.85% |
| → Creator share | 0.15% |
| → Insurance fund | 0.10% (from protocol share) |
| Minimum buy | $10 USDC net |
| Minimum seed buy | $20 USDC |
| Available leverage | 1x, 1.5x |
| Anti-snipe delay | 3 blocks |
| LP lock | Permanent |
| Vanity suffix requirement | 5 trailing zero hex digits |

---

## Supported Assets

| Asset | Type | Primary Oracle | Perp Market |
|---|---|---|---|
| BNB | Crypto | Chainlink BNB/USD + Pyth | BNB-USDC |
| ETH | Crypto | Chainlink ETH/USD + Pyth | ETH-USDC |
| BTC | Crypto | Chainlink BTC/USD + Pyth | BTC-USDC |
| SOL | Crypto | Chainlink SOL/USD + Pyth | SOL-USDC |
| NVDA | Stock | Chainlink NVDA/USD | NVDA-USDC |
| TSLA | Stock | Chainlink TSLA/USD | TSLA-USDC |
| AAPL | Stock | Chainlink AAPL/USD | AAPL-USDC |
| Gold | Commodity | Chainlink XAU/USD | XAUUSDT |
| Silver | Commodity | Chainlink XAG/USD | XAGUSDT |

Oracle staleness threshold: **1 hour**. Any stale oracle reading causes the transaction to revert.

---

## Backend — Indexer, API, Keeper

### Indexer

Listens for on-chain events via RPC polling and persists state to SQLite:

| Event | Action |
|---|---|
| `TokenLaunched` | Creates token record |
| `Buy` / `Sell` | Records trade, updates price, recalculates 24h change |
| `GraduationTriggered` | Updates state to GRADUATING |
| `GraduationFinalized` | Updates state to GRADUATED, records LP address |
| `Transfer` | Updates holder balances |

### REST API

| Endpoint | Description |
|---|---|
| `GET /tokens` | All tokens with price, market cap, volume, 24h change |
| `GET /tokens/:addr` | Single token full detail |
| `GET /tokens/:addr/holders` | Top holders with balance percentages |
| `GET /tokens/:addr/trades` | Full trade history |

### Keeper

Two autonomous jobs running on a timer:

**Auto-graduation**
1. Finds all tokens in GRADUATING state
2. Reads Chainlink oracle for the token's underlying asset
3. Calls `finalizeGraduation()` on-chain with the oracle price
4. Backend updates state on confirmation

**Margin monitoring**
1. Reads `AsterAdapter.getMarginRatio()` for every GRADUATED token's perp position
2. If ratio falls below `MIN_MARGIN_RATIO`, calls `InsuranceFund.topUp(positionId)`
3. Logs health status for every position on each cycle

Keeper runs in monitoring-only mode if `KEEPER_PRIVATE_KEY` is not set.

---

## Frontend

Next.js 14 + TypeScript + wagmi/viem + Tailwind CSS.

### Token Feed (`/`)
- Live list of all launched tokens sorted by recent activity
- Per-token card: price, market cap, underlying asset badge, direction (LONG/SHORT), 24h change, graduation progress bar
- Filters by asset class and lifecycle state

### Launch Form (`/launch`)
- Asset picker with icons (BNB, ETH, BTC, SOL, stocks, commodities)
- Direction toggle: LONG / SHORT
- Leverage selector: 1x / 1.5x
- Seed buy amount input with real-time cost preview
- 0.01 BNB creation fee display

### Token Page (`/token/[addr]`)
- Real-time bonding curve price chart
- Trade history chart (price over time)
- Top holders list with percentage ownership
- Live metrics: price, market cap, volume, graduation progress
- Post-graduation: dual price display (bonding curve vs PancakeSwap V2) + deviation badge + perp margin health bar
- Animated graduation progress bar while keeper is finalizing — no manual button required

---

## Tech Stack

| Layer | Technology |
|---|---|
| Smart contracts | Solidity 0.8.20 + Foundry |
| Chain | BNB Chain mainnet (Chain ID 56) |
| Frontend | Next.js 14 + TypeScript + wagmi + viem + Tailwind CSS |
| Backend / Keeper | Node.js + TypeScript (tsx) |
| Database | SQLite (better-sqlite3) |
| AMM | Custom constant product x*y=k |
| Perpetuals | AsterAdapter (ApolloX-compatible, swappable) |
| LP | PancakeSwap V2 |
| Oracles | Chainlink (primary) + Pyth (secondary) |
| Local dev chain | Anvil + MockChainlink feed |
| Contract testing | Foundry (forge test) |

---

## Local Development

### Prerequisites

- [Foundry](https://getfoundry.sh/)
- Node.js 18+
- pnpm

### 1. Install dependencies

```bash
pnpm install
```

### 2. Start local chain

```bash
anvil
```

### 3. Deploy contracts

```bash
cd packages/contracts
forge script script/DeployLocal.s.sol --rpc-url http://127.0.0.1:8545 --broadcast
```

Copy the deployed addresses from the output into `apps/backend/.env`.

### 4. Configure backend

```bash
cd apps/backend
cp .env.example .env
# Fill in contract addresses from deploy output
```

### 5. Start backend

```bash
npx tsx src/index.ts
```

### 6. Start frontend

```bash
cd apps/web
pnpm dev
```

Open [http://localhost:3000](http://localhost:3000).

---

## Documentation

The `docs/` folder contains the full technical specification:

| Document | Contents |
|---|---|
| `00_BRIEF_EJECUTIVO.md` | Executive summary |
| `01_ESPECIFICACION_PRODUCTO.md` | Product spec, lifecycle, economic parameters |
| `02_ARQUITECTURA_TECNICA.md` | Contract architecture, backend, frontend, data flow |
| `03_SEGURIDAD_E_INVARIANTES.md` | Security model, risks, oracle design, invariants |
| `04_PLAN_IMPLEMENTACION.md` | Phased implementation plan |
| `05_FRONTEND_SPEC.md` | Frontend pages and component spec |

---

## Roadmap

- [x] Full smart contract suite (Bonding, Router, Pair, Factory, Zap, Token, FeeVault, InsuranceFund, AsterAdapter, LPLock)
- [x] Foundry test suite + local deploy on Anvil
- [x] Backend indexer (all events, SQLite, 24h change calculation)
- [x] REST API (tokens, holders, trades)
- [x] Keeper (auto-graduation + margin monitoring)
- [x] Frontend (token feed, launch form, token page, post-graduation dual price)
- [ ] Deploy to BSC Testnet with real Chainlink feeds
- [ ] Security audit
- [ ] BSC Mainnet deploy + BscScan verification
- [ ] Real AsterAdapter pointing to ApolloX mainnet
- [ ] Multisig owner (Safe)
- [ ] `$ASTRAL` token launch (3% tax fee → protocol treasury)

---

## License

MIT
