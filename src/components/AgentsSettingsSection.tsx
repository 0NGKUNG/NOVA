import React, { useCallback, useEffect, useLayoutEffect, useMemo, useRef, useState } from "react";
import {
  ArrowUpCircle,
  Check,
  Copy,
  ExternalLink,
  Gauge,
  LogIn,
  LogOut,
  Monitor,
  Pencil,
  Plus,
  RefreshCw,
  RotateCcw,
  SlidersHorizontal,
  Shield,
  Star,
  Terminal,
  Trash2,
  X,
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
  joinRoleSlug,
  normalizeAgentPermissionPreset,
  resolveDefaultAgentProvider,
  splitRoleSlug,
} from "../agents/registry";
import {
  OrchestratorRoleSelect,
} from "./OrchestratorRoleSelect";
import { invalidateAndRefreshAgentUsage, useAgentUsage } from "../agents/usageCache";
import { useRailIndicator } from "../lib/useRailIndicator";
import { AgentBrandIcon } from "./NovaIcons";
import { SlidingRailPill } from "./SlidingRailPill";
import { TabStage } from "./TabStage";
import { CodexHooksSection } from "./CodexHooksSection";
import { CodexWorkspaceAdminSection } from "./CodexWorkspaceAdminSection";
import { ClaudeWorkspaceAdminSection } from "./ClaudeWorkspaceAdminSection";
import { AgentUsageWindowList, formatFetchedAge, getUsageTone } from "./AgentUsagePopover";
import {
  AgyAdminHeaderActions,
  AgyDefaultsCliExtras,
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
  if (agent.id === "claude_cli") return "Claude";
  return agent.displayName;
}

const AgentAccountSection: React.FC<{
  provider: "codex_cli" | "claude_cli";
  config: AgentDefaultConfig;
  onAccountChanged?: () => void;
}> = ({ provider, config, onAccountChanged }) => {
  const providerName = provider === "claude_cli" ? "Claude Code" : "Codex";
  const envName = provider === "claude_cli" ? "CLAUDE_CONFIG_DIR" : "CODEX_HOME";
  const supportsUsage = provider === "codex_cli";
  const [accounts, setAccounts] = useState<AgentAccountUsageEntry[]>([]);
  const [loading, setLoading] = useState(true);
  const [busyId, setBusyId] = useState<string | null>(null);
  const [addOpen, setAddOpen] = useState(false);
  const [newLabel, setNewLabel] = useState("");
  const [adding, setAdding] = useState(false);
  const [renamingId, setRenamingId] = useState<string | null>(null);
  const [renameValue, setRenameValue] = useState("");
  const [banner, setBanner] = useState<{ tone: "info" | "success" | "error"; text: string } | null>(null);
  const [loginStatus, setLoginStatus] = useState<CodexLoginStatus | null>(null);
  const [copiedUrl, setCopiedUrl] = useState(false);

  const profileSignature = `${config.activeAccountId ?? "default"}|${config.defaultAccountLabel ?? ""}|${(
    config.accounts ?? []
  )
    .map((a) => `${a.id}:${a.label}`)
    .join(",")}`;

  const loadAccounts = useCallback(async (force: boolean) => {
    setLoading(true);
    try {
      const res = await novaApi.fetchAgentAccountsUsage(provider, force);
      if (res.ok && res.accounts) {
        setAccounts(res.accounts);
      } else {
        setBanner({ tone: "error", text: res.error || `Could not load ${providerName} accounts.` });
      }
    } catch (error) {
      setBanner({
        tone: "error",
        text: error instanceof Error ? error.message : `Could not load ${providerName} accounts.`,
      });
    } finally {
      setLoading(false);
    }
  }, [provider, providerName, profileSignature]);

  useEffect(() => {
    void loadAccounts(false);
  }, [loadAccounts]);

  useEffect(() => {
    let cancelled = false;
    void novaApi.getAgentAccountLoginStatus(provider).then((res) => {
      if (!cancelled && res.ok && res.status?.active) setLoginStatus(res.status);
    }).catch(() => {});
    return () => { cancelled = true; };
  }, [provider]);

  useEffect(() => {
    if (!loginStatus?.active) return;
    let cancelled = false;
    const id = window.setInterval(async () => {
      try {
        const res = await novaApi.getAgentAccountLoginStatus(provider);
        if (cancelled || !res.ok || !res.status) return;
        setLoginStatus(res.status);
        if (!res.status.active) {
          if (res.status.phase === "completed") {
            setBanner({ tone: "success", text: `Signed in to ${providerName}. Refreshing profiles…` });
            if (supportsUsage) invalidateAndRefreshAgentUsage(provider);
            await loadAccounts(true);
            onAccountChanged?.();
          } else if (res.status.phase === "failed") {
            setBanner({ tone: "error", text: res.status.message || `${providerName} sign-in did not complete.` });
          }
        }
      } catch { /* transient poll hiccup */ }
    }, 1200);
    return () => { cancelled = true; window.clearInterval(id); };
  }, [loginStatus?.active, loadAccounts, onAccountChanged, provider, providerName, supportsUsage]);

  const handleAddAccount = async () => {
    const label = newLabel.trim();
    if (!label || adding) return;
    setAdding(true);
    setBanner(null);
    try {
      const res = await novaApi.addAgentAccount(provider, label);
      if (!res.ok || !res.profile) {
        throw new Error(res.error || `Could not create ${providerName} profile.`);
      }
      setNewLabel("");
      setAddOpen(false);
      await loadAccounts(true);
      onAccountChanged?.();
      setBanner({
        tone: "info",
        text: `Created isolated profile "${res.profile.label}". Click Sign in next to it to authenticate.`,
      });
    } catch (error) {
      setBanner({
        tone: "error",
        text: error instanceof Error ? error.message : `Could not create ${providerName} profile.`,
      });
    } finally {
      setAdding(false);
    }
  };

  const handleSelectAccount = async (accountId: string, label: string) => {
    setBusyId(accountId);
    setBanner(null);
    try {
      const res = await novaApi.selectAgentAccount(provider, accountId);
      if (!res.ok) throw new Error(res.error || `Could not switch ${providerName} account.`);
      if (supportsUsage) invalidateAndRefreshAgentUsage(provider);
      await loadAccounts(false);
      onAccountChanged?.();
      setBanner({ tone: "success", text: `Switched active ${providerName} profile to "${label}".` });
    } catch (error) {
      setBanner({
        tone: "error",
        text: error instanceof Error ? error.message : `Could not switch ${providerName} account.`,
      });
    } finally {
      setBusyId(null);
    }
  };

  const startRenameAccount = (acc: AgentAccountUsageEntry) => {
    setBanner(null);
    setRenamingId(acc.id);
    setRenameValue(acc.label);
  };

  const handleRenameAccount = async (acc: AgentAccountUsageEntry) => {
    const label = renameValue.replace(/\s+/g, " ").trim();
    if (!label) {
      setBanner({ tone: "error", text: "Profile name cannot be empty." });
      return;
    }
    if (label === acc.label) {
      setRenamingId(null);
      return;
    }
    setBusyId(acc.id);
    setBanner(null);
    try {
      const res = await novaApi.renameAgentAccount(provider, acc.id, label);
      if (!res.ok) throw new Error(res.error || `Could not rename ${providerName} profile.`);
      const savedLabel = res.label || label;
      setAccounts((current) =>
        current.map((entry) => (entry.id === acc.id ? { ...entry, label: savedLabel } : entry))
      );
      setRenamingId(null);
      await loadAccounts(false);
      onAccountChanged?.();
    } catch (error) {
      setBanner({
        tone: "error",
        text: error instanceof Error ? error.message : `Could not rename ${providerName} profile.`,
      });
    } finally {
      setBusyId(null);
    }
  };

  const handleRemoveAccount = async (acc: AgentAccountUsageEntry) => {
    if (acc.isDefault) return;
    if (!window.confirm(`Remove isolated NOVA profile "${acc.label}"? Its local credentials in ${envName} will be deleted.`)) {
      return;
    }
    setBusyId(acc.id);
    setBanner(null);
    try {
      const res = await novaApi.removeAgentAccount(provider, acc.id);
      if (!res.ok) throw new Error(res.error || `Could not remove ${providerName} profile.`);
      if (supportsUsage) invalidateAndRefreshAgentUsage(provider);
      await loadAccounts(false);
      onAccountChanged?.();
    } catch (error) {
      setBanner({
        tone: "error",
        text: error instanceof Error ? error.message : `Could not remove ${providerName} profile.`,
      });
    } finally {
      setBusyId(null);
    }
  };

  const startLogin = async (accountId?: string) => {
    setBanner(null);
    setCopiedUrl(false);
    try {
      const res = await novaApi.startAgentAccountLogin(provider, accountId);
      if (res.ok && res.status) {
        setLoginStatus(res.status);
        if (!res.status.active && res.status.phase === "completed") {
          if (supportsUsage) invalidateAndRefreshAgentUsage(provider);
          await loadAccounts(true);
          onAccountChanged?.();
        }
      } else {
        setBanner({ tone: "error", text: res.error || `Could not start ${providerName} sign-in.` });
      }
    } catch (error) {
      setBanner({
        tone: "error",
        text: error instanceof Error ? error.message : `Could not start ${providerName} sign-in.`,
      });
    }
  };

  const handleLogout = async (acc: AgentAccountUsageEntry) => {
    setBusyId(acc.id);
    setBanner(null);
    try {
      const res = await novaApi.logoutAgentAccount(provider, acc.id);
      if (!res.ok) throw new Error(res.error || `Could not sign out of ${providerName}.`);
      if (supportsUsage) invalidateAndRefreshAgentUsage(provider);
      await loadAccounts(true);
      onAccountChanged?.();
      setBanner({ tone: "success", text: `Signed out "${acc.label}".` });
    } catch (error) {
      setBanner({
        tone: "error",
        text: error instanceof Error ? error.message : `Could not sign out of ${providerName}.`,
      });
    } finally {
      setBusyId(null);
    }
  };

  return (
    <div className="agent-settings-usage agent-rail-usage-root">
      <div className="agent-rail-panel-head">
        <div>
          <h3>{supportsUsage ? "Accounts & Quota" : "Accounts & Sign-in"}</h3>
          <p className="agent-rail-panel-desc">
            Switch between isolated {providerName} profiles ({envName})
          </p>
        </div>
        <div className="agent-usage-head-actions">
          <button
            type="button"
            className="nova-btn nova-btn-ghost nova-btn-xs agent-account-action-btn"
            disabled={adding}
            title={`Create another isolated ${providerName} profile`}
            onClick={() => setAddOpen((prev) => !prev)}
          >
            <Plus size={12} />
            <span>Add account</span>
          </button>
          <button
            type="button"
            className="agent-action-group-btn"
            disabled={loading}
            title={`Refresh all ${providerName} profiles`}
            onClick={() => void loadAccounts(true)}
          >
            <RefreshCw size={12} className={loading ? "spinning" : undefined} />
            <span>Refresh</span>
          </button>
        </div>
      </div>

      <div className="codex-account-isolated-note" role="note">
        <div className="codex-account-isolated-copy">
          <strong>Isolated NOVA {providerName} profiles</strong>
          <span>
            Each profile keeps its own credentials, sessions, and settings under{" "}
            <code>{envName}</code> without overwriting Desktop App credentials.
          </span>
        </div>
        <span className="codex-account-isolated-pill">
          {accounts.length || 1} profile{(accounts.length || 1) === 1 ? "" : "s"}
        </span>
      </div>

      {addOpen && (
        <div className="agy-account-login-inline" style={{ marginBottom: 10 }}>
          <input
            type="text"
            className="nova-input"
            placeholder="Profile label (e.g. Work, Personal, Client)"
            aria-label="New profile label"
            maxLength={60}
            value={newLabel}
            onChange={(e) => setNewLabel(e.target.value)}
            onKeyDown={(e) => {
              if (e.key === "Enter") void handleAddAccount();
              else if (e.key === "Escape") setAddOpen(false);
            }}
          />
          <button
            type="button"
            className="nova-btn nova-btn-primary nova-btn-xs"
            disabled={adding || !newLabel.trim()}
            onClick={() => void handleAddAccount()}
          >
            <Plus size={12} />
            <span>{adding ? "Creating…" : "Create profile"}</span>
          </button>
          <button
            type="button"
            className="nova-btn nova-btn-ghost nova-btn-xs"
            disabled={adding}
            onClick={() => setAddOpen(false)}
          >
            Cancel
          </button>
        </div>
      )}

      {banner && (
        <div style={{ marginBottom: 10 }}>
          <StatusBanner tone={banner.tone} message={banner.text} onDismiss={() => setBanner(null)} />
        </div>
      )}

      {loginStatus?.active && (
        <div className="agy-login-drawer" style={{ marginBottom: 10 }}>
          <div className="agy-login-drawer-head">
            <span className="agy-login-drawer-title">
              <RefreshCw size={12} className="spinning" />
              <strong>
                Waiting for {providerName} sign-in
                {loginStatus.accountId ? ` (${loginStatus.accountId})` : ""}…
              </strong>
            </span>
            <div className="nova-btn-group">
              {loginStatus.authUrl && (
                <>
                  <button
                    type="button"
                    className="nova-btn nova-btn-ghost nova-btn-xs"
                    onClick={async () => {
                      await novaApi.copyToClipboard(loginStatus.authUrl!);
                      setCopiedUrl(true);
                      window.setTimeout(() => setCopiedUrl(false), 1800);
                    }}
                  >
                    {copiedUrl ? <Check size={11} /> : <Copy size={11} />}
                    <span>{copiedUrl ? "Copied" : "Copy link"}</span>
                  </button>
                  <button
                    type="button"
                    className="nova-btn nova-btn-ghost nova-btn-xs"
                    onClick={() => void novaApi.openExternalUrl(loginStatus.authUrl!)}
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
                  await novaApi.cancelAgentAccountLogin(provider);
                  setLoginStatus(null);
                }}
              >
                Cancel
              </button>
            </div>
          </div>
          <span className="muted-note" style={{ fontSize: 11.5 }}>
            Complete sign-in in your browser. Credentials are saved only in that profile&apos;s{" "}
            <code>{envName}</code> folder.
          </span>
        </div>
      )}

      {loading && accounts.length === 0 ? (
        <div className="agent-usage-state">
          <RefreshCw size={12} className="spinning" />
          <span>Checking {providerName} profiles…</span>
        </div>
      ) : (
        <div className="codex-accounts-list">
          {accounts.map((acc) => {
            const busy = busyId === acc.id;
            return (
              <div
                key={acc.id}
                className={`codex-account-card ${acc.isActive ? "is-active" : ""}`}
              >
                <div className="codex-account-head">
                  <div className="codex-account-identity">
                    {renamingId === acc.id ? (
                      <div className="codex-account-rename-inline">
                        <input
                          type="text"
                          className="nova-input codex-account-rename-input"
                          aria-label={`Rename ${acc.label}`}
                          maxLength={60}
                          autoFocus
                          disabled={busy}
                          value={renameValue}
                          onChange={(e) => setRenameValue(e.target.value)}
                          onKeyDown={(e) => {
                            if (e.key === "Enter") void handleRenameAccount(acc);
                            else if (e.key === "Escape") setRenamingId(null);
                          }}
                        />
                        <button
                          type="button"
                          className="nova-btn nova-btn-primary nova-btn-xs"
                          disabled={busy || !renameValue.trim()}
                          title="Save profile name"
                          onClick={() => void handleRenameAccount(acc)}
                        >
                          <Check size={11} />
                        </button>
                        <button
                          type="button"
                          className="nova-btn nova-btn-ghost nova-btn-xs"
                          disabled={busy}
                          title="Cancel rename"
                          onClick={() => setRenamingId(null)}
                        >
                          <X size={11} />
                        </button>
                      </div>
                    ) : (
                      <strong
                        onDoubleClick={() => startRenameAccount(acc)}
                        title="Double-click to rename profile"
                      >
                        {acc.label}
                      </strong>
                    )}
                    {acc.isActive && <span className="agent-tab-default-pill">Active</span>}
                    {acc.planType && <span className="workspace-chip">{acc.planType}</span>}
                    {acc.workspaceName && (
                      <span className="workspace-chip">{acc.workspaceName}</span>
                    )}
                    {acc.email &&
                      acc.email.trim().toLowerCase() !== acc.label.trim().toLowerCase() && (
                        <span className="muted-note codex-account-email">{acc.email}</span>
                      )}
                    {!acc.signedIn && <span className="badge-warn">Signed out</span>}
                  </div>
                  <div className="agy-account-action-buttons">
                    {!acc.isActive && (
                      <button
                        type="button"
                        className="nova-btn nova-btn-ghost nova-btn-xs"
                        disabled={busy || loading}
                        onClick={() => void handleSelectAccount(acc.id, acc.label)}
                      >
                        <Check size={11} />
                        <span>{busy ? "Switching…" : "Switch"}</span>
                      </button>
                    )}
                    {renamingId !== acc.id && (
                      <button
                        type="button"
                        className="nova-btn nova-btn-ghost nova-btn-xs"
                        disabled={busy || loading}
                        title={`Rename profile ${acc.label}`}
                        aria-label={`Rename profile ${acc.label}`}
                        onClick={() => startRenameAccount(acc)}
                      >
                        <Pencil size={11} />
                      </button>
                    )}
                    {acc.signedIn ? (
                      <button
                        type="button"
                        className="nova-btn nova-btn-ghost nova-btn-xs"
                        disabled={busy || loading}
                        onClick={() => void handleLogout(acc)}
                      >
                        <LogOut size={11} />
                        <span>Sign out</span>
                      </button>
                    ) : (
                      <button
                        type="button"
                        className="nova-btn nova-btn-primary nova-btn-xs"
                        disabled={busy || Boolean(loginStatus?.active)}
                        onClick={() => void startLogin(acc.id)}
                      >
                        <LogIn size={11} />
                        <span>Sign in</span>
                      </button>
                    )}
                    {!acc.isDefault && (
                      <button
                        type="button"
                        className="nova-btn nova-btn-deny nova-btn-xs"
                        disabled={busy || loading}
                        title={`Remove profile ${acc.label}`}
                        onClick={() => void handleRemoveAccount(acc)}
                      >
                        <Trash2 size={11} />
                      </button>
                    )}
                  </div>
                </div>
                {acc.signedIn && supportsUsage ? (
                  <AgentUsageWindowList
                    usage={acc.usage ?? null}
                    loading={false}
                    error={acc.error ?? null}
                    onRetry={() => void loadAccounts(true)}
                  />
                ) : acc.signedIn ? (
                  <div className="codex-account-empty">
                    Signed in. Claude Code CLI does not expose usage windows non-interactively.
                  </div>
                ) : (
                  <div className="codex-account-empty">
                    Sign in to authenticate this {providerName} profile.
                  </div>
                )}
              </div>
            );
          })}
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
  hooksStatus?: { installed: boolean; path?: string };
  agyAdmin?: AgyAdminHeaderActions;
  refreshAction?: { refreshing: boolean; onRefresh: () => void };
}> = ({
  agent,
  isDefault,
  onSetDefault,
  desktopApp,
  hooksStatus,
  agyAdmin,
  refreshAction,
}) => {
  const cliFileName = agent.cliPath?.split(/[\\/]/).filter(Boolean).pop();
  const effectiveHooks = desktopApp
    ? { installed: desktopApp.hooksInstalled, path: desktopApp.hooksJsonPath }
    : hooksStatus;
  const summaryTitle = !agent.available
    ? "Not Found"
    : agent.accountTier ||
      (agent.id === "codex_cli"
        ? "Codex"
        : agent.id === "claude_cli"
          ? "Claude Code"
          : "Detected");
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
          {summaryTitle}
        </span>
      </div>

      {effectiveHooks ? (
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
          <div
            className="agent-rail-surface-row"
            title={effectiveHooks.path ? `Hooks file: ${effectiveHooks.path}` : undefined}
          >
            <span className="agent-rail-surface-name">
              <Monitor size={12} />
              <span>App Hooks</span>
            </span>
            <span
              className={`agent-rail-surface-val ${effectiveHooks.installed ? "is-ok" : "is-warn"}`}
            >
              {effectiveHooks.installed && (
                <span className="agent-rail-mini-dot is-ok" aria-hidden="true" />
              )}
              <span>{effectiveHooks.installed ? "Active" : "Off"}</span>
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

        {agyAdmin ? (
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
        ) : refreshAction ? (
          <div
            className="agent-rail-cli-actions is-single"
            role="group"
            aria-label={`${agent.displayName} profile actions`}
          >
            <button
              type="button"
              className="agent-rail-cli-action-btn"
              disabled={refreshAction.refreshing}
              title={`Refresh ${agent.displayName} workspace and profile metadata`}
              onClick={refreshAction.onRefresh}
            >
              <RotateCcw
                size={11}
                className={refreshAction.refreshing ? "spinning" : undefined}
              />
              <span>{refreshAction.refreshing ? "Refreshing…" : "Refresh"}</span>
            </button>
          </div>
        ) : null}
      </div>
    </div>
  );
};

const AgentDefaultsPanel: React.FC<{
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


const AgentQuotaPanel: React.FC<{
  agent: AgentDescriptor;
  usage: AgentUsageSnapshot | null;
  fetchedAt: number;
  loading: boolean;
  error: string | null;
  onRefresh: () => void;
  agyAdmin?: AgyAdminHeaderActions;
}> = ({ agent, usage, fetchedAt, loading, error, onRefresh, agyAdmin }) => (
  <section className="agent-rail-panel agent-panel-enter" role="tabpanel">
    <div className="agent-rail-panel-head">
      <div className="agent-quota-title-col">
        <h3>Usage &amp; Quota</h3>
        <p className="agent-rail-panel-desc">
          {agent.accountTier || agent.displayName}
          {fetchedAt > 0 && !loading ? ` · Updated ${formatFetchedAge(fetchedAt)}` : ""}
        </p>
      </div>
      <div className="agent-usage-head-actions">
        {agent.id === "agy" && agyAdmin && (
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
        <button type="button" className="nova-btn nova-btn-ghost nova-btn-xs agent-account-action-btn" disabled={loading} title={`Refresh ${agent.shortName} usage`} onClick={onRefresh}>
          <RefreshCw size={12} className={loading ? "spinning" : undefined} />
          <span>Refresh</span>
        </button>
      </div>
    </div>

    <div className="agent-settings-usage agent-rail-usage-body">
      <AgentUsageWindowList usage={usage} loading={loading} error={error} onRetry={onRefresh} />
    </div>
    {agent.id === "agy" && (
      <div className="agy-usage-constraint-note" role="note">
        <strong>Shared Antigravity profile · Single account only</strong>
        <span>
          Antigravity CLI and Antigravity Desktop share one active Google account profile and do
          not support multiple simultaneous accounts. Using Switch account replaces the signed-in
          account across both NOVA and Antigravity Desktop.
        </span>
      </div>
    )}
  </section>
);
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

const ClaudeAppHooksSection: React.FC<{ profileKey?: string }> = ({ profileKey = "default" }) => {
  const [data,setData]=useState<{overview?:{settingsPath:string;authenticated:boolean|null;desktopAppDetected:boolean;desktopConfigPaths:string[];hookBinaryExists:boolean;hooksInstalled:boolean}}|null>(null);
  const [busy,setBusy]=useState(false); const [error,setError]=useState(""); const [preview,setPreview]=useState(""); const [pendingInstall,setPendingInstall]=useState<boolean|null>(null);
  const refresh=useCallback(async()=>{const r=await novaApi.getClaudeAdmin();if(r.ok)setData(r);else setError(r.error||"Could not read Claude status.")},[profileKey]);
  useEffect(()=>{void refresh()},[refresh]);
  const overview=data?.overview;
  const makePreview=async(install:boolean)=>{setBusy(true);setError("");const r=await novaApi.previewClaudeHooks(install);if(r.ok){setPreview(r.diff||"");setPendingInstall(install)}else setError(r.error||"Could not prepare hook changes.");setBusy(false)};
  return <section className="agent-rail-panel agent-panel-enter" role="tabpanel"><div className="hub-card settings-group-card general-v5-card"><div className="general-v5-card-head"><div><h3>Claude Code &amp; Hooks</h3><p>Sign-in, settings, and hooks below follow the active NOVA Claude Code profile. Claude Desktop detection and its config are read-only.</p></div></div><div className="settings-list-row"><span>Claude Code sign-in</span><span>{overview?.authenticated===true?"Signed in":overview?.authenticated===false?"Signed out · run claude auth login":"Unavailable"}</span></div><div className="settings-list-row"><span>Active NOVA Claude settings</span><code>{overview?.settingsPath||"Loading…"}</code></div><div className="settings-list-row"><span>Claude Desktop App</span><span>{overview?.desktopAppDetected?"Detected":"Not detected"}</span></div><div className="settings-list-row"><span>NOVA hook binary</span><span>{overview?.hookBinaryExists?"Ready":"Missing"}</span></div><div className="settings-list-row"><span>Claude Code hooks</span><span>{overview?.hooksInstalled?"Installed":"Not installed"}</span></div>{overview?.desktopConfigPaths.map(p=><div className="settings-list-row" key={p}><span>Desktop config (read only)</span><code>{p}</code></div>)}{error&&<div className="nova-error-banner">{error}</div>}<div className="general-v5-card-head"><button className="nova-btn nova-btn-primary" disabled={busy||!overview?.hookBinaryExists} onClick={()=>void makePreview(!overview?.hooksInstalled)}>{busy?"Preparing…":overview?.hooksInstalled?"Preview uninstall":"Preview install"}</button></div>{preview&&<><pre className="nova-code-preview">{preview}</pre><div className="general-v5-card-head"><button className="nova-btn nova-btn-primary" disabled={busy} onClick={async()=>{setBusy(true);const r=await novaApi.setClaudeHooks(pendingInstall===true);if(!r.ok)setError(r.error||"Could not update hooks.");setPreview("");setPendingInstall(null);await refresh();setBusy(false)}}>Apply backed up change</button><button className="nova-btn nova-btn-ghost" onClick={()=>{setPreview("");setPendingInstall(null)}}>Cancel</button></div></>}</div></section>;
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
  const railNavRef = useRef<HTMLElement | null>(null);
  const railIndicator = useRailIndicator(railNavRef, activeSection, [showQuotaTab, showHooksTab]);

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
          ref={railNavRef}
          className="agent-rail-nav has-sliding-pill"
          role="tablist"
          aria-orientation="vertical"
          aria-label={`${agent.displayName} sections`}
        >
          <SlidingRailPill indicator={railIndicator} />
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
