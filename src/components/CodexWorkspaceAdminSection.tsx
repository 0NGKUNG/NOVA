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

interface CodexWorkspaceAdminSectionProps {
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

export const CodexWorkspaceAdminSection: React.FC<CodexWorkspaceAdminSectionProps> = (props) => {
  const [permissions, setPermissions] = useState({
    sandboxMode: "workspace-write",
    approvalPolicy: "on-request",
    trustedDirsText: "",
  });

  const config = useMemo<ProviderWorkspaceAdminConfig>(
    () => ({
      providerLabel: "Codex",
      providerNoun: "Codex",
      accountSectionLabel: "Accounts & Quota",
      rulesFileLabel: "AGENTS.md",
      editorSubtitle: "Changes are written to the selected Codex profile or workspace.",
      workspacePickerTitle: "Select Codex workspace",
      workspaceMissingSkillsHint: "Choose a workspace to inspect its local skills, agents, and rules.",
      pluginsDescription:
        "Plugin enablement is stored in config.toml. Marketplace and plugin files are only inspected locally.",
      pluginsToggleDesc: (enabled) => (enabled ? "Enabled in config.toml" : "Disabled"),
      pluginsEmptyNote: "No Codex plugins are configured in this profile.",
      mcpAddDesc: "Register a local stdio binary or remote HTTP endpoint in config.toml.",
      mcpListDesc: "Active MCP servers loaded for this Codex profile.",
      mcpRemoveTargetLabel: "config.toml",
      storageEmptyNote: "No saved Codex session rollouts in this profile yet.",
      summaryFallbackSubtitle: "CLI settings and local data",
      agentCreateTemplate: "",
      rulesCreateTemplate: "",
      loadOverview: async (workspacePath) => {
        const [result, hooksResult] = await Promise.all([
          novaApi.getCodexAdminOverview(workspacePath),
          novaApi.getCodexHooks().catch(() => null),
        ]);
        if (!result.ok || !result.overview) {
          throw new Error(result.error || "Could not load Codex settings.");
        }
        const ov = result.overview;
        setPermissions({
          sandboxMode: ov.permissions.sandboxMode,
          approvalPolicy: ov.permissions.approvalPolicy,
          trustedDirsText: ov.permissions.trustedDirs.join("\n"),
        });
        return {
          workspacePath: ov.workspacePath,
          locationLabel: ov.home ?? "Codex profile",
          hooksInstalled: hooksResult?.ok && hooksResult.status ? hooksResult.status.installed : false,
          hooksPath:
            (hooksResult?.ok && hooksResult.status ? hooksResult.status.configPath : undefined) ??
            ov.configPath,
          plugins: ov.plugins,
          skills: ov.skills,
          agents: ov.agents,
          rules: ov.rules,
          mcpServers: ov.mcpServers,
          permissionsCount: ov.permissions.trustedDirs.length,
          storage: ov.storage,
        };
      },
      readCustomization: (req) => novaApi.readCodexCustomization(req),
      writeCustomization: (req) => novaApi.writeCodexCustomization(req),
      deleteCustomization: (req) => novaApi.deleteCodexCustomization(req),
      togglePlugin: (name, enabled) => novaApi.toggleCodexPlugin(name, enabled),
      manageMcp: (action, server) => novaApi.manageCodexMcp(action, server),
      deleteStorageSession: (sessionId) => novaApi.deleteCodexStorageSession(sessionId),
      renderPermissionsSection: ({ busy, runAction }) => (
        <section className="codex-admin-section-body">
          <div className="codex-admin-card">
            <div className="codex-admin-card-head">
              <div>
                <h4>CLI Permission Policy</h4>
                <p>Configure default sandbox access, approval prompts, and writable paths.</p>
              </div>
            </div>
            <div className="codex-admin-form-grid">
              <label>
                Sandbox mode
                <NovaSelect
                  value={permissions.sandboxMode}
                  ariaLabel="Sandbox mode"
                  options={[
                    { value: "read-only", label: "Read only" },
                    { value: "workspace-write", label: "Workspace write" },
                    { value: "danger-full-access", label: "Full access" },
                  ]}
                  onChange={(value) => setPermissions((p) => ({ ...p, sandboxMode: value }))}
                />
              </label>
              <label>
                Approval policy
                <NovaSelect
                  value={permissions.approvalPolicy}
                  ariaLabel="Approval policy"
                  options={[
                    { value: "untrusted", label: "Untrusted" },
                    { value: "on-request", label: "On request" },
                    { value: "on-failure", label: "On failure" },
                    { value: "never", label: "Never" },
                  ]}
                  onChange={(value) => setPermissions((p) => ({ ...p, approvalPolicy: value }))}
                />
              </label>
              <label className="codex-admin-form-wide">
                Trusted writable directories
                <textarea
                  className="nova-input codex-admin-trusted-dirs"
                  value={permissions.trustedDirsText}
                  onChange={(event) =>
                    setPermissions((p) => ({ ...p, trustedDirsText: event.target.value }))
                  }
                  placeholder="One path per line"
                />
              </label>
            </div>
            <div className="codex-admin-card-footer">
              <span className="codex-admin-muted">
                Preserves unrelated config.toml values and creates a dated backup.
              </span>
              <button
                type="button"
                className="nova-btn nova-btn-primary"
                disabled={busy}
                onClick={() =>
                  void runAction(async () => {
                    const result = await novaApi.saveCodexPermissions({
                      sandboxMode: permissions.sandboxMode,
                      approvalPolicy: permissions.approvalPolicy,
                      trustedDirs: permissions.trustedDirsText
                        .split(/\r?\n/)
                        .map((s) => s.trim())
                        .filter(Boolean),
                    });
                    if (!result.ok) {
                      throw new Error(result.error || "Could not save Codex permissions.");
                    }
                  }, "Permissions saved. A dated config backup was kept.")
                }
              >
                <Save size={13} />
                Save permissions
              </button>
            </div>
          </div>
        </section>
      ),
    }),
    [permissions]
  );

  return <ProviderWorkspaceAdminSection {...props} config={config} />;
};
