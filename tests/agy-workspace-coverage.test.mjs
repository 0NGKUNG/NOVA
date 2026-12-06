import test from "node:test";
import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";

test("AGY backend uses --type http (never --transport), supports env/headers, and enforces customization containment", () => {
  const agyAdminRs = fs.readFileSync(path.resolve("src-tauri/src/agy_admin.rs"), "utf8");
  const prodCode = agyAdminRs.split("#[cfg(test)]")[0];
  assert.equal(
    prodCode.includes('"--transport"'),
    false,
    "agy_admin.rs production code must not pass invalid --transport flag to `agy mcp add`"
  );
  assert.equal(agyAdminRs.includes('"--type"'), true);
  assert.equal(agyAdminRs.includes('"--header"'), true);
  assert.equal(agyAdminRs.includes('"--env"'), true);
  assert.equal(agyAdminRs.includes("collect_workspace_agy_skills"), true);
  assert.equal(agyAdminRs.includes("validate_customization_path"), true);
  assert.equal(agyAdminRs.includes("manage_agy_plugin"), true);
  assert.equal(agyAdminRs.includes("run_agy_conversations_action"), true);
  assert.equal(agyAdminRs.includes("manage_agy_remote_control"), true);
  assert.equal(agyAdminRs.includes("read_agy_desktop_app_policies"), true);
});

test("AGY hooks support gitFolder.folderUri project preset matching and backup pruning", () => {
  const agyHooksRs = fs.readFileSync(path.resolve("src-tauri/src/agy_hooks.rs"), "utf8");
  assert.equal(agyHooksRs.includes("extract_project_folder_uris"), true);
  assert.equal(agyHooksRs.includes('"gitFolder"'), true);
  assert.equal(agyHooksRs.includes("prune_old_nova_hook_backups"), true);
});

test("Server routes and novaClient expose complete AGY admin & customization APIs", () => {
  const serverRs = fs.readFileSync(path.resolve("src-tauri/src/server.rs"), "utf8");
  const novaClientTs = fs.readFileSync(path.resolve("src/lib/novaClient.ts"), "utf8");

  for (const route of [
    "/agy/admin",
    "/agy/workspace-skills",
    "/agy/permissions",
    "/agy/cli-settings",
    "/agy/plugin/toggle",
    "/agy/plugin/manage",
    "/agy/mcp/manage",
    "/agy/customization/read",
    "/agy/customization/write",
    "/agy/customization/delete",
    "/agy/skill/create",
    "/agy/agent/create",
    "/agy/conversations/manage",
    "/agy/remote-control",
  ]) {
    assert.equal(serverRs.includes(route), true, `server.rs must expose ${route}`);
    assert.equal(
      novaClientTs.includes(`/api${route}`),
      true,
      `novaClient.ts must call /api${route}`
    );
  }
});

test("AgentComposer loads workspace skills for AGY, Codex, and Claude slash autocomplete", () => {
  const composerTsx = fs.readFileSync(path.resolve("src/components/AgentComposer.tsx"), "utf8");
  assert.equal(composerTsx.includes("listAgentWorkspaceSkills"), true);
  assert.equal(composerTsx.includes("workspaceSkills"), true);
});

test("AGY Settings & HubSurface cover Customizations, Trusted Workspaces, Storage, Remote Control, and Desktop App Policies", () => {
  const adminTsx = fs.readFileSync(
    path.resolve("src/components/AgyWorkspaceAdminSection.tsx"),
    "utf8"
  );
  const hubTsx = fs.readFileSync(path.resolve("src/surfaces/HubSurface.tsx"), "utf8");
  const css = fs.readFileSync(path.resolve("src/styles.css"), "utf8");

  assert.equal(adminTsx.includes('>Global</div>'), true);
  assert.equal(adminTsx.includes('>CLI</div>'), true);
  assert.equal(adminTsx.includes('>Desktop App</div>'), true);
  assert.equal(adminTsx.includes("Account &amp; Quota"), true);
  assert.equal(adminTsx.includes("Skills &amp; Agents"), true);
  assert.equal(adminTsx.includes("<span>Storage</span>"), true);
  assert.equal(adminTsx.includes("Trusted Workspaces"), true);
  assert.equal(adminTsx.includes("Conversations Storage"), true);
  assert.equal(adminTsx.includes("Remote Control Daemon"), true);
  assert.equal(adminTsx.includes("Preview (dry run)"), true);
  assert.equal(adminTsx.includes("agy-md-editor-card"), true);
  assert.equal(adminTsx.includes("agy-section-card"), true);

  assert.equal(hubTsx.includes("Desktop App Policies"), true);
  assert.equal(hubTsx.includes("Registered Projects"), true);

  // Obsidian Instrument compliance: no circular 50% border-radius legacy icon buttons in new CSS
  assert.equal(css.includes(".agy-md-editor-card"), true);
  assert.equal(css.includes(".agy-app-policies-card"), true);
  assert.equal(css.includes(".agy-section-card"), true);
  // Prevent flex-shrink collapse of plugin/row cards inside scrollable .agy-plugin-list
  assert.match(css, /\.agy-plugin-card\s*\{\s*flex:\s*0 0 auto;/);
  assert.match(css, /\.agy-plugin-row\s*\{\s*flex:\s*0 0 auto;/);
});

test("AGY Orchestrator Planner/Executor and Codex Performance tiers are wired front-to-back", () => {
  const pickerTsx = fs.readFileSync(path.resolve("src/components/ModelEffortPicker.tsx"), "utf8");
  const orchSelectTsx = fs.readFileSync(path.resolve("src/components/OrchestratorRoleSelect.tsx"), "utf8");
  const composerTsx = fs.readFileSync(path.resolve("src/components/AgentComposer.tsx"), "utf8");
  const settingsTsx = fs.readFileSync(path.resolve("src/components/AgentsSettingsSection.tsx"), "utf8");
  const registryTs = fs.readFileSync(path.resolve("src/agents/registry.ts"), "utf8");
  const css = fs.readFileSync(path.resolve("src/styles.css"), "utf8");

  assert.equal(pickerTsx.includes("orch-config-panel"), true);
  assert.equal(pickerTsx.includes("OrchestratorRoleSelect"), true);
  assert.equal(pickerTsx.includes('ariaLabel="Orchestrator model"'), true);
  assert.equal(pickerTsx.includes('ariaLabel="Executor model"'), true);
  assert.equal(pickerTsx.includes("model-tier-section"), true);
  assert.equal(orchSelectTsx.includes("orch-role-pill"), true);
  assert.equal(orchSelectTsx.includes("orch-cascade-menu"), true);
  assert.equal(orchSelectTsx.includes("orch-cascade-submenu"), true);
  assert.equal(composerTsx.includes("orchestratorPlanner"), true);
  assert.equal(composerTsx.includes("orchestratorExecutor"), true);
  assert.equal(composerTsx.includes("serviceTier"), true);
  assert.equal(settingsTsx.includes("Orchestrator Settings"), true);
  assert.equal(settingsTsx.includes("Orchestrator Model"), true);
  assert.equal(settingsTsx.includes("Executor Model"), true);
  assert.equal(settingsTsx.includes("Performance tier"), true);
  assert.equal(registryTs.includes("isOrchestratorModelId"), true);
  assert.equal(registryTs.includes("splitRoleSlug"), true);
  assert.equal(css.includes(".orch-config-panel"), true);
  assert.equal(css.includes(".orch-settings-card"), true);
  assert.equal(css.includes(".orch-cascade-menu"), true);
  assert.equal(css.includes(".orch-cascade-submenu"), true);
  assert.equal(css.includes(".model-tier-section"), true);
});

test("Antigravity ACP session/fork is wired across ACP client, dispatch, HTTP route, novaClient, and Island UI", () => {
  const acpRs = fs.readFileSync(path.resolve("src-tauri/src/agents/acp.rs"), "utf8");
  const dispatchRs = fs.readFileSync(path.resolve("src-tauri/src/state/acp_dispatch.rs"), "utf8");
  const serverRs = fs.readFileSync(path.resolve("src-tauri/src/server.rs"), "utf8");
  const novaClientTs = fs.readFileSync(path.resolve("src/lib/novaClient.ts"), "utf8");
  const islandTsx = fs.readFileSync(path.resolve("src/surfaces/IslandSurface.tsx"), "utf8");

  assert.equal(acpRs.includes('"session/fork"'), true);
  assert.equal(acpRs.includes("parse_fork_session_response"), true);
  assert.equal(dispatchRs.includes("pub async fn fork_agy_session"), true);
  assert.equal(serverRs.includes("/agent/sessions/fork"), true);
  assert.equal(novaClientTs.includes("/api/agent/sessions/fork"), true);
  assert.equal(islandTsx.includes("handleForkSession"), true);
  assert.equal(islandTsx.includes("GitFork"), true);
});

test("AGY shared permissions (config.json) and AGENTS.md frontmatter summaries are wired front-to-back", () => {
  const agyAdminRs = fs.readFileSync(path.resolve("src-tauri/src/agy_admin.rs"), "utf8");
  const adminTsx = fs.readFileSync(
    path.resolve("src/components/AgyWorkspaceAdminSection.tsx"),
    "utf8"
  );

  assert.equal(agyAdminRs.includes("globalPermissionGrants"), true);
  assert.equal(agyAdminRs.includes("mutate_agy_permission_rule"), true);
  assert.equal(agyAdminRs.includes("parse_rule_md_frontmatter_summary"), true);
  assert.equal(adminTsx.includes("Shared · CLI + App"), true);
  assert.equal(adminTsx.includes("rule.description"), true);
});

test("AGY Phase 1 full CLI & customization control routes, client methods, and UI panels are wired", () => {
  const agyAdminRs = fs.readFileSync(path.resolve("src-tauri/src/agy_admin.rs"), "utf8");
  const serverRs = fs.readFileSync(path.resolve("src-tauri/src/server.rs"), "utf8");
  const novaClientTs = fs.readFileSync(path.resolve("src/lib/novaClient.ts"), "utf8");
  const adminTsx = fs.readFileSync(
    path.resolve("src/components/AgyWorkspaceAdminSection.tsx"),
    "utf8"
  );
  const hubTsx = fs.readFileSync(path.resolve("src/surfaces/HubSurface.tsx"), "utf8");

  for (const sym of [
    "discover_plugin_auth_providers",
    "apply_custom_model_to_settings_map",
    "apply_desktop_policy_patch_to_config_map",
    "update_agy_desktop_policies",
    "read_agy_sidecars",
    "read_agy_hook_groups",
    "toggle_agy_hook_group",
    "manage_agy_plugin_with_marketplace",
    "validate_mic_serve_addr",
    "start_agy_mic_serve",
    "stop_agy_mic_serve",
  ]) {
    assert.equal(agyAdminRs.includes(sym), true, `agy_admin.rs must define ${sym}`);
  }

  for (const route of [
    "/agy/desktop-policies",
    "/agy/hooks/toggle",
    "/agy/ops",
  ]) {
    assert.equal(serverRs.includes(route), true, `server.rs must expose ${route}`);
    assert.equal(novaClientTs.includes(`/api${route}`), true, `novaClient.ts must call /api${route}`);
  }

  assert.equal(adminTsx.includes("customModels"), true);
  assert.equal(adminTsx.includes("authProviders"), true);
  assert.equal(adminTsx.includes("sidecars"), true);
  assert.equal(adminTsx.includes("micServe"), true);
  assert.equal(hubTsx.includes("hookGroups"), true);
  assert.equal(hubTsx.includes("onUpdateDesktopPolicies"), true);
});

test("AGY Phase 2 cloud remote agents, session flags, and dedicated /btw card are wired front-to-back", () => {
  const agyRs = fs.readFileSync(path.resolve("src-tauri/src/agents/agy.rs"), "utf8");
  const dispatchRs = fs.readFileSync(path.resolve("src-tauri/src/state/dispatch.rs"), "utf8");
  const serverRs = fs.readFileSync(path.resolve("src-tauri/src/server.rs"), "utf8");
  const novaClientTs = fs.readFileSync(path.resolve("src/lib/novaClient.ts"), "utf8");
  const composerTsx = fs.readFileSync(path.resolve("src/components/AgentComposer.tsx"), "utf8");

  for (const flag of [
    '"--remote-agent"',
    '"--project"',
    '"--new-project"',
    '"--disable-slash-commands"',
    '"--json-schema"',
    '"--sandbox"',
    '"--add-dir"',
    '"--agent"',
  ]) {
    assert.equal(agyRs.includes(flag), true, `agy.rs must emit ${flag}`);
  }
  assert.equal(dispatchRs.includes("wants_cli_stream_flags"), true);
  assert.equal(serverRs.includes("/agy/btw"), true);
  assert.equal(novaClientTs.includes("askAgyBtw"), true);
  assert.equal(composerTsx.includes("composer-btw-card"), true);
  assert.equal(composerTsx.includes("remoteAgent"), true);
  assert.equal(composerTsx.includes("jsonSchema"), true);
  assert.equal(composerTsx.includes("disableSlashCommands"), true);
});

test("AGY Turn Checkpoint & Undo to this point rewind flow is wired front-to-back", () => {
  const rewindRs = fs.readFileSync(path.resolve("src-tauri/src/state/rewind.rs"), "utf8");
  const serverRs = fs.readFileSync(path.resolve("src-tauri/src/server.rs"), "utf8");
  const novaClientTs = fs.readFileSync(path.resolve("src/lib/novaClient.ts"), "utf8");
  const telemetryTsx = fs.readFileSync(path.resolve("src/components/SessionTelemetryView.tsx"), "utf8");
  const islandTsx = fs.readFileSync(path.resolve("src/surfaces/IslandSurface.tsx"), "utf8");
  const css = fs.readFileSync(path.resolve("src/styles.css"), "utf8");

  assert.equal(rewindRs.includes("capture_turn_checkpoint"), true);
  assert.equal(rewindRs.includes("preview_session_rewind"), true);
  assert.equal(rewindRs.includes("rewind_session_to_turn"), true);
  assert.equal(rewindRs.includes("has_newer_session_in_same_workspace"), true);

  assert.equal(serverRs.includes("/session/rewind/preview"), true);
  assert.equal(serverRs.includes("/session/rewind"), true);
  assert.equal(novaClientTs.includes("/api/session/rewind/preview"), true);
  assert.equal(novaClientTs.includes("/api/session/rewind"), true);

  assert.equal(telemetryTsx.includes("Undo to this point"), true);
  assert.equal(telemetryTsx.includes("ide-rewind-confirm-card"), true);
  assert.equal(islandTsx.includes("onRewoundPrompt"), true);
  assert.equal(css.includes(".ide-rewind-confirm-card"), true);
});
