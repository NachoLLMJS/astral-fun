# 02 — Arquitectura Técnica

## Monorepo

```text
packages/contracts/   Solidity + Foundry
apps/web/             Next.js frontend
apps/backend/         API + keeper
```

## Contratos principales

### Bonding.sol

Contrato central y state machine.

Responsabilidades:
- lifecycle Curve → Graduating → Graduated,
- graduación inline cuando una compra cruza threshold,
- freeze trading en Graduating,
- finalizeGraduation permissionless,
- mantener perp position viva post-graduation,
- bilateralPause,
- pausa por asset class,
- ownership de Pair/Router via BONDING_ROLE.

### Zap.sol

Entry point para usuarios.

Responsabilidades:
- acepta USDC,
- deduce fee 1%,
- envía 0.85% protocol + 0.15% creator,
- llama Bonding,
- deadline en buys/sells,
- permit en try/catch,
- MIN_USDC_AMOUNT neto.

### Router.sol

Matemática pura bonding curve.

- x * y = k.
- previewBuy.
- previewSell.
- computeBuy / computeSell.
- sin side effects.

### Pair.sol

Estado por token:
- tokenReserve,
- usdcRealRaised,
- virtualUsdcReserve,
- perpPositionId,
- state,
- creatorAddress,
- underlyingAsset,
- direction,
- leverage.

### Factory.sol

Crea Pair + Token vía EIP-1167 proxies.

- setRouter una sola vez.
- registry token → pair.
- pair → token.
- token → creator.
- enforce vanity suffix.

### Token.sol

ERC-20 fixed supply:
- 1B tokens.
- minted al Pair.
- EIP-2612 permit.
- Bonding puede burn de unsold supply.

### FeeVault.sol

PUSH model.

- nunca pull.
- tracks protocol accrued.
- tracks creator accrued por token.
- invariant balance >= accrued totals.

### LPLock.sol

LP lock permanente.

- recibe Pancake V2 LP.
- no withdraw en v1.
- allowlist add-only.

### PerpAdapter.sol

Capa aislada para external perpetuals engine.

Funciones mínimas:
- openPosition
- closePosition
- withdrawPartialCollateral
- addCollateral
- getMarginRatio
- canOpenPositions

### InsuranceFund.sol

Liquidation protection.

- recibe 0.10% de buys desde protocol share.
- topUpMargin por owner/keeper.
- emergency drain con 7-day timelock.

## Integraciones externas BSC

| Contrato | Dirección |
|---|---|
| Perp engine Trading | `0x1b6f2d3844c6ae7d56ceb3c3643b9060ba28feb0` |
| PancakeSwap V2 Router | `0x10ED43C718714eb63d5aA57B78B54704E256024E` |
| PancakeSwap V2 Factory | `0xcA143Ce32Fe78f1f7019d7d551a6402fC5350c73` |
| PancakeSwap V3 Router | `0x13f4EA83D0bd40E75C8222255bc855a974568Dd4` |
| USDC BSC | `0x8ac76a51cc950d9822d68b83fe1ad97b32cd580d` |
| WBNB | `0xbb4CdB9CBd36B01bD1cBaEBF2De08d9173bc095c` |
| Chainlink BNB/USD | `0x0567F2323251f0Aab15c8dFb1967E4e8A7D42aeE` |
| Pyth BNB/USD | `0xa5741d6fdda2d0646a845eab57c90900b8bcbb2b` |
