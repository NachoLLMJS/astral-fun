# 04 — Plan de Implementación

## ✅ Fase 0 — Setup
- Monorepo configurado (apps/web, apps/backend, packages/contracts)
- Foundry, Next.js, Node.js/tsx
- Env vars para RPC, keys y addresses

## ✅ Fase 1-2 — Contratos base
- Token.sol ERC-20 fixed supply + Transfer events
- Factory.sol + Pair.sol con lifecycle state machine (CURVE → GRADUATING → GRADUATED)
- Por-token isolation de storage y posición perp

## ✅ Fase 3 — Router / Bonding
- previewBuy / previewSell
- buy/sell AMM con virtual reserves
- threshold check en buy → _enterGraduating
- finalizeGraduation con LP seed + collateral split
- post-graduation bonding curve activa

## ✅ Fase 4 — AsterAdapter (PerpAdapter)
- AsterAdapter.sol mock con openPosition, getMarginRatio
- Integración con BondingCurve en finalizeGraduation

## ✅ Fase 5 — FeeVault + InsuranceFund
- FeeVault: accounting creator/protocol (PUSH)
- InsuranceFund: keeper top-up hooks
- LP permanentemente bloqueada en Pair

## ✅ Fase 6 — Zap
- Entry point UX con USDC flow
- Fee deduction (0.3% protocol + 0.15% creator)
- permit try/catch + deadlines

## ✅ Fase 7 — Backend
- Indexer: TokenLaunched, Buy, Sell, GraduationTriggered, GraduationFinalized, Transfer
- API REST: /tokens, /tokens/:addr, /holders, /trades
- Cálculo 24h change desde historial
- Keeper: auto-graduación (GRADUATING → finalizeGraduation) + margin monitoring

## ✅ Fase 8 — Frontend MVP
- Home: lista tokens, price, market cap, progress bar, 24h change
- Launch form: activo, LONG/SHORT, leverage, seed buy
- Token page: bonding curve chart, price history, top holders
- Post-graduation: dual price (curve + PancakeSwap V2), deviation badge, margin bar
- Graduation automática con barra animada (sin botón manual)

## 🔲 Fase 9 — Deploy BSC Mainnet
- `Deploy.s.sol` con Chainlink feeds reales BSC
- Verificación BscScan para todos los contratos
- KEEPER_PRIVATE_KEY con fondos BNB reales
- ASTER_ADAPTER_ADDRESS → ApolloX real
- Multisig owner (Safe)
- Variables de entorno de producción (Railway backend + Vercel frontend)

## 🔲 Fase 10 — Token $ASTRAL + go-live
- Lanzar $ASTRAL en Four.meme: TaxToken 3% fee → treasury
- Treasury financia posiciones iniciales del protocolo
- Campaña de lanzamiento / demo pública
