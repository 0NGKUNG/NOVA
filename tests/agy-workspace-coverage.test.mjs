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

test("AgentComposer loads workspace skills for AGY slash autocomplete", () => {
  const composerTsx = fs.readFileSync(path.resolve("src/components/AgentComposer.tsx"), "utf8");
  assert.equal(composerTsx.includes("getAgyWorkspaceSkills"), true);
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
