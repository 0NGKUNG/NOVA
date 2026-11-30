import React from "react";
import { RefreshCw, Terminal } from "lucide-react";
import {
  AgentDefaultConfig,
  AgentDescriptor,
  AgentModelMode,
  NovaSnapshot,
} from "../types";
import { novaApi } from "../lib/novaClient";
import {
  decodeModelSelection,
  encodeModelSelection,
  formatEffortLong,
  formatModelTriggerLabel,
  getAgentConfig,
  getAgentDescriptors,
  normalizeAgentPermissionPreset,
} from "../agents/registry";
import { useAgentUsage } from "../agents/usageCache";
import { AgentBrandIcon } from "./AgentComposer";
import { AgentUsageWindowList, formatFetchedAge } from "./AgentUsagePopover";
import { NovaSwitch, SettingRow } from "./NovaSwitch";

interface AgentsSettingsSectionProps {
  snapshot: NovaSnapshot;
}

const AgentConfigCard: React.FC<{
  agent: AgentDescriptor;
  config: AgentDefaultConfig;
  onUpdateConfig: (patch: Partial<AgentDefaultConfig>) => void;
}> = ({ agent, config, onUpdateConfig }) => {
  const { usage, fetchedAt, loading, error, refresh } = useAgentUsage(agent.id, {
    autoFetch: agent.available,
  });

  const pinnedPair = decodeModelSelection(agent, config.defaultModel, config.defaultEffort);
  const pinnedModelOpt = agent.models.find((m) => m.id === pinnedPair.modelId) ?? null;

  const rememberedPair = decodeModelSelection(
    agent,
    config.lastUsedModel,
    config.lastUsedEffort
  );
  const rememberedLabel = rememberedPair.modelId
    ? formatModelTriggerLabel(
        agent,
        rememberedPair.modelId,
        rememberedPair.effort,
        "CLI Default"
      )
    : "None yet (uses CLI default)";

  const capabilityPills: string[] = [];
  if (agent.capabilities.persistentStream) capabilityPills.push("Warm ACP");
  if (agent.capabilities.resume) capabilityPills.push("Resume");
  if (agent.capabilities.imageAttachments) capabilityPills.push("Images");
  if (agent.capabilities.usageTracking) capabilityPills.push("Usage");

  const handlePinnedModelChange = (nextModelId: string) => {
    if (!nextModelId) {
      onUpdateConfig({ defaultModel: null, defaultEffort: null });
      return;
    }
    const opt = agent.models.find((m) => m.id === nextModelId);
    const nextEffort = opt?.defaultEffort ?? opt?.supportedEfforts[0] ?? "";
    const encoded = encodeModelSelection(agent, nextModelId, nextEffort);
    onUpdateConfig({
      defaultModel: encoded.model,
      defaultEffort: encoded.effort,
    });
  };

  const handlePinnedEffortChange = (nextEffort: string) => {
    if (!pinnedPair.modelId) return;
    const encoded = encodeModelSelection(agent, pinnedPair.modelId, nextEffort);
    onUpdateConfig({
      defaultModel: encoded.model,
      defaultEffort: encoded.effort,
    });
  };

  const effectiveDefaultPermission = normalizeAgentPermissionPreset(
    agent,
    config.defaultPermission || agent.defaultPermissionPreset
  );

  return (
    <section className="hub-card agent-settings-card">
      <div className="agent-card-header">
        <div className="agent-settings-title-wrap">
          <div className="agent-settings-title-row">
            <AgentBrandIcon descriptor={agent} />
            <strong>{agent.displayName}</strong>
            <span className={agent.available ? "badge-ok" : "badge-warn"}>
              {agent.available ? "Detected" : "Not Found"}
            </span>
            {agent.cliVersion && <span className="workspace-chip">v{agent.cliVersion}</span>}
            {agent.accountTier && <span className="badge-ok">{agent.accountTier}</span>}
          </div>
          <div className="agent-settings-cli-path" title={agent.cliPath || undefined}>
            <Terminal size={11} />
            <code>{agent.cliPath || "CLI executable not detected on this system"}</code>
          </div>
        </div>

        <div className="agent-show-toggle">
          <span className="muted-note" style={{ fontSize: 11.5 }}>
            Show in Island
          </span>
          <NovaSwitch
            ariaLabel={`Show ${agent.displayName} in Island`}
            checked={config.enabled}
            onChange={(checked) => onUpdateConfig({ enabled: checked })}
          />
        </div>
      </div>

      {capabilityPills.length > 0 && (
        <div className="agent-cap-pills">
          {capabilityPills.map((cap) => (
            <span key={cap} className="workspace-chip">
              {cap}
            </span>
          ))}
        </div>
      )}

      <div className="agent-settings-grid">
        <div className="agent-settings-field">
          <label className="settings-field-label">Default Model Behavior</label>
          <select
            className="nova-select"
            value={config.defaultModelMode}
            onChange={(e) => {
              const mode = e.target.value as AgentModelMode;
              if (mode === "pinned" && !pinnedPair.modelId && agent.models.length > 0) {
                const first = agent.models[0];
                const encoded = encodeModelSelection(
                  agent,
                  first.id,
                  first.defaultEffort ?? first.supportedEfforts[0] ?? ""
                );
                onUpdateConfig({
                  defaultModelMode: mode,
                  defaultModel: encoded.model,
                  defaultEffort: encoded.effort,
                });
              } else {
                onUpdateConfig({ defaultModelMode: mode });
              }
            }}
          >
            <option value="last_used">Remember Last Used (Recommended)</option>
            <option value="cli_default">CLI Default (Follow CLI Config)</option>
            <option value="pinned">Pin Specific Model</option>
          </select>
          {config.defaultModelMode === "last_used" && (
            <span className="muted-note agent-settings-subnote">
              Last used: <strong>{rememberedLabel}</strong>
            </span>
          )}
          {config.defaultModelMode === "cli_default" && (
            <span className="muted-note agent-settings-subnote">
              Uses your CLI&apos;s own configured default model.
            </span>
          )}
        </div>

        {config.defaultModelMode === "pinned" && (
          <>
            <div className="agent-settings-field">
              <label className="settings-field-label">Pinned Model</label>
              <select
                className="nova-select"
                value={pinnedPair.modelId}
                onChange={(e) => handlePinnedModelChange(e.target.value)}
                disabled={agent.models.length === 0}
              >
                <option value="">CLI Default</option>
                {agent.models.map((m) => (
                  <option key={m.id} value={m.id}>
                    {m.name}
                    {m.hint ? ` — ${m.hint}` : ""}
                  </option>
                ))}
              </select>
            </div>

            {pinnedModelOpt && pinnedModelOpt.supportedEfforts.length > 0 && (
              <div className="agent-settings-field">
                <label className="settings-field-label">Default Thinking Effort</label>
                <select
                  className="nova-select"
                  value={
                    pinnedPair.effort ||
                    pinnedModelOpt.defaultEffort ||
                    pinnedModelOpt.supportedEfforts[0]
                  }
                  onChange={(e) => handlePinnedEffortChange(e.target.value)}
                >
                  {pinnedModelOpt.supportedEfforts.map((eff) => (
                    <option key={eff} value={eff}>
                      {formatEffortLong(eff)}
                    </option>
                  ))}
                </select>
              </div>
            )}
          </>
        )}

        {agent.permissionPresets.length > 0 && (
          <div className="agent-settings-field">
            <label className="settings-field-label">Default CLI Permission</label>
            <select
              className="nova-select"
              value={effectiveDefaultPermission}
              onChange={(e) => onUpdateConfig({ defaultPermission: e.target.value })}
            >
              {agent.permissionPresets.map((preset) => (
                <option key={preset.id} value={preset.id}>
                  {preset.label}
                </option>
              ))}
            </select>
          </div>
        )}

        {agent.id === "agy" && (agent.customAgents?.length ?? 0) > 0 && (
          <div className="agent-settings-field">
            <label className="settings-field-label">Default Custom Agent (--agent)</label>
            <select
              className="nova-select"
              value={config.customAgent || ""}
              onChange={(e) => onUpdateConfig({ customAgent: e.target.value || null })}
            >
              <option value="">Default AGY agent</option>
              {(agent.customAgents ?? []).map((ag) => (
                <option key={ag} value={ag}>
                  {ag}
                </option>
              ))}
            </select>
          </div>
        )}
      </div>

      {agent.id === "agy" && (
        <div className="agent-card-switch-row">
          <SettingRow
            title="Terminal sandbox (--sandbox) by default"
            description="Restrict shell execution to sandboxed paths for new AGY CLI chats."
          >
            <NovaSwitch
              ariaLabel="Enable terminal sandbox by default"
              checked={Boolean(config.sandboxEnabled)}
              onChange={(checked) => onUpdateConfig({ sandboxEnabled: checked })}
            />
          </SettingRow>
        </div>
      )}

      {agent.capabilities.usageTracking && agent.available && (
        <div className="agent-settings-usage">
          <div className="nova-row-between" style={{ marginBottom: 8 }}>
            <span className="muted-note" style={{ fontSize: 11.5 }}>
              <strong style={{ color: "#e8e7ec" }}>{agent.shortName} Usage</strong>
              {fetchedAt > 0 && !loading ? ` · ${formatFetchedAge(fetchedAt)}` : ""}
            </span>
            <button
              type="button"
              className="nova-btn nova-btn-ghost nova-btn-xs"
              disabled={loading}
              onClick={() => void refresh(true)}
            >
              <RefreshCw size={11} className={loading ? "spinning" : undefined} />
              <span>Refresh</span>
            </button>
          </div>
          <AgentUsageWindowList
            usage={usage}
            loading={loading}
            error={error}
            onRetry={() => void refresh(true)}
          />
        </div>
      )}
    </section>
  );
};

export const AgentsSettingsSection: React.FC<AgentsSettingsSectionProps> = ({ snapshot }) => {
  const { settings } = snapshot;
  const agents = getAgentDescriptors(snapshot);
  const defaultAgentSetting = settings.defaultAgentProvider ?? "last_used";

  const saveDefaultAgent = (nextProvider: string) => {
    void novaApi.saveSettings({
      ...settings,
      defaultAgentProvider: nextProvider,
    });
  };

  const updateAgentConfig = (agentId: string, patch: Partial<AgentDefaultConfig>) => {
    const current = getAgentConfig(snapshot, agentId as AgentDescriptor["id"]);
    const nextConfigs = {
      ...(settings.agentConfigs ?? {}),
      [agentId]: {
        ...current,
        ...patch,
      },
    };
    void novaApi.saveSettings({
      ...settings,
      agentConfigs: nextConfigs,
    });
  };

  const lastUsedAgent = agents.find((a) => a.id === settings.lastUsedAgentProvider);

  return (
    <div className="hub-section">
      <header className="hub-page-header">
        <h2>Agents</h2>
        <p className="muted-note">
          Configure CLI runtimes, default model strategy, permissions, and live rate limits.
        </p>
      </header>

      <section className="hub-card settings-group-card">
        <div className="settings-rows">
          <SettingRow
            title="Default agent for new chats"
            description="Choose which CLI runtime opens automatically when you start a fresh chat."
          >
            <select
              className="nova-select settings-compact-select"
              value={defaultAgentSetting}
              onChange={(e) => saveDefaultAgent(e.target.value)}
              aria-label="Default coding agent"
            >
              <option value="last_used">
                Remember Last Used ({lastUsedAgent?.shortName ?? "AGY"})
              </option>
              {agents.map((agent) => (
                <option key={agent.id} value={agent.id} disabled={!agent.available}>
                  {agent.displayName}
                  {!agent.available ? " (Not installed)" : ""}
                </option>
              ))}
            </select>
          </SettingRow>
        </div>
      </section>

      <div className="hub-grid-2">
        {agents.map((agent) => (
          <AgentConfigCard
            key={agent.id}
            agent={agent}
            config={getAgentConfig(snapshot, agent.id)}
            onUpdateConfig={(patch) => updateAgentConfig(agent.id, patch)}
          />
        ))}
      </div>
    </div>
  );
};
