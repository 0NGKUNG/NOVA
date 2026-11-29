import React from "react";
import { Check, RefreshCw, Terminal } from "lucide-react";
import {
  AgentDefaultConfig,
  AgentDescriptor,
  AgentModelMode,
  NovaSnapshot,
} from "../types";
import { Lang, t } from "../i18n";
import { novaApi } from "../lib/novaClient";
import {
  decodeModelSelection,
  encodeModelSelection,
  formatEffortLong,
  formatLocalizedPermission,
  formatModelTriggerLabel,
  getAgentConfig,
  getAgentDescriptors,
} from "../agents/registry";
import { useAgentUsage } from "../agents/usageCache";
import { AgentBrandIcon } from "./AgentComposer";
import { AgentUsageWindowList, formatFetchedAge } from "./AgentUsagePopover";

interface AgentsSettingsSectionProps {
  snapshot: NovaSnapshot;
  lang: Lang;
}

const AgentConfigCard: React.FC<{
  agent: AgentDescriptor;
  config: AgentDefaultConfig;
  lang: Lang;
  onUpdateConfig: (patch: Partial<AgentDefaultConfig>) => void;
}> = ({ agent, config, lang, onUpdateConfig }) => {
  const { usage, fetchedAt, loading, error, refresh } = useAgentUsage(agent.id, {
    autoFetch: agent.available,
  });

  const pinnedPair = decodeModelSelection(
    agent,
    config.defaultModel,
    config.defaultEffort
  );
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
        lang === "th" ? "ค่า CLI" : "CLI Default"
      )
    : lang === "th"
      ? "ยังไม่มี (ใช้ค่า CLI)"
      : "None yet (uses CLI default)";

  const capabilityPills: string[] = [];
  if (agent.capabilities.persistentStream) capabilityPills.push("Warm Stream");
  if (agent.capabilities.resume) capabilityPills.push("Resume");
  if (agent.capabilities.imageAttachments) capabilityPills.push("Images");
  if (agent.capabilities.ideHookObservation) capabilityPills.push("IDE Hooks");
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

  return (
    <div className="hub-card agent-settings-card">
      <div className="nova-row-between" style={{ alignItems: "flex-start", gap: 12 }}>
        <div className="agent-settings-title-wrap">
          <div className="agent-settings-title-row">
            <AgentBrandIcon descriptor={agent} />
            <strong>{agent.displayName}</strong>
            <span className={agent.available ? "badge-ok" : "badge-warn"}>
              {agent.available
                ? lang === "th"
                  ? "ติดตั้งแล้ว"
                  : "Detected"
                : lang === "th"
                  ? "ไม่พบ CLI"
                  : "Not Found"}
            </span>
          </div>
          <div className="agent-settings-cli-path">
            <Terminal size={11} />
            <code>
              {agent.cliPath ||
                (lang === "th"
                  ? "ไม่พบไฟล์ไบนารีในระบบ"
                  : "CLI executable not detected on this system")}
            </code>
          </div>
        </div>

        <label className="nova-checkbox-label" style={{ whiteSpace: "nowrap" }}>
          <input
            type="checkbox"
            checked={config.enabled}
            onChange={(e) => onUpdateConfig({ enabled: e.target.checked })}
          />
          <span>{lang === "th" ? "เปิดใช้งานใน Island" : "Show in Island"}</span>
        </label>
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

      {/* Default Model Strategy */}
      <div className="agent-settings-grid">
        <div className="agent-settings-field">
          <label className="muted-note">
            {lang === "th" ? "โหมดโมเดลเริ่มต้น" : "Default Model Behavior"}
          </label>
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
            <option value="last_used">
              {lang === "th"
                ? "จำโมเดลล่าสุดที่ใช้ (แนะนำ)"
                : "Remember Last Used (Recommended)"}
            </option>
            <option value="cli_default">
              {lang === "th"
                ? "ใช้ค่าเริ่มต้นของ CLI"
                : "CLI Default (Follow CLI Config)"}
            </option>
            <option value="pinned">
              {lang === "th" ? "ล็อกโมเดลที่ระบุ" : "Pin Specific Model"}
            </option>
          </select>
          {config.defaultModelMode === "last_used" && (
            <span className="muted-note agent-settings-subnote">
              {lang === "th" ? "ล่าสุด:" : "Last used:"} <strong>{rememberedLabel}</strong>
            </span>
          )}
          {config.defaultModelMode === "cli_default" && (
            <span className="muted-note agent-settings-subnote">
              {lang === "th"
                ? "ไม่บังคับ --model เพื่อให้ใช้การตั้งค่าใน CLI โดยตรง"
                : "Omits --model so your CLI config chooses the model."}
            </span>
          )}
        </div>

        {/* Pinned Model + Effort selectors */}
        {config.defaultModelMode === "pinned" && (
          <>
            <div className="agent-settings-field">
              <label className="muted-note">
                {lang === "th" ? "โมเดลที่ล็อกไว้" : "Pinned Model"}
              </label>
              <select
                className="nova-select"
                value={pinnedPair.modelId}
                onChange={(e) => handlePinnedModelChange(e.target.value)}
                disabled={agent.models.length === 0}
              >
                <option value="">
                  {lang === "th" ? "ค่าเริ่มต้นของ CLI" : "CLI Default"}
                </option>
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
                <label className="muted-note">
                  {lang === "th" ? "ระดับการคิดเริ่มต้น" : "Default Thinking Effort"}
                </label>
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

        {/* Default Permission Preset */}
        {agent.permissionPresets.length > 0 && (
          <div className="agent-settings-field">
            <label className="muted-note">
              {lang === "th" ? "สิทธิ์เริ่มต้น" : "Default Permission"}
            </label>
            <select
              className="nova-select"
              value={config.defaultPermission || agent.defaultPermissionPreset}
              onChange={(e) => onUpdateConfig({ defaultPermission: e.target.value })}
            >
              {agent.permissionPresets.map((preset) => {
                const loc = formatLocalizedPermission(preset, lang);
                return (
                  <option key={preset.id} value={preset.id}>
                    {loc.label}
                  </option>
                );
              })}
            </select>
          </div>
        )}

        {/* Default Execution Mode (only when the agent supports modes) */}
        {agent.capabilities.modes && (
          <div className="agent-settings-field">
            <label className="muted-note">
              {lang === "th" ? "โหมดการทำงานเริ่มต้น" : "Default Run Mode"}
            </label>
            <select
              className="nova-select"
              value={config.defaultMode || "auto"}
              onChange={(e) => onUpdateConfig({ defaultMode: e.target.value })}
            >
              <option value="auto">Auto</option>
              <option value="accept-edits">Accept Edits</option>
              <option value="plan">Plan</option>
            </select>
          </div>
        )}
      </div>

      {/* Live Usage / Rate-Limit Summary (reuses fixed grouped AgentUsageWindowList) */}
      {agent.capabilities.usageTracking && agent.available && (
        <div className="agent-settings-usage">
          <div className="nova-row-between" style={{ marginBottom: 6 }}>
            <span className="muted-note">
              <strong>{agent.shortName} {lang === "th" ? "โควตาการใช้งาน" : "Usage"}</strong>
              {fetchedAt > 0 && !loading ? ` · ${formatFetchedAge(fetchedAt, lang)}` : ""}
            </span>
            <button
              type="button"
              className="nova-btn nova-btn-ghost nova-btn-xs"
              disabled={loading}
              onClick={() => void refresh(true)}
            >
              <RefreshCw size={11} className={loading ? "spinning" : undefined} />
              <span>{lang === "th" ? "รีเฟรช" : "Refresh"}</span>
            </button>
          </div>
          <AgentUsageWindowList
            usage={usage}
            loading={loading}
            error={error}
            lang={lang}
            onRetry={() => void refresh(true)}
          />
        </div>
      )}
    </div>
  );
};

export const AgentsSettingsSection: React.FC<AgentsSettingsSectionProps> = ({
  snapshot,
  lang,
}) => {
  const { settings } = snapshot;
  const agents = getAgentDescriptors(snapshot);
  const defaultAgentSetting = settings.defaultAgentProvider ?? "last_used";

  const saveDefaultAgent = (nextProvider: string) => {
    void novaApi.saveSettings({
      ...settings,
      defaultAgentProvider: nextProvider,
    });
  };

  const updateAgentConfig = (
    agentId: string,
    patch: Partial<AgentDefaultConfig>
  ) => {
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
      <h2>{t(lang, "agentsSettings")}</h2>
      <p className="muted-note">
        {lang === "th"
          ? "จัดการเอเจนต์ CLI ทั้งหมดในที่เดียว กำหนดเอเจนต์เริ่มต้น โมเดล ระดับการคิด สิทธิ์ และตรวจสอบโควตาการใช้งาน"
          : "Configure your CLI coding agents in one place — choose the default agent, model strategy, thinking effort, permissions, and monitor rate limits."}
      </p>

      {/* Default Agent for New Chats */}
      <div className="hub-card" style={{ marginBottom: 16 }}>
        <div className="nova-row-between" style={{ gap: 16, flexWrap: "wrap" }}>
          <div>
            <h3>
              {lang === "th" ? "เอเจนต์เริ่มต้นสำหรับแชตใหม่" : "Default Agent for New Chats"}
            </h3>
            <p className="muted-note" style={{ margin: "4px 0 0" }}>
              {lang === "th"
                ? "เลือกเอเจนต์ที่จะเปิดขึ้นอัตโนมัติเมื่อเริ่มแชตใหม่ใน NOVA Island"
                : "Choose which CLI runtime opens automatically when starting a new workspace chat."}
            </p>
          </div>
          <select
            className="nova-select"
            value={defaultAgentSetting}
            onChange={(e) => saveDefaultAgent(e.target.value)}
            aria-label={lang === "th" ? "เอเจนต์เริ่มต้น" : "Default coding agent"}
          >
            <option value="last_used">
              {lang === "th"
                ? `จำเอเจนต์ล่าสุด (${lastUsedAgent?.shortName ?? "AGY"})`
                : `Remember Last Used (${lastUsedAgent?.shortName ?? "AGY"})`}
            </option>
            {agents.map((agent) => (
              <option key={agent.id} value={agent.id} disabled={!agent.available}>
                {agent.displayName}
                {!agent.available ? (lang === "th" ? " (ไม่พบ)" : " (Not installed)") : ""}
              </option>
            ))}
          </select>
        </div>

        <div className="agent-default-tip">
          <Check size={13} />
          <span>
            {lang === "th"
              ? "แนะนำ: ใช้ \"จำโมเดลล่าสุดที่ใช้\" เพื่อให้ NOVA จดจำรุ่นและระดับการคิดที่คุณเลือกใช้จริง และตกกลับเป็นค่า CLI อัตโนมัติเมื่อยังไม่ได้เลือก"
              : "Tip: \"Remember Last Used\" keeps your workflow seamless without going stale when CLIs update models — or pick \"Pin Specific Model\" to lock a fixed model per agent."}
          </span>
        </div>
      </div>

      {/* Per-Agent Cards generated dynamically from the Agent Registry */}
      <div className="hub-grid-2">
        {agents.map((agent) => (
          <AgentConfigCard
            key={agent.id}
            agent={agent}
            config={getAgentConfig(snapshot, agent.id)}
            lang={lang}
            onUpdateConfig={(patch) => updateAgentConfig(agent.id, patch)}
          />
        ))}
      </div>
    </div>
  );
};
