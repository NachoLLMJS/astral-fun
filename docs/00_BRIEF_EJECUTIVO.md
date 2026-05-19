# 00 — Brief Ejecutivo Astral.fun

## Qué es

Astral.fun es un launchpad de meme tokens respaldados por posiciones de perpetual futures en external perpetuals engine sobre BNB Chain.

Cada creador puede lanzar un token ERC-20 con:
- nombre, símbolo, imagen y descripción,
- activo subyacente,
- dirección LONG o SHORT,
- leverage 1x o 1.5x,
- compra inicial mínima.

La parte económica crítica NO la decide el creador: fees, fee recipients, parámetros de protocolo, LP lock, oráculos y lifecycle quedan fijados por el protocolo.

## Problema

Los launchpads de meme coins actuales tienen tokens que solo dependen de hype/liquidez. Cuando los early buyers venden, el precio colapsa y los usuarios quedan expuestos a tokens sin respaldo.

## Solución

Astral.fun crea tokens cuyo precio está conectado a un activo real mediante una posición perp aislada por token. El token no es solo una meme coin; es una narrativa + exposición sintética a un subyacente.

Ejemplo:
- `BullBNB LONG 1.5x`: meme token respaldado por una posición BNB-USDC long 1.5x en Perp engine.
- Si BNB sube, el respaldo sube y el precio del token refleja esa exposición.

## Diferenciación

1. Tokens con respaldo financiero real.
2. Per-token isolation: cada token tiene su Pair y posición aislada.
3. Graduación no mata el respaldo perp: añade PancakeSwap V2 LP y mantiene Perp engine activo.
4. Leverage conservador máximo 1.5x.
5. Fee flow transparente: 1% total, split fijo.
6. LP permanentemente bloqueada.
7. Oráculos duales Chainlink/Pyth.

## Producto v1

MVP funcional:
1. Crear token.
2. Comprar/vender en bonding curve.
3. Abrir posición en Perp engine por token.
4. Mostrar precio del token y subyacente.
5. Graduar al cruzar $12k real USDC por una compra.
6. Añadir LP en PancakeSwap V2.
7. Mantener perp backing post-graduation.

## Mantra

Astral.fun — Tokens that move with the universe.
