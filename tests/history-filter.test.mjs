import test from "node:test";
import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import ts from "typescript";

async function loadHistoryFilterModule() {
  const tsPath = path.resolve("src/lib/historyFilter.ts");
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

function makeSession(idx, cwd, opts = {}) {
  const iso = new Date(Date.UTC(2026, 11, 1, 0, 0, 0) - idx * 60_000).toISOString();
  return {
    sessionId: `sess-${idx}`,
    title: opts.title ?? `Chat ${idx}`,
    originalTitle: opts.title ?? `Chat ${idx}`,
    cwd,
    workspaceName: opts.workspaceName,
    updatedAt: opts.updatedAt ?? iso,
    pinned: Boolean(opts.pinned),
    pinnedAt: opts.pinned ? iso : null,
    alreadyOpen: false,
  };
}

test("buildHistoryProjectChips shows 4 recent projects, hides up to 6 more (cap 10), and pins active workspace first", async () => {
  const {
    buildHistoryProjectChips,
    HISTORY_VISIBLE_PROJECTS_DEFAULT,
    HISTORY_EXTRA_PROJECTS_MAX,
    HISTORY_PROJECTS_CAP,
  } = await loadHistoryFilterModule();

  assert.equal(HISTORY_VISIBLE_PROJECTS_DEFAULT, 4);
  assert.equal(HISTORY_EXTRA_PROJECTS_MAX, 6);
  assert.equal(HISTORY_PROJECTS_CAP, 10);

  // 13 distinct projects in history; active workspace is older project #11
  const sessions = Array.from({ length: 13 }, (_, i) =>
    makeSession(i, `C:\\Users\\dev\\proj-${String(i + 1).padStart(2, "0")}`)
  );

  const chips = buildHistoryProjectChips(sessions, "C:\\Users\\dev\\proj-11");
  assert.equal(chips.totalProjects, 13);
  assert.equal(chips.visible.length, 4);
  assert.equal(chips.hidden.length, 6);
  assert.equal(chips.allCapped.length, 10);
  // Active workspace is guaranteed to be chip #1 so it's always 1 click away
  assert.equal(chips.visible[0].name, "proj-11");
  assert.equal(chips.visible[0].isCurrentWorkspace, true);
  // Remaining visible chips are the 3 most recently active other projects
  assert.deepEqual(
    chips.visible.slice(1).map((c) => c.name),
    ["proj-01", "proj-02", "proj-03"]
  );
  // Hidden 6 are the next 6 most recent
  assert.deepEqual(
    chips.hidden.map((c) => c.name),
    ["proj-04", "proj-05", "proj-06", "proj-07", "proj-08", "proj-09"]
  );
});

test("filterAndSliceHistorySessions supports single-project filter, 30->100 progressive browse cap, uncapped pins, and full-history search", async () => {
  const {
    filterAndSliceHistorySessions,
    normalizeHistoryProjectKey,
    HISTORY_CHATS_PAGE_SIZE,
    HISTORY_CHATS_BROWSE_CAP,
  } = await loadHistoryFilterModule();

  assert.equal(HISTORY_CHATS_PAGE_SIZE, 30);
  assert.equal(HISTORY_CHATS_BROWSE_CAP, 100);

  const sessions = [
    makeSession(0, "C:\\Users\\dev\\NOVA", { title: "Pinned arch", pinned: true }),
    ...Array.from({ length: 115 }, (_, i) =>
      makeSession(i + 1, i % 2 === 0 ? "C:\\Users\\dev\\NOVA" : "C:\\Users\\dev\\OtherApp", {
        title: i === 114 ? "Needle from ancient chat" : `Chat ${i + 1}`,
      })
    ),
  ];

  // 1. Default "all" browse -> 1 pinned + 30 visible recent, 70 more browsable up to 100, 15 beyond 100 cap
  const page1 = filterAndSliceHistorySessions({
    sessions,
    selectedProjectKey: "all",
    query: "",
    recentLimit: 30,
  });
  assert.equal(page1.matchedTotal, 116);
  assert.equal(page1.pinned.length, 1);
  assert.equal(page1.visibleRecent.length, 30);
  assert.equal(page1.remainingBrowsable, 70);
  assert.equal(page1.hiddenBeyondBrowseCap, 15);

  // 2. After clicking Show more to 100 -> 100 visible recent, 0 remaining browsable, 15 still discoverable via search
  const atCap = filterAndSliceHistorySessions({
    sessions,
    selectedProjectKey: "all",
    query: "",
    recentLimit: 100,
  });
  assert.equal(atCap.visibleRecent.length, 100);
  assert.equal(atCap.remainingBrowsable, 0);
  assert.equal(atCap.hiddenBeyondBrowseCap, 15);

  // 3. Search bypasses the 100 browse cap and finds chat #115 immediately
  const searchAncient = filterAndSliceHistorySessions({
    sessions,
    selectedProjectKey: "all",
    query: "ancient",
    recentLimit: 30,
  });
  assert.equal(searchAncient.isSearching, true);
  assert.equal(searchAncient.visibleRecent.length, 1);
  assert.equal(searchAncient.visibleRecent[0].title, "Needle from ancient chat");

  // 4. Single-project filter scopes strictly to that project
  const otherOnly = filterAndSliceHistorySessions({
    sessions,
    selectedProjectKey: normalizeHistoryProjectKey("C:\\Users\\dev\\OtherApp"),
    query: "",
    recentLimit: 30,
  });
  assert.equal(otherOnly.pinned.length, 0);
  assert.equal(otherOnly.matchedTotal, 57);
  assert.equal(otherOnly.visibleRecent.length, 30);
  assert.equal(otherOnly.remainingBrowsable, 27);
  assert.equal(otherOnly.hiddenBeyondBrowseCap, 0);
});

async function loadProjectHistoryModule() {
  const tsPath = path.resolve("src/lib/projectHistory.ts");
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

test("isInternalChatSandboxPath excludes NOVA chat_sandbox from agent working projects while preserving normal repos", async () => {
  const store = new Map();
  globalThis.localStorage = {
    getItem: (k) => store.get(k) ?? null,
    setItem: (k, v) => store.set(k, String(v)),
  };

  const {
    isInternalChatSandboxPath,
    readRecentProjectPaths,
    writeRecentProjectPaths,
  } = await loadProjectHistoryModule();

  assert.equal(
    isInternalChatSandboxPath("C:\\Users\\ongch\\AppData\\Local\\NOVA\\chat_sandbox"),
    true
  );
  assert.equal(
    isInternalChatSandboxPath("C:/Users/ongch/AppData/Local/NOVA/chat_sandbox/"),
    true
  );
  assert.equal(
    isInternalChatSandboxPath("\\\\?\\C:\\Users\\ongch\\AppData\\Local\\NOVA\\chat_sandbox\\sub"),
    true
  );
  assert.equal(isInternalChatSandboxPath("chat_sandbox"), true);

  assert.equal(isInternalChatSandboxPath("C:\\Users\\ongch\\Desktop\\NOVA"), false);
  assert.equal(isInternalChatSandboxPath("C:\\Users\\ongch\\Desktop\\chat_sandbox_app"), false);

  store.set(
    "nova_recent_projects_v2",
    JSON.stringify([
      "C:\\Users\\ongch\\AppData\\Local\\NOVA\\chat_sandbox",
      "C:\\Users\\ongch\\Desktop\\NOVA",
    ])
  );
  assert.deepEqual(readRecentProjectPaths(), ["C:\\Users\\ongch\\Desktop\\NOVA"]);

  writeRecentProjectPaths([
    "C:\\Users\\ongch\\AppData\\Local\\NOVA\\chat_sandbox\\",
    "C:\\Users\\ongch\\Desktop\\OtherRepo",
  ]);
  assert.deepEqual(JSON.parse(store.get("nova_recent_projects_v2")), [
    "C:\\Users\\ongch\\Desktop\\OtherRepo",
  ]);
});
