import React, { useMemo } from "react";
import { AgentDefaultConfig, AgentDescriptor, AgentModelMode } from "../../types";
import { novaApi } from "../../lib/novaClient";
import {
  decodeModelSelection,
  encodeModelSelection,
  formatEffortLong,
  formatModelTriggerLabel,
  joinRoleSlug,
  normalizeAgentPermissionPreset,
  splitRoleSlug,
} from "../../agents/registry";
import type { AgyDefaultsCliExtras } from "../AgyWorkspaceAdminSection";
import { NovaSelect } from "../NovaSelect";
import { NovaSwitch } from "../NovaSwitch";
import { OrchestratorRoleSelect } from "../OrchestratorRoleSelect";

export const AgentDefaultsPanel: React.FC<{
  agent: AgentDescriptor;
  config: AgentDefaultConfig;
  onUpdateConfig: (patch: Partial<AgentDefaultConfig>) => void;
  includeShowInIsland?: boolean;
  cliExtras?: AgyDefaultsCliExtras;
}> = ({ agent, config, onUpdateConfig, includeShowInIsland = false, cliExtras }) => {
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
        "CLI Default",
        {
          serviceTier: config.lastUsedServiceTier,
          orchestratorPlanner: config.lastUsedOrchestratorPlanner,
          orchestratorExecutor: config.lastUsedOrchestratorExecutor,
        }
      )
    : "Not used yet";

  const orchOpt = useMemo(
    () => agent.models.find((m) => Boolean(m.orchestrator)) ?? null,
    [agent.models]
  );
  const orchMeta = orchOpt?.orchestrator ?? null;
  const activePlannerPair = orchMeta
    ? splitRoleSlug(
        config.orchestratorPlanner || orchMeta.cliPlanner || orchMeta.defaultPlanner,
        orchMeta.planners
      )
    : null;
  const activeExecutorPair = orchMeta
    ? splitRoleSlug(
        config.orchestratorExecutor || orchMeta.cliExecutor || orchMeta.defaultExecutor,
        orchMeta.executors
      )
    : null;
  const activePlannerRole =
    orchMeta && activePlannerPair
      ? orchMeta.planners.find((p) => p.id === activePlannerPair.baseId) ?? orchMeta.planners[0]
      : undefined;
  const activeExecutorRole =
    orchMeta && activeExecutorPair
      ? orchMeta.executors.find((ex) => ex.id === activeExecutorPair.baseId) ?? orchMeta.executors[0]
      : undefined;

  const updateOrchestratorRoles = (nextPlanner?: string, nextExecutor?: string) => {
    const patch: Partial<AgentDefaultConfig> = {};
    if (nextPlanner) patch.orchestratorPlanner = nextPlanner;
    if (nextExecutor) patch.orchestratorExecutor = nextExecutor;
    onUpdateConfig(patch);
    void novaApi.updateAgyCliSettings({
      action: "set_orchestrator",
      orchestratorPlanner: nextPlanner,
      orchestratorExecutor: nextExecutor,
    });
  };

  const serviceTierOptions = useMemo(() => {
    const firstWithTiers = agent.models.find((m) => (m.serviceTiers?.length ?? 0) > 0);
    return firstWithTiers?.serviceTiers ?? [];
  }, [agent.models]);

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

  const handleModelModeChange = (mode: AgentModelMode) => {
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
  };

  const hasCustomAgents = agent.id === "agy" && (agent.customAgents?.length ?? 0) > 0;
  const hasPermissionPresets = agent.permissionPresets.length > 0;
  const hasReasoningEffort =
    config.defaultModelMode === "pinned" &&
    Boolean(pinnedModelOpt && pinnedModelOpt.supportedEfforts.length > 0);

  return (
    <section className="agent-rail-panel agent-panel-enter" role="tabpanel">
      <div className="agent-rail-panel-head is-compact-head">
        <h3>{includeShowInIsland ? "CLI Chat Defaults" : "Chat Defaults"}</h3>

        <label className="agent-rail-header-toggle">
          <span>Show in Island</span>
          <NovaSwitch
            ariaLabel={`Show ${agent.displayName} in Island`}
            checked={config.enabled}
            onChange={(checked) => onUpdateConfig({ enabled: checked })}
          />
        </label>
      </div>

      <div className="agent-rail-form">
        <div className="defaults-list-card">
          <div className="defaults-list-row">
            <div className="defaults-row-copy">
              <div className="defaults-row-title">Model strategy</div>
              <div className="defaults-row-desc">
                {config.defaultModelMode === "last_used" ? (
                  <>
                    Last used: <strong>{rememberedLabel}</strong>
                  </>
                ) : config.defaultModelMode === "cli_default" ? (
                  `Use your ${agent.shortName} CLI default model.`
                ) : (
                  "Always start new chats with a pinned model."
                )}
              </div>
            </div>
            <div className="defaults-row-control">
              <div
                className="agent-seg-bar is-inline"
                role="radiogroup"
                aria-label={`${agent.displayName} model strategy`}
              >
                {(
                  [
                    { value: "last_used", label: "Remember last" },
                    { value: "cli_default", label: "CLI default" },
                    { value: "pinned", label: "Pinned model" },
                  ] as Array<{ value: AgentModelMode; label: string }>
                ).map((opt) => {
                  const active = config.defaultModelMode === opt.value;
                  return (
                    <button
                      key={opt.value}
                      type="button"
                      role="radio"
                      aria-checked={active}
                      className={`agent-seg-btn ${active ? "is-active" : ""}`}
                      onClick={() => handleModelModeChange(opt.value)}
                    >
                      {opt.label}
                    </button>
                  );
                })}
              </div>
            </div>
          </div>

          {config.defaultModelMode === "pinned" && (
            <div className="defaults-list-row">
              <div className="defaults-row-copy">
                <div className="defaults-row-title">Pinned model</div>
                <div className="defaults-row-desc">Model selected for every new conversation.</div>
              </div>
              <div className="defaults-row-control">
                <NovaSelect
                  className="agent-rail-select defaults-row-select"
                  ariaLabel={`${agent.displayName} pinned model`}
                  value={pinnedPair.modelId}
                  disabled={agent.models.length === 0}
                  options={[
                    { value: "", label: "CLI Default" },
                    ...agent.models.map((m) => ({
                      value: m.id,
                      label: m.name,
                      hint: m.hint ?? undefined,
                    })),
                  ]}
                  onChange={handlePinnedModelChange}
                />
              </div>
            </div>
          )}

          {hasReasoningEffort && pinnedModelOpt && (
            <div className="defaults-list-row">
              <div className="defaults-row-copy">
                <div className="defaults-row-title">Reasoning effort</div>
                <div className="defaults-row-desc">Thinking depth for the pinned model.</div>
              </div>
              <div className="defaults-row-control">
                <NovaSelect
                  className="agent-rail-select defaults-row-select"
                  ariaLabel={`${agent.displayName} reasoning effort`}
                  value={
                    pinnedPair.effort ||
                    pinnedModelOpt.defaultEffort ||
                    pinnedModelOpt.supportedEfforts[0]
                  }
                  options={pinnedModelOpt.supportedEfforts.map((eff) => ({
                    value: eff,
                    label: formatEffortLong(eff),
                  }))}
                  onChange={handlePinnedEffortChange}
                />
              </div>
            </div>
          )}

          {hasPermissionPresets && (
            <div className="defaults-list-row">
              <div className="defaults-row-copy">
                <div className="defaults-row-title">Permission mode</div>
                <div className="defaults-row-desc">Tool approval level for new sessions.</div>
              </div>
              <div className="defaults-row-control">
                <NovaSelect
                  className="agent-rail-select defaults-row-select"
                  ariaLabel={`${agent.displayName} permission mode`}
                  value={effectiveDefaultPermission}
                  options={agent.permissionPresets.map((preset) => ({
                    value: preset.id,
                    label: preset.label,
                  }))}
                  onChange={(next) => onUpdateConfig({ defaultPermission: next })}
                />
              </div>
            </div>
          )}

          {hasCustomAgents && (
            <div className="defaults-list-row">
              <div className="defaults-row-copy">
                <div className="defaults-row-title">Custom agent</div>
                <div className="defaults-row-desc">Default agent persona loaded at startup.</div>
              </div>
              <div className="defaults-row-control">
                <NovaSelect
                  className="agent-rail-select defaults-row-select"
                  ariaLabel={`${agent.displayName} custom agent`}
                  value={config.customAgent || ""}
                  options={[
                    { value: "", label: "Default AGY agent" },
                    ...(agent.customAgents ?? []).map((ag) => ({
                      value: ag,
                      label: ag,
                    })),
                  ]}
                  onChange={(next) => onUpdateConfig({ customAgent: next || null })}
                />
              </div>
            </div>
          )}

          {serviceTierOptions.length > 0 && (
            <div className="defaults-list-row">
              <div className="defaults-row-copy">
                <div className="defaults-row-title">Performance tier</div>
                <div className="defaults-row-desc">
                  {config.defaultServiceTier
                    ? serviceTierOptions.find((t) => t.id === config.defaultServiceTier)
                        ?.description || config.defaultServiceTier
                    : "Standard response speed."}
                </div>
              </div>
              <div className="defaults-row-control">
                <div
                  className="agent-seg-bar is-inline"
                  role="radiogroup"
                  aria-label={`${agent.displayName} performance tier`}
                >
                  <button
                    type="button"
                    role="radio"
                    aria-checked={!config.defaultServiceTier}
                    className={`agent-seg-btn ${!config.defaultServiceTier ? "is-active" : ""}`}
                    onClick={() => onUpdateConfig({ defaultServiceTier: null })}
                  >
                    Standard
                  </button>
                  {serviceTierOptions.map((tier) => {
                    const active = config.defaultServiceTier === tier.id;
                    return (
                      <button
                        key={tier.id}
                        type="button"
                        role="radio"
                        aria-checked={active}
                        className={`agent-seg-btn ${active ? "is-active" : ""}`}
                        title={tier.description ?? undefined}
                        onClick={() => onUpdateConfig({ defaultServiceTier: tier.id })}
                      >
                        {tier.name}
                      </button>
                    );
                  })}
                </div>
              </div>
            </div>
          )}
        </div>

        {orchMeta && activePlannerPair && activeExecutorPair && activePlannerRole && activeExecutorRole && (
          <div className="orch-settings-section">
            <div className="orch-settings-header">
              <div className="orch-settings-title-row">
                <h4>Orchestrator Settings</h4>
                <span className="agent-rail-field-hint">
                  Synced with CLI <code>settings.json</code>
                </span>
              </div>
            </div>

            <div className="orch-settings-card">
              <div className="orch-settings-row">
                <div className="defaults-row-copy">
                  <div className="defaults-row-title">Orchestrator Model</div>
                  <div className="defaults-row-desc">
                    Plans work, makes decisions, and reviews results.
                  </div>
                </div>
                <div className="defaults-row-control">
                  <OrchestratorRoleSelect
                    roles={orchMeta.planners}
                    selectedRoleId={activePlannerRole.id}
                    selectedEffort={activePlannerPair.effort}
                    ariaLabel="Orchestrator model"
                    onChange={(roleId, eff) =>
                      updateOrchestratorRoles(joinRoleSlug(roleId, eff), undefined)
                    }
                  />
                </div>
              </div>

              <div className="orch-settings-row">
                <div className="defaults-row-copy">
                  <div className="defaults-row-title">Executor Model</div>
                  <div className="defaults-row-desc">
                    Searches, edits, builds, and runs tests.
                  </div>
                </div>
                <div className="defaults-row-control">
                  <OrchestratorRoleSelect
                    roles={orchMeta.executors}
                    selectedRoleId={activeExecutorRole.id}
                    selectedEffort={activeExecutorPair.effort}
                    ariaLabel="Executor model"
                    onChange={(roleId, eff) =>
                      updateOrchestratorRoles(undefined, joinRoleSlug(roleId, eff))
                    }
                  />
                </div>
              </div>
            </div>
          </div>
        )}

        {agent.id === "agy" && (
          <div className="defaults-toggle-section">
            <div className="defaults-toggle-card">
              <div className="defaults-toggle-row">
                <div className="defaults-row-copy">
                  <div className="defaults-row-title">Sandbox new chats</div>
                  <div className="defaults-row-desc">
                    Isolate terminal commands and file edits.
                  </div>
                </div>
                <NovaSwitch
                  ariaLabel="Enable terminal sandbox by default"
                  checked={Boolean(config.sandboxEnabled)}
                  onChange={(checked) => onUpdateConfig({ sandboxEnabled: checked })}
                />
              </div>

              {cliExtras && (
                <div className="defaults-toggle-row">
                  <div className="defaults-row-copy">
                    <div className="defaults-row-title">CLI Telemetry</div>
                    <div className="defaults-row-desc">
                      Send anonymous Antigravity CLI diagnostics.
                    </div>
                  </div>
                  <NovaSwitch
                    ariaLabel="Enable Antigravity CLI telemetry"
                    checked={cliExtras.telemetryEnabled}
                    disabled={cliExtras.telemetryDisabled}
                    onChange={cliExtras.onToggleTelemetry}
                  />
                </div>
              )}
            </div>
          </div>
        )}
      </div>
    </section>
  );
};
