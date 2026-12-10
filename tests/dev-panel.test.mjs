import { loadTsModule } from "./_helpers/tsLoader.mjs";
import { readModuleSource } from "./_helpers/readSources.mjs";
import test from "node:test";
import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";

async function loadDevStoreModule() {
  return loadTsModule("src/lib/devStore.ts");
}

async function loadNotificationsModule() {
  return loadTsModule("src/lib/notifications.ts");
}

test("devStore helpers format hardware stats, extract error excerpts, and build Agent prompts", async () => {
  const {
    formatHardwareCompact,
    detectErrorExcerptFromLogs,
    buildFixCiFailurePrompt,
    buildStartIssuePrompt,
  } = await loadDevStoreModule();

  assert.equal(
    formatHardwareCompact({
      cpuPercent: 14.4,
      memoryUsedBytes: 16 * 1024 * 1024 * 1024,
      memoryTotalBytes: 32 * 1024 * 1024 * 1024,
      topProcesses: [],
    }),
    "CPU 14% · RAM 16/32G"
  );

  const excerpt = detectErrorExcerptFromLogs([
    "Compiling app...",
    "error[E0308]: mismatched types",
    "  --> src/main.rs:12:5",
  ]);
  assert.ok(excerpt?.includes("error[E0308]"));

  const ciPrompt = buildFixCiFailurePrompt("org/repo", "CI", "main", 991, "Test failed");
  assert.ok(ciPrompt.includes("run #991") && ciPrompt.includes("Test failed"));

  const issuePrompt = buildStartIssuePrompt("org/repo", {
    number: 42,
    title: "Fix login redirect",
    url: "https://github.com/org/repo/issues/42",
    labels: ["bug"],
    assignees: [],
    body: "Redirect fails on localhost.",
  });
  assert.ok(issuePrompt.includes("#42") && issuePrompt.includes("Redirect fails"));
});

test("buildNotificationFeed includes dev_event notifications cleanly", async () => {
  const { buildNotificationFeed } = await loadNotificationsModule();
  const feed = buildNotificationFeed({
    pendingQuestions: [],
    pendingApprovals: [],
    calendarNotifications: [],
    agentCompletions: [],
    devEvents: [
      {
        id: "dev-1",
        kind: "dev_event",
        tone: "error",
        title: "NOVA: `npm test` failed",
        summary: "1 test failed",
        actionLabel: "Fix in Agent",
        timestampMs: Date.now(),
      },
    ],
  });
  assert.equal(feed.totalCount, 1);
  assert.equal(feed.dismissibleCount, 1);
  assert.equal(feed.items[0].kind, "dev_event");
});

test("Dev routes, DevPanel popovers, and Obsidian invariants respect project contracts", () => {
  const serverRs = readModuleSource("src-tauri/src/server");
  const devPanel = readModuleSource("src/components/DevPanel.tsx", "src/components/dev");
  const devCss = fs.readFileSync(path.resolve("src/styles/dev.css"), "utf8");
  const islandSrc = readModuleSource("src/surfaces/IslandSurface.tsx", "src/surfaces/island");

  for (const route of [
    '"/dev/runtime"',
    '"/dev/runtime/kill"',
    '"/dev/runtime/script/start"',
    '"/dev/runtime/script/stop"',
    '"/dev/runtime/script/logs"',
    '"/dev/runtime/docker/action"',
    '"/dev/git/status"',
    '"/dev/git/diff"',
    '"/dev/git/fetch"',
    '"/dev/git/worktree/prune"',
    '"/dev/git/open-explorer"',
    '"/dev/gh/overview"',
    '"/dev/gh/run-log"',
  ]) {
    assert.ok(serverRs.includes(route), `Missing Dev route ${route}`);
  }

  assert.ok(devPanel.includes("useIslandPopover") && devPanel.includes("createPortal("));
  assert.ok(devPanel.includes('data-nova-island-hover-region="true"'));
  assert.equal(devCss.includes("color-mix("), false);
  assert.equal(islandSrc.includes("clientWidth"), false);
  assert.ok(
    islandSrc.includes('import { DevPanel } from "../components/DevPanel"') &&
      !islandSrc.includes("<Suspense"),
    "DevPanel must be statically imported with zero Suspense blank flash"
  );
  const devStoreSrc = fs.readFileSync(path.resolve("src/lib/devStore.ts"), "utf8");
  assert.ok(
    devStoreSrc.includes("getCachedDevRuntime") &&
      devStoreSrc.includes("getCachedDevGit") &&
      devStoreSrc.includes("getCachedDevGh"),
    "devStore must expose in-memory SWR caches for instant tab switches"
  );
});
