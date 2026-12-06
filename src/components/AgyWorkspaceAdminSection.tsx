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
  KeyRound,
  Link2,
  LogIn,
  Mic,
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
  Terminal,
  Trash2,
  Wrench,
  X,
} from "lucide-react";
import {
  AgyAdminOverview,
  AgyCustomModelEntry,
  AgyDesktopAppPolicies,
  AgyHookGroupEntry,
  NovaSnapshot,
} from "../types";
import { novaApi } from "../lib/novaClient";
import { pickDirectoryDialog } from "../lib/nativeDialog";
import {
  fetchAgentUsage,
  invalidateAndRefreshAgentUsage,
  primeAgentUsage,
} from "../agents/usageCache";
import { AgySwitchAccountModal, AgySwitchModalPhase } from "./AgySwitchAccountModal";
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

export interface AgyDesktopAppHooksExtras {
  hookGroups?: AgyHookGroupEntry[];
  hooksJsonPath?: string;
  onUpdateDesktopPolicies?: (patch: {
    permissionPreset?: string;
    autoExecutionPolicy?: string;
    enableTerminalSandbox?: boolean;
    nonWorkspaceFileAccessPolicy?: string;
    browserJsExecutionPolicy?: string;
    remoteControlEnabled?: boolean;
  }) => Promise<void>;
  onToggleHookGroup?: (name: string, enabled: boolean) => Promise<void>;
  onOpenJsonEditor?: (title: string, filePath: string) => void;
}

export interface AgyDesktopAppRailIntegration {
  hooksInstalled: boolean;
  hooksFileName: string;
  hooksJsonPath: string;
  approvalRulesCount: number;
  renderAppHooksPanel: (
    desktopPolicies?: AgyDesktopAppPolicies,
    extras?: AgyDesktopAppHooksExtras
  ) => React.ReactNode;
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
    embedded ? (focusRequest?.tab ?? (renderQuotaTab ? "quota" : "defaults")) : "plugins"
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

  // Interactive `agy acp --login` modal state + clipboard auto-detect
  const [loginPhase, setLoginPhase] = useState<AgySwitchModalPhase>("idle");
  const [pendingAuthUrl, setPendingAuthUrl] = useState<string | null>(null);
  const [authCodeInput, setAuthCodeInput] = useState("");
  const [clipboardDetected, setClipboardDetected] = useState(false);
  const [loginError, setLoginError] = useState<string | null>(null);
  const baselineClipboardRef = useRef<string>("");
  const lastTriedClipboardRef = useRef<string>("");

  // Plugins search & install state
  const [pluginQuery, setPluginQuery] = useState("");
  const [togglingPlugin, setTogglingPlugin] = useState<string | null>(null);
  const [expandedPlugin, setExpandedPlugin] = useState<string | null>(null);
  const [installOpen, setInstallOpen] = useState(false);
  const [installTarget, setInstallTarget] = useState("");
  const [linkMarketplace, setLinkMarketplace] = useState("");
  const [linkTarget, setLinkTarget] = useState("");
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

  // Native shared config.json & CLI settings.json rule + workspace editor state
  const [ruleScope, setRuleScope] = useState<"shared" | "cli">("shared");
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

  // Conversations, Remote Control, Custom Models, TUI Prefs & CLI Ops state
  const [convBusy, setConvBusy] = useState(false);
  const [cleanOpen, setCleanOpen] = useState(false);
  const [cleanPresetKey, setCleanPresetKey] = useState("30d:10");
  const [cleanPreviewOutput, setCleanPreviewOutput] = useState<string | null>(null);
  const [confirmDeleteBackups, setConfirmDeleteBackups] = useState(false);
  const [rcInstanceInput, setRcInstanceInput] = useState("");
  const [rcBusy, setRcBusy] = useState(false);
  const [customModelOpen, setCustomModelOpen] = useState(false);
  const [cmId, setCmId] = useState("");
  const [cmName, setCmName] = useState("");
  const [cmUrl, setCmUrl] = useState("");
  const [cmApiKeyEnv, setCmApiKeyEnv] = useState("");
  const [cmThinking, setCmThinking] = useState("");
  const [cliModelDraft, setCliModelDraft] = useState("");
  const [micAddrInput, setMicAddrInput] = useState("127.0.0.1:4713");
  const [opsBusy, setOpsBusy] = useState<string | null>(null);
  const [changelogText, setChangelogText] = useState<string | null>(null);

  useEffect(() => {
    if (overview?.permissions.cliModel !== undefined) {
      setCliModelDraft(overview.permissions.cliModel ?? "");
    }
  }, [overview?.permissions.cliModel]);

  useEffect(() => {
    if (overview?.micServe?.addr) {
      setMicAddrInput(overview.micServe.addr);
    }
  }, [overview?.micServe?.addr]);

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

  const finalizeAuthenticatedLogin = useCallback(
    async (res: {
      overview?: AgyAdminOverview;
      message?: string;
      recycledWorkers?: number;
    }) => {
      if (res.overview) {
        setOverview(res.overview);
      }
      setLoginPhase("fetching_usage");
      const freshUsage = await fetchAgentUsage("agy", { force: true }).catch(() => null);
      if (freshUsage) {
        primeAgentUsage("agy", freshUsage.data, freshUsage.fetchedAt);
      } else {
        invalidateAndRefreshAgentUsage("agy");
      }
      const baseMessage = res.message || "Signed in with Google.";
      const recycled = res.recycledWorkers ?? 0;
      const workerNote =
        recycled > 0
          ? ` · Recycled ${recycled} warm worker${recycled === 1 ? "" : "s"}.`
          : "";
      setBanner({ tone: "success", text: `${baseMessage}${workerNote}` });
      setLoginPhase("idle");
      setPendingAuthUrl(null);
      setAuthCodeInput("");
      setClipboardDetected(false);
      setLoginError(null);
    },
    []
  );

  const submitAuthCode = useCallback(
    async (rawCode: string, fromClipboard: boolean) => {
      const trimmed = rawCode.trim();
      if (!trimmed) return;
      setLoginPhase("completing");
      setLoginError(null);
      if (!fromClipboard) {
        setClipboardDetected(false);
      }
      try {
        const res = await novaApi.completeAgyLogin(trimmed);
        if (!res.ok) {
          setLoginError(res.error || "Could not complete Google sign-in.");
          setLoginPhase("error");
          return;
        }
        await finalizeAuthenticatedLogin(res);
      } catch (err) {
        setLoginError(err instanceof Error ? err.message : "Could not complete Google sign-in.");
        setLoginPhase("error");
      }
    },
    [finalizeAuthenticatedLogin]
  );

  const handleStartSwitchAccount = async () => {
    try {
      const clip = await novaApi.readClipboardText().catch(() => null);
      baselineClipboardRef.current = clip?.text?.trim() ?? "";
    } catch {
      baselineClipboardRef.current = "";
    }
    lastTriedClipboardRef.current = "";
    setAuthCodeInput("");
    setClipboardDetected(false);
    setLoginError(null);
    setPendingAuthUrl(null);
    setLoginPhase("starting");

    try {
      const res = await novaApi.startAgyLogin();
      if (!res.ok) {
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
      const res = await novaApi.mutateAgyPermissionRule("add", ruleList, clean, ruleScope);
      if (res.ok && res.permissions) {
        setOverview((prev) => (prev ? { ...prev, permissions: res.permissions! } : prev));
        if (!overrideRule) setRuleInput("");
        setBanner({
          tone: "success",
          text: `Added "${clean}" to ${ruleScope === "shared" ? "shared" : "CLI"} ${ruleList} list.`,
        });
      } else {
        setBanner({
          tone: "error",
          text:
            res.error ||
            `Failed to update ${ruleScope === "shared" ? "config.json" : "settings.json"}.`,
        });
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
      const res = await novaApi.mutateAgyPermissionRule("remove", list, rule, ruleScope);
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
    action:
      | "add_trusted"
      | "remove_trusted"
      | "set_telemetry"
      | "upsert_custom_model"
      | "remove_custom_model"
      | "set_cli_model"
      | "set_tui_prefs";
    path?: string;
    enabled?: boolean;
    customModel?: AgyCustomModelEntry;
    modelId?: string;
    cliModel?: string | null;
    colorScheme?: string | null;
    editorMode?: string | null;
  }) => {
    if (mutatingCliSettings) return;
    setMutatingCliSettings(true);
    setBanner(null);
    try {
      const res = await novaApi.updateAgyCliSettings(payload);
      if (res.ok && res.permissions) {
        setOverview((prev) => (prev ? { ...prev, permissions: res.permissions! } : prev));
        if (payload.action === "upsert_custom_model") {
          setCustomModelOpen(false);
          setCmId("");
          setCmName("");
          setCmUrl("");
          setCmApiKeyEnv("");
          setCmThinking("");
          setBanner({ tone: "success", text: "Saved custom model in settings.json." });
        } else if (payload.action === "set_cli_model") {
          setBanner({ tone: "success", text: "Updated default CLI model." });
        } else if (payload.action === "set_tui_prefs") {
          setBanner({ tone: "success", text: "Updated CLI appearance/editor preferences." });
        }
      } else {
        setBanner({ tone: "error", text: res.error || "Could not update settings.json." });
      }
    } finally {
      setMutatingCliSettings(false);
    }
  };

  const handleUpdateDesktopPolicies = async (patch: {
    permissionPreset?: string;
    autoExecutionPolicy?: string;
    enableTerminalSandbox?: boolean;
    nonWorkspaceFileAccessPolicy?: string;
    browserJsExecutionPolicy?: string;
    remoteControlEnabled?: boolean;
  }) => {
    setBanner(null);
    const res = await novaApi.updateAgyDesktopPolicies(patch);
    if (res.ok && res.desktopPolicies) {
      setOverview((prev) => (prev ? { ...prev, desktopPolicies: res.desktopPolicies } : prev));
      setBanner({ tone: "success", text: "Updated Desktop App policy in config.json (backup saved)." });
    } else {
      setBanner({ tone: "error", text: res.error || "Could not update Desktop App policy." });
    }
  };

  const handleToggleHookGroup = async (name: string, enabled: boolean) => {
    setBanner(null);
    const res = await novaApi.toggleAgyHookGroup(name, enabled);
    if (res.ok && res.hookGroups) {
      setOverview((prev) => (prev ? { ...prev, hookGroups: res.hookGroups } : prev));
      setBanner({
        tone: "success",
        text: `${enabled ? "Enabled" : "Disabled"} hook group "${name}".`,
      });
    } else {
      setBanner({ tone: "error", text: res.error || `Could not toggle hook group ${name}.` });
    }
  };

  const handleAgyOps = async (
    action: "changelog" | "install" | "mic_serve_start" | "mic_serve_stop"
  ) => {
    if (opsBusy) return;
    setOpsBusy(action);
    setBanner(null);
    try {
      const res = await novaApi.runAgyOps({
        action,
        addr: action === "mic_serve_start" ? micAddrInput.trim() || undefined : undefined,
      });
      if (!res.ok) {
        setBanner({ tone: "error", text: res.error || `Failed running ${action}.` });
        return;
      }
      if (action === "changelog") {
        setChangelogText(res.output || "No changelog output.");
      } else if (action === "install") {
        setBanner({ tone: "success", text: res.output || "Configured AGY PATH & shell settings." });
      } else if (res.micServe) {
        setOverview((prev) => (prev ? { ...prev, micServe: res.micServe } : prev));
        setBanner({
          tone: "info",
          text: res.micServe.running
            ? `Mic Serve running on ${res.micServe.addr}`
            : "Mic Serve stopped.",
        });
      }
    } finally {
      setOpsBusy(null);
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
    action: "install" | "uninstall" | "import" | "validate" | "link",
    target: string,
    marketplace?: string
  ) => {
    if (!target.trim() || managingPlugin) return;
    setManagingPlugin(true);
    setBanner(null);
    try {
      const res = await novaApi.manageAgyPlugin({
        action,
        target: target.trim(),
        marketplace: marketplace?.trim() || undefined,
        workspacePath: selectedWorkspace || undefined,
      });
      if (res.ok && res.overview) {
        setOverview(res.overview);
        setConfirmUninstallPlugin(null);
        if (action === "install") {
          setInstallTarget("");
          setInstallOpen(false);
        } else if (action === "link") {
          setLinkMarketplace("");
          setLinkTarget("");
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
  const sharedRulesCount =
    (overview?.permissions.sharedAllow?.length ?? 0) +
    (overview?.permissions.sharedAsk?.length ?? 0) +
    (overview?.permissions.sharedDeny?.length ?? 0);
  const cliRulesCount =
    (overview?.permissions.allow.length ?? 0) +
    (overview?.permissions.ask.length ?? 0) +
    (overview?.permissions.deny.length ?? 0);
  const totalRulesCount = sharedRulesCount + cliRulesCount;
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
      onAuthCodeChange={setAuthCodeInput}
      onSubmitAuthCode={() => void handleCompleteSwitchAccount()}
      onCancel={() => void handleCancelSwitchAccount()}
      onRetry={() => void handleStartSwitchAccount()}
    />
  );

  const adminActions: AgyAdminHeaderActions = {
    cliAvailable: Boolean(overview?.cliAvailable ?? agyDesc?.available),
    loginPhase,
    resettingWorkers,
    updatingCli,
    onStartSwitchAccount: () => void handleStartSwitchAccount(),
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
          <div className="agy-install-row">
            <input
              type="text"
              className="nova-input"
              placeholder="Marketplace name (for link)"
              value={linkMarketplace}
              onChange={(e) => setLinkMarketplace(e.target.value)}
            />
            <input
              type="text"
              className="nova-input"
              placeholder="Target plugin path or URL"
              value={linkTarget}
              onChange={(e) => setLinkTarget(e.target.value)}
            />
            <button
              type="button"
              className="nova-btn nova-btn-ghost nova-btn-xs"
              disabled={!linkMarketplace.trim() || !linkTarget.trim() || managingPlugin}
              onClick={() => void handlePluginManage("link", linkTarget, linkMarketplace)}
            >
              <Link2 size={11} />
              <span>Link</span>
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
                  {plugin.authProviders && plugin.authProviders.length > 0 && (
                    <div className="agy-plugin-detail-chips">
                      <span className="muted-note">Auth:</span>
                      {plugin.authProviders.map((ap) => (
                        <span
                          key={ap.provider}
                          className="workspace-chip"
                          title={ap.domains.join(", ")}
                        >
                          <KeyRound size={10} />{" "}
                          {ap.provider} ({ap.authType})
                          {ap.clis.length > 0 ? ` · ${ap.clis.join(",")}` : ""}
                        </span>
                      ))}
                    </div>
                  )}
                  <div className="agy-plugin-detail-actions">
                    {plugin.authProviders && plugin.authProviders.length > 0 && (
                      <button
                        type="button"
                        className="nova-btn nova-btn-ghost nova-btn-xs"
                        title="Open Antigravity CLI in terminal to run plugin sign-in"
                        onClick={() =>
                          void novaApi.launchSession(
                            selectedWorkspace || "",
                            "antigravity"
                          )
                        }
                      >
                        <Terminal size={11} />
                        <span>Auth in Terminal</span>
                      </button>
                    )}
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
                  {rule.exists && (rule.description || rule.preview) && (
                    <div className="agy-plugin-meta">
                      {rule.description ? (
                        <span title="Parsed from YAML frontmatter">
                          {rule.description}
                        </span>
                      ) : (
                        <span>{rule.preview}</span>
                      )}
                    </div>
                  )}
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
                      templateContent: `---\ndescription: Global instructions for Antigravity\n---\n# ${rule.label}\n\n- Add always-on instructions for Antigravity here.\n`,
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
                    {rule.exists && (rule.description || rule.preview) && (
                      <div className="agy-plugin-meta">
                        {rule.description ? (
                          <span title="Parsed from YAML frontmatter">
                            {rule.description}
                          </span>
                        ) : (
                          <span>{rule.preview}</span>
                        )}
                      </div>
                    )}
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
                        templateContent: `---\ndescription: Project build, test, and style instructions\n---\n# Project Instructions\n\n- Document build, test, and style conventions for this repository.\n`,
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
              {ruleScope === "shared"
                ? "Shared rules synced across Antigravity CLI & Desktop App (config.json)."
                : "CLI-only rules and trusted workspaces synced with settings.json."}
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
            <h4>{ruleScope === "shared" ? "Shared Permission Rules" : "CLI Permission Rules"}</h4>
            <p className="agent-rail-panel-desc">
              Priority order: <strong>Deny</strong> → <strong>Ask</strong> → <strong>Allow</strong>
              {" · "}
              <code>
                {ruleScope === "shared"
                  ? overview?.permissions.sharedConfigPath || "~/.gemini/config/config.json"
                  : overview?.permissions.settingsPath || "~/.gemini/antigravity-cli/settings.json"}
              </code>
            </p>
          </div>
          <div className="agy-filter-chips" role="group" aria-label="Permission rule scope">
            <button
              type="button"
              className={`agy-filter-chip ${ruleScope === "shared" ? "is-active" : ""}`}
              onClick={() => setRuleScope("shared")}
            >
              Shared · CLI + App ({sharedRulesCount})
            </button>
            <button
              type="button"
              className={`agy-filter-chip ${ruleScope === "cli" ? "is-active" : ""}`}
              onClick={() => setRuleScope("cli")}
            >
              CLI only ({cliRulesCount})
            </button>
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
            const entries =
              ruleScope === "shared"
                ? bucket === "allow"
                  ? overview?.permissions?.sharedAllow ?? []
                  : bucket === "ask"
                    ? overview?.permissions?.sharedAsk ?? []
                    : overview?.permissions?.sharedDeny ?? []
                : overview?.permissions?.[bucket] ?? [];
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

      <div className="agy-section-card">
        <div className="agy-section-card-head">
          <div>
            <h4>Custom Models (<code>customModels</code>)</h4>
            <p className="agent-rail-panel-desc">
              BYOK <code>gemini-api://</code> or custom OpenAI-compatible endpoints in{" "}
              <code>settings.json</code>
            </p>
          </div>
          <button
            type="button"
            className={`nova-btn nova-btn-xs ${customModelOpen ? "nova-btn-primary" : "nova-btn-ghost"}`}
            onClick={() => setCustomModelOpen((v) => !v)}
          >
            <Plus size={12} />
            <span>Add Model</span>
          </button>
        </div>

        {customModelOpen && (
          <div className="agy-install-drawer">
            <div className="agy-custom-model-grid">
              <input
                type="text"
                className="nova-input"
                placeholder="Model ID (e.g. gemini-api://gemini-2.5-pro)"
                value={cmId}
                onChange={(e) => setCmId(e.target.value)}
              />
              <input
                type="text"
                className="nova-input"
                placeholder="Display name (optional)"
                value={cmName}
                onChange={(e) => setCmName(e.target.value)}
              />
              <input
                type="text"
                className="nova-input"
                placeholder="Endpoint URL (optional, e.g. gemini-api://...)"
                value={cmUrl}
                onChange={(e) => setCmUrl(e.target.value)}
              />
              <input
                type="text"
                className="nova-input"
                placeholder="API Key Env (optional, e.g. GEMINI_API_KEY)"
                value={cmApiKeyEnv}
                onChange={(e) => setCmApiKeyEnv(e.target.value)}
              />
              <NovaSelect
                ariaLabel="Custom model thinking level"
                value={cmThinking}
                options={[
                  { value: "", label: "Thinking: Default" },
                  { value: "low", label: "low" },
                  { value: "medium", label: "medium" },
                  { value: "high", label: "high" },
                  { value: "xhigh", label: "xhigh" },
                  { value: "max", label: "max" },
                ]}
                onChange={setCmThinking}
              />
              <button
                type="button"
                className="nova-btn nova-btn-primary nova-btn-xs"
                disabled={!cmId.trim() || mutatingCliSettings}
                onClick={() =>
                  void handleCliSettingAction({
                    action: "upsert_custom_model",
                    customModel: {
                      id: cmId.trim(),
                      name: cmName.trim() || null,
                      url: cmUrl.trim() || null,
                      apiKeyEnv: cmApiKeyEnv.trim() || null,
                      thinkingLevel: cmThinking || null,
                    },
                  })
                }
              >
                <Save size={12} />
                <span>Save Model</span>
              </button>
            </div>
          </div>
        )}

        {(overview?.permissions.customModels?.length ?? 0) === 0 ? (
          <div className="settings-empty-note">No custom models configured in settings.json.</div>
        ) : (
          <div className="agy-conv-list">
            {overview!.permissions.customModels!.map((cm) => (
              <div key={cm.id} className="agy-conv-row">
                <div style={{ minWidth: 0, flex: "1 1 auto" }}>
                  <strong style={{ fontSize: 12.5, color: "#f4f3f0" }}>
                    {cm.name || cm.id}
                  </strong>
                  <div className="muted-note" style={{ fontSize: 11 }}>
                    <code>{cm.id}</code>
                    {cm.url && cm.url !== cm.id ? ` · ${cm.url}` : ""}
                    {cm.apiKeyEnv ? ` · $${cm.apiKeyEnv}` : ""}
                    {cm.thinkingLevel ? ` · ${cm.thinkingLevel}` : ""}
                  </div>
                </div>
                <button
                  type="button"
                  className="nova-btn nova-btn-ghost nova-btn-xs"
                  title="Remove custom model"
                  disabled={mutatingCliSettings}
                  onClick={() =>
                    void handleCliSettingAction({
                      action: "remove_custom_model",
                      modelId: cm.id,
                    })
                  }
                >
                  <Trash2 size={11} />
                </button>
              </div>
            ))}
          </div>
        )}
      </div>

      <div className="agy-section-card">
        <div className="agy-section-card-head">
          <div>
            <h4>CLI Preferences &amp; Raw Config Files</h4>
            <p className="agent-rail-panel-desc">
              CLI TUI settings (<code>settings.json</code>) and direct JSON inspection
            </p>
          </div>
        </div>

        <div className="agy-custom-model-grid">
          <div className="agy-policy-cell">
            <span className="agy-policy-key">Default CLI Model</span>
            <div className="agy-install-row" style={{ marginTop: 4 }}>
              <input
                type="text"
                className="nova-input"
                placeholder="CLI default model slug"
                value={cliModelDraft}
                onChange={(e) => setCliModelDraft(e.target.value)}
              />
              <button
                type="button"
                className="nova-btn nova-btn-ghost nova-btn-xs"
                disabled={mutatingCliSettings}
                onClick={() =>
                  void handleCliSettingAction({
                    action: "set_cli_model",
                    cliModel: cliModelDraft.trim() || null,
                  })
                }
              >
                Save
              </button>
            </div>
          </div>

          <div className="agy-policy-cell">
            <span className="agy-policy-key">Color Scheme</span>
            <div className="agy-policy-control">
              <NovaSelect
                ariaLabel="CLI Color Scheme"
                value={overview?.permissions.colorScheme || ""}
                disabled={mutatingCliSettings}
                options={[
                  { value: "", label: "Default" },
                  { value: "auto", label: "Auto" },
                  { value: "adaptive", label: "Adaptive (Light/Dark)" },
                  { value: "dark", label: "Dark" },
                  { value: "light", label: "Light" },
                ]}
                onChange={(val) =>
                  void handleCliSettingAction({ action: "set_tui_prefs", colorScheme: val })
                }
              />
            </div>
          </div>

          <div className="agy-policy-cell">
            <span className="agy-policy-key">Editor Mode</span>
            <div className="agy-policy-control">
              <NovaSelect
                ariaLabel="CLI Editor Mode"
                value={overview?.permissions.editorMode || ""}
                disabled={mutatingCliSettings}
                options={[
                  { value: "", label: "Default" },
                  { value: "default", label: "Standard" },
                  { value: "vim", label: "Vim" },
                ]}
                onChange={(val) =>
                  void handleCliSettingAction({ action: "set_tui_prefs", editorMode: val })
                }
              />
            </div>
          </div>
        </div>

        <div className="agy-config-file-row">
          <span className="muted-note" style={{ fontSize: 11.5 }}>
            Raw JSON configs:
          </span>
          {[
            {
              label: "settings.json",
              path: overview?.permissions.settingsPath || "",
              title: "CLI settings.json",
            },
            {
              label: "config.json",
              path: overview?.permissions.sharedConfigPath || "",
              title: "Shared config.json",
            },
            {
              label: "hooks.json",
              path: overview?.hooksJsonPath || "",
              title: "AGY hooks.json",
            },
            {
              label: "mcp_config.json",
              path: overview?.mcpConfigPath || "",
              title: "AGY mcp_config.json",
            },
          ]
            .filter((item) => Boolean(item.path))
            .map((item) => (
              <button
                key={item.label}
                type="button"
                className="nova-btn nova-btn-ghost nova-btn-xs"
                title={item.path}
                onClick={() =>
                  void openInlineEditor({
                    title: item.title,
                    subtitle: item.path,
                    filePath: item.path,
                    editable: true,
                    templateContent: "{\n}\n",
                  })
                }
              >
                <FileCode2 size={11} />
                <span>{item.label}</span>
              </button>
            ))}
        </div>
      </div>

      {renderInlineEditorCard()}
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

        <div className="agy-section-card">
          <div className="agy-section-card-head">
            <div>
              <h4>Sidecars ({overview?.sidecars?.length ?? 0})</h4>
              <p className="agent-rail-panel-desc">
                Plugin sidecar panes registered in shared <code>config.json</code>
              </p>
            </div>
            {overview?.permissions.sharedConfigPath && (
              <button
                type="button"
                className="nova-btn nova-btn-ghost nova-btn-xs"
                onClick={() =>
                  void openInlineEditor({
                    title: "Shared config.json",
                    subtitle: overview.permissions.sharedConfigPath!,
                    filePath: overview.permissions.sharedConfigPath!,
                    editable: true,
                    templateContent: "{\n}\n",
                  })
                }
              >
                <FileCode2 size={11} />
                <span>Edit config.json</span>
              </button>
            )}
          </div>
          {(overview?.sidecars?.length ?? 0) === 0 ? (
            <div className="settings-empty-note">No sidecars registered in config.json.</div>
          ) : (
            <div className="agy-conv-list">
              {overview!.sidecars!.map((sc) => (
                <div key={sc.id} className="agy-conv-row">
                  <span className="agy-conv-title">
                    <code>{sc.id}</code>
                  </span>
                  <span className="agy-conv-meta">
                    {sc.projectId ? <code>{sc.projectId.slice(0, 8)}</code> : "unassigned"}
                  </span>
                </div>
              ))}
            </div>
          )}
        </div>

        <div className="agy-section-card">
          <div className="agy-section-card-head">
            <div>
              <h4>CLI Maintenance &amp; Extras</h4>
              <p className="agent-rail-panel-desc">
                Remote mic streaming (<code>agy mic-serve</code>), PATH repair, and CLI changelog
              </p>
            </div>
            <div className="nova-btn-group">
              <button
                type="button"
                className="nova-btn nova-btn-ghost nova-btn-xs"
                disabled={opsBusy !== null || !overview?.cliAvailable}
                onClick={() => void handleAgyOps("install")}
              >
                <Wrench size={11} />
                <span>{opsBusy === "install" ? "Installing…" : "Repair PATH (install)"}</span>
              </button>
              <button
                type="button"
                className="nova-btn nova-btn-ghost nova-btn-xs"
                disabled={opsBusy !== null || !overview?.cliAvailable}
                onClick={() => void handleAgyOps("changelog")}
              >
                <span>{opsBusy === "changelog" ? "Loading…" : "View Changelog"}</span>
              </button>
            </div>
          </div>

          <div className="agy-conv-row">
            <div style={{ minWidth: 0, flex: "1 1 auto" }}>
              <span
                className={`agent-rail-mini-dot ${overview?.micServe?.running ? "is-ok" : "is-muted"}`}
                aria-hidden="true"
              />{" "}
              <strong style={{ fontSize: 12.5, color: "#f4f3f0" }}>
                Mic Serve ({overview?.micServe?.running ? "Running" : "Stopped"})
              </strong>
              <span className="muted-note" style={{ fontSize: 11.5, marginLeft: 8 }}>
                Loopback audio bridge
              </span>
            </div>
            <div className="nova-btn-group">
              {!overview?.micServe?.running && (
                <input
                  type="text"
                  className="nova-input agy-rc-name-input"
                  value={micAddrInput}
                  onChange={(e) => setMicAddrInput(e.target.value)}
                  placeholder="127.0.0.1:4713"
                />
              )}
              <button
                type="button"
                className={`nova-btn nova-btn-xs ${overview?.micServe?.running ? "nova-btn-deny" : "nova-btn-ghost"}`}
                disabled={opsBusy !== null || !overview?.cliAvailable}
                onClick={() =>
                  void handleAgyOps(
                    overview?.micServe?.running ? "mic_serve_stop" : "mic_serve_start"
                  )
                }
              >
                <Mic size={11} />
                <span>{overview?.micServe?.running ? "Stop Mic Serve" : "Start Mic Serve"}</span>
              </button>
            </div>
          </div>

          {changelogText !== null && (
            <pre className="nova-diff-pre agy-changelog-pre">{changelogText}</pre>
          )}
        </div>

        {renderInlineEditorCard()}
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
            {activeSubTab === "app_hooks" && (
              <>
                {desktopApp?.renderAppHooksPanel(overview?.desktopPolicies, {
                  hookGroups: overview?.hookGroups,
                  hooksJsonPath: overview?.hooksJsonPath,
                  onUpdateDesktopPolicies: handleUpdateDesktopPolicies,
                  onToggleHookGroup: handleToggleHookGroup,
                  onOpenJsonEditor: (title, filePath) =>
                    void openInlineEditor({
                      title,
                      subtitle: filePath,
                      filePath,
                      editable: true,
                      templateContent: "{\n}\n",
                    }),
                })}
                {renderInlineEditorCard()}
              </>
            )}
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
