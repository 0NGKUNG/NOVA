import { readModuleSource } from "./_helpers/readSources.mjs";
import test from "node:test";
import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import ts from "typescript";

async function loadChatStoreModule() {
  const tsPath = path.resolve("src/lib/chatStore.ts");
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

test("normalizeChatSettings preserves built-in defaults and migrates partial config", async () => {
  const { normalizeChatSettings, DEFAULT_CHAT_PERSONAS } = await loadChatStoreModule();

  const defaults = normalizeChatSettings(undefined);
  assert.equal(defaults.defaultProvider, "cli_agy");
  assert.equal(defaults.activePersonaId, "general");
  assert.equal(defaults.temperature, 0.7);
  assert.equal(defaults.enterToSend, true);
  assert.equal(defaults.defaultTemporaryMode, false);
  assert.equal(defaults.personas.length, DEFAULT_CHAT_PERSONAS.length);
  assert.equal(defaults.providers.ollama?.baseUrl, "http://127.0.0.1:11434/v1");

  const custom = normalizeChatSettings({
    defaultProvider: "gemini",
    activePersonaId: "missing-id",
    temperature: 99,
    personas: [
      {
        id: "exam",
        name: "Exam Prep",
        description: "Practice questions",
        systemPrompt: "Quiz me.",
        builtIn: false,
      },
    ],
  });
  assert.equal(custom.defaultProvider, "gemini");
  assert.equal(custom.temperature, 0.7);
  assert.equal(custom.activePersonaId, "exam");
  assert.ok(custom.personas.some((p) => p.id === "general"));
  assert.ok(custom.personas.some((p) => p.id === "exam"));
});

test("resolveEffectiveSystemPrompt combines persona prompt with custom instructions", async () => {
  const { normalizeChatSettings, resolveEffectiveSystemPrompt } = await loadChatStoreModule();

  const settings = normalizeChatSettings({
    systemPrompt: "Always keep examples short.",
  });
  const combined = resolveEffectiveSystemPrompt(settings, "study");
  assert.ok(combined.includes("Study Tutor"));
  assert.ok(combined.includes("Additional user instructions:"));
  assert.ok(combined.includes("Always keep examples short."));
});

test("sortChatThreads orders pinned first, then most recently updated", async () => {
  const { sortChatThreads, createChatThread } = await loadChatStoreModule();

  const older = {
    ...createChatThread({ title: "Older" }),
    id: "t1",
    updatedAt: "2026-12-01T10:00:00.000Z",
    pinned: false,
  };
  const newer = {
    ...createChatThread({ title: "Newer" }),
    id: "t2",
    updatedAt: "2026-12-02T10:00:00.000Z",
    pinned: false,
  };
  const pinnedOld = {
    ...createChatThread({ title: "Pinned" }),
    id: "t3",
    updatedAt: "2026-11-28T10:00:00.000Z",
    pinned: true,
  };

  const sorted = sortChatThreads([older, newer, pinnedOld]);
  assert.deepEqual(
    sorted.map((t) => t.id),
    ["t3", "t2", "t1"]
  );
});

test("deriveThreadTitle, buildAgentHandoffPrompt, and prepareThreadsForLocalCache behave cleanly", async () => {
  const {
    deriveThreadTitle,
    buildAgentHandoffPrompt,
    prepareThreadsForLocalCache,
    createChatThread,
  } = await loadChatStoreModule();

  assert.equal(deriveThreadTitle("   Explain   Dijkstra\nalgorithm  "), "Explain Dijkstra algorithm");
  assert.equal(deriveThreadTitle(""), "New chat");

  const thread = {
    ...createChatThread({ title: "Auth bug" }),
    messages: [
      {
        id: "m1",
        role: "user",
        content: "Why does JWT refresh loop?",
        attachments: [{ id: "a1", name: "err.png", dataUrl: "data:image/png;base64,AAA" }],
        createdAt: "2026-12-02T10:00:00.000Z",
      },
      {
        id: "m2",
        role: "assistant",
        content: "Check interceptor retry flag.",
        attachments: [],
        createdAt: "2026-12-02T10:00:05.000Z",
      },
    ],
  };

  const handoff = buildAgentHandoffPrompt(thread);
  assert.ok(handoff.prompt.includes("<NOVA_HANDOFF_CONTEXT>"));
  assert.ok(handoff.prompt.includes("Why does JWT refresh loop?"));
  assert.equal(handoff.images.length, 1);

  const tempThread = { ...createChatThread({ ephemeral: true }), id: "eph-1" };
  const cached = prepareThreadsForLocalCache([thread, tempThread]);
  assert.equal(cached.length, 1);
  assert.equal(cached[0].id, thread.id);
});

test("Chat UI strictly follows Obsidian Instrument design system with zero legacy icon overrides", () => {
  const chatPanelSrc = readModuleSource("src/components/ChatPanel.tsx", "src/components/chat");
  const stylesSrc = readModuleSource("src/styles.css", "src/styles");

  for (const requiredClass of [
    "nova-agents-context-bar",
    "nova-session-composer-dock",
    "nova-agent-composer",
    "nova-composer-add",
    "agent-provider-trigger",
    "nova-cal-view-stage",
    "nova-inline-history-wrap",
  ]) {
    assert.ok(
      chatPanelSrc.includes(requiredClass),
      `ChatPanel must reuse canonical Obsidian Instrument pattern: ${requiredClass}`
    );
  }

  for (const forbidden of [
    "nova-chat-composer-box",
    "nova-chat-ready-dot",
    "nova-chat-empty-badge",
    "nova-chat-starter-chip",
  ]) {
    assert.equal(
      chatPanelSrc.includes(forbidden),
      false,
      `ChatPanel must not use non-standard pattern: ${forbidden}`
    );
  }

  assert.equal(
    stylesSrc.includes("height: 432px"),
    false,
    "Chat panel CSS must not hardcode a tall empty-state height"
  );
  assert.equal(
    /\.nova-icon-btn\s*\{[^}]*border-radius:\s*50%/s.test(stylesSrc),
    false,
    "Legacy circular 50% .nova-icon-btn override must stay deleted"
  );
  assert.equal(
    fs.existsSync(path.resolve("DESIGN_SYSTEM.md")),
    true,
    "DESIGN_SYSTEM.md single source of truth must exist"
  );
});

test("closing a Chat tab returns to the persistent New chat tab and keeps history", () => {
  const chatPanelSrc = readModuleSource("src/components/ChatPanel.tsx", "src/components/chat");
  const islandSurfaceSrc = readModuleSource("src/surfaces/IslandSurface.tsx", "src/surfaces/island");
  const stylesSrc = readModuleSource("src/styles.css", "src/styles");
  const closeButtonStart = chatPanelSrc.indexOf('aria-label="Close chat tab"');
  assert.notEqual(closeButtonStart, -1, "ChatPanel must render its close-tab control");

  const closeButtonEnd = chatPanelSrc.indexOf("</button>", closeButtonStart);
  const closeButton = chatPanelSrc.slice(closeButtonStart, closeButtonEnd);
  assert.ok(
    (closeButton.includes("onCloseThread(activeThread.id)") || closeButton.includes("onCloseActiveThread()")) &&
      chatPanelSrc.includes("onCloseThread(activeThread.id)"),
    "Closing a tab must return to New chat without deleting history"
  );
  assert.equal(closeButton.includes("onDeleteThread(activeThread.id)"), false);

  assert.match(chatPanelSrc, /nova-chat-new-tab[\s\S]*?New chat/);
  assert.match(islandSurfaceSrc, /nova-chat-new-tab[\s\S]*?New chat/);
  assert.doesNotMatch(chatPanelSrc, /No chat tab open|Ready for a new chat|nova-new-chat-empty/);
  assert.doesNotMatch(islandSurfaceSrc, /No chat tab open|Ready for a new chat|nova-new-chat-empty/);
  assert.doesNotMatch(stylesSrc, /nova-new-chat-empty|is-chat-tab-closed/);
  assert.match(islandSurfaceSrc, /handleCreateChatThread\(\{ ephemeral: normalizedChatSettings\.defaultTemporaryMode \}\)/);
});

test("CHAT_PROVIDER_CATALOG uses current 2026 models and normalizeChatSettings auto-migrates legacy IDs", async () => {
  const { CHAT_PROVIDER_CATALOG, normalizeChatSettings } = await loadChatStoreModule();

  const serialized = JSON.stringify(CHAT_PROVIDER_CATALOG);
  for (const deprecated of [
    "gemini-2.5",
    "gemini-2.0",
    "gpt-4o",
    "o3-mini",
    "claude-3-7",
    "claude-3-5",
    "deepseek-r1-distill",
  ]) {
    assert.equal(
      serialized.includes(deprecated),
      false,
      `CHAT_PROVIDER_CATALOG must not contain deprecated model substring: ${deprecated}`
    );
  }

  const migrated = normalizeChatSettings({
    defaultProvider: "gemini",
    defaultModel: "gemini-2.5-flash",
    providers: {
      gemini: { model: "gemini-2.5-flash" },
      openai: { model: "gpt-4o-mini" },
    },
  });
  assert.equal(migrated.defaultModel, "gemini-3.8-flash");
  assert.equal(migrated.providers.gemini?.model, "gemini-3.8-flash");
  assert.equal(migrated.providers.openai?.model, "gpt-6-luna");
});
