// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// ─────────────────────────────────────────────────────────────────────────────
// Deploy.s.sol — Full protocol deployment on BNB Chain
//
// Run (dry-run):
//   forge script script/Deploy.s.sol --rpc-url bsc --account <keystore>
//
// Run (broadcast):
//   forge script script/Deploy.s.sol --rpc-url bsc --account <keystore> --broadcast --verify
//
// ── Deploy order ─────────────────────────────────────────────────────────────
//   1. Factory
//   2. AsterAdapter
//   3. FeeVault
//   4. LPLock            (needs predicted Bonding address)
//   5. InsuranceFund     (needs predicted Bonding address)
//   6. Router            (needs predicted Bonding address)
//   7. Bonding           (= predicted address from steps 4-6)
//   8. Zap               (wraps Bonding)
//   Post-deploy config:
//     - Factory.setBonding(bonding)
//     - Factory.setRouter(router) — optional, for off-chain tooling
//     - FeeVault.setZap(zap)
//     - InsuranceFund.setZap(zap)    (updates zap to real Zap address)
//     - AsterAdapter.setBonding(bonding)
//     - LPLock.setBonding(bonding)   — already set at construction ✓
//     - Register Chainlink feeds for each underlying asset
// ─────────────────────────────────────────────────────────────────────────────

import "forge-std/Script.sol";
import {Factory}        from "../src/Factory.sol";
import {AsterAdapter}   from "../src/AsterAdapter.sol";
import {FeeVault}       from "../src/FeeVault.sol";
import {LPLock}         from "../src/LPLock.sol";
import {InsuranceFund}  from "../src/InsuranceFund.sol";
import {Router}         from "../src/Router.sol";
import {Bonding}        from "../src/Bonding.sol";
import {Zap}            from "../src/Zap.sol";

contract Deploy is Script {

    // ─── BSC Mainnet addresses ────────────────────────────────────────────────

    address constant USDC            = 0x8AC76a51cc950d9822D68b83fE1Ad97B32Cd580d;
    address constant WBNB            = 0xbb4CdB9CBd36B01bD1cBaEBF2De08d9173bc095c;
    address constant PANCAKE_ROUTER  = 0x10ED43C718714eb63d5aA57B78B54704E256024E;
    address constant ASTER_TRADING   = 0x1b6F2d3844C6ae7D56ceb3C3643b9060ba28FEb0;

    // ── ApolloX/Aster underlying tokens (pairBase addresses on BSC) ───────────
    address constant BNB_BASE   = 0xEeeeeEeeeEeEeeEeEeEeeEEEeeeeEeeeeeeeEEeE; // native BNB
    address constant BTC_BASE   = 0x7130d2A12B9BCbFAe4f2634d864A1Ee1Ce3Ead9c; // BTCB
    address constant ETH_BASE   = 0x2170Ed0880ac9A755fd29B2688956BD959F933F8;
    address constant NVDA_BASE  = address(0); // TODO: fill after confirming Aster pairBase
    address constant TSLA_BASE  = address(0); // TODO: fill after confirming Aster pairBase
    address constant AAPL_BASE  = address(0); // TODO: fill after confirming Aster pairBase

    // ── Chainlink price feeds on BSC ─────────────────────────────────────────
    address constant FEED_BNB   = 0x0567F2323251f0Aab15c8dFb1967E4e8A7D42aeE;
    address constant FEED_BTC   = 0x264990fbd0A4796A3E3d8E37C4d5F87a3aCa5Ebf;
    address constant FEED_ETH   = 0x9ef1B8c0E4F7dc8bF5719Ea496883DC6401d5b2e;
    // NVDA/TSLA/AAPL Chainlink feeds are available via Chainlink on BSC
    address constant FEED_NVDA  = address(0); // TODO: verify BSC Chainlink NVDA/USD
    address constant FEED_TSLA  = address(0); // TODO: verify BSC Chainlink TSLA/USD
    address constant FEED_AAPL  = address(0); // TODO: verify BSC Chainlink AAPL/USD

    function run() external {
        uint256 deployerPk = vm.envUint("PRIVATE_KEY");
        address deployer   = vm.addr(deployerPk);

        // Owner = deployer during deploy; must be transferred to Safe multisig
        // post-deployment (3/5 Safe on BSC). Owner controls:
        //   - Factory.setRouter / setBonding
        //   - Bonding pause, oracle feeds, asterAdapter
        //   - FeeVault.setFeeTo / setZap
        //   - InsuranceFund.setAdapter / setZap
        //   - LPLock.setBonding
        address owner = deployer; // TODO: replace with Safe multisig before mainnet

        // feeTo = protocol treasury multisig
        address feeTo = deployer; // TODO: replace with treasury before mainnet

        vm.startBroadcast(deployerPk);

        // ── 1. Factory ───────────────────────────────────────────────────────
        Factory factory = new Factory(owner);
        console2.log("Factory:       ", address(factory));

        // ── 2. AsterAdapter ──────────────────────────────────────────────────
        // Bonding address unknown yet; we'll call setBonding after deployment.
        // Use deployer as temporary bonding during construction (will be updated).
        AsterAdapter asterAdapter = new AsterAdapter(
            ASTER_TRADING,
            deployer,  // temporary bonding — updated below
            owner
        );
        console2.log("AsterAdapter:  ", address(asterAdapter));

        // ── 3. FeeVault ──────────────────────────────────────────────────────
        // Zap address also unknown yet — updated after Zap deployment.
        FeeVault feeVault = new FeeVault(feeTo, deployer, owner);
        console2.log("FeeVault:      ", address(feeVault));

        // ── Predict Bonding address ───────────────────────────────────────────
        // After factory(1) + asterAdapter(2) + feeVault(3), next 4 deploys:
        //   LPLock(N) → InsuranceFund(N+1) → Router(N+2) → Bonding(N+3)
        address predictedBonding;
        { uint256 nonce = vm.getNonce(deployer);
          predictedBonding = vm.computeCreateAddress(deployer, nonce + 3); }
        console2.log("Bonding (predicted):", predictedBonding);

        // ── 4. LPLock ────────────────────────────────────────────────────────
        LPLock lpLock = new LPLock(predictedBonding, owner);
        console2.log("LPLock:        ", address(lpLock));

        // ── 5. InsuranceFund ─────────────────────────────────────────────────
        // Zap is not yet known; use deployer as temporary zap. Updated after Zap deploy.
        InsuranceFund insuranceFund = new InsuranceFund(
            deployer,           // temporary zap — updated after Zap deploy
            address(asterAdapter),
            owner
        );
        console2.log("InsuranceFund: ", address(insuranceFund));

        // ── 6. Router ────────────────────────────────────────────────────────
        Router router = new Router(predictedBonding);
        console2.log("Router:        ", address(router));

        // ── 7. Bonding ───────────────────────────────────────────────────────
        Bonding bonding = new Bonding(
            address(factory),
            address(router),
            address(asterAdapter),
            address(lpLock),
            address(insuranceFund),
            PANCAKE_ROUTER,
            owner
        );
        console2.log("Bonding:       ", address(bonding));
        require(address(bonding) == predictedBonding, "Bonding address mismatch: nonce drift");

        // ── 8. Zap ───────────────────────────────────────────────────────────
        Zap zap = new Zap(
            address(bonding),
            address(feeVault),
            address(insuranceFund),
            address(factory)
        );
        console2.log("Zap:           ", address(zap));

        // ─── Post-deploy wiring ───────────────────────────────────────────────

        // Wire Factory
        factory.setBonding(address(bonding));
        factory.setRouter(address(router)); // for off-chain tooling / verification

        // Wire AsterAdapter: update bonding from temp deployer to real Bonding
        asterAdapter.setBonding(address(bonding));

        // Wire FeeVault: set real Zap (replaces deployer temp)
        feeVault.setZap(address(zap));

        // Wire InsuranceFund: set real Zap (replaces deployer temp)
        insuranceFund.setZap(address(zap));

        // Register Chainlink price feeds for supported underlying assets
        bonding.setChainlinkFeed(BNB_BASE, FEED_BNB);
        bonding.setChainlinkFeed(BTC_BASE, FEED_BTC);
        bonding.setChainlinkFeed(ETH_BASE, FEED_ETH);
        // TODO: add NVDA, TSLA, AAPL feeds once addresses confirmed
        // bonding.setChainlinkFeed(NVDA_BASE, FEED_NVDA);
        // bonding.setChainlinkFeed(TSLA_BASE, FEED_TSLA);
        // bonding.setChainlinkFeed(AAPL_BASE, FEED_AAPL);

        vm.stopBroadcast();

        // ─── Post-deploy checklist (manual) ──────────────────────────────────
        console2.log("\n=== POST-DEPLOY CHECKLIST ===");
        console2.log("[ ] Transfer Factory owner to Safe multisig");
        console2.log("[ ] Transfer Bonding owner to Safe multisig");
        console2.log("[ ] Transfer FeeVault owner to Safe multisig");
        console2.log("[ ] Transfer AsterAdapter owner to Safe multisig");
        console2.log("[ ] Transfer LPLock owner to Safe multisig");
        console2.log("[ ] Transfer InsuranceFund owner to Safe multisig");
        console2.log("[ ] Accept ownership transfers from Safe (Ownable2Step)");
        console2.log("[ ] Set FeeVault.feeTo to treasury multisig");
        console2.log("[ ] Fund InsuranceFund with initial USDC reserve");
        console2.log("[ ] Add NVDA/TSLA/AAPL Chainlink feeds once confirmed");
        console2.log("[ ] Verify all contracts on BscScan");
    }
}
