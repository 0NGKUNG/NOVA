import React, { useCallback, useEffect, useMemo, useRef, useState } from "react";
import {
  Check,
  ChevronRight,
  Plus,
  Search,
  SlidersHorizontal,
  Timer,
  Trash2,
  X,
} from "lucide-react";
import {
  AgyDesktopAppPolicies,
  CalendarWeekStart,
  NovaSnapshot,
  TimeFormat,
} from "../types";
import { novaApi } from "../lib/novaClient";
import { normalizeCalendarDotTags, normalizeCalendarTags } from "../lib/calendarStore";
import { useRailIndicator } from "../lib/useRailIndicator";
import { Nova } from "../components/Nova";
import { NovaSelect, NovaSwitch, SettingRow, StatusBanner } from "../components/NovaSwitch";
import { SlidingRailPill } from "../components/SlidingRailPill";
import { TabStage } from "../components/TabStage";
import { AgentsFocusTarget, AgentsSettingsSection } from "../components/AgentsSettingsSection";
import type { AgyDesktopAppHooksExtras } from "../components/AgyWorkspaceAdminSection";
import { ChatSettingsSection } from "../components/ChatSettingsSection";
import {
  AgentModuleIcon,
  CalendarModuleIcon,
  ChatModuleIcon,
} from "../components/NovaIcons";

interface HubSurfaceProps {
  snapshot: NovaSnapshot;
}

type SettingsSection = "general" | "agents" | "chat" | "calendar" | "focus";

function formatAppPresetLabel(preset?: string): string {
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

export const HubSurface: React.FC<HubSurfaceProps> = ({ snapshot }) => {
  const { settings, agyHooks } = snapshot;

  const [section, setSection] = useState<SettingsSection>("general");
  const [focusAgent, setFocusAgent] = useState<AgentsFocusTarget | null>(null);
  const [sidebarSearch, setSidebarSearch] = useState("");
  const hubNavRef = useRef<HTMLElement | null>(null);
  const switchSection = useCallback(
    (next: SettingsSection) => {
      if (next !== section) {
        setSection(next);
      }
    },
    [section]
  );
  const [hookBanner, setHookBanner] = useState<{
    tone: "info" | "success" | "error";
    text: string;
  } | null>(null);

  const consumeTargetSection = useCallback(() => {
    try {
      const raw = localStorage.getItem("nova_hub_target_section");
      if (!raw) return;
      const parsed = JSON.parse(raw) as {
        section?: SettingsSection | "agy_workspace" | "hooks";
        ts?: number;
      };
      if (
        parsed.section &&
        ["general", "agents", "chat", "calendar", "focus", "agy_workspace", "hooks"].includes(
          parsed.section
        ) &&
        (!parsed.ts || Date.now() - parsed.ts < 15_000)
      ) {
        if (parsed.section === "agy_workspace") {
          setSection("agents");
          setFocusAgent({ id: "agy", subTab: "quota", token: Date.now() });
        } else if (parsed.section === "hooks") {
          setSection("agents");
          setFocusAgent({ id: "agy", subTab: "app_hooks", token: Date.now() });
        } else {
          setSection(parsed.section);
        }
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

  // Antigravity Desktop App rule creator state
  const [rulePattern, setRulePattern] = useState("");
  const [ruleTool, setRuleTool] = useState("run_command");
  const [ruleAction, setRuleAction] = useState<"allow" | "deny">("allow");
  const [ruleScope, setRuleScope] = useState<"global" | "workspace">("global");
  const [diffPreviewOpen, setDiffPreviewOpen] = useState(false);

  // Calendar tag editor state
  const [newCalendarTag, setNewCalendarTag] = useState("");
  const calendarTags = useMemo(
    () => normalizeCalendarTags(settings.calendarTags),
    [settings.calendarTags]
  );
  const calendarDotTags = useMemo(
    () => normalizeCalendarDotTags(settings.calendarDotTags, calendarTags),
    [settings.calendarDotTags, calendarTags]
  );

  const handleToggleCalendarDotTag = (tag: string) => {
    const lower = tag.toLowerCase();
    const exists = calendarDotTags.some((t) => t.toLowerCase() === lower);
    const nextDotTags = exists
      ? calendarDotTags.filter((t) => t.toLowerCase() !== lower)
      : [...calendarDotTags, tag];
    void novaApi.saveSettings({
      ...settings,
      calendarDotTags: nextDotTags,
    });
  };

  const handleAddCalendarTag = () => {
    const clean = newCalendarTag.trim().slice(0, 28);
    if (!clean) return;
    if (calendarTags.some((t) => t.toLowerCase() === clean.toLowerCase())) {
      setNewCalendarTag("");
      return;
    }
    void novaApi.saveSettings({
      ...settings,
      calendarTags: [...calendarTags, clean],
    });
    setNewCalendarTag("");
  };

  const handleRemoveCalendarTag = (tagToRemove: string) => {
    if (calendarTags.length <= 1) return;
    void novaApi.saveSettings({
      ...settings,
      calendarTags: calendarTags.filter((t) => t !== tagToRemove),
      calendarDotTags: calendarDotTags.filter(
        (t) => t.toLowerCase() !== tagToRemove.toLowerCase()
      ),
    });
  };

  const navItems: Array<{
    id: SettingsSection;
    label: string;
    keywords: string;
    icon: React.ReactNode;
  }> = [
    {
      id: "general",
      label: "General",
      keywords:
        "general island collapse delay hover sound audio fullscreen time format 24h 12h clock am pm screen share privacy capture obs zoom hide keep awake sleep caffeine shelf clipboard",
      icon: <SlidersHorizontal size={15} />,
    },
    {
      id: "agents",
      label: "Agents",
        keywords:
        "agents cli agy codex antigravity app desktop hooks.json backup rules auto-approve risk turbo preset activity pill chime default model effort permission usage sandbox account plugins skills mcp servers settings.json tier version update login custom agents trusted workspaces conversations compact clean remote control rules AGENTS.md GEMINI.md",
      icon: <AgentModuleIcon active={section === "agents"} size={15} />,
    },
    {
      id: "chat",
      label: "Chat",
      keywords:
        "chat ai everyday gemini openai claude anthropic groq openrouter ollama lm studio local api key persona system prompt temporary ephemeral model temperature history",
      icon: <ChatModuleIcon active={section === "chat"} size={15} />,
    },
    {
      id: "calendar",
      label: "Calendar",
      keywords:
        "calendar week start monday sunday tags repeat dots reminders notifications upcoming events",
      icon: <CalendarModuleIcon active={section === "calendar"} size={15} />,
    },
    {
      id: "focus",
      label: "Focus",
      keywords:
        "focus pomodoro novadoro timer break work block duration minutes",
      icon: <Timer size={15} />,
    },
  ];

  const filteredNav = useMemo(() => {
    const q = sidebarSearch.trim().toLowerCase();
    if (!q) return navItems;
    return navItems.filter(
      (n) => n.label.toLowerCase().includes(q) || n.keywords.includes(q)
    );
  }, [sidebarSearch, section]);
  const hubNavIndicator = useRailIndicator(
    hubNavRef,
    section,
    `${filteredNav.length}:${sidebarSearch}`
  );

  const presetLabel = agyHooks.detectedAppPreset
    ? formatAppPresetLabel(agyHooks.detectedAppPreset)
    : null;
  const hooksFileName = agyHooks.hooksJsonPath.split(/[\\/]/).pop() || "hooks.json";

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

  const renderAppHooksPanel = (
    desktopPolicies?: AgyDesktopAppPolicies,
    extras?: AgyDesktopAppHooksExtras
  ) => {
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
          <p
            className="agent-rail-panel-desc"
            title={`Hooks file: ${agyHooks.hooksJsonPath}`}
          >
            {[
              presetLabel || "Antigravity Desktop App",
              hooksFileName,
            ]
              .filter(Boolean)
              .join(" · ")}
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
              : "Play a chime when Antigravity App finishes a turn."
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

        <SettingRow
          title="Show approvals in NOVA"
          description="Show App command and edit approvals in NOVA."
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
          title="Auto-approve safe read-only commands"
          description="Allow verified read-only commands without prompting."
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
                    value={desktopPolicies.autoExecutionPolicy || "CASCADE_COMMANDS_AUTO_EXECUTION_AUTO"}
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
                    value={desktopPolicies.nonWorkspaceFileAccessPolicy || "AGENT_SETTING_POLICY_ASK"}
                    options={[
                      { value: "AGENT_SETTING_POLICY_ALLOW", label: "Allow" },
                      { value: "AGENT_SETTING_POLICY_ASK", label: "Ask" },
                      { value: "AGENT_SETTING_POLICY_DENY", label: "Deny" },
                    ]}
                    onChange={(val) =>
                      void extras!.onUpdateDesktopPolicies!({
                        nonWorkspaceFileAccessPolicy: val,
                      })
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
                    value={desktopPolicies.browserJsExecutionPolicy || "BROWSER_JS_EXECUTION_POLICY_DISABLED"}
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

  const renderAppRulesPanel = () => (
    <section className="agent-rail-panel agent-panel-enter" role="tabpanel">
      <div className="agent-rail-panel-head">
        <div>
          <h3>Approval Rules</h3>
          <p className="agent-rail-panel-desc">
            Allow or block Desktop App tools. Deny always wins.
          </p>
        </div>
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
          No custom approval rules yet.
        </div>
      ) : (
        <div className="settings-list">
          {snapshot.approvalRules.map((r) => (
            <div key={r.id} className="settings-list-row">
              <div className="settings-list-main">
                <span className={r.action === "allow" ? "badge-ok" : "badge-deny"}>
                  {r.action.toUpperCase()}
                </span>
                <code className="settings-inline-code">{r.pattern}</code>
                <span className="muted-note" style={{ fontSize: 12 }}>
                  {r.toolMatcher} · {r.scope}
                </span>
              </div>
              <button
                type="button"
                className="nova-btn nova-btn-ghost nova-btn-xs"
                title="Delete rule"
                aria-label={`Delete rule ${r.pattern}`}
                onClick={() => void novaApi.deleteRule(r.id)}
              >
                <Trash2 size={12} />
              </button>
            </div>
          ))}
        </div>
      )}
    </section>
  );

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

          <nav
            ref={hubNavRef}
            className="hub-nav-list has-sliding-pill"
            role="tablist"
            aria-orientation="vertical"
            aria-label="Settings sections"
          >
            <SlidingRailPill indicator={hubNavIndicator} />
            {filteredNav.map((item) => (
              <button
                key={item.id}
                type="button"
                role="tab"
                aria-selected={section === item.id}
                className={`hub-nav-btn ${section === item.id ? "active" : ""}`}
                onClick={() => switchSection(item.id)}
              >
                {item.icon}
                <span>{item.label}</span>
              </button>
            ))}
          </nav>

          <div className="hub-sidebar-footer">
            <span className="hub-core-status">
              <span className="agent-tab-status-dot is-ok" aria-hidden="true" />
              <span>Core online</span>
            </span>
            <span className="hub-core-version">v{snapshot.version}</span>
          </div>
        </aside>

        {/* MAIN SETTINGS CONTENT */}
        <main className={`nova-hub-main ${section === "agents" ? "is-agents-view" : ""}`}>
          <TabStage stageKey={section} className="hub-section-stage">
          {/* 1. GENERAL */}
          {section === "general" && (
            <div className="hub-section">
              <header className="hub-page-header">
                <h2>General</h2>
              </header>

              <section className="hub-card settings-group-card general-v5-card">
                <div className="general-v5-card-head">
                  <h3>Dynamic Island</h3>
                </div>
                <div className="settings-rows agent-rail-settings-rows">
                  <SettingRow
                    title="Collapse delay"
                    description="Delay before folding after pointer leaves."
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
                    title="Time format"
                    description="Clock format for the pill and Calendar."
                  >
                    <NovaSelect
                      className="settings-compact-select"
                      ariaLabel="Time display format"
                      value={settings.timeFormat === "12h" ? "12h" : "24h"}
                      options={[
                        { value: "24h", label: "24-hour (14:30)" },
                        { value: "12h", label: "12-hour (2:30 PM)" },
                      ]}
                      onChange={(next) =>
                        void novaApi.saveSettings({
                          ...settings,
                          timeFormat: next as TimeFormat,
                        })
                      }
                    />
                  </SettingRow>

                  <SettingRow
                    title="Pause on fullscreen"
                    description="Hide NOVA during fullscreen video or games."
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
                    title="Hide in screen shares"
                    description="Exclude NOVA from Zoom, Discord, OBS, and screen captures."
                  >
                    <NovaSwitch
                      ariaLabel="Hide in screen shares"
                      checked={Boolean(settings.hideInScreenShares)}
                      onChange={(checked) =>
                        void novaApi.saveSettings({
                          ...settings,
                          hideInScreenShares: checked,
                        })
                      }
                    />
                  </SettingRow>

                  <SettingRow
                    title="Keep awake during runs"
                    description="Prevent Windows sleep while an Agent or Dev script is running."
                  >
                    <NovaSwitch
                      ariaLabel="Keep awake during runs"
                      checked={Boolean(settings.autoKeepAwake)}
                      onChange={(checked) =>
                        void novaApi.saveSettings({
                          ...settings,
                          autoKeepAwake: checked,
                        })
                      }
                    />
                  </SettingRow>

                  <SettingRow
                    title="Clipboard history (Shelf)"
                    description="Automatically capture copied text and images into Shelf."
                  >
                    <NovaSwitch
                      ariaLabel="Clipboard history in Shelf"
                      checked={settings.shelfClipboardMonitor !== false}
                      onChange={(checked) =>
                        void novaApi.saveSettings({
                          ...settings,
                          shelfClipboardMonitor: checked,
                        })
                      }
                    />
                  </SettingRow>
                </div>
              </section>

              <section className="hub-card settings-group-card general-v5-card">
                <div className="general-v5-card-head">
                  <h3>Audio &amp; Chimes</h3>
                </div>
                <div className="settings-rows agent-rail-settings-rows">
                  <SettingRow
                    title="NOVA sounds"
                    description="Subtle chimes for hovers, alerts, and completions."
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

          {/* 2. CALENDAR */}
          {section === "calendar" && (
            <div className="hub-section">
              <header className="hub-page-header">
                <h2>Calendar</h2>
              </header>

              <section className="hub-card settings-group-card general-v5-card">
                <div className="general-v5-card-head">
                  <h3>Schedule &amp; Reminders</h3>
                </div>
                <div className="settings-rows agent-rail-settings-rows">
                  <SettingRow
                    title="Week starts on"
                    description="First day of the week in the Calendar grid."
                  >
                    <NovaSelect
                      className="settings-compact-select"
                      ariaLabel="Calendar week start day"
                      value={settings.calendarWeekStart === "sunday" ? "sunday" : "monday"}
                      options={[
                        { value: "monday", label: "Monday" },
                        { value: "sunday", label: "Sunday" },
                      ]}
                      onChange={(next) =>
                        void novaApi.saveSettings({
                          ...settings,
                          calendarWeekStart: next as CalendarWeekStart,
                        })
                      }
                    />
                  </SettingRow>

                  <SettingRow
                    title="Event reminders"
                    description="Show upcoming events in the pill and inbox."
                  >
                    <NovaSelect
                      className="settings-compact-select"
                      ariaLabel="Calendar event reminders"
                      value={String(settings.calendarReminderMinutes ?? 15)}
                      options={[
                        { value: "0", label: "Off" },
                        { value: "5", label: "5 minutes before" },
                        { value: "10", label: "10 minutes before" },
                        { value: "15", label: "15 minutes before" },
                        { value: "30", label: "30 minutes before" },
                      ]}
                      onChange={(next) =>
                        void novaApi.saveSettings({
                          ...settings,
                          calendarReminderMinutes: Number(next),
                        })
                      }
                    />
                  </SettingRow>
                </div>
              </section>

              <section className="hub-card settings-group-card general-v5-card">
                <div className="general-v5-card-head general-v5-card-head-row">
                  <div>
                    <h3>Repeat Tags</h3>
                    <p className="agent-rail-panel-desc">
                      Click a tag to show or hide its dots on Month view.
                    </p>
                  </div>
                  <div className="nova-cal-settings-tag-add">
                    <input
                      type="text"
                      className="nova-input"
                      placeholder="Tag name"
                      value={newCalendarTag}
                      maxLength={28}
                      onChange={(e) => setNewCalendarTag(e.target.value)}
                      onKeyDown={(e) => {
                        if (e.key === "Enter") handleAddCalendarTag();
                      }}
                    />
                    <button
                      type="button"
                      className="nova-btn nova-btn-primary nova-btn-xs"
                      disabled={!newCalendarTag.trim()}
                      onClick={handleAddCalendarTag}
                    >
                      <Plus size={12} /> Add
                    </button>
                  </div>
                </div>
                <div className="nova-cal-settings-tags-body">
                  <div className="nova-cal-settings-tag-chips">
                    {calendarTags.map((tg) => {
                      const isCounted = calendarDotTags.some(
                        (t) => t.toLowerCase() === tg.toLowerCase()
                      );
                      return (
                        <span
                          key={tg}
                          className={`nova-cal-settings-tag-chip ${
                            isCounted ? "is-counted" : ""
                          }`}
                        >
                          <button
                            type="button"
                            role="switch"
                            aria-checked={isCounted}
                            className="nova-cal-settings-tag-toggle"
                            title={
                              isCounted
                                ? `${tg}: counted on Calendar view (click to hide dots)`
                                : `${tg}: hidden on Calendar view (click to count dots)`
                            }
                            onClick={() => handleToggleCalendarDotTag(tg)}
                          >
                            <span
                              className={`nova-cal-settings-tag-dot ${
                                isCounted ? "is-on" : ""
                              }`}
                              aria-hidden="true"
                            />
                            <span>{tg}</span>
                          </button>
                          {calendarTags.length > 1 && (
                            <button
                              type="button"
                              className="nova-cal-settings-tag-remove"
                              aria-label={`Remove tag ${tg}`}
                              onClick={() => handleRemoveCalendarTag(tg)}
                            >
                              <X size={11} />
                            </button>
                          )}
                        </span>
                      );
                    })}
                  </div>
                </div>
              </section>
            </div>
          )}

          {/* FOCUS / NOVADORO */}
          {section === "focus" && (
            <div className="hub-section">
              <header className="hub-page-header">
                <h2>Focus</h2>
              </header>

              <section className="hub-card settings-group-card general-v5-card">
                <div className="general-v5-card-head">
                  <h3>Novadoro Timer</h3>
                </div>
                <div className="settings-rows agent-rail-settings-rows">
                  <SettingRow
                    title="Focus block"
                    description="Duration of each deep work block."
                  >
                    <NovaSelect
                      className="settings-compact-select"
                      ariaLabel="Focus block duration"
                      value={String(settings.focusMinutes ?? 25)}
                      options={[15, 20, 25, 30, 45, 50, 60].map((m) => ({
                        value: String(m),
                        label: `${m} min`,
                      }))}
                      onChange={(val) =>
                        void novaApi.saveSettings({
                          ...settings,
                          focusMinutes: Number(val),
                        })
                      }
                    />
                  </SettingRow>

                  <SettingRow
                    title="Short break"
                    description="Rest interval between focus blocks."
                  >
                    <NovaSelect
                      className="settings-compact-select"
                      ariaLabel="Short break duration"
                      value={String(settings.focusShortBreakMinutes ?? 5)}
                      options={[3, 5, 10, 15].map((m) => ({
                        value: String(m),
                        label: `${m} min`,
                      }))}
                      onChange={(val) =>
                        void novaApi.saveSettings({
                          ...settings,
                          focusShortBreakMinutes: Number(val),
                        })
                      }
                    />
                  </SettingRow>

                  <SettingRow
                    title="Long break"
                    description="Extended break after four focus blocks."
                  >
                    <NovaSelect
                      className="settings-compact-select"
                      ariaLabel="Long break duration"
                      value={String(settings.focusLongBreakMinutes ?? 15)}
                      options={[10, 15, 20, 30].map((m) => ({
                        value: String(m),
                        label: `${m} min`,
                      }))}
                      onChange={(val) =>
                        void novaApi.saveSettings({
                          ...settings,
                          focusLongBreakMinutes: Number(val),
                        })
                      }
                    />
                  </SettingRow>
                </div>
              </section>
            </div>
          )}

          {/* CHAT */}
          {section === "chat" && <ChatSettingsSection snapshot={snapshot} />}

          {/* 2. AGENTS (UNIFIED BRAND TABS: ANTIGRAVITY [CLI + APP] & CODEX) */}
          {section === "agents" && (
            <AgentsSettingsSection
              snapshot={snapshot}
              focusAgent={focusAgent}
              antigravityDesktopApp={{
                hooksInstalled: agyHooks.novaInstalled,
                hooksFileName,
                hooksJsonPath: agyHooks.hooksJsonPath,
                approvalRulesCount: snapshot.approvalRules.length,
                renderAppHooksPanel,
                renderAppRulesPanel,
              }}
            />
          )}
          </TabStage>
        </main>
      </div>
    </div>
  );
};
