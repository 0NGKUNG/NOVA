import React, { useCallback, useEffect, useLayoutEffect, useMemo, useRef, useState } from "react";
import {
  Check,
  ChevronRight,
  Cpu,
  Monitor,
  Package,
  Plus,
  Search,
  SlidersHorizontal,
  Terminal,
  Trash2,
} from "lucide-react";
import { NovaSnapshot } from "../types";
import { novaApi } from "../lib/novaClient";
import { Nova } from "../components/Nova";
import { NovaSelect, NovaSwitch, SettingRow, StatusBanner } from "../components/NovaSwitch";
import { AgentBrandIcon } from "../components/AgentComposer";
import { AgentsSettingsSection } from "../components/AgentsSettingsSection";
import { AgyWorkspaceAdminSection } from "../components/AgyWorkspaceAdminSection";

interface HubSurfaceProps {
  snapshot: NovaSnapshot;
}

type SettingsSection = "general" | "agents" | "agy_workspace" | "hooks";
type DesktopAppId = "antigravity_app";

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

  // Desktop Apps tab state & underline indicator
  const [selectedDesktopApp, setSelectedDesktopApp] = useState<DesktopAppId>("antigravity_app");
  const desktopTabListRef = useRef<HTMLDivElement | null>(null);
  const desktopTabRefs = useRef<Partial<Record<DesktopAppId, HTMLButtonElement | null>>>({});
  const [desktopIndicator, setDesktopIndicator] = useState<{ left: number; width: number }>({
    left: 0,
    width: 0,
  });

  const measureDesktopIndicator = useCallback(() => {
    const btn = desktopTabRefs.current[selectedDesktopApp];
    if (!btn) return;
    setDesktopIndicator((prev) =>
      prev.left === btn.offsetLeft && prev.width === btn.offsetWidth
        ? prev
        : { left: btn.offsetLeft, width: btn.offsetWidth }
    );
  }, [selectedDesktopApp]);

  useLayoutEffect(() => {
    if (section !== "hooks") return;
    measureDesktopIndicator();
    const listEl = desktopTabListRef.current;
    if (!listEl || typeof ResizeObserver === "undefined") return;
    const observer = new ResizeObserver(measureDesktopIndicator);
    observer.observe(listEl);
    const activeBtn = desktopTabRefs.current[selectedDesktopApp];
    if (activeBtn) observer.observe(activeBtn);
    return () => observer.disconnect();
  }, [section, selectedDesktopApp, measureDesktopIndicator, agyHooks.novaInstalled]);

  // Rule creator
  const [rulePattern, setRulePattern] = useState("");
  const [ruleTool, setRuleTool] = useState("run_command");
  const [ruleAction, setRuleAction] = useState<"allow" | "deny">("allow");
  const [ruleScope, setRuleScope] = useState<"global" | "workspace">("global");
  const [diffPreviewOpen, setDiffPreviewOpen] = useState(false);

  const navItems: Array<{
    id: SettingsSection;
    label: string;
    keywords: string;
    icon: React.ReactNode;
  }> = [
    {
      id: "general",
      label: "General",
      keywords: "general island collapse delay hover sound audio fullscreen",
      icon: <SlidersHorizontal size={15} />,
    },
    {
      id: "agents",
      label: "CLI Agents",
      keywords: "cli agents agy codex default model effort permission usage sandbox accounts",
      icon: <Cpu size={15} />,
    },
    {
      id: "hooks",
      label: "Desktop Apps",
      keywords:
        "desktop apps antigravity app hooks.json backup rules auto-approve risk turbo preset activity pill chime coucou",
      icon: <Monitor size={15} />,
    },
    {
      id: "agy_workspace",
      label: "AGY CLI Workspace",
      keywords:
        "agy plugins skills mcp servers settings.json rules tier version update switch account login custom agents",
      icon: <Package size={15} />,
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
              </header>

              <section className="hub-card settings-group-card">
                <div className="settings-group-label">Dynamic Island</div>
                <div className="settings-rows">
                  <SettingRow
                    title="Collapse delay"
                  >
                    <NovaSelect
                      className="settings-compact-select"
                      ariaLabel="Island collapse delay"
                      value={String(Math.round((settings.islandCollapseDelayMs ?? 0) / 1000))}
                      options={[
                        { value: "0", label: "Immediately (0s)" },
                        { value: "1", label: "1 second" },
                        { value: "2", label: "2 seconds" },
                        { value: "3", label: "3 seconds" },
                        { value: "5", label: "5 seconds" },
                        { value: "10", label: "10 seconds" },
                        { value: "30", label: "30 seconds" },
                      ]}
                      onChange={(next) =>
                        void novaApi.saveSettings({
                          ...settings,
                          islandCollapseDelayMs: Number(next) * 1000,
                        })
                      }
                    />
                  </SettingRow>

                  <SettingRow
                    title="Pause on fullscreen"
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
                </div>
              </section>

              <section className="hub-card settings-group-card">
                <div className="settings-group-label">Audio &amp; Chimes</div>
                <div className="settings-rows">
                  <SettingRow
                    title="NOVA sounds"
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
                </div>
              </section>
            </div>
          )}

          {/* 2. CLI CODING AGENTS */}
          {section === "agents" && (
            <AgentsSettingsSection
              snapshot={snapshot}
              onOpenAgyWorkspace={() => setSection("agy_workspace")}
            />
          )}

          {/* 3. DESKTOP APPS (HOOKS, ACTIVITY, CHIMES & APPROVAL RULES) */}
          {section === "hooks" && (
            <div className="hub-section">
              <header className="hub-page-header">
                <h2>Desktop Apps</h2>
              </header>

              <div className="agent-tabs-rail">
                <div
                  ref={desktopTabListRef}
                  className="agent-tabs-list"
                  role="tablist"
                  aria-label="Desktop apps"
                >
                  <button
                    ref={(el) => {
                      desktopTabRefs.current.antigravity_app = el;
                    }}
                    type="button"
                    role="tab"
                    id="desktop-app-tab-antigravity"
                    aria-selected={selectedDesktopApp === "antigravity_app"}
                    aria-controls="desktop-app-panel-antigravity"
                    className={`agent-tab-btn ${selectedDesktopApp === "antigravity_app" ? "is-active" : ""} ${!agyHooks.novaInstalled ? "is-muted" : ""}`}
                    onClick={() => setSelectedDesktopApp("antigravity_app")}
                  >
                    <AgentBrandIcon
                      descriptor={{ id: "agy", iconPath: "/agent-agy.svg" }}
                    />
                    <span>Antigravity App</span>
                    <span
                      className={`agent-tab-status-dot ${agyHooks.novaInstalled ? "is-ok" : "is-warn"}`}
                      title={agyHooks.novaInstalled ? "Hooks Active" : "Not Installed"}
                      aria-hidden="true"
                    />
                  </button>
                  {desktopIndicator.width > 0 && (
                    <span
                      className="agent-tabs-indicator"
                      style={{
                        width: `${desktopIndicator.width}px`,
                        transform: `translateX(${desktopIndicator.left}px)`,
                      }}
                      aria-hidden="true"
                    />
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

              {selectedDesktopApp === "antigravity_app" && (
                <div
                  id="desktop-app-panel-antigravity"
                  role="tabpanel"
                  aria-labelledby="desktop-app-tab-antigravity"
                  className="desktop-app-panel agent-panel-enter"
                >
                  <section className="hub-card settings-group-card agent-settings-card">
                    <div className="agent-card-header">
                      <div className="agent-settings-title-wrap">
                        <div className="agent-settings-title-row">
                          <AgentBrandIcon
                            descriptor={{ id: "agy", iconPath: "/agent-agy.svg" }}
                          />
                          <strong>Antigravity App</strong>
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
                        <div className="agent-settings-meta-row">
                          <span
                            className="agent-settings-cli-path"
                            title={`Hooks file: ${agyHooks.hooksJsonPath}`}
                            aria-label={`Hooks file: ${agyHooks.hooksJsonPath}`}
                          >
                            <Terminal size={12} />
                            <code>
                              {agyHooks.hooksJsonPath.split(/[\\/]/).pop() || "hooks.json"}
                            </code>
                          </span>
                          <span className="agent-settings-caps-text">
                            · Live Hooks · Approvals
                          </span>
                        </div>
                      </div>

                      <div className="nova-btn-group">
                        <button
                          type="button"
                          className="nova-btn nova-btn-primary nova-btn-xs"
                          title="Updates hooks.json and saves a dated backup."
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

                    <div className="settings-rows agent-settings-rows">
                      <SettingRow title="Show activity in Island">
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

                      <SettingRow
                        title="Completion chime"
                        description={
                          !settings.soundEnabled
                            ? "Enable NOVA sounds in General first."
                            : undefined
                        }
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

                      <SettingRow title="Show approvals in NOVA">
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

                      <SettingRow title="Auto-approve safe read-only commands">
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

                    <div className="settings-disclosure desktop-app-disclosure">
                      <button
                        type="button"
                        className="settings-disclosure-trigger"
                        aria-expanded={diffPreviewOpen}
                        onClick={() => setDiffPreviewOpen((v) => !v)}
                      >
                        <ChevronRight
                          size={13}
                          className={`settings-disclosure-chev ${diffPreviewOpen ? "is-open" : ""}`}
                        />
                        <span>
                          Preview unified diff for <code>hooks.json</code>
                        </span>
                      </button>
                      {diffPreviewOpen && (
                        <pre className="nova-diff-pre" style={{ marginTop: 10 }}>
                          {agyHooks.diffPreview}
                        </pre>
                      )}
                    </div>
                  </section>

                  <section className="hub-card settings-group-card">
                <div className="settings-group-label">
                  Custom Rules ({snapshot.approvalRules.length})
                </div>

                <div className="hooks-rule-form">
                  <NovaSelect
                    ariaLabel="Rule action"
                    value={ruleAction}
                    options={[
                      { value: "allow", label: "Allow" },
                      { value: "deny", label: "Block" },
                    ]}
                    onChange={(next) => setRuleAction(next as "allow" | "deny")}
                  />
                  <NovaSelect
                    ariaLabel="Tool matcher"
                    value={ruleTool}
                    options={[
                      { value: "run_command", label: "run_command" },
                      { value: "edit_file", label: "edit_file" },
                      { value: "*", label: "Any tool (*)" },
                    ]}
                    onChange={setRuleTool}
                  />
                  <NovaSelect
                    ariaLabel="Rule scope"
                    value={ruleScope}
                    options={[
                      { value: "global", label: "Global" },
                      { value: "workspace", label: "Workspace" },
                    ]}
                    onChange={(next) => setRuleScope(next as "global" | "workspace")}
                  />
                  <input
                    className="nova-input"
                    placeholder="Command prefix or pattern"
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
                    <Plus size={13} /> Add rule
                  </button>
                </div>

                {snapshot.approvalRules.length === 0 ? (
                  <div
                    className="settings-empty-note"
                    title="Deny rules always take priority, including in Turbo mode."
                  >
                    No custom rules yet.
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
            </div>
          )}

          {/* 4. AGY CLI WORKSPACE ADMIN (ACCOUNT, RULES, PLUGINS, MCP, UPDATE) */}
          {section === "agy_workspace" && <AgyWorkspaceAdminSection snapshot={snapshot} />}
        </main>
      </div>
    </div>
  );
};
