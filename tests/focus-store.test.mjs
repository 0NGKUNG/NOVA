import test from "node:test";
import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import ts from "typescript";

async function loadFocusStoreModule() {
  const tsPath = path.resolve("src/lib/focusStore.ts");
  const source = fs.readFileSync(tsPath, "utf8");
  const transpiled = ts.transpileModule(source, {
    compilerOptions: {
      module: ts.ModuleKind.ESNext,
      target: ts.ScriptTarget.ES2022,
    },
  });
  const dataUrl = `data:text/javascript;base64,${Buffer.from(
    transpiled.outputText,
    "utf8"
  ).toString("base64")}`;
  return import(dataUrl);
}

test("Focus duration normalization clamps bounds and resolves phase seconds", async () => {
  const { normalizeFocusDurations, getPhaseDurationSec } = await loadFocusStoreModule();

  assert.deepEqual(normalizeFocusDurations(), {
    focusMinutes: 25,
    shortBreakMinutes: 5,
    longBreakMinutes: 15,
  });

  const clamped = normalizeFocusDurations({
    focusMinutes: 999,
    shortBreakMinutes: 0,
    longBreakMinutes: 20.4,
  });
  assert.deepEqual(clamped, {
    focusMinutes: 180,
    shortBreakMinutes: 1,
    longBreakMinutes: 20,
  });

  assert.equal(getPhaseDurationSec("focus", clamped), 10800);
  assert.equal(getPhaseDurationSec("short_break", clamped), 60);
  assert.equal(getPhaseDurationSec("long_break", clamped), 1200);
});

test("Focus timer start, pause, reset, remaining seconds, and progress transitions", async () => {
  const {
    normalizeFocusDurations,
    createInitialFocusState,
    startFocusTimer,
    pauseFocusTimer,
    resetFocusTimer,
    resolveFocusRemainingSec,
    computeFocusProgress,
  } = await loadFocusStoreModule();

  const durations = normalizeFocusDurations({ focusMinutes: 25 });
  const t0 = 1_700_000_000_000;
  let state = createInitialFocusState(durations, "2026-12-02");

  assert.equal(state.totalSec, 1500);
  assert.equal(resolveFocusRemainingSec(state, t0), 1500);
  assert.equal(computeFocusProgress(state, t0), 1);

  state = startFocusTimer(state, durations, t0);
  assert.equal(state.status, "running");
  assert.equal(state.endAtMs, t0 + 1_500_000);
  assert.equal(resolveFocusRemainingSec(state, t0 + 300_000), 1200);
  assert.ok(Math.abs(computeFocusProgress(state, t0 + 300_000) - 0.8) < 1e-6);

  state = pauseFocusTimer(state, t0 + 300_000);
  assert.equal(state.status, "paused");
  assert.equal(state.endAtMs, null);
  assert.equal(state.remainingSec, 1200);

  // Resuming preserves remainingSec rather than resetting to full block
  state = startFocusTimer(state, durations, t0 + 400_000);
  assert.equal(state.status, "running");
  assert.equal(state.endAtMs, t0 + 400_000 + 1_200_000);

  state = resetFocusTimer(state, durations);
  assert.equal(state.status, "idle");
  assert.equal(state.remainingSec, 1500);
  assert.equal(state.endAtMs, null);
});

test("Focus cycle promotes every 4th focus block to long break and resets count on new day", async () => {
  const {
    normalizeFocusDurations,
    createInitialFocusState,
    completeFocusBlock,
    selectFocusPhase,
    formatFocusClock,
  } = await loadFocusStoreModule();

  const durations = normalizeFocusDurations({
    focusMinutes: 25,
    shortBreakMinutes: 5,
    longBreakMinutes: 15,
  });

  let state = createInitialFocusState(durations, "2026-12-02");

  // Block 1 -> short_break
  let res = completeFocusBlock(state, durations, "2026-12-02");
  assert.equal(res.completedPhase, "focus");
  assert.equal(res.nextState.completedBlocks, 1);
  assert.equal(res.nextState.phase, "short_break");
  assert.equal(res.nextState.totalSec, 300);

  // Completing a break returns to focus without incrementing completedBlocks
  res = completeFocusBlock(res.nextState, durations, "2026-12-02");
  assert.equal(res.completedPhase, "short_break");
  assert.equal(res.nextState.completedBlocks, 1);
  assert.equal(res.nextState.phase, "focus");

  // Complete blocks 2 and 3 quickly
  state = { ...res.nextState, completedBlocks: 3, phase: "focus" };
  res = completeFocusBlock(state, durations, "2026-12-02");
  assert.equal(res.nextState.completedBlocks, 4);
  assert.equal(res.nextState.phase, "long_break");
  assert.equal(res.nextState.totalSec, 900);

  // Rolling over to a new local day resets completedBlocks before incrementing
  state = selectFocusPhase(res.nextState, "focus", durations);
  res = completeFocusBlock(state, durations, "2026-12-03");
  assert.equal(res.nextState.completedBlocks, 1);
  assert.equal(res.nextState.completedDateKey, "2026-12-03");
  assert.equal(res.nextState.phase, "short_break");

  assert.equal(formatFocusClock(1500), "25:00");
  assert.equal(formatFocusClock(65), "01:05");
  assert.equal(formatFocusClock(3661), "1:01:01");
  assert.equal(formatFocusClock(-5), "00:00");
});
