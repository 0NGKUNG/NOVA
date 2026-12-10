import { readModuleSource } from "./_helpers/readSources.mjs";
import test from "node:test";
import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import vm from "node:vm";
import ts from "typescript";

function loadUsageCacheModule(refreshMock) {
  const tsPath = path.resolve("src/agents/usageCache.ts");
  const source = fs.readFileSync(tsPath, "utf8");
  const transpiled = ts.transpileModule(source, {
    compilerOptions: {
      module: ts.ModuleKind.CommonJS,
      target: ts.ScriptTarget.ES2022,
      esModuleInterop: true,
    },
  });

  const module = { exports: {} };
  const stubs = {
    react: {
      useCallback: (fn) => fn,
      useEffect: () => {},
      useRef: (v) => ({ current: v }),
      useState: (v) => [typeof v === "function" ? v() : v, () => {}],
    },
    "../lib/novaClient": {
      novaApi: {
        refreshAgentUsage: refreshMock,
      },
    },
  };

  const fn = new vm.Script(
    `(function(exports, require, module) {\n${transpiled.outputText}\n})`,
    { filename: tsPath }
  ).runInThisContext();

  fn(module.exports, (id) => {
    if (id in stubs) return stubs[id];
    throw new Error(`Unexpected import in usageCache.ts: ${id}`);
  }, module);

  return module.exports;
}

test("supportsLiveCliUsage enables agy and codex_cli while excluding claude_cli", () => {
  const mod = loadUsageCacheModule(async () => ({ ok: false }));
  assert.equal(mod.supportsLiveCliUsage("agy"), true);
  assert.equal(mod.supportsLiveCliUsage("codex_cli"), true);
  assert.equal(mod.supportsLiveCliUsage("claude_cli"), false);
});

test("hasExpiredResetWindow ignores epoch-1970 and future timestamps, and detects past real reset timestamps", () => {
  const mod = loadUsageCacheModule(async () => ({ ok: false }));
  const now = Date.UTC(2026, 11, 6, 12, 0, 0);

  assert.equal(mod.hasExpiredResetWindow(null, now), false);
  assert.equal(
    mod.hasExpiredResetWindow(
      {
        provider: "agy",
        updatedAt: new Date(now).toISOString(),
        windows: [
          {
            id: "w1",
            name: "5-hour limit",
            remainingPercent: 100,
            resetsAt: "1970-01-01T00:00:00Z",
          },
          {
            id: "w2",
            name: "Weekly limit",
            remainingPercent: 80,
            resetsAt: new Date(now + 60_000).toISOString(),
          },
        ],
      },
      now
    ),
    false
  );

  assert.equal(
    mod.hasExpiredResetWindow(
      {
        provider: "agy",
        updatedAt: new Date(now).toISOString(),
        windows: [
          {
            id: "w1",
            name: "5-hour limit",
            remainingPercent: 40,
            resetsAt: new Date(now - 5_000).toISOString(),
          },
        ],
      },
      now
    ),
    true
  );
});

test("refreshAgentUsageIfStale skips claude_cli, respects maxAgeMs when fresh, and refreshes when reset window expired", async () => {
  let calls = 0;
  let nextResetsAt = new Date(Date.now() + 3600_000).toISOString();
  const mod = loadUsageCacheModule(async (provider) => {
    calls += 1;
    return {
      ok: true,
      usage: {
        provider,
        updatedAt: new Date().toISOString(),
        windows: [
          {
            id: "5h",
            name: "5-hour limit",
            remainingPercent: 75,
            resetsAt: nextResetsAt,
          },
        ],
      },
    };
  });

  assert.equal(await mod.refreshAgentUsageIfStale("claude_cli", 60_000, { background: true }), null);
  assert.equal(calls, 0);

  const first = await mod.refreshAgentUsageIfStale("agy", 60_000, { background: true });
  assert.ok(first);
  assert.equal(calls, 1);

  // Fresh cache + future reset -> no CLI spawn
  const second = await mod.refreshAgentUsageIfStale("agy", 60_000, { background: true });
  assert.equal(second?.data.windows[0].remainingPercent, 75);
  assert.equal(calls, 1);

  // Expired reset timestamp forces a refresh even within maxAgeMs
  mod.primeAgentUsage(
    "agy",
    {
      provider: "agy",
      updatedAt: new Date().toISOString(),
      windows: [
        {
          id: "5h",
          name: "5-hour limit",
          remainingPercent: 10,
          resetsAt: new Date(Date.now() - 10_000).toISOString(),
        },
      ],
    },
    Date.now()
  );
  nextResetsAt = new Date(Date.now() + 7200_000).toISOString();
  const third = await mod.refreshAgentUsageIfStale("agy", 300_000, { background: true });
  assert.equal(third?.data.windows[0].remainingPercent, 75);
  assert.equal(calls, 2);
});

test("IslandSurface and AgentUsagePopover wire event-driven usage refresh with no idle 5m polling loop", () => {
  const islandSrc = readModuleSource("src/surfaces/IslandSurface.tsx", "src/surfaces/island");
  const popoverSrc = fs.readFileSync(path.resolve("src/components/AgentUsagePopover.tsx"), "utf8");

  assert.equal(islandSrc.includes("refreshAgentUsageIfStale"), true);
  assert.equal(islandSrc.includes("300_000"), false);
  assert.equal(popoverSrc.includes("supportsLiveCliUsage(descriptor.id)"), true);
});
