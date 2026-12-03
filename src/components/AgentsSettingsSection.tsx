import React, { useCallback, useEffect, useLayoutEffect, useMemo, useRef, useState } from "react";
import {
  AlertTriangle,
  ArrowUpCircle,
  Check,
  ChevronDown,
  Compass,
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
  Zap,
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
  formatEffortShort,
  formatModelTriggerLabel,
  getAgentConfig,
  getAgentDescriptors,
  joinRoleSlug,
  normalizeAgentPermissionPreset,
  resolveDefaultAgentProvider,
  splitRoleSlug,
} from "../agents/registry";
import { invalidateAndRefreshAgentUsage, useAgentUsage } from "../agents/usageCache";
import {
  computeSlotLowestRemaining,
  formatSnapshotAge,
  removeAgyAccountSlot,
  renameAgyAccountSlot,
  resolvePendingExternalAgySwitch,
  setActiveAgyAccountSlot,
  syncActiveAgyAccountUsage,
  useAgyAccountLedger,
  usePendingExternalAgySwitch,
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
            placeholder="Account label"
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
  agyAdmin?: AgyAdminHeaderActions;
}> = ({ agent, isDefault, onSetDefault, desktopApp, agyAdmin }) => {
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

        {agyAdmin && (
          <div
            className="agent-rail-cli-actions"
            role="group"
            aria-label="Antigravity CLI maintenance"
          >
            <button
              type="button"
              className="agent-rail-cli-action-btn"
              disabled={agyAdmin.resettingWorkers || !agyAdmin.cliAvailable}
              title="Restart idle warm agy CLI workers so account, plugin, or MCP changes apply immediately"
              onClick={agyAdmin.onResetWorkers}
            >
              <RotateCcw
                size={11}
                className={agyAdmin.resettingWorkers ? "spinning" : undefined}
              />
              <span>Restart</span>
            </button>
            <button
              type="button"
              className="agent-rail-cli-action-btn"
              disabled={agyAdmin.updatingCli || !agyAdmin.cliAvailable}
              title="Check for and install Antigravity CLI updates"
              onClick={agyAdmin.onRunUpdate}
            >
              <ArrowUpCircle size={11} />
              <span>{agyAdmin.updatingCli ? "Checking…" : "Update"}</span>
            </button>
          </div>
        )}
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

        {serviceTierOptions.length > 0 && (
          <div className="agent-rail-field">
            <div className="agent-rail-field-head">
              <span className="agent-rail-field-label">Performance tier</span>
              <span className="agent-rail-field-hint">
                {config.defaultServiceTier
                  ? serviceTierOptions.find((t) => t.id === config.defaultServiceTier)
                      ?.description || config.defaultServiceTier
                  : "Standard speed"}
              </span>
            </div>
            <div
              className="agent-seg-bar"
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
        )}

        {orchMeta && activePlannerPair && activeExecutorPair && activePlannerRole && activeExecutorRole && (
          <div className="agy-section-card" style={{ marginTop: 4 }}>
            <div className="agent-rail-field-head" style={{ marginBottom: 10 }}>
              <span className="agent-rail-field-label">Orchestrator roles</span>
              <span className="agent-rail-field-hint">
                Synced with CLI <code>settings.json</code>
              </span>
            </div>

            <div className="orch-settings-grid">
              <div className="orch-settings-role">
                <div className="orch-role-head">
                  <span className="orch-role-tag">
                    <Compass size={12} />
                    <span>Planner</span>
                  </span>
                  <span className="orch-role-desc">Plans &amp; reviews</span>
                </div>
                <NovaSelect
                  className="agent-rail-select"
                  ariaLabel="Orchestrator planner model"
                  value={activePlannerPair.baseId}
                  options={orchMeta.planners.map((p) => ({
                    value: p.id,
                    label: p.name,
                  }))}
                  onChange={(nextId) => {
                    const role = orchMeta.planners.find((p) => p.id === nextId);
                    const nextEff =
                      role?.supportedEfforts.includes(activePlannerPair.effort)
                        ? activePlannerPair.effort
                        : role?.defaultEffort || role?.supportedEfforts[0] || "";
                    updateOrchestratorRoles(joinRoleSlug(nextId, nextEff), undefined);
                  }}
                />
                <div
                  className="orch-effort-track"
                  role="radiogroup"
                  aria-label="Orchestrator planner effort"
                >
                  {activePlannerRole.supportedEfforts.map((eff) => {
                    const active = activePlannerPair.effort === eff;
                    return (
                      <button
                        key={eff}
                        type="button"
                        role="radio"
                        aria-checked={active}
                        className={`orch-effort-seg ${active ? "is-active" : ""}`}
                        onClick={() =>
                          updateOrchestratorRoles(
                            joinRoleSlug(activePlannerRole.id, eff),
                            undefined
                          )
                        }
                      >
                        {formatEffortShort(eff)}
                      </button>
                    );
                  })}
                </div>
              </div>

              <div className="orch-settings-role">
                <div className="orch-role-head">
                  <span className="orch-role-tag">
                    <Zap size={12} />
                    <span>Executor</span>
                  </span>
                  <span className="orch-role-desc">Writes &amp; runs</span>
                </div>
                <NovaSelect
                  className="agent-rail-select"
                  ariaLabel="Orchestrator executor model"
                  value={activeExecutorPair.baseId}
                  options={orchMeta.executors.map((ex) => ({
                    value: ex.id,
                    label: ex.name,
                  }))}
                  onChange={(nextId) => {
                    const role = orchMeta.executors.find((ex) => ex.id === nextId);
                    const nextEff =
                      role?.supportedEfforts.includes(activeExecutorPair.effort)
                        ? activeExecutorPair.effort
                        : role?.defaultEffort || role?.supportedEfforts[0] || "";
                    updateOrchestratorRoles(undefined, joinRoleSlug(nextId, nextEff));
                  }}
                />
                <div
                  className="orch-effort-track"
                  role="radiogroup"
                  aria-label="Orchestrator executor effort"
                >
                  {activeExecutorRole.supportedEfforts.map((eff) => {
                    const active = activeExecutorPair.effort === eff;
                    return (
                      <button
                        key={eff}
                        type="button"
                        role="radio"
                        aria-checked={active}
                        className={`orch-effort-seg ${active ? "is-active" : ""}`}
                        onClick={() =>
                          updateOrchestratorRoles(
                            undefined,
                            joinRoleSlug(activeExecutorRole.id, eff)
                          )
                        }
                      >
                        {formatEffortShort(eff)}
                      </button>
                    );
                  })}
                </div>
              </div>
            </div>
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
  const pendingExternalSwitch = usePendingExternalAgySwitch();
  const [editingSlotId, setEditingSlotId] = useState<string | null>(null);
  const [editingLabel, setEditingLabel] = useState("");
  const [labelMenuOpen, setLabelMenuOpen] = useState(false);
  const [addingExternalAccount, setAddingExternalAccount] = useState(false);
  const [newExternalLabel, setNewExternalLabel] = useState("");
  const activePillWrapRef = useRef<HTMLDivElement | null>(null);

  useEffect(() => {
    if (!labelMenuOpen) return;
    const onPointerDown = (ev: MouseEvent) => {
      if (
        activePillWrapRef.current &&
        !activePillWrapRef.current.contains(ev.target as Node)
      ) {
        setLabelMenuOpen(false);
      }
    };
    const onKeyDown = (ev: KeyboardEvent) => {
      if (ev.key === "Escape") setLabelMenuOpen(false);
    };
    window.addEventListener("mousedown", onPointerDown);
    window.addEventListener("keydown", onKeyDown);
    return () => {
      window.removeEventListener("mousedown", onPointerDown);
      window.removeEventListener("keydown", onKeyDown);
    };
  }, [labelMenuOpen]);

  const activeSlot = useMemo(
    () => ledger.slots.find((s) => s.id === ledger.activeSlotId) ?? ledger.slots[0],
    [ledger]
  );
  const otherSlots = useMemo(
    () =>
      ledger.slots
        .filter((s) => s.id !== ledger.activeSlotId)
        .sort((a, b) => (b.capturedAt || 0) - (a.capturedAt || 0)),
    [ledger]
  );

  const activeExternalMismatch =
    isAgy &&
    activeSlot &&
    pendingExternalSwitch &&
    pendingExternalSwitch.previousSlotId === activeSlot.id
      ? pendingExternalSwitch
      : null;

  const preservedPreviousSummary = useMemo(
    () => (activeExternalMismatch && activeSlot ? computeSlotLowestRemaining(activeSlot, false) : null),
    [activeExternalMismatch, activeSlot]
  );

  const commitRename = (slotId: string) => {
    const clean = editingLabel.trim();
    if (clean) {
      renameAgyAccountSlot(slotId, clean);
    }
    setEditingSlotId(null);
    setEditingLabel("");
  };

  const handleMarkSlotActive = (slotId: string) => {
    const res = setActiveAgyAccountSlot(slotId, usage, agent.accountTier, fetchedAt);
    setAddingExternalAccount(false);
    setNewExternalLabel("");
    void novaApi.resetAgyWorkers().catch(() => {});
    agyAdmin?.onNotify?.(
      "success",
      res.archivedLabel
        ? `Active account set to ${res.activeSlot.label}. Saved ${res.archivedLabel} under Other accounts.`
        : `Active account set to ${res.activeSlot.label}.`
    );
  };

  const handleConfirmSameExternal = () => {
    const res = resolvePendingExternalAgySwitch(
      { kind: "same" },
      { usage, tier: agent.accountTier, fetchedAt }
    );
    setAddingExternalAccount(false);
    setNewExternalLabel("");
    agyAdmin?.onNotify?.("info", `Updated ${res.activeSlot.label} with current live quota.`);
  };

  const handleSaveNewExternal = () => {
    const clean = newExternalLabel.trim();
    const label = clean || `Account ${ledger.slots.length + 1}`;
    const res = resolvePendingExternalAgySwitch(
      { kind: "new", label },
      { usage, tier: agent.accountTier, fetchedAt }
    );
    setAddingExternalAccount(false);
    setNewExternalLabel("");
    void novaApi.resetAgyWorkers().catch(() => {});
    agyAdmin?.onNotify?.(
      "success",
      res.archivedLabel
        ? `Saved ${res.activeSlot.label} as active. Kept ${res.archivedLabel} under Other accounts.`
        : `Saved ${res.activeSlot.label} as active.`
    );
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
                <div className="agy-active-slot-wrap" ref={activePillWrapRef}>
                  <button
                    type="button"
                    className={`agy-active-slot-pill ${labelMenuOpen ? "is-open" : ""}`}
                    aria-expanded={otherSlots.length > 0 ? labelMenuOpen : undefined}
                    title={
                      otherSlots.length > 0
                        ? "Rename or match current session account label"
                        : "Click to rename current account label"
                    }
                    onClick={() => {
                      if (otherSlots.length === 0) {
                        setEditingSlotId(activeSlot.id);
                        setEditingLabel(activeSlot.label);
                      } else {
                        setLabelMenuOpen((prev) => !prev);
                      }
                    }}
                  >
                    <span
                      className={`agent-rail-mini-dot ${activeExternalMismatch ? "is-warn" : "is-ok"}`}
                      aria-hidden="true"
                    />
                    <span>{activeSlot.label}</span>
                    {otherSlots.length > 0 ? <ChevronDown size={11} /> : <Pencil size={10} />}
                  </button>

                  {labelMenuOpen && otherSlots.length > 0 && (
                    <div className="agy-active-slot-menu" role="menu">
                      <button
                        type="button"
                        className="agy-active-slot-menu-item"
                        role="menuitem"
                        onClick={() => {
                          setLabelMenuOpen(false);
                          setEditingSlotId(activeSlot.id);
                          setEditingLabel(activeSlot.label);
                        }}
                      >
                        <Pencil size={11} />
                        <span>Rename “{activeSlot.label}”…</span>
                      </button>

                      <div className="agy-active-slot-menu-sep" />
                      <div className="agy-active-slot-menu-head">Label doesn’t match?</div>
                      {otherSlots.map((slot) => (
                        <button
                          key={slot.id}
                          type="button"
                          className="agy-active-slot-menu-item"
                          role="menuitem"
                          onClick={() => {
                            setLabelMenuOpen(false);
                            handleMarkSlotActive(slot.id);
                          }}
                        >
                          <Check size={11} />
                          <span>Switch label to {slot.label}</span>
                        </button>
                      ))}
                    </div>
                  )}
                </div>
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

          <button
            type="button"
            className="nova-btn nova-btn-ghost nova-btn-xs agent-account-action-btn"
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

      {activeExternalMismatch && activeSlot && (
        <div className="agy-ext-switch-banner" role="alert">
          <div className="agy-ext-switch-head">
            <AlertTriangle size={14} className="agy-ext-switch-ico" aria-hidden="true" />
            <div className="agy-ext-switch-copy">
              <strong>Account switched outside NOVA?</strong>
              <p>
                {activeExternalMismatch.comparison.reason
                  ? `${activeExternalMismatch.comparison.reason}. `
                  : "Live quota changed unexpectedly. "}
                {activeSlot.label}
                {preservedPreviousSummary?.lowest !== null && preservedPreviousSummary
                  ? ` (${preservedPreviousSummary.lowest}% left)`
                  : ""}{" "}
                is preserved so its snapshot isn’t lost. Which account is signed into Antigravity now?
              </p>
            </div>
          </div>

          <div className="agy-ext-switch-actions">
            {otherSlots.map((slot) => {
              const isMatch = activeExternalMismatch.comparison.matchedOtherSlotId === slot.id;
              return (
                <button
                  key={slot.id}
                  type="button"
                  className={`nova-btn nova-btn-xs ${isMatch ? "nova-btn-primary" : "nova-btn-ghost"}`}
                  onClick={() => handleMarkSlotActive(slot.id)}
                >
                  <Check size={11} />
                  <span>{slot.label}</span>
                </button>
              );
            })}

            {!addingExternalAccount && (
              <button
                type="button"
                className="nova-btn nova-btn-ghost nova-btn-xs"
                onClick={() => setAddingExternalAccount(true)}
              >
                <Plus size={11} />
                <span>New account</span>
              </button>
            )}

            <button
              type="button"
              className="nova-btn nova-btn-ghost nova-btn-xs agy-ext-switch-same-btn"
              onClick={handleConfirmSameExternal}
            >
              <span>Still {activeSlot.label}</span>
            </button>
          </div>

          {addingExternalAccount && (
            <div className="agy-ext-switch-new-row">
              <input
                type="text"
                className="nova-input"
                autoFocus
                maxLength={40}
                placeholder="Email or account label"
                value={newExternalLabel}
                onChange={(e) => setNewExternalLabel(e.target.value)}
                onKeyDown={(e) => {
                  if (e.key === "Enter") handleSaveNewExternal();
                  if (e.key === "Escape") {
                    setAddingExternalAccount(false);
                    setNewExternalLabel("");
                  }
                }}
              />
              <button
                type="button"
                className="nova-btn nova-btn-primary nova-btn-xs"
                onClick={handleSaveNewExternal}
              >
                Save active
              </button>
              <button
                type="button"
                className="nova-btn nova-btn-ghost nova-btn-xs"
                onClick={() => {
                  setAddingExternalAccount(false);
                  setNewExternalLabel("");
                }}
              >
                Cancel
              </button>
            </div>
          )}
        </div>
      )}

      <div className="agent-settings-usage agent-rail-usage-body">
        <AgentUsageWindowList usage={usage} loading={loading} error={error} onRetry={onRefresh} />
      </div>

      {isAgy && otherSlots.length > 0 && (
        <div className="agy-saved-accounts-section">
          <div className="agy-saved-accounts-head">
            <span className="agy-saved-accounts-title">
              Other accounts ({otherSlots.length})
            </span>
            <span className="agy-saved-accounts-subtitle">
              Last checked before switching
            </span>
          </div>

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
                        ? `Checked ${formatSnapshotAge(slot.capturedAt)}`
                        : "Not checked yet"}
                    </span>
                  </div>

                  <div className="agy-saved-account-actions">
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
                      title={`Remove "${slot.label}" snapshot`}
                      aria-label={`Remove ${slot.label}`}
                      onClick={() => {
                        removeAgyAccountSlot(slot.id);
                        agyAdmin?.onNotify?.("info", `Removed "${slot.label}" from Other accounts.`);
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
                    No quota snapshot recorded yet.
                  </div>
                )}
              </div>
            ))}
          </div>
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
      const syncRes = syncActiveAgyAccountUsage(usage, fetchedAt, agent.accountTier);
      if (syncRes.autoSwitched) {
        void novaApi.resetAgyWorkers().catch(() => {});
      }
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
      renderRailHeader={(agyAdmin) => (
        <AgentRailSummaryBox
          agent={agent}
          isDefault={isDefault}
          onSetDefault={onSetDefault}
          desktopApp={desktopApp}
          agyAdmin={agyAdmin}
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
  const [railSwitchSeq, setRailSwitchSeq] = useState(0);
  const [railDir, setRailDir] = useState<"down" | "up">("down");
  const showQuotaTab = agent.capabilities.usageTracking && agent.available;
  const { usage, fetchedAt, loading, error, refresh } = useAgentUsage(agent.id, {
    autoFetch: showQuotaTab,
  });
  const lowestRemaining = useMemo(() => computeLowestRemaining(usage), [usage]);

  const activeSection = !showQuotaTab && section === "quota" ? "defaults" : section;

  const switchSection = (next: "defaults" | "quota") => {
    if (next !== activeSection) {
      setRailDir(next === "quota" ? "down" : "up");
      setRailSwitchSeq((n) => n + 1);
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
        <div
          key={activeSection}
          className={`agent-rail-stage ${
            railSwitchSeq > 0 ? (railDir === "down" ? "is-down" : "is-up") : ""
          }`}
        >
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
  const [brandSwitchDir, setBrandSwitchDir] = useState<"forward" | "backward">("forward");
  const [brandSwitchSeq, setBrandSwitchSeq] = useState(0);

  const selectAgentTab = useCallback(
    (nextId: AgentProvider) => {
      if (nextId === selectedAgentId) return;
      const curIdx = agents.findIndex((a) => a.id === selectedAgentId);
      const nextIdx = agents.findIndex((a) => a.id === nextId);
      setBrandSwitchDir(nextIdx >= curIdx ? "forward" : "backward");
      setBrandSwitchSeq((n) => n + 1);
      setSelectedAgentId(nextId);
    },
    [agents, selectedAgentId]
  );

  useEffect(() => {
    if (focusAgent?.id) {
      selectAgentTab(focusAgent.id);
    }
  }, [focusAgent?.id, focusAgent?.token, selectAgentTab]);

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

      <div
        key={activeAgent.id}
        className={`agent-brand-stage ${brandSwitchSeq > 0 ? `is-${brandSwitchDir}` : ""}`}
      >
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
        ) : (
          <StandardAgentRailView
            agent={activeAgent}
            config={getAgentConfig(snapshot, activeAgent.id)}
            isDefault={activeAgent.id === effectiveDefaultId}
            onSetDefault={() => setDefaultAgent(activeAgent.id)}
            onUpdateConfig={(patch) => updateAgentConfig(activeAgent.id, patch)}
          />
        )}
      </div>
    </div>
  );
};
