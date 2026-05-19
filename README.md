# Astral.fun

Astral.fun es un launchpad de meme tokens en BNB Chain donde cada token ERC-20 está respaldado por una posición real de perpetual futures en external perpetuals engine.

One-liner:
> Anyone can launch an ERC-20 meme token whose price is backed by a real perpetual futures position on external perpetuals engine, so the token price moves with the underlying asset even without trading activity.

## Tesis

Los launchpads actuales de meme tokens en BNB Chain crean tokens sin valor intrínseco. Astral.fun cambia esto: cada token lanzado queda vinculado a un activo subyacente como BNB, ETH, BTC, SOL, NVDA, TSLA, AAPL, Gold o Silver, con dirección LONG/SHORT y leverage conservador de 1x o 1.5x.

Ejemplo:
- `BullBNB LONG 1.5x` representa una posición BNB-USDC en external perpetuals engine.
- El token se compra/vende en bonding curve.
- Al graduarse, añade liquidez en PancakeSwap V2, pero la posición perp sigue viva.

## Estructura

```text
astralfun/
  README.md
  docs/
  pitch/
  architecture/
  research/
  mvp/
  packages/contracts/
  apps/web/
  apps/backend/
  assets/
```

## Documentos principales

- `docs/00_BRIEF_EJECUTIVO.md` — resumen para socio/equipo.
- `docs/01_ESPECIFICACION_PRODUCTO.md` — producto, lifecycle y parámetros.
- `docs/02_ARQUITECTURA_TECNICA.md` — contratos, backend, frontend y flujo.
- `docs/03_SEGURIDAD_E_INVARIANTES.md` — riesgos, roles, oráculos y tests.
- `docs/04_PLAN_IMPLEMENTACION.md` — orden de implementación por fases.
- `docs/05_FRONTEND_SPEC.md` — páginas y componentes de UI.
- `pitch/PITCH_DECK_OUTLINE.md` — estructura de pitch.
- `pitch/DEMO_SCRIPT_2_MIN.md` — guion demo.

## Estado actual — MVP local funcional

### ✅ Completado

**Contratos (Solidity + Foundry)**
- `Token.sol` — ERC-20 fixed supply con Transfer events
- `Factory.sol` + `Pair.sol` — por-token isolation, lifecycle state machine
- `BondingCurve / Router.sol` — buy/sell AMM, previewBuy/Sell
- `Zap.sol` — entry point con permit + fee deduction
- `FeeVault.sol` — fee accounting creator/protocol
- `InsuranceFund.sol` — keeper top-up hooks
- `AsterAdapter.sol` — mock perpetuals adapter (getMarginRatio, openPosition)
- `MockChainlink.sol` — feed de precio local con refresh script
- Deploy local completo en Anvil (`DeployLocal.s.sol`)

**Backend (Node.js + TypeScript)**
- Indexer on-chain: TokenLaunched, Buy, Sell, GraduationTriggered, GraduationFinalized, Transfer
- API REST: `/tokens`, `/tokens/:addr`, `/tokens/:addr/holders`, `/tokens/:addr/trades`
- Keeper automático: detecta GRADUATING → lee oracle → llama `finalizeGraduation`
- Keeper margin monitoring: detecta margin ratio bajo → top-up InsuranceFund
- Cálculo de 24h change desde historial de trades

**Frontend (Next.js + wagmi/viem)**
- Home: lista de tokens con price, market cap, progress bar, 24h change badge
- Launch form: nombre, símbolo, subyacente, LONG/SHORT, leverage, seed buy
- Token page: bonding curve chart, price history chart, top holders, métricas
- Post-graduation: dual price (curve vs PancakeSwap V2), deviation badge, perp margin bar
- Graduation automática: barra animada mientras el keeper finaliza (sin botón manual)
- Soporte activos: BNB, BTC, ETH, NVDA, TSLA, AAPL + DEMO

### 🔲 Pendiente

**Paso 9 — Deploy BSC Testnet / Mainnet**
- `Deploy.s.sol` con Chainlink feeds reales de BSC
- Verificación en BscScan
- `KEEPER_PRIVATE_KEY` real con fondos BNB para gas
- `ASTER_ADAPTER_ADDRESS` apuntando a ApolloX/real perp engine
- Multisig owner (Safe)

**Paso 10 — Token $ASTRAL**
- Lanzar `$ASTRAL` en Four.meme (TaxToken 3% fee → treasury)
- Usar fee para financiar posiciones iniciales del protocolo

## Stack

- Contracts: Solidity + Foundry
- Chain: BNB Chain (Chain ID 56) / Anvil local (Chain ID 31337)
- Frontend: Next.js 14 + TypeScript + wagmi/viem + Tailwind
- Backend/Keeper: Node.js + TypeScript + tsx
- Perp adapter: AsterAdapter → ApolloX
- LP graduation: PancakeSwap V2
- Oracles: Chainlink (primary), MockChainlink (local dev)
