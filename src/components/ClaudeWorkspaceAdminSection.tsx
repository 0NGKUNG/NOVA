import React, { useMemo, useState } from "react";
import { Save } from "lucide-react";
import { AgentDescriptor, NovaSnapshot } from "../types";
import { novaApi } from "../lib/novaClient";
import { NovaSelect } from "./NovaSelect";
import {
  ProviderAdminRailHeaderInfo,
  ProviderWorkspaceAdminConfig,
  ProviderWorkspaceAdminSection,
} from "./workspaceAdmin/ProviderWorkspaceAdminSection";

interface ClaudeWorkspaceAdminSectionProps {
  snapshot: NovaSnapshot;
  agent: AgentDescriptor;
  isDefault: boolean;
  onSetDefault: () => void;
  accountContent: React.ReactNode;
  defaultsContent: React.ReactNode;
  hooksContent: React.ReactNode;
  profileKey?: string;
  quotaBadge?: React.ReactNode;
  renderRailHeader?: (info: ProviderAdminRailHeaderInfo) => React.ReactNode;
}

export const ClaudeWorkspaceAdminSection: React.FC<ClaudeWorkspaceAdminSectionProps> = (props) => {
  const [permissions, setPermissions] = useState({
    defaultMode: "default",
    allowText: "",
    askText: "",
    denyText: "",
  });

  const config = useMemo<ProviderWorkspaceAdminConfig>(
    () => ({
      providerLabel: "Claude",
      providerNoun: "Claude Code",
      accountSectionLabel: "Accounts & Sign-in",
      rulesFileLabel: "CLAUDE.md",
      editorSubtitle: "Changes are written to the active NOVA Claude profile or workspace.",
      workspacePickerTitle: "Select Claude workspace",
      workspaceMissingSkillsHint:
        "Choose a workspace to inspect its .claude/skills, .claude/agents, and CLAUDE.md files.",
      pluginsDescription:
        "Plugin activation is saved in the active profile's settings.json under enabledPlugins.",
      pluginsToggleDesc: (enabled) => (enabled ? "Enabled in settings.json" : "Disabled"),
      pluginsEmptyNote: "No Claude plugins are configured in this profile.",
      mcpAddDesc: "Register a local stdio process or HTTP endpoint for this Claude profile.",
      mcpListDesc: "Active MCP servers loaded for this Claude profile.",
      mcpRemoveTargetLabel: "Claude config",
      storageEmptyNote: "No saved Claude sessions in this profile yet.",
      summaryFallbackSubtitle: "CLI settings and local profiles",
      agentCreateTemplate:
        "---\nname: new-agent\ndescription: Describe what this subagent specializes in.\n---\n\nYou are a focused specialist agent.\n",
      rulesCreateTemplate: "# CLAUDE.md\n\nAdd workspace or global Claude instructions here.\n",
      loadOverview: async (workspacePath) => {
        const result = await novaApi.getClaudeAdmin(workspacePath);
        if (!result.ok || !result.overview) {
          throw new Error(result.error || "Could not load Claude Code settings.");
        }
        const ov = result.overview;
        setPermissions({
          defaultMode: ov.permissions?.defaultMode ?? "default",
          allowText: (ov.permissions?.allow ?? []).join("\n"),
          askText: (ov.permissions?.ask ?? []).join("\n"),
          denyText: (ov.permissions?.deny ?? []).join("\n"),
        });
        const permCount =
          (ov.permissions?.allow.length ?? 0) +
          (ov.permissions?.ask.length ?? 0) +
          (ov.permissions?.deny.length ?? 0);
        return {
          workspacePath: ov.workspacePath,
          locationLabel: ov.configDir ?? "Claude profile",
          hooksInstalled: ov.hooksInstalled ?? false,
          hooksPath: ov.settingsPath,
          plugins: ov.plugins ?? [],
          skills: ov.skills ?? [],
          agents: ov.agents ?? [],
          rules: ov.rules ?? [],
          mcpServers: ov.mcpServers ?? [],
          permissionsCount: permCount,
          storage: ov.storage ?? { count: 0, totalBytes: 0, items: [] },
        };
      },
      readCustomization: (req) => novaApi.readClaudeCustomization(req),
      writeCustomization: (req) => novaApi.writeClaudeCustomization(req),
      deleteCustomization: (req) => novaApi.deleteClaudeCustomization(req),
      togglePlugin: (name, enabled) => novaApi.toggleClaudePlugin(name, enabled),
      manageMcp: (action, server) => novaApi.manageClaudeMcp(action, server),
      deleteStorageSession: (sessionId) => novaApi.deleteClaudeStorageSession(sessionId),
      renderPermissionsSection: ({ busy, runAction }) => (
        <section className="codex-admin-section-body">
          <div className="codex-admin-card">
            <div className="codex-admin-card-head">
              <div>
                <h4>Permission Mode</h4>
                <p>Preserves unrelated settings.json keys and keeps dated backups.</p>
              </div>
              <button
                type="button"
                className="nova-btn nova-btn-primary"
                disabled={busy}
                onClick={() =>
                  void runAction(async () => {
                    const splitLines = (txt: string) =>
                      txt
                        .split(/\r?\n/)
                        .map((s) => s.trim())
                        .filter(Boolean);
                    const result = await novaApi.saveClaudePermissions({
                      defaultMode: permissions.defaultMode,
                      allow: splitLines(permissions.allowText),
                      ask: splitLines(permissions.askText),
                      deny: splitLines(permissions.denyText),
                    });
                    if (!result.ok) {
                      throw new Error(result.error || "Could not save Claude permissions.");
                    }
                  }, "Permissions saved. A dated settings.json backup was kept.")
                }
              >
                <Save size={13} />
                Save permissions
              </button>
            </div>
            <div className="codex-admin-form-grid">
              <label className="codex-admin-form-wide">
                Default permission mode
                <NovaSelect
                  value={permissions.defaultMode}
                  ariaLabel="Default permission mode"
                  options={[
                    { value: "default", label: "Default (prompt)" },
                    { value: "acceptEdits", label: "Accept edits" },
                    { value: "plan", label: "Plan" },
                    { value: "bypassPermissions", label: "Bypass permissions" },
                  ]}
                  onChange={(value) => setPermissions((p) => ({ ...p, defaultMode: value }))}
                />
              </label>
            </div>
          </div>

          <div className="agy-rules-columns">
            {(
              [
                {
                  key: "allow",
                  label: "ALLOW",
                  value: permissions.allowText,
                  placeholder: "Bash(git status*)",
                  onChange: (val: string) => setPermissions((p) => ({ ...p, allowText: val })),
                },
                {
                  key: "ask",
                  label: "ASK",
                  value: permissions.askText,
                  placeholder: "Bash(rm *)",
                  onChange: (val: string) => setPermissions((p) => ({ ...p, askText: val })),
                },
                {
                  key: "deny",
                  label: "DENY",
                  value: permissions.denyText,
                  placeholder: "Read(.env*)",
                  onChange: (val: string) => setPermissions((p) => ({ ...p, denyText: val })),
                },
              ] as const
            ).map((bucket) => {
              const count = bucket.value.split(/\r?\n/).filter((l) => l.trim()).length;
              return (
                <div key={bucket.key} className="agy-rule-bucket">
                  <div className="agy-rule-bucket-head">
                    <div className={`agy-rule-bucket-title is-${bucket.key}`}>
                      <span
                        className={`agy-rule-bucket-dot is-${bucket.key}`}
                        aria-hidden="true"
                      />
                      <span>{bucket.label}</span>
                    </div>
                    <span className={`agent-rail-count ${count === 0 ? "is-zero" : ""}`}>
                      {count}
                    </span>
                  </div>
                  <textarea
                    className="nova-input codex-admin-trusted-dirs"
                    value={bucket.value}
                    onChange={(event) => bucket.onChange(event.target.value)}
                    placeholder={bucket.placeholder}
                  />
                </div>
              );
            })}
          </div>
        </section>
      ),
    }),
    [permissions]
  );

  return <ProviderWorkspaceAdminSection {...props} config={config} />;
};
