# 05 — Frontend Spec

## Página `/`

Home con lista de tokens activos.

Filtros:
- underlying asset,
- LONG/SHORT,
- leverage,
- newest,
- most volume,
- market cap,
- 24h change.

Cards:
- token name,
- image,
- underlying,
- direction,
- leverage,
- current price,
- 24h change,
- market cap,
- holders,
- graduation progress.

## Página `/launch`

Crear token.

Campos:
- name,
- symbol,
- image,
- description,
- underlying asset,
- direction LONG/SHORT,
- leverage 1x/1.5x,
- seed buy amount,
- minMarkPrice,
- maxMarkPrice.

Debe mostrar:
- creation fee 0.01 BNB,
- minimum seed buy $20,
- fee split,
- opening price preview,
- risk disclaimer.

## Página `/token/[address]`

Debe mostrar:
- token chart,
- underlying overlay,
- buy/sell panel,
- token info,
- perp-backed badge,
- creator 0.15% fee share,
- graduation progress,
- holders,
- active market state.

## Post-graduation UI

Debe mostrar explícitamente:
- bonding curve sigue activa,
- PancakeSwap V2 está activo en paralelo,
- perp backing sigue vivo,
- price deviation bonding vs V2,
- risk/monitoring status.

## Key UI rule

El label `backed by Perp backing` siempre visible.
