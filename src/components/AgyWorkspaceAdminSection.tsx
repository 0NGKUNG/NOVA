import React, { useCallback, useEffect, useMemo, useRef, useState } from "react";
import {
  FileCode2,
  Gauge,
  HardDrive,
  Monitor,
  Package,
  Server,
  Shield,
  SlidersHorizontal,
  Sparkles,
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
import { normalizePathKey, pathBasename } from "../lib/pathUtils";
import { TabStage } from "./TabStage";
import {
  fetchAgentUsage,
  invalidateAndRefreshAgentUsage,
  primeAgentUsage,
} from "../agents/usageCache";
import { AgySwitchAccountModal, AgySwitchModalPhase } from "./AgySwitchAccountModal";
import { StatusBanner } from "./NovaSwitch";
import { AgyInlineEditorCard, type InlineEditorState } from "./agy/AgyInlineEditorCard";
import { AgyPluginsPanel } from "./agy/AgyPluginsPanel";
import {
  AgySkillsAgentsPanel,
  type SkillScopeFilter,
} from "./agy/AgySkillsAgentsPanel";
import { AgyRulesPanel } from "./agy/AgyRulesPanel";
import { AgyMcpPanel } from "./agy/AgyMcpPanel";
import { AgyPermissionsPanel } from "./agy/AgyPermissionsPanel";
import { AgyStoragePanel, CLEAN_PRESETS } from "./agy/AgyStoragePanel";

function isLikelyGoogleAuthPayload(raw: string): boolean {
  const s = raw.trim();
  if (s.length < 24 || s.length > 2048 || /[\r\n\s]/.test(s)) return false;
  if (/^https?:\/\/\S+[?&]code=[^&]+/i.test(s)) return true;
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
  renderRailHeader?: (admin: AgyAdminHeaderActions) => React.ReactNode;
  quotaBadge?: React.ReactNode;
  renderDefaultsTab?: (cliExtras?: AgyDefaultsCliExtras) => React.ReactNode;
  renderQuotaTab?: (admin: AgyAdminHeaderActions) => React.ReactNode;
  desktopApp?: AgyDesktopAppRailIntegration;
  focusRequest?: { tab: AgyEmbeddedSubTab; token: number } | null;
}

type AdminSubTab = AgyEmbeddedSubTab;

export const AgyWorkspaceAdminSection: React.FC<AgyWorkspaceAdminSectionProps> = ({
  snapshot,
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
    focusRequest?.tab ?? (renderQuotaTab ? "quota" : "defaults")
  );
  const activeSubTabRef = useRef(activeSubTab);
  activeSubTabRef.current = activeSubTab;
  const lastHandledFocusTokenRef = useRef<number | null>(
    focusRequest?.token ? focusRequest.token : null
  );

  const switchSubTab = useCallback(
    (next: AdminSubTab) => {
      if (next !== activeSubTab) {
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
    if (!focusRequest?.token) return;
    if (lastHandledFocusTokenRef.current === focusRequest.token) return;
    lastHandledFocusTokenRef.current = focusRequest.token;
    const prev = activeSubTabRef.current;
    if (focusRequest.tab !== prev) {
      setActiveSubTab(focusRequest.tab);
      setEditor(null);
    }
  }, [focusRequest?.tab, focusRequest?.token]);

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
      const key = normalizePathKey(clean);
      if (seen.has(key)) return;
      seen.add(key);
      const short = name || pathBasename(clean, clean);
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
          prev.some((p) => normalizePathKey(p) === normalizePathKey(picked))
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
    (rw) => !trustedWorkspaces.some((tw) => normalizePathKey(tw) === normalizePathKey(rw.path))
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

  const renderInlineEditor = () => (
    <AgyInlineEditorCard
      editor={editor}
      selectedWorkspace={selectedWorkspace}
      onChangeContent={(content) =>
        setEditor((prev) =>
          prev ? { ...prev, content, confirmDelete: false } : prev
        )
      }
      onRequestConfirmDelete={() =>
        setEditor((prev) => (prev ? { ...prev, confirmDelete: true } : prev))
      }
      onSave={() => void handleSaveEditor()}
      onDelete={() => void handleDeleteEditorFile()}
      onClose={() => setEditor(null)}
    />
  );

  // Embedded Option 09 + Grouped CLI / Desktop App Left Category Rail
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
          className="agent-rail-nav has-sliding-pill"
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

          <TabStage stageKey={activeSubTab} className="agent-rail-stage">
            {activeSubTab === "defaults" &&
              renderDefaultsTab &&
              renderDefaultsTab({
                telemetryEnabled: Boolean(overview?.permissions.enableTelemetry),
                telemetryDisabled: mutatingCliSettings,
                onToggleTelemetry: (checked) =>
                  void handleCliSettingAction({ action: "set_telemetry", enabled: checked }),
              })}
            {activeSubTab === "quota" && renderQuotaTab && renderQuotaTab(adminActions)}
            {activeSubTab === "plugins" && (
              <AgyPluginsPanel
                loading={loading}
                hasOverview={Boolean(overview)}
                selectedWorkspace={selectedWorkspace}
                enabledPluginsCount={enabledPluginsCount}
                totalPluginsCount={totalPluginsCount}
                filteredPlugins={filteredPlugins}
                pluginQuery={pluginQuery}
                togglingPlugin={togglingPlugin}
                expandedPlugin={expandedPlugin}
                installOpen={installOpen}
                installTarget={installTarget}
                linkMarketplace={linkMarketplace}
                linkTarget={linkTarget}
                managingPlugin={managingPlugin}
                confirmUninstallPlugin={confirmUninstallPlugin}
                onRefresh={() => void loadOverview(selectedWorkspace)}
                onPluginQueryChange={setPluginQuery}
                onToggleInstallOpen={() => setInstallOpen((v) => !v)}
                onInstallTargetChange={setInstallTarget}
                onLinkMarketplaceChange={setLinkMarketplace}
                onLinkTargetChange={setLinkTarget}
                onToggleExpandPlugin={(name) =>
                  setExpandedPlugin((prev) => (prev === name ? null : name))
                }
                onTogglePlugin={(name, nextEnable) => void handleTogglePlugin(name, nextEnable)}
                onConfirmUninstallPlugin={setConfirmUninstallPlugin}
                onPluginManage={(action, target, marketplace) =>
                  void handlePluginManage(action, target, marketplace)
                }
              />
            )}
            {activeSubTab === "skills" && (
              <AgySkillsAgentsPanel
                loading={loading}
                skillsCount={skillsList.length}
                agentsCount={agentsList.length}
                selectedWorkspace={selectedWorkspace}
                workspaceOptions={workspaceOptions}
                skillQuery={skillQuery}
                skillFilter={skillFilter}
                createKind={createKind}
                createScope={createScope}
                createName={createName}
                createDesc={createDesc}
                createBody={createBody}
                creatingItem={creatingItem}
                filteredCustomAgents={filteredCustomAgents ?? []}
                filteredSkills={filteredSkills ?? []}
                inlineEditor={renderInlineEditor()}
                onWorkspaceScopeChange={(val) => void handleWorkspaceScopeChange(val)}
                onRefresh={() => void loadOverview(selectedWorkspace)}
                onSkillQueryChange={setSkillQuery}
                onToggleCreateKind={(kind) => {
                  setCreateKind((k) => (k === kind ? null : kind));
                  setCreateScope(selectedWorkspace ? "workspace" : "global");
                }}
                onCloseCreate={() => setCreateKind(null)}
                onSkillFilterChange={setSkillFilter}
                onCreateScopeChange={setCreateScope}
                onCreateNameChange={setCreateName}
                onCreateDescChange={setCreateDesc}
                onCreateBodyChange={setCreateBody}
                onCreateSkillOrAgent={() => void handleCreateSkillOrAgent()}
                onOpenInlineEditor={(opts) => void openInlineEditor(opts)}
              />
            )}
            {activeSubTab === "rules" && (
              <AgyRulesPanel
                loading={loading}
                selectedWorkspace={selectedWorkspace}
                workspaceOptions={workspaceOptions}
                ruleFilesList={ruleFilesList}
                inlineEditor={renderInlineEditor()}
                onWorkspaceScopeChange={(val) => void handleWorkspaceScopeChange(val)}
                onRefresh={() => void loadOverview(selectedWorkspace)}
                onOpenInlineEditor={(opts) => void openInlineEditor(opts)}
              />
            )}
            {activeSubTab === "mcp" && (
              <AgyMcpPanel
                loading={loading}
                totalMcpCount={totalMcpCount}
                mcpServers={overview?.mcpServers ?? []}
                mcpName={mcpName}
                mcpTarget={mcpTarget}
                mcpArgs={mcpArgs}
                mcpEnvText={mcpEnvText}
                mcpHeadersText={mcpHeadersText}
                mcpAdvancedOpen={mcpAdvancedOpen}
                mutatingMcp={mutatingMcp}
                onRefresh={() => void loadOverview(selectedWorkspace)}
                onMcpNameChange={setMcpName}
                onMcpTargetChange={setMcpTarget}
                onMcpArgsChange={setMcpArgs}
                onMcpEnvTextChange={setMcpEnvText}
                onMcpHeadersTextChange={setMcpHeadersText}
                onToggleMcpAdvanced={() => setMcpAdvancedOpen((v) => !v)}
                onAddMcp={() => void handleAddMcp()}
                onMcpAction={(action, name) => void handleMcpAction(action, name)}
              />
            )}
            {activeSubTab === "permissions" && (
              <AgyPermissionsPanel
                loading={loading}
                overview={overview}
                ruleScope={ruleScope}
                sharedRulesCount={sharedRulesCount}
                cliRulesCount={cliRulesCount}
                ruleList={ruleList}
                ruleInput={ruleInput}
                mutatingRule={mutatingRule}
                mutatingCliSettings={mutatingCliSettings}
                trustedWorkspaces={trustedWorkspaces}
                untrackedRecentWorkspaces={untrackedRecentWorkspaces}
                customModelOpen={customModelOpen}
                cmId={cmId}
                cmName={cmName}
                cmUrl={cmUrl}
                cmApiKeyEnv={cmApiKeyEnv}
                cmThinking={cmThinking}
                cliModelDraft={cliModelDraft}
                inlineEditor={renderInlineEditor()}
                onRefresh={() => void loadOverview(selectedWorkspace)}
                onRuleScopeChange={setRuleScope}
                onRuleListChange={setRuleList}
                onRuleInputChange={setRuleInput}
                onAddRule={(overrideRule) => void handleAddRule(overrideRule)}
                onRemoveRule={(bucket, rule) => void handleRemoveRule(bucket, rule)}
                onCliSettingAction={handleCliSettingAction}
                onToggleCustomModelOpen={() => setCustomModelOpen((v) => !v)}
                onCmIdChange={setCmId}
                onCmNameChange={setCmName}
                onCmUrlChange={setCmUrl}
                onCmApiKeyEnvChange={setCmApiKeyEnv}
                onCmThinkingChange={setCmThinking}
                onCliModelDraftChange={setCliModelDraft}
                onOpenInlineEditor={(opts) => void openInlineEditor(opts)}
              />
            )}
            {activeSubTab === "storage" && (
              <AgyStoragePanel
                loading={loading}
                overview={overview}
                convBusy={convBusy}
                cleanOpen={cleanOpen}
                cleanPresetKey={cleanPresetKey}
                cleanPreviewOutput={cleanPreviewOutput}
                confirmDeleteBackups={confirmDeleteBackups}
                rcInstanceInput={rcInstanceInput}
                rcBusy={rcBusy}
                opsBusy={opsBusy}
                micAddrInput={micAddrInput}
                changelogText={changelogText}
                inlineEditor={renderInlineEditor()}
                onRefresh={() => void loadOverview(selectedWorkspace)}
                onConversationsAction={(action, dryRun) =>
                  void handleConversationsAction(action, dryRun)
                }
                onToggleCleanOpen={() => {
                  setCleanOpen((v) => !v);
                  setCleanPreviewOutput(null);
                }}
                onCleanPresetKeyChange={(val) => {
                  setCleanPresetKey(val);
                  setCleanPreviewOutput(null);
                }}
                onConfirmDeleteBackups={() => setConfirmDeleteBackups(true)}
                onRcInstanceInputChange={setRcInstanceInput}
                onRemoteControlAction={(action) => void handleRemoteControlAction(action)}
                onMicAddrInputChange={setMicAddrInput}
                onAgyOps={(op) => void handleAgyOps(op)}
                onOpenInlineEditor={(opts) => void openInlineEditor(opts)}
              />
            )}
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
                {renderInlineEditor()}
              </>
            )}
            {activeSubTab === "app_rules" && desktopApp?.renderAppRulesPanel()}
          </TabStage>
        </div>
        {switchModal}
      </div>
    );
};
