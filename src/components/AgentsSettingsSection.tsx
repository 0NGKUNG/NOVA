import React, { useCallback, useEffect, useLayoutEffect, useRef, useState } from "react";
import {
  Check,
  Copy,
  ExternalLink,
  LogIn,
  Plus,
  RefreshCw,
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
import { AgentBrandIcon } from "./AgentComposer";
import { AgentUsageWindowList, formatFetchedAge } from "./AgentUsagePopover";
import { NovaSelect, NovaSwitch, SettingRow, StatusBanner } from "./NovaSwitch";

interface AgentsSettingsSectionProps {
  snapshot: NovaSnapshot;
  onOpenAgyWorkspace?: () => void;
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
    <div className="agent-settings-usage">
      <div className="agent-usage-section-head">
        <span className="muted-note agent-usage-section-title">
          <strong>Codex Accounts &amp; Usage</strong>
          {accounts.length > 1 ? ` · ${accounts.length} accounts` : ""}
          {fetchedAt > 0 && !loading ? ` · ${formatFetchedAge(fetchedAt)}` : ""}
        </span>
        <div className="agent-usage-head-actions">
          <button
            type="button"
            className="nova-btn nova-btn-ghost nova-btn-xs"
            onClick={() => setAddOpen((v) => !v)}
          >
            <Plus size={11} />
            <span>Add account</span>
          </button>
          <button
            type="button"
            className="nova-btn nova-btn-ghost nova-btn-xs"
            disabled={loading}
            onClick={() => void loadAccounts(true)}
          >
            <RefreshCw size={11} className={loading ? "spinning" : undefined} />
            <span>Refresh</span>
          </button>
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
                        title={`Re-authenticate ${entry.label}`}
                        disabled={Boolean(loginStatus?.active)}
                        onClick={() => void startLoginFor(entry.id)}
                      >
                        <LogIn size={11} />
                      </button>
                    </>
                  )}
                  {!entry.isDefault && (
                    <button
                      type="button"
                      className="nova-btn nova-btn-ghost nova-btn-xs"
                      title={`Remove ${entry.label}`}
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

const AgentConfigCard: React.FC<{
  agent: AgentDescriptor;
  config: AgentDefaultConfig;
  isDefault: boolean;
  onSetDefault: () => void;
  onUpdateConfig: (patch: Partial<AgentDefaultConfig>) => void;
  onOpenAgyWorkspace?: () => void;
}> = ({ agent, config, isDefault, onSetDefault, onUpdateConfig, onOpenAgyWorkspace }) => {
  const { usage, fetchedAt, loading, error, refresh } = useAgentUsage(agent.id, {
    autoFetch: agent.available && agent.id !== "codex_cli",
  });

  const pinnedPair = decodeModelSelection(agent, config.defaultModel, config.defaultEffort);
  const pinnedModelOpt = agent.models.find((m) => m.id === pinnedPair.modelId) ?? null;
  const cliFileName = agent.cliPath?.split(/[\\/]/).filter(Boolean).pop();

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

  const capabilityPills: string[] = [];
  if (agent.capabilities.persistentStream) capabilityPills.push("Warm ACP");
  if (agent.capabilities.resume) capabilityPills.push("Resume");
  if (agent.capabilities.imageAttachments) capabilityPills.push("Images");
  if (
    agent.capabilities.usageTracking &&
    !(agent.capabilities.usageTracking && agent.available)
  ) {
    capabilityPills.push("Usage");
  }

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
  const showUsageSection = agent.capabilities.usageTracking && agent.available;

  return (
    <section
      className="hub-card settings-group-card agent-settings-card agent-panel-enter"
      role="tabpanel"
      id={`agent-panel-${agent.id}`}
      aria-labelledby={`agent-tab-${agent.id}`}
    >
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
          {(cliFileName || capabilityPills.length > 0) && (
            <div className="agent-settings-meta-row">
              {cliFileName && (
                <span className="agent-settings-cli-path" title={agent.cliPath || undefined}>
                  <Terminal size={12} />
                  <code>{cliFileName}</code>
                </span>
              )}
              {capabilityPills.length > 0 && (
                <span className="agent-settings-caps-text">
                  {cliFileName ? "· " : ""}
                  {capabilityPills.join(" · ")}
                </span>
              )}
            </div>
          )}
        </div>

        <div className="agent-card-actions">
          <button
            type="button"
            className={`agent-default-btn ${isDefault ? "is-default" : ""}`}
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
            <span>{isDefault ? "Default" : "Set as default"}</span>
          </button>

          <span className="agent-header-divider" aria-hidden="true" />

          <div className="agent-show-toggle">
            <span className="muted-note agent-show-label">Show in Island</span>
            <NovaSwitch
              ariaLabel={`Show ${agent.displayName} in Island`}
              checked={config.enabled}
              onChange={(checked) => onUpdateConfig({ enabled: checked })}
            />
          </div>
        </div>
      </div>

      <div className={`settings-rows agent-settings-rows ${showUsageSection ? "has-usage" : ""}`}>
        <SettingRow
          title="Model strategy"
          description={
            config.defaultModelMode === "last_used" ? (
              <>
                Last used: <strong>{rememberedLabel}</strong>
              </>
            ) : undefined
          }
        >
          <NovaSelect
            className="agent-settings-select"
            ariaLabel={`${agent.displayName} model strategy`}
            value={config.defaultModelMode}
            options={[
              { value: "last_used", label: "Remember last used" },
              { value: "cli_default", label: "CLI default" },
              { value: "pinned", label: "Pinned model" },
            ]}
            onChange={(next) => {
              const mode = next as AgentModelMode;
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
          />
        </SettingRow>

        {config.defaultModelMode === "pinned" && (
          <>
            <SettingRow title="Pinned model">
              <NovaSelect
                className="agent-settings-select"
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
            </SettingRow>

            {pinnedModelOpt && pinnedModelOpt.supportedEfforts.length > 0 && (
              <SettingRow title="Reasoning effort">
                <NovaSelect
                  className="agent-settings-select"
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
              </SettingRow>
            )}
          </>
        )}

        {agent.permissionPresets.length > 0 && (
          <SettingRow title="Permission mode">
            <NovaSelect
              className="agent-settings-select"
              ariaLabel={`${agent.displayName} permission mode`}
              value={effectiveDefaultPermission}
              options={agent.permissionPresets.map((preset) => ({
                value: preset.id,
                label: preset.label,
              }))}
              onChange={(next) => onUpdateConfig({ defaultPermission: next })}
            />
          </SettingRow>
        )}

        {agent.id === "agy" && (agent.customAgents?.length ?? 0) > 0 && (
          <SettingRow title="Custom agent">
            <NovaSelect
              className="agent-settings-select"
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
          </SettingRow>
        )}

        {agent.id === "agy" && (
          <SettingRow title="Sandbox new AGY chats">
            <NovaSwitch
              ariaLabel="Enable terminal sandbox by default"
              checked={Boolean(config.sandboxEnabled)}
              onChange={(checked) => onUpdateConfig({ sandboxEnabled: checked })}
            />
          </SettingRow>
        )}
      </div>

      {showUsageSection &&
        (agent.id === "codex_cli" ? (
          <CodexAccountsUsageSection config={config} />
        ) : (
          <div className="agent-settings-usage">
            <div className="agent-usage-section-head">
              <span className="muted-note agent-usage-section-title">
                <strong>{agent.shortName} Usage</strong>
                {fetchedAt > 0 && !loading ? ` · ${formatFetchedAge(fetchedAt)}` : ""}
              </span>
              <div className="agent-usage-head-actions">
                {agent.id === "agy" && onOpenAgyWorkspace && (
                  <button
                    type="button"
                    className="nova-btn nova-btn-ghost nova-btn-xs"
                    title="AGY uses one active Google login per machine — switch accounts in AGY CLI Workspace"
                    onClick={onOpenAgyWorkspace}
                  >
                    <LogIn size={11} />
                    <span>Switch account</span>
                  </button>
                )}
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
            </div>
            <AgentUsageWindowList
              usage={usage}
              loading={loading}
              error={error}
              onRetry={() => void refresh(true)}
            />
          </div>
        ))}
    </section>
  );
};

export const AgentsSettingsSection: React.FC<AgentsSettingsSectionProps> = ({
  snapshot,
  onOpenAgyWorkspace,
}) => {
  const { settings } = snapshot;
  const agents = getAgentDescriptors(snapshot);
  const effectiveDefaultId = resolveDefaultAgentProvider(snapshot);

  const [selectedAgentId, setSelectedAgentId] = useState<AgentProvider>(effectiveDefaultId);
  const activeAgent = agents.find((a) => a.id === selectedAgentId) ?? agents[0];

  const tablistRef = useRef<HTMLDivElement | null>(null);
  const tabButtonRefs = useRef<Partial<Record<AgentProvider, HTMLButtonElement | null>>>({});
  const hasMeasuredIndicator = useRef(false);
  const [indicator, setIndicator] = useState<{ left: number; width: number; animated: boolean }>({
    left: 0,
    width: 0,
    animated: false,
  });

  const measureIndicator = useCallback((animated: boolean) => {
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
  }, [activeAgent]);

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
        <h2>CLI Agents</h2>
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
            const isMuted = !agent.available || !cfg.enabled;
            const dotClass = !agent.available
              ? "is-warn"
              : cfg.enabled
                ? "is-ok"
                : "is-off";
            const dotTitle = !agent.available
              ? "Not installed"
              : cfg.enabled
                ? "Shown in Island"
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
                <span>{agent.displayName}</span>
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

      <AgentConfigCard
        key={activeAgent.id}
        agent={activeAgent}
        config={getAgentConfig(snapshot, activeAgent.id)}
        isDefault={activeAgent.id === effectiveDefaultId}
        onSetDefault={() => setDefaultAgent(activeAgent.id)}
        onUpdateConfig={(patch) => updateAgentConfig(activeAgent.id, patch)}
        onOpenAgyWorkspace={onOpenAgyWorkspace}
      />
    </div>
  );
};
