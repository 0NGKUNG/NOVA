import { readModuleSource } from "./_helpers/readSources.mjs";
import test from "node:test";
import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import ts from "typescript";

async function loadIslandHoverModule() {
  const tsPath = path.resolve("src/lib/islandHover.ts");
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

test("Popover placement opens ABOVE when space above fits, and BELOW only when space above is too compact", async () => {
  const { computePopoverPlacement } = await loadIslandHoverModule();

  // 1. Expanded session island with plenty of space above AND below -> MUST open ABOVE
  const whenSpaceAboveFits = computePopoverPlacement({
    triggerRect: { top: 440, bottom: 468, left: 620, right: 690 },
    desiredHeight: 176,
    menuWidth: 254,
    viewportW: 900,
    viewportH: 690,
    gap: 7,
    margin: 8,
  });
  assert.equal(
    whenSpaceAboveFits.dropDown,
    false,
    "Must open above when there is enough space above, even if space below also fits"
  );
  assert.equal(whenSpaceAboveFits.top, 440 - 176 - 7);

  // 2. Compact island near top of screen (e.g. New chat) -> insufficient space above, opens BELOW
  const whenCompactAtTop = computePopoverPlacement({
    triggerRect: { top: 152, bottom: 180, left: 620, right: 690 },
    desiredHeight: 176,
    menuWidth: 254,
    viewportW: 900,
    viewportH: 690,
    gap: 7,
    margin: 8,
  });
  assert.equal(
    whenCompactAtTop.dropDown,
    true,
    "Must open below when compact island leaves insufficient space above"
  );
  assert.equal(whenCompactAtTop.top, 180 + 7);

  // 3. Small '+' attachment menu in compact island where 82px DOES fit above -> opens ABOVE
  const smallMenuFitsAbove = computePopoverPlacement({
    triggerRect: { top: 152, bottom: 180, left: 48, right: 76 },
    desiredHeight: 82,
    menuWidth: 205,
    viewportW: 900,
    viewportH: 690,
    gap: 9,
    margin: 8,
  });
  assert.equal(
    smallMenuFitsAbove.dropDown,
    false,
    "Small attachment menu should still open above when compact space above is sufficient"
  );

  // 4. Bottom-docked island -> plenty of space above, tiny space below -> opens ABOVE
  const bottomDocked = computePopoverPlacement({
    triggerRect: { top: 628, bottom: 656, left: 200, right: 320 },
    desiredHeight: 260,
    menuWidth: 306,
    viewportW: 900,
    viewportH: 690,
    gap: 6,
    margin: 8,
  });
  assert.equal(bottomDocked.dropDown, false);

  // 5. preferMoreSpace (PastCliHistoryPopover): stays on the taller side even while loading
  // or filtering down to 1-2 items so it never gets trapped in the cramped space above.
  const historyLoadingBelow = computePopoverPlacement({
    triggerRect: { top: 196, bottom: 225, left: 455, right: 545 },
    desiredHeight: 145,
    menuWidth: 440,
    viewportW: 900,
    viewportH: 690,
    gap: 7,
    margin: 8,
    preferMoreSpace: true,
  });
  assert.equal(historyLoadingBelow.dropDown, true);
  assert.equal(historyLoadingBelow.availableHeight, 690 - 225 - 8 - 7);
  assert.equal(historyLoadingBelow.top, 225 + 7);

  // 6. preferMoreSpace still opens ABOVE when there is more vertical space above.
  const historyBottomTrigger = computePopoverPlacement({
    triggerRect: { top: 600, bottom: 628, left: 455, right: 545 },
    desiredHeight: 500,
    menuWidth: 440,
    viewportW: 900,
    viewportH: 690,
    gap: 7,
    margin: 8,
    preferMoreSpace: true,
  });
  assert.equal(historyBottomTrigger.dropDown, false);
  assert.equal(historyBottomTrigger.availableHeight, 600 - 8 - 7);
});

test("Right-docked history placement docks beside the Island when room exists and falls back on narrow monitors", async () => {
  const {
    computeRightDockedPopoverPlacement,
    buildPopoverExtraRects,
    hitTestIslandRegions,
  } = await loadIslandHoverModule();

  // 1. 1600px stage (1920/2560 @ 100%) -> docks cleanly to the right at full 372px width & 674px height
  const wideStage = computeRightDockedPopoverPlacement({
    anchorRect: { top: 8, bottom: 248, left: 420, right: 1180 },
    viewportW: 1600,
    viewportH: 690,
    preferredWidth: 372,
    minWidth: 310,
    gap: 10,
    margin: 8,
  });
  assert.deepEqual(wideStage, {
    top: 8,
    left: 1190,
    width: 372,
    maxHeight: 674,
  });

  // 2. 1536px stage (1080p @ 125%) -> docks cleanly to the right, clamping width to 370px
  const mediumStage = computeRightDockedPopoverPlacement({
    anchorRect: { top: 8, bottom: 248, left: 388, right: 1148 },
    viewportW: 1536,
    viewportH: 690,
    preferredWidth: 372,
    minWidth: 310,
    gap: 10,
    margin: 8,
  });
  assert.deepEqual(mediumStage, {
    top: 8,
    left: 1158,
    width: 370,
    maxHeight: 674,
  });

  // 3. 1280px stage (1080p @ 150%) -> only 242px to the right (< 310px minWidth) -> returns null for below fallback
  const narrowStage = computeRightDockedPopoverPlacement({
    anchorRect: { top: 8, bottom: 248, left: 260, right: 1020 },
    viewportW: 1280,
    viewportH: 690,
    preferredWidth: 372,
    minWidth: 310,
    gap: 10,
    margin: 8,
  });
  assert.equal(narrowStage, null);

  // 4. Horizontal seam bridging between Island (right=1148) and right-docked panel (left=1158)
  const mainRect = { x: 388, y: 8, w: 760, h: 240 };
  const panelRect = { x: 1158, y: 8, w: 370, h: 674 };
  const extras = buildPopoverExtraRects(mainRect, [panelRect], 2);
  assert.equal(extras.length, 1);
  // Crossing the 10px horizontal gap stays inside
  assert.deepEqual(hitTestIslandRegions(1153, 80, mainRect, extras, true), {
    inside: true,
    onMain: false,
  });
  // Inside the lower part of the right panel stays inside
  assert.deepEqual(hitTestIslandRegions(1300, 580, mainRect, extras, true), {
    inside: true,
    onMain: false,
  });
  // Open space below the main island (left of the right panel) is outside so collapse works normally
  assert.deepEqual(hitTestIslandRegions(750, 420, mainRect, extras, true), {
    inside: false,
    onMain: false,
  });
});

test("Hover area equals ONLY main island when closed, and exact (main island U modal) when modal is open", async () => {
  const { buildPopoverExtraRects, hitTestIslandRegions } = await loadIslandHoverModule();

  const mainRect = { x: 30, y: 8, w: 840, h: 188 }; // y: 8..196

  // No modal open -> extraRects is empty, hover area is strictly mainRect
  const closedExtras = buildPopoverExtraRects(mainRect, []);
  assert.deepEqual(closedExtras, []);
  assert.deepEqual(hitTestIslandRegions(200, 100, mainRect, closedExtras, true), {
    inside: true,
    onMain: true,
  });
  assert.deepEqual(hitTestIslandRegions(700, 260, mainRect, closedExtras, true), {
    inside: false,
    onMain: false,
  });

  // Modal open ABOVE and fully enclosed within main island -> no extra protrusion needed
  const enclosedExtras = buildPopoverExtraRects(
    { x: 30, y: 8, w: 840, h: 500 },
    [{ x: 180, y: 170, w: 306, h: 260 }]
  );
  assert.deepEqual(enclosedExtras, []);

  // Modal open BELOW right side (like Smart or Model menu in compact mode) with a 6px visual gap
  const openBelowExtras = buildPopoverExtraRects(mainRect, [
    { x: 590, y: 202, w: 254, h: 180 },
  ]);
  assert.equal(openBelowExtras.length, 1);

  // 1) Seamless bridge across the 6px gap between mainRect (y=196) and modal (y=202)
  assert.deepEqual(hitTestIslandRegions(700, 199, mainRect, openBelowExtras, true), {
    inside: true,
    onMain: false,
  });

  // 2) Inside modal UI -> counts as island hover area, but onMain is false
  assert.deepEqual(hitTestIslandRegions(700, 300, mainRect, openBelowExtras, true), {
    inside: true,
    onMain: false,
  });

  // 3) Moving mouse out of hover area (left of modal / below main island) -> outside, so island + modal can collapse!
  assert.deepEqual(hitTestIslandRegions(300, 260, mainRect, openBelowExtras, true), {
    inside: false,
    onMain: false,
  });
  assert.deepEqual(hitTestIslandRegions(700, 410, mainRect, openBelowExtras, true), {
    inside: false,
    onMain: false,
  });
  assert.deepEqual(hitTestIslandRegions(865, 260, mainRect, openBelowExtras, true), {
    inside: false,
    onMain: false,
  });
});

test("Model and effort panels remain hoverable when effort extends below the model panel", async () => {
  const { buildPopoverExtraRects, hitTestIslandRegions } = await loadIslandHoverModule();
  const mainRect = { x: 30, y: 8, w: 840, h: 188 };
  const modelPanel = { x: 70, y: 43, w: 236, h: 347 };
  const effortPanel = { x: 309, y: 282, w: 168, h: 206 };
  const extras = buildPopoverExtraRects(mainRect, [modelPanel, effortPanel], 2);

  assert.equal(hitTestIslandRegions(170, 320, mainRect, extras, true).inside, true);
  assert.equal(hitTestIslandRegions(308, 320, mainRect, extras, true).inside, true);
  assert.equal(hitTestIslandRegions(350, 470, mainRect, extras, true).inside, true);
  assert.equal(hitTestIslandRegions(500, 470, mainRect, extras, true).inside, false);
});

test("Selecting modal option outside main island disables collapse until mouse returns to main island, then acts normal", async () => {
  const {
    buildPopoverExtraRects,
    hitTestIslandRegions,
    resolvePopoverSelectCollapseLock,
    stepIslandPointerHoverState,
  } = await loadIslandHoverModule();

  const mainRect = { x: 30, y: 8, w: 840, h: 188 }; // y: 8..196
  const modalRect = { x: 590, y: 190, w: 254, h: 190 };

  let suppressCollapse = false;
  let pointerInside = true;

  // Step 1: Modal is open; user moves cursor into modal at (700, 280)
  let extras = buildPopoverExtraRects(mainRect, [modalRect]);
  let hit = hitTestIslandRegions(700, 280, mainRect, extras, true);
  assert.deepEqual(hit, { inside: true, onMain: false });
  let step = stepIslandPointerHoverState({
    inside: hit.inside,
    onMain: hit.onMain,
    suppressCollapseUntilMainReturn: suppressCollapse,
    pointerInside,
  });
  assert.deepEqual(step, { nextSuppressCollapse: false, action: "enter" });

  // Step 1b: If user moves out WITHOUT clicking an option -> collapses immediately!
  const leaveWithoutClickHit = hitTestIslandRegions(350, 280, mainRect, extras, true);
  const leaveWithoutClickStep = stepIslandPointerHoverState({
    inside: leaveWithoutClickHit.inside,
    onMain: leaveWithoutClickHit.onMain,
    suppressCollapseUntilMainReturn: false,
    pointerInside: true,
  });
  assert.deepEqual(leaveWithoutClickStep, {
    nextSuppressCollapse: false,
    action: "leave",
  });

  // Step 2: User clicks a model/permission option at (700, 280) (outside main island)
  suppressCollapse = resolvePopoverSelectCollapseLock(
    700,
    280,
    { x: 700, y: 280 },
    mainRect
  );
  assert.equal(suppressCollapse, true, "Click outside main island must disable collapse");

  // Modal closes -> hover region immediately shrinks back to ONLY main island
  extras = buildPopoverExtraRects(mainRect, []);
  assert.deepEqual(extras, []);

  // Step 3: Mouse is still outside main island at (700, 280) or moves to (650, 310) -> island MUST NOT collapse
  hit = hitTestIslandRegions(650, 310, mainRect, extras, true);
  assert.deepEqual(hit, { inside: false, onMain: false });
  step = stepIslandPointerHoverState({
    inside: hit.inside,
    onMain: hit.onMain,
    suppressCollapseUntilMainReturn: suppressCollapse,
    pointerInside,
  });
  assert.deepEqual(step, { nextSuppressCollapse: true, action: "hold" });
  suppressCollapse = step.nextSuppressCollapse;

  // Step 4: User moves mouse back onto main island at (500, 140) -> re-enables collapse!
  hit = hitTestIslandRegions(500, 140, mainRect, extras, true);
  assert.deepEqual(hit, { inside: true, onMain: true });
  step = stepIslandPointerHoverState({
    inside: hit.inside,
    onMain: hit.onMain,
    suppressCollapseUntilMainReturn: suppressCollapse,
    pointerInside,
  });
  assert.deepEqual(step, { nextSuppressCollapse: false, action: "enter" });
  suppressCollapse = step.nextSuppressCollapse;
  pointerInside = true;

  // Step 5: User later moves mouse out of main island at (500, 250) -> collapses normally!
  hit = hitTestIslandRegions(500, 250, mainRect, extras, true);
  assert.deepEqual(hit, { inside: false, onMain: false });
  step = stepIslandPointerHoverState({
    inside: hit.inside,
    onMain: hit.onMain,
    suppressCollapseUntilMainReturn: suppressCollapse,
    pointerInside,
  });
  assert.deepEqual(step, { nextSuppressCollapse: false, action: "leave" });
});

test("Selecting modal option when cursor is ALREADY inside main island keeps collapse enabled normally", async () => {
  const {
    hitTestIslandRegions,
    resolvePopoverSelectCollapseLock,
    stepIslandPointerHoverState,
  } = await loadIslandHoverModule();

  const expandedMainRect = { x: 30, y: 8, w: 840, h: 480 }; // y: 8..488

  // Modal opened ABOVE inside main island; user clicks option at (240, 260) inside mainRect
  const suppressCollapse = resolvePopoverSelectCollapseLock(
    240,
    260,
    { x: 240, y: 260 },
    expandedMainRect
  );
  assert.equal(
    suppressCollapse,
    false,
    "Click already inside main island must keep normal collapse enabled"
  );

  // Moving mouse out of main island immediately collapses as normal
  const hitOut = hitTestIslandRegions(240, 520, expandedMainRect, [], true);
  const stepOut = stepIslandPointerHoverState({
    inside: hitOut.inside,
    onMain: hitOut.onMain,
    suppressCollapseUntilMainReturn: suppressCollapse,
    pointerInside: true,
  });
  assert.deepEqual(stepOut, { nextSuppressCollapse: false, action: "leave" });
});

test("Universal modal close rule holds collapse when closed outside main island, collapses instantly when already inside, and never locks on island collapse", async () => {
  const {
    buildPopoverExtraRects,
    hitTestIslandRegions,
    resolveModalCloseCollapseLock,
    stepIslandPointerHoverState,
  } = await loadIslandHoverModule();

  const mainRect = { x: 420, y: 8, w: 760, h: 352 }; // y: 8..360
  const tallModal = { x: 520, y: 42, w: 560, h: 420 }; // y: 42..462 (protrudes below mainRect)
  const smallModal = { x: 576, y: 42, w: 448, h: 180 }; // y: 42..222 (completely inside mainRect)

  // 1. Tall modal open: hover region covers (mainRect U tallModal), outside collapses!
  const tallExtras = buildPopoverExtraRects(mainRect, [tallModal], 2);
  assert.equal(tallExtras.length, 1);
  assert.deepEqual(hitTestIslandRegions(800, 440, mainRect, tallExtras, true), {
    inside: true,
    onMain: false,
  });
  assert.deepEqual(hitTestIslandRegions(450, 440, mainRect, tallExtras, true), {
    inside: false,
    onMain: false,
  });

  // 2. Tall modal closes via Save/Cancel/Escape (NOT island collapse) while cursor is at (800, 440) outside mainRect
  const closeOutside = resolveModalCloseCollapseLock({
    isIslandExpanded: true,
    clickX: -1,
    clickY: -1,
    fallbackPointer: { x: 800, y: 440 },
    mainRect,
    remainingExtraRects: [],
    fromRegionUnmount: true,
    pointerWasInside: true,
  });
  assert.equal(closeOutside.shouldSuppress, true);
  assert.equal(closeOutside.onMain, false);

  // While cursor stays outside mainRect -> holds open
  assert.deepEqual(
    stepIslandPointerHoverState({
      inside: false,
      onMain: false,
      suppressCollapseUntilMainReturn: closeOutside.shouldSuppress,
      pointerInside: true,
    }),
    { nextSuppressCollapse: true, action: "hold" }
  );
  // Mouse moves back onto mainRect -> clears lock; then moving out collapses normally
  const backOnMain = stepIslandPointerHoverState({
    inside: true,
    onMain: true,
    suppressCollapseUntilMainReturn: closeOutside.shouldSuppress,
    pointerInside: true,
  });
  assert.deepEqual(backOnMain, { nextSuppressCollapse: false, action: "enter" });
  assert.deepEqual(
    stepIslandPointerHoverState({
      inside: false,
      onMain: false,
      suppressCollapseUntilMainReturn: backOnMain.nextSuppressCollapse,
      pointerInside: true,
    }),
    { nextSuppressCollapse: false, action: "leave" }
  );

  // 3. Small modal fully inside mainRect closes via Confirm/Cancel -> cursor already on mainRect -> instant collapse on leave
  assert.deepEqual(buildPopoverExtraRects(mainRect, [smallModal], 2), []);
  const closeInside = resolveModalCloseCollapseLock({
    isIslandExpanded: true,
    clickX: -1,
    clickY: -1,
    fallbackPointer: { x: 800, y: 180 },
    mainRect,
    remainingExtraRects: [],
    fromRegionUnmount: true,
    pointerWasInside: true,
  });
  assert.equal(closeInside.shouldSuppress, false);
  assert.equal(closeInside.onMain, true);

  // 4. Modal closed BECAUSE the Island itself collapsed (isIslandExpanded: false) -> never locks
  const closeByCollapse = resolveModalCloseCollapseLock({
    isIslandExpanded: false,
    clickX: -1,
    clickY: -1,
    fallbackPointer: { x: 800, y: 440 },
    mainRect,
    remainingExtraRects: [],
    fromRegionUnmount: true,
    pointerWasInside: true,
  });
  assert.equal(closeByCollapse.shouldSuppress, false);

  // 5. Nested modal closes while cursor stays inside remaining parent modal -> does not prematurely lock
  const closeIntoParent = resolveModalCloseCollapseLock({
    isIslandExpanded: true,
    clickX: -1,
    clickY: -1,
    fallbackPointer: { x: 800, y: 420 },
    mainRect,
    remainingExtraRects: tallExtras,
    fromRegionUnmount: true,
    pointerWasInside: true,
  });
  assert.equal(closeIntoParent.shouldSuppress, false);
  assert.equal(closeIntoParent.inRemainingModal, true);

  // 6. Modal unmounts while pointer had already left hover region (collapseDelayMs > 0) -> does not cancel leave
  const closeAfterAlreadyLeft = resolveModalCloseCollapseLock({
    isIslandExpanded: true,
    clickX: -1,
    clickY: -1,
    fallbackPointer: { x: 100, y: 500 },
    mainRect,
    remainingExtraRects: [],
    fromRegionUnmount: true,
    pointerWasInside: false,
  });
  assert.equal(closeAfterAlreadyLeft.shouldSuppress, false);
});

test("Programmatically opened urgent island collapses cleanly once urgent items clear while cursor stays outside", async () => {
  const { stepIslandPointerHoverState } = await loadIslandHoverModule();

  // Cursor was never inside (pointerInside: false), urgent items are still pending -> stays open
  assert.deepEqual(
    stepIslandPointerHoverState({
      inside: false,
      onMain: false,
      suppressCollapseUntilMainReturn: false,
      pointerInside: false,
      allowOutsideCollapse: false,
    }),
    { nextSuppressCollapse: false, action: "none" }
  );

  // Once urgent items clear while cursor is still outside -> triggers leave instead of deadlocking
  assert.deepEqual(
    stepIslandPointerHoverState({
      inside: false,
      onMain: false,
      suppressCollapseUntilMainReturn: false,
      pointerInside: false,
      allowOutsideCollapse: true,
    }),
    { nextSuppressCollapse: false, action: "leave" }
  );
});

test("IslandSurface and modular popover components wire multi-rect hit-testing without legacy bounding-box or ghost-rect bugs", () => {
  const islandSrc = readModuleSource("src/surfaces/IslandSurface.tsx", "src/surfaces/island");
  const popoverSrc = fs.readFileSync(path.resolve("src/components/IslandPopover.tsx"), "utf8");
  const composerSrc = readModuleSource("src/components/AgentComposer.tsx", "src/components/composer");
  const libRs = readModuleSource("src-tauri/src/lib.rs", "src-tauri/src/island_window.rs", "src-tauri/src/window_lifecycle.rs");

  assert.equal(
    islandSrc.includes("heldPopoverRectRef"),
    false,
    "IslandSurface must not hold ghost popover hit-rects after a popover closes"
  );
  assert.ok(
    islandSrc.includes("suppressCollapseUntilMainReturnRef") &&
      islandSrc.includes("ISLAND_POPOVER_SELECT_EVENT") &&
      islandSrc.includes("resolveModalCloseCollapseLock") &&
      islandSrc.includes("collectPopoverExtraRects") &&
      islandSrc.includes("useIslandHoverRegion") &&
      !islandSrc.includes("calendarModalOpenRef"),
    "IslandSurface must enforce the universal multi-rect modal hover & close-return rule across all modals without ad-hoc calendarModalOpenRef locks"
  );
  assert.ok(
    popoverSrc.includes("computePopoverPlacement") &&
      popoverSrc.includes("useIslandHoverRegion") &&
      popoverSrc.includes("notifyIslandModalClose") &&
      composerSrc.includes("notifyIslandPopoverSelect"),
    "Modular popovers and modals must share useIslandHoverRegion for automatic open-region and close-return handling"
  );
  const historySrc = fs.readFileSync(
    path.resolve("src/components/PastCliHistoryPopover.tsx"),
    "utf8"
  );
  const stylesSrc = readModuleSource("src/styles.css", "src/styles");
  assert.ok(
    historySrc.includes("updatePastCliSessionMeta") &&
      historySrc.includes("history-item-project") &&
      historySrc.includes("history-scope-tabs") &&
      !stylesSrc.includes("max-height: 336px"),
    "PastCliHistoryPanel must support project badges, scope toggle, pin/rename, and avoid low CSS list caps"
  );
  assert.ok(
    islandSrc.includes("openedByUrgentRef"),
    "IslandSurface must track urgent-triggered auto-open so it auto-collapses when urgent items clear"
  );
  assert.ok(
    libRs.includes("extra_rects") &&
      libRs.includes("hit_test_island_stage") &&
      libRs.includes("last_rect_seq") &&
      libRs.includes("CalculateNativeWinOcclusion"),
    "Tauri hit-tester must evaluate distinct extra_rects, enforce monotonic IPC sequence ordering, and disable WebView2 window occlusion throttling"
  );
  const sysToolsRs = readModuleSource("src-tauri/src/system_tools");
  assert.ok(
    sysToolsRs.includes("WorkerW") && sysToolsRs.includes("is_foreground_fullscreen_on_monitor"),
    "Fullscreen suppression check must exclude Windows WorkerW/Shell hosts and scope to the island monitor"
  );

  // Verify symmetric pill layout ([Orb] -> centered nova-closed-label -> right NovaPillIndicator slot)
  // and island-first width expansion + Apple blur-glide text reveal
  const labelIdx = islandSrc.indexOf("displayedClosedStatus.text");
  const indicatorSlotIdx = islandSrc.indexOf("nova-pill-indicator-slot", labelIdx);
  const indicatorCanvasIdx = islandSrc.indexOf("<NovaPillIndicator", labelIdx);
  assert.ok(
    labelIdx > 0 && indicatorSlotIdx > labelIdx && indicatorCanvasIdx > labelIdx,
    "Right-side NovaPillIndicator slot and canvas must be placed after the centered pill status label"
  );
  assert.ok(
    islandSrc.includes("shouldExpandIslandFirst") &&
      islandSrc.includes("pillSizerRef") &&
      islandSrc.includes("is-awaiting-island") &&
      islandSrc.includes("nova-pill-blur-glide"),
    "Folded pill must measure incoming text offscreen, expand the island capsule first, and reveal text with Apple blur-glide"
  );

  // Verify hit_test_island_stage has zero top/bottom bezel cushion or side pad_x
  // so moving the cursor in the top gap above the pill NEVER triggers an expand/collapse loop!
  assert.equal(
    libRs.includes("let pad_x ="),
    false,
    "hit_test_island_stage must not inflate horizontal pill bounds with pad_x"
  );
  assert.equal(
    libRs.includes("-6.0"),
    false,
    "hit_test_island_stage must not extend hover detection into the top gap above the island"
  );

  // Verify reload/HMR-safe monotonic IPC sequence counters so reloaded WebViews never get
  // expanded hit-rects silently dropped by Rust's last_rect_seq / last_exp_seq guard
  const clientSrc = readModuleSource("src/lib/novaClient.ts", "src/lib/api");
  assert.ok(
    clientSrc.includes("createReloadSafeSeqBase") &&
      !clientSrc.includes("let nextIslandRectSeq = 1;") &&
      !clientSrc.includes("let nextIslandExpSeq = 1;"),
    "novaClient must seed island IPC sequence numbers from a reload-safe monotonic floor so WebView reloads never drop expanded hit-rects"
  );
  assert.ok(
    islandSrc.includes("if (!supernovaActiveRef.current) return;"),
    "Supernova onIntroFrame must bail out immediately if the user already opened the expanded Island"
  );
  assert.ok(
    islandSrc.includes("isSettledExpandedRef") &&
      islandSrc.includes("nova-module-tab-ink") &&
      islandSrc.includes("nova-tab-panel-stage"),
    "Already-expanded tab switches must lock Nova orb position (zero vertical bounce) and animate sliding tab ink + directional panel stage"
  );
});

test("Agent usage grouping nests each usage window strictly under its own model group heading", async () => {
  const tsPath = path.resolve("src/agents/registry.ts");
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
  const { groupUsageWindows, encodeModelSelection, decodeModelSelection } = await import(dataUrl);

  const grouped = groupUsageWindows([
    { id: "g-w", name: "Weekly Limit Remaining", group: "GEMINI MODELS", window: "weekly", remainingPercent: 51 },
    { id: "g-5h", name: "Five Hour Limit Remaining", group: "GEMINI MODELS", window: "5h", remainingPercent: 100 },
    { id: "c-w", name: "Weekly Limit Remaining", group: "CLAUDE AND GPT MODELS", window: "weekly", remainingPercent: 100 },
    { id: "c-5h", name: "Five Hour Limit Remaining", group: "CLAUDE AND GPT MODELS", window: "5h", remainingPercent: 100 },
  ]);

  assert.equal(grouped.length, 2);
  assert.equal(grouped[0].group, "GEMINI MODELS");
  assert.deepEqual(grouped[0].windows.map((w) => w.id), ["g-w", "g-5h"]);
  assert.equal(grouped[1].group, "CLAUDE AND GPT MODELS");
  assert.deepEqual(grouped[1].windows.map((w) => w.id), ["c-w", "c-5h"]);

  // Verify slug-encoded (AGY) vs flag-separated (Codex) model+effort round-tripping
  const agyDesc = {
    id: "agy",
    models: [{ id: "gemini-4-carbon", name: "4 Carbon", supportedEfforts: ["low", "medium"], defaultEffort: "low", effortInSlug: true }],
  };
  assert.deepEqual(encodeModelSelection(agyDesc, "gemini-4-carbon", "low"), {
    model: "gemini-4-carbon-low",
    effort: null,
  });
  assert.deepEqual(decodeModelSelection(agyDesc, "gemini-4-carbon-medium", null), {
    modelId: "gemini-4-carbon",
    effort: "medium",
  });

  const codexDesc = {
    id: "codex_cli",
    models: [{ id: "gpt-5.4", name: "GPT-5.4", supportedEfforts: ["low", "medium", "high"], defaultEffort: "medium", effortInSlug: false }],
  };
  assert.deepEqual(encodeModelSelection(codexDesc, "gpt-5.4", "high"), {
    model: "gpt-5.4",
    effort: "high",
  });
  assert.deepEqual(decodeModelSelection(codexDesc, "gpt-5.4", "high"), {
    modelId: "gpt-5.4",
    effort: "high",
  });
});

test("PastCliHistoryPopover list is strictly locked to vertical scrolling with zero horizontal pan/overscroll", () => {
  const css = readModuleSource("src/styles.css", "src/styles");
  const popoverSrc = fs.readFileSync(
    path.resolve("src/components/PastCliHistoryPopover.tsx"),
    "utf8"
  );

  // Every .history-popover-list block must lock horizontal overflow, overscroll, and touch panning
  const listBlocks = [...css.matchAll(/\.history-popover-list\s*\{([^}]*)\}/g)].map((m) => m[1]);
  assert.ok(listBlocks.length >= 1, "Expected .history-popover-list CSS rules");
  for (const block of listBlocks) {
    assert.match(block, /overflow-y:\s*auto/);
    assert.match(block, /overflow-x:\s*hidden/);
    assert.match(block, /overscroll-behavior:\s*none/);
    assert.match(block, /touch-action:\s*pan-y/);
  }

  // Row titles must wrap unbreakable tokens and rows must clamp width to 100%
  assert.match(
    css,
    /\.history-popover-item\s*\{[^}]*min-width:\s*0;[^}]*max-width:\s*100%;[^}]*overflow:\s*hidden;/s
  );
  assert.match(
    css,
    /\.history-item-title\s*\{[^}]*overflow-wrap:\s*anywhere;/s
  );

  // Island root must also disable viewport overscroll bounce
  assert.match(
    css,
    /html\[data-surface="island"\],\s*body\[data-surface="island"\]\s*\{[^}]*overflow:\s*hidden;[^}]*overscroll-behavior:\s*none;/s
  );
});

test("Right-docked Notifications and Chat History share the right space exclusively", () => {
  const islandPopoverSrc = fs.readFileSync(
    path.resolve("src/components/IslandPopover.tsx"),
    "utf8"
  );
  const notiPopoverSrc = fs.readFileSync(
    path.resolve("src/components/NotificationsPopover.tsx"),
    "utf8"
  );
  const historyPopoverSrc = fs.readFileSync(
    path.resolve("src/components/PastCliHistoryPopover.tsx"),
    "utf8"
  );
  const focusPopoverSrc = fs.readFileSync(
    path.resolve("src/components/FocusPopover.tsx"),
    "utf8"
  );

  // Right-docked popovers anchor to the right side of .nova-island-shell
  assert.match(notiPopoverSrc, /dockRightOfSelector:\s*"\.nova-island-shell"/);
  assert.match(focusPopoverSrc, /dockRightOfSelector:\s*"\.nova-island-shell"/);

  // IslandPopover coordinates mutual exclusion via ISLAND_RIGHT_DOCK_OPEN_EVENT
  assert.match(islandPopoverSrc, /export const ISLAND_RIGHT_DOCK_OPEN_EVENT/);
  assert.match(islandPopoverSrc, /window\.dispatchEvent\(/);
  assert.match(islandPopoverSrc, /window\.addEventListener\(ISLAND_RIGHT_DOCK_OPEN_EVENT/);
  assert.match(islandPopoverSrc, /ownerId\s*&&\s*ownerId\s*!==\s*rightDockOwnerId/);
});

test("Collapsed Island pill eliminates idle ghost flex gap and enforces exact horizontal screen centering", () => {
  const stylesCss = readModuleSource("src/styles.css", "src/styles");
  const notificationsCss = fs.readFileSync(path.resolve("src/styles/notifications.css"), "utf8");
  const islandSrc = readModuleSource("src/surfaces/IslandSurface.tsx", "src/surfaces/island");
  const libRs = readModuleSource("src-tauri/src/lib.rs", "src-tauri/src/island_window.rs", "src-tauri/src/window_lifecycle.rs");

  assert.match(stylesCss, /\.nova-closed-status\s*\{[^}]*gap:\s*0;/s);
  assert.match(
    stylesCss,
    /\.nova-pill-indicator-slot\s*\{[^}]*margin-left:\s*10px;/s
  );
  assert.match(
    stylesCss,
    /\.nova-pill-indicator-slot\.is-idle\s*\{[^}]*width:\s*0;[^}]*margin-left:\s*0;/s
  );
  assert.match(
    notificationsCss,
    /\.nova-pill-noti-badge\s*\{[^}]*margin-left:\s*8px;/s
  );

  assert.ok(
    islandSrc.includes("readLiveViewportSize") &&
      islandSrc.includes("measurePillSizerWidth") &&
      islandSrc.includes("showIdleNotiBadge") &&
      islandSrc.includes("if (viewportEl) ro.observe(viewportEl)"),
    "IslandSurface must measure sizer with getBoundingClientRect, observe viewport resizes, and retarget on idle notification badge changes"
  );
  assert.ok(
    libRs.includes("compute_centered_stage_bounds") &&
      libRs.includes("WindowEvent::ScaleFactorChanged"),
    "lib.rs must center the stage window using compute_centered_stage_bounds and re-center on ScaleFactorChanged"
  );
});
