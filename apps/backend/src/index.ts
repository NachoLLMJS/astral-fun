import { startApi }     from "./api.js";
import { startIndexer } from "./indexer.js";
import { startKeeper }  from "./keeper.js";

async function main() {
  console.log("=== ASTRAL.FUN BACKEND ===");

  // Start HTTP API
  await startApi();

  // Start event indexer (runs in background loop)
  startIndexer().catch(e => {
    console.error("[indexer] fatal:", e);
    process.exit(1);
  });

  // Start margin keeper
  startKeeper();
}

main().catch(e => {
  console.error("Startup error:", e);
  process.exit(1);
});
