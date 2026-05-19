# Dev — Astral.fun local setup

## 1. Levantar Anvil (chain local)

```bash
~/.foundry/bin/anvil.exe
```

Deja esta terminal abierta. Anvil usa chainId 31337 y mina bloques al instante.

## 2. Deploy de contratos + escribir .env.local

En otra terminal:

```bash
cd packages/contracts

~/.foundry/bin/forge.exe script script/DeployLocal.s.sol \
  --rpc-url http://localhost:8545 \
  --private-key 0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80 \
  --broadcast
```

Esto despliega todos los contratos con mocks locales y escribe automáticamente
`apps/web/.env.local` con las addresses.

La cuenta deployer de Anvil es:
- Address: `0xf39Fd6e51aad88F6F4ce6aB8827279cffFb92266`
- Tiene 1,000,000 USDC (minted) y 10,000 ETH

## 3. Levantar el frontend

```bash
cd apps/web
npm install   # solo la primera vez
npm run dev
```

Abre http://localhost:3000

## 4. Conectar wallet

En MetaMask, añadir red local:
- Network name: Anvil Local
- RPC URL: http://127.0.0.1:8545
- Chain ID: 31337
- Currency: ETH

Importar la private key de Anvil:
```
0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80
```

## 5. Flujo de prueba

1. Ir a `/launch`
2. Crear un token (nombre, símbolo, underlying = DEMO, dirección LONG, 1.5x, seed $20)
3. Confirmar approve USDC → confirmar launch (0.01 ETH fee)
4. Token aparece en `/` — click para ir a la página del token
5. Antes de comprar, esperar/minear 3 bloques por el anti-snipe local
6. Buy / Sell desde el panel derecho

### Nota importante: buy fallido justo después del launch

`Bonding.sol` tiene anti-snipe de 3 bloques después del seed buy del launch. En Anvil se mina 1 bloque por tx, así que si comprás inmediatamente después de lanzar, el `buy` puede revertir con `AntiSnipe(currentBlock, launchBlock)`.

Workaround local:

```bash
~/.foundry/bin/cast.exe rpc anvil_mine 3 --rpc-url http://127.0.0.1:8545
```

Después refrescar el detail del token y probar buy otra vez.

Brief/handoff actualizado:

```text
docs/HANDOFF_LOCAL_DEMO.md
```

---

## Contratos BSC mainnet

Para deploy en BSC, usar `script/Deploy.s.sol` con `--rpc-url bsc`.
Ver el script para los TODOs (feeds NVDA/TSLA/AAPL, Safe multisig).
