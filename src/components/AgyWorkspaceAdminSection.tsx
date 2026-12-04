import React, { useCallback, useEffect, useMemo, useRef, useState } from "react";
import {
  ArrowUpCircle,
  Bot,
  ChevronDown,
  ChevronRight,
  Download,
  ExternalLink,
  FileCode2,
  FolderOpen,
  FolderPlus,
  Gauge,
  HardDrive,
  LogIn,
  Monitor,
  Package,
  Pencil,
  Plus,
  Radio,
  RefreshCw,
  RotateCcw,
  Save,
  Search,
  Server,
  Shield,
  SlidersHorizontal,
  Sparkles,
  Trash2,
  X,
} from "lucide-react";
import {
  AgentUsageSnapshot,
  AgyAdminOverview,
  AgyDesktopAppPolicies,
  NovaSnapshot,
} from "../types";
import { novaApi } from "../lib/novaClient";
import { pickDirectoryDialog } from "../lib/nativeDialog";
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
  if (/^https?:\/\/\S+[?&]code=[^&]+/i.test(s)) return true;
  if (/^4\/[A-Za-z0-9_/-]{20,}$/.test(s)) return true;
  return false;
}

function normalizePathCompare(p: string): string {
  return p.trim().replace(/[\\/]+$/, "").toLowerCase();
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
  renderAppHooksPanel: (desktopPolicies?: AgyDesktopAppPolicies) => React.ReactNode;
  renderAppRulesPanel: () => React.ReactNode;
}

export type AgyEmbeddedSubTab =
  | "defaults"
  | "quota"
  | "plugins"
  | "skills"
  | "rules"
  | "mcp"
  | "permissions"
  | "storage"
  | "app_hooks"
  | "app_rules";

export interface AgyDefaultsCliExtras {
  telemetryEnabled: boolean;
  telemetryDisabled: boolean;
  onToggleTelemetry: (enabled: boolean) => void;
}

interface AgyWorkspaceAdminSectionProps {
  snapshot: NovaSnapshot;
  embedded?: boolean;
  renderRailHeader?: (admin: AgyAdminHeaderActions) => React.ReactNode;
  quotaBadge?: React.ReactNode;
  renderDefaultsTab?: (cliExtras?: AgyDefaultsCliExtras) => React.ReactNode;
  renderQuotaTab?: (admin: AgyAdminHeaderActions) => React.ReactNode;
  desktopApp?: AgyDesktopAppRailIntegration;
  focusRequest?: { tab: AgyEmbeddedSubTab; token: number } | null;
}

type AdminSubTab = AgyEmbeddedSubTab;
type SkillScopeFilter = "all" | "workspace" | "global" | "plugin";

const AGY_RAIL_ORDER: AdminSubTab[] = [
  "quota",
  "plugins",
  "skills",
  "rules",
  "mcp",
  "defaults",
  "permissions",
  "storage",
  "app_hooks",
  "app_rules",
];

interface InlineEditorState {
  title: string;
  subtitle: string;
  filePath: string;
  content: string;
  originalContent: string;
  editable: boolean;
  loading: boolean;
  saving: boolean;
  confirmDelete: boolean;
}

const RULE_QUICK_PRESETS = [
  "command(git status)",
  "command(npm test)",
  "command(cargo test)",
  "write_file(src/)",
];

const CLEAN_PRESETS = [
  { value: "30d:10", label: "Older than 30 days (keep 10 newest)", olderThan: "30d", keepRecent: 10 },
  { value: "14d:10", label: "Older than 14 days (keep 10 newest)", olderThan: "14d", keepRecent: 10 },
  { value: "7d:5", label: "Older than 7 days (keep 5 newest)", olderThan: "7d", keepRecent: 5 },
];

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
  const activeSubTabRef = useRef(activeSubTab);
  activeSubTabRef.current = activeSubTab;
  const lastHandledFocusTokenRef = useRef<number | null>(
    embedded && focusRequest?.token ? focusRequest.token : null
  );
  const [railSwitchSeq, setRailSwitchSeq] = useState(0);
  const [railDir, setRailDir] = useState<"down" | "up">("down");

  const switchSubTab = useCallback(
    (next: AdminSubTab) => {
      if (next !== activeSubTab) {
        setRailDir(
          AGY_RAIL_ORDER.indexOf(next) >= AGY_RAIL_ORDER.indexOf(activeSubTab) ? "down" : "up"
        );
        setRailSwitchSeq((n) => n + 1);
        setActiveSubTab(next);
        setEditor(null);
      }
    },
    [activeSubTab]
  );

  // Selected workspace for viewing/editing workspace skills, agents, and rules
  const [selectedWorkspace, setSelectedWorkspace] = useState<string>(
    () => snapshot.recentWorkspaces?.[0]?.path ?? ""
  );
  const [customWorkspaces, setCustomWorkspaces] = useState<string[]>([]);

  useEffect(() => {
    if (!embedded || !focusRequest?.token) return;
    if (lastHandledFocusTokenRef.current === focusRequest.token) return;
    lastHandledFocusTokenRef.current = focusRequest.token;
    const prev = activeSubTabRef.current;
    if (focusRequest.tab !== prev) {
      setRailDir(
        AGY_RAIL_ORDER.indexOf(focusRequest.tab) >= AGY_RAIL_ORDER.indexOf(prev) ? "down" : "up"
      );
      setRailSwitchSeq((n) => n + 1);
      setActiveSubTab(focusRequest.tab);
      setEditor(null);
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

  // Plugins search & install state
  const [pluginQuery, setPluginQuery] = useState("");
  const [togglingPlugin, setTogglingPlugin] = useState<string | null>(null);
  const [expandedPlugin, setExpandedPlugin] = useState<string | null>(null);
  const [installOpen, setInstallOpen] = useState(false);
  const [installTarget, setInstallTarget] = useState("");
  const [managingPlugin, setManagingPlugin] = useState(false);
  const [confirmUninstallPlugin, setConfirmUninstallPlugin] = useState<string | null>(null);

  // Skills & Agents state
  const [skillFilter, setSkillFilter] = useState<SkillScopeFilter>("all");
  const [skillQuery, setSkillQuery] = useState("");
  const [createKind, setCreateKind] = useState<"skill" | "agent" | null>(null);
  const [createScope, setCreateScope] = useState<"global" | "workspace">("global");
  const [createName, setCreateName] = useState("");
  const [createDesc, setCreateDesc] = useState("");
  const [createBody, setCreateBody] = useState("");
  const [creatingItem, setCreatingItem] = useState(false);
  const [editor, setEditor] = useState<InlineEditorState | null>(null);

  // Native settings.json rule & workspace editor state
  const [ruleList, setRuleList] = useState<"allow" | "ask" | "deny">("allow");
  const [ruleInput, setRuleInput] = useState("");
  const [mutatingRule, setMutatingRule] = useState(false);
  const [mutatingCliSettings, setMutatingCliSettings] = useState(false);

  // MCP add/manage state
  const [mcpName, setMcpName] = useState("");
  const [mcpTarget, setMcpTarget] = useState("");
  const [mcpArgs, setMcpArgs] = useState("");
  const [mcpEnvText, setMcpEnvText] = useState("");
  const [mcpHeadersText, setMcpHeadersText] = useState("");
  const [mcpAdvancedOpen, setMcpAdvancedOpen] = useState(false);
  const [mutatingMcp, setMutatingMcp] = useState(false);

  // Conversations & Remote Control maintenance state
  const [convBusy, setConvBusy] = useState(false);
  const [cleanOpen, setCleanOpen] = useState(false);
  const [cleanPresetKey, setCleanPresetKey] = useState("30d:10");
  const [cleanPreviewOutput, setCleanPreviewOutput] = useState<string | null>(null);
  const [confirmDeleteBackups, setConfirmDeleteBackups] = useState(false);
  const [rcInstanceInput, setRcInstanceInput] = useState("");
  const [rcBusy, setRcBusy] = useState(false);

  const loadOverview = useCallback(
    async (wsOverride?: string) => {
      const targetWs = wsOverride !== undefined ? wsOverride : selectedWorkspace;
      setLoading(true);
      try {
        const res = await novaApi.getAgyAdminOverview(targetWs || undefined);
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
    },
    [selectedWorkspace]
  );

  useEffect(() => {
    void loadOverview(selectedWorkspace);
  }, [loadOverview, selectedWorkspace]);

  const agyDesc = useMemo(
    () => snapshot.agents?.find((a) => a.id === "agy") ?? null,
    [snapshot.agents]
  );

  const workspaceOptions = useMemo(() => {
    const seen = new Set<string>();
    const opts: Array<{ value: string; label: string; hint?: string }> = [
      { value: "", label: "Global only", hint: "~/.gemini/config" },
    ];
    const pushWs = (path: string, name?: string) => {
      const clean = path.trim();
      if (!clean) return;
      const key = normalizePathCompare(clean);
      if (seen.has(key)) return;
      seen.add(key);
      const short = name || clean.split(/[\\/]/).filter(Boolean).pop() || clean;
      opts.push({ value: clean, label: short, hint: clean });
    };
    for (const w of snapshot.recentWorkspaces ?? []) {
      pushWs(w.path, w.name);
    }
    for (const c of customWorkspaces) {
      pushWs(c);
    }
    if (selectedWorkspace) pushWs(selectedWorkspace);
    opts.push({ value: "__pick__", label: "Choose folder…", hint: "Browse workspace" });
    return opts;
  }, [snapshot.recentWorkspaces, customWorkspaces, selectedWorkspace]);

  const handleWorkspaceScopeChange = async (val: string) => {
    if (val === "__pick__") {
      const picked = await pickDirectoryDialog("Select Antigravity workspace folder");
      if (picked) {
        setCustomWorkspaces((prev) =>
          prev.some((p) => normalizePathCompare(p) === normalizePathCompare(picked))
            ? prev
            : [...prev, picked]
        );
        setSelectedWorkspace(picked);
      }
      return;
    }
    setSelectedWorkspace(val);
  };

  const filteredPlugins = useMemo(() => {
    const list = overview?.plugins ?? [];
    const q = pluginQuery.trim().toLowerCase();
    if (!q) return list;
    return list.filter(
      (p) =>
        p.name.toLowerCase().includes(q) ||
        p.source.toLowerCase().includes(q) ||
        p.skills.some((s) => s.toLowerCase().includes(q)) ||
        p.agents.some((a) => a.toLowerCase().includes(q))
    );
  }, [overview?.plugins, pluginQuery]);

  const filteredSkills = useMemo(() => {
    const list = overview?.skills ?? [];
    const q = skillQuery.trim().toLowerCase();
    return list.filter((s) => {
      if (skillFilter === "workspace" && s.scope !== "workspace") return false;
      if (skillFilter === "global" && s.scope !== "global") return false;
      if (skillFilter === "plugin" && s.scope !== "plugin" && s.scope !== "builtin") return false;
      if (!q) return true;
      return (
        s.name.toLowerCase().includes(q) ||
        s.description.toLowerCase().includes(q) ||
        s.sourceLabel.toLowerCase().includes(q)
      );
    });
  }, [overview?.skills, skillFilter, skillQuery]);

  const filteredCustomAgents = useMemo(() => {
    const list = overview?.customAgentEntries ?? [];
    const q = skillQuery.trim().toLowerCase();
    return list.filter((a) => {
      if (skillFilter === "workspace" && a.scope !== "workspace") return false;
      if (skillFilter === "global" && a.scope !== "global") return false;
      if (skillFilter === "plugin" && a.scope !== "plugin") return false;
      if (!q) return true;
      return a.name.toLowerCase().includes(q) || a.description.toLowerCase().includes(q);
    });
  }, [overview?.customAgentEntries, skillFilter, skillQuery]);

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
      const pending =
        overridePending ??
        (pendingResultRef.current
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
    if (
      !loadPendingExternalAgySwitch() &&
      (!initialCached || Date.now() - initialCached.fetchedAt > 15_000)
    ) {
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

  const handleAddRule = async (overrideRule?: string) => {
    const clean = (overrideRule ?? ruleInput).trim();
    if (!clean || mutatingRule) return;
    setMutatingRule(true);
    setBanner(null);
    try {
      const res = await novaApi.mutateAgyPermissionRule("add", ruleList, clean);
      if (res.ok && res.permissions) {
        setOverview((prev) => (prev ? { ...prev, permissions: res.permissions! } : prev));
        if (!overrideRule) setRuleInput("");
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

  const handleCliSettingAction = async (payload: {
    action: "add_trusted" | "remove_trusted" | "set_telemetry";
    path?: string;
    enabled?: boolean;
  }) => {
    if (mutatingCliSettings) return;
    setMutatingCliSettings(true);
    setBanner(null);
    try {
      const res = await novaApi.updateAgyCliSettings(payload);
      if (res.ok && res.permissions) {
        setOverview((prev) => (prev ? { ...prev, permissions: res.permissions! } : prev));
      } else {
        setBanner({ tone: "error", text: res.error || "Could not update settings.json." });
      }
    } finally {
      setMutatingCliSettings(false);
    }
  };

  const handleTogglePlugin = async (name: string, nextEnable: boolean) => {
    if (togglingPlugin) return;
    setTogglingPlugin(name);
    setBanner(null);
    try {
      const res = await novaApi.toggleAgyPlugin(name, nextEnable, selectedWorkspace || undefined);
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

  const handlePluginManage = async (
    action: "install" | "uninstall" | "import" | "validate",
    target: string
  ) => {
    if (!target.trim() || managingPlugin) return;
    setManagingPlugin(true);
    setBanner(null);
    try {
      const res = await novaApi.manageAgyPlugin({
        action,
        target: target.trim(),
        workspacePath: selectedWorkspace || undefined,
      });
      if (res.ok && res.overview) {
        setOverview(res.overview);
        setConfirmUninstallPlugin(null);
        if (action === "install") {
          setInstallTarget("");
          setInstallOpen(false);
        }
        setBanner({
          tone: "success",
          text: res.output || `Plugin ${action} succeeded.`,
        });
      } else {
        setBanner({ tone: "error", text: res.error || `Plugin ${action} failed.` });
      }
    } finally {
      setManagingPlugin(false);
    }
  };

  const openInlineEditor = async (opts: {
    title: string;
    subtitle: string;
    filePath: string;
    editable: boolean;
    templateContent?: string;
  }) => {
    setEditor({
      ...opts,
      content: "",
      originalContent: "",
      loading: true,
      saving: false,
      confirmDelete: false,
    });
    const res = await novaApi
      .readAgyCustomizationFile(opts.filePath, selectedWorkspace || undefined)
      .catch(() => ({ ok: false, content: "", error: "Failed reading file." }));
    const raw = res.ok ? res.content ?? "" : "";
    const effective = raw || opts.templateContent || "";
    setEditor((prev) =>
      prev && prev.filePath === opts.filePath
        ? {
            ...prev,
            content: effective,
            originalContent: raw,
            loading: false,
          }
        : prev
    );
    if (!res.ok && res.error) {
      setBanner({ tone: "error", text: res.error });
    }
  };

  const handleSaveEditor = async () => {
    if (!editor || !editor.editable || editor.saving) return;
    setEditor((prev) => (prev ? { ...prev, saving: true } : prev));
    setBanner(null);
    try {
      const res = await novaApi.writeAgyCustomizationFile(
        editor.filePath,
        editor.content,
        selectedWorkspace || undefined
      );
      if (res.ok) {
        if (res.overview) setOverview(res.overview);
        setEditor((prev) =>
          prev ? { ...prev, originalContent: prev.content, saving: false } : prev
        );
        setBanner({ tone: "success", text: `Saved ${editor.title} and refreshed AGY catalog.` });
      } else {
        setEditor((prev) => (prev ? { ...prev, saving: false } : prev));
        setBanner({ tone: "error", text: res.error || "Failed saving file." });
      }
    } catch (err) {
      setEditor((prev) => (prev ? { ...prev, saving: false } : prev));
      setBanner({
        tone: "error",
        text: err instanceof Error ? err.message : "Failed saving file.",
      });
    }
  };

  const handleDeleteEditorFile = async () => {
    if (!editor || !editor.editable || editor.saving) return;
    setEditor((prev) => (prev ? { ...prev, saving: true } : prev));
    try {
      const res = await novaApi.deleteAgyCustomizationFile(
        editor.filePath,
        selectedWorkspace || undefined
      );
      if (res.ok) {
        if (res.overview) setOverview(res.overview);
        setEditor(null);
        setBanner({ tone: "info", text: `Deleted ${editor.title}.` });
      } else {
        setEditor((prev) => (prev ? { ...prev, saving: false, confirmDelete: false } : prev));
        setBanner({ tone: "error", text: res.error || "Failed deleting file." });
      }
    } catch {
      setEditor((prev) => (prev ? { ...prev, saving: false, confirmDelete: false } : prev));
    }
  };

  const handleCreateSkillOrAgent = async () => {
    if (!createKind || !createName.trim() || creatingItem) return;
    if (createScope === "workspace" && !selectedWorkspace) {
      setBanner({ tone: "error", text: "Select a workspace folder first." });
      return;
    }
    setCreatingItem(true);
    setBanner(null);
    try {
      const res =
        createKind === "skill"
          ? await novaApi.createAgySkill({
              scope: createScope,
              workspacePath: createScope === "workspace" ? selectedWorkspace : undefined,
              name: createName.trim(),
              description: createDesc.trim(),
              body: createBody,
            })
          : await novaApi.createAgyCustomAgent({
              scope: createScope,
              workspacePath: createScope === "workspace" ? selectedWorkspace : undefined,
              name: createName.trim(),
              description: createDesc.trim(),
              body: createBody,
            });
      if (res.ok) {
        if (res.overview) setOverview(res.overview);
        const createdTitle = createName.trim();
        setCreateKind(null);
        setCreateName("");
        setCreateDesc("");
        setCreateBody("");
        setBanner({
          tone: "success",
          text: `Created ${createKind} "${createdTitle}" (${createScope}).`,
        });
      } else {
        setBanner({ tone: "error", text: res.error || `Failed creating ${createKind}.` });
      }
    } finally {
      setCreatingItem(false);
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
      const env = mcpEnvText
        .split(/\r?\n/)
        .map((l) => l.trim())
        .filter(Boolean);
      const headers = mcpHeadersText
        .split(/\r?\n/)
        .map((l) => l.trim())
        .filter(Boolean);
      const res = await novaApi.manageAgyMcp({
        action: "add",
        name,
        commandOrUrl: target,
        args,
        env,
        headers,
        workspacePath: selectedWorkspace || undefined,
      });
      if (res.ok && res.overview) {
        setOverview(res.overview);
        setMcpName("");
        setMcpTarget("");
        setMcpArgs("");
        setMcpEnvText("");
        setMcpHeadersText("");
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
      const res = await novaApi.manageAgyMcp({
        action,
        name,
        workspacePath: selectedWorkspace || undefined,
      });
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

  const handleConversationsAction = async (
    action: "compact" | "delete_backups" | "clean",
    dryRun = false
  ) => {
    if (convBusy) return;
    setConvBusy(true);
    setBanner(null);
    try {
      const preset = CLEAN_PRESETS.find((p) => p.value === cleanPresetKey) ?? CLEAN_PRESETS[0];
      const res = await novaApi.manageAgyConversations({
        action,
        olderThan: action === "clean" ? preset.olderThan : undefined,
        keepRecent: action === "clean" ? preset.keepRecent : undefined,
        dryRun,
      });
      if (res.ok) {
        if (res.conversations) {
          setOverview((prev) => (prev ? { ...prev, conversations: res.conversations } : prev));
        }
        if (dryRun) {
          setCleanPreviewOutput(res.output || "No conversations matched.");
        } else {
          setCleanPreviewOutput(null);
          setCleanOpen(false);
          setConfirmDeleteBackups(false);
          setBanner({ tone: "success", text: res.output || `Conversations ${action} complete.` });
        }
      } else {
        setBanner({ tone: "error", text: res.error || `Conversations ${action} failed.` });
      }
    } finally {
      setConvBusy(false);
    }
  };

  const handleRemoteControlAction = async (action: "start" | "stop") => {
    if (rcBusy) return;
    setRcBusy(true);
    setBanner(null);
    try {
      const res = await novaApi.manageAgyRemoteControl({
        action,
        name: action === "start" ? rcInstanceInput.trim() || undefined : undefined,
      });
      if (res.ok && res.remoteControl) {
        setOverview((prev) => (prev ? { ...prev, remoteControl: res.remoteControl } : prev));
        setBanner({
          tone: "success",
          text:
            res.output ||
            (action === "start" ? "Remote Control daemon started." : "Remote Control daemon stopped."),
        });
      } else {
        setBanner({ tone: "error", text: res.error || `Remote Control ${action} failed.` });
      }
    } finally {
      setRcBusy(false);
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
  const trustedWorkspaces = overview?.permissions.trustedWorkspaces ?? [];
  const untrackedRecentWorkspaces = (snapshot.recentWorkspaces ?? []).filter(
    (rw) => !trustedWorkspaces.some((tw) => normalizePathCompare(tw) === normalizePathCompare(rw.path))
  );
  const skillsList = overview?.skills ?? [];
  const agentsList = overview?.customAgentEntries ?? [];
  const ruleFilesList = overview?.rules ?? [];
  const activeRulesCount = ruleFilesList.filter((r) => r.exists).length;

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

  const renderInlineEditorCard = () => {
    if (!editor) return null;
    const isDirty = editor.content !== editor.originalContent;
    return (
      <div className="agy-md-editor-card">
        <div className="agy-md-editor-head">
          <div className="agy-md-editor-title">
            <FileCode2 size={14} />
            <div>
              <strong>{editor.title}</strong>
              <span className="agy-md-editor-path" title={editor.filePath}>
                {editor.subtitle} · <code>{editor.filePath}</code>
              </span>
            </div>
          </div>
          <div className="nova-btn-group">
            <button
              type="button"
              className="nova-btn nova-btn-ghost nova-btn-xs"
              title="Open file in IDE"
              onClick={() =>
                void novaApi.openInEditor(
                  editor.filePath,
                  1,
                  undefined,
                  selectedWorkspace || undefined
                )
              }
            >
              <ExternalLink size={11} />
              <span>IDE</span>
            </button>
            {editor.editable && editor.originalContent !== "" && (
              editor.confirmDelete ? (
                <button
                  type="button"
                  className="nova-btn nova-btn-deny nova-btn-xs"
                  disabled={editor.saving}
                  onClick={() => void handleDeleteEditorFile()}
                >
                  Confirm Delete
                </button>
              ) : (
                <button
                  type="button"
                  className="nova-btn nova-btn-ghost nova-btn-xs"
                  disabled={editor.saving}
                  onClick={() =>
                    setEditor((prev) => (prev ? { ...prev, confirmDelete: true } : prev))
                  }
                >
                  <Trash2 size={11} />
                </button>
              )
            )}
            {editor.editable && (
              <button
                type="button"
                className="nova-btn nova-btn-primary nova-btn-xs"
                disabled={editor.loading || editor.saving || (!isDirty && editor.originalContent !== "")}
                onClick={() => void handleSaveEditor()}
              >
                <Save size={11} />
                <span>{editor.saving ? "Saving…" : "Save"}</span>
              </button>
            )}
            <button
              type="button"
              className="nova-btn nova-btn-ghost nova-btn-xs"
              aria-label="Close editor"
              onClick={() => setEditor(null)}
            >
              <X size={12} />
            </button>
          </div>
        </div>
        {editor.loading ? (
          <div className="settings-empty-note">Loading file…</div>
        ) : (
          <textarea
            className="nova-input agy-md-textarea"
            rows={10}
            readOnly={!editor.editable}
            value={editor.content}
            onChange={(e) =>
              setEditor((prev) =>
                prev ? { ...prev, content: e.target.value, confirmDelete: false } : prev
              )
            }
          />
        )}
      </div>
    );
  };

  const renderPluginsPanel = (inRail: boolean) => (
    <section
      className={inRail ? "agent-rail-panel agent-panel-enter" : "hub-card settings-group-card"}
      role="tabpanel"
    >
      {inRail && (
        <div className="agent-rail-panel-head">
          <div>
            <h3>Plugins</h3>
            <p className="agent-rail-panel-desc">
              {enabledPluginsCount} of {totalPluginsCount} enabled in Antigravity
            </p>
          </div>
          <div className="agent-rail-panel-head-actions">
            <button
              type="button"
              className="nova-btn nova-btn-ghost nova-btn-xs"
              disabled={loading}
              title="Reload installed plugins"
              onClick={() => void loadOverview(selectedWorkspace)}
            >
              <RefreshCw size={12} className={loading ? "spinning" : undefined} />
              <span>Refresh</span>
            </button>
          </div>
        </div>
      )}

      <div className="agy-custom-toolbar">
        <div className="history-search-box" style={{ flex: 1, minWidth: 180 }}>
          <Search size={12} />
          <input
            type="text"
            placeholder="Search plugins and bundled skills…"
            value={pluginQuery}
            onChange={(e) => setPluginQuery(e.target.value)}
          />
        </div>
        <button
          type="button"
          className={`nova-btn nova-btn-xs ${installOpen ? "nova-btn-primary" : "nova-btn-ghost"}`}
          onClick={() => setInstallOpen((v) => !v)}
        >
          <Download size={12} />
          <span>Install / Import</span>
        </button>
      </div>

      {installOpen && (
        <div className="agy-install-drawer">
          <div className="agy-install-row">
            <input
              type="text"
              className="nova-input"
              placeholder="Plugin folder path or marketplace slug (e.g. plugin@marketplace)"
              value={installTarget}
              onChange={(e) => setInstallTarget(e.target.value)}
              onKeyDown={(e) => {
                if (e.key === "Enter" && installTarget.trim()) {
                  void handlePluginManage("install", installTarget);
                }
              }}
            />
            <button
              type="button"
              className="nova-btn nova-btn-ghost nova-btn-xs"
              title="Browse local plugin directory"
              onClick={async () => {
                const picked = await pickDirectoryDialog("Select AGY plugin folder");
                if (picked) setInstallTarget(picked);
              }}
            >
              <FolderOpen size={12} />
              <span>Browse</span>
            </button>
            <button
              type="button"
              className="nova-btn nova-btn-primary nova-btn-xs"
              disabled={!installTarget.trim() || managingPlugin}
              onClick={() => void handlePluginManage("install", installTarget)}
            >
              <span>{managingPlugin ? "Working…" : "Install"}</span>
            </button>
          </div>
          <div className="agy-install-import-row">
            <span className="muted-note" style={{ fontSize: 11.5 }}>
              Or import existing plugins:
            </span>
            <button
              type="button"
              className="nova-btn nova-btn-ghost nova-btn-xs"
              disabled={managingPlugin}
              onClick={() => void handlePluginManage("import", "claude")}
            >
              Import from Claude
            </button>
            <button
              type="button"
              className="nova-btn nova-btn-ghost nova-btn-xs"
              disabled={managingPlugin}
              onClick={() => void handlePluginManage("import", "gemini")}
            >
              Import from Gemini
            </button>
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
        {filteredPlugins.map((plugin) => {
          const isExpanded = expandedPlugin === plugin.name;
          const rulesCount = plugin.rules?.length ?? 0;
          return (
            <div key={plugin.name} className="agy-plugin-card">
              <div className="agy-plugin-row">
                <button
                  type="button"
                  className="agy-plugin-expand-btn"
                  aria-expanded={isExpanded}
                  onClick={() =>
                    setExpandedPlugin((prev) => (prev === plugin.name ? null : plugin.name))
                  }
                >
                  {isExpanded ? <ChevronDown size={13} /> : <ChevronRight size={13} />}
                  <div className="agy-plugin-info">
                    <div className="agy-plugin-title-row">
                      <strong>{plugin.name}</strong>
                      {plugin.version && <span className="muted-note">v{plugin.version}</span>}
                      {plugin.isBuiltin && <span className="workspace-chip">Built-in</span>}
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
                      {rulesCount > 0 && (
                        <span>
                          {rulesCount} rule{rulesCount === 1 ? "" : "s"}
                        </span>
                      )}
                    </div>
                  </div>
                </button>

                <NovaSwitch
                  ariaLabel={`${plugin.enabled ? "Disable" : "Enable"} ${plugin.name}`}
                  checked={plugin.enabled}
                  disabled={togglingPlugin === plugin.name}
                  onChange={(checked) => void handleTogglePlugin(plugin.name, checked)}
                />
              </div>

              {isExpanded && (
                <div className="agy-plugin-detail">
                  {plugin.source && (
                    <div className="agy-plugin-detail-line">
                      <span className="muted-note">Source:</span>
                      <code>{plugin.source}</code>
                    </div>
                  )}
                  {plugin.skills.length > 0 && (
                    <div className="agy-plugin-detail-chips">
                      <span className="muted-note">Skills:</span>
                      {plugin.skills.map((s) => (
                        <span key={s} className="workspace-chip">
                          /{s}
                        </span>
                      ))}
                    </div>
                  )}
                  {plugin.mcpServers.length > 0 && (
                    <div className="agy-plugin-detail-chips">
                      <span className="muted-note">MCP:</span>
                      {plugin.mcpServers.map((m) => (
                        <span key={m} className="workspace-chip">
                          {m}
                        </span>
                      ))}
                    </div>
                  )}
                  {plugin.agents.length > 0 && (
                    <div className="agy-plugin-detail-chips">
                      <span className="muted-note">Agents:</span>
                      {plugin.agents.map((a) => (
                        <span key={a} className="workspace-chip">
                          {a}
                        </span>
                      ))}
                    </div>
                  )}
                  {rulesCount > 0 && (
                    <div className="agy-plugin-detail-chips">
                      <span className="muted-note">Rules:</span>
                      {plugin.rules!.map((r) => (
                        <span key={r} className="workspace-chip">
                          {r}
                        </span>
                      ))}
                    </div>
                  )}
                  <div className="agy-plugin-detail-actions">
                    {plugin.path && (
                      <button
                        type="button"
                        className="nova-btn nova-btn-ghost nova-btn-xs"
                        onClick={() => void novaApi.openExternalUrl(plugin.path!)}
                      >
                        <FolderOpen size={11} />
                        <span>Open folder</span>
                      </button>
                    )}
                    <button
                      type="button"
                      className="nova-btn nova-btn-ghost nova-btn-xs"
                      disabled={managingPlugin}
                      onClick={() =>
                        void handlePluginManage("validate", plugin.path || plugin.name)
                      }
                    >
                      <span>Validate</span>
                    </button>
                    {!plugin.isBuiltin &&
                      (confirmUninstallPlugin === plugin.name ? (
                        <button
                          type="button"
                          className="nova-btn nova-btn-deny nova-btn-xs"
                          disabled={managingPlugin}
                          onClick={() => void handlePluginManage("uninstall", plugin.name)}
                        >
                          Confirm Uninstall
                        </button>
                      ) : (
                        <button
                          type="button"
                          className="nova-btn nova-btn-ghost nova-btn-xs"
                          disabled={managingPlugin}
                          onClick={() => setConfirmUninstallPlugin(plugin.name)}
                        >
                          <Trash2 size={11} />
                          <span>Uninstall</span>
                        </button>
                      ))}
                  </div>
                </div>
              )}
            </div>
          );
        })}
      </div>
    </section>
  );

  const renderSkillsPanel = (inRail: boolean) => (
    <section
      className={inRail ? "agent-rail-panel agent-panel-enter" : "hub-card settings-group-card"}
      role="tabpanel"
    >
      {inRail && (
        <div className="agent-rail-panel-head">
          <div>
            <h3>Skills &amp; Agents</h3>
            <p className="agent-rail-panel-desc">
              {skillsList.length} slash skill{skillsList.length === 1 ? "" : "s"} ·{" "}
              {agentsList.length} custom agent{agentsList.length === 1 ? "" : "s"}
            </p>
          </div>
          <div className="agent-rail-panel-head-actions">
            <NovaSelect
              className="agy-ws-scope-select"
              ariaLabel="Workspace scope"
              value={selectedWorkspace}
              options={workspaceOptions}
              onChange={(val) => void handleWorkspaceScopeChange(val)}
            />
            <button
              type="button"
              className="nova-btn nova-btn-ghost nova-btn-xs"
              disabled={loading}
              title="Reload skills and custom agents"
              onClick={() => void loadOverview(selectedWorkspace)}
            >
              <RefreshCw size={12} className={loading ? "spinning" : undefined} />
              <span>Refresh</span>
            </button>
          </div>
        </div>
      )}

      <div className="agy-custom-toolbar">
        <div className="history-search-box" style={{ flex: 1, minWidth: 160 }}>
          <Search size={12} />
          <input
            type="text"
            placeholder="Filter skills & custom agents…"
            value={skillQuery}
            onChange={(e) => setSkillQuery(e.target.value)}
          />
        </div>
        <div className="nova-btn-group">
          <button
            type="button"
            className={`nova-btn nova-btn-xs ${createKind === "skill" ? "nova-btn-primary" : "nova-btn-ghost"}`}
            onClick={() => {
              setCreateKind((k) => (k === "skill" ? null : "skill"));
              setCreateScope(selectedWorkspace ? "workspace" : "global");
            }}
          >
            <Plus size={12} />
            <span>New Skill</span>
          </button>
          <button
            type="button"
            className={`nova-btn nova-btn-xs ${createKind === "agent" ? "nova-btn-primary" : "nova-btn-ghost"}`}
            onClick={() => {
              setCreateKind((k) => (k === "agent" ? null : "agent"));
              setCreateScope(selectedWorkspace ? "workspace" : "global");
            }}
          >
            <Bot size={12} />
            <span>New Agent</span>
          </button>
        </div>
      </div>

      <div className="agy-filter-chips">
        {(
          [
            { id: "all", label: "All" },
            { id: "workspace", label: "Workspace" },
            { id: "global", label: "Global" },
            { id: "plugin", label: "Plugins & Built-in" },
          ] as Array<{ id: SkillScopeFilter; label: string }>
        ).map((chip) => (
          <button
            key={chip.id}
            type="button"
            className={`agy-filter-chip ${skillFilter === chip.id ? "is-active" : ""}`}
            onClick={() => setSkillFilter(chip.id)}
          >
            {chip.label}
          </button>
        ))}
      </div>

      {createKind && (
        <div className="agy-create-card">
          <div className="agy-create-card-head">
            <strong>Create {createKind === "skill" ? "Skill (SKILL.md)" : "Custom Agent (.md)"}</strong>
            <div className="nova-btn-group">
              <NovaSelect
                ariaLabel="Target scope"
                value={createScope}
                options={[
                  { value: "global", label: "Global (~/.gemini/config)" },
                  ...(selectedWorkspace
                    ? [{ value: "workspace", label: "Workspace (.agents)" }]
                    : []),
                ]}
                onChange={(v) => setCreateScope(v as "global" | "workspace")}
              />
              <button
                type="button"
                className="nova-btn nova-btn-ghost nova-btn-xs"
                onClick={() => setCreateKind(null)}
              >
                <X size={12} />
              </button>
            </div>
          </div>
          <div className="agy-create-grid">
            <input
              type="text"
              className="nova-input"
              placeholder={
                createKind === "skill"
                  ? "Skill name (e.g. deploy-check)"
                  : "Agent name (e.g. rust-reviewer)"
              }
              value={createName}
              onChange={(e) => setCreateName(e.target.value)}
            />
            <input
              type="text"
              className="nova-input"
              placeholder="When should Antigravity activate this?"
              value={createDesc}
              onChange={(e) => setCreateDesc(e.target.value)}
            />
          </div>
          <textarea
            className="nova-input agy-md-textarea"
            rows={4}
            placeholder="Markdown instructions…"
            value={createBody}
            onChange={(e) => setCreateBody(e.target.value)}
          />
          <div className="agy-create-actions">
            <button
              type="button"
              className="nova-btn nova-btn-primary nova-btn-xs"
              disabled={
                !createName.trim() ||
                (createKind === "skill" && !createDesc.trim()) ||
                creatingItem
              }
              onClick={() => void handleCreateSkillOrAgent()}
            >
              <Plus size={12} />
              <span>{creatingItem ? "Creating…" : `Create ${createKind}`}</span>
            </button>
          </div>
        </div>
      )}

      {renderInlineEditorCard()}

      <div className="agy-plugin-list">
        {filteredCustomAgents.map((ag) => (
          <div key={`ag:${ag.scope}:${ag.name}`} className="agy-plugin-row">
            <div className="agy-plugin-info">
              <div className="agy-plugin-title-row">
                <Bot size={13} />
                <strong>{ag.name}</strong>
                <span className="workspace-chip">agent · {ag.scope}</span>
              </div>
              {ag.description && <div className="agy-plugin-meta">{ag.description}</div>}
            </div>
            {ag.filePath && (
              <button
                type="button"
                className="nova-btn nova-btn-ghost nova-btn-xs"
                onClick={() =>
                  void openInlineEditor({
                    title: ag.name,
                    subtitle: `Custom Agent (${ag.scope})`,
                    filePath: ag.filePath,
                    editable: ag.editable,
                  })
                }
              >
                {ag.editable ? <Pencil size={11} /> : <FileCode2 size={11} />}
                <span>{ag.editable ? "Edit" : "View"}</span>
              </button>
            )}
          </div>
        ))}

        {filteredSkills.map((sk) => (
          <div key={`sk:${sk.scope}:${sk.filePath}`} className="agy-plugin-row">
            <div className="agy-plugin-info">
              <div className="agy-plugin-title-row">
                <strong>/{sk.name}</strong>
                <span className="workspace-chip">{sk.sourceLabel}</span>
              </div>
              {sk.description && <div className="agy-plugin-meta">{sk.description}</div>}
            </div>
            <button
              type="button"
              className="nova-btn nova-btn-ghost nova-btn-xs"
              onClick={() =>
                void openInlineEditor({
                  title: `/${sk.name}`,
                  subtitle: sk.sourceLabel,
                  filePath: sk.filePath,
                  editable: sk.editable,
                })
              }
            >
              {sk.editable ? <Pencil size={11} /> : <FileCode2 size={11} />}
              <span>{sk.editable ? "Edit" : "View"}</span>
            </button>
          </div>
        ))}

        {filteredSkills.length === 0 && filteredCustomAgents.length === 0 && (
          <div className="settings-empty-note">No skills or custom agents match your filter.</div>
        )}
      </div>
    </section>
  );

  const renderRulesPanel = (inRail: boolean) => (
    <section
      className={inRail ? "agent-rail-panel agent-panel-enter" : "hub-card settings-group-card"}
      role="tabpanel"
    >
      {inRail && (
        <div className="agent-rail-panel-head">
          <div>
            <h3>Rules</h3>
            <p className="agent-rail-panel-desc">Global and workspace instruction files.</p>
          </div>
          <div className="agent-rail-panel-head-actions">
            <NovaSelect
              className="agy-ws-scope-select"
              ariaLabel="Workspace scope"
              value={selectedWorkspace}
              options={workspaceOptions}
              onChange={(val) => void handleWorkspaceScopeChange(val)}
            />
            <button
              type="button"
              className="nova-btn nova-btn-ghost nova-btn-xs"
              disabled={loading}
              title="Reload rule files"
              onClick={() => void loadOverview(selectedWorkspace)}
            >
              <RefreshCw size={12} className={loading ? "spinning" : undefined} />
              <span>Refresh</span>
            </button>
          </div>
        </div>
      )}

      {renderInlineEditorCard()}

      <div className="agy-section-card">
        <div className="agy-section-card-head">
          <div>
            <h4>Global Rules</h4>
            <p className="agent-rail-panel-desc">
              Applies to every project (<code>~/.gemini/config</code>)
            </p>
          </div>
        </div>
        <div className="agy-plugin-list">
          {ruleFilesList
            .filter((r) => r.scope === "global")
            .map((rule) => (
              <div key={rule.id} className="agy-plugin-row">
                <div className="agy-plugin-info">
                  <div className="agy-plugin-title-row">
                    <strong>{rule.label}</strong>
                    <span className={rule.exists ? "badge-ok" : "workspace-chip"}>
                      {rule.exists ? `${rule.lineCount} lines` : "Not created"}
                    </span>
                  </div>
                  <div className="agy-plugin-meta">
                    <code>{rule.filePath}</code>
                  </div>
                </div>
                <button
                  type="button"
                  className="nova-btn nova-btn-ghost nova-btn-xs"
                  onClick={() =>
                    void openInlineEditor({
                      title: rule.label,
                      subtitle: "Global Rule",
                      filePath: rule.filePath,
                      editable: true,
                      templateContent: `# ${rule.label}\n\n- Add always-on instructions for Antigravity here.\n`,
                    })
                  }
                >
                  <Pencil size={11} />
                  <span>{rule.exists ? "Edit" : "Create"}</span>
                </button>
              </div>
            ))}
        </div>
      </div>

      <div className="agy-section-card">
        <div className="agy-section-card-head">
          <div>
            <h4>Workspace Rules</h4>
            <p className="agent-rail-panel-desc">
              {selectedWorkspace
                ? selectedWorkspace
                : "Choose a workspace above to view or create project rules."}
            </p>
          </div>
        </div>
        {!selectedWorkspace ? (
          <div className="settings-empty-note">
            Select a workspace folder above to edit <code>AGENTS.md</code>, <code>GEMINI.md</code>,
            or <code>.agents/rules/*.md</code>.
          </div>
        ) : (
          <div className="agy-plugin-list">
            {ruleFilesList
              .filter((r) => r.scope === "workspace")
              .map((rule) => (
                <div key={rule.id} className="agy-plugin-row">
                  <div className="agy-plugin-info">
                    <div className="agy-plugin-title-row">
                      <strong>{rule.label}</strong>
                      <span className={rule.exists ? "badge-ok" : "workspace-chip"}>
                        {rule.exists ? `${rule.lineCount} lines` : "Not created"}
                      </span>
                    </div>
                    <div className="agy-plugin-meta">
                      <code>{rule.filePath}</code>
                    </div>
                  </div>
                  <button
                    type="button"
                    className="nova-btn nova-btn-ghost nova-btn-xs"
                    onClick={() =>
                      void openInlineEditor({
                        title: rule.label,
                        subtitle: "Workspace Rule",
                        filePath: rule.filePath,
                        editable: true,
                        templateContent: `# Project Instructions\n\n- Document build, test, and style conventions for this repository.\n`,
                      })
                    }
                  >
                    <Pencil size={11} />
                    <span>{rule.exists ? "Edit" : "Create"}</span>
                  </button>
                </div>
              ))}
          </div>
        )}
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
            onClick={() => void loadOverview(selectedWorkspace)}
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
          placeholder="Command or https:// URL"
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

      <div className="settings-disclosure" style={{ marginTop: 2 }}>
        <button
          type="button"
          className="settings-disclosure-trigger"
          aria-expanded={mcpAdvancedOpen}
          onClick={() => setMcpAdvancedOpen((v) => !v)}
        >
          <ChevronRight
            size={13}
            className={`settings-disclosure-chev ${mcpAdvancedOpen ? "is-open" : ""}`}
          />
          <span>Environment variables &amp; HTTP headers (optional)</span>
        </button>
        {mcpAdvancedOpen && (
          <div className="agy-mcp-advanced-grid">
            <div className="agy-mcp-advanced-field">
              <label>Env vars (KEY=VALUE, one per line)</label>
              <textarea
                className="nova-input agy-md-textarea"
                rows={3}
                placeholder={"GITHUB_TOKEN=ghp_...\nNODE_ENV=production"}
                value={mcpEnvText}
                onChange={(e) => setMcpEnvText(e.target.value)}
              />
            </div>
            <div className="agy-mcp-advanced-field">
              <label>HTTP headers (Key: Value, one per line)</label>
              <textarea
                className="nova-input agy-md-textarea"
                rows={3}
                placeholder="Authorization: Bearer ..."
                value={mcpHeadersText}
                onChange={(e) => setMcpHeadersText(e.target.value)}
              />
            </div>
          </div>
        )}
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
                {(srv.command || srv.url || (srv.envKeys?.length ?? 0) > 0 || (srv.headerKeys?.length ?? 0) > 0) && (
                  <div className="agy-plugin-meta">
                    {(srv.url || srv.command) && (
                      <code>
                        {srv.url ||
                          [srv.command, ...(srv.args ?? [])].filter(Boolean).join(" ")}
                      </code>
                    )}
                    {(srv.envKeys ?? []).map((k) => (
                      <span key={`env:${k}`} className="workspace-chip">
                        env:{k}
                      </span>
                    ))}
                    {(srv.headerKeys ?? []).map((k) => (
                      <span key={`hdr:${k}`} className="workspace-chip">
                        hdr:{k}
                      </span>
                    ))}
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
            <h3>Permissions</h3>
            <p className="agent-rail-panel-desc">
              CLI rules and trusted workspaces synced with <code>settings.json</code>.
            </p>
          </div>
          <button
            type="button"
            className="nova-btn nova-btn-ghost nova-btn-xs"
            disabled={loading}
            title="Reload permissions & trusted workspaces"
            onClick={() => void loadOverview(selectedWorkspace)}
          >
            <RefreshCw size={12} className={loading ? "spinning" : undefined} />
            <span>Refresh</span>
          </button>
        </div>
      )}

      <div className="agy-section-card">
        <div className="agy-section-card-head">
          <div>
            <h4>CLI Permission Rules</h4>
            <p className="agent-rail-panel-desc">
              Priority order: <strong>Deny</strong> → <strong>Ask</strong> → <strong>Allow</strong>
            </p>
          </div>
        </div>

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

        <div className="agy-preset-chips">
          <span className="muted-note" style={{ fontSize: 11.5 }}>
            Quick add to {ruleList}:
          </span>
          {RULE_QUICK_PRESETS.map((preset) => (
            <button
              key={preset}
              type="button"
              className="agy-filter-chip"
              disabled={mutatingRule}
              onClick={() => void handleAddRule(preset)}
            >
              + {preset}
            </button>
          ))}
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
      </div>

      <div className="agy-section-card">
        <div className="agy-section-card-head">
          <div>
            <h4>Trusted Workspaces</h4>
            <p className="agent-rail-panel-desc">
              Directories pre-authorized for Antigravity CLI sessions
            </p>
          </div>
          <button
            type="button"
            className="nova-btn nova-btn-ghost nova-btn-xs"
            disabled={mutatingCliSettings}
            onClick={async () => {
              const picked = await pickDirectoryDialog("Select trusted workspace folder");
              if (picked) {
                await handleCliSettingAction({ action: "add_trusted", path: picked });
              }
            }}
          >
            <FolderPlus size={12} />
            <span>Trust folder</span>
          </button>
        </div>

        {trustedWorkspaces.length === 0 ? (
          <div className="settings-empty-note">No trusted workspaces configured yet.</div>
        ) : (
          <div className="agy-trusted-list">
            {trustedWorkspaces.map((tw) => (
              <span key={tw} className="agy-rule-chip">
                <code>{tw}</code>
                <button
                  type="button"
                  title="Remove trusted workspace"
                  aria-label={`Remove ${tw}`}
                  disabled={mutatingCliSettings}
                  onClick={() =>
                    void handleCliSettingAction({ action: "remove_trusted", path: tw })
                  }
                >
                  <X size={11} />
                </button>
              </span>
            ))}
          </div>
        )}

        {untrackedRecentWorkspaces.length > 0 && (
          <div className="agy-preset-chips">
            <span className="muted-note" style={{ fontSize: 11.5 }}>
              Quick trust recent:
            </span>
            {untrackedRecentWorkspaces.slice(0, 4).map((rw) => (
              <button
                key={rw.path}
                type="button"
                className="agy-filter-chip"
                disabled={mutatingCliSettings}
                title={rw.path}
                onClick={() =>
                  void handleCliSettingAction({ action: "add_trusted", path: rw.path })
                }
              >
                + {rw.name}
              </button>
            ))}
          </div>
        )}
      </div>
    </section>
  );

  const renderStoragePanel = (inRail: boolean) => {
    const conv = overview?.conversations;
    const rc = overview?.remoteControl;
    return (
      <section
        className={inRail ? "agent-rail-panel agent-panel-enter" : "hub-card settings-group-card"}
        role="tabpanel"
      >
        {inRail && (
          <div className="agent-rail-panel-head">
            <div>
              <h3>Storage &amp; Remote</h3>
              <p className="agent-rail-panel-desc">Conversation cleanup and Remote Control daemon.</p>
            </div>
            <button
              type="button"
              className="nova-btn nova-btn-ghost nova-btn-xs"
              disabled={loading}
              title="Refresh storage and daemon status"
              onClick={() => void loadOverview(selectedWorkspace)}
            >
              <RefreshCw size={12} className={loading ? "spinning" : undefined} />
              <span>Refresh</span>
            </button>
          </div>
        )}

        <div className="agy-section-card">
          <div className="agy-section-card-head">
            <div>
              <h4>Conversations Storage</h4>
              <p className="agent-rail-panel-desc">
                {conv
                  ? `${conv.count} saved conversation${conv.count === 1 ? "" : "s"}${conv.totalSize ? ` · ${conv.totalSize}` : ""}`
                  : "Manage saved Antigravity CLI conversation logs"}
              </p>
            </div>
            <div className="nova-btn-group">
              <button
                type="button"
                className="nova-btn nova-btn-ghost nova-btn-xs"
                disabled={convBusy || !overview?.cliAvailable}
                title="Shrink idle conversations while keeping originals as backups"
                onClick={() => void handleConversationsAction("compact", false)}
              >
                <HardDrive size={12} />
                <span>{convBusy ? "Working…" : "Compact idle"}</span>
              </button>
              <button
                type="button"
                className={`nova-btn nova-btn-xs ${cleanOpen ? "nova-btn-primary" : "nova-btn-ghost"}`}
                disabled={convBusy || !overview?.cliAvailable}
                onClick={() => {
                  setCleanOpen((v) => !v);
                  setCleanPreviewOutput(null);
                }}
              >
                <Trash2 size={12} />
                <span>Clean old…</span>
              </button>
              {confirmDeleteBackups ? (
                <button
                  type="button"
                  className="nova-btn nova-btn-deny nova-btn-xs"
                  disabled={convBusy}
                  onClick={() => void handleConversationsAction("delete_backups", false)}
                >
                  Confirm delete backups
                </button>
              ) : (
                <button
                  type="button"
                  className="nova-btn nova-btn-ghost nova-btn-xs"
                  disabled={convBusy || !overview?.cliAvailable}
                  title="Delete pre-compact backup files"
                  onClick={() => setConfirmDeleteBackups(true)}
                >
                  <span>Drop backups</span>
                </button>
              )}
            </div>
          </div>

          {cleanOpen && (
            <div className="agy-install-drawer">
              <div className="agy-install-row">
                <NovaSelect
                  ariaLabel="Clean retention policy"
                  value={cleanPresetKey}
                  options={CLEAN_PRESETS.map((p) => ({ value: p.value, label: p.label }))}
                  onChange={(val) => {
                    setCleanPresetKey(val);
                    setCleanPreviewOutput(null);
                  }}
                />
                <button
                  type="button"
                  className="nova-btn nova-btn-ghost nova-btn-xs"
                  disabled={convBusy}
                  onClick={() => void handleConversationsAction("clean", true)}
                >
                  Preview (dry run)
                </button>
                {cleanPreviewOutput !== null && (
                  <button
                    type="button"
                    className="nova-btn nova-btn-deny nova-btn-xs"
                    disabled={convBusy}
                    onClick={() => void handleConversationsAction("clean", false)}
                  >
                    Confirm Clean
                  </button>
                )}
              </div>
              {cleanPreviewOutput !== null && (
                <pre className="nova-diff-pre">{cleanPreviewOutput}</pre>
              )}
            </div>
          )}

          {conv && conv.items.length > 0 && (
            <div className="agy-conv-list">
              {conv.items.slice(0, 5).map((item) => (
                <div key={item.id} className="agy-conv-row">
                  <span className="agy-conv-title" title={item.id}>
                    {item.title || "(untitled)"}
                  </span>
                  <span className="agy-conv-meta">
                    <code>{item.size}</code> · {item.modified}
                  </span>
                </div>
              ))}
            </div>
          )}
        </div>

        <div className="agy-section-card">
          <div className="agy-section-card-head">
            <div>
              <h4>Remote Control Daemon</h4>
              <p className="agent-rail-panel-desc">
                <span
                  className={`agent-rail-mini-dot ${rc?.running ? "is-ok" : "is-muted"}`}
                  aria-hidden="true"
                />{" "}
                <strong>{rc?.statusText || "Unknown"}</strong>
                {rc?.instanceName ? ` · Instance: ${rc.instanceName}` : ""}
              </p>
            </div>
            <div className="nova-btn-group">
              {!rc?.running && (
                <input
                  type="text"
                  className="nova-input agy-rc-name-input"
                  placeholder="Machine name (optional)"
                  value={rcInstanceInput}
                  onChange={(e) => setRcInstanceInput(e.target.value)}
                />
              )}
              <button
                type="button"
                className={`nova-btn nova-btn-xs ${rc?.running ? "nova-btn-deny" : "nova-btn-primary"}`}
                disabled={rcBusy || !overview?.cliAvailable}
                onClick={() =>
                  void handleRemoteControlAction(rc?.running ? "stop" : "start")
                }
              >
                <Radio size={12} />
                <span>
                  {rcBusy ? "Working…" : rc?.running ? "Stop daemon" : "Start daemon"}
                </span>
              </button>
            </div>
          </div>
        </div>
      </section>
    );
  };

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
            <div className="agent-rail-group-label">Global</div>

            {renderQuotaTab && (
              <button
                type="button"
                role="tab"
                aria-selected={activeSubTab === "quota"}
                className={`agent-rail-nav-btn ${activeSubTab === "quota" ? "is-active" : ""}`}
                onClick={() => switchSubTab("quota")}
              >
                <span className="agent-rail-nav-label">
                  <Gauge size={14} />
                  <span>Account &amp; Quota</span>
                </span>
                {quotaBadge}
              </button>
            )}
            <button
              type="button"
              role="tab"
              aria-selected={activeSubTab === "plugins"}
              className={`agent-rail-nav-btn ${activeSubTab === "plugins" ? "is-active" : ""}`}
              onClick={() => switchSubTab("plugins")}
            >
              <span className="agent-rail-nav-label">
                <Package size={14} />
                <span>Plugins</span>
              </span>
              <span className={`agent-rail-count ${totalPluginsCount === 0 ? "is-zero" : ""}`}>
                {enabledPluginsCount}/{totalPluginsCount}
              </span>
            </button>
            <button
              type="button"
              role="tab"
              aria-selected={activeSubTab === "skills"}
              className={`agent-rail-nav-btn ${activeSubTab === "skills" ? "is-active" : ""}`}
              onClick={() => switchSubTab("skills")}
            >
              <span className="agent-rail-nav-label">
                <Sparkles size={14} />
                <span>Skills &amp; Agents</span>
              </span>
              <span
                className={`agent-rail-count ${skillsList.length + agentsList.length === 0 ? "is-zero" : ""}`}
              >
                {skillsList.length + agentsList.length}
              </span>
            </button>
            <button
              type="button"
              role="tab"
              aria-selected={activeSubTab === "rules"}
              className={`agent-rail-nav-btn ${activeSubTab === "rules" ? "is-active" : ""}`}
              onClick={() => switchSubTab("rules")}
            >
              <span className="agent-rail-nav-label">
                <FileCode2 size={14} />
                <span>Rules</span>
              </span>
              <span className={`agent-rail-count ${activeRulesCount === 0 ? "is-zero" : ""}`}>
                {activeRulesCount}
              </span>
            </button>
            <button
              type="button"
              role="tab"
              aria-selected={activeSubTab === "mcp"}
              className={`agent-rail-nav-btn ${activeSubTab === "mcp" ? "is-active" : ""}`}
              onClick={() => switchSubTab("mcp")}
            >
              <span className="agent-rail-nav-label">
                <Server size={14} />
                <span>MCP Servers</span>
              </span>
              <span className={`agent-rail-count ${totalMcpCount === 0 ? "is-zero" : ""}`}>
                {totalMcpCount}
              </span>
            </button>

            <div className="agent-rail-group-label is-spaced">CLI</div>
            {renderDefaultsTab && (
              <button
                type="button"
                role="tab"
                aria-selected={activeSubTab === "defaults"}
                className={`agent-rail-nav-btn ${activeSubTab === "defaults" ? "is-active" : ""}`}
                onClick={() => switchSubTab("defaults")}
              >
                <span className="agent-rail-nav-label">
                  <SlidersHorizontal size={14} />
                  <span>Defaults</span>
                </span>
              </button>
            )}
            <button
              type="button"
              role="tab"
              aria-selected={activeSubTab === "permissions"}
              className={`agent-rail-nav-btn ${activeSubTab === "permissions" ? "is-active" : ""}`}
              onClick={() => switchSubTab("permissions")}
            >
              <span className="agent-rail-nav-label">
                <Shield size={14} />
                <span>Permissions</span>
              </span>
              <span className={`agent-rail-count ${totalRulesCount === 0 ? "is-zero" : ""}`}>
                {totalRulesCount}
              </span>
            </button>
            <button
              type="button"
              role="tab"
              aria-selected={activeSubTab === "storage"}
              className={`agent-rail-nav-btn ${activeSubTab === "storage" ? "is-active" : ""}`}
              onClick={() => switchSubTab("storage")}
            >
              <span className="agent-rail-nav-label">
                <HardDrive size={14} />
                <span>Storage</span>
              </span>
              {overview?.conversations?.totalSize ? (
                <span className="agent-rail-count">
                  {overview.conversations.totalSize.replace(/\s+/g, "")}
                </span>
              ) : (
                <span className="agent-rail-count is-zero">0</span>
              )}
            </button>

            {desktopApp && (
              <>
                <div className="agent-rail-group-label is-spaced">Desktop App</div>
                <button
                  type="button"
                  role="tab"
                  aria-selected={activeSubTab === "app_hooks"}
                  className={`agent-rail-nav-btn ${activeSubTab === "app_hooks" ? "is-active" : ""}`}
                  onClick={() => switchSubTab("app_hooks")}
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
                  onClick={() => switchSubTab("app_rules")}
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

          <div
            key={activeSubTab}
            className={`agent-rail-stage ${
              railSwitchSeq > 0 ? (railDir === "down" ? "is-down" : "is-up") : ""
            }`}
          >
            {activeSubTab === "defaults" &&
              renderDefaultsTab &&
              renderDefaultsTab({
                telemetryEnabled: Boolean(overview?.permissions.enableTelemetry),
                telemetryDisabled: mutatingCliSettings,
                onToggleTelemetry: (checked) =>
                  void handleCliSettingAction({ action: "set_telemetry", enabled: checked }),
              })}
            {activeSubTab === "quota" && renderQuotaTab && renderQuotaTab(adminActions)}
            {activeSubTab === "plugins" && renderPluginsPanel(true)}
            {activeSubTab === "skills" && renderSkillsPanel(true)}
            {activeSubTab === "rules" && renderRulesPanel(true)}
            {activeSubTab === "mcp" && renderMcpPanel(true)}
            {activeSubTab === "permissions" && renderPermissionsPanel(true)}
            {activeSubTab === "storage" && renderStoragePanel(true)}
            {activeSubTab === "app_hooks" &&
              desktopApp?.renderAppHooksPanel(overview?.desktopPolicies)}
            {activeSubTab === "app_rules" && desktopApp?.renderAppRulesPanel()}
          </div>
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
          onClick={() => void loadOverview(selectedWorkspace)}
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
            onClick={() => switchSubTab("plugins")}
          >
            <Package size={13} />
            <span>Plugins</span>
            <span className="settings-seg-count">
              {enabledPluginsCount}/{totalPluginsCount}
            </span>
          </button>
          <button
            type="button"
            role="tab"
            aria-selected={activeSubTab === "skills"}
            className={`settings-seg-btn ${activeSubTab === "skills" ? "is-active" : ""}`}
            onClick={() => switchSubTab("skills")}
          >
            <Sparkles size={13} />
            <span>Skills &amp; Agents</span>
            <span className="settings-seg-count">{skillsList.length + agentsList.length}</span>
          </button>
          <button
            type="button"
            role="tab"
            aria-selected={activeSubTab === "rules"}
            className={`settings-seg-btn ${activeSubTab === "rules" ? "is-active" : ""}`}
            onClick={() => switchSubTab("rules")}
          >
            <FileCode2 size={13} />
            <span>Rules</span>
            <span className="settings-seg-count">{activeRulesCount}</span>
          </button>
          <button
            type="button"
            role="tab"
            aria-selected={activeSubTab === "mcp"}
            className={`settings-seg-btn ${activeSubTab === "mcp" ? "is-active" : ""}`}
            onClick={() => switchSubTab("mcp")}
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
            onClick={() => switchSubTab("permissions")}
          >
            <Shield size={13} />
            <span>Permissions</span>
            <span className="settings-seg-count">{totalRulesCount}</span>
          </button>
          <button
            type="button"
            role="tab"
            aria-selected={activeSubTab === "storage"}
            className={`settings-seg-btn ${activeSubTab === "storage" ? "is-active" : ""}`}
            onClick={() => switchSubTab("storage")}
          >
            <HardDrive size={13} />
            <span>Storage</span>
          </button>
        </div>
      </div>

      {activeSubTab === "plugins" && renderPluginsPanel(false)}
      {activeSubTab === "skills" && renderSkillsPanel(false)}
      {activeSubTab === "rules" && renderRulesPanel(false)}
      {activeSubTab === "mcp" && renderMcpPanel(false)}
      {activeSubTab === "permissions" && renderPermissionsPanel(false)}
      {activeSubTab === "storage" && renderStoragePanel(false)}
    </div>
  );
};
