# 03 — Seguridad e Invariantes

## Principios no negociables

1. Protección de usuario por encima de todo.
2. Simplicidad antes que diseño clever.
3. Parámetros críticos inmutables o protegidos por governance + timelock.
4. Creador sin control económico.
5. Leverage máximo 1.5x en v1.
6. Per-token isolation absoluta.

## Nunca hacer

- No dar control de fees al creador.
- No agregar posición de varios tokens en una sola accounting pool.
- No graduar en sell.
- No graduar por llamada externa.
- No añadir withdraw a LPLock en v1.
- No saltarse mark price band en launch.
- No validar mínimos sobre gross USDC; siempre net USDC post-fee.
- No usar PancakeSwap V3 para LP de graduación.
- No cerrar la posición Perp engine en la graduación normal.
- No permitir LP seed a precio arbitrario.

## Siempre hacer

- deadline en buy/sell.
- bilateral pause antes de buy/sell.
- PerpAdapter.canOpenPositions antes de abrir posición.
- snapshot de estado antes de LP work.
- Ownable2StepUpgradeable.
- Monitoreo y risk coverage post-graduation.
- Slippage + first-block arbitrage protections.

## Roles

| Role | Holder | Capabilities |
|---|---|---|
| Owner | 3/5 multisig | upgrades, feeTo, pause, perp adapter address |
| BONDING_ROLE | Bonding.sol | protected Router/Pair calls |
| Locker | Bonding.sol | LPLock.recordLock |

## Invariantes

- FeeVault USDC balance >= totalAccruedProtocol + sum(totalAccruedCreator).
- LPLock locks[token].amount == LP balance real.
- InsuranceFund balance[token] > 0 para tokens activos.
- Pair usdcRealRaised <= USDC depositado en Perp engine.
- Si state == Graduated y backing es permanente, debe existir posición Perp engine activa salvo emergency-close explícito.

## Oráculos

- Primary: Chainlink.
- Staleness: revert si `updatedAt < block.timestamp - 3600`.
- Secondary: Pyth cuando aplique.
- Max deviation: 2%.
- Launch requiere `minMarkPrice` y `maxMarkPrice`.

## Tests mínimos

- create token.
- buy.
- sell.
- graduate.
- buy exactamente en threshold.
- buy mínimo $10 neto.
- anti-snipe bloquea block 0.
- invariants x*y >= k.
- supply <= 750M vendidos por curve.
- fee math exacta.
- graduation no cierra perp position.
- partial collateral withdrawal para LP.
- graduated mantiene buy/sell.
- fork BSC con Pancake V2.
- bot de arbitraje post-graduation.
- coverage >95%.
