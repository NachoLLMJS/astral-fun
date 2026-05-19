# 01 — Especificación de Producto

## Definición

Astral.fun permite lanzar tokens ERC-20 cuyo precio está respaldado por posiciones perp en external perpetuals engine.

## Chain

- BNB Chain / BSC mainnet.
- Chain ID: 56.
- Collateral: USDC BSC.

## Activos soportados

| Asset | Tipo | Perp market | Oracle primario | Oracle secundario |
|---|---|---|---|---|
| BNB | Crypto | BNB-USDC | Chainlink BNB/USD | Pyth |
| ETH | Crypto | ETH-USDC | Chainlink ETH/USD | Pyth |
| BTC | Crypto | BTC-USDC | Chainlink BTC/USD | Pyth |
| SOL | Crypto | SOL-USDC | Chainlink SOL/USD | Pyth |
| NVDA | Stock | NVDA-USDC | Chainlink NVDA/USD | — |
| TSLA | Stock | TSLA-USDC | Chainlink TSLA/USD | — |
| AAPL | Stock | AAPL-USDC | Chainlink AAPL/USD | — |
| Gold | Commodity | XAUUSDT | Chainlink XAU/USD | — |
| Silver | Commodity | XAGUSDT | Chainlink XAG/USD | — |

## Parámetros económicos

| Parámetro | Valor |
|---|---:|
| Supply por token | 1,000,000,000 |
| Curve reserve | 750,000,000 tokens |
| LP reserve | 250,000,000 tokens |
| Virtual USDC seed | $3,000 |
| Graduation threshold | $12,000 real USDC |
| Creation fee | 0.01 BNB |
| Trading fee | 1% USDC |
| Protocol share | 0.85% |
| Creator share | 0.15% |
| Insurance fund | 0.10% de buys, tomado del protocol share |
| Minimum buy | $10 USDC net |
| Minimum seed buy | $20 USDC |
| Leverage | 1x o 1.5x |
| Anti-snipe delay | 3 blocks |
| LP lock | Permanente |
| Vanity suffix | 5 trailing zero hex digits |

## Lifecycle

### CURVE

- buy(): sí.
- sell(): sí.
- Cada buy puede cruzar el threshold.

### GRADUATING

- buy(): no.
- sell(): no.
- Se congela trading y se toma snapshot:
  - tokensForLP,
  - usdcFromCurve,
  - unsoldBurned,
  - estado de posición Perp engine.

### GRADUATED

- No significa “solo V2”.
- La bonding curve sigue activa.
- PancakeSwap V2 existe en paralelo.
- Fees siguen aplicando.
- La posición perp sigue viva.

## Regla crítica de graduación

La graduación solo se dispara por una compra que cruza los $12,000 real USDC.
No se dispara por:
- sell,
- movimiento del subyacente,
- llamada externa tipo `pokeGraduate()`.

## Post-graduation arbitrage safeguards

Como después de graduarse coexisten bonding curve + PancakeSwap V2, hay superficie de arbitraje. v1 debe incluir:

1. LP seed pricing derivado del snapshot protegido.
2. Revert/clamp si el precio inicial V2 se desvía demasiado del precio bonding curve.
3. Protección first-block o first-N-block.
4. UI mostrando ambos precios y desviación.
5. Fork tests con bot de arbitraje.
6. Pausas selectivas si la desviación supera thresholds.
7. Emergency-close explícito, separado del flujo normal.
