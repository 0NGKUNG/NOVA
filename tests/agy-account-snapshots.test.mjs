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

test("evaluateActiveAgyUsageSync preserves saved snapshot on external account switch and avoids false positives", async () => {
  const mod = await loadSnapshotsModule();
  const now = Date.UTC(2026, 11, 2, 8, 30, 0);
  const futureResetA = new Date(now + 4 * 86400_000).toISOString();
  const futureResetB = new Date(now + 7 * 86400_000).toISOString();
  const pastReset = new Date(now - 60_000).toISOString();

  const makeUsage = (pctWk, resetWk, pct5h = 100, reset5h = "1970-01-01T00:00:00Z") => ({
    provider: "agy",
    updatedAt: new Date(now).toISOString(),
    windows: [
      { id: "gemini-weekly", name: "Weekly Limit Remaining", remainingPercent: pctWk, resetsAt: resetWk },
      { id: "gemini-5h", name: "Five Hour Limit Remaining", remainingPercent: pct5h, resetsAt: reset5h },
    ],
  });

  const ledger = {
    activeSlotId: "slot-main",
    slots: [
      {
        id: "slot-main",
        label: "ongkung2550@gmail.com",
        tier: "Google AI Pro",
        usage: makeUsage(18, futureResetA, 60, new Date(now + 3 * 3600_000).toISOString()),
        capturedAt: now - 60_000,
      },
      {
        id: "slot-alt",
        label: "ong.chayathon@gmail.com",
        tier: "Google AI Pro",
        usage: makeUsage(100, new Date(now + 6 * 86400_000).toISOString()),
        capturedAt: now - 22 * 3600_000,
      },
    ],
  };

  // 1. User switches accounts in Antigravity Desktop App: live quota jumps 18% -> 100% before reset
  const freshExternalUsage = makeUsage(100, futureResetB, 100, new Date(now + 5 * 3600_000).toISOString());
  const extRes = mod.evaluateActiveAgyUsageSync(ledger, freshExternalUsage, now, "Google AI Pro", null, now);
  assert.equal(extRes.ledgerChanged, false);
  assert.ok(extRes.pendingExternalSwitch, "Should detect external switch");
  assert.equal(extRes.pendingExternalSwitch.previousSlotId, "slot-main");
  // Critical: onkung2550's 18% weekly snapshot MUST remain completely untouched
  assert.equal(extRes.ledger.slots[0].usage.windows[0].remainingPercent, 18);

  // 2. Resolving the external switch to ong.chayathon archives onkung2550 at 18% and activates ong.chayathon at 100%
  const resolved = mod.applyAgyAccountSwitch(extRes.ledger, {
    action: { kind: "existing", slotId: "slot-alt" },
    frozenPrevious: extRes.ledger.slots[0],
    nextUsage: extRes.pendingExternalSwitch.nextUsage,
    nextTier: extRes.pendingExternalSwitch.nextTier,
    capturedAt: extRes.pendingExternalSwitch.nextFetchedAt,
  });
  assert.equal(resolved.ledger.activeSlotId, "slot-alt");
  assert.equal(resolved.archivedLabel, "ongkung2550@gmail.com");
  const preservedMain = resolved.ledger.slots.find((s) => s.id === "slot-main");
  assert.equal(preservedMain.usage.windows[0].remainingPercent, 18);
  assert.equal(resolved.activeSlot.usage.windows[0].remainingPercent, 100);

  // 3. Normal heavy usage drop on the SAME account (18% -> 4% with SAME reset anchor) must NOT false-trigger
  const normalDrop = makeUsage(4, futureResetA, 25, new Date(now + 3 * 3600_000).toISOString());
  const dropRes = mod.evaluateActiveAgyUsageSync(ledger, normalDrop, now + 30_000, "Google AI Pro", null, now + 30_000);
  assert.equal(dropRes.pendingExternalSwitch, null);
  assert.equal(dropRes.ledgerChanged, true);
  assert.equal(dropRes.ledger.slots[0].usage.windows[0].remainingPercent, 4);

  // 4. Legitimate weekly reset after resetsAt has elapsed (18% -> 100%) must NOT false-trigger
  const elapsedLedger = {
    ...ledger,
    slots: [
      { ...ledger.slots[0], usage: makeUsage(18, pastReset, 10, pastReset) },
      ledger.slots[1],
    ],
  };
  const postResetRes = mod.evaluateActiveAgyUsageSync(elapsedLedger, freshExternalUsage, now, "Google AI Pro", null, now);
  assert.equal(postResetRes.pendingExternalSwitch, null);
  assert.equal(postResetRes.ledgerChanged, true);
  assert.equal(postResetRes.ledger.slots[0].usage.windows[0].remainingPercent, 100);

  // 5. Anchored reset schedule shift (80% on Reset A -> 40% on Reset B) MUST trigger external switch
  const anchoredLedger = {
    ...ledger,
    slots: [
      { ...ledger.slots[0], usage: makeUsage(80, futureResetA, 70, new Date(now + 2 * 3600_000).toISOString()) },
      ledger.slots[1],
    ],
  };
  const shiftedUsage = makeUsage(40, futureResetB, 90, new Date(now + 4 * 3600_000).toISOString());
  const shiftedRes = mod.evaluateActiveAgyUsageSync(anchoredLedger, shiftedUsage, now, "Google AI Pro", null, now);
  assert.ok(shiftedRes.pendingExternalSwitch, "Should catch different reset anchor");
  assert.equal(shiftedRes.ledgerChanged, false);
  assert.equal(shiftedRes.ledger.slots[0].usage.windows[0].remainingPercent, 80);

  // 6. If user switches BACK to original account in Antigravity app while pending, clear pending and sync normally
  const backToMainUsage = makeUsage(17, futureResetA, 58, new Date(now + 3 * 3600_000).toISOString());
  const backRes = mod.evaluateActiveAgyUsageSync(
    ledger,
    backToMainUsage,
    now + 60_000,
    "Google AI Pro",
    extRes.pendingExternalSwitch,
    now + 60_000
  );
  assert.equal(backRes.pendingExternalSwitch, null);
  assert.equal(backRes.ledgerChanged, true);
  assert.equal(backRes.ledger.slots[0].usage.windows[0].remainingPercent, 17);
});

test("evaluateActiveAgyUsageSync auto-switches saved accounts on 100%-rounded reset anchors and respects 2-minute clock skew", async () => {
  const mod = await loadSnapshotsModule();
  const now = Date.UTC(2026, 11, 2, 8, 30, 0);
  const resetA = new Date(now + 4 * 86400_000).toISOString();
  const resetB = new Date(now + 6 * 86400_000 + 3600_000).toISOString(); // 6d 1h away
  const resetC = new Date(now + 7 * 86400_000 - 1200_000).toISOString(); // unseen account reset

  const makeUsage = (pctWk, resetWk, pct5h = 100, reset5h = "1970-01-01T00:00:00Z") => ({
    provider: "agy",
    updatedAt: new Date(now).toISOString(),
    windows: [
      { id: "gemini-weekly", name: "Weekly Limit Remaining", remainingPercent: pctWk, resetsAt: resetWk },
      { id: "gemini-5h", name: "Five Hour Limit Remaining", remainingPercent: pct5h, resetsAt: reset5h },
    ],
  });

  // 1. Active slot onkung2550 (18%, resetA) + Other slot ong.chayathon (100% rounded, resetB, expired 5h window)
  const ledger = {
    activeSlotId: "slot-main",
    slots: [
      {
        id: "slot-main",
        label: "ongkung2550@gmail.com",
        tier: "Google AI Pro",
        usage: makeUsage(18, resetA, 60, new Date(now + 3 * 3600_000).toISOString()),
        capturedAt: now - 60_000,
      },
      {
        id: "slot-alt",
        label: "ong.chayathon@gmail.com",
        tier: "Google AI Pro",
        usage: makeUsage(100, resetB, 92, new Date(now - 17 * 3600_000).toISOString()),
        capturedAt: now - 22 * 3600_000,
      },
    ],
  };

  // Incoming live usage has 100% (or 85%) with ong.chayathon's exact weekly resetB -> AUTO-SWITCH cleanly!
  const incomingB = makeUsage(100, resetB, 100, new Date(now + 5 * 3600_000).toISOString());
  const autoRes = mod.evaluateActiveAgyUsageSync(ledger, incomingB, now, "Google AI Pro", null, now);
  assert.equal(autoRes.ledgerChanged, true);
  assert.equal(autoRes.pendingExternalSwitch, null);
  assert.ok(autoRes.autoSwitched, "Should auto-switch to ong.chayathon using weekly reset anchor");
  assert.equal(autoRes.autoSwitched.toLabel, "ong.chayathon@gmail.com");
  assert.equal(autoRes.ledger.activeSlotId, "slot-alt");
  const preservedMain = autoRes.ledger.slots.find((s) => s.id === "slot-main");
  assert.equal(preservedMain.usage.windows[0].remainingPercent, 18);

  // Also test heavy usage after switching (85% with same resetB) still auto-switches
  const incomingBUsed = makeUsage(85, resetB, 70, new Date(now + 4 * 3600_000).toISOString());
  const autoUsedRes = mod.evaluateActiveAgyUsageSync(ledger, incomingBUsed, now, "Google AI Pro", null, now);
  assert.ok(autoUsedRes.autoSwitched);
  assert.equal(autoUsedRes.autoSwitched.toLabel, "ong.chayathon@gmail.com");

  // 2. Both accounts at 100% with distinct active future resets (unseen resetC) -> flagged as external switch without clobbering
  const fullAnchoredLedger = {
    activeSlotId: "slot-main",
    slots: [
      {
        id: "slot-main",
        label: "ongkung2550@gmail.com",
        tier: "Google AI Pro",
        usage: makeUsage(100, resetA),
        capturedAt: now - 60_000,
      },
    ],
  };
  const incomingFullC = makeUsage(100, resetC);
  const fullExtRes = mod.evaluateActiveAgyUsageSync(
    fullAnchoredLedger,
    incomingFullC,
    now,
    "Google AI Pro",
    null,
    now
  );
  assert.equal(fullExtRes.ledgerChanged, false);
  assert.equal(fullExtRes.autoSwitched, null);
  assert.ok(fullExtRes.pendingExternalSwitch, "Should catch distinct reset anchor even when both round to 100%");
  assert.equal(fullExtRes.ledger.slots[0].usage.windows[0].resetsAt, resetA);

  // 3. Active slot completely unused (100% / 1970 epoch) -> switches to saved Other account with active resetB -> auto-switch
  const unusedActiveLedger = {
    activeSlotId: "slot-main",
    slots: [
      {
        id: "slot-main",
        label: "unused@gmail.com",
        tier: "Google AI Pro",
        usage: makeUsage(100, "1970-01-01T00:00:00Z"),
        capturedAt: now - 60_000,
      },
      ledger.slots[1],
    ],
  };
  const unusedToB = mod.evaluateActiveAgyUsageSync(
    unusedActiveLedger,
    incomingB,
    now,
    "Google AI Pro",
    null,
    now
  );
  assert.equal(unusedToB.ledgerChanged, true);
  assert.equal(unusedToB.pendingExternalSwitch, null);
  assert.ok(unusedToB.autoSwitched);
  assert.equal(unusedToB.autoSwitched.toLabel, "ong.chayathon@gmail.com");

  // 4. Clock-skew safety within 2 minutes of reset expiry (resetsAt = now + 60s -> 100%): must NOT false-trigger
  const nearlyResetLedger = {
    activeSlotId: "slot-main",
    slots: [
      {
        id: "slot-main",
        label: "ongkung2550@gmail.com",
        tier: "Google AI Pro",
        usage: makeUsage(18, new Date(now + 60_000).toISOString()),
        capturedAt: now - 60_000,
      },
    ],
  };
  const naturalResetUsage = makeUsage(100, "1970-01-01T00:00:00Z");
  const skewSafeRes = mod.evaluateActiveAgyUsageSync(
    nearlyResetLedger,
    naturalResetUsage,
    now,
    "Google AI Pro",
    null,
    now
  );
  assert.equal(skewSafeRes.pendingExternalSwitch, null);
  assert.equal(skewSafeRes.autoSwitched, null);
  assert.equal(skewSafeRes.ledgerChanged, true);
  assert.equal(skewSafeRes.ledger.slots[0].usage.windows[0].remainingPercent, 100);
});
