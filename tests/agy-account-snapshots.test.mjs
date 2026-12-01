import test from "node:test";
import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import ts from "typescript";

async function loadSnapshotsModule() {
  const sourcePath = path.resolve("src/agents/agyAccountSnapshots.ts");
  const raw = fs.readFileSync(sourcePath, "utf8");
  // Strip React hook import/export for pure Node unit testing of ledger & reset math
  const pureTs = raw
    .replace(/import\s+\{[^}]*\}\s+from\s+"react";\s*/g, "")
    .replace(/export function useAgyAccountLedger[\s\S]*$/m, "");
  const transpiled = ts.transpileModule(pureTs, {
    compilerOptions: {
      module: ts.ModuleKind.ESNext,
      target: ts.ScriptTarget.ES2022,
    },
  });
  const dataUrl = `data:text/javascript;base64,${Buffer.from(transpiled.outputText).toString("base64")}`;
  return import(dataUrl);
}

test("AGY multi-account ledger normalizes slots and projects elapsed reset windows cleanly", async () => {
  const mod = await loadSnapshotsModule();

  // 1. Default ledger initializes safely from empty/invalid storage
  const def = mod.normalizeLedger(null);
  assert.equal(def.slots.length, 1);
  assert.equal(def.activeSlotId, def.slots[0].id);

  // 2. Saved snapshot window projects ~100% once resetsAt has passed, and keeps stored % before reset
  const now = Date.UTC(2026, 11, 1, 12, 0, 0);
  const pastReset = {
    id: "g-5h",
    name: "5-hour limit",
    remainingPercent: 42,
    resetsAt: new Date(now - 60_000).toISOString(),
  };
  const futureReset = {
    id: "g-wk",
    name: "Weekly limit",
    remainingPercent: 59,
    resetsAt: new Date(now + 3 * 3600_000).toISOString(),
  };

  assert.deepEqual(mod.evaluateSnapshotWindow(pastReset, now, true), {
    remaining: 100,
    resetPassed: true,
  });
  // Live view (isSnapshot = false) never fabricates 100%
  assert.deepEqual(mod.evaluateSnapshotWindow(pastReset, now, false), {
    remaining: 42,
    resetPassed: false,
  });
  assert.deepEqual(mod.evaluateSnapshotWindow(futureReset, now, true), {
    remaining: 59,
    resetPassed: false,
  });

  // 3. Lowest remaining summary computes across both projected and non-projected windows
  const slot = {
    id: "work",
    label: "Work",
    tier: "Google AI Pro",
    capturedAt: now - 2 * 3600_000,
    usage: {
      provider: "agy",
      windows: [pastReset, futureReset],
      fetchedAt: new Date(now - 2 * 3600_000).toISOString(),
    },
  };
  assert.deepEqual(mod.computeSlotLowestRemaining(slot, true, now), {
    lowest: 59,
    anyResetPassed: true,
  });
  assert.equal(mod.formatSnapshotAge(now - 2 * 3600_000, now), "2h ago");
});
