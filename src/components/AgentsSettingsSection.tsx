import React, { useCallback, useEffect, useLayoutEffect, useMemo, useRef, useState } from "react";
import {
  ArrowUpCircle,
  Check,
  Copy,
  ExternalLink,
  Gauge,
  LogIn,
  Monitor,
  Pencil,
  Plus,
  RefreshCw,
  RotateCcw,
  SlidersHorizontal,
  Star,
  Terminal,
  Trash2,
} from "lucide-react";
import {
  AgentAccountUsageEntry,
  AgentDefaultConfig,
  AgentDescriptor,
  AgentModelMode,
  AgentProvider,
  AgentUsageSnapshot,
  CodexLoginStatus,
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
  resolveDefaultAgentProvider,
} from "../agents/registry";
import { invalidateAndRefreshAgentUsage, useAgentUsage } from "../agents/usageCache";
import {
  addAgyAccountSlot,
  formatSnapshotAge,
  removeAgyAccountSlot,
  renameAgyAccountSlot,
  setActiveAgyAccountSlot,
  syncActiveAgyAccountUsage,
  useAgyAccountLedger,
} from "../agents/agyAccountSnapshots";
import { AgentBrandIcon } from "./AgentComposer";
import { AgentUsageWindowList, formatFetchedAge, getUsageTone } from "./AgentUsagePopover";
import {
  AgyAdminHeaderActions,
  AgyDesktopAppRailIntegration,
  AgyEmbeddedSubTab,
  AgyWorkspaceAdminSection,
} from "./AgyWorkspaceAdminSection";
import { NovaSelect, NovaSwitch, StatusBanner } from "./NovaSwitch";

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
  return agent.displayName;
}

const CodexAccountsUsageSection: React.FC<{
  config: AgentDefaultConfig;
}> = ({ config }) => {
  const [accounts, setAccounts] = useState<AgentAccountUsageEntry[]>([]);
  const [loading, setLoading] = useState(true);
  const [fetchedAt, setFetchedAt] = useState(0);
  const [banner, setBanner] = useState<{
    tone: "info" | "success" | "error";
    text: string;
  } | null>(null);

  const [addOpen, setAddOpen] = useState(false);
  const [newLabel, setNewLabel] = useState("");
  const [adding, setAdding] = useState(false);
  const [switchingId, setSwitchingId] = useState<string | null>(null);
  const [removingId, setRemovingId] = useState<string | null>(null);
  const [loginStatus, setLoginStatus] = useState<CodexLoginStatus | null>(null);
  const [copiedUrl, setCopiedUrl] = useState(false);

  const profileSignature = `${config.activeAccountId ?? "default"}|${(config.accounts ?? [])
    .map((a) => `${a.id}:${a.label}`)
    .join(",")}`;

  const loadAccounts = useCallback(async (force: boolean) => {
    setLoading(true);
    try {
      const res = await novaApi.fetchAgentAccountsUsage("codex_cli", force);
      if (res.ok && res.accounts) {
        setAccounts(res.accounts);
        setFetchedAt(Date.now());
      } else if (res.error) {
        setBanner({ tone: "error", text: res.error });
      }
    } catch (err) {
      setBanner({
        tone: "error",
        text: err instanceof Error ? err.message : "Could not load Codex accounts.",
      });
    } finally {
      setLoading(false);
    }
  }, []);

  useEffect(() => {
    void loadAccounts(false);
  }, [loadAccounts, profileSignature]);

  // Poll Codex guided login while awaiting browser completion
  useEffect(() => {
    if (!loginStatus?.active) return;
    let cancelled = false;
    const id = window.setInterval(async () => {
      try {
        const res = await novaApi.getAgentAccountLoginStatus();
        if (cancelled || !res.ok || !res.status) return;
        setLoginStatus(res.status);
        if (!res.status.active) {
          if (res.status.phase === "completed") {
            setBanner({
              tone: "success",
              text: "Signed in to Codex account. Refreshing usage…",
            });
            invalidateAndRefreshAgentUsage("codex_cli");
            void loadAccounts(true);
          } else if (res.status.phase === "failed") {
            setBanner({
              tone: "error",
              text: res.status.message || "Codex sign-in did not complete.",
            });
          }
        }
      } catch {
        // transient poll hiccup
      }
    }, 1200);
    return () => {
      cancelled = true;
      window.clearInterval(id);
    };
  }, [loginStatus?.active, loadAccounts]);

  const startLoginFor = async (accountId: string) => {
    setBanner(null);
    setCopiedUrl(false);
    try {
      const res = await novaApi.startAgentAccountLogin("codex_cli", accountId);
      if (res.ok && res.status) {
        setLoginStatus(res.status);
        if (!res.status.active && res.status.phase === "completed") {
          invalidateAndRefreshAgentUsage("codex_cli");
          void loadAccounts(true);
        }
      } else {
        setBanner({ tone: "error", text: res.error || "Could not start Codex sign-in." });
      }
    } catch (err) {
      setBanner({
        tone: "error",
        text: err instanceof Error ? err.message : "Could not start Codex sign-in.",
      });
    }
  };

  const handleCreateAccount = async () => {
    const trimmed = newLabel.trim();
    if (!trimmed || adding) return;
    setAdding(true);
    setBanner(null);
    try {
      const res = await novaApi.addAgentAccount("codex_cli", trimmed);
      if (res.ok && res.profile) {
        setNewLabel("");
        setAddOpen(false);
        await startLoginFor(res.profile.id);
        void loadAccounts(true);
      } else {
        setBanner({ tone: "error", text: res.error || "Could not create account profile." });
      }
    } catch (err) {
      setBanner({
        tone: "error",
        text: err instanceof Error ? err.message : "Could not create account profile.",
      });
    } finally {
      setAdding(false);
    }
  };

  const handleSelectAccount = async (accountId: string) => {
    setSwitchingId(accountId);
    setBanner(null);
    try {
      const res = await novaApi.selectAgentAccount("codex_cli", accountId);
      if (res.ok) {
        invalidateAndRefreshAgentUsage("codex_cli");
        await loadAccounts(false);
      } else {
        setBanner({ tone: "error", text: res.error || "Could not switch Codex account." });
      }
    } catch (err) {
      setBanner({
        tone: "error",
        text: err instanceof Error ? err.message : "Could not switch Codex account.",
      });
    } finally {
      setSwitchingId(null);
    }
  };

  const handleRemoveAccount = async (entry: AgentAccountUsageEntry) => {
    if (entry.isDefault) return;
    setRemovingId(entry.id);
    setBanner(null);
    try {
      const res = await novaApi.removeAgentAccount("codex_cli", entry.id);
      if (res.ok) {
        invalidateAndRefreshAgentUsage("codex_cli");
        await loadAccounts(true);
      } else {
        setBanner({ tone: "error", text: res.error || "Could not remove Codex account." });
      }
    } catch (err) {
      setBanner({
        tone: "error",
        text: err instanceof Error ? err.message : "Could not remove Codex account.",
      });
    } finally {
      setRemovingId(null);
    }
  };

  const activeLoginLabel =
    accounts.find((a) => a.id === loginStatus?.accountId)?.label ??
    config.accounts?.find((a) => a.id === loginStatus?.accountId)?.label ??
    "Codex";

  return (
    <div className="agent-settings-usage agent-rail-usage-root">
      <div className="agent-rail-panel-head">
        <div>
          <h3>Accounts &amp; Quota</h3>
          <p className="agent-rail-panel-desc">
            {accounts.length > 0
              ? `${accounts.length} account${accounts.length === 1 ? "" : "s"}`
              : "Codex CLI profiles"}
            {fetchedAt > 0 && !loading ? ` · Updated ${formatFetchedAge(fetchedAt)}` : ""}
          </p>
        </div>
        <div className="agent-usage-head-actions">
          <button
            type="button"
            className="nova-btn nova-btn-ghost nova-btn-xs agent-account-action-btn"
            title="Add an isolated Codex CLI account profile"
            onClick={() => setAddOpen((v) => !v)}
          >
            <Plus size={12} />
            <span>Add account</span>
          </button>
          <div className="agent-action-group" role="group" aria-label="Codex usage actions">
            <button
              type="button"
              className="agent-action-group-btn"
              disabled={loading}
              title="Refresh usage quota across all Codex accounts"
              aria-label="Refresh Codex usage"
              onClick={() => void loadAccounts(true)}
            >
              <RefreshCw size={12} className={loading ? "spinning" : undefined} />
              <span>Refresh</span>
            </button>
          </div>
        </div>
      </div>

      {banner && (
        <div style={{ marginBottom: 10 }}>
          <StatusBanner
            tone={banner.tone}
            message={banner.text}
            onDismiss={() => setBanner(null)}
          />
        </div>
      )}

      {addOpen && (
        <div className="codex-add-account-form">
          <input
            className="nova-input"
            placeholder="Account label (e.g. Work, Personal 2)"
            value={newLabel}
            maxLength={32}
            onChange={(e) => setNewLabel(e.target.value)}
            onKeyDown={(e) => {
              if (e.key === "Enter" && newLabel.trim()) {
                void handleCreateAccount();
              } else if (e.key === "Escape") {
                setAddOpen(false);
              }
            }}
          />
          <button
            type="button"
            className="nova-btn nova-btn-primary nova-btn-xs"
            disabled={!newLabel.trim() || adding}
            onClick={() => void handleCreateAccount()}
          >
            <LogIn size={12} />
            <span>{adding ? "Creating…" : "Create & Sign in"}</span>
          </button>
          <button
            type="button"
            className="nova-btn nova-btn-ghost nova-btn-xs"
            onClick={() => {
              setAddOpen(false);
              setNewLabel("");
            }}
          >
            Cancel
          </button>
        </div>
      )}

      {loginStatus?.active && (
        <div className="agy-login-drawer" style={{ marginBottom: 10 }}>
          <div className="agy-login-drawer-head">
            <span className="agy-login-drawer-title">
              <RefreshCw size={12} className="spinning" />
              <strong>Waiting for ChatGPT sign-in ({activeLoginLabel})…</strong>
            </span>
            <div className="nova-btn-group">
              {loginStatus.authUrl && (
                <>
                  <button
                    type="button"
                    className="nova-btn nova-btn-ghost nova-btn-xs"
                    title="Copy URL to sign into a 2nd account in an Incognito or Work browser profile"
                    onClick={async () => {
                      if (!loginStatus.authUrl) return;
                      await novaApi.copyToClipboard(loginStatus.authUrl);
                      setCopiedUrl(true);
                      window.setTimeout(() => setCopiedUrl(false), 2000);
                    }}
                  >
                    {copiedUrl ? <Check size={11} /> : <Copy size={11} />}
                    <span>{copiedUrl ? "Copied" : "Copy link"}</span>
                  </button>
                  <button
                    type="button"
                    className="nova-btn nova-btn-ghost nova-btn-xs"
                    onClick={() => {
                      if (loginStatus.authUrl) void novaApi.openExternalUrl(loginStatus.authUrl);
                    }}
                  >
                    <ExternalLink size={11} />
                    <span>Open browser</span>
                  </button>
                </>
              )}
              <button
                type="button"
                className="nova-btn nova-btn-deny nova-btn-xs"
                onClick={async () => {
                  await novaApi.cancelAgentAccountLogin();
                  setLoginStatus(null);
                }}
              >
                Cancel
              </button>
            </div>
          </div>
          <span className="muted-note" style={{ fontSize: 11.5 }}>
            Complete sign-in in your browser. Tip: use <strong>Copy link</strong> in an Incognito or
            Work browser profile to sign into a different ChatGPT account.
          </span>
        </div>
      )}

      {loading && accounts.length === 0 ? (
        <div className="agent-usage-state">
          <RefreshCw size={12} className="spinning" />
          <span>Checking Codex accounts &amp; usage…</span>
        </div>
      ) : (
        <div className="codex-accounts-list">
          {accounts.map((entry) => (
            <div
              key={entry.id}
              className={`codex-account-card ${entry.isActive ? "is-active" : ""}`}
            >
              <div className="codex-account-head">
                <div className="codex-account-identity">
                  <strong>{entry.label}</strong>
                  {entry.isActive && <span className="agent-tab-default-pill">Active</span>}
                  {entry.planType && <span className="workspace-chip">{entry.planType}</span>}
                  {entry.email ? (
                    <span className="muted-note codex-account-email">{entry.email}</span>
                  ) : !entry.signedIn ? (
                    <span className="badge-warn">Not signed in</span>
                  ) : null}
                </div>

                <div className="nova-btn-group">
                  {!entry.signedIn ? (
                    <button
                      type="button"
                      className="nova-btn nova-btn-primary nova-btn-xs"
                      disabled={Boolean(loginStatus?.active)}
                      onClick={() => void startLoginFor(entry.id)}
                    >
                      <LogIn size={11} />
                      <span>Sign in</span>
                    </button>
                  ) : (
                    <>
                      {!entry.isActive && (
                        <button
                          type="button"
                          className="nova-btn nova-btn-ghost nova-btn-xs"
                          disabled={switchingId === entry.id}
                          onClick={() => void handleSelectAccount(entry.id)}
                        >
                          <span>{switchingId === entry.id ? "Switching…" : "Use account"}</span>
                        </button>
                      )}
                      <button
                        type="button"
                        className="nova-btn nova-btn-ghost nova-btn-xs"
                        title={`Re-authenticate ${entry.label} via codex login`}
                        aria-label={`Re-authenticate ${entry.label}`}
                        disabled={Boolean(loginStatus?.active)}
                        onClick={() => void startLoginFor(entry.id)}
                      >
                        <LogIn size={11} />
                        <span>Re-auth</span>
                      </button>
                    </>
                  )}
                  {!entry.isDefault && (
                    <button
                      type="button"
                      className="nova-btn nova-btn-ghost nova-btn-xs"
                      title={`Remove ${entry.label} profile`}
                      aria-label={`Remove ${entry.label}`}
                      disabled={removingId === entry.id}
                      onClick={() => void handleRemoveAccount(entry)}
                    >
                      <Trash2 size={11} />
                    </button>
                  )}
                </div>
              </div>

              {entry.signedIn ? (
                <AgentUsageWindowList
                  usage={entry.usage ?? null}
                  loading={false}
                  error={entry.error ?? null}
                  onRetry={() => void loadAccounts(true)}
                />
              ) : (
                <div className="codex-account-empty">
                  Not signed in yet — click <strong>Sign in</strong> to monitor quota and switch to
                  this account.
                </div>
              )}
            </div>
          ))}
        </div>
      )}
    </div>
  );
};

function computeLowestRemaining(usage: AgentUsageSnapshot | null): number | null {
  if (!usage?.windows?.length) return null;
  let lowest: number | null = null;
  for (const win of usage.windows) {
    const pct = Math.max(0, Math.min(100, Math.round(win.remainingPercent)));
    if (lowest === null || pct < lowest) lowest = pct;
  }
  return lowest;
}

const AgentRailSummaryBox: React.FC<{
  agent: AgentDescriptor;
  isDefault: boolean;
  onSetDefault: () => void;
  desktopApp?: AgyDesktopAppRailIntegration;
}> = ({ agent, isDefault, onSetDefault, desktopApp }) => {
  const cliFileName = agent.cliPath?.split(/[\\/]/).filter(Boolean).pop();
  const capabilityPills: string[] = [];
  if (agent.capabilities.persistentStream) capabilityPills.push("Warm ACP");
  if (agent.capabilities.resume) capabilityPills.push("Resume");
  if (agent.capabilities.imageAttachments) capabilityPills.push("Images");

  return (
    <div className="agent-rail-summary">
      <div className="agent-rail-summary-status">
        <span
          className={`agent-tab-status-dot ${agent.available ? "is-ok" : "is-warn"}`}
          aria-hidden="true"
        />
        <span className={`agent-rail-summary-title ${!agent.available ? "is-warn" : "is-ok"}`}>
          {!agent.available ? "Not Found" : agent.accountTier || "Detected"}
        </span>
      </div>

      {desktopApp ? (
        <div className="agent-rail-surface-rows">
          <div className="agent-rail-surface-row" title={agent.cliPath || undefined}>
            <span className="agent-rail-surface-name is-mono">
              <Terminal size={12} />
              <span>{cliFileName || agent.shortName}</span>
            </span>
            <span className="agent-rail-surface-val">
              {agent.cliVersion ? `v${agent.cliVersion}` : agent.available ? "Ready" : "Missing"}
            </span>
          </div>
          <div className="agent-rail-surface-row" title={`Hooks file: ${desktopApp.hooksJsonPath}`}>
            <span className="agent-rail-surface-name">
              <Monitor size={12} />
              <span>App Hooks</span>
            </span>
            <span
              className={`agent-rail-surface-val ${desktopApp.hooksInstalled ? "is-ok" : "is-warn"}`}
            >
              {desktopApp.hooksInstalled && (
                <span className="agent-rail-mini-dot is-ok" aria-hidden="true" />
              )}
              <span>{desktopApp.hooksInstalled ? "Active" : "Off"}</span>
            </span>
          </div>
        </div>
      ) : (
        <>
          {(cliFileName || agent.cliVersion) && (
            <div className="agent-rail-surface-rows">
              <div className="agent-rail-surface-row" title={agent.cliPath || undefined}>
                <span className="agent-rail-surface-name is-mono">
                  <Terminal size={12} />
                  <span>{cliFileName || agent.shortName}</span>
                </span>
                {agent.cliVersion && (
                  <span className="agent-rail-surface-val">v{agent.cliVersion}</span>
                )}
              </div>
            </div>
          )}

          {capabilityPills.length > 0 && (
            <div className="agent-rail-summary-caps">{capabilityPills.join(" · ")}</div>
          )}
        </>
      )}

      <div className="agent-rail-summary-controls">
        <button
          type="button"
          className={`agent-rail-default-btn ${isDefault ? "is-default" : ""}`}
          disabled={isDefault || !agent.available}
          aria-pressed={isDefault}
          title={
            isDefault
              ? `${agent.displayName} is the default agent for new chats`
              : !agent.available
                ? "Install CLI to set as default"
                : `Use ${agent.displayName} as default for new chats`
          }
          onClick={onSetDefault}
        >
          <Star size={12} fill={isDefault ? "currentColor" : "none"} />
          <span>{isDefault ? "Default agent" : "Set as default"}</span>
        </button>
      </div>
    </div>
  );
};

const AgentDefaultsPanel: React.FC<{
  agent: AgentDescriptor;
  config: AgentDefaultConfig;
  onUpdateConfig: (patch: Partial<AgentDefaultConfig>) => void;
  includeShowInIsland?: boolean;
}> = ({ agent, config, onUpdateConfig, includeShowInIsland = false }) => {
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
    : "Not used yet";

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
      <div className="agent-rail-panel-head">
        <div>
          <h3>{includeShowInIsland ? "CLI Chat Defaults" : "Chat Defaults"}</h3>
          <p className="agent-rail-panel-desc">
            Configure how new {agent.displayName} conversations start from NOVA Island.
          </p>
        </div>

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
        <div className="agent-rail-field">
          <div className="agent-rail-field-head">
            <span className="agent-rail-field-label">Model strategy</span>
            {config.defaultModelMode === "last_used" && (
              <span className="agent-rail-field-hint">
                Last used: <strong>{rememberedLabel}</strong>
              </span>
            )}
          </div>
          <div
            className="agent-seg-bar"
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

        {config.defaultModelMode === "pinned" && (
          <div className={hasReasoningEffort ? "agent-rail-pair" : "agent-rail-single"}>
            <div className="agent-rail-field">
              <div className="agent-rail-field-head">
                <span className="agent-rail-field-label">Pinned model</span>
              </div>
              <NovaSelect
                className="agent-rail-select"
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

            {hasReasoningEffort && pinnedModelOpt && (
              <div className="agent-rail-field">
                <div className="agent-rail-field-head">
                  <span className="agent-rail-field-label">Reasoning effort</span>
                </div>
                <NovaSelect
                  className="agent-rail-select"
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
            )}
          </div>
        )}

        {(hasPermissionPresets || hasCustomAgents) && (
          <div
            className={
              hasPermissionPresets && hasCustomAgents ? "agent-rail-pair" : "agent-rail-single"
            }
          >
            {hasPermissionPresets && (
              <div className="agent-rail-field">
                <div className="agent-rail-field-head">
                  <span className="agent-rail-field-label">Permission mode</span>
                </div>
                <NovaSelect
                  className="agent-rail-select"
                  ariaLabel={`${agent.displayName} permission mode`}
                  value={effectiveDefaultPermission}
                  options={agent.permissionPresets.map((preset) => ({
                    value: preset.id,
                    label: preset.label,
                  }))}
                  onChange={(next) => onUpdateConfig({ defaultPermission: next })}
                />
              </div>
            )}

            {hasCustomAgents && (
              <div className="agent-rail-field">
                <div className="agent-rail-field-head">
                  <span className="agent-rail-field-label">Custom agent</span>
                </div>
                <NovaSelect
                  className="agent-rail-select"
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
            )}
          </div>
        )}

        {agent.id === "agy" && (
          <div className="agent-rail-switch-row">
            <div>
              <div className="agent-rail-field-label">Sandbox new AGY chats</div>
              <div className="agent-rail-switch-desc">
                Isolate terminal commands and file edits inside the AGY sandbox.
              </div>
            </div>
            <NovaSwitch
              ariaLabel="Enable terminal sandbox by default"
              checked={Boolean(config.sandboxEnabled)}
              onChange={(checked) => onUpdateConfig({ sandboxEnabled: checked })}
            />
          </div>
        )}
      </div>
    </section>
  );
};

const AgentQuotaPanel: React.FC<{
  agent: AgentDescriptor;
  usage: AgentUsageSnapshot | null;
  fetchedAt: number;
  loading: boolean;
  error: string | null;
  onRefresh: () => void;
  agyAdmin?: AgyAdminHeaderActions;
}> = ({ agent, usage, fetchedAt, loading, error, onRefresh, agyAdmin }) => {
  const isAgy = agent.id === "agy";
  const ledger = useAgyAccountLedger();
  const [addingAccount, setAddingAccount] = useState(false);
  const [newAccountLabel, setNewAccountLabel] = useState("");
  const [editingSlotId, setEditingSlotId] = useState<string | null>(null);
  const [editingLabel, setEditingLabel] = useState("");

  const activeSlot = useMemo(
    () => ledger.slots.find((s) => s.id === ledger.activeSlotId) ?? ledger.slots[0],
    [ledger]
  );
  const otherSlots = useMemo(
    () => ledger.slots.filter((s) => s.id !== ledger.activeSlotId),
    [ledger]
  );

  const commitRename = (slotId: string) => {
    const clean = editingLabel.trim();
    if (clean) {
      renameAgyAccountSlot(slotId, clean);
    }
    setEditingSlotId(null);
    setEditingLabel("");
  };

  const handleCreateAccount = (andSignIn: boolean) => {
    const { created } = addAgyAccountSlot(newAccountLabel);
    setNewAccountLabel("");
    setAddingAccount(false);
    if (andSignIn && agyAdmin) {
      agyAdmin.onStartSwitchAccount(created.id);
    } else {
      agyAdmin?.onNotify?.(
        "info",
        `Added "${created.label}". Click "Switch to" when ready to capture its usage.`
      );
    }
  };

  return (
    <section className="agent-rail-panel agent-panel-enter" role="tabpanel">
      <div className="agent-rail-panel-head">
        <div className="agent-quota-title-col">
          <div className="agent-quota-title-row">
            <h3>Quota &amp; Account</h3>
            {isAgy && activeSlot && (
              editingSlotId === activeSlot.id ? (
                <input
                  type="text"
                  className="nova-input agy-slot-inline-input"
                  autoFocus
                  maxLength={40}
                  value={editingLabel}
                  onChange={(e) => setEditingLabel(e.target.value)}
                  onBlur={() => commitRename(activeSlot.id)}
                  onKeyDown={(e) => {
                    if (e.key === "Enter") commitRename(activeSlot.id);
                    if (e.key === "Escape") {
                      setEditingSlotId(null);
                      setEditingLabel("");
                    }
                  }}
                />
              ) : (
                <button
                  type="button"
                  className="agy-active-slot-pill"
                  title="Click to rename current account label"
                  onClick={() => {
                    setEditingSlotId(activeSlot.id);
                    setEditingLabel(activeSlot.label);
                  }}
                >
                  <span className="agent-rail-mini-dot is-ok" aria-hidden="true" />
                  <span>{activeSlot.label}</span>
                  <Pencil size={10} />
                </button>
              )
            )}
          </div>
          <p className="agent-rail-panel-desc">
            {agent.accountTier || agent.displayName}
            {fetchedAt > 0 && !loading ? ` · Updated ${formatFetchedAge(fetchedAt)}` : ""}
          </p>
        </div>

        <div className="agent-usage-head-actions">
          {isAgy && agyAdmin && (
            <button
              type="button"
              className="nova-btn nova-btn-ghost nova-btn-xs agent-account-action-btn"
              disabled={agyAdmin.loginPhase !== "idle" || !agyAdmin.cliAvailable}
              title="Sign in or switch Google account via official agy acp --login"
              onClick={() => agyAdmin.onStartSwitchAccount()}
            >
              <LogIn size={12} />
              <span>{agyAdmin.loginPhase === "starting" ? "Opening…" : "Switch account"}</span>
            </button>
          )}

          <div
            className="agent-action-group"
            role="group"
            aria-label={`${agent.shortName} maintenance and refresh actions`}
          >
            {isAgy && agyAdmin && (
              <>
                <button
                  type="button"
                  className="agent-action-group-btn"
                  disabled={agyAdmin.resettingWorkers || !agyAdmin.cliAvailable}
                  title="Reload idle warm agy acp workers so account or MCP changes apply immediately"
                  onClick={agyAdmin.onResetWorkers}
                >
                  <RotateCcw
                    size={12}
                    className={agyAdmin.resettingWorkers ? "spinning" : undefined}
                  />
                  <span>Reload</span>
                </button>
                <button
                  type="button"
                  className="agent-action-group-btn"
                  disabled={agyAdmin.updatingCli || !agyAdmin.cliAvailable}
                  title="Check for Antigravity CLI updates"
                  onClick={agyAdmin.onRunUpdate}
                >
                  <ArrowUpCircle size={12} />
                  <span>{agyAdmin.updatingCli ? "Checking…" : "Update"}</span>
                </button>
              </>
            )}
            <button
              type="button"
              className="agent-action-group-btn"
              disabled={loading}
              title={`Refresh ${agent.shortName} usage quota now`}
              aria-label={`Refresh ${agent.shortName} usage`}
              onClick={onRefresh}
            >
              <RefreshCw size={12} className={loading ? "spinning" : undefined} />
              <span>Refresh</span>
            </button>
          </div>
        </div>
      </div>

      {agyAdmin?.loginDrawer && <div className="agent-rail-drawer-wrap">{agyAdmin.loginDrawer}</div>}

      <div className="agent-settings-usage agent-rail-usage-body">
        <AgentUsageWindowList usage={usage} loading={loading} error={error} onRetry={onRefresh} />
      </div>

      {isAgy && (
        <div className="agy-saved-accounts-section">
          <div className="agy-saved-accounts-head">
            <div>
              <span className="agy-saved-accounts-title">
                Other accounts{otherSlots.length > 0 ? ` (${otherSlots.length})` : ""}
              </span>
              {otherSlots.length === 0 && !addingAccount && (
                <p className="agy-saved-accounts-hint">
                  Track multiple Google accounts — NOVA saves each account&apos;s latest quota snapshot and reset countdowns when you switch.
                </p>
              )}
            </div>
            {!addingAccount && (
              <button
                type="button"
                className="nova-btn nova-btn-ghost nova-btn-xs"
                onClick={() => {
                  setNewAccountLabel(`Account ${ledger.slots.length + 1}`);
                  setAddingAccount(true);
                }}
              >
                <Plus size={12} />
                <span>Add account</span>
              </button>
            )}
          </div>

          {addingAccount && (
            <div className="agy-add-account-bar">
              <input
                type="text"
                className="nova-input"
                autoFocus
                maxLength={40}
                placeholder="Account label (e.g. Work, Personal, Alt)"
                value={newAccountLabel}
                onChange={(e) => setNewAccountLabel(e.target.value)}
                onKeyDown={(e) => {
                  if (e.key === "Enter") handleCreateAccount(true);
                  if (e.key === "Escape") {
                    setAddingAccount(false);
                    setNewAccountLabel("");
                  }
                }}
              />
              {agyAdmin && (
                <button
                  type="button"
                  className="nova-btn nova-btn-primary nova-btn-xs"
                  disabled={agyAdmin.loginPhase !== "idle" || !agyAdmin.cliAvailable}
                  onClick={() => handleCreateAccount(true)}
                >
                  <LogIn size={11} />
                  <span>Add &amp; sign in</span>
                </button>
              )}
              <button
                type="button"
                className="nova-btn nova-btn-ghost nova-btn-xs"
                onClick={() => handleCreateAccount(false)}
              >
                Save slot
              </button>
              <button
                type="button"
                className="nova-btn nova-btn-ghost nova-btn-xs"
                onClick={() => {
                  setAddingAccount(false);
                  setNewAccountLabel("");
                }}
              >
                Cancel
              </button>
            </div>
          )}

          {otherSlots.length > 0 && (
            <div className="agy-saved-accounts-list">
              {otherSlots.map((slot) => (
                <div key={slot.id} className="agy-saved-account-card">
                  <div className="agy-saved-account-top">
                    <div className="agy-saved-account-identity">
                      {editingSlotId === slot.id ? (
                        <input
                          type="text"
                          className="nova-input agy-slot-inline-input"
                          autoFocus
                          maxLength={40}
                          value={editingLabel}
                          onChange={(e) => setEditingLabel(e.target.value)}
                          onBlur={() => commitRename(slot.id)}
                          onKeyDown={(e) => {
                            if (e.key === "Enter") commitRename(slot.id);
                            if (e.key === "Escape") {
                              setEditingSlotId(null);
                              setEditingLabel("");
                            }
                          }}
                        />
                      ) : (
                        <strong className="agy-saved-account-name">{slot.label}</strong>
                      )}
                      <span className="agy-saved-account-meta">
                        {slot.tier ? `${slot.tier} · ` : ""}
                        {slot.capturedAt > 0
                          ? `Last synced ${formatSnapshotAge(slot.capturedAt)}`
                          : "Not synced yet"}
                      </span>
                    </div>

                    <div className="agy-saved-account-actions">
                      {agyAdmin && (
                        <button
                          type="button"
                          className="nova-btn nova-btn-ghost nova-btn-xs"
                          disabled={agyAdmin.loginPhase !== "idle" || !agyAdmin.cliAvailable}
                          title={`Sign in to "${slot.label}" via official Google OAuth`}
                          onClick={() => agyAdmin.onStartSwitchAccount(slot.id)}
                        >
                          <LogIn size={11} />
                          <span>Switch to</span>
                        </button>
                      )}
                      <button
                        type="button"
                        className="nova-btn nova-btn-ghost nova-btn-xs"
                        title={`Bind the current AGY CLI login to "${slot.label}" and refresh usage`}
                        onClick={() => {
                          setActiveAgyAccountSlot(slot.id);
                          invalidateAndRefreshAgentUsage("agy");
                          agyAdmin?.onNotify?.(
                            "success",
                            `Active account set to "${slot.label}". Refreshing live usage…`
                          );
                        }}
                      >
                        <Check size={11} />
                        <span>Set active</span>
                      </button>
                      <button
                        type="button"
                        className="agy-saved-account-icon-btn"
                        title={`Rename "${slot.label}"`}
                        aria-label={`Rename ${slot.label}`}
                        onClick={() => {
                          setEditingSlotId(slot.id);
                          setEditingLabel(slot.label);
                        }}
                      >
                        <Pencil size={11} />
                      </button>
                      <button
                        type="button"
                        className="agy-saved-account-icon-btn is-danger"
                        title={`Remove "${slot.label}"`}
                        aria-label={`Remove ${slot.label}`}
                        onClick={() => {
                          removeAgyAccountSlot(slot.id);
                          agyAdmin?.onNotify?.("info", `Removed saved account "${slot.label}".`);
                        }}
                      >
                        <Trash2 size={11} />
                      </button>
                    </div>
                  </div>

                  {slot.usage && slot.usage.windows.length > 0 ? (
                    <div className="agent-settings-usage agy-saved-account-usage">
                      <AgentUsageWindowList
                        usage={slot.usage}
                        loading={false}
                        error={null}
                        onRetry={() => {}}
                        isSnapshot
                      />
                    </div>
                  ) : (
                    <div className="agy-saved-account-empty">
                      No snapshot yet — click <strong>Switch to</strong> to sign in and capture this account&apos;s quota.
                    </div>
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

  useEffect(() => {
    if (agent.id === "agy" && usage && fetchedAt > 0) {
      syncActiveAgyAccountUsage(usage, fetchedAt, agent.accountTier);
    }
  }, [agent.id, agent.accountTier, usage, fetchedAt]);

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
      embedded
      desktopApp={desktopApp}
      focusRequest={focusRequest}
      quotaBadge={quotaBadge}
      renderRailHeader={() => (
        <AgentRailSummaryBox
          agent={agent}
          isDefault={isDefault}
          onSetDefault={onSetDefault}
          desktopApp={desktopApp}
        />
      )}
      renderDefaultsTab={() => (
        <AgentDefaultsPanel
          agent={agent}
          config={config}
          onUpdateConfig={onUpdateConfig}
          includeShowInIsland={Boolean(desktopApp)}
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
  const [section, setSection] = useState<"defaults" | "quota">("defaults");
  const showQuotaTab = agent.capabilities.usageTracking && agent.available;
  const { usage, fetchedAt, loading, error, refresh } = useAgentUsage(agent.id, {
    autoFetch: showQuotaTab,
  });
  const lowestRemaining = useMemo(() => computeLowestRemaining(usage), [usage]);

  const activeSection = !showQuotaTab && section === "quota" ? "defaults" : section;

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
          className="agent-rail-nav"
          role="tablist"
          aria-orientation="vertical"
          aria-label={`${agent.displayName} sections`}
        >
          <button
            type="button"
            role="tab"
            aria-selected={activeSection === "defaults"}
            className={`agent-rail-nav-btn ${activeSection === "defaults" ? "is-active" : ""}`}
            onClick={() => setSection("defaults")}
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
              onClick={() => setSection("quota")}
            >
              <span className="agent-rail-nav-label">
                <Gauge size={14} />
                <span>{agent.id === "codex_cli" ? "Accounts & Quota" : "Quota"}</span>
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
        </nav>
      </aside>

      <div className="agent-rail-content">
        {activeSection === "defaults" ? (
          <AgentDefaultsPanel agent={agent} config={config} onUpdateConfig={onUpdateConfig} />
        ) : agent.id === "codex_cli" ? (
          <section className="agent-rail-panel agent-panel-enter" role="tabpanel">
            <CodexAccountsUsageSection config={config} />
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
      </div>
    </div>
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

  useEffect(() => {
    if (focusAgent?.id) {
      setSelectedAgentId(focusAgent.id);
    }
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
    setSelectedAgentId(target.id);
    tabButtonRefs.current[target.id]?.focus();
  };

  if (!activeAgent) return null;

  return (
    <div className="hub-section">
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
                onClick={() => setSelectedAgentId(agent.id)}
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

      {activeAgent.id === "agy" ? (
        <AgyAgentRailView
          key={activeAgent.id}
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
      ) : (
        <StandardAgentRailView
          key={activeAgent.id}
          agent={activeAgent}
          config={getAgentConfig(snapshot, activeAgent.id)}
          isDefault={activeAgent.id === effectiveDefaultId}
          onSetDefault={() => setDefaultAgent(activeAgent.id)}
          onUpdateConfig={(patch) => updateAgentConfig(activeAgent.id, patch)}
        />
      )}
    </div>
  );
};
