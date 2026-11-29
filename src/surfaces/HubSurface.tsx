import React, { useMemo, useState } from "react";
import { Check, Cpu, Languages, Plus, Search, Shield, Timer, Trash2 } from "lucide-react";
import { NovaSnapshot } from "../types";
import { Lang, t } from "../i18n";
import { novaApi } from "../lib/novaClient";
import { Nova } from "../components/Nova";
import { AgentsSettingsSection } from "../components/AgentsSettingsSection";

interface HubSurfaceProps {
  snapshot: NovaSnapshot;
}

type SettingsSection = "general" | "agents" | "hooks";

export const HubSurface: React.FC<HubSurfaceProps> = ({ snapshot }) => {
  const { settings, agyHooks } = snapshot;
  const lang: Lang = settings.language;

  const [section, setSection] = useState<SettingsSection>("general");
  const [sidebarSearch, setSidebarSearch] = useState("");
  const [hookNotice, setHookNotice] = useState<string | null>(null);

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
      label: lang === "th" ? "ทั่วไป" : "General",
      keywords: "general island collapse delay hover sound audio fullscreen language",
      icon: <Timer size={16} />,
    },
    {
      id: "agents",
      label: t(lang, "agentsSettings"),
      keywords: "agents cli agy codex default model effort permission usage",
      icon: <Cpu size={16} />,
    },
    {
      id: "hooks",
      label: t(lang, "hooksAndRules"),
      keywords: "antigravity hooks.json backup rules auto-approve risk",
      icon: <Shield size={16} />,
    },
  ];

  const filteredNav = useMemo(() => {
    const q = sidebarSearch.trim().toLowerCase();
    if (!q) return navItems;
    return navItems.filter(
      (n) => n.label.toLowerCase().includes(q) || n.keywords.includes(q)
    );
  }, [sidebarSearch, lang]);

  return (
    <div className="nova-hub-shell theme-obsidian aura-violet">
      <div className="nova-hub-frame">
        {/* LEFT SETTINGS SIDEBAR */}
        <aside className="nova-hub-sidebar">
          <div className="hub-brand-row">
            <Nova state="idle" size={38} soundEnabled={settings.soundEnabled} />
            <div>
              <div className="nova-logo-text">NOVA</div>
              <div className="muted-note">
                {lang === "th" ? "ตั้งค่า" : "Settings"} · v{snapshot.version}
              </div>
            </div>
          </div>

          <div className="hub-search-box">
            <Search size={14} />
            <input
              placeholder={lang === "th" ? "ค้นหาการตั้งค่า..." : "Search settings..."}
              value={sidebarSearch}
              onChange={(e) => setSidebarSearch(e.target.value)}
            />
          </div>

          <nav className="hub-nav-list">
            {filteredNav.map((item) => (
              <button
                key={item.id}
                className={`hub-nav-btn ${section === item.id ? "active" : ""}`}
                onClick={() => setSection(item.id)}
              >
                {item.icon}
                <span>{item.label}</span>
              </button>
            ))}
          </nav>

          <div className="hub-sidebar-footer">
            <button
              className="nova-btn nova-btn-ghost nova-btn-xs"
              onClick={() =>
                novaApi.saveSettings({
                  ...settings,
                  language: settings.language === "en" ? "th" : "en",
                })
              }
            >
              <Languages size={13} />
              <span>
                {settings.language === "en" ? "Switch to ภาษาไทย" : "Switch to English"}
              </span>
            </button>
          </div>
        </aside>

        {/* MAIN SETTINGS CONTENT */}
        <main className="nova-hub-main">
          {/* 1. GENERAL */}
          {section === "general" && (
            <div className="hub-section">
              <h2>{lang === "th" ? "ทั่วไป" : "General"}</h2>
              <p className="muted-note">
                {lang === "th"
                  ? "ปรับพฤติกรรมพื้นฐานของ NOVA Island เสียงแจ้งเตือน และการซ่อนระหว่างเต็มหน้าจอ"
                  : "Adjust core NOVA Island behavior, sound cues, and fullscreen rules."}
              </p>

              <div className="hub-card general-setting-card">
                <div className="general-setting-copy">
                  <strong>
                    {lang === "th" ? "เวลาหน่วงก่อนย่อ Island" : "Island collapse delay"}
                  </strong>
                  <p className="muted-note">
                    {lang === "th"
                      ? "รอก่อนย่อหลังจากเมาส์ออกจาก Island หากเลื่อนเมาส์กลับมาก่อนหมดเวลา Island จะยังเปิดอยู่"
                      : "Wait after the pointer leaves. Move it back before the delay ends to keep the Island expanded."}
                  </p>
                </div>
                <select
                  className="nova-select"
                  value={Math.round((settings.islandCollapseDelayMs ?? 0) / 1000)}
                  onChange={(e) =>
                    novaApi.saveSettings({
                      ...settings,
                      islandCollapseDelayMs: Number(e.target.value) * 1000,
                    })
                  }
                  aria-label={
                    lang === "th" ? "เวลาหน่วงก่อนย่อ Island" : "Island collapse delay"
                  }
                >
                  <option value={0}>
                    {lang === "th" ? "ทันที (0 วินาที)" : "Immediately (0 seconds)"}
                  </option>
                  <option value={1}>1 second</option>
                  <option value={2}>2 seconds</option>
                  <option value={3}>3 seconds</option>
                  <option value={5}>5 seconds</option>
                  <option value={10}>10 seconds</option>
                  <option value={30}>30 seconds</option>
                </select>
              </div>

              <div className="hub-card">
                <h3>{lang === "th" ? "เสียง & พฤติกรรมระบบ" : "Behavior & Audio"}</h3>
                <div className="hub-toggle-grid" style={{ marginTop: 10 }}>
                  <label className="nova-checkbox-label">
                    <input
                      type="checkbox"
                      checked={settings.soundEnabled}
                      onChange={(e) =>
                        novaApi.saveSettings({
                          ...settings,
                          soundEnabled: e.target.checked,
                        })
                      }
                    />
                    <span>
                      {lang === "th"
                        ? "เปิดเสียงแจ้งเตือนของ NOVA"
                        : "Enable NOVA audio feedback & completion cues"}
                    </span>
                  </label>

                  <label className="nova-checkbox-label">
                    <input
                      type="checkbox"
                      checked={settings.suppressFullscreen}
                      onChange={(e) =>
                        novaApi.saveSettings({
                          ...settings,
                          suppressFullscreen: e.target.checked,
                        })
                      }
                    />
                    <span>
                      {lang === "th"
                        ? "ซ่อนการขยายอัตโนมัติระหว่างดูวิดีโอหรือเล่นเกมเต็มหน้าจอ"
                        : "Suppress hover & auto-expand popups during fullscreen videos or games"}
                    </span>
                  </label>
                </div>
              </div>
            </div>
          )}

          {/* 2. CODING AGENTS REGISTRY & DEFAULTS */}
          {section === "agents" && <AgentsSettingsSection snapshot={snapshot} lang={lang} />}

          {/* 3. ANTIGRAVITY HOOKS & SMART APPROVAL RULES */}
          {section === "hooks" && (
            <div className="hub-section">
              <h2>{t(lang, "hooksAndRules")}</h2>
              <p className="muted-note">
                NOVA safely merges a <code>"nova"</code> hook group into{" "}
                <code>{agyHooks.hooksJsonPath}</code> with a dated backup—never clobbering
                existing hooks.
              </p>

              <div className="hub-card">
                <div className="nova-row-between">
                  <div>
                    <strong>Antigravity Hook Status: </strong>
                    <span className={agyHooks.novaInstalled ? "badge-ok" : "badge-warn"}>
                      {agyHooks.novaInstalled ? "Installed & Active" : "Not Installed Yet"}
                    </span>
                    {agyHooks.coucouDetected && (
                      <span className="workspace-chip" style={{ marginLeft: 8 }}>
                        Coucou Hook Detected ({agyHooks.coucouEnabled ? "Enabled" : "Paused"})
                      </span>
                    )}
                  </div>
                  <div className="nova-btn-group">
                    <button
                      className="nova-btn nova-btn-primary"
                      onClick={async () => {
                        const r = await novaApi.applyAntigravityHooks("install");
                        setHookNotice(
                          r.ok
                            ? `Installed NOVA hooks! Backup saved at ${r.backupPath ?? "config dir"}`
                            : r.error || "Failed"
                        );
                      }}
                    >
                      <Check size={14} />
                      <span>
                        {agyHooks.novaInstalled ? "Refresh NOVA Hooks" : "Install NOVA Hooks"}
                      </span>
                    </button>

                    {agyHooks.novaInstalled && (
                      <button
                        className="nova-btn nova-btn-deny"
                        onClick={async () => {
                          const r = await novaApi.applyAntigravityHooks("uninstall");
                          setHookNotice(
                            r.ok ? "Removed NOVA hooks cleanly." : r.error || "Failed"
                          );
                        }}
                      >
                        Uninstall NOVA Hooks
                      </button>
                    )}

                    {agyHooks.coucouDetected && (
                      <button
                        className="nova-btn nova-btn-ghost"
                        onClick={() =>
                          novaApi.applyAntigravityHooks(
                            agyHooks.coucouEnabled ? "disable_coucou" : "enable_coucou"
                          )
                        }
                      >
                        {agyHooks.coucouEnabled
                          ? "Pause Old Coucou Hook"
                          : "Re-enable Coucou Hook"}
                      </button>
                    )}
                  </div>
                </div>

                {hookNotice && <div className="nova-status-hint">{hookNotice}</div>}

                <div className="hub-toggle-grid" style={{ marginTop: 12 }}>
                  <label className="nova-checkbox-label">
                    <input
                      type="checkbox"
                      checked={settings.agyApproveInIsland}
                      onChange={(e) =>
                        novaApi.saveSettings({
                          ...settings,
                          agyApproveInIsland: e.target.checked,
                        })
                      }
                    />
                    <span>
                      Approve Antigravity shell commands & high-risk edits inside NOVA Island
                    </span>
                  </label>

                  <label className="nova-checkbox-label">
                    <input
                      type="checkbox"
                      checked={settings.autoApproveSafeReads}
                      onChange={(e) =>
                        novaApi.saveSettings({
                          ...settings,
                          autoApproveSafeReads: e.target.checked,
                        })
                      }
                    />
                    <span>
                      Auto-approve verified read-only & local test commands (`git status`,
                      `npm test`, `cargo check`)
                    </span>
                  </label>
                </div>

                <details style={{ marginTop: 12 }}>
                  <summary className="clickable muted-note">
                    Preview exact unified diff for <code>hooks.json</code>
                  </summary>
                  <pre className="nova-diff-pre" style={{ marginTop: 8 }}>
                    {agyHooks.diffPreview}
                  </pre>
                </details>
              </div>

              <div className="hub-card">
                <h3>Custom Scoped Approval Rules ({snapshot.approvalRules.length})</h3>
                <div className="nova-row-gap" style={{ marginBottom: 12 }}>
                  <select
                    className="nova-select"
                    value={ruleAction}
                    onChange={(e) => setRuleAction(e.target.value as "allow" | "deny")}
                  >
                    <option value="allow">Allow</option>
                    <option value="deny">Block / Deny</option>
                  </select>
                  <select
                    className="nova-select"
                    value={ruleTool}
                    onChange={(e) => setRuleTool(e.target.value)}
                  >
                    <option value="run_command">run_command</option>
                    <option value="edit_file">edit_file</option>
                    <option value="*">Any Tool (*)</option>
                  </select>
                  <select
                    className="nova-select"
                    value={ruleScope}
                    onChange={(e) => setRuleScope(e.target.value as "global" | "workspace")}
                  >
                    <option value="global">Global</option>
                    <option value="workspace">Current Workspace</option>
                  </select>
                  <input
                    className="nova-input"
                    placeholder="Command prefix or pattern (e.g. npm run build)..."
                    value={rulePattern}
                    onChange={(e) => setRulePattern(e.target.value)}
                  />
                  <button
                    className="nova-btn nova-btn-rule"
                    onClick={() => {
                      if (!rulePattern.trim()) return;
                      novaApi.addRule({
                        action: ruleAction,
                        scope: ruleScope,
                        toolMatcher: ruleTool,
                        pattern: rulePattern.trim(),
                        label: `${ruleAction.toUpperCase()} "${rulePattern.trim()}"`,
                      });
                      setRulePattern("");
                    }}
                  >
                    <Plus size={14} /> Add Rule
                  </button>
                </div>

                {snapshot.approvalRules.map((r) => (
                  <div key={r.id} className="port-row">
                    <div>
                      <span className={r.action === "allow" ? "badge-ok" : "badge-warn"}>
                        {r.action.toUpperCase()}
                      </span>{" "}
                      <code>{r.pattern}</code>{" "}
                      <span className="muted-note">
                        ({r.toolMatcher} · {r.scope})
                      </span>
                    </div>
                    <button
                      className="nova-btn nova-btn-ghost nova-btn-xs"
                      onClick={() => novaApi.deleteRule(r.id)}
                    >
                      <Trash2 size={12} />
                    </button>
                  </div>
                ))}
              </div>
            </div>
          )}
        </main>
      </div>
    </div>
  );
};
