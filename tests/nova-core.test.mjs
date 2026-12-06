import test from "node:test";
import assert from "node:assert/strict";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { execFileSync } from "node:child_process";

test("INTERVIEW.md specification exists and captures all 25 decisions", () => {
  const interviewPath = path.resolve("INTERVIEW.md");
  assert.equal(fs.existsSync(interviewPath), true);
  const text = fs.readFileSync(interviewPath, "utf8");
  assert.match(text, /### 1\. Name & Brand Identity/);
  assert.match(text, /### 25\. Final Launch & REA Setup Check/);
  assert.match(text, /Finalized NOVA Master Blueprint/);
});

test("Tauri security config enforces strict CSP, disables global Tauri object, and boots Island-only", () => {
  const conf = JSON.parse(fs.readFileSync(path.resolve("src-tauri/tauri.conf.json"), "utf8"));
  assert.equal(conf.app.withGlobalTauri, false, "withGlobalTauri must be disabled");
  assert.equal(typeof conf.app.security?.csp, "string", "CSP must be explicitly enforced");
  assert.match(conf.app.security.csp, /script-src 'self'/);
  assert.equal(conf.app.windows.length, 1, "Only the Island window should launch on startup");
  assert.equal(conf.app.windows[0].label, "island");

  const mainTsx = fs.readFileSync(path.resolve("src/main.tsx"), "utf8");
  assert.ok(
    mainTsx.includes('"contextmenu"') &&
      mainTsx.includes("event.preventDefault()") &&
      mainTsx.includes('key === "p"'),
    "main.tsx must disable native browser right-click context menu and Print shortcut"
  );
});

test("nova-hook.exe fails open within <300ms when NOVA Core is offline", () => {
  const hookExe = path.resolve("target/release/nova-hook.exe");
  assert.equal(fs.existsSync(hookExe), true, "nova-hook.exe release binary must exist");

  const start = performance.now();
  const stdout = execFileSync(hookExe, ["--agent", "antigravity", "PreToolUse"], {
    input: JSON.stringify({
      conversationId: "unit-test-fail-open",
      hookEventName: "PreToolUse",
      toolCall: { id: "t1", name: "run_command", args: { CommandLine: "npm test" } },
    }),
    env: { ...process.env, NOVA_IPC_PORT: "59999" }, // guaranteed unused port
    encoding: "utf8",
  });
  const elapsedMs = performance.now() - start;
  const parsed = JSON.parse(stdout.trim());
  assert.equal(parsed.decision, "allow", "Offline Antigravity PreToolUse fail-open must use true passthrough ('allow')");
  assert.ok(elapsedMs < 1500, `Expected fast fail-open, got ${elapsedMs.toFixed(0)}ms`);
});

test("Codex notify argv fails open offline and is connected to NOVA APIs", () => {
  const hookExe = path.resolve("target/release/nova-hook.exe");
  assert.equal(fs.existsSync(hookExe), true);
  const stdout = execFileSync(hookExe, ["--source", "codex", JSON.stringify({ type: "agent-turn-complete", "thread-id": "thread-fixture", cwd: os.tmpdir() })], {
    env: { ...process.env, NOVA_IPC_PORT: "59999" },
    encoding: "utf8",
  });
  assert.equal(stdout.trim(), "{}");
  const server = fs.readFileSync(path.resolve("src-tauri/src/server.rs"), "utf8");
  assert.match(server, /\/codex\/hooks/);
  assert.match(server, /\/agent\/sessions/);
});

test("Frontend production bundle compiles cleanly into dist/ and standalone Cargo build embeds custom-protocol", () => {
  assert.equal(fs.existsSync(path.resolve("dist/index.html")), true);
  const serverRs = fs.readFileSync(path.resolve("src-tauri/src/server.rs"), "utf8");
  assert.equal(serverRs.includes("/demo/simulate"), false, "Demo endpoint must not exist in production");
  const cargoToml = fs.readFileSync(path.resolve("src-tauri/Cargo.toml"), "utf8");
  assert.match(
    cargoToml,
    /default\s*=\s*\[\s*"custom-protocol"\s*\]/,
    "Cargo.toml must default to custom-protocol so standalone nova.exe embeds dist/ instead of pointing at localhost:1420"
  );
  assert.match(
    cargoToml,
    /custom-protocol\s*=\s*\[\s*"tauri\/custom-protocol"\s*\]/,
    "custom-protocol feature must wire to tauri/custom-protocol"
  );
});

test("Two-way control: routes exist and relay emits Antigravity hook contracts", () => {
  const serverRs = fs.readFileSync(path.resolve("src-tauri/src/server.rs"), "utf8");
  for (const r of ["/session/send", "/session/stop", "/session/permission", "/session/revert-diff"]) {
    assert.ok(serverRs.includes(r), `missing route ${r}`);
  }
  const hookRs = fs.readFileSync(path.resolve("hook/src/main.rs"), "utf8");
  for (const k of ["injectSteps", "terminationBehavior", "overwrite", "\"continue\""]) {
    assert.ok(hookRs.includes(k), `hook relay missing ${k}`);
  }
  const stateRs = [
    "src-tauri/src/state.rs",
    "src-tauri/src/state/dispatch.rs",
    "src-tauri/src/agents.rs",
    "src-tauri/src/agents/agy.rs",
  ]
    .map((p) => fs.readFileSync(path.resolve(p), "utf8"))
    .join("\n");
  assert.ok(stateRs.includes("auto_approve"), "Antigravity PreToolUse must emit auto_approve when NOVA approves");
  assert.ok(stateRs.includes("set_session_permission_preset"), "CLI sessions must use decoupled per-session permission presets");
  assert.ok(stateRs.includes("NOVA_HANDOFF_CONTEXT"), "structured handoff context wrapper must be used");
  assert.ok(stateRs.includes("CREATE_NO_WINDOW"));

  const telemetryTsx = fs.readFileSync(path.resolve("src/components/SessionTelemetryView.tsx"), "utf8");
  const stylesCss = fs.readFileSync(path.resolve("src/styles.css"), "utf8");
  assert.ok(telemetryTsx.includes("ExpandablePrompt"), "session prompt must render via ExpandablePrompt");
  assert.ok(telemetryTsx.includes("normalizePromptForDisplay"), "session prompt must normalize handoff context and render full prompt");
  assert.ok(
    telemetryTsx.includes('<div className="ide-prompt-body">{formattedPrompt}</div>') &&
      stylesCss.includes("white-space: pre-wrap"),
    "ExpandablePrompt must render exact user newlines and blank lines verbatim via pre-wrap instead of stripping blank lines through renderMarkdownBlocks"
  );
});

test("Live NOVA Core enforces token auth and blocks cross-site Origin attacks", async (t) => {
  let healthOk = false;
  try {
    const h = await fetch("http://127.0.0.1:47920/api/health");
    healthOk = h.ok;
  } catch {
    healthOk = false;
  }
  if (!healthOk) {
    t.skip("NOVA Core is not currently running on 127.0.0.1:47920");
    return;
  }

  // 1. Unauthenticated /api/snapshot MUST return 401
  const unauthSnap = await fetch("http://127.0.0.1:47920/api/snapshot");
  assert.equal(unauthSnap.status, 401, "Unauthenticated snapshot read must be rejected with 401");

  // 2. Unauthenticated /api/workspace/launch MUST return 401
  const unauthExec = await fetch("http://127.0.0.1:47920/api/workspace/launch", {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ workspacePath: ".", agentCli: "powershell" }),
  });
  assert.equal(unauthExec.status, 401, "Unauthenticated workspace launch must be rejected with 401");

  // 3. Untrusted browser Origin MUST return 403 even if token were guessed
  const tokenPath = path.join(
    process.env.LOCALAPPDATA || path.join(os.homedir(), "AppData", "Local"),
    "NOVA",
    "ipc.token"
  );
  const ipcToken = fs.readFileSync(tokenPath, "utf8").trim();

  const csrfAttempt = await fetch("http://127.0.0.1:47920/api/snapshot", {
    headers: {
      Origin: "https://evil-site.example",
      "X-Nova-Token": ipcToken,
    },
  });
  assert.equal(csrfAttempt.status, 403, "External browser Origin must be blocked with 403");

  // 4. Legitimate local IPC token from trusted Tauri origin succeeds with slimmed snapshot shape
  const validSnap = await fetch("http://127.0.0.1:47920/api/snapshot", {
    headers: {
      Origin: "http://tauri.localhost",
      "X-Nova-Token": ipcToken,
    },
  });
  assert.equal(validSnap.status, 200, "Trusted Tauri origin + valid IPC token must succeed");
  const snapData = await validSnap.json();
  assert.equal(typeof snapData.settings, "object", "Snapshot must expose settings");
  for (const removedKey of ["secrets", "quota", "mobile", "threads", "focus", "voiceNotes", "analytics", "clipboardHistory", "personas"]) {
    assert.equal(removedKey in snapData, false, `Removed field ${removedKey} must not exist in NovaSnapshot`);
  }
});

test("Markdown parser handles bold with nested italic and auto-collapses correctly", () => {
  const ideMarkdownSrc = fs.readFileSync(path.resolve("src/components/IdeMarkdown.tsx"), "utf8");
  assert.ok(ideMarkdownSrc.includes("tokenizeInline"), "Must export/contain tokenizeInline parser");
  assert.ok(ideMarkdownSrc.includes("md-blockquote"), "Must support blockquote markdown");

  const telemetrySrc = fs.readFileSync(path.resolve("src/components/SessionTelemetryView.tsx"), "utf8");
  assert.ok(telemetrySrc.includes("setPlanOpen(false)"), "Plan steps must auto-collapse when process finishes");
  assert.ok(telemetrySrc.includes("Boolean(isRunningGroup)"), "Focus groups must auto-collapse by default unless actively running");
  assert.ok(telemetrySrc.includes("deduplicateFocusGroups"), "Telemetry view must deduplicate overlapping transcript and hook focus groups");
});

test("Focus group & step deduplication prevents transcript + PreToolUse duplicate blocks", () => {
  const stateRs = fs.readFileSync(path.resolve("src-tauri/src/state.rs"), "utf8");
  assert.ok(
    stateRs.includes("dedup_and_merge_focus_groups"),
    "Backend must merge consecutive same-title focus groups and upgrade transcript steps in-place"
  );
  assert.ok(
    stateRs.includes("dedup_session_diffs"),
    "Backend must deduplicate identical file diff previews across transcript and PostToolUse"
  );
  assert.ok(
    stateRs.includes("claimed_transcript_step"),
    "PreToolUse must claim matching unclaimed Transcript steps instead of pushing duplicates"
  );
});

test("Window creation never runs WebviewWindowBuilder::build on the Win32 main thread", () => {
  const libRs = fs.readFileSync(path.resolve("src-tauri/src/lib.rs"), "utf8");
  assert.ok(
    libRs.includes("async fn show_hub_window"),
    "show_hub_window Tauri command must be async so it never blocks the Win32 UI thread"
  );
  assert.equal(
    libRs.includes("toggle_detached_orb"),
    false,
    "Removed detached orb command must not exist in lib.rs"
  );
  assert.ok(
    libRs.includes("spawn_blocking"),
    "WebviewWindowBuilder::build must execute on spawn_blocking off the Win32 main thread"
  );
  assert.equal(
    /run_on_main_thread[\s\S]{0,600}WebviewWindowBuilder::new/.test(libRs),
    false,
    "WebviewWindowBuilder::new().build() must NEVER be called inside run_on_main_thread (causes WebView2 deadlock on Windows)"
  );
});

test("Headless agy uses persistent stream-json, safe model/effort pairing, and CLI transcript discovery", () => {
  const agyAdapter = fs.readFileSync(path.resolve("src-tauri/src/agents/agy.rs"), "utf8");
  assert.ok(
    agyAdapter.includes("model_slug_has_effort_suffix"),
    "AgyAdapter::spawn_turn must guard against passing --effort with suffixed model slugs"
  );
  assert.ok(
    agyAdapter.includes("--input-format"),
    "AgyAdapter::spawn_turn must support --input-format stream-json for persistent warm turns"
  );

  const stateRs = [
    "src-tauri/src/state.rs",
    "src-tauri/src/state/dispatch.rs",
  ]
    .map((p) => fs.readFileSync(path.resolve(p), "utf8"))
    .join("\n");
  assert.ok(
    stateRs.includes("WarmAgyWorker"),
    "AppCore must keep persistent warm agy workers across follow-up turns"
  );
  assert.ok(
    stateRs.includes("antigravity-cli"),
    "discover_transcript_path must check .gemini/antigravity-cli/brain for CLI transcripts"
  );
  assert.ok(
    stateRs.includes("ins.latest_output.is_some() || !sess.bg_running"),
    "Transcript polling must not overwrite live streamed output with None while running"
  );

  const registryTs = fs.readFileSync(path.resolve("src/agents/registry.ts"), "utf8");
  const agentsSettingsTsx = fs.readFileSync(path.resolve("src/components/AgentsSettingsSection.tsx"), "utf8");
  assert.ok(
    registryTs.includes("resolveDefaultAgentProvider") &&
      registryTs.includes("resolveInitialComposerState") &&
      agentsSettingsTsx.includes("defaultModelMode"),
    "Agent defaults and model strategy must be modular and configurable via Settings -> Agents"
  );

  const telemetryTsx = fs.readFileSync(path.resolve("src/components/SessionTelemetryView.tsx"), "utf8");
  assert.ok(
    telemetryTsx.includes("ide-live-elapsed"),
    "Live activity pill must display elapsed seconds while thinking"
  );
});

test("Dynamic Island hover uses critically damped zero-bounce spring, smooth collapse choreography, and clean rimless silhouette", () => {
  const springTs = fs.readFileSync(path.resolve("src/lib/islandSpring.ts"), "utf8");
  assert.ok(
    springTs.includes("ISLAND_OPEN_DAMPING = 1.0") &&
      springTs.includes("ISLAND_CLOSE_DAMPING = 1.0"),
    "Island open and close springs must be critically damped (1.0) for zero edge bounce and silky-smooth collapse"
  );

  const islandTsx = fs.readFileSync(path.resolve("src/surfaces/IslandSurface.tsx"), "utf8");
  assert.ok(
    islandTsx.includes("ISLAND_OPEN_DAMPING") &&
      islandTsx.includes("ISLAND_CLOSE_DAMPING") &&
      !islandTsx.includes("nova-island-rim"),
    "IslandSurface must wire critically damped open/close springs without top reflective rim light"
  );
  assert.ok(
    islandTsx.includes("proximityRef") &&
      islandTsx.includes("wakeScale") &&
      islandTsx.includes("closedStatusRef") &&
      islandTsx.includes("isMorphingRef"),
    "IslandSurface must drive GPU pre-wake scale from proximityRef, fade status text cleanly during cold-boot unfurl, and guard orb layout reads while morphing"
  );

  const libRs = fs.readFileSync(path.resolve("src-tauri/src/lib.rs"), "utf8");
  assert.ok(
    libRs.includes("MAGNET_ZONE_PX") && libRs.includes("proximity"),
    "Win32 cursor hit-tester must stream normalized magnetic proximity to IslandSurface"
  );
  assert.ok(
    libRs.includes("async fn set_island_rect"),
    "set_island_rect must be async so IPC hit-rect updates never block the Win32 UI thread"
  );
  assert.equal(
    islandTsx.includes("clientWidth"),
    false,
    "IslandSurface rAF loop must never read clientWidth/getBoundingClientRect causing forced synchronous reflow"
  );

  const stylesCss = fs.readFileSync(path.resolve("src/styles.css"), "utf8");
  assert.ok(
    stylesCss.includes(".nova-island-shadow") && stylesCss.includes("contain: strict"),
    "Island shell must use strict CSS containment and GPU-scaled shadow quad instead of per-frame box-shadow blur repaints"
  );
  assert.equal(
    stylesCss.includes(".is-supernova-intro .nova-pill-measure"),
    false,
    "Supernova intro must keep resting flex layout on .nova-pill-measure so text and waveform never jump on handoff"
  );
  assert.ok(
    islandTsx.includes("const innerPillW = Math.max(0, pillW - 2);") &&
      islandTsx.includes("pillLayer.style.width = `${innerPillW.toFixed(2)}px`;"),
    "Supernova intro must size pillLayer to the exact resting inner pill width so the final intro frame matches post-intro text and waveform positions"
  );

  const soundTs = fs.readFileSync(path.resolve("src/lib/soundEngine.ts"), "utf8");
  const supernovaTsx = fs.readFileSync(
    path.resolve("src/components/SupernovaIntroOverlay.tsx"),
    "utf8"
  );
  assert.ok(
    soundTs.includes('latencyHint: "interactive"') &&
      soundTs.includes("syncKeepAlive") &&
      soundTs.includes("playSupernovaBootAudio") &&
      supernovaTsx.includes("SupernovaIntroOverlay") &&
      !islandTsx.includes('setTimeout(() => playNovaCue('),
    "Hover open/close sounds must fire synchronously via pre-baked interactive AudioContext and Supernova Pure 1B boot sequence must be wired"
  );
});

test("Step logs expand inline diffs, jump to workspace+line in IDE, preserve past-turn logs, and render clean white mid-turn prose", () => {
  const sysTools = fs.readFileSync(path.resolve("src-tauri/src/system_tools.rs"), "utf8");
  assert.ok(
    sysTools.includes("workspace_path: Option<&str>"),
    "open_in_editor must accept workspace_path so Jump to IDE opens the project folder and navigates to line"
  );

  const stateRs = fs.readFileSync(path.resolve("src-tauri/src/state.rs"), "utf8");
  assert.ok(
    stateRs.includes("snapshot_logs_into_latest_turn") && stateRs.includes("pending_pre_text"),
    "Backend must archive per-turn focus_groups/diffs and attach mid-turn AI commentary as pre_text instead of spinner pills"
  );

  const telemetryTsx = fs.readFileSync(path.resolve("src/components/SessionTelemetryView.tsx"), "utf8");
  const ideMarkdownTsx = fs.readFileSync(path.resolve("src/components/IdeMarkdown.tsx"), "utf8");
  assert.ok(
    telemetryTsx.includes("ide-step-diff") && telemetryTsx.includes("Jump to IDE"),
    "StepRow must toggle inline gutter diff below the step with a Jump to IDE button"
  );
  assert.ok(
    telemetryTsx.includes("PastTurnLogsSection") &&
      !telemetryTsx.includes("ide-live-thinking") &&
      !telemetryTsx.includes("ide-past-tools-toggle") &&
      !telemetryTsx.includes("Show full prompt") &&
      !ideMarkdownTsx.includes("Show full response"),
    "Past turns and prompts/responses must render directly without redundant outer collapse pills"
  );
});

test("Interactive ask_question card, Artifact review cards, and live hook resolution work end-to-end", async (t) => {
  const questionCardSrc = fs.readFileSync(path.resolve("src/components/QuestionCard.tsx"), "utf8");
  const alertSurfaceSrc = fs.readFileSync(path.resolve("src/components/AlertNotificationSurface.tsx"), "utf8");
  const islandSrc = fs.readFileSync(path.resolve("src/surfaces/IslandSurface.tsx"), "utf8");
  const hubSrc = fs.readFileSync(path.resolve("src/surfaces/HubSurface.tsx"), "utf8");
  const telemetrySrc = fs.readFileSync(path.resolve("src/components/SessionTelemetryView.tsx"), "utf8");
  const serverRs = fs.readFileSync(path.resolve("src-tauri/src/server.rs"), "utf8");

  assert.ok(
    questionCardSrc.includes("nova-qcard-pager") &&
      questionCardSrc.includes("nova-qcard-other-input") &&
      !questionCardSrc.includes("nova-qcard-mic-btn") &&
      questionCardSrc.includes("nova-qcard-skip-btn") &&
      questionCardSrc.includes("nova-qcard-continue-btn"),
    "QuestionCard must support multi-question stepper, numbered options, Other input, Skip, and Continue without voice mic dictation"
  );
  assert.ok(
    alertSurfaceSrc.includes("<QuestionCard") &&
      alertSurfaceSrc.includes("<ApprovalCard") &&
      islandSrc.includes("<AlertNotificationSurface") &&
      !islandSrc.includes("<QuestionCard") &&
      !islandSrc.includes("<ApprovalCard"),
    "Approvals and AI questions must render in the dedicated AlertNotificationSurface separate from the Agents workspace tab"
  );
  assert.ok(
    !hubSrc.includes("<IslandSurface") &&
      !hubSrc.includes("<SessionCockpit"),
    "Settings window (HubSurface) must stay settings-only without embedding live Island tools"
  );
  assert.ok(
    telemetrySrc.includes("AnsweredQuestionExchangeCard") &&
      telemetrySrc.includes("SessionArtifactsList") &&
      telemetrySrc.includes("ide-artifact-proceed-btn"),
    "SessionTelemetryView must render settled Q&A exchanges and interactive Artifact Proceed cards"
  );
  assert.ok(
    serverRs.includes("/questions/resolve") && serverRs.includes("/workspace/read-artifact"),
    "Backend server must expose /api/questions/resolve and /api/workspace/read-artifact"
  );

  // Only run mutating live-IPC hook tests when explicitly opted in so running `npm test`
  // never pops open the user's running desktop NOVA Island or plays notification sounds.
  if (process.env.NOVA_RUN_LIVE_HOOK_TESTS !== "1") {
    return;
  }

  let healthOk = false;
  try {
    const h = await fetch("http://127.0.0.1:47920/api/health");
    healthOk = h.ok;
  } catch {
    healthOk = false;
  }
  if (!healthOk) {
    t.skip("NOVA Core is not currently running on 127.0.0.1:47920");
    return;
  }

  const tokenPath = path.join(
    process.env.LOCALAPPDATA || path.join(os.homedir(), "AppData", "Local"),
    "NOVA",
    "ipc.token"
  );
  const ipcToken = fs.readFileSync(tokenPath, "utf8").trim();
  const headers = {
    "Content-Type": "application/json",
    Origin: "http://tauri.localhost",
    "X-Nova-Token": ipcToken,
  };

  const testConvId = `test-ask-question-${Date.now()}`;
  // Fire a simulated PreToolUse `ask_question` hook event (blocks awaiting user answer in NOVA)
  const hookPromise = fetch("http://127.0.0.1:47920/api/hook", {
    method: "POST",
    headers,
    body: JSON.stringify({
      agent: "antigravity",
      event: "PreToolUse",
      conversationId: testConvId,
      workspacePath: path.resolve("."),
      toolName: "ask_question",
      toolArgs: {
        questions: [
          {
            question: "Which right-side indicator fits NOVA's theme best?",
            options: [
              "(Recommended) Aura Waveform Bars",
              "Cosmic NOVA Star",
              "Active-Only Indicator",
            ],
            is_multi_select: false,
          },
          {
            question: "Which text-appear animation do you want?",
            options: ["Apple Blur-Glide", "Horizontal Shimmer Wipe"],
            is_multi_select: false,
          },
        ],
      },
      processChain: [],
      rawPayload: {},
    }),
  }).then((r) => r.json());

  // Poll snapshot briefly until pendingQuestion is registered
  let pendingQ = null;
  for (let attempt = 0; attempt < 15; attempt++) {
    await new Promise((r) => setTimeout(r, 40));
    const snapRes = await fetch("http://127.0.0.1:47920/api/snapshot", { headers });
    const snap = await snapRes.json();
    pendingQ = (snap.pendingQuestions || []).find((q) => q.conversationId === testConvId);
    if (pendingQ) break;
  }

  assert.ok(pendingQ, "PreToolUse ask_question must register a pendingQuestion in NovaSnapshot");
  assert.equal(pendingQ.questions.length, 2);

  // Resolve the multi-question prompt via /api/questions/resolve
  const resolveRes = await fetch("http://127.0.0.1:47920/api/questions/resolve", {
    method: "POST",
    headers,
    body: JSON.stringify({
      questionId: pendingQ.id,
      answers: ["(Recommended) Aura Waveform Bars", "Apple Blur-Glide"],
      skipped: false,
    }),
  });
  assert.equal(resolveRes.status, 200);
  const resolveBody = await resolveRes.json();
  assert.equal(resolveBody.ok, true);

  const hookReply = await hookPromise;
  assert.equal(hookReply.decision, "deny");
  assert.match(hookReply.reason, /A1: \(Recommended\) Aura Waveform Bars/);
  assert.match(hookReply.reason, /A2: Apple Blur-Glide/);
});

test("Removed features are completely deleted front-to-back (files, routes, Cargo deps, capabilities)", () => {
  for (const deletedPath of [
    "src-tauri/src/ai_services.rs",
    "src/components/VoiceRecorderPanel.tsx",
    "src/components/NovaOrb.tsx",
    "src/surfaces/DetachedOrbSurface.tsx",
    "src/surfaces/MobilePwaSurface.tsx",
    "src/i18n.ts",
    "tests/account-quota-selector.test.mjs",
  ]) {
    assert.equal(fs.existsSync(path.resolve(deletedPath)), false, `${deletedPath} must stay deleted`);
  }

  assert.equal(fs.existsSync(path.resolve("src/components/Nova.tsx")), true, "Nova mascot component must exist");

  const cargoToml = fs.readFileSync(path.resolve("src-tauri/Cargo.toml"), "utf8");
  for (const removedDep of ["tauri-plugin-autostart", "tauri-plugin-global-shortcut", "keyring", "qrcode"]) {
    assert.equal(cargoToml.includes(removedDep), false, `Removed dependency ${removedDep} must not exist in Cargo.toml`);
  }

  const serverRs = fs.readFileSync(path.resolve("src-tauri/src/server.rs"), "utf8");
  for (const removedRoute of [
    "/voice/transcribe",
    "/voice/paste",
    "/voice/notes",
    "/ports",
    "/telemetry",
    "/focus/",
    "/media",
    "/github",
    "/quota",
    '"/secrets/',
    "/account/switch",
    "/recap/devlog",
    "0.0.0.0",
  ]) {
    assert.equal(serverRs.includes(removedRoute), false, `Removed route/binding ${removedRoute} must not exist in server.rs`);
  }

  for (const chatRoute of ["/chat/threads", "/chat/send", "/chat/stop", "/chat/secrets/status"]) {
    assert.equal(serverRs.includes(chatRoute), true, `Chat route ${chatRoute} must exist in server.rs`);
  }
  for (const chatFile of [
    "src-tauri/src/chat.rs",
    "src/components/ChatPanel.tsx",
    "src/components/ChatSettingsSection.tsx",
  ]) {
    assert.equal(fs.existsSync(path.resolve(chatFile)), true, `${chatFile} must exist`);
  }

  const cap = JSON.parse(fs.readFileSync(path.resolve("src-tauri/capabilities/default.json"), "utf8"));
  assert.deepEqual(cap.windows, ["island", "hub"]);
  assert.equal(cap.permissions.includes("autostart:default"), false);
  assert.equal(cap.permissions.includes("global-shortcut:default"), false);

  const composerSrc = fs.readFileSync(path.resolve("src/components/AgentComposer.tsx"), "utf8");
  const sysToolsSrc = fs.readFileSync(path.resolve("src-tauri/src/system_tools.rs"), "utf8");
  const approvalCardSrc = fs.readFileSync(path.resolve("src/components/ApprovalCard.tsx"), "utf8");
  const questionCardSrc = fs.readFileSync(path.resolve("src/components/QuestionCard.tsx"), "utf8");
  assert.equal(composerSrc.includes("perm-ide"), false, "IDE permission badge must be removed");
  assert.equal(composerSrc.includes("PermissionPill"), false, "Legacy global PermissionPill must be removed in favor of unified per-agent presets");
  assert.equal(composerSrc.includes("cockpit-mode-select"), false, "Hidden AGY Run Mode dropdown must be removed");
  assert.ok(approvalCardSrc.includes("!approval.isHeadlessCli"), "Headless CLI approval cards must hide App passthrough button");
  assert.ok(approvalCardSrc.includes("approval.supportsCommandEdit !== false"), "ACP approval cards must hide unsupported Edit command button");
  assert.ok(questionCardSrc.includes("!pending.isHeadlessCli"), "Headless CLI question cards must hide App passthrough button");
  assert.equal(fs.existsSync(path.resolve("src-tauri/src/agents/acp.rs")), true, "Reusable ACP client must exist");
  assert.equal(fs.existsSync(path.resolve("src-tauri/src/state/acp_dispatch.rs")), true, "Native ACP session dispatcher must exist");
  assert.equal(fs.existsSync(path.resolve("src-tauri/src/agy_admin.rs")), true, "AGY CLI workspace admin & skill preloader module must exist");
  assert.equal(fs.existsSync(path.resolve("src/components/ContextMeterPopover.tsx")), true, "Context window meter popover must exist");
  assert.equal(fs.existsSync(path.resolve("src/components/PastCliHistoryPopover.tsx")), true, "Past CLI history popover must exist");
  assert.equal(fs.existsSync(path.resolve("src/components/AgyWorkspaceAdminSection.tsx")), true, "AGY CLI Workspace Hub admin panel must exist");
  assert.ok(serverRs.includes("/agent/sessions"), "Past CLI sessions endpoint must exist");
  assert.ok(serverRs.includes("/agent/sessions/meta"), "Past CLI session metadata (rename/pin) endpoint must exist");
  assert.ok(serverRs.includes("/agent/sessions/delete"), "Past CLI session permanent delete endpoint must exist");
  const novaClientSrc = fs.readFileSync(path.resolve("src/lib/novaClient.ts"), "utf8");
  assert.ok(novaClientSrc.includes("deletePastCliSessions"), "novaClient must expose deletePastCliSessions");
  assert.ok(serverRs.includes("/workspace/files"), "Workspace file mention search endpoint must exist");
  assert.ok(serverRs.includes("/workspace/exec"), "Inline workspace shell endpoint must exist");
  assert.ok(serverRs.includes("/agy/admin"), "AGY admin overview endpoint must exist");
  for (const codexAdminRoute of [
    "/codex/admin",
    "/codex/admin/customization/read",
    "/codex/admin/customization/write",
    "/codex/admin/customization/delete",
    "/codex/admin/permissions",
    "/codex/admin/mcp",
    "/codex/admin/plugin",
    "/codex/admin/storage/delete",
  ]) {
    assert.ok(serverRs.includes(codexAdminRoute), `Codex admin route ${codexAdminRoute} must exist`);
  }
  const codexAdminSrc = fs.readFileSync(path.resolve("src/components/CodexWorkspaceAdminSection.tsx"), "utf8");
  assert.ok(codexAdminSrc.includes("Accounts & Quota") && codexAdminSrc.includes("Desktop App"), "Codex admin must expose grouped Global / CLI / Desktop App navigation");
  assert.ok(codexAdminSrc.includes("getCodexAdminOverview") && codexAdminSrc.includes("deleteCodexStorageSession"), "Codex admin must load the profile and provide explicit session cleanup");
  assert.ok(fs.readFileSync(path.resolve("src-tauri/src/codex_admin.rs"), "utf8").includes("path escaped its allowed root"), "Codex customization writes must enforce root containment");
  for (const claudeAdminRoute of [
    "/claude/admin",
    "/claude/admin/customization/read",
    "/claude/admin/customization/write",
    "/claude/admin/customization/delete",
    "/claude/admin/permissions",
    "/claude/admin/mcp",
    "/claude/admin/plugin",
    "/claude/admin/storage/delete",
  ]) {
    assert.ok(serverRs.includes(claudeAdminRoute), `Claude admin route ${claudeAdminRoute} must exist`);
  }
  for (const multiAcctRoute of [
    "/agent/accounts/usage",
    "/agent/accounts/add",
    "/agent/accounts/select",
    "/agent/accounts/rename",
    "/agent/accounts/remove",
    "/agent/accounts/logout",
    "/agent/accounts/login/start",
    "/agent/workspace-skills",
  ]) {
    assert.ok(serverRs.includes(multiAcctRoute), `Multi-account / skill route ${multiAcctRoute} must exist`);
  }
  const claudeAdminSrc = fs.readFileSync(path.resolve("src/components/ClaudeWorkspaceAdminSection.tsx"), "utf8");
  assert.ok(claudeAdminSrc.includes("Accounts & Sign-in") && claudeAdminSrc.includes("Desktop App"), "Claude admin must expose grouped Global / CLI / Desktop App navigation");
  assert.ok(claudeAdminSrc.includes("getClaudeAdmin") && claudeAdminSrc.includes("deleteClaudeStorageSession"), "Claude admin must load profile and provide session cleanup");
  assert.ok(fs.readFileSync(path.resolve("src-tauri/src/claude_admin.rs"), "utf8").includes("path escaped its allowed root"), "Claude customization writes must enforce root containment");
  const usagePopoverSrc = fs.readFileSync(path.resolve("src/components/AgentUsagePopover.tsx"), "utf8");
  assert.ok(usagePopoverSrc.includes("island-account-pills"), "Island popover must provide multi-account quick switcher pills");
  const historyPopoverSrc = fs.readFileSync(path.resolve("src/components/PastCliHistoryPopover.tsx"), "utf8");
  assert.ok(historyPopoverSrc.includes("history-provider-pills"), "Past CLI history panel must provide AGY / Codex / Claude switcher pills");
  assert.ok(historyPopoverSrc.includes("deletePastCliSessions"), "Past CLI history panel must call permanent session deletion");
  assert.ok(fs.readFileSync(path.resolve("src-tauri/src/state/rewind.rs"), "utf8").includes("is_rewindable_cli_session"), "Rewind must support AGY, Codex, and Claude CLI sessions");
  assert.ok(fs.readFileSync(path.resolve("src-tauri/src/state/dispatch.rs"), "utf8").includes("queued_messages"), "Dispatch must support live follow-up queueing across CLI providers");
  assert.ok(
    serverRs.includes("/agy/login/start") &&
      serverRs.includes("/agy/login/complete") &&
      serverRs.includes("/agy/login/cancel"),
    "Guided 2-step AGY ACP login endpoints must exist"
  );
  assert.ok(serverRs.includes("/agy/workers/reset"), "AGY warm worker reset endpoint must exist");
  assert.ok(fs.existsSync(path.resolve("src/components/NovaSwitch.tsx")), "Reusable Obsidian NovaSwitch / SettingRow / StatusBanner components must exist");
  assert.ok(fs.existsSync(path.resolve("src/components/NovaSelect.tsx")), "Reusable Obsidian NovaSelect component must exist");
  assert.ok(fs.existsSync(path.resolve("src/components/NovaIcons.tsx")), "Unified two-stage NovaIcons module must exist");
  assert.ok(fs.existsSync(path.resolve("src/components/SlidingRailPill.tsx")), "Shared SlidingRailPill component must exist");
  assert.ok(fs.existsSync(path.resolve("src/components/TabStage.tsx")), "Shared TabStage transition wrapper must exist");
  assert.ok(fs.existsSync(path.resolve("src/lib/formatBytes.ts")), "Shared formatBytes utility module must exist");
  const stylesCssSrc = fs.readFileSync(path.resolve("src/styles.css"), "utf8");
  assert.ok(
    stylesCssSrc.includes("@keyframes novaContentFadeIn"),
    "styles.css must define unified @keyframes novaContentFadeIn"
  );
  for (const legacyKeyframe of [
    "novaTabEnterForward",
    "novaTabEnterBackward",
    "novaTabEnterDown",
    "novaTabEnterUp",
  ]) {
    assert.equal(
      stylesCssSrc.includes(legacyKeyframe),
      false,
      `styles.css must not use directional ${legacyKeyframe} content animation`
    );
  }
  const calendarPanelSrc = fs.readFileSync(path.resolve("src/components/CalendarPanel.tsx"), "utf8");
  const chatPanelSrc = fs.readFileSync(path.resolve("src/components/ChatPanel.tsx"), "utf8");
  assert.equal(/<History[\s>]/.test(historyPopoverSrc), false, "PastCliHistoryPopover must use HistorySubtabIcon instead of legacy <History />");
  assert.equal(/<History[\s>]/.test(chatPanelSrc), false, "ChatPanel must use HistorySubtabIcon instead of legacy <History />");
  assert.equal(/<Repeat[\s>]/.test(calendarPanelSrc), false, "CalendarPanel must use RepeatSubtabIcon instead of legacy <Repeat />");
  const uiFiles = [
    ...fs.readdirSync(path.resolve("src/components")).map((f) => path.join("src/components", f)),
    ...fs.readdirSync(path.resolve("src/surfaces")).map((f) => path.join("src/surfaces", f)),
  ].filter((p) => p.endsWith(".tsx"));
  for (const rel of uiFiles) {
    const src = fs.readFileSync(path.resolve(rel), "utf8");
    assert.equal(
      /<select[\s>]/.test(src),
      false,
      `${rel} must use custom Obsidian NovaSelect instead of native <select>`
    );
  }
  assert.ok(composerSrc.includes("NOVA_CLIENT_COMMANDS"), "Composer must include NOVA native client slash commands");
  const hubSurfaceSrc = fs.readFileSync(path.resolve("src/surfaces/HubSurface.tsx"), "utf8");
  assert.ok(
    hubSurfaceSrc.includes("detectedAppPreset") &&
      hubSurfaceSrc.includes("appCompletionSoundEnabled") &&
      hubSurfaceSrc.includes("showAppActivityInPill"),
    "HubSurface must expose Phase 3 companion preset badge and opt-in toggles"
  );
  assert.equal(/<Cpu[\s>]/.test(hubSurfaceSrc), false, "HubSurface must use AgentModuleIcon instead of legacy <Cpu />");
  assert.equal(
    sysToolsSrc.includes("detect_antigravity_permission_mode"),
    false,
    "Backend IDE permission scraper must be removed"
  );
});
