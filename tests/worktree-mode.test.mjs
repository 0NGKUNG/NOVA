import { loadTsModule } from "./_helpers/tsLoader.mjs";
import { readModuleSource } from "./_helpers/readSources.mjs";
import test from "node:test";
import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";

const { getSessionProjectPath } = loadTsModule("src/surfaces/island/islandHelpers.ts");

test("getSessionProjectPath groups active worktree sessions under sourceWorkspacePath", () => {
  assert.equal(
    getSessionProjectPath({
      workspacePath: "C:/Users/dev/AppData/Local/NOVA/worktrees/NOVA/a1b2c3d4",
      worktree: {
        sourceWorkspacePath: "C:/Users/dev/Desktop/NOVA",
        repoRoot: "C:/Users/dev/Desktop/NOVA",
        worktreePath: "C:/Users/dev/AppData/Local/NOVA/worktrees/NOVA/a1b2c3d4",
        branch: "nova/wt-a1b2c3d4",
        baseBranch: "main",
        baseCommit: "0123456789abcdef0123456789abcdef01234567",
        status: "active",
        createdAt: "2026-12-07T00:00:00Z",
      },
    }),
    "C:/Users/dev/Desktop/NOVA"
  );

  assert.equal(
    getSessionProjectPath({
      workspacePath: "C:/Users/dev/Desktop/NOVA",
      worktree: null,
    }),
    "C:/Users/dev/Desktop/NOVA"
  );
});

test("Isolated Git Worktree Mode is wired front-to-back across server, state, client, and Island UI", () => {
  const serverRs = readModuleSource("src-tauri/src/server");
  for (const route of [
    "/session/worktree/diff",
    "/session/worktree/merge",
    "/session/worktree/discard",
    "/workspace/git-branch",
  ]) {
    assert.equal(serverRs.includes(route), true, `Missing route ${route} in server.rs`);
  }
  assert.equal(serverRs.includes("use_worktree"), true, "server.rs must accept use_worktree");

  const dispatchRs = readModuleSource("src-tauri/src/state/dispatch.rs", "src-tauri/src/state/warm_pool.rs", "src-tauri/src/state/cli_stream.rs");
  assert.equal(
    dispatchRs.includes("create_session_worktree"),
    true,
    "dispatch.rs must create isolated worktrees for new sessions"
  );

  const clientTs = readModuleSource("src/lib/novaClient.ts", "src/lib/api");
  for (const fnName of [
    "getSessionWorktreeDiff",
    "mergeSessionWorktree",
    "discardSessionWorktree",
    "getWorkspaceGitBranch",
  ]) {
    assert.equal(clientTs.includes(fnName), true, `novaClient.ts missing ${fnName}`);
  }

  const composerTsx = readModuleSource("src/components/AgentComposer.tsx", "src/components/composer");
  assert.equal(composerTsx.includes("WorktreePicker"), true, "AgentComposer missing WorktreePicker");
  assert.equal(composerTsx.includes("composer-wt-toggle"), true, "AgentComposer missing Worktree toggle");
  assert.equal(composerTsx.includes("worktreeBranch"), true, "AgentComposer missing worktreeBranch input");
  assert.equal(composerTsx.includes("composer-wt-menu"), true, "WorktreePicker must use portaled Island popover");
  assert.equal(composerTsx.includes("Work in a New Worktree"), true, "WorktreePicker must match reference phrasing");

  const worktreeCss = fs.readFileSync(path.resolve("src/styles/worktree.css"), "utf8");
  for (const forbidden of ["167, 139, 250", "var(--accent)", "#ddd6fe", "#e9d5ff"]) {
    assert.equal(
      worktreeCss.includes(forbidden),
      false,
      `worktree.css must follow monochrome Obsidian Instrument theme (found ${forbidden})`
    );
  }

  const bannerTsx = fs.readFileSync(path.resolve("src/components/WorktreeBanner.tsx"), "utf8");
  assert.equal(bannerTsx.includes("Review Diff"), true, "WorktreeBanner missing Review Diff");
  assert.equal(bannerTsx.includes("Apply to Workspace"), true, "WorktreeBanner missing Apply");
  assert.equal(bannerTsx.includes("Squash &amp; Commit"), true, "WorktreeBanner missing Squash & Commit");

  const islandTsx = readModuleSource("src/surfaces/IslandSurface.tsx", "src/surfaces/island");
  assert.equal(islandTsx.includes("<WorktreeBanner"), true, "IslandSurface must render WorktreeBanner");
  assert.equal(
    islandTsx.includes("getSessionProjectPath"),
    true,
    "IslandSurface must group worktrees via getSessionProjectPath"
  );
});
