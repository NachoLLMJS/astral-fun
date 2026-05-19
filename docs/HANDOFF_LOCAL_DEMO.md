# Astral.fun — handoff local demo

Última actualización: 2026-05-18

## Objetivo del proyecto

Astral.fun es un launchpad de meme tokens en BNB Chain. Cada token se lanza con una curva de bonding y una tesis de respaldo por exposición a perpetual futures. Para la demo local se usa Anvil con mocks: USDC mock en la address real de BSC USDC, Chainlink mock, Pancake mock y trading engine mock.

## Estado completado

### Frontend

- App Next.js funcionando localmente.
- URL usada en esta sesión: `http://localhost:3001`.
- `.env.local` existe en `apps/web/.env.local`.
- Frontend ya lee direcciones locales desde `.env.local`.
- La UI visible ya no vende el producto como “Aster”; usa copy más genérico tipo external/perp backing.
- Home renderiza sin el mensaje “Contracts not configured”.

### Foundry / contratos

Foundry está instalado en Windows, no necesariamente en el PATH de WSL:

- `C:\Users\nacho\.foundry\bin\forge.exe`
- `C:\Users\nacho\.foundry\bin\anvil.exe`
- `C:\Users\nacho\.foundry\bin\cast.exe`

Tests ejecutados:

```bash
forge test
```

Resultado previo:

- 74 tests passed
- 0 failed

### Deploy local

Script principal:

- `packages/contracts/script/DeployLocal.s.sol`

Fixes ya aplicados:

- Corregido cálculo de address predicha de `Bonding`: nonce + 4.
- Agregado permiso de Foundry para escribir `apps/web/.env.local` en `packages/contracts/foundry.toml`.
- Mock local de trading actualizado con métodos mínimos que necesita `AsterAdapter`:
  - `openMarketTrade(...)`
  - `getPositionByHashV2(...)`

Direcciones del último deploy local guardado en `apps/web/.env.local`:

```env
NEXT_PUBLIC_CHAIN=anvil
NEXT_PUBLIC_ZAP_ADDRESS=0x9A676e781A523b5d0C0e43731313A708CB607508
NEXT_PUBLIC_BONDING_ADDRESS=0x0DCd1Bf9A1b36cE34237eEaFef220932846BCD82
NEXT_PUBLIC_FACTORY_ADDRESS=0xa513E6E4b8f2a923D98304ec87F64353C4D5C853
NEXT_PUBLIC_ROUTER_ADDRESS=0x610178dA211FEF7D417bC0e6FeD39F05609AD788
NEXT_PUBLIC_FEEVAULT_ADDRESS=0x2279B7A0a67DB372996a5FaB50D91eAA73d2eBe6
NEXT_PUBLIC_INSURANCE_ADDRESS=0xA51c1fc2f0D1a1b8494Ed1FE312d7C3a78Ed91C0
NEXT_PUBLIC_WALLETCONNECT_PROJECT_ID=demo
```

### Wallet local

Anvil account usada:

- Address: `0xf39Fd6e51aad88F6F4ce6aB8827279cffFb92266`
- Private key: `0xac0974bec39a17e36ba4d238ff944bacb478cbed5efcae784d7bf4f2ff80`

MetaMask local:

- Network name: `Anvil Local`
- RPC URL: `http://127.0.0.1:8545`
- Chain ID: `31337`
- Currency: `ETH`

### Flujo on-chain probado con cast

Se probó por contrato/manual:

1. `approve` USDC al Zap.
2. `launchToken`.
3. Minear 3 bloques para pasar anti-snipe.
4. `buy`.
5. `approve` token al Zap.
6. `sell`.

Resultado previo: launch, buy y sell funcionaron on-chain con `cast`.

Token de esa prueba manual anterior:

- Token: `0xB00F394Af2aC2adDCf495d9F9b5F5c3ACA955963`
- Pair: `0x5dD1Ec4d0f525c34a5499f8BDC49FbaCb14d10de`

## Bug actual reportado

El usuario lanzó un token desde la UI, entró al detalle e intentó comprar. La transacción de `buy` falló en MetaMask/browser.

No se capturó todavía:

- hash de la transacción fallida,
- reason/custom error exacto,
- token address del token lanzado desde la UI,
- número de bloque de launch vs bloque de buy.

## Hipótesis principal del fallo

La causa más probable es el anti-snipe de `Bonding.sol`.

En `packages/contracts/src/Bonding.sol`:

```solidity
uint256 public constant ANTI_SNIPE_BLOCKS = 3;

if (p.launchBlock() != 0 && block.number < p.launchBlock() + ANTI_SNIPE_BLOCKS) {
    revert AntiSnipe(block.number, p.launchBlock());
}
```

El launch ejecuta el seed buy y setea `launchBlock`. Si el usuario intenta comprar inmediatamente después en Anvil, normalmente solo pasó 1 bloque, porque Anvil mina un bloque por transacción. Entonces el primer `buy` manual/UI puede revertir hasta que hayan pasado 3 bloques desde el launch.

Esto explica por qué el flujo manual con `cast` sí funcionó cuando se minearon 3 bloques antes de comprar.

## Cómo confirmar mañana

Pedir o copiar desde MetaMask el hash de la tx fallida de buy y correr:

```bash
C:\Users\nacho\.foundry\bin\cast.exe receipt <TX_HASH> --rpc-url http://127.0.0.1:8545
```

También revisar el bloque actual:

```bash
C:\Users\nacho\.foundry\bin\cast.exe block-number --rpc-url http://127.0.0.1:8545
```

Si se tiene el token address, obtener el pair y su `launchBlock`:

```bash
C:\Users\nacho\.foundry\bin\cast.exe call 0xa513E6E4b8f2a923D98304ec87F64353C4D5C853 "pairOf(address)(address)" <TOKEN_ADDRESS> --rpc-url http://127.0.0.1:8545

C:\Users\nacho\.foundry\bin\cast.exe call <PAIR_ADDRESS> "launchBlock()(uint256)" --rpc-url http://127.0.0.1:8545
```

Si el buy falló con `AntiSnipe(currentBlock, launchBlock)`, el fix es de UX/local-demo, no de balances.

## Workaround inmediato

Después de lanzar token, minear 3 bloques antes de comprar:

```bash
C:\Users\nacho\.foundry\bin\cast.exe rpc anvil_mine 3 --rpc-url http://127.0.0.1:8545
```

Luego refrescar el token detail y probar buy otra vez.

## Fix recomendado siguiente

Hacer que la UI sea consciente del anti-snipe:

1. En `BuySellPanel.tsx` o en la página del token, leer `launchBlock()` del pair.
2. Leer bloque actual con wagmi/viem.
3. Si `currentBlock < launchBlock + 3`, deshabilitar botón Buy.
4. Mostrar mensaje tipo:
   - “Anti-snipe active: wait X more blocks before buying.”
5. En local Anvil, opcionalmente agregar botón/dev helper:
   - “Mine 3 blocks” o nota visible para demo local.

Alternativa solo para demo local:

- Desactivar o reducir anti-snipe cuando `block.chainid == 31337`.
- No recomendado para producción; si se hace, debe estar gated explícitamente a local chain ID.

## Pendiente funcional

- Confirmar razón exacta de tx fallida con hash/receipt.
- Implementar UX anti-snipe para que la compra no falle silenciosamente.
- Reprobar flujo completo desde navegador:
  1. conectar MetaMask,
  2. launch token,
  3. esperar/minear 3 bloques,
  4. buy,
  5. sell.
- Agregar feedback de errores de `writeContract` en UI. Ahora la UI no muestra claramente el custom error del contrato.
- Agregar links/redirect tras launch para ir directo al token creado.
- Mejorar refresco de balances/listado después de launch/buy/sell.
- Verificar que la home lista el token lanzado desde UI sin necesidad de refresh manual.
- Revisar si conviene usar puerto fijo `3000` o documentar `3001` cuando `3000` esté ocupado.

## Pendiente de demo/pitch

- Pulir copy final de la landing.
- Preparar assets visuales/brand para presentación.
- Grabar flujo demo una vez buy/sell funcione desde UI sin tropiezos.
- Decidir si se mantiene el naming interno `AsterAdapter` solo en contratos o si se hace refactor de nombres después. Por ahora no renombrar contratos/ABIs salvo que sea necesario.

## Comandos útiles

Levantar Anvil:

```bash
C:\Users\nacho\.foundry\bin\anvil.exe
```

Deploy local:

```bash
cd C:\Users\nacho\Desktop\astral-fun\packages\contracts
C:\Users\nacho\.foundry\bin\forge.exe script script/DeployLocal.s.sol --rpc-url http://localhost:8545 --private-key 0xac0974bec39a17e36ba4d238ff944bacb478cbed5efcae784d7bf4f2ff80 --broadcast
```

Frontend:

```bash
cd C:\Users\nacho\Desktop\astral-fun\apps\web
npm run dev
```

Minear bloques en local:

```bash
C:\Users\nacho\.foundry\bin\cast.exe rpc anvil_mine 3 --rpc-url http://127.0.0.1:8545
```
