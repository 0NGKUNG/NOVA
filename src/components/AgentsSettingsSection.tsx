import React, { useCallback, useEffect, useLayoutEffect, useMemo, useRef, useState } from "react";
import { Gauge, Shield, SlidersHorizontal } from "lucide-react";
import {
  AgentDefaultConfig,
  AgentDescriptor,
  AgentProvider,
  NovaSnapshot,
} from "../types";
import { novaApi } from "../lib/novaClient";
import {
  getAgentConfig,
  getAgentDescriptors,
  resolveDefaultAgentProvider,
} from "../agents/registry";
import { useAgentUsage } from "../agents/usageCache";
import { AgentBrandIcon } from "./NovaIcons";
import { TabStage } from "./TabStage";
import { CodexHooksSection } from "./CodexHooksSection";
import { CodexWorkspaceAdminSection } from "./CodexWorkspaceAdminSection";
import { ClaudeWorkspaceAdminSection } from "./ClaudeWorkspaceAdminSection";
import { getUsageTone } from "./AgentUsagePopover";
import {
  AgyDesktopAppRailIntegration,
  AgyEmbeddedSubTab,
  AgyWorkspaceAdminSection,
} from "./AgyWorkspaceAdminSection";
import { AgentAccountSection } from "./agentsSettings/AgentAccountSection";
import { AgentRailSummaryBox, computeLowestRemaining } from "./agentsSettings/AgentRailSummaryBox";
import { AgentDefaultsPanel } from "./agentsSettings/AgentDefaultsPanel";
import { AgentQuotaPanel } from "./agentsSettings/AgentQuotaPanel";
import { ClaudeAppHooksSection } from "./agentsSettings/ClaudeAppHooksSection";

export interface AgentsFocusTarget {
  id: AgentProvider;
  subTab?: AgyEmbeddedSubTab;
  token: number;
}

interface AgentsSettingsSectionProps {
  snapshot: NovaSnapshot;
  focusAgent?: AgentsFocusTarget | null;
  antigravityDesktopApp?: AgyDesktopAppRailIntegration;
}

function formatBrandTabLabel(agent: AgentDescriptor): string {
  if (agent.id === "agy") return "Antigravity";
  if (agent.id === "codex_cli") return "Codex";
  if (agent.id === "claude_cli") return "Claude";
  return agent.displayName;
}

const AgyAgentRailView: React.FC<{
  snapshot: NovaSnapshot;
  agent: AgentDescriptor;
  config: AgentDefaultConfig;
  isDefault: boolean;
  onSetDefault: () => void;
  onUpdateConfig: (patch: Partial<AgentDefaultConfig>) => void;
  desktopApp?: AgyDesktopAppRailIntegration;
  focusRequest: { tab: AgyEmbeddedSubTab; token: number } | null;
}> = ({
  snapshot,
  agent,
  config,
  isDefault,
  onSetDefault,
  onUpdateConfig,
  desktopApp,
  focusRequest,
}) => {
  const { usage, fetchedAt, loading, error, refresh } = useAgentUsage(agent.id, {
    autoFetch: agent.available,
  });

  const lowestRemaining = useMemo(() => computeLowestRemaining(usage), [usage]);
  const quotaBadge =
    lowestRemaining !== null ? (
      <span
        className={`agent-rail-quota-badge tone-${getUsageTone(lowestRemaining)}`}
        title={`Lowest remaining quota: ${lowestRemaining}% left`}
      >
        {lowestRemaining}%
      </span>
    ) : null;

  return (
    <AgyWorkspaceAdminSection
      snapshot={snapshot}
      desktopApp={desktopApp}
      focusRequest={focusRequest}
      quotaBadge={quotaBadge}
      renderRailHeader={(agyAdmin) => (
        <AgentRailSummaryBox
          agent={agent}
          isDefault={isDefault}
          onSetDefault={onSetDefault}
          desktopApp={desktopApp}
          agyAdmin={agyAdmin}
        />
      )}
      renderDefaultsTab={(cliExtras) => (
        <AgentDefaultsPanel
          agent={agent}
          config={config}
          onUpdateConfig={onUpdateConfig}
          includeShowInIsland={Boolean(desktopApp)}
          cliExtras={cliExtras}
        />
      )}
      renderQuotaTab={(agyAdmin) => (
        <AgentQuotaPanel
          agent={agent}
          usage={usage}
          fetchedAt={fetchedAt}
          loading={loading}
          error={error}
          onRefresh={() => void refresh(true)}
          agyAdmin={agyAdmin}
        />
      )}
    />
  );
};

const StandardAgentRailView: React.FC<{
  agent: AgentDescriptor;
  config: AgentDefaultConfig;
  isDefault: boolean;
  onSetDefault: () => void;
  onUpdateConfig: (patch: Partial<AgentDefaultConfig>) => void;
}> = ({ agent, config, isDefault, onSetDefault, onUpdateConfig }) => {
  const [section, setSection] = useState<"defaults" | "quota" | "hooks">("quota");
  const showUsageRefresh = agent.capabilities.usageTracking && agent.available;
  const showQuotaTab = showUsageRefresh || (agent.available && agent.id === "claude_cli");
  const { usage, fetchedAt, loading, error, refresh } = useAgentUsage(agent.id, {
    autoFetch: showUsageRefresh && agent.id !== "codex_cli",
  });
  const lowestRemaining = useMemo(() => computeLowestRemaining(usage), [usage]);

  const showHooksTab = ["codex_cli", "claude_cli"].includes(agent.id);
  const activeSection = (!showQuotaTab && section === "quota") || (!showHooksTab && section === "hooks") ? "defaults" : section;

  const switchSection = (next: "defaults" | "quota" | "hooks") => {
    if (next !== activeSection) {
      setSection(next);
    }
  };

  return (
    <div
      className="agent-rail-layout agent-panel-enter"
      role="tabpanel"
      id={`agent-panel-${agent.id}`}
      aria-labelledby={`agent-tab-${agent.id}`}
    >
      <aside className="agent-rail-sidebar">
        <AgentRailSummaryBox
          agent={agent}
          isDefault={isDefault}
          onSetDefault={onSetDefault}
        />

        <nav
          className="agent-rail-nav has-sliding-pill"
          role="tablist"
          aria-orientation="vertical"
          aria-label={`${agent.displayName} sections`}
        >
          <button
            type="button"
            role="tab"
            aria-selected={activeSection === "defaults"}
            className={`agent-rail-nav-btn ${activeSection === "defaults" ? "is-active" : ""}`}
            onClick={() => switchSection("defaults")}
          >
            <span className="agent-rail-nav-label">
              <SlidersHorizontal size={14} />
              <span>Defaults</span>
            </span>
          </button>

          {showQuotaTab && (
            <button
              type="button"
              role="tab"
              aria-selected={activeSection === "quota"}
              className={`agent-rail-nav-btn ${activeSection === "quota" ? "is-active" : ""}`}
              onClick={() => switchSection("quota")}
            >
              <span className="agent-rail-nav-label">
                <Gauge size={14} />
                <span>{agent.id === "codex_cli" ? "Account & Quota" : agent.id === "claude_cli" ? "Account & Sign-in" : "Quota"}</span>
              </span>
              {lowestRemaining !== null && (
                <span
                  className={`agent-rail-quota-badge tone-${getUsageTone(lowestRemaining)}`}
                  title={`Lowest remaining quota: ${lowestRemaining}% left`}
                >
                  {lowestRemaining}%
                </span>
              )}
            </button>
          )}
          {(["codex_cli","claude_cli"].includes(agent.id)) && (
            <button
              type="button"
              role="tab"
              aria-selected={activeSection === "hooks"}
              className={`agent-rail-nav-btn ${activeSection === "hooks" ? "is-active" : ""}`}
              onClick={() => switchSection("hooks")}
            >
              <span className="agent-rail-nav-label"><Shield size={14} /><span>App &amp; Hooks</span></span>
            </button>
          )}
        </nav>
      </aside>

      <div className="agent-rail-content">
        <TabStage stageKey={activeSection} className="agent-rail-stage">
          {activeSection === "defaults" ? (
            <AgentDefaultsPanel agent={agent} config={config} onUpdateConfig={onUpdateConfig} />
          ) : activeSection === "hooks" ? (
            agent.id === "claude_cli" ? <ClaudeAppHooksSection /> : <CodexHooksSection />
          ) : agent.id === "codex_cli" || agent.id === "claude_cli" ? (
            <section className="agent-rail-panel agent-panel-enter" role="tabpanel">
              <AgentAccountSection provider={agent.id} config={config} />
            </section>
          ) : (
            <AgentQuotaPanel
              agent={agent}
              usage={usage}
              fetchedAt={fetchedAt}
              loading={loading}
              error={error}
              onRefresh={() => void refresh(true)}
            />
          )}
        </TabStage>
      </div>
    </div>
  );
};

const CodexAgentRailView: React.FC<{
  snapshot: NovaSnapshot;
  agent: AgentDescriptor;
  config: AgentDefaultConfig;
  isDefault: boolean;
  onSetDefault: () => void;
  onUpdateConfig: (patch: Partial<AgentDefaultConfig>) => void;
}> = ({ snapshot, agent, config, isDefault, onSetDefault, onUpdateConfig }) => {
  const { usage } = useAgentUsage(agent.id, { autoFetch: agent.available });
  const lowestRemaining = useMemo(() => computeLowestRemaining(usage), [usage]);
  const quotaBadge =
    lowestRemaining !== null ? (
      <span
        className={`agent-rail-quota-badge tone-${getUsageTone(lowestRemaining)}`}
        title={`Lowest remaining quota: ${lowestRemaining}% left`}
      >
        {lowestRemaining}%
      </span>
    ) : null;

  return (
    <CodexWorkspaceAdminSection
      snapshot={snapshot}
      agent={agent}
      isDefault={isDefault}
      onSetDefault={onSetDefault}
      profileKey={`${config.activeAccountId ?? "default"}`}
      quotaBadge={quotaBadge}
      renderRailHeader={({ hooksInstalled, hooksPath, refreshing, onRefresh }) => (
        <AgentRailSummaryBox
          agent={agent}
          isDefault={isDefault}
          onSetDefault={onSetDefault}
          hooksStatus={{ installed: hooksInstalled, path: hooksPath }}
          refreshAction={{ refreshing, onRefresh }}
        />
      )}
      accountContent={<AgentAccountSection provider="codex_cli" config={config} />}
      defaultsContent={
        <AgentDefaultsPanel agent={agent} config={config} onUpdateConfig={onUpdateConfig} />
      }
      hooksContent={<CodexHooksSection />}
    />
  );
};

export const AgentsSettingsSection: React.FC<AgentsSettingsSectionProps> = ({
  snapshot,
  focusAgent,
  antigravityDesktopApp,
}) => {
  const { settings } = snapshot;
  const agents = getAgentDescriptors(snapshot);
  const effectiveDefaultId = resolveDefaultAgentProvider(snapshot);

  const [selectedAgentId, setSelectedAgentId] = useState<AgentProvider>(
    focusAgent?.id ?? effectiveDefaultId
  );
  const selectedAgentIdRef = useRef(selectedAgentId);
  selectedAgentIdRef.current = selectedAgentId;
  const lastHandledFocusTokenRef = useRef<number | null>(focusAgent?.token ?? null);

  const selectAgentTab = useCallback(
    (nextId: AgentProvider) => {
      if (nextId === selectedAgentId) return;
      setSelectedAgentId(nextId);
    },
    [selectedAgentId]
  );

  useEffect(() => {
    if (!focusAgent?.id || !focusAgent.token) return;
    if (lastHandledFocusTokenRef.current === focusAgent.token) return;
    lastHandledFocusTokenRef.current = focusAgent.token;
    const prev = selectedAgentIdRef.current;
    if (focusAgent.id === prev) return;
    setSelectedAgentId(focusAgent.id);
  }, [focusAgent?.id, focusAgent?.token]);

  const activeAgent = agents.find((a) => a.id === selectedAgentId) ?? agents[0];

  const tablistRef = useRef<HTMLDivElement | null>(null);
  const tabButtonRefs = useRef<Partial<Record<AgentProvider, HTMLButtonElement | null>>>({});
  const hasMeasuredIndicator = useRef(false);
  const [indicator, setIndicator] = useState<{ left: number; width: number; animated: boolean }>({
    left: 0,
    width: 0,
    animated: false,
  });

  const measureIndicator = useCallback(
    (animated: boolean) => {
      const btn = activeAgent ? tabButtonRefs.current[activeAgent.id] : null;
      if (!btn) return;
      const nextLeft = btn.offsetLeft;
      const nextWidth = btn.offsetWidth;
      setIndicator((prev) => {
        if (prev.left === nextLeft && prev.width === nextWidth && prev.animated === animated) {
          return prev;
        }
        return { left: nextLeft, width: nextWidth, animated };
      });
    },
    [activeAgent]
  );

  useLayoutEffect(() => {
    const shouldAnimate = hasMeasuredIndicator.current;
    measureIndicator(shouldAnimate);
    hasMeasuredIndicator.current = true;
  }, [measureIndicator, effectiveDefaultId, agents.length]);

  useLayoutEffect(() => {
    const listEl = tablistRef.current;
    if (!listEl || typeof ResizeObserver === "undefined") return;
    const observer = new ResizeObserver(() => measureIndicator(false));
    observer.observe(listEl);
    for (const agent of agents) {
      const btn = tabButtonRefs.current[agent.id];
      if (btn) observer.observe(btn);
    }
    return () => observer.disconnect();
  }, [agents, measureIndicator]);

  const setDefaultAgent = (agentId: AgentProvider) => {
    const current = getAgentConfig(snapshot, agentId);
    const nextConfigs = current.enabled
      ? settings.agentConfigs
      : {
          ...(settings.agentConfigs ?? {}),
          [agentId]: {
            ...current,
            enabled: true,
          },
        };
    void novaApi.saveSettings({
      ...settings,
      defaultAgentProvider: agentId,
      agentConfigs: nextConfigs,
    });
  };

  const updateAgentConfig = (agentId: AgentProvider, patch: Partial<AgentDefaultConfig>) => {
    const current = getAgentConfig(snapshot, agentId);
    const nextConfigs = {
      ...(settings.agentConfigs ?? {}),
      [agentId]: {
        ...current,
        ...patch,
      },
    };
    let nextDefaultProvider = settings.defaultAgentProvider;
    if (patch.enabled === false && effectiveDefaultId === agentId) {
      const fallback = agents.find(
        (a) => a.id !== agentId && a.available && getAgentConfig(snapshot, a.id).enabled
      );
      if (fallback) {
        nextDefaultProvider = fallback.id;
      }
    }
    void novaApi.saveSettings({
      ...settings,
      defaultAgentProvider: nextDefaultProvider,
      agentConfigs: nextConfigs,
    });
  };

  const handleTabKeyDown = (event: React.KeyboardEvent<HTMLButtonElement>, index: number) => {
    if (agents.length <= 1) return;
    let nextIndex: number | null = null;
    if (event.key === "ArrowRight") nextIndex = (index + 1) % agents.length;
    else if (event.key === "ArrowLeft") nextIndex = (index - 1 + agents.length) % agents.length;
    else if (event.key === "Home") nextIndex = 0;
    else if (event.key === "End") nextIndex = agents.length - 1;
    if (nextIndex === null) return;
    event.preventDefault();
    const target = agents[nextIndex];
    selectAgentTab(target.id);
    tabButtonRefs.current[target.id]?.focus();
  };

  if (!activeAgent) return null;

  return (
    <div className="hub-section agents-hub-section">
      <header className="hub-page-header">
        <h2>Agents</h2>
      </header>

      <div className="agent-tabs-rail">
        <div
          ref={tablistRef}
          className="agent-tabs-list"
          role="tablist"
          aria-label="Coding agents"
        >
          {agents.map((agent, index) => {
            const cfg = getAgentConfig(snapshot, agent.id);
            const isActive = agent.id === activeAgent.id;
            const isDefault = agent.id === effectiveDefaultId;
            const agyHasApp = agent.id === "agy" && Boolean(antigravityDesktopApp?.hooksInstalled);
            const isOnline = (agent.available && cfg.enabled) || agyHasApp;
            const isMuted = !agent.available && !agyHasApp;
            const dotClass = isOnline
              ? "is-ok"
              : !agent.available
                ? "is-warn"
                : "is-off";
            const dotTitle = isOnline
              ? "Active in NOVA"
              : !agent.available
                ? "Not installed"
                : "Hidden from Island";

            return (
              <button
                key={agent.id}
                ref={(el) => {
                  tabButtonRefs.current[agent.id] = el;
                }}
                type="button"
                role="tab"
                id={`agent-tab-${agent.id}`}
                aria-selected={isActive}
                aria-controls={`agent-panel-${agent.id}`}
                tabIndex={isActive ? 0 : -1}
                className={`agent-tab-btn ${isActive ? "is-active" : ""} ${isMuted ? "is-muted" : ""}`}
                onClick={() => selectAgentTab(agent.id)}
                onKeyDown={(e) => handleTabKeyDown(e, index)}
              >
                <AgentBrandIcon descriptor={agent} />
                <span>{formatBrandTabLabel(agent)}</span>
                {isDefault && <span className="agent-tab-default-pill">Default</span>}
                <span
                  className={`agent-tab-status-dot ${dotClass}`}
                  title={dotTitle}
                  aria-hidden="true"
                />
              </button>
            );
          })}

          {indicator.width > 0 && (
            <span
              className={`agent-tabs-indicator ${indicator.animated ? "is-animated" : ""}`}
              style={{
                width: `${indicator.width}px`,
                transform: `translateX(${indicator.left}px)`,
              }}
              aria-hidden="true"
            />
          )}
        </div>
      </div>

      <TabStage stageKey={activeAgent.id} className="agent-brand-stage">
        {activeAgent.id === "agy" ? (
          <AgyAgentRailView
            snapshot={snapshot}
            agent={activeAgent}
            config={getAgentConfig(snapshot, activeAgent.id)}
            isDefault={activeAgent.id === effectiveDefaultId}
            onSetDefault={() => setDefaultAgent(activeAgent.id)}
            onUpdateConfig={(patch) => updateAgentConfig(activeAgent.id, patch)}
            desktopApp={antigravityDesktopApp}
            focusRequest={
              focusAgent?.id === "agy" && focusAgent.subTab
                ? { tab: focusAgent.subTab, token: focusAgent.token }
                : null
            }
          />
        ) : activeAgent.id === "codex_cli" ? (
          <CodexAgentRailView
            snapshot={snapshot}
            agent={activeAgent}
            config={getAgentConfig(snapshot, "codex_cli")}
            isDefault={activeAgent.id === effectiveDefaultId}
            onSetDefault={() => setDefaultAgent(activeAgent.id)}
            onUpdateConfig={(patch) => updateAgentConfig(activeAgent.id, patch)}
          />
        ) : activeAgent.id === "claude_cli" ? (
          <ClaudeWorkspaceAdminSection
            snapshot={snapshot}
            agent={activeAgent}
            isDefault={activeAgent.id === effectiveDefaultId}
            onSetDefault={() => setDefaultAgent(activeAgent.id)}
            profileKey={`${getAgentConfig(snapshot, "claude_cli").activeAccountId ?? "default"}`}
            renderRailHeader={({ hooksInstalled, hooksPath, refreshing, onRefresh }) => (
              <AgentRailSummaryBox
                agent={activeAgent}
                isDefault={activeAgent.id === effectiveDefaultId}
                onSetDefault={() => setDefaultAgent(activeAgent.id)}
                hooksStatus={{ installed: hooksInstalled, path: hooksPath }}
                refreshAction={{ refreshing, onRefresh }}
              />
            )}
            accountContent={
              <AgentAccountSection
                provider="claude_cli"
                config={getAgentConfig(snapshot, "claude_cli")}
              />
            }
            defaultsContent={
              <AgentDefaultsPanel
                agent={activeAgent}
                config={getAgentConfig(snapshot, activeAgent.id)}
                onUpdateConfig={(patch) => updateAgentConfig(activeAgent.id, patch)}
              />
            }
            hooksContent={
              <ClaudeAppHooksSection
                profileKey={`${getAgentConfig(snapshot, "claude_cli").activeAccountId ?? "default"}`}
              />
            }
          />
        ) : (
          <StandardAgentRailView
            agent={activeAgent}
            config={getAgentConfig(snapshot, activeAgent.id)}
            isDefault={activeAgent.id === effectiveDefaultId}
            onSetDefault={() => setDefaultAgent(activeAgent.id)}
            onUpdateConfig={(patch) => updateAgentConfig(activeAgent.id, patch)}
          />
        )}
      </TabStage>
    </div>
  );
};

