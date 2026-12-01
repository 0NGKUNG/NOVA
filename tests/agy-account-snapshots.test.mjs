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

test("AGY switch comparison detects changed quota, matching previous account, same account, and ambiguous 100%", async () => {
  const mod = await loadSnapshotsModule();
  const now = Date.UTC(2026, 11, 1, 12, 0, 0);
  const resetA = new Date(now + 2 * 3600_000).toISOString();
  const resetB = new Date(now + 4 * 3600_000).toISOString();

  const makeUsage = (pct5h, reset5h, pctWk = 95, resetWk = new Date(now + 5 * 86400_000).toISOString()) => ({
    provider: "agy",
    updatedAt: new Date(now).toISOString(),
    windows: [
      { id: "gemini-5h", name: "Five Hour Limit Remaining", remainingPercent: pct5h, resetsAt: reset5h },
      { id: "gemini-weekly", name: "Weekly Limit Remaining", remainingPercent: pctWk, resetsAt: resetWk },
    ],
  });

  // 1. Switching from 3% -> 100% before reset elapsed => likely_different
  const diff = mod.compareAgyUsageSnapshots({
    prevUsage: makeUsage(3, resetA),
    prevTier: "Google AI Pro",
    nextUsage: makeUsage(100, new Date(now + 5 * 3600_000).toISOString(), 100),
    nextTier: "Google AI Pro",
    nowMs: now,
  });
  assert.equal(diff.verdict, "likely_different");

  // 2. Re-signing into the same 42% account with same reset anchor => likely_same
  const same = mod.compareAgyUsageSnapshots({
    prevUsage: makeUsage(42, resetA),
    prevTier: "Google AI Pro",
    nextUsage: makeUsage(42, resetA),
    nextTier: "Google AI Pro",
    nowMs: now,
  });
  assert.equal(same.verdict, "likely_same");

  // 3. Both accounts at 100% on same tier => ambiguous (don't falsely guess)
  const ambig = mod.compareAgyUsageSnapshots({
    prevUsage: makeUsage(100, resetA, 100),
    prevTier: "Google AI Pro",
    nextUsage: makeUsage(100, resetB, 100),
    nextTier: "Google AI Pro",
    nowMs: now,
  });
  assert.equal(ambig.verdict, "ambiguous");

  // 4. Returning to a saved Other account with matching anchored reset => matchedOtherSlotId
  const otherSlots = [
    {
      id: "slot-alt",
      label: "alt@gmail.com",
      tier: "Google AI Pro",
      usage: makeUsage(76, resetB, 94),
      capturedAt: now - 10 * 60_000,
    },
  ];
  const matched = mod.compareAgyUsageSnapshots({
    prevUsage: makeUsage(100, resetA, 100),
    prevTier: "Google AI Pro",
    nextUsage: makeUsage(76, resetB, 94),
    nextTier: "Google AI Pro",
    otherSlots,
    nowMs: now,
  });
  assert.equal(matched.verdict, "likely_different");
  assert.equal(matched.matchedOtherSlotId, "slot-alt");
});

test("applyAgyAccountSwitch preserves frozen previous snapshot and never duplicates on same-account login", async () => {
  const mod = await loadSnapshotsModule();
  const now = Date.UTC(2026, 11, 1, 12, 0, 0);
  const lowUsage = {
    provider: "agy",
    updatedAt: new Date(now - 60_000).toISOString(),
    windows: [{ id: "gemini-5h", name: "5-hour limit", remainingPercent: 3, resetsAt: new Date(now + 3600_000).toISOString() }],
  };
  const freshUsage = {
    provider: "agy",
    updatedAt: new Date(now).toISOString(),
    windows: [{ id: "gemini-5h", name: "5-hour limit", remainingPercent: 100, resetsAt: new Date(now + 5 * 3600_000).toISOString() }],
  };

  const initial = {
    activeSlotId: "slot-1",
    slots: [
      { id: "slot-1", label: "main@gmail.com", tier: "Google AI Pro", usage: lowUsage, capturedAt: now - 60_000 },
    ],
  };

  // Same account: stays single slot, updates usage, no archived slot
  const sameRes = mod.applyAgyAccountSwitch(initial, {
    action: { kind: "same" },
    frozenPrevious: initial.slots[0],
    nextUsage: freshUsage,
    nextTier: "Google AI Pro",
    capturedAt: now,
  });
  assert.equal(sameRes.ledger.slots.length, 1);
  assert.equal(sameRes.archivedLabel, null);
  assert.equal(sameRes.activeSlot.usage.windows[0].remainingPercent, 100);

  // New account: archives slot-1 with its frozen 3% usage and creates slot-2 at 100%
  const newRes = mod.applyAgyAccountSwitch(initial, {
    action: { kind: "new", label: "alt@gmail.com" },
    frozenPrevious: initial.slots[0],
    nextUsage: freshUsage,
    nextTier: "Google AI Pro",
    capturedAt: now,
  });
  assert.equal(newRes.ledger.slots.length, 2);
  assert.equal(newRes.archivedLabel, "main@gmail.com");
  assert.equal(newRes.activeSlot.label, "alt@gmail.com");
  const archivedMain = newRes.ledger.slots.find((s) => s.id === "slot-1");
  assert.equal(archivedMain.usage.windows[0].remainingPercent, 3);

  // Switch back to existing slot-1: archives alt@gmail.com at 100%, reactivates main@gmail.com
  const backRes = mod.applyAgyAccountSwitch(newRes.ledger, {
    action: { kind: "existing", slotId: "slot-1" },
    frozenPrevious: newRes.activeSlot,
    nextUsage: lowUsage,
    nextTier: "Google AI Pro",
    capturedAt: now + 5000,
  });
  assert.equal(backRes.ledger.slots.length, 2);
  assert.equal(backRes.ledger.activeSlotId, "slot-1");
  assert.equal(backRes.archivedLabel, "alt@gmail.com");
  const archivedAlt = backRes.ledger.slots.find((s) => s.label === "alt@gmail.com");
  assert.equal(archivedAlt.usage.windows[0].remainingPercent, 100);
});
