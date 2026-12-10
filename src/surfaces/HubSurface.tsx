import React, { useCallback, useEffect, useMemo, useState } from "react";
import { Search, SlidersHorizontal, Timer } from "lucide-react";
import { AgyDesktopAppPolicies, NovaSnapshot } from "../types";
import { pathBasename } from "../lib/pathUtils";
import { Nova } from "../components/Nova";
import { TabStage } from "../components/TabStage";
import { AgentsFocusTarget, AgentsSettingsSection } from "../components/AgentsSettingsSection";
import type { AgyDesktopAppHooksExtras } from "../components/AgyWorkspaceAdminSection";
import { ChatSettingsSection } from "../components/ChatSettingsSection";
import {
  AgentModuleIcon,
  CalendarModuleIcon,
  ChatModuleIcon,
} from "../components/NovaIcons";
import {
  AgyDesktopAppHooksPanel,
  formatAppPresetLabel,
} from "./hub/AgyDesktopAppHooksPanel";
import { AgyDesktopApprovalRulesPanel } from "./hub/AgyDesktopApprovalRulesPanel";
import { HubGeneralSection } from "./hub/HubGeneralSection";
import { HubCalendarSection } from "./hub/HubCalendarSection";
import { HubFocusSection } from "./hub/HubFocusSection";

interface HubSurfaceProps {
  snapshot: NovaSnapshot;
}

type SettingsSection = "general" | "agents" | "chat" | "calendar" | "focus";

export const HubSurface: React.FC<HubSurfaceProps> = ({ snapshot }) => {
  const { settings, agyHooks } = snapshot;

  const [section, setSection] = useState<SettingsSection>("general");
  const [focusAgent, setFocusAgent] = useState<AgentsFocusTarget | null>(null);
  const [sidebarSearch, setSidebarSearch] = useState("");
  const switchSection = useCallback(
    (next: SettingsSection) => {
      if (next !== section) {
        setSection(next);
      }
    },
    [section]
  );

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
        "general island collapse delay hover sound audio fullscreen time format 24h 12h clock am pm screen share privacy capture obs zoom hide keep awake sleep caffeine shelf clipboard auto clear selection",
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
      keywords: "focus pomodoro novadoro timer break work block duration minutes",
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

  const presetLabel = agyHooks.detectedAppPreset
    ? formatAppPresetLabel(agyHooks.detectedAppPreset)
    : null;
  const hooksFileName = pathBasename(agyHooks.hooksJsonPath, "hooks.json");

  const renderAppHooksPanel = (
    desktopPolicies?: AgyDesktopAppPolicies,
    extras?: AgyDesktopAppHooksExtras
  ) => (
    <AgyDesktopAppHooksPanel
      settings={settings}
      agyHooks={agyHooks}
      hooksFileName={hooksFileName}
      presetLabel={presetLabel}
      desktopPolicies={desktopPolicies}
      extras={extras}
    />
  );

  const renderAppRulesPanel = () => (
    <AgyDesktopApprovalRulesPanel approvalRules={snapshot.approvalRules} />
  );

  return (
    <div className="nova-hub-shell theme-obsidian">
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
            className="hub-nav-list has-sliding-pill"
            role="tablist"
            aria-orientation="vertical"
            aria-label="Settings sections"
          >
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
            {section === "general" && <HubGeneralSection settings={settings} />}
            {section === "calendar" && <HubCalendarSection settings={settings} />}
            {section === "focus" && <HubFocusSection settings={settings} />}
            {section === "chat" && <ChatSettingsSection snapshot={snapshot} />}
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
