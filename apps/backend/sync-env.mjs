// Copies contract addresses from apps/web/.env.local to apps/backend/.env
// Run: node apps/backend/sync-env.mjs

import fs from "fs";
import path from "path";
import { fileURLToPath } from "url";

const __dir  = path.dirname(fileURLToPath(import.meta.url));
const webEnv = path.join(__dir, "..", "web", ".env.local");
const outEnv = path.join(__dir, ".env");

if (!fs.existsSync(webEnv)) {
  console.error("apps/web/.env.local not found. Deploy contracts first.");
  process.exit(1);
}

const lines = fs.readFileSync(webEnv, "utf8").split("\n");
const map   = Object.fromEntries(
  lines.flatMap(l => {
    const m = l.match(/^NEXT_PUBLIC_(.+)=(.*)$/);
    return m ? [[m[1], m[2]]] : [];
  })
);

const rpc = map["CHAIN"] === "anvil" ? "http://127.0.0.1:8545" : "https://bsc-dataseed.binance.org";
const chainId = map["CHAIN"] === "anvil" ? "31337" : "56";

const out = [
  `RPC_URL=${rpc}`,
  `CHAIN_ID=${chainId}`,
  `PORT=4000`,
  `BONDING_ADDRESS=${map["BONDING_ADDRESS"] ?? ""}`,
  `FACTORY_ADDRESS=${map["FACTORY_ADDRESS"] ?? ""}`,
  `ROUTER_ADDRESS=${map["ROUTER_ADDRESS"]   ?? ""}`,
  `ZAP_ADDRESS=${map["ZAP_ADDRESS"]         ?? ""}`,
  `FEEVAULT_ADDRESS=${map["FEEVAULT_ADDRESS"] ?? ""}`,
  `INSURANCE_ADDRESS=${map["INSURANCE_ADDRESS"] ?? ""}`,
  `# ASTER_ADAPTER_ADDRESS=   (fill manually from deploy output)`,
  `# KEEPER_PRIVATE_KEY=0x... (optional — needed for margin top-ups)`,
].join("\n") + "\n";

fs.writeFileSync(outEnv, out);
console.log(`Written: ${outEnv}`);
console.log(out);
