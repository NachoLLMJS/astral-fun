# Pitch Deck Outline — Astral.fun

## Slide 1 — Title

Astral.fun
Tokens that move with the universe.

## Slide 2 — Problem

Meme launchpads crean tokens sin respaldo. El precio depende solo de hype, liquidez y early buyers. Cuando venden, los usuarios quedan expuestos a colapsos sin floor económico.

## Slide 3 — Solution

Astral.fun lanza meme tokens respaldados por posiciones perp reales en external perpetuals engine. Cada token puede seguir BNB, ETH, BTC, SOL, stocks o commodities con LONG/SHORT y leverage conservador.

## Slide 4 — Product Demo

1. El creador lanza `BullBNB 1.5x`.
2. Usuarios compran en bonding curve.
3. El protocolo abre posición Perp engine aislada.
4. El precio se mueve con BNB.
5. Al llegar a $12k, se añade PancakeSwap V2 LP.
6. El perp backing sigue activo.

## Slide 5 — Architecture

Factory → Token/Pair → Bonding/Router → PerpAdapter → FeeVault/InsuranceFund → LPLock/Pancake V2.

## Slide 6 — Economics

1% fee:
- 0.85% protocol,
- 0.15% creator,
- 0.10% del protocol share a InsuranceFund.

## Slide 7 — Why BNB Chain + Perp engine

BNB Chain tiene cultura meme/liquidez. Perp engine permite el backing perp. PancakeSwap V2 permite graduación con LP conocida y lock permanente.

## Slide 8 — Security

- per-token isolation,
- dual oracles,
- leverage max 1.5x,
- permanent LP lock,
- no creator control over economics,
- post-graduation arbitrage safeguards.

## Slide 9 — Roadmap

v1: launchpad + bonding + perp backing + graduation.
v2: auto top-up, richer analytics, more assets, advanced routing.

## Slide 10 — Close

Astral.fun makes meme tokens financially alive.
