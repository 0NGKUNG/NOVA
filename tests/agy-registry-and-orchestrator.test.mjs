import test from "node:test";
import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import ts from "typescript";

async function loadRegistryModule() {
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
  return import(dataUrl);
}

function makeSnapshotFixture() {
  const agyDescriptor = {
    id: "agy",
    displayName: "Antigravity CLI",
    shortName: "AGY",
    iconPath: "/agent-agy.svg",
    available: true,
    capabilities: {
      persistentStream: true,
      resume: true,
      modelSelection: true,
      effortSelection: true,
      ideHookObservation: true,
      imageAttachments: true,
      usageTracking: true,
    },
    models: [
      {
        id: "gemini-4-neon",
        name: "Gemini 4 Neon",
        supportedEfforts: ["low", "medium", "high", "xhigh"],
        defaultEffort: "medium",
        effortInSlug: true,
      },
      {
        id: "gemini-4-carbon",
        name: "Gemini 4 Carbon",
        supportedEfforts: ["low", "medium", "high"],
        defaultEffort: "medium",
        effortInSlug: true,
      },
      {
        id: "gemini-pro-orchestrator",
        name: "Orchestrator",
        supportedEfforts: [],
        defaultEffort: null,
        effortInSlug: false,
        orchestrator: {
          planners: [
            {
              id: "gemini-4-neon",
              name: "Gemini 4 Neon",
              supportedEfforts: ["low", "medium", "high", "xhigh"],
              defaultEffort: "high",
            },
            {
              id: "claude-opus-5-5",
              name: "Claude Opus 5.5",
              supportedEfforts: ["low", "medium", "high"],
              defaultEffort: "high",
            },
          ],
          executors: [
            {
              id: "gemini-4-hydrogen",
              name: "Gemini 4 Hydrogen",
              supportedEfforts: ["low", "medium", "high", "xhigh"],
              defaultEffort: "high",
            },
            {
              id: "claude-sonnet-5-5",
              name: "Claude Sonnet 5.5",
              supportedEfforts: ["low", "medium", "high"],
              defaultEffort: "high",
            },
          ],
          defaultPlanner: "gemini-4-neon-high",
          defaultExecutor: "gemini-4-hydrogen-high",
          cliPlanner: "gemini-4-neon-high",
          cliExecutor: "gemini-4-hydrogen-high",
        },
      },
      {
        id: "gpt-oss-120b-medium",
        name: "GPT-OSS 120B (Medium)",
        supportedEfforts: [],
        defaultEffort: null,
        effortInSlug: false,
      },
    ],
    permissionPresets: [
      { id: "auto", label: "Auto", hint: "" },
      { id: "accept-edits", label: "Accept edits", hint: "" },
      { id: "default", label: "Default", hint: "" },
      { id: "plan", label: "Plan", hint: "" },
      { id: "full_access", label: "Full Access", hint: "" },
    ],
    defaultPermissionPreset: "auto",
  };

  const codexDescriptor = {
    id: "codex_cli",
    displayName: "Codex CLI",
    shortName: "Codex",
    iconPath: "/agent-codex.png",
    available: true,
    capabilities: {
      persistentStream: false,
      resume: true,
      modelSelection: true,
      effortSelection: true,
      ideHookObservation: false,
      imageAttachments: true,
      usageTracking: true,
    },
    models: [
      {
        id: "gpt-6.2-sol",
        name: "GPT-6.2-Sol",
        supportedEfforts: ["low", "medium", "high", "xhigh", "max", "ultra"],
        defaultEffort: "low",
        effortInSlug: false,
        serviceTiers: [{ id: "priority", name: "Fast", description: "2x speed" }],
      },
    ],
    permissionPresets: [{ id: "ask", label: "Ask", hint: "" }],
    defaultPermissionPreset: "ask",
  };

  return {
    version: "1.0.0",
    agents: [agyDescriptor, codexDescriptor],
    sessions: [],
    pendingApprovals: [],
    pendingQuestions: [],
    approvalRules: [],
    recentWorkspaces: [],
    agyHooks: {
      hooksJsonPath: "",
      hookBinaryPath: "",
      hookBinaryExists: false,
      novaInstalled: false,
      novaEnabled: false,
      coucouDetected: false,
      coucouEnabled: false,
      detectedAppPreset: "default",
      diffPreview: "",
      proposedJson: "",
    },
    settings: {
      suppressFullscreen: true,
      soundEnabled: true,
      autoApproveSafeReads: true,
      agyApproveInIsland: true,
      defaultAgentProvider: "agy",
      agentConfigs: {
        agy: {
          enabled: true,
          defaultModelMode: "pinned",
          defaultModel: "gemini-pro-orchestrator",
          defaultEffort: null,
          defaultPermission: "accept_edits",
          orchestratorPlanner: "claude-opus-5-5-high",
          orchestratorExecutor: "claude-sonnet-5-5-medium",
          lastUsedModel: "gemini-4-neon-xhigh",
          lastUsedEffort: null,
          lastUsedOrchestratorPlanner: "gemini-4-neon-xhigh",
          lastUsedOrchestratorExecutor: "gemini-4-hydrogen-high",
        },
        codex_cli: {
          enabled: true,
          defaultModelMode: "pinned",
          defaultModel: "gpt-6.2-sol",
          defaultEffort: "ultra",
          defaultServiceTier: "priority",
        },
      },
    },
  };
}

test("normalizeAgyPermissionPreset maps all native and legacy AGY permission modes accurately", async () => {
  const { normalizeAgyPermissionPreset } = await loadRegistryModule();
  assert.equal(normalizeAgyPermissionPreset("follow_agy"), "auto");
  assert.equal(normalizeAgyPermissionPreset("smart"), "auto");
  assert.equal(normalizeAgyPermissionPreset("accept_edits"), "accept-edits");
  assert.equal(normalizeAgyPermissionPreset("accept-edits"), "accept-edits");
  assert.equal(normalizeAgyPermissionPreset("review"), "default");
  assert.equal(normalizeAgyPermissionPreset("request_review"), "default");
  assert.equal(normalizeAgyPermissionPreset("plan"), "plan");
  assert.equal(normalizeAgyPermissionPreset("turbo"), "full_access");
  assert.equal(normalizeAgyPermissionPreset("full-access"), "full_access");
});

test("decodeModelSelection, encodeModelSelection, splitRoleSlug, and formatModelTriggerLabel handle AGY Orchestrator and Codex Fast", async () => {
  const {
    ORCHESTRATOR_MODEL_ID,
    isOrchestratorModelId,
    decodeModelSelection,
    encodeModelSelection,
    splitRoleSlug,
    joinRoleSlug,
    formatModelTriggerLabel,
  } = await loadRegistryModule();

  const snapshot = makeSnapshotFixture();
  const agy = snapshot.agents[0];
  const codex = snapshot.agents[1];

  assert.equal(isOrchestratorModelId("gemini-pro-orchestrator"), true);
  assert.equal(isOrchestratorModelId("gemini-pro-orchestrator-neon"), true);
  assert.equal(isOrchestratorModelId("gemini-pro-orchestrator-argon"), true);
  assert.equal(isOrchestratorModelId("gemini-4-neon"), false);

  assert.deepEqual(decodeModelSelection(agy, "gemini-pro-orchestrator-neon", "high"), {
    modelId: ORCHESTRATOR_MODEL_ID,
    effort: "",
  });
  assert.deepEqual(encodeModelSelection(agy, ORCHESTRATOR_MODEL_ID, "high"), {
    model: ORCHESTRATOR_MODEL_ID,
    effort: null,
  });

  assert.deepEqual(decodeModelSelection(agy, "gemini-4-neon-xhigh", null), {
    modelId: "gemini-4-neon",
    effort: "xhigh",
  });
  assert.deepEqual(encodeModelSelection(agy, "gemini-4-neon", "xhigh"), {
    model: "gemini-4-neon-xhigh",
    effort: null,
  });

  // 1-click model stays flat
  assert.deepEqual(encodeModelSelection(agy, "gpt-oss-120b-medium", "high"), {
    model: "gpt-oss-120b-medium",
    effort: "high",
  });

  const planners = agy.models.find((m) => m.orchestrator).orchestrator.planners;
  assert.deepEqual(splitRoleSlug("claude-opus-5-5-xhigh", planners), {
    baseId: "claude-opus-5-5",
    effort: "high",
  });
  assert.deepEqual(splitRoleSlug("unknown-model", planners), {
    baseId: "gemini-4-neon",
    effort: "high",
  });
  assert.equal(joinRoleSlug("gemini-4-neon", "XHigh"), "gemini-4-neon-xhigh");

  assert.equal(
    formatModelTriggerLabel(agy, "gemini-pro-orchestrator", "", "Default", {
      orchestratorPlanner: "claude-opus-5-5-high",
      orchestratorExecutor: "claude-sonnet-5-5-medium",
    }),
    "Orchestrator · Opus 5.5 → Sonnet 5.5"
  );
  assert.equal(
    formatModelTriggerLabel(agy, "gemini-4-neon", "xhigh", "Default"),
    "Gemini 4 Neon · XHigh"
  );
  assert.equal(
    formatModelTriggerLabel(codex, "gpt-6.2-sol", "ultra", "Default", {
      serviceTier: "priority",
    }),
    "GPT-6.2-Sol · Ultra · Fast"
  );
});

test("resolveInitialComposerState, isNovaCliSession, and groupUsageWindows enforce AGY & Codex contracts", async () => {
  const { resolveInitialComposerState, isNovaCliSession, groupUsageWindows } =
    await loadRegistryModule();

  const snapshot = makeSnapshotFixture();

  // Pinned new AGY session picks Orchestrator + custom planner/executor + normalized permission
  const agyPinned = resolveInitialComposerState(snapshot, "agy", null);
  assert.equal(agyPinned.modelId, "gemini-pro-orchestrator");
  assert.equal(agyPinned.permissionPreset, "accept-edits");
  assert.equal(agyPinned.orchestratorPlanner, "claude-opus-5-5-high");
  assert.equal(agyPinned.orchestratorExecutor, "claude-sonnet-5-5-medium");

  // Existing session overrides pinned config cleanly
  const sessionOverride = resolveInitialComposerState(snapshot, "agy", {
    conversationId: "c1",
    runtimeModel: "gemini-pro-orchestrator-neon",
    runtimePermissionPreset: "turbo",
    runtimeOrchestratorPlanner: "gemini-4-neon-xhigh",
    runtimeOrchestratorExecutor: "gemini-4-hydrogen-high",
  });
  assert.equal(sessionOverride.modelId, "gemini-pro-orchestrator");
  assert.equal(sessionOverride.permissionPreset, "full_access");
  assert.equal(sessionOverride.orchestratorPlanner, "gemini-4-neon-xhigh");

  // Codex pinned state resolves Ultra + Fast tier
  const codexPinned = resolveInitialComposerState(snapshot, "codex_cli", null);
  assert.equal(codexPinned.modelId, "gpt-6.2-sol");
  assert.equal(codexPinned.effort, "ultra");
  assert.equal(codexPinned.serviceTier, "priority");

  // Session origin boundary: Desktop App transcript vs CLI transcript vs pending
  assert.equal(
    isNovaCliSession({
      conversationId: "app-1",
      transcriptPath: "C:\\Users\\test\\.gemini\\antigravity\\conv\\1\\transcript.jsonl",
    }),
    false
  );
  assert.equal(
    isNovaCliSession({
      conversationId: "cli-1",
      transcriptPath: "C:\\Users\\test\\.gemini\\antigravity-cli\\conv\\1\\transcript.jsonl",
    }),
    true
  );
  assert.equal(
    isNovaCliSession({
      conversationId: "pending-999",
    }),
    true
  );

  const grouped = groupUsageWindows([
    { id: "g1", name: "Neon", group: "Gemini", remainingPercent: 80 },
    { id: "c1", name: "Opus", group: "Claude", remainingPercent: 54 },
    { id: "g2", name: "Carbon", group: "Gemini", remainingPercent: 70 },
  ]);
  assert.equal(grouped.length, 2);
  assert.equal(grouped[0].group, "Gemini");
  assert.equal(grouped[0].windows.length, 2);
  assert.equal(grouped[1].group, "Claude");
});
