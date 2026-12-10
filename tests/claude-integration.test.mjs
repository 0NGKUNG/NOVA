import { readModuleSource } from "./_helpers/readSources.mjs";
import test from "node:test";
import assert from "node:assert/strict";
import fs from "node:fs";

test("Claude Code is registered for CLI, chat, settings, history, and reversible hooks", () => {
  const read = (p) => fs.readFileSync(p, "utf8");
  const agents = read("src-tauri/src/agents.rs");
  const server = readModuleSource("src-tauri/src/server");
  const chat = readModuleSource("src-tauri/src/chat");
  const ui = readModuleSource("src/components/AgentsSettingsSection.tsx", "src/components/agentsSettings");
  const store = read("src/lib/chatStore.ts");
  assert.match(agents, /ClaudeCli/);
  assert.match(server, /\/claude\/admin/);
  assert.match(server, /list_past_claude_sessions/);
  assert.match(chat, /"cli_claude"/);
  assert.match(store, /id: "cli_claude"/);
  assert.match(ui, /ClaudeAppHooksSection/);
  assert.match(readModuleSource("src-tauri/src/claude_admin.rs", "src-tauri/src/claude_hooks.rs"), /settings\.json\.nova-backup-/);
  assert.match(readModuleSource("src-tauri/src/claude_admin.rs", "src-tauri/src/claude_hooks.rs"), /desktop_config_paths/);
});

test("Claude NOVA profiles stay selected across auth, turns, quota status, sessions, and hooks", () => {
  const read = (p) => fs.readFileSync(p, "utf8");
  const claude = readModuleSource("src-tauri/src/agents/claude_cli.rs", "src-tauri/src/agents/profiles.rs");
  const server = readModuleSource("src-tauri/src/server");
  const admin = readModuleSource("src-tauri/src/claude_admin.rs", "src-tauri/src/claude_hooks.rs");
  const ui = readModuleSource("src/components/AgentsSettingsSection.tsx", "src/components/agentsSettings");

  assert.match(claude, /\.join\("\.nova"\)\.join\("profiles"\)/);
  assert.match(claude, /profiles_root\("claude"\)/);
  assert.match(claude, /\.env\("CLAUDE_CONFIG_DIR", config_dir\)/);
  assert.match(claude, /resolve_active_claude_config_dir/);
  assert.match(claude, /list_past_claude_sessions/);
  assert.match(server, /AgentProvider::CodexCli \| AgentProvider::ClaudeCli/);
  assert.match(server, /"usageAvailable": false/);
  assert.match(server, /start_claude_profile_login/);
  assert.match(server, /\/agent\/accounts\/usage/);
  assert.match(server, /\/agent\/accounts\/select/);
  assert.match(server, /\/claude\/admin\/customization\/read/);
  assert.match(server, /\/claude\/admin\/permissions/);
  assert.match(server, /\/claude\/admin\/mcp/);
  assert.match(claude, /--include-partial-messages/);
  assert.match(claude, /--input-format/);
  assert.match(claude, /persistent_stream:\s*true/);
  assert.match(claude, /--fork-session/);
  assert.match(admin, /config_path\(config_dir\)/);
  assert.match(ui, /<AgentAccountSection/);
  assert.match(ui, /<ClaudeWorkspaceAdminSection/);
  assert.match(ui, /provider="claude_cli"/);
  assert.match(ui, /CLAUDE_CONFIG_DIR/);

  const composer = readModuleSource("src/components/AgentComposer.tsx", "src/components/composer");
  const meter = read("src/components/ContextMeterPopover.tsx");
  const typesTs = read("src/types.ts");
  assert.match(typesTs, /sessionCostUsd\?: number \| null/);
  assert.match(composer, /costUsd=\{session\.sessionCostUsd\}/);
  assert.match(meter, /costUsd\?: number \| null/);
  assert.match(claude, /total_cost_usd/);
  assert.match(claude, /AgentStreamEvent::FileEdited/);
});

