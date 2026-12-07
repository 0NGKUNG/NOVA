import test from "node:test";
import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";

test("Wave 1 wires Topbar Pin (replacing X), Hide in Screen Shares, Auto Keep-Awake, and Vision Snip", () => {
  const islandSrc = fs.readFileSync(path.resolve("src/surfaces/IslandSurface.tsx"), "utf8");
  const hubSrc = fs.readFileSync(path.resolve("src/surfaces/HubSurface.tsx"), "utf8");
  const libRs = fs.readFileSync(path.resolve("src-tauri/src/lib.rs"), "utf8");
  const sysRs = fs.readFileSync(path.resolve("src-tauri/src/system_tools.rs"), "utf8");
  const serverRs = fs.readFileSync(path.resolve("src-tauri/src/server.rs"), "utf8");
  const clientSrc = fs.readFileSync(path.resolve("src/lib/novaClient.ts"), "utf8");

  // Topbar replaces Fold Island X with Pin toggle and keeps Escape fold
  assert.equal(islandSrc.includes('title="Fold Island"'), false);
  assert.ok(islandSrc.includes("nova-pin-btn"), "Topbar must render Pin button");
  assert.ok(
    islandSrc.includes("islandPinnedRef.current") && islandSrc.includes('event.key === "Escape"'),
    "Pinned Island must block auto-fold on mouse leave while supporting Escape fold"
  );

  // Vision Snip button + route + smart routing
  assert.ok(islandSrc.includes("nova-snip-btn") && islandSrc.includes("handleVisionSnip"));
  assert.ok(clientSrc.includes("/api/context/vision-snip"));
  assert.ok(serverRs.includes('"/context/vision-snip"'));
  assert.ok(sysRs.includes("capture_vision_snip") && sysRs.includes("ms-screenclip:"));

  // Hide in Screen Shares (WDA_EXCLUDEFROMCAPTURE) & Auto Keep-Awake (SetThreadExecutionState)
  assert.ok(libRs.includes("WDA_EXCLUDEFROMCAPTURE") && libRs.includes("SetWindowDisplayAffinity"));
  assert.ok(libRs.includes("set_island_capture_exclusion"));
  assert.ok(serverRs.includes("hideInScreenShares"));
  assert.ok(sysRs.includes("set_process_keep_awake") && sysRs.includes("ES_SYSTEM_REQUIRED"));
  assert.ok(hubSrc.includes("Hide in screen shares") && hubSrc.includes("Keep awake during runs"));
});
