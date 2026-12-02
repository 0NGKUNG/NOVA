import React, { useCallback, useEffect, useMemo, useRef, useState } from "react";
import {
  ArrowUpCircle,
  Gauge,
  LogIn,
  Monitor,
  Package,
  Plus,
  RefreshCw,
  RotateCcw,
  Search,
  Server,
  Shield,
  SlidersHorizontal,
  Sparkles,
  Trash2,
} from "lucide-react";
import { AgentUsageSnapshot, AgyAdminOverview, NovaSnapshot } from "../types";
import { novaApi } from "../lib/novaClient";
import {
  getCachedAgentUsage,
  invalidateAndRefreshAgentUsage,
  primeAgentUsage,
} from "../agents/usageCache";
import {
  AgySavedAccountSlot,
  AgySwitchCommitAction,
  commitAgyAccountSwitch,
  compareAgyUsageSnapshots,
  findAgySlotByEmail,
  isDefaultAgySlotLabel,
  loadAgyAccountLedger,
  loadPendingExternalAgySwitch,
  setAgyAccountSyncPaused,
  syncActiveAgyAccountUsage,
} from "../agents/agyAccountSnapshots";
import {
  AgySwitchAccountModal,
  AgySwitchConfirmContext,
  AgySwitchModalPhase,
} from "./AgySwitchAccountModal";
import { NovaSelect, NovaSwitch, StatusBanner } from "./NovaSwitch";

function isLikelyGoogleAuthPayload(raw: string): boolean {
  const s = raw.trim();
  if (s.length < 24 || s.length > 2048 || /[\r\n\s]/.test(s)) return false;
  // Standard OAuth callback URL containing ?code=... or &code=...
  if (/^https?:\/\/\S+[?&]code=[^&]+/i.test(s)) return true;
  // Standard Google OAuth authorization code prefix (e.g. `4/0A...`)
  if (/^4\/[A-Za-z0-9_/-]{20,}$/.test(s)) return true;
  return false;
}

export interface AgyAdminHeaderActions {
  cliAvailable: boolean;
  loginPhase: AgySwitchModalPhase;
  resettingWorkers: boolean;
  updatingCli: boolean;
  onStartSwitchAccount: () => void;
  onResetWorkers: () => void;
  onRunUpdate: () => void;
  onNotify?: (tone: "info" | "success" | "error", text: string) => void;
}

export interface AgyDesktopAppRailIntegration {
  hooksInstalled: boolean;
  hooksFileName: string;
  hooksJsonPath: string;
  approvalRulesCount: number;
  renderAppHooksPanel: () => React.ReactNode;
  renderAppRulesPanel: () => React.ReactNode;
}

export type AgyEmbeddedSubTab =
  | "defaults"
  | "quota"
  | "plugins"
  | "mcp"
  | "permissions"
  | "app_hooks"
  | "app_rules";

interface AgyWorkspaceAdminSectionProps {
  snapshot: NovaSnapshot;
  embedded?: boolean;
  renderRailHeader?: (admin: AgyAdminHeaderActions) => React.ReactNode;
  quotaBadge?: React.ReactNode;
  renderDefaultsTab?: () => React.ReactNode;
  renderQuotaTab?: (admin: AgyAdminHeaderActions) => React.ReactNode;
  desktopApp?: AgyDesktopAppRailIntegration;
  focusRequest?: { tab: AgyEmbeddedSubTab; token: number } | null;
}

type AdminSubTab = AgyEmbeddedSubTab;

export const AgyWorkspaceAdminSection: React.FC<AgyWorkspaceAdminSectionProps> = ({
  snapshot,
  embedded = false,
  renderRailHeader,
  quotaBadge,
  renderDefaultsTab,
  renderQuotaTab,
  desktopApp,
  focusRequest = null,
}) => {
  const [overview, setOverview] = useState<AgyAdminOverview | null>(null);
  const [loading, setLoading] = useState(true);
  const [banner, setBanner] = useState<{
    tone: "info" | "success" | "error";
    text: string;
  } | null>(null);
  const [activeSubTab, setActiveSubTab] = useState<AdminSubTab>(
    embedded ? (focusRequest?.tab ?? "defaults") : "plugins"
  );

  useEffect(() => {
    if (embedded && focusRequest?.token) {
      setActiveSubTab(focusRequest.tab);
    }
  }, [embedded, focusRequest?.tab, focusRequest?.token]);

  // Update CLI / Login / Workers state
  const [updatingCli, setUpdatingCli] = useState(false);
  const [resettingWorkers, setResettingWorkers] = useState(false);

  // Interactive 2-step `agy acp --login` modal state + clipboard auto-detect
  const [loginPhase, setLoginPhase] = useState<AgySwitchModalPhase>("idle");
  const [pendingAuthUrl, setPendingAuthUrl] = useState<string | null>(null);
  const [authCodeInput, setAuthCodeInput] = useState("");
  const [clipboardDetected, setClipboardDetected] = useState(false);
  const [loginError, setLoginError] = useState<string | null>(null);
  const [confirmContext, setConfirmContext] = useState<AgySwitchConfirmContext | null>(null);
  const baselineClipboardRef = useRef<string>("");
  const lastTriedClipboardRef = useRef<string>("");
  const frozenPreviousRef = useRef<AgySavedAccountSlot | null>(null);
  const pendingResultRef = useRef<{
    nextUsage: AgentUsageSnapshot | null;
    nextTier: string | null;
    nextFetchedAt: number;
    recycledWorkers: number;
    baseMessage: string;
  } | null>(null);

  useEffect(() => {
    return () => {
      setAgyAccountSyncPaused(false);
    };
  }, []);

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

  const commitAndFinishSwitch = useCallback(
    (
      action: AgySwitchCommitAction,
      renamePreviousLabel?: string | null,
      overridePending?: {
        frozenPrevious: AgySavedAccountSlot | null;
        nextUsage: AgentUsageSnapshot | null;
        nextTier: string | null;
        nextFetchedAt: number;
        recycledWorkers: number;
        baseMessage: string;
      }
    ) => {
      const pending = overridePending ?? (pendingResultRef.current
        ? { ...pendingResultRef.current, frozenPrevious: frozenPreviousRef.current }
        : null);
      const nextUsage = pending?.nextUsage ?? null;
      const nextTier = pending?.nextTier ?? null;
      const nextFetchedAt = pending?.nextFetchedAt ?? Date.now();
      const recycled = pending?.recycledWorkers ?? 0;

      const { activeSlot, archivedLabel } = commitAgyAccountSwitch({
        action,
        frozenPrevious: pending?.frozenPrevious ?? null,
        nextUsage,
        nextTier,
        capturedAt: nextFetchedAt,
        renamePreviousLabel,
      });

      setAgyAccountSyncPaused(false);
      frozenPreviousRef.current = null;
      pendingResultRef.current = null;
      setConfirmContext(null);
      setLoginPhase("idle");
      setPendingAuthUrl(null);
      setAuthCodeInput("");
      setClipboardDetected(false);
      setLoginError(null);

      if (nextUsage) {
        primeAgentUsage("agy", nextUsage, nextFetchedAt);
      } else {
        invalidateAndRefreshAgentUsage("agy");
      }

      const recycledNote =
        recycled > 0
          ? ` Recycled ${recycled} warm CLI worker${recycled === 1 ? "" : "s"}.`
          : "";
      const summary =
        action.kind === "same"
          ? `Signed in as ${activeSlot.label}.${recycledNote}`
          : archivedLabel
            ? `Switched to ${activeSlot.label}. Saved ${archivedLabel} under Other accounts.${recycledNote}`
            : `${pending?.baseMessage || "Signed in with Google."} Active: ${activeSlot.label}.${recycledNote}`;
      setBanner({ tone: "success", text: summary });
    },
    []
  );

  const finalizeAuthenticatedLogin = useCallback(
    async (res: {
      message?: string;
      detectedEmail?: string | null;
      recycledWorkers?: number;
      overview?: AgyAdminOverview;
    }) => {
      if (res.overview) setOverview(res.overview);
      setLoginPhase("fetching_usage");

      let nextUsage: AgentUsageSnapshot | null = null;
      let nextFetchedAt = Date.now();
      try {
        const usageRes = await novaApi.refreshAgentUsage("agy", true);
        if (usageRes.ok && usageRes.usage) {
          nextUsage = usageRes.usage;
          nextFetchedAt = Date.now();
        }
      } catch {
        // Proceed cleanly to account confirmation even if live usage probe hiccups
      }

      const nextTier = res.overview?.accountTier ?? agyDesc?.accountTier ?? null;
      const ledger = loadAgyAccountLedger();
      const currentActive =
        ledger.slots.find((s) => s.id === ledger.activeSlotId) ?? ledger.slots[0];
      const frozenPrevious = frozenPreviousRef.current ?? currentActive;
      const otherSlots = ledger.slots.filter((s) => s.id !== frozenPrevious.id);
      const comparison = compareAgyUsageSnapshots({
        prevUsage: frozenPrevious.usage,
        prevTier: frozenPrevious.tier,
        nextUsage,
        nextTier,
        otherSlots,
      });

      const detectedEmail = res.detectedEmail?.trim() || null;
      const pendingPayload = {
        frozenPrevious,
        nextUsage,
        nextTier,
        nextFetchedAt,
        recycledWorkers: res.recycledWorkers ?? 0,
        baseMessage: res.message || "Signed in with Google.",
      };

      // If CLI login output reported an exact email and it unambiguously identifies the account, auto-commit
      if (detectedEmail) {
        const emailMatch = findAgySlotByEmail(ledger, detectedEmail);
        if (emailMatch?.kind === "same") {
          commitAndFinishSwitch({ kind: "same" }, null, pendingPayload);
          return;
        }
        if (emailMatch?.kind === "existing") {
          commitAndFinishSwitch(
            { kind: "existing", slotId: emailMatch.slot.id },
            null,
            pendingPayload
          );
          return;
        }
        if (!isDefaultAgySlotLabel(frozenPrevious.label)) {
          commitAndFinishSwitch({ kind: "new", label: detectedEmail }, null, pendingPayload);
          return;
        }
      }

      pendingResultRef.current = {
        nextUsage,
        nextTier,
        nextFetchedAt,
        recycledWorkers: res.recycledWorkers ?? 0,
        baseMessage: res.message || "Signed in with Google.",
      };
      setConfirmContext({
        frozenPrevious,
        otherSlots,
        nextUsage,
        nextTier,
        detectedEmail,
        comparison,
      });
      setLoginPhase("confirm_account");
    },
    [agyDesc?.accountTier, commitAndFinishSwitch]
  );

  const submitAuthCode = useCallback(
    async (rawCode: string, _fromClipboard = false) => {
      const clean = rawCode.trim();
      if (!clean) return;
      setLoginPhase("completing");
      setLoginError(null);
      try {
        const res = await novaApi.completeAgyLogin(clean);
        if (res.ok) {
          setPendingAuthUrl(null);
          setAuthCodeInput("");
          setClipboardDetected(false);
          await finalizeAuthenticatedLogin(res);
        } else {
          setAgyAccountSyncPaused(false);
          setPendingAuthUrl(null);
          setClipboardDetected(false);
          setLoginError(res.error || "Sign-in failed. Try again with a fresh Google code.");
          setLoginPhase("error");
        }
      } catch (err) {
        setAgyAccountSyncPaused(false);
        setPendingAuthUrl(null);
        setClipboardDetected(false);
        setLoginError(err instanceof Error ? err.message : "Sign-in failed.");
        setLoginPhase("error");
      }
    },
    [finalizeAuthenticatedLogin]
  );

  const handleStartSwitchAccount = async (allowFromError = false) => {
    if (loginPhase !== "idle" && !(allowFromError && loginPhase === "error")) return;
    setConfirmContext(null);
    pendingResultRef.current = null;
    setLoginError(null);
    setLoginPhase("starting");
    setBanner(null);
    setAuthCodeInput("");
    setClipboardDetected(false);
    lastTriedClipboardRef.current = "";

    const preLiveTier = overview?.accountTier ?? agyDesc?.accountTier ?? null;
    const initialCached = getCachedAgentUsage("agy");
    if (!loadPendingExternalAgySwitch() && (!initialCached || Date.now() - initialCached.fetchedAt > 15_000)) {
      const freshRes = await Promise.race([
        novaApi.refreshAgentUsage("agy", true).catch(() => null),
        new Promise<null>((resolve) => window.setTimeout(() => resolve(null), 4000)),
      ]);
      if (freshRes?.ok && freshRes.usage) {
        const nowTs = Date.now();
        primeAgentUsage("agy", freshRes.usage, nowTs);
        syncActiveAgyAccountUsage(freshRes.usage, nowTs, preLiveTier);
      }
    }

    const currentLedger = loadAgyAccountLedger();
    const activeSlot =
      currentLedger.slots.find((s) => s.id === currentLedger.activeSlotId) ??
      currentLedger.slots[0];
    const cachedLive = getCachedAgentUsage("agy");
    const liveTier = overview?.accountTier ?? agyDesc?.accountTier ?? activeSlot.tier ?? null;
    const pendingExt = loadPendingExternalAgySwitch();
    const preserveFrozenSlot = Boolean(
      pendingExt && pendingExt.previousSlotId === activeSlot.id && activeSlot.usage
    );
    frozenPreviousRef.current = preserveFrozenSlot
      ? { ...activeSlot }
      : {
          ...activeSlot,
          tier: liveTier,
          usage: cachedLive?.data ?? activeSlot.usage,
          capturedAt:
            cachedLive && cachedLive.fetchedAt > (activeSlot.capturedAt || 0)
              ? cachedLive.fetchedAt
              : activeSlot.capturedAt,
        };

    setAgyAccountSyncPaused(true);
    try {
      const cb = await novaApi.readClipboardText().catch(() => ({ ok: false, text: null }));
      baselineClipboardRef.current = (cb.text ?? "").trim();
      const res = await novaApi.startAgyLogin();
      if (!res.ok) {
        setAgyAccountSyncPaused(false);
        setLoginError(res.error || "Could not start Google sign-in.");
        setLoginPhase("error");
        return;
      }
      if (res.status === "completed") {
        await finalizeAuthenticatedLogin(res);
        return;
      }
      setPendingAuthUrl(res.authUrl || null);
      setLoginPhase("awaiting_code");
    } catch (err) {
      setAgyAccountSyncPaused(false);
      setLoginError(err instanceof Error ? err.message : "Could not start Google sign-in.");
      setLoginPhase("error");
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
    setAgyAccountSyncPaused(false);
    frozenPreviousRef.current = null;
    pendingResultRef.current = null;
    setConfirmContext(null);
    setLoginError(null);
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

  const switchModal = (
    <AgySwitchAccountModal
      phase={loginPhase}
      authUrl={pendingAuthUrl}
      authCodeInput={authCodeInput}
      clipboardDetected={clipboardDetected}
      errorMessage={loginError}
      confirmContext={confirmContext}
      onAuthCodeChange={setAuthCodeInput}
      onSubmitAuthCode={() => void handleCompleteSwitchAccount()}
      onCancel={() => void handleCancelSwitchAccount()}
      onRetry={() => void handleStartSwitchAccount(true)}
      onCommitAccount={(action, renamePrev) => commitAndFinishSwitch(action, renamePrev)}
    />
  );

  const adminActions: AgyAdminHeaderActions = {
    cliAvailable: Boolean(overview?.cliAvailable ?? agyDesc?.available),
    loginPhase,
    resettingWorkers,
    updatingCli,
    onStartSwitchAccount: () => void handleStartSwitchAccount(false),
    onResetWorkers: () => void handleResetWorkers(),
    onRunUpdate: () => void handleRunUpdate(),
    onNotify: (tone, text) => {
      setBanner(null);
      window.setTimeout(() => setBanner({ tone, text }), 0);
    },
  };

  const renderPluginsPanel = (inRail: boolean) => (
    <section
      className={inRail ? "agent-rail-panel agent-panel-enter" : "hub-card settings-group-card"}
      role="tabpanel"
    >
      {inRail ? (
        <div className="agent-rail-panel-head">
          <div>
            <h3>Plugins &amp; Skills</h3>
            <p className="agent-rail-panel-desc">
              {enabledPluginsCount} of {totalPluginsCount} enabled in Antigravity CLI
            </p>
          </div>
          <div className="agent-rail-panel-head-actions">
            <div className="history-search-box" style={{ minWidth: 200 }}>
              <Search size={12} />
              <input
                type="text"
                placeholder="Search plugins and skills…"
                value={pluginQuery}
                onChange={(e) => setPluginQuery(e.target.value)}
              />
            </div>
            <button
              type="button"
              className="nova-btn nova-btn-ghost nova-btn-xs"
              disabled={loading}
              title="Reload installed plugins and skills"
              onClick={() => void loadOverview()}
            >
              <RefreshCw size={12} className={loading ? "spinning" : undefined} />
              <span>Refresh</span>
            </button>
          </div>
        </div>
      ) : (
        <div className="settings-card-header-row agy-plugin-toolbar">
          <div className="history-search-box" style={{ minWidth: 220 }}>
            <Search size={12} />
            <input
              type="text"
              placeholder="Search plugins and skills…"
              value={pluginQuery}
              onChange={(e) => setPluginQuery(e.target.value)}
            />
          </div>
        </div>
      )}

      <div className="agy-plugin-list">
        {loading && !overview && (
          <div className="settings-empty-note">Loading installed plugins…</div>
        )}
        {!loading && filteredPlugins.length === 0 && (
          <div className="settings-empty-note">No plugins match your filter.</div>
        )}
        {filteredPlugins.map((plugin) => (
          <div
            key={plugin.name}
            className="agy-plugin-row"
            title={plugin.source ? `Source: ${plugin.source}` : undefined}
          >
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
  );

  const renderMcpPanel = (inRail: boolean) => (
    <section
      className={inRail ? "agent-rail-panel agent-panel-enter" : "hub-card settings-group-card"}
      role="tabpanel"
    >
      {inRail && (
        <div className="agent-rail-panel-head">
          <div>
            <h3>MCP Servers</h3>
            <p className="agent-rail-panel-desc">
              {totalMcpCount} configured server{totalMcpCount === 1 ? "" : "s"} synced with AGY CLI
            </p>
          </div>
          <button
            type="button"
            className="nova-btn nova-btn-ghost nova-btn-xs"
            disabled={loading}
            title="Reload MCP servers"
            onClick={() => void loadOverview()}
          >
            <RefreshCw size={12} className={loading ? "spinning" : undefined} />
            <span>Refresh</span>
          </button>
        </div>
      )}

      <div className="agy-mcp-form">
        <input
          type="text"
          className="nova-input"
          placeholder="Server name"
          value={mcpName}
          onChange={(e) => setMcpName(e.target.value)}
        />
        <input
          type="text"
          className="nova-input"
          placeholder="Command or URL"
          value={mcpTarget}
          onChange={(e) => setMcpTarget(e.target.value)}
        />
        <input
          type="text"
          className="nova-input"
          placeholder="Arguments (optional)"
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
                    aria-label={`Remove ${srv.name}`}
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
  );

  const renderPermissionsPanel = (inRail: boolean) => (
    <section
      className={inRail ? "agent-rail-panel agent-panel-enter" : "hub-card settings-group-card"}
      role="tabpanel"
    >
      {inRail && (
        <div className="agent-rail-panel-head">
          <div>
            <h3>CLI Permission Rules</h3>
            <p className="agent-rail-panel-desc">
              Native Allow, Ask, and Deny command overrides synced with settings.json
            </p>
          </div>
          <button
            type="button"
            className="nova-btn nova-btn-ghost nova-btn-xs"
            disabled={loading}
            title="Reload CLI permission rules"
            onClick={() => void loadOverview()}
          >
            <RefreshCw size={12} className={loading ? "spinning" : undefined} />
            <span>Refresh</span>
          </button>
        </div>
      )}

      <div className="agy-rule-form">
        <NovaSelect
          ariaLabel="Rule list"
          value={ruleList}
          options={[
            { value: "allow", label: "Allow" },
            { value: "ask", label: "Ask" },
            { value: "deny", label: "Deny" },
          ]}
          onChange={(next) => setRuleList(next as "allow" | "ask" | "deny")}
        />
        <input
          type="text"
          className="nova-input"
          placeholder="command(npm test) or write_file(src/)"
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
                <div className="muted-note" style={{ fontSize: 12 }}>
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
                        aria-label={`Remove rule ${r}`}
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
      <div
        className="agy-permissions-meta"
        title={`Rules stored in ${overview?.permissions.settingsPath || "~/.gemini/antigravity-cli/settings.json"}`}
      >
        Rule order: <strong>Deny</strong> → <strong>Ask</strong> → <strong>Allow</strong>
      </div>
    </section>
  );

  // Embedded Option 09 + Grouped CLI / Desktop App Left Category Rail
  if (embedded) {
    return (
      <div
        className="agent-rail-layout agent-panel-enter"
        role="tabpanel"
        id="agent-panel-agy"
        aria-labelledby="agent-tab-agy"
      >
        <aside className="agent-rail-sidebar">
          {renderRailHeader?.(adminActions)}

          <nav
            className="agent-rail-nav"
            role="tablist"
            aria-orientation="vertical"
            aria-label="Antigravity sections"
          >
            <div className="agent-rail-group-label">CLI</div>

            {renderDefaultsTab && (
              <button
                type="button"
                role="tab"
                aria-selected={activeSubTab === "defaults"}
                className={`agent-rail-nav-btn ${activeSubTab === "defaults" ? "is-active" : ""}`}
                onClick={() => setActiveSubTab("defaults")}
              >
                <span className="agent-rail-nav-label">
                  <SlidersHorizontal size={14} />
                  <span>Defaults</span>
                </span>
              </button>
            )}
            {renderQuotaTab && (
              <button
                type="button"
                role="tab"
                aria-selected={activeSubTab === "quota"}
                className={`agent-rail-nav-btn ${activeSubTab === "quota" ? "is-active" : ""}`}
                onClick={() => setActiveSubTab("quota")}
              >
                <span className="agent-rail-nav-label">
                  <Gauge size={14} />
                  <span>Quota &amp; Account</span>
                </span>
                {quotaBadge}
              </button>
            )}
            <button
              type="button"
              role="tab"
              aria-selected={activeSubTab === "plugins"}
              className={`agent-rail-nav-btn ${activeSubTab === "plugins" ? "is-active" : ""}`}
              onClick={() => setActiveSubTab("plugins")}
            >
              <span className="agent-rail-nav-label">
                <Package size={14} />
                <span>Plugins &amp; Skills</span>
              </span>
              <span className={`agent-rail-count ${totalPluginsCount === 0 ? "is-zero" : ""}`}>
                {enabledPluginsCount}/{totalPluginsCount}
              </span>
            </button>
            <button
              type="button"
              role="tab"
              aria-selected={activeSubTab === "mcp"}
              className={`agent-rail-nav-btn ${activeSubTab === "mcp" ? "is-active" : ""}`}
              onClick={() => setActiveSubTab("mcp")}
            >
              <span className="agent-rail-nav-label">
                <Server size={14} />
                <span>MCP Servers</span>
              </span>
              <span className={`agent-rail-count ${totalMcpCount === 0 ? "is-zero" : ""}`}>
                {totalMcpCount}
              </span>
            </button>
            <button
              type="button"
              role="tab"
              aria-selected={activeSubTab === "permissions"}
              className={`agent-rail-nav-btn ${activeSubTab === "permissions" ? "is-active" : ""}`}
              onClick={() => setActiveSubTab("permissions")}
            >
              <span className="agent-rail-nav-label">
                <Shield size={14} />
                <span>CLI Rules</span>
              </span>
              <span className={`agent-rail-count ${totalRulesCount === 0 ? "is-zero" : ""}`}>
                {totalRulesCount}
              </span>
            </button>

            {desktopApp && (
              <>
                <div className="agent-rail-group-label is-spaced">Desktop App</div>
                <button
                  type="button"
                  role="tab"
                  aria-selected={activeSubTab === "app_hooks"}
                  className={`agent-rail-nav-btn ${activeSubTab === "app_hooks" ? "is-active" : ""}`}
                  onClick={() => setActiveSubTab("app_hooks")}
                >
                  <span className="agent-rail-nav-label">
                    <Monitor size={14} />
                    <span>App &amp; Hooks</span>
                  </span>
                </button>
                <button
                  type="button"
                  role="tab"
                  aria-selected={activeSubTab === "app_rules"}
                  className={`agent-rail-nav-btn ${activeSubTab === "app_rules" ? "is-active" : ""}`}
                  onClick={() => setActiveSubTab("app_rules")}
                >
                  <span className="agent-rail-nav-label">
                    <Shield size={14} />
                    <span>Approval Rules</span>
                  </span>
                  <span
                    className={`agent-rail-count ${desktopApp.approvalRulesCount === 0 ? "is-zero" : ""}`}
                  >
                    {desktopApp.approvalRulesCount}
                  </span>
                </button>
              </>
            )}
          </nav>
        </aside>

        <div className="agent-rail-content">
          {banner && (
            <StatusBanner
              tone={banner.tone}
              message={banner.text}
              onDismiss={() => setBanner(null)}
            />
          )}

          {activeSubTab === "defaults" && renderDefaultsTab && renderDefaultsTab()}
          {activeSubTab === "quota" && renderQuotaTab && renderQuotaTab(adminActions)}
          {activeSubTab === "plugins" && renderPluginsPanel(true)}
          {activeSubTab === "mcp" && renderMcpPanel(true)}
          {activeSubTab === "permissions" && renderPermissionsPanel(true)}
          {activeSubTab === "app_hooks" && desktopApp?.renderAppHooksPanel()}
          {activeSubTab === "app_rules" && desktopApp?.renderAppRulesPanel()}
        </div>
        {switchModal}
      </div>
    );
  }

  // Standalone fallback layout
  return (
    <div className="hub-section">
      <header className="hub-page-header-row">
        <div>
          <h2>AGY CLI Workspace</h2>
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
              <span>{loginPhase === "starting" ? "Opening browser…" : "Switch account"}</span>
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

        {switchModal}

        {(overview?.customAgents?.length ?? 0) > 0 && (
          <div className="agy-admin-subline">
            <span className="muted-note" style={{ fontSize: 12 }}>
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

      <div className="agy-subtab-toolbar">
        <div className="settings-segmented-bar" role="tablist" aria-label="Antigravity CLI sections">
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
      </div>

      {activeSubTab === "plugins" && renderPluginsPanel(false)}
      {activeSubTab === "mcp" && renderMcpPanel(false)}
      {activeSubTab === "permissions" && renderPermissionsPanel(false)}
    </div>
  );
};
