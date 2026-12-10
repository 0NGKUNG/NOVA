import { readModuleSource } from "./_helpers/readSources.mjs";
import test from "node:test";
import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import ts from "typescript";

async function loadPillIndicatorModule() {
  const tsPath = path.resolve("src/lib/pillIndicator.ts");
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

test("formatIdleDateTime and formatElapsedTimer format pill strings cleanly", async () => {
  const { formatIdleDateTime, formatElapsedTimer } = await loadPillIndicatorModule();

  const dt = new Date(2026, 11, 2, 1, 16, 0); // Wed Dec 2 2026 01:16
  assert.equal(formatIdleDateTime(dt, false), "Wed Dec 2 · 01:16");
  assert.equal(formatIdleDateTime(dt, true), "Wed Dec 2 · 1:16 AM");

  const pm = new Date(2026, 11, 2, 21, 5, 0);
  assert.equal(formatIdleDateTime(pm, false), "Wed Dec 2 · 21:05");
  assert.equal(formatIdleDateTime(pm, true), "Wed Dec 2 · 9:05 PM");

  assert.equal(formatElapsedTimer(-5), "0:00");
  assert.equal(formatElapsedTimer(9), "0:09");
  assert.equal(formatElapsedTimer(74), "1:14");
  assert.equal(formatElapsedTimer(3665), "1:01:05");
});

test("computeShortestBottomArcDelta lands Nova's moon cleanly at 6 o'clock", async () => {
  const { computeShortestBottomArcDelta, MOON_BOTTOM_ANGLE } = await loadPillIndicatorModule();
  const twoPi = Math.PI * 2;

  for (const startAngle of [-1.9, 0, Math.PI * 0.4, Math.PI * 0.52, Math.PI, 4.9, 10.5]) {
    const delta = computeShortestBottomArcDelta(startAngle);
    const landed = (((startAngle + delta) % twoPi) + twoPi) % twoPi;
    assert.ok(
      Math.abs(landed - MOON_BOTTOM_ANGLE) < 1e-9,
      `Expected landing at PI/2 from ${startAngle}, got ${landed}`
    );
    // Just past 6 o'clock (within 0.35 rad) should take a tiny backward hop instead of spinning ~355 deg
    if (startAngle === Math.PI * 0.52) {
      assert.ok(delta < 0 && Math.abs(delta) < 0.1, `Expected short nudge, got ${delta}`);
    }
  }
});

test("computePillTransitionKind routes every state pair to its expected motion choreography", async () => {
  const { computePillTransitionKind } = await loadPillIndicatorModule();

  assert.equal(computePillTransitionKind("working", "idle", "active"), "dock");
  assert.equal(computePillTransitionKind("done", "idle", "active"), "dock");
  assert.equal(computePillTransitionKind("focus", "idle", "active"), "dock");

  assert.equal(computePillTransitionKind("idle", "working", "docked"), "warp");
  assert.equal(computePillTransitionKind("idle", "alert", "docked"), "warp");
  assert.equal(computePillTransitionKind("idle", "media", "docked"), "warp");
  assert.equal(computePillTransitionKind("idle", "focus", "docked"), "warp");

  assert.equal(computePillTransitionKind("working", "focus", "active"), "toFocus");
  assert.equal(computePillTransitionKind("media", "focus", "active"), "toFocus");
  assert.equal(computePillTransitionKind("focus", "working", "active"), "fromFocus");
  assert.equal(computePillTransitionKind("focus", "media", "active"), "fromFocus");

  assert.equal(computePillTransitionKind("working", "done", "active"), "morph");
  assert.equal(computePillTransitionKind("working", "alert", "active"), "morph");
  assert.equal(computePillTransitionKind("idle", "idle", "docked"), "noop");
});

test("computeLocalMoteTargets returns right-relative local coords and action colors", async () => {
  const { computeLocalMoteTargets, resolvePillIndicatorColor } = await loadPillIndicatorModule();

  assert.deepEqual(resolvePillIndicatorColor("working"), [167, 139, 250]);
  assert.deepEqual(resolvePillIndicatorColor("done"), [52, 211, 153]);
  assert.deepEqual(resolvePillIndicatorColor("alert"), [251, 191, 36]);

  const alertDot = computeLocalMoteTargets("alert", 3, 0, 0);
  assert.equal(alertDot.tx, 0);
  assert.ok(alertDot.ty > 3.5);
  assert.deepEqual([alertDot.tr, alertDot.tg, alertDot.tb], [251, 191, 36]);

  const doneTip = computeLocalMoteTargets("done", 3, 0, 0);
  assert.deepEqual([doneTip.tr, doneTip.tg, doneTip.tb], [52, 211, 153]);

  const mediaBar = computeLocalMoteTargets("media", 1, 0, 0, [5, 11.5, 7, 4]);
  assert.equal(mediaBar.th, 11.5);
  assert.deepEqual([mediaBar.tr, mediaBar.tg, mediaBar.tb], [167, 139, 250]);
});

test("Phase 1 pill indicator enforces zero yellow Nova clash, zero hazy glow, and zero DOM reflow reads", () => {
  const novaSrc = fs.readFileSync(path.resolve("src/components/Nova.tsx"), "utf8");
  const indicatorSrc = fs.readFileSync(path.resolve("src/components/NovaPillIndicator.tsx"), "utf8");
  const islandSrc = readModuleSource("src/surfaces/IslandSurface.tsx", "src/surfaces/island");
  const stylesSrc = readModuleSource("src/styles.css", "src/styles");

  assert.equal(
    novaSrc.includes("ALERT_RGB"),
    false,
    "Nova mascot must stay pure violet without wrapping purple Nova in a clashing yellow ring"
  );
  assert.ok(
    novaSrc.includes("alignMoonToBottom") &&
      novaSrc.includes("triggerMoonImpact") &&
      novaSrc.includes("triggerMoonWarpPulse") &&
      novaSrc.includes("triggerDoneSmile"),
    "Nova must expose NovaMotionBridge hooks for moon alignment, impact spin, warp pulse, and done smile"
  );

  assert.equal(
    indicatorSrc.includes("clientWidth") || indicatorSrc.includes("getBoundingClientRect"),
    false,
    "NovaPillIndicator must read pillInnerWidthRef instead of causing layout reflows"
  );
  assert.equal(
    indicatorSrc.includes("shadowBlur"),
    false,
    "NovaPillIndicator must keep razor-crisp indicators without hazy glow blur"
  );
  assert.equal(
    islandSrc.includes("nova-pill-waveform") || stylesSrc.includes(".nova-pill-waveform"),
    false,
    "Legacy static .nova-pill-waveform must be fully removed"
  );
  assert.ok(
    islandSrc.includes("formatIdleDateTime") &&
      islandSrc.includes("recentCompletion") &&
      islandSrc.includes("pillInnerWidthRef"),
    "IslandSurface must wire direct Idle Date/Time, Done confirmation, and right-locked width tracking"
  );
  assert.equal(
    islandSrc.includes("welcomeActive") || islandSrc.includes("NOVA Ready"),
    false,
    "Startup intro should unfurl directly into Idle without a redundant NOVA Ready spinner stage"
  );
});
