import React, { useCallback, useEffect, useState } from "react";
import { Check, Copy, ExternalLink, LogIn, LogOut, Pencil, Plus, RefreshCw, Trash2, X } from "lucide-react";
import { AgentAccountUsageEntry, AgentDefaultConfig, CodexLoginStatus } from "../../types";
import { novaApi } from "../../lib/novaClient";
import { invalidateAndRefreshAgentUsage } from "../../agents/usageCache";
import { AgentUsageWindowList } from "../AgentUsagePopover";
import { StatusBanner } from "../NovaSwitch";

export const AgentAccountSection: React.FC<{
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
            className="nova-btn nova-btn-ghost nova-btn-xs"
            disabled={loading}
            title={`Refresh all ${providerName} profiles`}
            onClick={() => void loadAccounts(true)}
          >
            <RefreshCw size={12} className={loading ? "spinning" : undefined} />
            <span>Refresh</span>
          </button>
        </div>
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
                    {(() => {
                      const meta = [
                        acc.planType,
                        acc.workspaceName,
                        acc.email &&
                        acc.email.trim().toLowerCase() !== acc.label.trim().toLowerCase()
                          ? acc.email
                          : null,
                      ]
                        .filter(Boolean)
                        .join(" · ");
                      return meta ? (
                        <span className="muted-note codex-account-email">{meta}</span>
                      ) : null;
                    })()}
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
