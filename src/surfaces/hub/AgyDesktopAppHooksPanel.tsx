import React, { useState } from "react";
import { Check, ChevronRight } from "lucide-react";
import { AgyDesktopAppPolicies, AgyHookStatus, NovaSettings } from "../../types";
import { novaApi } from "../../lib/novaClient";
import type { AgyDesktopAppHooksExtras } from "../../components/AgyWorkspaceAdminSection";
import { NovaSelect } from "../../components/NovaSelect";
import { NovaSwitch, SettingRow, StatusBanner } from "../../components/NovaSwitch";

export function formatAppPresetLabel(preset?: string): string {
  switch (preset) {
    case "turbo":
      return "Preset: Turbo · Passthrough";
    case "request_review":
      return "Preset: Request Review";
    case "auto":
      return "Preset: Auto";
    default:
      return "Preset: Default";
  }
}

interface AgyDesktopAppHooksPanelProps {
  settings: NovaSettings;
  agyHooks: AgyHookStatus;
  hooksFileName: string;
  presetLabel: string | null;
  desktopPolicies?: AgyDesktopAppPolicies;
  extras?: AgyDesktopAppHooksExtras;
}

export const AgyDesktopAppHooksPanel: React.FC<AgyDesktopAppHooksPanelProps> = ({
  settings,
  agyHooks,
  hooksFileName,
  presetLabel,
  desktopPolicies,
  extras,
}) => {
  const [hookBanner, setHookBanner] = useState<{
    tone: "info" | "success" | "error";
    text: string;
  } | null>(null);
  const [diffPreviewOpen, setDiffPreviewOpen] = useState(false);

  const handleInstallHooks = async () => {
    const r = await novaApi.applyAntigravityHooks("install");
    setHookBanner(
      r.ok
        ? {
            tone: "success",
            text: `Installed NOVA hooks. Backup saved at ${r.backupPath ?? "config dir"}.`,
          }
        : { tone: "error", text: r.error || "Failed to install hooks." }
    );
  };

  const handleUninstallHooks = async () => {
    const r = await novaApi.applyAntigravityHooks("uninstall");
    setHookBanner(
      r.ok
        ? { tone: "info", text: "Removed NOVA hooks cleanly." }
        : { tone: "error", text: r.error || "Failed to remove hooks." }
    );
  };

  const canEditPolicies = Boolean(extras?.onUpdateDesktopPolicies);
  const presetSelectVal = (() => {
    switch (desktopPolicies?.permissionPreset) {
      case "turbo":
        return "AGENT_PERMISSION_PRESET_TURBO";
      case "auto":
        return "AGENT_PERMISSION_PRESET_AUTO";
      case "request_review":
        return "AGENT_PERMISSION_PRESET_REVIEW";
      case "plan":
        return "AGENT_PERMISSION_PRESET_PLAN";
      case "custom":
        return "AGENT_PERMISSION_PRESET_CUSTOM";
      default:
        return "AGENT_PERMISSION_PRESET_TURBO";
    }
  })();

  return (
    <section className="agent-rail-panel agent-panel-enter" role="tabpanel">
      <div className="agent-rail-panel-head">
        <div>
          <h3>Desktop App &amp; Hooks</h3>
          <p className="agent-rail-panel-desc" title={`Hooks file: ${agyHooks.hooksJsonPath}`}>
            {[presetLabel || "Antigravity Desktop App", hooksFileName].filter(Boolean).join(" · ")}
          </p>
        </div>

        <div className="nova-btn-group">
          <button
            type="button"
            className="nova-btn nova-btn-primary nova-btn-xs"
            title="Updates hooks.json and saves a dated backup."
            onClick={() => void handleInstallHooks()}
          >
            <Check size={13} />
            <span>{agyHooks.novaInstalled ? "Refresh Hooks" : "Install Hooks"}</span>
          </button>

          {agyHooks.novaInstalled && (
            <button
              type="button"
              className="nova-btn nova-btn-deny nova-btn-xs"
              onClick={() => void handleUninstallHooks()}
            >
              Uninstall
            </button>
          )}
        </div>
      </div>

      {hookBanner && (
        <StatusBanner
          tone={hookBanner.tone}
          message={hookBanner.text}
          onDismiss={() => setHookBanner(null)}
        />
      )}

      <div className="settings-rows agent-rail-settings-rows">
        <SettingRow
          title="Show activity in Island"
          description="Mirror live Antigravity App progress in the pill."
        >
          <NovaSwitch
            ariaLabel="Show Desktop App activity in folded pill"
            checked={Boolean(settings.showAppActivityInPill)}
            onChange={(checked) =>
              void novaApi.saveSettings({ ...settings, showAppActivityInPill: checked })
            }
          />
        </SettingRow>

        <SettingRow
          title="Completion chime"
          description={
            !settings.soundEnabled
              ? "Enable NOVA sounds in General first."
              : "Play a chime when Antigravity App finishes a turn."
          }
          disabled={!settings.soundEnabled}
        >
          <NovaSwitch
            ariaLabel="Desktop App completion chime"
            disabled={!settings.soundEnabled}
            checked={Boolean(settings.appCompletionSoundEnabled)}
            onChange={(checked) =>
              void novaApi.saveSettings({ ...settings, appCompletionSoundEnabled: checked })
            }
          />
        </SettingRow>

        <SettingRow
          title="Show approvals in NOVA"
          description="Show App command and edit approvals in NOVA."
        >
          <NovaSwitch
            ariaLabel="Approve Desktop App actions in NOVA Alert UI"
            checked={settings.agyApproveInIsland}
            onChange={(checked) =>
              void novaApi.saveSettings({ ...settings, agyApproveInIsland: checked })
            }
          />
        </SettingRow>

        <SettingRow
          title="Auto-approve safe read-only commands"
          description="Allow verified read-only commands without prompting."
        >
          <NovaSwitch
            ariaLabel="Auto-approve verified read-only commands"
            checked={settings.autoApproveSafeReads}
            onChange={(checked) =>
              void novaApi.saveSettings({ ...settings, autoApproveSafeReads: checked })
            }
          />
        </SettingRow>
      </div>

      <div className="agent-rail-hooks-meta">
        <div className="settings-disclosure">
          <button
            type="button"
            className="settings-disclosure-trigger"
            aria-expanded={diffPreviewOpen}
            title={agyHooks.hooksJsonPath}
            onClick={() => setDiffPreviewOpen((v) => !v)}
          >
            <ChevronRight
              size={13}
              className={`settings-disclosure-chev ${diffPreviewOpen ? "is-open" : ""}`}
            />
            <span>
              Preview unified diff for <code>{hooksFileName}</code>
            </span>
          </button>
          {diffPreviewOpen && (
            <pre className="nova-diff-pre" style={{ marginTop: 10 }}>
              {agyHooks.diffPreview}
            </pre>
          )}
        </div>
      </div>

      {desktopPolicies && (
        <div className="agy-app-policies-card">
          <div className="agy-app-policies-head">
            <div>
              <h4>Desktop App Policies</h4>
              <p className="agent-rail-panel-desc">
                {canEditPolicies
                  ? "Live controls synced with Antigravity App config.json (saves dated backup)."
                  : "Live read-only view from Antigravity App config.json."}
              </p>
            </div>
            <div className="nova-btn-group">
              {desktopPolicies.configPath && extras?.onOpenJsonEditor && (
                <button
                  type="button"
                  className="nova-btn nova-btn-ghost nova-btn-xs"
                  onClick={() =>
                    extras.onOpenJsonEditor!("Shared config.json", desktopPolicies.configPath)
                  }
                >
                  Edit config.json
                </button>
              )}
              {desktopPolicies.configPath && (
                <button
                  type="button"
                  className="nova-btn nova-btn-ghost nova-btn-xs"
                  title={desktopPolicies.configPath}
                  onClick={() => {
                    const dir = desktopPolicies.configPath.replace(/[\\/][^\\/]+$/, "");
                    void novaApi.openExternalUrl(dir || desktopPolicies.configPath);
                  }}
                >
                  Open config folder
                </button>
              )}
            </div>
          </div>

          <div className="agy-policy-grid">
            <div className="agy-policy-cell">
              <span className="agy-policy-key">Permission Preset</span>
              {canEditPolicies ? (
                <div className="agy-policy-control">
                  <NovaSelect
                    ariaLabel="Desktop App Permission Preset"
                    value={presetSelectVal}
                    options={[
                      { value: "AGENT_PERMISSION_PRESET_TURBO", label: "Turbo" },
                      { value: "AGENT_PERMISSION_PRESET_AUTO", label: "Auto" },
                      { value: "AGENT_PERMISSION_PRESET_REVIEW", label: "Review" },
                      { value: "AGENT_PERMISSION_PRESET_PLAN", label: "Plan" },
                      { value: "AGENT_PERMISSION_PRESET_CUSTOM", label: "Custom" },
                    ]}
                    onChange={(val) =>
                      void extras!.onUpdateDesktopPolicies!({ permissionPreset: val })
                    }
                  />
                </div>
              ) : (
                <span className="agy-policy-val">
                  {formatAppPresetLabel(desktopPolicies.permissionPreset).replace("Preset: ", "")}
                </span>
              )}
            </div>

            <div className="agy-policy-cell">
              <span className="agy-policy-key">Auto-Execution</span>
              {canEditPolicies ? (
                <div className="agy-policy-control">
                  <NovaSelect
                    ariaLabel="Desktop App Auto-Execution Policy"
                    value={
                      desktopPolicies.autoExecutionPolicy ||
                      "CASCADE_COMMANDS_AUTO_EXECUTION_AUTO"
                    }
                    options={[
                      { value: "CASCADE_COMMANDS_AUTO_EXECUTION_EAGER", label: "Eager" },
                      { value: "CASCADE_COMMANDS_AUTO_EXECUTION_AUTO", label: "Auto" },
                      { value: "CASCADE_COMMANDS_AUTO_EXECUTION_OFF", label: "Off" },
                    ]}
                    onChange={(val) =>
                      void extras!.onUpdateDesktopPolicies!({ autoExecutionPolicy: val })
                    }
                  />
                </div>
              ) : (
                <span className="agy-policy-val">
                  {(desktopPolicies.autoExecutionPolicy || "Default")
                    .replace("CASCADE_COMMANDS_AUTO_EXECUTION_", "")
                    .toLowerCase()}
                </span>
              )}
            </div>

            <div className="agy-policy-cell">
              <span className="agy-policy-key">Non-Workspace Files</span>
              {canEditPolicies ? (
                <div className="agy-policy-control">
                  <NovaSelect
                    ariaLabel="Non-Workspace File Access"
                    value={
                      desktopPolicies.nonWorkspaceFileAccessPolicy || "AGENT_SETTING_POLICY_ASK"
                    }
                    options={[
                      { value: "AGENT_SETTING_POLICY_ALLOW", label: "Allow" },
                      { value: "AGENT_SETTING_POLICY_ASK", label: "Ask" },
                      { value: "AGENT_SETTING_POLICY_DENY", label: "Deny" },
                    ]}
                    onChange={(val) =>
                      void extras!.onUpdateDesktopPolicies!({ nonWorkspaceFileAccessPolicy: val })
                    }
                  />
                </div>
              ) : (
                <span className="agy-policy-val">
                  {(desktopPolicies.nonWorkspaceFileAccessPolicy || "Default")
                    .replace("AGENT_SETTING_POLICY_", "")
                    .toLowerCase()}
                </span>
              )}
            </div>

            <div className="agy-policy-cell">
              <span className="agy-policy-key">Browser JS</span>
              {canEditPolicies ? (
                <div className="agy-policy-control">
                  <NovaSelect
                    ariaLabel="Browser JS Execution Policy"
                    value={
                      desktopPolicies.browserJsExecutionPolicy ||
                      "BROWSER_JS_EXECUTION_POLICY_DISABLED"
                    }
                    options={[
                      { value: "BROWSER_JS_EXECUTION_POLICY_DISABLED", label: "Disabled" },
                      { value: "BROWSER_JS_EXECUTION_POLICY_ASK", label: "Ask" },
                      { value: "BROWSER_JS_EXECUTION_POLICY_ENABLED", label: "Enabled" },
                    ]}
                    onChange={(val) =>
                      void extras!.onUpdateDesktopPolicies!({ browserJsExecutionPolicy: val })
                    }
                  />
                </div>
              ) : (
                <span className="agy-policy-val">
                  {(desktopPolicies.browserJsExecutionPolicy || "Default")
                    .replace("BROWSER_JS_EXECUTION_POLICY_", "")
                    .toLowerCase()}
                </span>
              )}
            </div>

            <div className="agy-policy-cell">
              <span className="agy-policy-key">Terminal Sandbox</span>
              {canEditPolicies ? (
                <div className="agy-policy-control">
                  <NovaSwitch
                    ariaLabel="Desktop App Terminal Sandbox"
                    checked={Boolean(desktopPolicies.enableTerminalSandbox)}
                    onChange={(checked) =>
                      void extras!.onUpdateDesktopPolicies!({ enableTerminalSandbox: checked })
                    }
                  />
                </div>
              ) : (
                <span className="agy-policy-val">
                  {desktopPolicies.enableTerminalSandbox == null
                    ? "Default"
                    : desktopPolicies.enableTerminalSandbox
                      ? "Enabled"
                      : "Off"}
                </span>
              )}
            </div>

            <div className="agy-policy-cell">
              <span className="agy-policy-key">Remote Control</span>
              {canEditPolicies ? (
                <div className="agy-policy-control">
                  <NovaSwitch
                    ariaLabel="Desktop App Remote Control"
                    checked={Boolean(desktopPolicies.remoteControlEnabled)}
                    onChange={(checked) =>
                      void extras!.onUpdateDesktopPolicies!({ remoteControlEnabled: checked })
                    }
                  />
                </div>
              ) : (
                <span className="agy-policy-val">
                  {desktopPolicies.remoteControlEnabled ? "Enabled" : "Off"}
                </span>
              )}
            </div>

            <div className="agy-policy-cell">
              <span className="agy-policy-key">Global Grants</span>
              <span className="agy-policy-val">
                {desktopPolicies.globalAllowGrants.length} allow ·{" "}
                {desktopPolicies.globalDenyGrants.length} deny
              </span>
            </div>
          </div>

          {desktopPolicies.projects.length > 0 && (
            <div className="agy-policy-projects">
              <div className="agy-policy-projects-title">
                Registered Projects ({desktopPolicies.projects.length})
              </div>
              <div className="agy-policy-project-list">
                {desktopPolicies.projects.slice(0, 8).map((proj) => (
                  <div
                    key={proj.id || proj.name}
                    className="agy-policy-project-row"
                    title={proj.folderPath || proj.name}
                  >
                    <div className="agy-policy-project-main">
                      <strong>{proj.name || "Project"}</strong>
                      {proj.folderPath && <code>{proj.folderPath}</code>}
                    </div>
                    <div className="agy-policy-project-badges">
                      {proj.permissionPreset ? (
                        <span className="workspace-chip">
                          {formatAppPresetLabel(proj.permissionPreset).replace("Preset: ", "")}
                        </span>
                      ) : (
                        <span className="muted-note" style={{ fontSize: 11.5 }}>
                          Inherits global
                        </span>
                      )}
                      {proj.sandboxEnabled !== null && proj.sandboxEnabled !== undefined && (
                        <span className="workspace-chip">
                          {proj.sandboxEnabled ? "Sandbox On" : "Sandbox Off"}
                        </span>
                      )}
                    </div>
                  </div>
                ))}
              </div>
            </div>
          )}
        </div>
      )}

      {extras?.hookGroups && (
        <div className="agy-app-policies-card">
          <div className="agy-app-policies-head">
            <div>
              <h4>All Hook Groups (<code>hooks.json</code>)</h4>
              <p className="agent-rail-panel-desc">
                Toggle individual hook groups or edit raw <code>hooks.json</code> directly.
              </p>
            </div>
            {(extras.hooksJsonPath || agyHooks.hooksJsonPath) && extras.onOpenJsonEditor && (
              <button
                type="button"
                className="nova-btn nova-btn-ghost nova-btn-xs"
                onClick={() =>
                  extras.onOpenJsonEditor!(
                    "AGY hooks.json",
                    extras.hooksJsonPath || agyHooks.hooksJsonPath
                  )
                }
              >
                Edit hooks.json
              </button>
            )}
          </div>
          {extras.hookGroups.length === 0 ? (
            <div className="settings-empty-note">No hook groups found in hooks.json.</div>
          ) : (
            <div className="agy-conv-list">
              {extras.hookGroups.map((hg) => (
                <div key={hg.name} className="agy-conv-row">
                  <div style={{ minWidth: 0, flex: "1 1 auto" }}>
                    <strong style={{ fontSize: 12.5, color: "#f4f3f0" }}>{hg.name}</strong>
                    <div className="muted-note" style={{ fontSize: 11 }}>
                      {hg.events.join(" · ") || "no events"}
                    </div>
                  </div>
                  {extras.onToggleHookGroup && (
                    <NovaSwitch
                      ariaLabel={`${hg.enabled ? "Disable" : "Enable"} hook group ${hg.name}`}
                      checked={hg.enabled}
                      onChange={(checked) => void extras.onToggleHookGroup!(hg.name, checked)}
                    />
                  )}
                </div>
              ))}
            </div>
          )}
        </div>
      )}
    </section>
  );
};
