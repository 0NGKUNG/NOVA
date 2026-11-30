import React, { useCallback, useEffect, useMemo, useState } from "react";
import { Check, Cpu, Package, Plus, Search, Shield, SlidersHorizontal, Trash2 } from "lucide-react";
import { NovaSnapshot } from "../types";
import { novaApi } from "../lib/novaClient";
import { Nova } from "../components/Nova";
import { NovaSwitch, SettingRow, StatusBanner } from "../components/NovaSwitch";
import { AgentsSettingsSection } from "../components/AgentsSettingsSection";
import { AgyWorkspaceAdminSection } from "../components/AgyWorkspaceAdminSection";

interface HubSurfaceProps {
  snapshot: NovaSnapshot;
}

type SettingsSection = "general" | "agents" | "agy_workspace" | "hooks";

function formatAppPresetLabel(preset?: string): { text: string; cls: string } {
  switch (preset) {
    case "turbo":
      return { text: "App Preset: Turbo · Passthrough", cls: "badge-ok" };
    case "request_review":
      return { text: "App Preset: Request Review", cls: "badge-warn" };
    case "auto":
      return { text: "App Preset: Auto", cls: "workspace-chip" };
    default:
      return { text: "App Preset: Default", cls: "workspace-chip" };
  }
}

export const HubSurface: React.FC<HubSurfaceProps> = ({ snapshot }) => {
  const { settings, agyHooks } = snapshot;

  const [section, setSection] = useState<SettingsSection>("general");
  const [sidebarSearch, setSidebarSearch] = useState("");
  const [hookBanner, setHookBanner] = useState<{
    tone: "info" | "success" | "error";
    text: string;
  } | null>(null);

  const consumeTargetSection = useCallback(() => {
    try {
      const raw = localStorage.getItem("nova_hub_target_section");
      if (!raw) return;
      const parsed = JSON.parse(raw) as { section?: SettingsSection; ts?: number };
      if (
        parsed.section &&
        ["general", "agents", "agy_workspace", "hooks"].includes(parsed.section) &&
        (!parsed.ts || Date.now() - parsed.ts < 15_000)
      ) {
        setSection(parsed.section);
        localStorage.removeItem("nova_hub_target_section");
      }
    } catch {
      // ignore
    }
  }, []);

  useEffect(() => {
    consumeTargetSection();
    const onStorage = (ev: StorageEvent) => {
      if (ev.key === "nova_hub_target_section") consumeTargetSection();
    };
    window.addEventListener("storage", onStorage);
    window.addEventListener("focus", consumeTargetSection);
    return () => {
      window.removeEventListener("storage", onStorage);
      window.removeEventListener("focus", consumeTargetSection);
    };
  }, [consumeTargetSection]);

  // Rule creator
  const [rulePattern, setRulePattern] = useState("");
  const [ruleTool, setRuleTool] = useState("run_command");
  const [ruleAction, setRuleAction] = useState<"allow" | "deny">("allow");
  const [ruleScope, setRuleScope] = useState<"global" | "workspace">("global");

  const navItems: Array<{
    id: SettingsSection;
    label: string;
    keywords: string;
    icon: React.ReactNode;
  }> = [
    {
      id: "general",
      label: "General",
      keywords: "general island collapse delay hover sound audio fullscreen app pill chime",
      icon: <SlidersHorizontal size={15} />,
    },
    {
      id: "agents",
      label: "Agents",
      keywords: "agents cli agy codex default model effort permission usage sandbox",
      icon: <Cpu size={15} />,
    },
    {
      id: "agy_workspace",
      label: "AGY CLI Workspace",
      keywords:
        "agy plugins skills mcp servers settings.json rules tier version update switch account login custom agents",
      icon: <Package size={15} />,
    },
    {
      id: "hooks",
      label: "Desktop Hooks & Rules",
      keywords: "antigravity app hooks.json backup rules auto-approve risk turbo preset",
      icon: <Shield size={15} />,
    },
  ];

  const filteredNav = useMemo(() => {
    const q = sidebarSearch.trim().toLowerCase();
    if (!q) return navItems;
    return navItems.filter(
      (n) => n.label.toLowerCase().includes(q) || n.keywords.includes(q)
    );
  }, [sidebarSearch]);

  const presetBadge = agyHooks.detectedAppPreset
    ? formatAppPresetLabel(agyHooks.detectedAppPreset)
    : null;

  return (
    <div className="nova-hub-shell theme-obsidian aura-violet">
      <div className="nova-hub-frame">
        {/* LEFT SETTINGS SIDEBAR */}
        <aside className="nova-hub-sidebar">
          <div className="hub-brand-row">
            <Nova state="idle" size={36} soundEnabled={settings.soundEnabled} />
            <div className="hub-brand-copy">
              <div className="nova-logo-text">NOVA</div>
              <div className="hub-version-tag">Settings · v{snapshot.version}</div>
            </div>
          </div>

          <div className="hub-search-box">
            <Search size={13} />
            <input
              placeholder="Search settings…"
              value={sidebarSearch}
              onChange={(e) => setSidebarSearch(e.target.value)}
            />
          </div>

          <nav className="hub-nav-list" aria-label="Settings sections">
            {filteredNav.map((item) => (
              <button
                key={item.id}
                type="button"
                className={`hub-nav-btn ${section === item.id ? "active" : ""}`}
                onClick={() => setSection(item.id)}
              >
                {item.icon}
                <span>{item.label}</span>
              </button>
            ))}
          </nav>
        </aside>

        {/* MAIN SETTINGS CONTENT */}
        <main className="nova-hub-main">
          {/* 1. GENERAL */}
          {section === "general" && (
            <div className="hub-section">
              <header className="hub-page-header">
                <h2>General</h2>
                <p className="muted-note">
                  Configure Dynamic Island hover timing, fullscreen protection, and audio cues.
                </p>
              </header>

              <section className="hub-card settings-group-card">
                <div className="settings-group-label">Dynamic Island</div>
                <div className="settings-rows">
                  <SettingRow
                    title="Collapse delay"
                    description="Wait after the pointer leaves before folding the Island back to a pill."
                  >
                    <select
                      className="nova-select settings-compact-select"
                      value={Math.round((settings.islandCollapseDelayMs ?? 0) / 1000)}
                      onChange={(e) =>
                        void novaApi.saveSettings({
                          ...settings,
                          islandCollapseDelayMs: Number(e.target.value) * 1000,
                        })
                      }
                      aria-label="Island collapse delay"
                    >
                      <option value={0}>Immediately (0s)</option>
                      <option value={1}>1 second</option>
                      <option value={2}>2 seconds</option>
                      <option value={3}>3 seconds</option>
                      <option value={5}>5 seconds</option>
                      <option value={10}>10 seconds</option>
                      <option value={30}>30 seconds</option>
                    </select>
                  </SettingRow>

                  <SettingRow
                    title="Suppress during fullscreen"
                    description="Pause hover expand and popups while watching fullscreen video or gaming."
                  >
                    <NovaSwitch
                      ariaLabel="Suppress during fullscreen"
                      checked={settings.suppressFullscreen}
                      onChange={(checked) =>
                        void novaApi.saveSettings({
                          ...settings,
                          suppressFullscreen: checked,
                        })
                      }
                    />
                  </SettingRow>

                  <SettingRow
                    title="Show Desktop App activity in folded pill"
                    description="Display a subtle read-only indicator when Antigravity Desktop App is working (never adds App chats to NOVA tabs)."
                  >
                    <NovaSwitch
                      ariaLabel="Show Desktop App activity in folded pill"
                      checked={Boolean(settings.showAppActivityInPill)}
                      onChange={(checked) =>
                        void novaApi.saveSettings({
                          ...settings,
                          showAppActivityInPill: checked,
                        })
                      }
                    />
                  </SettingRow>
                </div>
              </section>

              <section className="hub-card settings-group-card">
                <div className="settings-group-label">Audio &amp; Chimes</div>
                <div className="settings-rows">
                  <SettingRow
                    title="NOVA audio feedback"
                    description="Play subtle micro-chimes for hover cues, urgent alerts, and completed CLI turns."
                  >
                    <NovaSwitch
                      ariaLabel="NOVA audio feedback"
                      checked={settings.soundEnabled}
                      onChange={(checked) =>
                        void novaApi.saveSettings({
                          ...settings,
                          soundEnabled: checked,
                        })
                      }
                    />
                  </SettingRow>

                  <SettingRow
                    title="Desktop App completion chime"
                    description="Also play a chime when Antigravity Desktop App finishes a response."
                    disabled={!settings.soundEnabled}
                  >
                    <NovaSwitch
                      ariaLabel="Desktop App completion chime"
                      disabled={!settings.soundEnabled}
                      checked={Boolean(settings.appCompletionSoundEnabled)}
                      onChange={(checked) =>
                        void novaApi.saveSettings({
                          ...settings,
                          appCompletionSoundEnabled: checked,
                        })
                      }
                    />
                  </SettingRow>
                </div>
              </section>
            </div>
          )}

          {/* 2. CODING AGENTS REGISTRY & DEFAULTS */}
          {section === "agents" && <AgentsSettingsSection snapshot={snapshot} />}

          {/* 3. AGY CLI WORKSPACE ADMIN (ACCOUNT, RULES, PLUGINS, MCP, UPDATE) */}
          {section === "agy_workspace" && <AgyWorkspaceAdminSection snapshot={snapshot} />}

          {/* 4. DESKTOP APP HOOKS & SMART APPROVAL RULES */}
          {section === "hooks" && (
            <div className="hub-section">
              <header className="hub-page-header">
                <h2>Desktop Hooks &amp; Rules</h2>
                <p className="muted-note">
                  Safely connects Antigravity Desktop App via <code>{agyHooks.hooksJsonPath}</code>{" "}
                  with automatic dated backups — strictly decoupled from NOVA&apos;s own CLI chats.
                </p>
              </header>

              {hookBanner && (
                <StatusBanner
                  tone={hookBanner.tone}
                  message={hookBanner.text}
                  onDismiss={() => setHookBanner(null)}
                />
              )}

              <section className="hub-card settings-group-card">
                <div className="settings-card-header-row">
                  <div className="settings-status-pills">
                    <span className={agyHooks.novaInstalled ? "badge-ok" : "badge-warn"}>
                      {agyHooks.novaInstalled ? "Hooks Active" : "Not Installed"}
                    </span>
                    {presetBadge && (
                      <span
                        className={presetBadge.cls}
                        title="Detected live from ~/.gemini/config/config.json (per-project overrides are also respected at runtime)"
                      >
                        {presetBadge.text}
                      </span>
                    )}
                    {agyHooks.coucouDetected && (
                      <span className="workspace-chip">
                        Coucou ({agyHooks.coucouEnabled ? "Enabled" : "Paused"})
                      </span>
                    )}
                  </div>

                  <div className="nova-btn-group">
                    <button
                      type="button"
                      className="nova-btn nova-btn-primary nova-btn-xs"
                      onClick={async () => {
                        const r = await novaApi.applyAntigravityHooks("install");
                        setHookBanner(
                          r.ok
                            ? {
                                tone: "success",
                                text: `Installed NOVA hooks. Backup saved at ${r.backupPath ?? "config dir"}.`,
                              }
                            : { tone: "error", text: r.error || "Failed to install hooks." }
                        );
                      }}
                    >
                      <Check size={13} />
                      <span>{agyHooks.novaInstalled ? "Refresh Hooks" : "Install Hooks"}</span>
                    </button>

                    {agyHooks.novaInstalled && (
                      <button
                        type="button"
                        className="nova-btn nova-btn-deny nova-btn-xs"
                        onClick={async () => {
                          const r = await novaApi.applyAntigravityHooks("uninstall");
                          setHookBanner(
                            r.ok
                              ? { tone: "info", text: "Removed NOVA hooks cleanly." }
                              : { tone: "error", text: r.error || "Failed to remove hooks." }
                          );
                        }}
                      >
                        Uninstall
                      </button>
                    )}

                    {agyHooks.coucouDetected && (
                      <button
                        type="button"
                        className="nova-btn nova-btn-ghost nova-btn-xs"
                        onClick={() =>
                          void novaApi.applyAntigravityHooks(
                            agyHooks.coucouEnabled ? "disable_coucou" : "enable_coucou"
                          )
                        }
                      >
                        {agyHooks.coucouEnabled ? "Pause Coucou" : "Resume Coucou"}
                      </button>
                    )}
                  </div>
                </div>

                <div className="settings-rows">
                  <SettingRow
                    title="Approve Desktop App actions in NOVA Alert UI"
                    description="Respects Antigravity App's real Turbo / Auto / Default / Request Review preset and stays silent in Turbo. CLI chats use native ACP permissions directly."
                  >
                    <NovaSwitch
                      ariaLabel="Approve Desktop App actions in NOVA Alert UI"
                      checked={settings.agyApproveInIsland}
                      onChange={(checked) =>
                        void novaApi.saveSettings({
                          ...settings,
                          agyApproveInIsland: checked,
                        })
                      }
                    />
                  </SettingRow>

                  <SettingRow
                    title="Auto-approve verified read-only commands"
                    description={
                      <>
                        Automatically allows safe local inspection and tests (
                        <code>git status</code>, <code>npm test</code>, <code>cargo check</code>).
                      </>
                    }
                  >
                    <NovaSwitch
                      ariaLabel="Auto-approve verified read-only commands"
                      checked={settings.autoApproveSafeReads}
                      onChange={(checked) =>
                        void novaApi.saveSettings({
                          ...settings,
                          autoApproveSafeReads: checked,
                        })
                      }
                    />
                  </SettingRow>
                </div>

                <details className="settings-disclosure">
                  <summary className="clickable muted-note">
                    Preview unified diff for <code>hooks.json</code>
                  </summary>
                  <pre className="nova-diff-pre" style={{ marginTop: 10 }}>
                    {agyHooks.diffPreview}
                  </pre>
                </details>
              </section>

              <section className="hub-card settings-group-card">
                <div className="settings-group-label">
                  Custom Scoped Approval Rules ({snapshot.approvalRules.length})
                </div>

                <div className="hooks-rule-form">
                  <select
                    className="nova-select"
                    value={ruleAction}
                    onChange={(e) => setRuleAction(e.target.value as "allow" | "deny")}
                    aria-label="Rule action"
                  >
                    <option value="allow">Allow</option>
                    <option value="deny">Block</option>
                  </select>
                  <select
                    className="nova-select"
                    value={ruleTool}
                    onChange={(e) => setRuleTool(e.target.value)}
                    aria-label="Tool matcher"
                  >
                    <option value="run_command">run_command</option>
                    <option value="edit_file">edit_file</option>
                    <option value="*">Any tool (*)</option>
                  </select>
                  <select
                    className="nova-select"
                    value={ruleScope}
                    onChange={(e) => setRuleScope(e.target.value as "global" | "workspace")}
                    aria-label="Rule scope"
                  >
                    <option value="global">Global</option>
                    <option value="workspace">Workspace</option>
                  </select>
                  <input
                    className="nova-input"
                    placeholder="Command prefix or pattern (e.g. npm run build)…"
                    value={rulePattern}
                    onChange={(e) => setRulePattern(e.target.value)}
                    onKeyDown={(e) => {
                      if (e.key === "Enter" && rulePattern.trim()) {
                        void novaApi.addRule({
                          action: ruleAction,
                          scope: ruleScope,
                          toolMatcher: ruleTool,
                          pattern: rulePattern.trim(),
                          label: `${ruleAction.toUpperCase()} "${rulePattern.trim()}"`,
                        });
                        setRulePattern("");
                      }
                    }}
                  />
                  <button
                    type="button"
                    className="nova-btn nova-btn-primary nova-btn-xs"
                    disabled={!rulePattern.trim()}
                    onClick={() => {
                      if (!rulePattern.trim()) return;
                      void novaApi.addRule({
                        action: ruleAction,
                        scope: ruleScope,
                        toolMatcher: ruleTool,
                        pattern: rulePattern.trim(),
                        label: `${ruleAction.toUpperCase()} "${rulePattern.trim()}"`,
                      });
                      setRulePattern("");
                    }}
                  >
                    <Plus size={13} /> Add
                  </button>
                </div>

                {snapshot.approvalRules.length === 0 ? (
                  <div className="settings-empty-note">
                    No custom NOVA rules yet. Deny rules always take priority, even in Turbo mode.
                  </div>
                ) : (
                  <div className="settings-list">
                    {snapshot.approvalRules.map((r) => (
                      <div key={r.id} className="settings-list-row">
                        <div className="settings-list-main">
                          <span className={r.action === "allow" ? "badge-ok" : "badge-warn"}>
                            {r.action.toUpperCase()}
                          </span>
                          <code className="settings-inline-code">{r.pattern}</code>
                          <span className="muted-note" style={{ fontSize: 11.5 }}>
                            {r.toolMatcher} · {r.scope}
                          </span>
                        </div>
                        <button
                          type="button"
                          className="nova-btn nova-btn-ghost nova-btn-xs"
                          title="Delete rule"
                          onClick={() => void novaApi.deleteRule(r.id)}
                        >
                          <Trash2 size={12} />
                        </button>
                      </div>
                    ))}
                  </div>
                )}
              </section>
            </div>
          )}
        </main>
      </div>
    </div>
  );
};
