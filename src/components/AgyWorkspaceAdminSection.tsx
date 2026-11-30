import React, { useCallback, useEffect, useMemo, useRef, useState } from "react";
import {
  ArrowUpCircle,
  ClipboardCheck,
  ExternalLink,
  KeyRound,
  LogIn,
  Package,
  Plus,
  RefreshCw,
  RotateCcw,
  Search,
  Server,
  Shield,
  Sparkles,
  Trash2,
} from "lucide-react";
import { AgyAdminOverview, NovaSnapshot } from "../types";
import { novaApi } from "../lib/novaClient";
import { invalidateAndRefreshAgentUsage } from "../agents/usageCache";
import { NovaSwitch, StatusBanner } from "./NovaSwitch";

function isLikelyGoogleAuthPayload(raw: string): boolean {
  const s = raw.trim();
  if (s.length < 24 || s.length > 2048 || /[\r\n\s]/.test(s)) return false;
  // Standard OAuth callback URL containing ?code=... or &code=...
  if (/^https?:\/\/\S+[?&]code=[^&]+/i.test(s)) return true;
  // Standard Google OAuth authorization code prefix (e.g. `4/0A...`)
  if (/^4\/[A-Za-z0-9_/-]{20,}$/.test(s)) return true;
  return false;
}

interface AgyWorkspaceAdminSectionProps {
  snapshot: NovaSnapshot;
}

type AdminSubTab = "plugins" | "mcp" | "permissions";

export const AgyWorkspaceAdminSection: React.FC<AgyWorkspaceAdminSectionProps> = ({ snapshot }) => {
  const [overview, setOverview] = useState<AgyAdminOverview | null>(null);
  const [loading, setLoading] = useState(true);
  const [banner, setBanner] = useState<{
    tone: "info" | "success" | "error";
    text: string;
  } | null>(null);
  const [activeSubTab, setActiveSubTab] = useState<AdminSubTab>("plugins");

  // Update CLI / Login / Workers state
  const [updatingCli, setUpdatingCli] = useState(false);
  const [resettingWorkers, setResettingWorkers] = useState(false);

  // Interactive 2-step `agy acp --login` state + clipboard auto-detect
  const [loginPhase, setLoginPhase] = useState<"idle" | "starting" | "awaiting_code" | "completing">(
    "idle"
  );
  const [pendingAuthUrl, setPendingAuthUrl] = useState<string | null>(null);
  const [authCodeInput, setAuthCodeInput] = useState("");
  const [clipboardDetected, setClipboardDetected] = useState(false);
  const baselineClipboardRef = useRef<string>("");
  const lastTriedClipboardRef = useRef<string>("");

  // Native settings.json rule editor state
  const [ruleList, setRuleList] = useState<"allow" | "ask" | "deny">("allow");
  const [ruleInput, setRuleInput] = useState("");
  const [mutatingRule, setMutatingRule] = useState(false);

  // Plugins search & toggle state
  const [pluginQuery, setPluginQuery] = useState("");
  const [togglingPlugin, setTogglingPlugin] = useState<string | null>(null);

  // MCP add/manage state
  const [mcpName, setMcpName] = useState("");
  const [mcpTarget, setMcpTarget] = useState("");
  const [mcpArgs, setMcpArgs] = useState("");
  const [mutatingMcp, setMutatingMcp] = useState(false);

  const loadOverview = useCallback(async () => {
    setLoading(true);
    try {
      const res = await novaApi.getAgyAdminOverview();
      if (res.ok && res.overview) {
        setOverview(res.overview);
      } else {
        setBanner({
          tone: "error",
          text: res.error || "Could not load Antigravity CLI overview.",
        });
      }
    } catch (err) {
      setBanner({
        tone: "error",
        text: err instanceof Error ? err.message : "Could not load Antigravity CLI overview.",
      });
    } finally {
      setLoading(false);
    }
  }, []);

  useEffect(() => {
    void loadOverview();
  }, [loadOverview]);

  const agyDesc = useMemo(
    () => snapshot.agents?.find((a) => a.id === "agy") ?? null,
    [snapshot.agents]
  );

  const filteredPlugins = useMemo(() => {
    const list = overview?.plugins ?? [];
    const q = pluginQuery.trim().toLowerCase();
    if (!q) return list;
    return list.filter(
      (p) =>
        p.name.toLowerCase().includes(q) ||
        p.source.toLowerCase().includes(q) ||
        p.skills.some((s) => s.toLowerCase().includes(q))
    );
  }, [overview?.plugins, pluginQuery]);

  const submitAuthCode = useCallback(async (rawCode: string, fromClipboard = false) => {
    const clean = rawCode.trim();
    if (!clean) return;
    setLoginPhase("completing");
    setBanner(
      fromClipboard
        ? { tone: "info", text: "Detected sign-in code from clipboard — completing switch…" }
        : null
    );
    try {
      const res = await novaApi.completeAgyLogin(clean);
      if (res.ok) {
        setLoginPhase("idle");
        setPendingAuthUrl(null);
        setAuthCodeInput("");
        setClipboardDetected(false);
        if (res.overview) setOverview(res.overview);
        invalidateAndRefreshAgentUsage("agy");
        const recycledNote =
          (res.recycledWorkers ?? 0) > 0
            ? ` Recycled ${res.recycledWorkers} warm CLI worker${res.recycledWorkers === 1 ? "" : "s"}.`
            : "";
        setBanner({
          tone: "success",
          text: `${res.message || "Signed in with Google."}${recycledNote} Usage refreshed.`,
        });
      } else {
        setLoginPhase("idle");
        setPendingAuthUrl(null);
        setClipboardDetected(false);
        setBanner({
          tone: "error",
          text: res.error || "Sign-in failed. Click Switch account to try again.",
        });
      }
    } catch (err) {
      setLoginPhase("idle");
      setPendingAuthUrl(null);
      setClipboardDetected(false);
      setBanner({
        tone: "error",
        text: err instanceof Error ? err.message : "Sign-in failed.",
      });
    }
  }, []);

  const handleStartSwitchAccount = async () => {
    if (loginPhase !== "idle") return;
    setLoginPhase("starting");
    setBanner(null);
    setAuthCodeInput("");
    setClipboardDetected(false);
    lastTriedClipboardRef.current = "";
    try {
      const cb = await novaApi.readClipboardText().catch(() => ({ ok: false, text: null }));
      baselineClipboardRef.current = (cb.text ?? "").trim();
      const res = await novaApi.startAgyLogin();
      if (!res.ok) {
        setLoginPhase("idle");
        setBanner({ tone: "error", text: res.error || "Could not start Google sign-in." });
        return;
      }
      if (res.status === "completed") {
        setLoginPhase("idle");
        if (res.overview) setOverview(res.overview);
        invalidateAndRefreshAgentUsage("agy");
        setBanner({
          tone: "success",
          text: res.message || "Signed in with Google via Antigravity CLI.",
        });
        return;
      }
      setPendingAuthUrl(res.authUrl || null);
      setLoginPhase("awaiting_code");
    } catch (err) {
      setLoginPhase("idle");
      setBanner({
        tone: "error",
        text: err instanceof Error ? err.message : "Could not start Google sign-in.",
      });
    }
  };

  const handleCompleteSwitchAccount = async () => {
    if (loginPhase !== "awaiting_code" || !authCodeInput.trim()) return;
    await submitAuthCode(authCodeInput, false);
  };

  // Auto-detect newly copied Google OAuth callback URL / auth code when user returns to NOVA
  useEffect(() => {
    if (loginPhase !== "awaiting_code") return;
    let active = true;

    const checkClipboard = async () => {
      if (!active) return;
      try {
        const res = await novaApi.readClipboardText();
        if (!active || !res.ok || !res.text) return;
        const candidate = res.text.trim();
        if (
          !candidate ||
          candidate === baselineClipboardRef.current ||
          candidate === lastTriedClipboardRef.current
        ) {
          return;
        }
        if (isLikelyGoogleAuthPayload(candidate)) {
          lastTriedClipboardRef.current = candidate;
          setAuthCodeInput(candidate);
          setClipboardDetected(true);
          void submitAuthCode(candidate, true);
        }
      } catch {
        // ignore clipboard read glitches
      }
    };

    const onFocus = () => void checkClipboard();
    window.addEventListener("focus", onFocus);
    const timer = window.setInterval(() => void checkClipboard(), 1200);
    return () => {
      active = false;
      window.removeEventListener("focus", onFocus);
      window.clearInterval(timer);
    };
  }, [loginPhase, submitAuthCode]);

  const handleCancelSwitchAccount = async () => {
    setLoginPhase("idle");
    setPendingAuthUrl(null);
    setAuthCodeInput("");
    setClipboardDetected(false);
    await novaApi.cancelAgyLogin().catch(() => {});
  };

  const handleResetWorkers = async () => {
    if (resettingWorkers) return;
    setResettingWorkers(true);
    setBanner(null);
    try {
      const res = await novaApi.resetAgyWorkers();
      if (res.ok) {
        invalidateAndRefreshAgentUsage("agy");
        const rec = res.recycledWorkers ?? 0;
        const skipped = res.activeSkipped ?? 0;
        const detail =
          rec > 0
            ? `Recycled ${rec} idle warm CLI worker${rec === 1 ? "" : "s"}.`
            : "All warm CLI workers are already clean.";
        const activeNote =
          skipped > 0
            ? ` (${skipped} active turn${skipped === 1 ? "" : "s"} left running.)`
            : "";
        setBanner({ tone: "info", text: `${detail}${activeNote}` });
      } else {
        setBanner({ tone: "error", text: res.error || "Could not reload CLI workers." });
      }
    } finally {
      setResettingWorkers(false);
    }
  };

  const handleRunUpdate = async () => {
    if (updatingCli) return;
    setUpdatingCli(true);
    setBanner(null);
    try {
      const res = await novaApi.runAgyUpdate();
      if (res.ok) {
        if (res.version) {
          setOverview((prev) => (prev ? { ...prev, cliVersion: res.version } : prev));
        }
        setBanner({ tone: "success", text: res.output || "Antigravity CLI is up to date." });
      } else {
        setBanner({ tone: "error", text: res.error || "Update check failed." });
      }
    } finally {
      setUpdatingCli(false);
    }
  };

  const handleAddRule = async () => {
    const clean = ruleInput.trim();
    if (!clean || mutatingRule) return;
    setMutatingRule(true);
    setBanner(null);
    try {
      const res = await novaApi.mutateAgyPermissionRule("add", ruleList, clean);
      if (res.ok && res.permissions) {
        setOverview((prev) => (prev ? { ...prev, permissions: res.permissions! } : prev));
        setRuleInput("");
        setBanner({ tone: "success", text: `Added "${clean}" to ${ruleList} list.` });
      } else {
        setBanner({ tone: "error", text: res.error || "Failed to update settings.json." });
      }
    } finally {
      setMutatingRule(false);
    }
  };

  const handleRemoveRule = async (list: "allow" | "ask" | "deny", rule: string) => {
    if (mutatingRule) return;
    setMutatingRule(true);
    setBanner(null);
    try {
      const res = await novaApi.mutateAgyPermissionRule("remove", list, rule);
      if (res.ok && res.permissions) {
        setOverview((prev) => (prev ? { ...prev, permissions: res.permissions! } : prev));
      } else {
        setBanner({ tone: "error", text: res.error || "Failed to remove rule." });
      }
    } finally {
      setMutatingRule(false);
    }
  };

  const handleTogglePlugin = async (name: string, nextEnable: boolean) => {
    if (togglingPlugin) return;
    setTogglingPlugin(name);
    setBanner(null);
    try {
      const res = await novaApi.toggleAgyPlugin(name, nextEnable);
      if (res.ok && res.overview) {
        setOverview(res.overview);
        setBanner({
          tone: "success",
          text: `${nextEnable ? "Enabled" : "Disabled"} "${name}" and refreshed / skills.`,
        });
      } else {
        setBanner({ tone: "error", text: res.error || `Failed to toggle ${name}.` });
      }
    } finally {
      setTogglingPlugin(null);
    }
  };

  const handleAddMcp = async () => {
    const name = mcpName.trim();
    const target = mcpTarget.trim();
    if (!name || !target || mutatingMcp) return;
    setMutatingMcp(true);
    setBanner(null);
    try {
      const args = mcpArgs.trim().split(/\s+/).filter(Boolean);
      const res = await novaApi.manageAgyMcp({
        action: "add",
        name,
        commandOrUrl: target,
        args,
      });
      if (res.ok && res.overview) {
        setOverview(res.overview);
        setMcpName("");
        setMcpTarget("");
        setMcpArgs("");
        setBanner({ tone: "success", text: `Added MCP server "${name}".` });
      } else {
        setBanner({ tone: "error", text: res.error || "Failed to add MCP server." });
      }
    } finally {
      setMutatingMcp(false);
    }
  };

  const handleMcpAction = async (action: "enable" | "disable" | "remove", name: string) => {
    if (mutatingMcp) return;
    setMutatingMcp(true);
    setBanner(null);
    try {
      const res = await novaApi.manageAgyMcp({ action, name });
      if (res.ok && res.overview) {
        setOverview(res.overview);
        setBanner({ tone: "success", text: `MCP server "${name}": ${action} succeeded.` });
      } else {
        setBanner({ tone: "error", text: res.error || `Failed to ${action} ${name}.` });
      }
    } finally {
      setMutatingMcp(false);
    }
  };

  const displayVersion = overview?.cliVersion || agyDesc?.cliVersion || null;
  const displayTier = overview?.accountTier || agyDesc?.accountTier || null;
  const enabledPluginsCount = (overview?.plugins ?? []).filter((p) => p.enabled).length;
  const totalPluginsCount = overview?.plugins.length ?? 0;
  const totalMcpCount = overview?.mcpServers.length ?? 0;
  const totalRulesCount =
    (overview?.permissions.allow.length ?? 0) +
    (overview?.permissions.ask.length ?? 0) +
    (overview?.permissions.deny.length ?? 0);

  return (
    <div className="hub-section">
      <header className="hub-page-header-row">
        <div>
          <h2>AGY CLI Workspace</h2>
          <p className="muted-note">
            Manage your real Antigravity CLI account, installed plugins, MCP servers, and native{" "}
            <code>settings.json</code> rules.
          </p>
        </div>
        <button
          type="button"
          className="nova-btn nova-btn-ghost nova-btn-xs"
          disabled={loading}
          onClick={() => void loadOverview()}
        >
          <RefreshCw size={12} className={loading ? "spinning" : undefined} />
          <span>Refresh</span>
        </button>
      </header>

      {banner && (
        <StatusBanner
          tone={banner.tone}
          message={banner.text}
          onDismiss={() => setBanner(null)}
        />
      )}

      {/* 1. Installation, Account Tier & Guided Switch Account */}
      <section className="hub-card settings-group-card">
        <div className="settings-card-header-row">
          <div className="agy-admin-status-cluster">
            <Sparkles size={15} />
            <strong>Antigravity CLI</strong>
            {displayVersion && <span className="workspace-chip">v{displayVersion}</span>}
            {displayTier ? (
              <span className="badge-ok">{displayTier}</span>
            ) : loading ? (
              <span className="workspace-chip">Checking plan…</span>
            ) : null}
          </div>

          <div className="nova-btn-group">
            <button
              type="button"
              className="nova-btn nova-btn-ghost nova-btn-xs"
              disabled={loginPhase !== "idle" || !overview?.cliAvailable}
              title="Sign in or switch Google account via official `agy acp --login`"
              onClick={() => void handleStartSwitchAccount()}
            >
              <LogIn size={12} />
              <span>
                {loginPhase === "starting" ? "Opening browser…" : "Switch account"}
              </span>
            </button>
            <button
              type="button"
              className="nova-btn nova-btn-ghost nova-btn-xs"
              disabled={resettingWorkers || !overview?.cliAvailable}
              title="Recycle idle warm `agy acp` workers so account or MCP changes apply immediately"
              onClick={() => void handleResetWorkers()}
            >
              <RotateCcw size={12} className={resettingWorkers ? "spinning" : undefined} />
              <span>Reload workers</span>
            </button>
            <button
              type="button"
              className="nova-btn nova-btn-ghost nova-btn-xs"
              disabled={updatingCli || !overview?.cliAvailable}
              onClick={() => void handleRunUpdate()}
            >
              <ArrowUpCircle size={12} />
              <span>{updatingCli ? "Checking…" : "Check update"}</span>
            </button>
          </div>
        </div>

        {/* Guided OAuth Code Paste Drawer (shown only while switching account) */}
        {(loginPhase === "awaiting_code" || loginPhase === "completing") && (
          <div className="agy-login-drawer">
            <div className="agy-login-drawer-head">
              <div className="agy-login-drawer-title">
                <KeyRound size={13} />
                <strong>Complete Google Sign-In</strong>
              </div>
              {pendingAuthUrl && (
                <button
                  type="button"
                  className="nova-btn nova-btn-ghost nova-btn-xs"
                  onClick={() => void novaApi.openExternalUrl(pendingAuthUrl)}
                >
                  <ExternalLink size={11} />
                  <span>Open link again</span>
                </button>
              )}
            </div>
            <p className="muted-note" style={{ fontSize: 12, margin: 0 }}>
              Google Sign-In opened in your browser. Copy the authorization code or landing page
              URL — NOVA will auto-detect it from your clipboard, or paste it below:
            </p>
            {clipboardDetected && (
              <div className="agy-clipboard-detected">
                <ClipboardCheck size={12} />
                <span>Detected code from clipboard — completing sign-in…</span>
              </div>
            )}
            <div className="agy-login-form">
              <input
                type="text"
                className="nova-input"
                autoFocus
                disabled={loginPhase === "completing"}
                placeholder="Paste authorization code or callback URL…"
                value={authCodeInput}
                onChange={(e) => setAuthCodeInput(e.target.value)}
                onKeyDown={(e) => {
                  if (e.key === "Enter") void handleCompleteSwitchAccount();
                  if (e.key === "Escape") void handleCancelSwitchAccount();
                }}
              />
              <button
                type="button"
                className="nova-btn nova-btn-primary nova-btn-xs"
                disabled={!authCodeInput.trim() || loginPhase === "completing"}
                onClick={() => void handleCompleteSwitchAccount()}
              >
                {loginPhase === "completing" ? "Signing in…" : "Complete sign-in"}
              </button>
              <button
                type="button"
                className="nova-btn nova-btn-ghost nova-btn-xs"
                disabled={loginPhase === "completing"}
                onClick={() => void handleCancelSwitchAccount()}
              >
                Cancel
              </button>
            </div>
          </div>
        )}

        {(overview?.customAgents?.length ?? 0) > 0 && (
          <div className="agy-admin-subline">
            <span className="muted-note" style={{ fontSize: 11.5 }}>
              Custom agents
            </span>
            <div className="agy-admin-chip-row">
              {overview!.customAgents.map((ag) => (
                <span key={ag} className="workspace-chip">
                  {ag}
                </span>
              ))}
            </div>
          </div>
        )}
      </section>

      {/* 2. Segmented Workspace Manager (Plugins | MCP | Permission Rules) */}
      <div className="settings-segmented-bar" role="tablist" aria-label="AGY CLI sections">
        <button
          type="button"
          role="tab"
          aria-selected={activeSubTab === "plugins"}
          className={`settings-seg-btn ${activeSubTab === "plugins" ? "is-active" : ""}`}
          onClick={() => setActiveSubTab("plugins")}
        >
          <Package size={13} />
          <span>Plugins &amp; Skills</span>
          <span className="settings-seg-count">
            {enabledPluginsCount}/{totalPluginsCount}
          </span>
        </button>
        <button
          type="button"
          role="tab"
          aria-selected={activeSubTab === "mcp"}
          className={`settings-seg-btn ${activeSubTab === "mcp" ? "is-active" : ""}`}
          onClick={() => setActiveSubTab("mcp")}
        >
          <Server size={13} />
          <span>MCP Servers</span>
          <span className="settings-seg-count">{totalMcpCount}</span>
        </button>
        <button
          type="button"
          role="tab"
          aria-selected={activeSubTab === "permissions"}
          className={`settings-seg-btn ${activeSubTab === "permissions" ? "is-active" : ""}`}
          onClick={() => setActiveSubTab("permissions")}
        >
          <Shield size={13} />
          <span>Permission Rules</span>
          <span className="settings-seg-count">{totalRulesCount}</span>
        </button>
      </div>

      {/* TAB A: PLUGINS & SKILLS */}
      {activeSubTab === "plugins" && (
        <section className="hub-card settings-group-card" role="tabpanel">
          <div className="settings-card-header-row">
            <div>
              <div className="settings-group-label" style={{ marginBottom: 2 }}>
                Installed Plugins
              </div>
              <div className="muted-note" style={{ fontSize: 11.5 }}>
                Toggling a plugin updates your <code>/</code> skills list live.
              </div>
            </div>
            <div className="history-search-box" style={{ minWidth: 210 }}>
              <Search size={12} />
              <input
                type="text"
                placeholder="Filter plugins or skills…"
                value={pluginQuery}
                onChange={(e) => setPluginQuery(e.target.value)}
              />
            </div>
          </div>

          <div className="agy-plugin-list">
            {loading && !overview && (
              <div className="settings-empty-note">Loading installed plugins…</div>
            )}
            {!loading && filteredPlugins.length === 0 && (
              <div className="settings-empty-note">No plugins match your filter.</div>
            )}
            {filteredPlugins.map((plugin) => (
              <div key={plugin.name} className="agy-plugin-row">
                <div className="agy-plugin-info">
                  <div className="agy-plugin-title-row">
                    <strong>{plugin.name}</strong>
                    {plugin.version && <span className="muted-note">v{plugin.version}</span>}
                  </div>
                  <div className="agy-plugin-meta">
                    {plugin.skills.length > 0 && (
                      <span>
                        {plugin.skills.length} skill{plugin.skills.length === 1 ? "" : "s"}
                      </span>
                    )}
                    {plugin.mcpServers.length > 0 && (
                      <span>
                        {plugin.mcpServers.length} MCP server
                        {plugin.mcpServers.length === 1 ? "" : "s"}
                      </span>
                    )}
                    {plugin.agents.length > 0 && (
                      <span>
                        {plugin.agents.length} agent{plugin.agents.length === 1 ? "" : "s"}
                      </span>
                    )}
                    {plugin.source && <span>{plugin.source}</span>}
                  </div>
                </div>
                <NovaSwitch
                  ariaLabel={`${plugin.enabled ? "Disable" : "Enable"} ${plugin.name}`}
                  checked={plugin.enabled}
                  disabled={togglingPlugin === plugin.name}
                  onChange={(checked) => void handleTogglePlugin(plugin.name, checked)}
                />
              </div>
            ))}
          </div>
        </section>
      )}

      {/* TAB B: MCP SERVERS */}
      {activeSubTab === "mcp" && (
        <section className="hub-card settings-group-card" role="tabpanel">
          <div>
            <div className="settings-group-label" style={{ marginBottom: 2 }}>
              MCP Servers
            </div>
            <div className="muted-note" style={{ fontSize: 11.5 }}>
              User servers from <code>~/.gemini/config/mcp_config.json</code> plus plugin-bundled
              servers.
            </div>
          </div>

          <div className="agy-mcp-form">
            <input
              type="text"
              className="nova-input"
              placeholder="Name (e.g. github)"
              value={mcpName}
              onChange={(e) => setMcpName(e.target.value)}
            />
            <input
              type="text"
              className="nova-input"
              placeholder="Command or https:// URL"
              value={mcpTarget}
              onChange={(e) => setMcpTarget(e.target.value)}
            />
            <input
              type="text"
              className="nova-input"
              placeholder="Optional args"
              value={mcpArgs}
              onChange={(e) => setMcpArgs(e.target.value)}
            />
            <button
              type="button"
              className="nova-btn nova-btn-primary nova-btn-xs"
              disabled={!mcpName.trim() || !mcpTarget.trim() || mutatingMcp}
              onClick={() => void handleAddMcp()}
            >
              <Plus size={13} />
              <span>Add MCP</span>
            </button>
          </div>

          <div className="agy-plugin-list">
            {(overview?.mcpServers ?? []).length === 0 ? (
              <div className="settings-empty-note">No MCP servers configured.</div>
            ) : (
              (overview?.mcpServers ?? []).map((srv) => (
                <div key={`${srv.source}:${srv.name}`} className="agy-plugin-row">
                  <div className="agy-plugin-info">
                    <div className="agy-plugin-title-row">
                      <strong>{srv.name}</strong>
                      <span className={srv.enabled ? "badge-ok" : "badge-warn"}>
                        {srv.enabled ? "Active" : "Disabled"}
                      </span>
                      <span className="workspace-chip">{srv.source}</span>
                    </div>
                    {(srv.command || srv.url) && (
                      <div className="agy-plugin-meta">
                        <code>{srv.url || srv.command}</code>
                      </div>
                    )}
                  </div>
                  {!srv.managedByPlugin && (
                    <div className="nova-btn-group">
                      <button
                        type="button"
                        className="nova-btn nova-btn-ghost nova-btn-xs"
                        disabled={mutatingMcp}
                        onClick={() =>
                          void handleMcpAction(srv.enabled ? "disable" : "enable", srv.name)
                        }
                      >
                        {srv.enabled ? "Disable" : "Enable"}
                      </button>
                      <button
                        type="button"
                        className="nova-btn nova-btn-deny nova-btn-xs"
                        title="Remove MCP server"
                        disabled={mutatingMcp}
                        onClick={() => void handleMcpAction("remove", srv.name)}
                      >
                        <Trash2 size={11} />
                      </button>
                    </div>
                  )}
                </div>
              ))
            )}
          </div>
        </section>
      )}

      {/* TAB C: NATIVE PERMISSION RULES */}
      {activeSubTab === "permissions" && (
        <section className="hub-card settings-group-card" role="tabpanel">
          <div>
            <div className="settings-group-label" style={{ marginBottom: 2 }}>
              Native AGY CLI Permission Rules
            </div>
            <div className="muted-note" style={{ fontSize: 11.5 }}>
              Stored in{" "}
              <code className="settings-inline-code">
                {overview?.permissions.settingsPath || "~/.gemini/antigravity-cli/settings.json"}
              </code>{" "}
              · Precedence: <strong>Deny &gt; Ask &gt; Allow</strong>
            </div>
          </div>

          <div className="agy-rule-form">
            <select
              className="nova-select"
              value={ruleList}
              onChange={(e) => setRuleList(e.target.value as "allow" | "ask" | "deny")}
              aria-label="Rule list"
            >
              <option value="allow">Allow</option>
              <option value="ask">Ask</option>
              <option value="deny">Deny</option>
            </select>
            <input
              type="text"
              className="nova-input"
              placeholder="e.g. command(npm test) or write_file(src/)"
              value={ruleInput}
              onChange={(e) => setRuleInput(e.target.value)}
              onKeyDown={(e) => {
                if (e.key === "Enter") void handleAddRule();
              }}
            />
            <button
              type="button"
              className="nova-btn nova-btn-primary nova-btn-xs"
              disabled={!ruleInput.trim() || mutatingRule}
              onClick={() => void handleAddRule()}
            >
              <Plus size={13} />
              <span>Add</span>
            </button>
          </div>

          <div className="agy-rules-columns">
            {(["allow", "ask", "deny"] as const).map((bucket) => {
              const entries = overview?.permissions?.[bucket] ?? [];
              return (
                <div key={bucket} className="agy-rule-bucket">
                  <div className={`agy-rule-bucket-title is-${bucket}`}>
                    {bucket.toUpperCase()} ({entries.length})
                  </div>
                  {entries.length === 0 ? (
                    <div className="muted-note" style={{ fontSize: 11.5 }}>
                      None
                    </div>
                  ) : (
                    <div className="agy-rule-chips">
                      {entries.map((r) => (
                        <span key={r} className="agy-rule-chip">
                          <code>{r}</code>
                          <button
                            type="button"
                            title="Remove rule"
                            disabled={mutatingRule}
                            onClick={() => void handleRemoveRule(bucket, r)}
                          >
                            <Trash2 size={11} />
                          </button>
                        </span>
                      ))}
                    </div>
                  )}
                </div>
              );
            })}
          </div>
        </section>
      )}
    </div>
  );
};
