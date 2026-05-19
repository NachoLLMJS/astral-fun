# Diagrama Arquitectura Astral.fun

```mermaid
flowchart TD
  User[User] --> Web[Next.js Web]
  Web --> Zap[Zap.sol]
  Zap --> FeeVault[FeeVault.sol]
  Zap --> Bonding[Bonding.sol]
  Bonding --> Router[Router.sol]
  Bonding --> Pair[Pair.sol per token]
  Factory[Factory.sol] --> Pair
  Factory --> Token[Token.sol ERC20 clone]
  Bonding --> PerpAdapter[PerpAdapter.sol]
  PerpAdapter --> Perp engine[external perpetuals engine]
  Bonding --> LPLock[LPLock.sol]
  Bonding --> Pancake[PancakeSwap V2]
  FeeVault --> Insurance[InsuranceFund.sol]
  Chainlink[Chainlink Oracle] --> Bonding
  Pyth[Pyth Oracle] --> Bonding
  Backend[Node Keeper/API] --> Bonding
  Backend --> Insurance
  Backend --> PerpAdapter
```
