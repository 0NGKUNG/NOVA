import React, { useCallback, useEffect, useLayoutEffect, useMemo, useRef, useState } from "react";
import { createPortal } from "react-dom";
import {
  Archive,
  Bell,
  BellRing,
  Check,
  ChevronDown,
  ExternalLink,
  FolderGit2,
  GitBranch,
  GitFork,
  MoreHorizontal,
  Pin,
  Plus,
  RefreshCw,
  Scan,
  Settings,
  Trash2,
  Upload,
  X,
} from "lucide-react";
import {
  AgentSession,
  CalendarItem,
  ChatSecretsStatus,
  ChatStreamEvent,
  ChatThread,
  NovaSnapshot,
} from "../types";
import {
  isTauriRuntime,
  NOVA_CHAT_STREAM_EVENT,
  NOVA_DEV_EVENT,
  NOVA_ISLAND_FOLD_EVENT,
  novaApi,
} from "../lib/novaClient";
import { listenForNativeDialogState, withNativeDialog } from "../lib/nativeDialog";
import {
  loadCachedCalendarItems,
  saveCachedCalendarItems,
} from "../lib/calendarStore";
import {
  completeFocusBlock,
  computeFocusProgress,
  FocusPhase,
  FocusTimerState,
  formatFocusClock,
  formatLocalDayKey,
  getFocusPhaseTitle,
  getPhaseDurationSec,
  loadFocusState,
  normalizeFocusDurations,
  pauseFocusTimer,
  resetFocusTimer,
  resolveFocusRemainingSec,
  saveFocusState,
  selectFocusPhase,
  startFocusTimer,
} from "../lib/focusStore";
import {
  AgentCompletionNotification,
  buildNotificationFeed,
  CalendarNotificationItem,
  computeCalendarNotifications,
  DevEventNotification,
  FocusCompletionNotification,
  MAX_AGENT_COMPLETION_NOTIFICATIONS,
} from "../lib/notifications";
import {
  buildPopoverExtraRects,
  computePopoverPlacement,
  hitTestIslandRegions,
  HoverRect,
  ISLAND_HOVER_REGION_EVENT,
  ISLAND_POPOVER_SELECT_EVENT,
  IslandPopoverSelectDetail,
  notifyIslandPopoverSelect,
  resolveModalCloseCollapseLock,
  stepIslandPointerHoverState,
} from "../lib/islandHover";
import { useIslandHoverRegion } from "../components/IslandPopover";
import { playNovaCue, warmNovaAudio } from "../lib/soundEngine";
import {
  clamp,
  ISLAND_CLOSE_DAMPING,
  ISLAND_CLOSE_RESPONSE,
  ISLAND_OPEN_DAMPING,
  ISLAND_OPEN_RESPONSE,
  lerp,
  prefersReducedMotion,
  revealCurve,
  TrackedValue,
} from "../lib/islandSpring";
import { Nova, NovaIntroPose, NovaMotionBridge, NovaState } from "../components/Nova";
import { NovaPillIndicator } from "../components/NovaPillIndicator";
import {
  formatElapsedTimer,
  formatIdleDateTime,
  PillIndicatorMode,
} from "../lib/pillIndicator";
import { SupernovaIntroOverlay } from "../components/SupernovaIntroOverlay";
import { AlertNotificationSurface } from "../components/AlertNotificationSurface";
import { SessionTelemetryView } from "../components/SessionTelemetryView";
import { WorktreeBanner } from "../components/WorktreeBanner";
import { AgentBrandIcon } from "../components/AgentComposer";
import {
  AGENT_DROP_FILES_EVENT,
  CHAT_DROP_FILES_EVENT,
  enqueuePendingDroppedFiles,
  extractFilesFromDataTransfer,
} from "../lib/fileAttachments";
import { NewRunBar, SessionCockpit } from "../components/SessionCockpit";
import { PastCliHistoryPanel } from "../components/PastCliHistoryPopover";
import { HistorySubtabIcon, NovaIcon } from "../components/NovaIcons";
import { TabStage } from "../components/TabStage";
import {
  getAgentDescriptor,
  isNovaCliSession,
  resolveDefaultAgentProvider,
} from "../agents/registry";
import { refreshAgentUsageIfStale, supportsLiveCliUsage } from "../agents/usageCache";
import { ProjectSelectHero } from "../components/ProjectSelectHero";
import {
  isInternalChatSandboxPath,
  markProjectDeletedFromMemory,
  normalizeProjectPathKey,
  readRecentProjectPaths,
  writeRecentProjectPaths,
} from "../lib/projectHistory";
import { CalendarPanel } from "../components/CalendarPanel";
import { ChatPanel } from "../components/ChatPanel";
import { ShelfPanel } from "../components/ShelfPanel";
import { DevPanel } from "../components/DevPanel";
import { enqueuePendingShelfFiles, SHELF_DROP_FILES_EVENT } from "../lib/shelfStore";
import { AttachedImageItem } from "../components/AgentComposer";
import {
  createChatThread,
  loadCachedChatThreads,
  normalizeChatSettings,
  saveCachedChatThreads,
} from "../lib/chatStore";
import { FocusPopover } from "../components/FocusPopover";
import { NotificationsPopover } from "../components/NotificationsPopover";
import {
  ALERT_WIDTH,
  EXPANDED_RADIUS,
  EXPANDED_WIDTH,
  getSessionProjectPath,
  ISLAND_MODULE_TABS,
  IslandModuleTabId,
  IslandSurfaceMode,
  MAX_EXPANDED_HEIGHT,
  MAX_PILL_WIDTH,
  MIN_PILL_WIDTH,
  PILL_BREATHING_EXTRA_PX,
  PILL_HEIGHT,
  PILL_RADIUS,
  readStoredStringList,
  resolveWorkspaceLabel,
  SHADOW_BASE_H,
  SHADOW_BASE_W,
  writeStoredStringList,
} from "./island/islandHelpers";
import {
  DeleteModalBounds,
  ProjectDeleteModal,
  ProjectDeleteTarget,
} from "./island/ProjectDeleteModal";

interface IslandSurfaceProps {
  snapshot: NovaSnapshot;
  embeddedPreview?: boolean;
}

export const IslandSurface: React.FC<IslandSurfaceProps> = ({
  snapshot,
  embeddedPreview = false,
}) => {
  const { settings, sessions, pendingApprovals } = snapshot;
  const pendingQuestions = snapshot.pendingQuestions ?? [];
  const totalUrgentCount = pendingApprovals.length + pendingQuestions.length;

  const [islandMode, setIslandMode] = useState<IslandSurfaceMode>("workspace");
  const islandModeRef = useRef<IslandSurfaceMode>("workspace");
  const [activeModuleTab, setActiveModuleTab] = useState<IslandModuleTabId>("agents");
  const [agentsView, setAgentsView] = useState<"workspace" | "history">("workspace");
  const tabButtonRefs = useRef<Partial<Record<IslandModuleTabId, HTMLButtonElement | null>>>({});
  const tabInkRef = useRef<HTMLSpanElement | null>(null);
  const [selectedSessionId, setSelectedSessionId] = useState<string | null>(null);
  const [isNewChatDraft, setIsNewChatDraft] = useState(true);
  const [forkingSessionId, setForkingSessionId] = useState<string | null>(null);
  const [selectedWorkspacePath, setSelectedWorkspacePath] = useState(
    () => readRecentProjectPaths()[0] ?? ""
  );
  const [addedWorkspacePaths, setAddedWorkspacePaths] = useState<string[]>(readRecentProjectPaths);
  const [projectMenuOpen, setProjectMenuOpen] = useState(false);
  const [projectMenuPosition, setProjectMenuPosition] = useState<{
    top: number;
    left: number;
    maxHeight: number;
  } | null>(null);
  const projectSwitcherRef = useRef<HTMLDivElement | null>(null);
  const projectMenuRef = useRef<HTMLDivElement | null>(null);
  const [hiddenProjectPaths, setHiddenProjectPaths] = useState<string[]>(() =>
    readStoredStringList("nova_hidden_project_tabs")
  );
  const [hiddenChatIds, setHiddenChatIds] = useState<string[]>(() =>
    readStoredStringList("nova_hidden_chat_tabs")
  );
  const [projectActionMenu, setProjectActionMenu] = useState<{
    path: string;
    label: string;
    top: number;
    left: number;
  } | null>(null);
  const projectSubmenuRef = useRef<HTMLDivElement | null>(null);
  const [deleteProjectTarget, setDeleteProjectTarget] = useState<ProjectDeleteTarget | null>(null);
  const [deletingProject, setDeletingProject] = useState(false);
  const [deleteModalBounds, setDeleteModalBounds] = useState<DeleteModalBounds | null>(null);

  const [supernovaIntro, setSupernovaIntro] = useState<{ active: boolean; key: number }>({
    active: false,
    key: 0,
  });
  const supernovaActiveRef = useRef<boolean>(false);
  const introNovaPoseRef = useRef<NovaIntroPose | null>(null);

  // DOM measurement & animation refs (zero React re-renders and zero DOM layout reads during expand/collapse)
  const viewportRef = useRef<HTMLDivElement | null>(null);
  const shadowRef = useRef<HTMLDivElement | null>(null);
  const shellRef = useRef<HTMLDivElement | null>(null);
  const persistentNovaRef = useRef<HTMLDivElement | null>(null);
  const topbarRef = useRef<HTMLDivElement | null>(null);
  const topbarTabsRef = useRef<HTMLDivElement | null>(null);
  const topbarControlsRef = useRef<HTMLDivElement | null>(null);
  const islandBodyRef = useRef<HTMLDivElement | null>(null);
  const pillLayerRef = useRef<HTMLDivElement | null>(null);
  const pillMeasureRef = useRef<HTMLDivElement | null>(null);
  const pillSizerRef = useRef<HTMLDivElement | null>(null);
  const closedStatusRef = useRef<HTMLDivElement | null>(null);
  const expandedLayerRef = useRef<HTMLDivElement | null>(null);
  const expandedMeasureRef = useRef<HTMLDivElement | null>(null);

  // Single persistent living Nova canvas across folded pill, expanded workspace, and Alert mode
  const persistentNovaActiveRef = useRef<boolean>(true);
  const persistentNovaWakeRef = useRef<(() => void) | null>(null);
  const novaFxRef = useRef<NovaMotionBridge | null>(null);
  const pillInnerWidthRef = useRef<number>(MIN_PILL_WIDTH - 2);
  const isMorphingRef = useRef<boolean>(false);
  const [islandExpandedVisual, setIslandExpandedVisual] = useState<boolean>(embeddedPreview);
  const use12HourTime = settings.timeFormat === "12h";
  const [idleClockText, setIdleClockText] = useState<string>(() =>
    formatIdleDateTime(new Date(), use12HourTime)
  );
  const [nowTickMs, setNowTickMs] = useState<number>(() => Date.now());
  const [calendarItems, setCalendarItems] = useState<CalendarItem[]>(() =>
    loadCachedCalendarItems()
  );
  const [calendarHydrated, setCalendarHydrated] = useState(false);

  const normalizedChatSettings = useMemo(
    () => normalizeChatSettings(settings.chat),
    [settings.chat]
  );
  const [chatThreads, setChatThreads] = useState<ChatThread[]>(() => loadCachedChatThreads());
  const [ephemeralChatThread, setEphemeralChatThread] = useState<ChatThread | null>(() =>
    normalizedChatSettings.defaultTemporaryMode
      ? createChatThread({
          provider: normalizedChatSettings.defaultProvider,
          model: normalizedChatSettings.defaultModel ?? null,
          personaId: normalizedChatSettings.activePersonaId,
          ephemeral: true,
        })
      : null
  );
  const [unsavedChatThread, setUnsavedChatThread] = useState<ChatThread | null>(null);
  const [activeChatId, setActiveChatId] = useState<string>(() => {
    const cached = loadCachedChatThreads();
    return cached[0]?.id ?? "";
  });
  const [chatStreamingRun, setChatStreamingRun] = useState<{
    runId: string;
    threadId: string;
    messageId: string;
  } | null>(null);
  const [chatSecretsStatus, setChatSecretsStatus] = useState<ChatSecretsStatus | null>(null);
  const [agentHandoffDraft, setAgentHandoffDraft] = useState<{
    prompt: string;
    seq: number;
    images: AttachedImageItem[];
  } | null>(null);
  const [chatHandoffDraft, setChatHandoffDraft] = useState<{
    prompt: string;
    seq: number;
  } | null>(null);
  const [sessionRewindDraft, setSessionRewindDraft] = useState<{
    prompt: string;
    seq: number;
  } | null>(null);
  const [dismissedCalNotiIds, setDismissedCalNotiIds] = useState<string[]>([]);
  const [snoozedCalNotiUntil, setSnoozedCalNotiUntil] = useState<Record<string, number>>({});
  const [agentCompletionNotis, setAgentCompletionNotis] = useState<AgentCompletionNotification[]>(
    []
  );
  const [focusCompletionNotis, setFocusCompletionNotis] = useState<FocusCompletionNotification[]>(
    []
  );
  const [devEventNotis, setDevEventNotis] = useState<DevEventNotification[]>([]);
  const [islandPinned, setIslandPinned] = useState(false);
  const islandPinnedRef = useRef(false);
  islandPinnedRef.current = islandPinned;
  const [snipBusy, setSnipBusy] = useState(false);
  const [notiPopoverOpen, setNotiPopoverOpen] = useState(false);
  const [focusPopoverOpen, setFocusPopoverOpen] = useState(false);
  const focusPopoverOpenRef = useRef<boolean>(false);
  focusPopoverOpenRef.current = focusPopoverOpen;
  const focusDurations = useMemo(
    () =>
      normalizeFocusDurations({
        focusMinutes: settings.focusMinutes,
        shortBreakMinutes: settings.focusShortBreakMinutes,
        longBreakMinutes: settings.focusLongBreakMinutes,
      }),
    [settings.focusMinutes, settings.focusShortBreakMinutes, settings.focusLongBreakMinutes]
  );
  const [focusState, setFocusState] = useState<FocusTimerState>(() =>
    loadFocusState(focusDurations)
  );
  const [focusTickMs, setFocusTickMs] = useState<number>(() => Date.now());
  const [calendarJumpTarget, setCalendarJumpTarget] = useState<{
    dateKey: string;
    seq: number;
  } | null>(null);
  const activeModuleTabRef = useRef<IslandModuleTabId>(activeModuleTab);
  activeModuleTabRef.current = activeModuleTab;
  const selectedSessionIdRef = useRef<string | null>(selectedSessionId);
  selectedSessionIdRef.current = selectedSessionId;
  const seenCalNotiIdsRef = useRef<Set<string>>(new Set());
  const postHydrationSeededRef = useRef<boolean>(false);
  const [workingElapsedSec, setWorkingElapsedSec] = useState<number>(0);
  const workingStartedAtRef = useRef<number | null>(null);
  const [recentCompletion, setRecentCompletion] = useState<{
    key: string;
    sub: string;
  } | null>(null);
  const prevActiveCliIdsRef = useRef<Set<string>>(new Set());
  const manuallyClosedIdsRef = useRef<Set<string>>(new Set());
  const dockCommitTimerRef = useRef<number | null>(null);

  const vpSizeRef = useRef<{ w: number; h: number }>({
    w: typeof window !== "undefined" ? window.innerWidth || 900 : 900,
    h: typeof window !== "undefined" ? window.innerHeight || 690 : 690,
  });
  const lastAppliedExpWRef = useRef<number>(0);
  const lastRectPushMsRef = useRef<number>(0);
  const foldTimerRef = useRef<number | null>(null);

  const pillWidthRef = useRef<number>(MIN_PILL_WIDTH);
  const expandedHeightRef = useRef<number>(240);
  const expandedRef = useRef<boolean>(embeddedPreview);
  const isSettledExpandedRef = useRef<boolean>(embeddedPreview);
  const isClosingFromExpandedRef = useRef<boolean>(false);
  const startupIntroPlayedRef = useRef(false);
  const pillHoveredRef = useRef<boolean>(false);
  const proximityRef = useRef<number>(0);
  const pointerInsideRef = useRef<boolean>(false);
  const openedByUrgentRef = useRef<boolean>(false);
  const openedForAlertOnlyRef = useRef<boolean>(false);
  const prevUrgentCountRef = useRef<number>(0);
  const suppressCollapseUntilMainReturnRef = useRef<boolean>(false);
  const lastPointerPosRef = useRef<{ x: number; y: number } | null>(null);
  const pushedExtraKeyRef = useRef<string>("");
  const keepOpenAfterSendUntilRef = useRef<number>(0);
  const nativeDialogOpenRef = useRef<boolean>(false);
  const soundEnabledRef = useRef<boolean>(settings.soundEnabled);
  const pendingCountRef = useRef<number>(totalUrgentCount);
  const collapseDelayMsRef = useRef<number>(settings.islandCollapseDelayMs ?? 0);
  const suppressFullscreenSettingRef = useRef<boolean>(Boolean(settings.suppressFullscreen));
  const liveFullscreenRef = useRef<boolean>(false);
  const suppressFullscreenRef = useRef<boolean>(false);
  const [islandDragOver, setIslandDragOver] = useState(false);
  const islandDragDepthRef = useRef(0);

  soundEnabledRef.current = settings.soundEnabled;
  pendingCountRef.current = totalUrgentCount;

  // Prevent WebView2 from accidentally navigating to a dropped file:// URL anywhere on the window
  useEffect(() => {
    const onWinDragOver = (e: DragEvent) => {
      if (e.dataTransfer?.types?.includes("Files")) {
        e.preventDefault();
      }
    };
    const clearDrag = () => {
      islandDragDepthRef.current = 0;
      setIslandDragOver(false);
    };
    const onWinDrop = (e: DragEvent) => {
      if (e.dataTransfer?.types?.includes("Files")) {
        e.preventDefault();
      }
      clearDrag();
    };
    window.addEventListener("dragover", onWinDragOver);
    window.addEventListener("drop", onWinDrop);
    window.addEventListener("dragend", clearDrag);
    return () => {
      window.removeEventListener("dragover", onWinDragOver);
      window.removeEventListener("drop", onWinDrop);
      window.removeEventListener("dragend", clearDrag);
    };
  }, []);
  collapseDelayMsRef.current = Math.max(0, Math.min(60_000, settings.islandCollapseDelayMs ?? 0));
  suppressFullscreenSettingRef.current = Boolean(settings.suppressFullscreen);
  suppressFullscreenRef.current = Boolean(settings.suppressFullscreen && liveFullscreenRef.current);

  const widthTrackRef = useRef<TrackedValue>(
    new TrackedValue(embeddedPreview ? EXPANDED_WIDTH : MIN_PILL_WIDTH)
  );
  const heightTrackRef = useRef<TrackedValue>(
    new TrackedValue(embeddedPreview ? 240 : PILL_HEIGHT)
  );
  const radiusTrackRef = useRef<TrackedValue>(
    new TrackedValue(embeddedPreview ? EXPANDED_RADIUS : PILL_RADIUS)
  );
  const rafIdRef = useRef<number>(0);
  const lastFrameMsRef = useRef<number>(0);
  const pushedRectRef = useRef<{ x: number; y: number; w: number; h: number }>({
    x: -1,
    y: -1,
    w: -1,
    h: -1,
  });

  const hiddenChatIdSet = useMemo(() => new Set(hiddenChatIds), [hiddenChatIds]);
  const hiddenProjectSet = useMemo(
    () => new Set(hiddenProjectPaths.map((p) => p.toLowerCase())),
    [hiddenProjectPaths]
  );
  const cliSessions = useMemo(() => sessions.filter(isNovaCliSession), [sessions]);
  const visibleCliSessions = useMemo(
    () =>
      cliSessions.filter(
        (s) =>
          !isInternalChatSandboxPath(getSessionProjectPath(s)) &&
          !hiddenChatIdSet.has(s.conversationId) &&
          (!s.cliConversationId || !hiddenChatIdSet.has(s.cliConversationId)) &&
          !hiddenProjectSet.has(getSessionProjectPath(s).toLowerCase())
      ),
    [cliSessions, hiddenChatIdSet, hiddenProjectSet]
  );
  const activeAgentCount = useMemo(
    () =>
      visibleCliSessions.filter(
        (s) => s.status === "active" || s.status === "waiting_approval"
      ).length,
    [visibleCliSessions]
  );

  // Optional read-only Desktop App activity indicator (#15) — never enters NOVA CLI tabs
  const activeAppSession = useMemo(() => {
    if (!settings.showAppActivityInPill) return null;
    const now = Date.now();
    return (
      sessions.find((s) => {
        if (isNovaCliSession(s)) return false;
        if (s.status !== "active" && s.status !== "waiting_approval") return false;
        const ts = Date.parse(s.updatedAt);
        return Number.isNaN(ts) || now - ts < 5 * 60_000;
      }) ?? null
    );
  }, [sessions, settings.showAppActivityInPill]);

  const isAnyAgentWorking = activeAgentCount > 0 || Boolean(activeAppSession);

  const agyDesc = getAgentDescriptor(snapshot, "agy");
  const codexDesc = getAgentDescriptor(snapshot, "codex_cli");
  const agyBusy = useMemo(
    () =>
      sessions.some((s) => {
        const active = s.status === "active" || s.status === "waiting_approval";
        if (!active) return false;
        if (!isNovaCliSession(s)) return true;
        return (s.runtimeProvider ?? "agy") === "agy";
      }),
    [sessions]
  );
  const codexBusy = useMemo(
    () =>
      sessions.some(
        (s) =>
          isNovaCliSession(s) &&
          (s.status === "active" || s.status === "waiting_approval") &&
          s.runtimeProvider === "codex_cli"
      ),
    [sessions]
  );
  const prevUsageBusyRef = useRef<{ agy: boolean; codex_cli: boolean }>({
    agy: false,
    codex_cli: false,
  });
  const lastAutoUsageSyncRef = useRef<{ agy: number; codex_cli: number }>({
    agy: 0,
    codex_cli: 0,
  });
  const pendingUsageTimersRef = useRef<Partial<Record<"agy" | "codex_cli", number>>>({});

  useEffect(() => {
    return () => {
      for (const timer of Object.values(pendingUsageTimersRef.current)) {
        if (timer !== undefined) window.clearTimeout(timer);
      }
    };
  }, []);

  // Event-driven post-turn usage refresh (60s cooldown per provider, zero idle polling)
  useEffect(() => {
    const prevAgy = prevUsageBusyRef.current.agy;
    const prevCodex = prevUsageBusyRef.current.codex_cli;
    prevUsageBusyRef.current = { agy: agyBusy, codex_cli: codexBusy };

    const transitions = [
      ["agy", prevAgy, agyBusy, Boolean(agyDesc?.available)],
      ["codex_cli", prevCodex, codexBusy, Boolean(codexDesc?.available)],
    ] as const;

    for (const [provider, wasBusy, nowBusy, available] of transitions) {
      if (embeddedPreview || !available || !wasBusy || nowBusy) continue;
      const existingTimer = pendingUsageTimersRef.current[provider];
      if (existingTimer !== undefined) {
        window.clearTimeout(existingTimer);
      }
      pendingUsageTimersRef.current[provider] = window.setTimeout(() => {
        delete pendingUsageTimersRef.current[provider];
        const now = Date.now();
        if (now - lastAutoUsageSyncRef.current[provider] < 60_000) return;
        lastAutoUsageSyncRef.current[provider] = now;
        void refreshAgentUsageIfStale(provider, 60_000, { background: true }).catch(() => {});
      }, 1500);
    }
  }, [agyBusy, codexBusy, embeddedPreview, agyDesc?.available, codexDesc?.available]);

  // Hydrate persisted Calendar items from NOVA Core once on mount
  useEffect(() => {
    let cancelled = false;
    void novaApi
      .getCalendarItems()
      .then((res) => {
        if (cancelled || !res || !Array.isArray(res.items)) return;
        setCalendarItems((current) => {
          if (res.items.length === 0 && current.length > 0) {
            void novaApi.saveCalendarItems(current).catch(() => {});
            return current;
          }
          saveCachedCalendarItems(res.items);
          return res.items;
        });
      })
      .catch(() => {
        // Fallback to cached localStorage items when core is offline
      })
      .finally(() => {
        if (!cancelled) setCalendarHydrated(true);
      });
    return () => {
      cancelled = true;
    };
  }, []);

  const commitCalendarItems = useCallback((updater: (prev: CalendarItem[]) => CalendarItem[]) => {
    setCalendarItems((prev) => {
      const next = updater(prev);
      saveCachedCalendarItems(next);
      void novaApi.saveCalendarItems(next).catch(() => {});
      return next;
    });
  }, []);

  const refreshChatSecretsStatus = useCallback(() => {
    void novaApi
      .getChatSecretsStatus()
      .then((res) => {
        if (res?.ok && res.status) setChatSecretsStatus(res.status);
      })
      .catch(() => {});
  }, []);

  // Hydrate persisted Chat threads and secrets status from NOVA Core on mount
  useEffect(() => {
    let cancelled = false;
    void novaApi
      .getChatThreads()
      .then((res) => {
        if (cancelled || !res || !Array.isArray(res.threads)) return;
        setChatThreads((current) => {
          if (res.threads.length === 0 && current.length > 0) {
            void novaApi.saveChatThreads(current).catch(() => {});
            return current;
          }
          saveCachedChatThreads(res.threads);
          return res.threads;
        });
      })
      .catch(() => {});
    refreshChatSecretsStatus();
    return () => {
      cancelled = true;
    };
  }, [refreshChatSecretsStatus]);

  // Keep at least one active thread available for ChatPanel
  const activeChatThread = useMemo<ChatThread>(() => {
    if (unsavedChatThread && activeChatId === unsavedChatThread.id) {
      return unsavedChatThread;
    }
    if (ephemeralChatThread && (activeChatId === ephemeralChatThread.id || !activeChatId)) {
      return ephemeralChatThread;
    }
    const found = chatThreads.find((t) => t.id === activeChatId);
    if (found) return found;
    if (chatThreads.length > 0) return chatThreads[0];
    if (ephemeralChatThread) return ephemeralChatThread;
    return createChatThread({
      provider: normalizedChatSettings.defaultProvider,
      model: normalizedChatSettings.defaultModel ?? null,
      personaId: normalizedChatSettings.activePersonaId,
      ephemeral: normalizedChatSettings.defaultTemporaryMode,
    });
  }, [activeChatId, chatThreads, ephemeralChatThread, normalizedChatSettings, unsavedChatThread]);

  const commitChatThreads = useCallback((updater: (prev: ChatThread[]) => ChatThread[]) => {
    setChatThreads((prev) => {
      const next = updater(prev);
      saveCachedChatThreads(next);
      void novaApi.saveChatThreads(next).catch(() => {});
      return next;
    });
  }, []);

  const handleSelectChatThread = useCallback((threadId: string) => {
    setActiveChatId(threadId);
  }, []);

  const handleCreateChatThread = useCallback(
    (opts?: { ephemeral?: boolean }) => {
      const isEph = Boolean(opts?.ephemeral);
      const fresh = createChatThread({
        provider: normalizedChatSettings.defaultProvider,
        model: normalizedChatSettings.defaultModel ?? null,
        personaId: normalizedChatSettings.activePersonaId,
        ephemeral: isEph,
      });
      if (isEph) {
        setEphemeralChatThread(fresh);
        setUnsavedChatThread(null);
        setActiveChatId(fresh.id);
      } else {
        setEphemeralChatThread(null);
        setUnsavedChatThread(fresh);
        setActiveChatId(fresh.id);
      }
    },
    [normalizedChatSettings]
  );

  const handleCloseChatThread = useCallback(
    (threadId: string) => {
      if (activeChatThread.id !== threadId) return;
      handleCreateChatThread({ ephemeral: normalizedChatSettings.defaultTemporaryMode });
    },
    [activeChatThread.id, handleCreateChatThread, normalizedChatSettings.defaultTemporaryMode]
  );

  const handleUpdateChatThread = useCallback(
    (threadId: string, updater: (prev: ChatThread) => ChatThread) => {
      if (ephemeralChatThread && ephemeralChatThread.id === threadId) {
        setEphemeralChatThread((prev) => (prev && prev.id === threadId ? updater(prev) : prev));
        return;
      }
      if (unsavedChatThread && unsavedChatThread.id === threadId) {
        const updated = updater(unsavedChatThread);
        if (updated.messages.length > 0) {
          setUnsavedChatThread(null);
          commitChatThreads((prev) => [updated, ...prev.filter((thread) => thread.id !== threadId)]);
        } else {
          setUnsavedChatThread(updated);
        }
        setActiveChatId(threadId);
        return;
      }
      commitChatThreads((prev) => {
        const exists = prev.some((t) => t.id === threadId);
        if (exists) {
          return prev.map((t) => (t.id === threadId ? updater(t) : t));
        }
        const created = updater(activeChatThread);
        return created.ephemeral ? prev : [created, ...prev];
      });
      setActiveChatId(threadId);
    },
    [activeChatThread, commitChatThreads, ephemeralChatThread, unsavedChatThread]
  );

  const handleSaveEphemeralChatThread = useCallback(() => {
    if (!ephemeralChatThread) return;
    const saved: ChatThread = {
      ...ephemeralChatThread,
      ephemeral: false,
      title:
        ephemeralChatThread.title === "Temporary chat"
          ? "Saved chat"
          : ephemeralChatThread.title,
      updatedAt: new Date().toISOString(),
    };
    setEphemeralChatThread(null);
    commitChatThreads((prev) => [saved, ...prev.filter((t) => t.id !== saved.id)]);
    setActiveChatId(saved.id);
  }, [commitChatThreads, ephemeralChatThread]);

  const handleDeleteChatThread = useCallback(
    (threadId: string) => {
      if (ephemeralChatThread && ephemeralChatThread.id === threadId) {
        setEphemeralChatThread(null);
        const fallback = chatThreads[0];
        if (fallback) {
          setActiveChatId(fallback.id);
        } else {
          handleCreateChatThread({ ephemeral: normalizedChatSettings.defaultTemporaryMode });
        }
        return;
      }
      const fallback = chatThreads.find((thread) => thread.id !== threadId);
      commitChatThreads((prev) => {
        return prev.filter((t) => t.id !== threadId);
      });
      if (activeChatId === threadId) {
        if (fallback) {
          setActiveChatId(fallback.id);
        } else {
          handleCreateChatThread({ ephemeral: normalizedChatSettings.defaultTemporaryMode });
        }
      }
    },
    [
      activeChatId,
      chatThreads,
      commitChatThreads,
      ephemeralChatThread,
      handleCreateChatThread,
      normalizedChatSettings.defaultTemporaryMode,
    ]
  );

  // Listen for real-time Chat SSE/CLI deltas regardless of which Island tab is currently active
  useEffect(() => {
    const onChatStream = (ev: Event) => {
      const detail = (ev as CustomEvent<ChatStreamEvent>).detail;
      if (!detail || !detail.threadId || !detail.messageId) return;

      const applyEventToThread = (thread: ChatThread): ChatThread => {
        if (thread.id !== detail.threadId) return thread;
        const nextMsgs = thread.messages.map((m) => {
          if (m.id !== detail.messageId) return m;
          if (detail.event === "delta") {
            return { ...m, content: `${m.content}${detail.delta ?? ""}` };
          }
          if (detail.event === "reasoning") {
            return {
              ...m,
              reasoning: `${m.reasoning ?? ""}${detail.text ?? ""}`,
            };
          }
          if (detail.event === "done") {
            return {
              ...m,
              content:
                detail.content && detail.content.length >= m.content.length
                  ? detail.content
                  : m.content,
              reasoning: detail.reasoning ?? m.reasoning ?? null,
              model: detail.model ?? m.model ?? null,
              error: null,
            };
          }
          if (detail.event === "error") {
            return {
              ...m,
              error: detail.error || "Chat request failed.",
            };
          }
          return m;
        });

        return {
          ...thread,
          updatedAt: new Date().toISOString(),
          cliConversationId: detail.cliConversationId ?? thread.cliConversationId ?? null,
          cliProvider: detail.cliConversationId
            ? detail.provider ?? thread.provider
            : thread.cliProvider ?? null,
          messages: nextMsgs,
        };
      };

      const isFinal = detail.event === "done" || detail.event === "error";
      setEphemeralChatThread((prev) => {
        if (!prev || prev.id !== detail.threadId) return prev;
        return applyEventToThread(prev);
      });

      setChatThreads((prev) => {
        if (!prev.some((t) => t.id === detail.threadId)) return prev;
        const next = prev.map(applyEventToThread);
        if (isFinal) {
          saveCachedChatThreads(next);
          void novaApi.saveChatThreads(next).catch(() => {});
        }
        return next;
      });

      if (isFinal) {
        setChatStreamingRun((cur) => (cur && cur.runId === detail.runId ? null : cur));
      }
    };

    window.addEventListener(NOVA_CHAT_STREAM_EVENT, onChatStream);
    return () => {
      window.removeEventListener(NOVA_CHAT_STREAM_EVENT, onChatStream);
    };
  }, []);

  const dismissedCalNotiSet = useMemo(
    () => new Set(dismissedCalNotiIds),
    [dismissedCalNotiIds]
  );

  const calendarReminderMinutes = settings.calendarReminderMinutes ?? 15;
  const calendarWeekStart = settings.calendarWeekStart === "sunday" ? "sunday" : "monday";

  const calendarNotifications = useMemo(
    () =>
      computeCalendarNotifications({
        items: calendarItems,
        now: new Date(nowTickMs),
        leadMinutes: calendarReminderMinutes,
        weekStart: calendarWeekStart,
        dismissedIds: dismissedCalNotiSet,
        snoozedUntilMs: snoozedCalNotiUntil,
      }),
    [
      calendarItems,
      calendarReminderMinutes,
      calendarWeekStart,
      dismissedCalNotiSet,
      nowTickMs,
      snoozedCalNotiUntil,
    ]
  );

  useEffect(() => {
    const onDevEvent = (event: Event) => {
      const detail = (event as CustomEvent<Omit<DevEventNotification, "kind">>).detail;
      if (!detail || !detail.id || !detail.title) return;
      const entry: DevEventNotification = {
        ...detail,
        kind: "dev_event",
      };
      setDevEventNotis((prev) => [entry, ...prev.filter((x) => x.id !== entry.id)].slice(0, 12));
      playNovaCue(entry.tone === "error" ? "approval_needed" : "ready", soundEnabledRef.current);
    };
    window.addEventListener(NOVA_DEV_EVENT, onDevEvent);
    return () => window.removeEventListener(NOVA_DEV_EVENT, onDevEvent);
  }, []);

  const notificationFeed = useMemo(
    () =>
      buildNotificationFeed({
        pendingQuestions,
        pendingApprovals,
        calendarNotifications,
        agentCompletions: agentCompletionNotis,
        focusCompletions: focusCompletionNotis,
        devEvents: devEventNotis,
      }),
    [
      agentCompletionNotis,
      calendarNotifications,
      devEventNotis,
      focusCompletionNotis,
      pendingApprovals,
      pendingQuestions,
    ]
  );

  // Persist Focus timer state & keep idle duration aligned with Hub Settings
  useEffect(() => {
    saveFocusState(focusState);
  }, [focusState]);

  useEffect(() => {
    setFocusState((prev) => {
      if (prev.status !== "idle") return prev;
      const targetSec = getPhaseDurationSec(prev.phase, focusDurations);
      if (prev.totalSec === targetSec && prev.remainingSec === targetSec) return prev;
      return {
        ...prev,
        totalSec: targetSec,
        remainingSec: targetSec,
      };
    });
  }, [focusDurations]);

  useEffect(() => {
    if (focusState.status !== "running") return;
    setFocusTickMs(Date.now());
    const id = window.setInterval(() => setFocusTickMs(Date.now()), 500);
    return () => window.clearInterval(id);
  }, [focusState.status]);

  useEffect(() => {
    if (focusState.status !== "running") return;
    const rem = resolveFocusRemainingSec(focusState, focusTickMs);
    if (rem > 0) return;

    const { nextState, completedPhase } = completeFocusBlock(
      focusState,
      focusDurations,
      formatLocalDayKey(new Date(focusTickMs))
    );
    setFocusState(nextState);
    if (!suppressFullscreenRef.current && !supernovaActiveRef.current) {
      playNovaCue("ready", soundEnabledRef.current);
    }

    const isViewingFocus =
      expandedRef.current &&
      islandModeRef.current === "workspace" &&
      focusPopoverOpenRef.current;
    if (!isViewingFocus) {
      const doneTitle =
        completedPhase === "focus"
          ? focusState.label.trim() || "Focus block complete"
          : `${getFocusPhaseTitle(completedPhase)} complete`;
      const summary =
        completedPhase === "focus"
          ? `Up next: ${getFocusPhaseTitle(nextState.phase)}`
          : "Ready for your next Focus block";
      setFocusCompletionNotis((prev) => [
        {
          id: `focus_done:${focusTickMs}`,
          kind: "focus_done",
          phase: completedPhase,
          title: doneTitle,
          summary,
          timestampMs: focusTickMs,
        },
        ...prev.slice(0, 5),
      ]);
    }
  }, [focusDurations, focusState, focusTickMs]);

  useEffect(() => {
    if (
      !islandExpandedVisual ||
      islandMode !== "workspace" ||
      !focusPopoverOpen ||
      focusCompletionNotis.length === 0
    ) {
      return;
    }
    setFocusCompletionNotis([]);
  }, [focusCompletionNotis.length, focusPopoverOpen, islandExpandedVisual, islandMode]);

  // Softly chime once when a newly due Calendar reminder enters the feed after initial hydration
  useEffect(() => {
    const nextIds = new Set(calendarNotifications.map((entry) => entry.id));
    if (!calendarHydrated) {
      seenCalNotiIdsRef.current = nextIds;
      return;
    }
    if (!postHydrationSeededRef.current) {
      postHydrationSeededRef.current = true;
      seenCalNotiIdsRef.current = nextIds;
      return;
    }
    let hasNewReminder = false;
    for (const id of nextIds) {
      if (!seenCalNotiIdsRef.current.has(id)) {
        hasNewReminder = true;
        break;
      }
    }
    seenCalNotiIdsRef.current = nextIds;
    if (hasNewReminder && !suppressFullscreenRef.current && !supernovaActiveRef.current) {
      playNovaCue("calendar_reminder", soundEnabledRef.current);
    }
  }, [calendarHydrated, calendarNotifications]);

  // Minute-aligned clock + 15s live notification ticker
  useEffect(() => {
    const syncClock = () => {
      const now = new Date();
      const formatted = formatIdleDateTime(now, use12HourTime);
      setIdleClockText((prev) => (prev === formatted ? prev : formatted));
      setNowTickMs(now.getTime());
    };
    syncClock();
    const now = new Date();
    const msToNextMinute = (60 - now.getSeconds()) * 1000 - now.getMilliseconds() + 40;
    let intervalId: number | null = null;
    const alignTimer = window.setTimeout(() => {
      syncClock();
      intervalId = window.setInterval(syncClock, 15_000);
    }, Math.max(250, msToNextMinute));
    return () => {
      window.clearTimeout(alignTimer);
      if (intervalId !== null) window.clearInterval(intervalId);
    };
  }, [use12HourTime]);

  // Auto-clear unread agent completion notifications when user actively views that session
  useEffect(() => {
    if (
      !islandExpandedVisual ||
      islandMode !== "workspace" ||
      activeModuleTab !== "agents" ||
      !selectedSessionId
    ) {
      return;
    }
    setAgentCompletionNotis((prev) =>
      prev.some((entry) => entry.conversationId === selectedSessionId)
        ? prev.filter((entry) => entry.conversationId !== selectedSessionId)
        : prev
    );
  }, [activeModuleTab, islandExpandedVisual, islandMode, selectedSessionId]);

  // 1-second elapsed timer strictly while an agent is actively running
  useEffect(() => {
    if (!isAnyAgentWorking) {
      workingStartedAtRef.current = null;
      setWorkingElapsedSec(0);
      return;
    }
    if (workingStartedAtRef.current === null) {
      const liveCli = visibleCliSessions.find(
        (s) => s.status === "active" || s.status === "waiting_approval"
      );
      const activeTurn = liveCli?.turns?.[liveCli.turns.length - 1];
      const parsedStart = activeTurn?.isActive && activeTurn.startedAt
        ? Date.parse(activeTurn.startedAt)
        : liveCli?.startedAt
          ? Date.parse(liveCli.startedAt)
          : NaN;
      workingStartedAtRef.current =
        Number.isFinite(parsedStart) && parsedStart <= Date.now() ? parsedStart : Date.now();
    }
    const updateElapsed = () => {
      const base = workingStartedAtRef.current ?? Date.now();
      setWorkingElapsedSec(Math.max(0, Math.floor((Date.now() - base) / 1000)));
    };
    updateElapsed();
    const id = window.setInterval(updateElapsed, 1000);
    return () => window.clearInterval(id);
  }, [isAnyAgentWorking, visibleCliSessions]);

  // Detect clean CLI agent completion for both the ~4.2s "Done" pill and persistent notifications
  useEffect(() => {
    const currentActiveIds = new Set(
      visibleCliSessions
        .filter((s) => s.status === "active" || s.status === "waiting_approval")
        .map((s) => s.conversationId)
    );
    const prevActiveIds = prevActiveCliIdsRef.current;

    if (currentActiveIds.size > 0) {
      setAgentCompletionNotis((prev) =>
        prev.some((entry) => currentActiveIds.has(entry.conversationId))
          ? prev.filter((entry) => !currentActiveIds.has(entry.conversationId))
          : prev
      );
    }

    if (prevActiveIds.size > 0) {
      const finishedSessions = visibleCliSessions.filter(
        (s) =>
          prevActiveIds.has(s.conversationId) &&
          s.status === "completed" &&
          !s.stopRequested &&
          !manuallyClosedIdsRef.current.has(s.conversationId)
      );
      if (finishedSessions.length > 0) {
        const unreadToAdd: AgentCompletionNotification[] = [];
        for (const s of finishedSessions) {
          const isCurrentlyViewed =
            expandedRef.current &&
            islandModeRef.current === "workspace" &&
            activeModuleTabRef.current === "agents" &&
            selectedSessionIdRef.current === s.conversationId;
          if (isCurrentlyViewed) continue;

          const filesCount = s.diffs?.length || s.filesTouchedCount || 0;
          const summary =
            filesCount > 0
              ? `${filesCount} ${filesCount === 1 ? "file" : "files"} updated`
              : "Turn finished";
          const completedAt = s.updatedAt || new Date().toISOString();
          const parsedTs = Date.parse(completedAt);
          unreadToAdd.push({
            id: `agent_done:${s.conversationId}`,
            kind: "agent_done",
            conversationId: s.conversationId,
            workspacePath: s.workspacePath,
            workspaceName:
              s.workspaceName ||
              s.workspacePath.split(/[\\/]/).filter(Boolean).pop() ||
              "Workspace",
            title:
              s.customTitle ||
              s.lastUserInput ||
              s.workspaceName ||
              "Agent finished",
            summary,
            completedAt,
            timestampMs: Number.isFinite(parsedTs) ? parsedTs : Date.now(),
          });
        }
        if (unreadToAdd.length > 0) {
          setAgentCompletionNotis((prev) => {
            const incomingIds = new Set(unreadToAdd.map((item) => item.conversationId));
            const merged = [
              ...unreadToAdd,
              ...prev.filter((item) => !incomingIds.has(item.conversationId)),
            ];
            return merged.slice(0, MAX_AGENT_COMPLETION_NOTIFICATIONS);
          });
        }
      }
    }

    if (totalUrgentCount > 0 || currentActiveIds.size > 0) {
      if (recentCompletion) setRecentCompletion(null);
    } else if (prevActiveIds.size > 0) {
      const finished = visibleCliSessions.find(
        (s) =>
          prevActiveIds.has(s.conversationId) &&
          s.status === "completed" &&
          !s.stopRequested &&
          !manuallyClosedIdsRef.current.has(s.conversationId)
      );
      if (finished) {
        const filesCount = finished.diffs?.length || finished.filesTouchedCount || 0;
        const sub =
          filesCount > 0
            ? `· ${filesCount} ${filesCount === 1 ? "file" : "files"}`
            : finished.workspaceName
              ? `· ${finished.workspaceName}`
              : "";
        setRecentCompletion({
          key: `${finished.conversationId}:${finished.updatedAt}`,
          sub,
        });
      }
    }

    prevActiveCliIdsRef.current = currentActiveIds;
  }, [recentCompletion, totalUrgentCount, visibleCliSessions]);

  useEffect(() => {
    if (!recentCompletion) return;
    const timer = window.setTimeout(() => setRecentCompletion(null), 4200);
    return () => window.clearTimeout(timer);
  }, [recentCompletion]);

  const novaState: NovaState =
    totalUrgentCount > 0
      ? "alert"
      : isAnyAgentWorking
        ? "active"
        : "idle";

  const liveClosedStatus = useMemo((): {
    mode: PillIndicatorMode;
    cls: string;
    text: string;
    sub: string;
  } => {
    if (pendingQuestions.length > 0) {
      const n = pendingQuestions.length;
      return {
        mode: "alert",
        cls: "closed-alert-text",
        text: `${n} ${n === 1 ? "question" : "questions"}`,
        sub: "waiting",
      };
    }
    if (pendingApprovals.length > 0) {
      const n = pendingApprovals.length;
      return {
        mode: "alert",
        cls: "closed-alert-text",
        text: `${n} ${n === 1 ? "approval" : "approvals"}`,
        sub: "waiting",
      };
    }
    if (activeAgentCount > 0) {
      const live = visibleCliSessions.find(
        (s) => s.status === "active" || s.status === "waiting_approval"
      );
      let label = `${activeAgentCount} active`;
      if (live?.phase === "thinking") {
        label = "Thinking…";
      } else if (live?.activeTool) {
        label =
          live.activeTool.length > 26 ? `${live.activeTool.slice(0, 26)}…` : live.activeTool;
      }
      return {
        mode: "working",
        cls: "closed-active-text",
        text: label,
        sub: formatElapsedTimer(workingElapsedSec),
      };
    }
    if (activeAppSession) {
      const rawDetail =
        activeAppSession.activeTool ||
        activeAppSession.workspaceName ||
        "Running…";
      const clipped = rawDetail.length > 22 ? `${rawDetail.slice(0, 22)}…` : rawDetail;
      return {
        mode: "working",
        cls: "closed-active-text",
        text: `App · ${clipped}`,
        sub: formatElapsedTimer(workingElapsedSec),
      };
    }
    if (recentCompletion) {
      return {
        mode: "done",
        cls: "closed-done-text",
        text: "Done",
        sub: recentCompletion.sub,
      };
    }
    if (focusState.status === "running") {
      const remSec = resolveFocusRemainingSec(focusState, focusTickMs);
      const rawTitle = focusState.label.trim() || getFocusPhaseTitle(focusState.phase);
      const clipped = rawTitle.length > 18 ? `${rawTitle.slice(0, 18)}…` : rawTitle;
      return {
        mode: "focus",
        cls: "closed-focus-text",
        text: clipped,
        sub: formatFocusClock(remSec),
      };
    }
    return {
      mode: "idle",
      cls: "closed-idle-text",
      text: idleClockText,
      sub: "",
    };
  }, [
    activeAgentCount,
    activeAppSession,
    focusState,
    focusTickMs,
    idleClockText,
    pendingApprovals.length,
    pendingQuestions.length,
    recentCompletion,
    visibleCliSessions,
    workingElapsedSec,
  ]);

  const [displayedClosedStatus, setDisplayedClosedStatus] = useState(liveClosedStatus);
  const [pillAwaitingExpand, setPillAwaitingExpand] = useState(false);
  const [pillTextAnimSeq, setPillTextAnimSeq] = useState(0);
  const showIdleNotiBadge = liveClosedStatus.mode === "idle" && notificationFeed.totalCount > 0;
  const displayedShowIdleNotiBadge =
    displayedClosedStatus.mode === "idle" && notificationFeed.totalCount > 0;
  const idleNotiCountLabel =
    notificationFeed.totalCount > 99 ? "99+" : String(notificationFeed.totalCount);
  const hasUrgentNotifications = notificationFeed.urgentCount > 0;
  const pendingClosedStatusRef = useRef(liveClosedStatus);
  const isExpandingPillContentRef = useRef(false);
  const pillExpandStartWRef = useRef(MIN_PILL_WIDTH);
  const commitPendingPillContentRef = useRef<(() => void) | null>(null);

  commitPendingPillContentRef.current = () => {
    isExpandingPillContentRef.current = false;
    setDisplayedClosedStatus(pendingClosedStatusRef.current);
    setPillAwaitingExpand(false);
    setPillTextAnimSeq((seq) => seq + 1);
  };

  const syncDomShellFlags = useCallback(() => {
    const shell = shellRef.current;
    if (shell) {
      shell.classList.toggle("is-expanded", expandedRef.current);
      shell.classList.toggle("is-folded", !expandedRef.current);
      shell.classList.toggle("is-prewake", !expandedRef.current && pillHoveredRef.current);
    }
    pillLayerRef.current?.setAttribute("aria-hidden", String(expandedRef.current));
    expandedLayerRef.current?.setAttribute("aria-hidden", String(!expandedRef.current));
  }, []);

  const getMaxExpandedWidth = useCallback(() => {
    const vw = vpSizeRef.current.w;
    const baseWidth = islandModeRef.current === "alert" ? ALERT_WIDTH : EXPANDED_WIDTH;
    if (embeddedPreview) {
      return Math.min(baseWidth, Math.max(320, vw - 32));
    }
    return vw > 420 ? Math.min(baseWidth, vw - 24) : baseWidth;
  }, [embeddedPreview]);

  const computeZoneRect = useCallback((boxW: number) => {
    const vpW = vpSizeRef.current.w || 900;
    return { rx: (vpW - boxW) * 0.5, ry: 8 };
  }, []);

  const getSettledMainIslandRect = useCallback((): HoverRect => {
    const isExp = expandedRef.current;
    const w = isExp ? getMaxExpandedWidth() : pillWidthRef.current;
    const h = isExp ? expandedHeightRef.current : PILL_HEIGHT;
    const { rx, ry } = computeZoneRect(w);
    return { x: rx, y: ry, w, h };
  }, [computeZoneRect, getMaxExpandedWidth]);

  const collectPopoverExtraRects = useCallback((mainRect: HoverRect): HoverRect[] => {
    if (!expandedRef.current) return [];
    const rawRects: HoverRect[] = [];
    document
      .querySelectorAll<HTMLElement>("[data-nova-island-hover-region='true']")
      .forEach((region) => {
        const rect = region.getBoundingClientRect();
        if (rect.width > 0 && rect.height > 0) {
          rawRects.push({ x: rect.left, y: rect.top, w: rect.width, h: rect.height });
        }
      });
    return buildPopoverExtraRects(mainRect, rawRects, 2);
  }, []);

  const pushHitRectIfNeeded = useCallback(
    (rx: number, ry: number, hitW: number, hitH: number, force = false) => {
      if (embeddedPreview) return;
      const now = performance.now();
      if (!force && now - lastRectPushMsRef.current < 48) return;
      const mainRect: HoverRect = { x: rx, y: ry, w: hitW, h: hitH };
      const extraRects = collectPopoverExtraRects(mainRect);
      const extraKey = extraRects
        .map((r) => `${Math.round(r.x)},${Math.round(r.y)},${Math.round(r.w)},${Math.round(r.h)}`)
        .join("|");
      const prev = pushedRectRef.current;
      const isExpNow = expandedRef.current;
      if (
        force ||
        extraKey !== pushedExtraKeyRef.current ||
        Math.abs(prev.x - mainRect.x) > 0.5 ||
        Math.abs(prev.y - mainRect.y) > 0.5 ||
        Math.abs(prev.w - mainRect.w) > 0.5 ||
        Math.abs(prev.h - mainRect.h) > 0.5
      ) {
        pushedRectRef.current = mainRect;
        pushedExtraKeyRef.current = extraKey;
        lastRectPushMsRef.current = now;
        novaApi.setIslandRect(mainRect.x, mainRect.y, mainRect.w, mainRect.h, extraRects, isExpNow);
      }
    },
    [collectPopoverExtraRects, embeddedPreview]
  );

  useEffect(() => {
    const syncPopoverHitRegion = () => {
      const main = getSettledMainIslandRect();
      pushHitRectIfNeeded(main.x, main.y, main.w, main.h, true);
    };
    window.addEventListener(ISLAND_HOVER_REGION_EVENT, syncPopoverHitRegion);
    return () => window.removeEventListener(ISLAND_HOVER_REGION_EVENT, syncPopoverHitRegion);
  }, [getSettledMainIslandRect, pushHitRectIfNeeded]);

  const applyProximityBorder = useCallback(() => {
    const shell = shellRef.current;
    if (!shell || supernovaActiveRef.current) return;
    if (expandedRef.current || embeddedPreview) {
      if (shell.style.borderColor) shell.style.borderColor = "";
      return;
    }
    const prox = clamp(proximityRef.current, 0, 1);
    if (prox <= 0.004) {
      if (shell.style.borderColor) shell.style.borderColor = "";
      return;
    }
    // Smoothstep ramp: zero-slope onset at the outer edge, luminous finish approaching touch.
    const eased = prox * prox * (3 - 2 * prox);
    const rCh = Math.round(255 - eased * 32);
    const gCh = Math.round(255 - eased * 42);
    const alpha = 0.13 + eased * 0.23;
    shell.style.borderColor = `rgba(${rCh}, ${gCh}, 255, ${alpha.toFixed(3)})`;
  }, [embeddedPreview]);

  const applyFrameStyles = useCallback(
    (stillMoving = false) => {
      const shell = shellRef.current;
      const pillLayer = pillLayerRef.current;
      const expandedLayer = expandedLayerRef.current;
      if (!shell || !pillLayer || !expandedLayer) return;

      if (shell.scrollTop !== 0) shell.scrollTop = 0;
      if (shell.scrollLeft !== 0) shell.scrollLeft = 0;
      if (expandedLayer.scrollTop !== 0) expandedLayer.scrollTop = 0;
      if (expandedLayer.scrollLeft !== 0) expandedLayer.scrollLeft = 0;

      const targetExpW = getMaxExpandedWidth();
      if (lastAppliedExpWRef.current !== targetExpW) {
        lastAppliedExpWRef.current = targetExpW;
        expandedLayer.style.width = `${targetExpW}px`;
      }

      if (supernovaActiveRef.current) return;

      const w = widthTrackRef.current.value;
      const h = heightTrackRef.current.value;
      const r = radiusTrackRef.current.value;

      const basePillW = pillWidthRef.current;
      const targetExpH = expandedHeightRef.current;
      const spanW = Math.max(1, targetExpW - basePillW);
      const spanH = Math.max(1, targetExpH - PILL_HEIGHT);
      const isOpening = expandedRef.current;
      const isFoldedWidthMorph =
        !isOpening && !isClosingFromExpandedRef.current && h <= PILL_HEIGHT + 0.5;
      const isExpandedResize = isOpening && isSettledExpandedRef.current;
      const pw = isExpandedResize
        ? 1
        : isFoldedWidthMorph
          ? 0
          : clamp((w - basePillW) / spanW, 0, 1);
      const ph = isExpandedResize
        ? 1
        : isFoldedWidthMorph
          ? 0
          : clamp((h - PILL_HEIGHT) / spanH, 0, 1);
      if (isOpening && !isSettledExpandedRef.current && pw > 0.96 && ph > 0.96) {
        isSettledExpandedRef.current = true;
      }
      const p = isOpening ? pw : Math.min(pw, ph);
      const smoothW = pw * pw * (3 - 2 * pw);
      const smoothH = ph * ph * (3 - 2 * ph);
      const { rx: shellX, ry: shellY } = computeZoneRect(w);
      const wakeScale = 1;
      const shellPosMoving = stillMoving && (!isExpandedResize || widthTrackRef.current.animating);

      const renderedW = stillMoving ? w : Math.round(w);
      const renderedH = stillMoving ? h : Math.round(h);
      const renderedR = stillMoving ? r : Math.round(r);
      shell.style.width = `${stillMoving ? w.toFixed(2) : renderedW}px`;
      shell.style.height = `${stillMoving ? h.toFixed(2) : renderedH}px`;
      shell.style.borderRadius = `${stillMoving ? r.toFixed(2) : renderedR}px`;
      // Seamless darker obsidian shell background (#08080b folded <-> #0b0b0f expanded)
      const bgR = Math.round(lerp(8, 11, ph));
      const bgG = Math.round(lerp(8, 11, ph));
      const bgB = Math.round(lerp(11, 15, ph));
      shell.style.backgroundColor = `rgb(${bgR}, ${bgG}, ${bgB})`;
      if (shell.style.opacity) shell.style.opacity = "";
      if (shell.style.pointerEvents) shell.style.pointerEvents = "";
      applyProximityBorder();
      if (!embeddedPreview) {
        if (shellPosMoving || wakeScale > 1.0005) {
          shell.style.left = "0px";
          shell.style.top = "0px";
          shell.style.transform =
            wakeScale > 1.0005
              ? `translate3d(${shellX.toFixed(2)}px, ${shellY.toFixed(2)}px, 0) scale3d(${wakeScale.toFixed(4)}, ${wakeScale.toFixed(4)}, 1)`
              : `translate3d(${shellX.toFixed(2)}px, ${shellY.toFixed(2)}px, 0)`;
        } else {
          // Snap settled Island to integer CSS pixels with transform cleared so WebView2
          // de-promotes the GPU bitmap and paints razor-sharp native text & 1px hairlines.
          shell.style.left = `${Math.round(shellX)}px`;
          shell.style.top = `${Math.round(shellY)}px`;
          shell.style.transform = "";
        }
      }

      if (
        closedStatusRef.current &&
        (closedStatusRef.current.style.opacity ||
          closedStatusRef.current.style.transform ||
          closedStatusRef.current.style.visibility)
      ) {
        closedStatusRef.current.style.opacity = "";
        closedStatusRef.current.style.transform = "";
        closedStatusRef.current.style.visibility = "";
      }

      if (!embeddedPreview && shadowRef.current) {
        const sx = (w + 36) / SHADOW_BASE_W;
        const sy = (h + 36) / SHADOW_BASE_H;
        const shX = (shellPosMoving ? shellX : Math.round(shellX)) - 18;
        const shY = (shellPosMoving ? shellY : Math.round(shellY)) - 8;
        const shAlpha = 0.56 + 0.44 * p;
        shadowRef.current.style.opacity = shAlpha.toFixed(3);
        shadowRef.current.style.transform = `translate3d(${shX.toFixed(2)}px, ${shY.toFixed(
          2
        )}px, 0) scale3d(${sx.toFixed(4)}, ${sy.toFixed(4)}, 1)`;
      }

      // Single Persistent Living Nova Mascot:
      // 24px box with transform-origin 50% 50% glides seamlessly from folded pill orb center
      // (18, 16) -> (nx=6, ny=4, scale=22/24) to expanded/alert topbar center (26, 20) -> (nx=14, ny=8, scale=1).
      // During already-expanded height resizes (tab switch, chat growth), Nova stays pixel-locked at (14, 8).
      const nx = lerp(6, 14, smoothW);
      const ny = lerp(4, 8, smoothH);
      const nScale = lerp(22 / 24, 1, smoothW);
      const novaMoving = stillMoving && !isExpandedResize;
      if (persistentNovaRef.current) {
        persistentNovaRef.current.style.visibility = "visible";
        persistentNovaRef.current.style.opacity = "1";
        persistentNovaRef.current.style.pointerEvents = "auto";
        if (novaMoving) {
          persistentNovaRef.current.style.left = "0px";
          persistentNovaRef.current.style.top = "0px";
          persistentNovaRef.current.style.transform = `translate3d(${nx.toFixed(2)}px, ${ny.toFixed(
            2
          )}px, 0) scale(${nScale.toFixed(4)})`;
        } else {
          persistentNovaRef.current.style.left = `${Math.round(nx)}px`;
          persistentNovaRef.current.style.top = `${Math.round(ny)}px`;
          persistentNovaRef.current.style.transform =
            Math.abs(nScale - 1) < 0.001 ? "" : `scale(${nScale.toFixed(4)})`;
        }
      }

      // Layer A: Folded pill text & waveform (stays centered at its exact final screen coordinates
      // so text & waveform never stretch, rattle, or drift horizontally during expand/collapse)
      const pillFadeWindow = isOpening ? 0.18 : 0.14;
      const rawPillAlpha = isFoldedWidthMorph ? 1 : clamp(1 - pw / pillFadeWindow, 0, 1);
      const pillAlpha = rawPillAlpha * rawPillAlpha * (3 - 2 * rawPillAlpha);
      if (pillAlpha <= 0.002) {
        pillLayer.style.opacity = "0";
        pillLayer.style.visibility = "visible";
        pillLayer.style.pointerEvents = "none";
      } else {
        const activePillBoxW = isFoldedWidthMorph ? w : basePillW;
        const innerPillW = Math.max(0, activePillBoxW - 2);
        pillInnerWidthRef.current = innerPillW;
        const pillX = isFoldedWidthMorph ? 0 : (w - 2 - innerPillW) * 0.5;
        pillLayer.style.width = `${stillMoving ? innerPillW.toFixed(2) : Math.round(innerPillW)}px`;
        pillLayer.style.visibility = "visible";
        pillLayer.style.opacity = pillAlpha.toFixed(4);
        pillLayer.style.pointerEvents = !isOpening && pw < 0.2 ? "auto" : "none";
        pillLayer.style.transform =
          !stillMoving && Math.abs(pillX) < 0.05 ? "" : `translate3d(${pillX.toFixed(2)}px, 0, 0)`;
      }

      // Layer B: Expanded workspace / Alert mode (screen-stationary coordinates inside morphing shell)
      const expX = (w - targetExpW) * 0.5;
      const expandedHidden = !isOpening && pw <= 0.002 && ph <= 0.002;

      if (expandedHidden) {
        expandedLayer.style.visibility = "visible";
        expandedLayer.style.opacity = "0";
        expandedLayer.style.pointerEvents = "none";
        expandedLayer.style.transform = stillMoving ? `translate3d(${expX.toFixed(2)}px, 0, 0)` : "";
        if (topbarTabsRef.current) {
          topbarTabsRef.current.style.clipPath = "";
          topbarTabsRef.current.style.maskImage = "";
          topbarTabsRef.current.style.webkitMaskImage = "";
        }
      } else {
        expandedLayer.style.visibility = "visible";
        expandedLayer.style.opacity = "1";
        expandedLayer.style.pointerEvents = isOpening && pw > 0.5 && ph > 0.45 ? "auto" : "none";
        expandedLayer.style.transform =
          !stillMoving && Math.abs(expX) < 0.05 ? "" : `translate3d(${expX.toFixed(2)}px, 0, 0)`;

        if (isExpandedResize) {
          if (topbarRef.current) {
            topbarRef.current.style.opacity = "1";
            topbarRef.current.style.transform = "";
          }
          if (topbarTabsRef.current) {
            topbarTabsRef.current.style.clipPath = "";
            topbarTabsRef.current.style.maskImage = "";
            topbarTabsRef.current.style.webkitMaskImage = "";
            topbarTabsRef.current.style.opacity = "1";
            topbarTabsRef.current.style.transform = "";
          }
          if (topbarControlsRef.current) {
            topbarControlsRef.current.style.opacity = "1";
            topbarControlsRef.current.style.transform = "";
          }
          if (islandBodyRef.current) {
            islandBodyRef.current.style.opacity = "1";
            islandBodyRef.current.style.transform = "";
          }
        } else if (isOpening) {
          // Nova Feathered Unzip: tabs stay stationary at final coords and emerge through a soft
          // gradient fade mask behind Nova's wake (never a hard vertical clip-path cut!)
          const topBgAlpha = revealCurve(clamp((pw - 0.10) / 0.35, 0, 1));
          const tabsAlpha = revealCurve(clamp((pw - 0.24) / 0.44, 0, 1));
          const rightAlpha = revealCurve(clamp((pw - 0.58) / 0.38, 0, 1));
          const bodyAlpha =
            revealCurve(clamp((ph - 0.22) / 0.62, 0, 1)) *
            revealCurve(clamp((pw - 0.42) / 0.44, 0, 1));

          const novaRightLocal = nx + 12 + 12 * nScale;
          const tabsOffsetInExp = islandModeRef.current === "alert" ? 47 : 52;
          const wakeEdge = novaRightLocal + 4 - (expX + tabsOffsetInExp);
          const featherPx = 44 * (1 - revealCurve(clamp((pw - 0.80) / 0.20, 0, 1)));
          const fadeEnd = wakeEdge + featherPx;

          if (topbarRef.current) {
            topbarRef.current.style.opacity = topBgAlpha.toFixed(4);
            topbarRef.current.style.transform = stillMoving ? "translate3d(0, 0, 0)" : "";
          }
          if (topbarTabsRef.current) {
            topbarTabsRef.current.style.clipPath = "";
            if (stillMoving && fadeEnd > 0.5) {
              const fadeStart = wakeEdge;
              const fadeMid = fadeStart + featherPx * 0.52;
              const grad = `linear-gradient(to right, transparent ${fadeStart.toFixed(1)}px, rgba(0, 0, 0, 0.42) ${fadeMid.toFixed(1)}px, #000 ${fadeEnd.toFixed(1)}px)`;
              topbarTabsRef.current.style.maskImage = grad;
              topbarTabsRef.current.style.webkitMaskImage = grad;
            } else {
              topbarTabsRef.current.style.maskImage = "";
              topbarTabsRef.current.style.webkitMaskImage = "";
            }
            topbarTabsRef.current.style.opacity = tabsAlpha.toFixed(4);
            topbarTabsRef.current.style.transform = stillMoving ? "translate3d(0, 0, 0)" : "";
          }
          if (topbarControlsRef.current) {
            topbarControlsRef.current.style.opacity = rightAlpha.toFixed(4);
            topbarControlsRef.current.style.transform = stillMoving ? "translate3d(0, 0, 0)" : "";
          }
          if (islandBodyRef.current) {
            islandBodyRef.current.style.opacity = bodyAlpha.toFixed(4);
            islandBodyRef.current.style.transform = stillMoving
              ? `translate3d(0, ${((1 - bodyAlpha) * 4).toFixed(2)}px, 0)`
              : "";
          }
        } else {
          // Collapse A (Clean Fade + Height-First Mirror Tuck):
          // Workspace & tabs fade cleanly out BEFORE shell edges can clip letters, while Nova glides smoothly home
          const s = (v: number) => v * v * (3 - 2 * v);
          const tabsAlpha = s(clamp((pw - 0.64) / 0.34, 0, 1));
          const rightAlpha = s(clamp((pw - 0.68) / 0.30, 0, 1));
          const bodyAlpha = s(clamp((ph - 0.54) / 0.42, 0, 1));
          const topAlpha = Math.max(tabsAlpha, s(clamp((ph - 0.35) / 0.45, 0, 1)));
          const liftY = (1 - tabsAlpha) * -3;

          if (topbarRef.current) {
            topbarRef.current.style.opacity = topAlpha.toFixed(4);
            topbarRef.current.style.transform = stillMoving ? "translate3d(0, 0, 0)" : "";
          }
          if (topbarTabsRef.current) {
            topbarTabsRef.current.style.clipPath = "";
            topbarTabsRef.current.style.maskImage = "";
            topbarTabsRef.current.style.webkitMaskImage = "";
            topbarTabsRef.current.style.opacity = tabsAlpha.toFixed(4);
            topbarTabsRef.current.style.transform = stillMoving
              ? `translate3d(0, ${liftY.toFixed(2)}px, 0)`
              : "";
          }
          if (topbarControlsRef.current) {
            topbarControlsRef.current.style.opacity = rightAlpha.toFixed(4);
            topbarControlsRef.current.style.transform = stillMoving
              ? `translate3d(0, ${liftY.toFixed(2)}px, 0)`
              : "";
          }
          if (islandBodyRef.current) {
            islandBodyRef.current.style.opacity = bodyAlpha.toFixed(4);
            islandBodyRef.current.style.transform = stillMoving
              ? `translate3d(0, ${((1 - bodyAlpha) * -4).toFixed(2)}px, 0)`
              : "";
          }
        }
      }

      if (!embeddedPreview && !stillMoving) {
        const settleW = Math.round(isOpening ? targetExpW : basePillW);
        const settleH = Math.round(isOpening ? targetExpH : PILL_HEIGHT);
        const { rx: sRx, ry: sRy } = computeZoneRect(settleW);
        pushHitRectIfNeeded(Math.round(sRx), Math.round(sRy), settleW, settleH, true);
      }
    },
    [applyProximityBorder, computeZoneRect, embeddedPreview, getMaxExpandedWidth, pushHitRectIfNeeded]
  );

  const ensurePhysicsLoop = useCallback(() => {
    if (rafIdRef.current) return;
    lastFrameMsRef.current = performance.now();
    isMorphingRef.current = true;
    shellRef.current?.classList.add("is-morphing");

    const stepFrame = (now: number) => {
      const dt = Math.min(0.05, Math.max(0.001, (now - lastFrameMsRef.current) / 1000));
      lastFrameMsRef.current = now;

      widthTrackRef.current.step(dt, now);
      heightTrackRef.current.step(dt, now);
      radiusTrackRef.current.step(dt, now);

      if (isExpandingPillContentRef.current) {
        const targetW = pillWidthRef.current;
        const span = Math.max(1, targetW - pillExpandStartWRef.current);
        const threshold = targetW - Math.max(3, span * 0.12);
        if (
          expandedRef.current ||
          !widthTrackRef.current.animating ||
          widthTrackRef.current.value >= threshold
        ) {
          commitPendingPillContentRef.current?.();
        }
      }

      const stillMoving =
        widthTrackRef.current.animating ||
        heightTrackRef.current.animating ||
        radiusTrackRef.current.animating;

      applyFrameStyles(stillMoving);

      if (stillMoving) {
        rafIdRef.current = window.requestAnimationFrame(stepFrame);
      } else {
        rafIdRef.current = 0;
        isMorphingRef.current = false;
        isClosingFromExpandedRef.current = false;
        if (expandedRef.current) {
          isSettledExpandedRef.current = true;
        }
        shellRef.current?.classList.remove("is-morphing");
        persistentNovaActiveRef.current = true;
        persistentNovaWakeRef.current?.();
      }
    };

    rafIdRef.current = window.requestAnimationFrame(stepFrame);
  }, [applyFrameStyles]);

  const retargetGeometry = useCallback(
    (opts?: { immediate?: boolean }) => {
      const reduced = opts?.immediate || prefersReducedMotion();
      const isExp = expandedRef.current;

      const targetW = isExp ? getMaxExpandedWidth() : pillWidthRef.current;
      const targetH = isExp ? expandedHeightRef.current : PILL_HEIGHT;
      const targetR = isExp ? EXPANDED_RADIUS : PILL_RADIUS;

      if (reduced) {
        isClosingFromExpandedRef.current = false;
        isSettledExpandedRef.current = isExp;
        widthTrackRef.current.jump(targetW);
        heightTrackRef.current.jump(targetH);
        radiusTrackRef.current.jump(targetR);
        applyFrameStyles(false);
        return;
      }

      // Expand: width leads (0.24s) then height follows (0.30s)
      // Already-expanded tab/content resize: crisp critically-damped 0.24s height glide (synced with 250ms tab reveal)
      // Collapse A (Mirror Tuck): height tucks up first (0.23s), width cinches smoothly (0.32s)
      const isExpResize = isExp && isSettledExpandedRef.current;
      const wResponse = isExp ? 0.24 : ISLAND_CLOSE_RESPONSE;
      const hResponse = isExpResize ? 0.24 : isExp ? ISLAND_OPEN_RESPONSE : 0.23;
      const rResponse = isExp ? 0.27 : 0.28;
      const damping = isExp ? ISLAND_OPEN_DAMPING : ISLAND_CLOSE_DAMPING;

      widthTrackRef.current.springTo(targetW, wResponse, damping);
      heightTrackRef.current.springTo(targetH, hResponse, damping);
      radiusTrackRef.current.springTo(targetR, rResponse, damping);

      ensurePhysicsLoop();
    },
    [applyFrameStyles, ensurePhysicsLoop, getMaxExpandedWidth]
  );

  const openIsland = useCallback(
    (opts?: { silent?: boolean }) => {
      if (foldTimerRef.current) {
        window.clearTimeout(foldTimerRef.current);
        foldTimerRef.current = null;
      }
      if (dockCommitTimerRef.current) {
        window.clearTimeout(dockCommitTimerRef.current);
        dockCommitTimerRef.current = null;
      }

      const alreadyOpen = expandedRef.current;
      if (supernovaActiveRef.current) {
        supernovaActiveRef.current = false;
        introNovaPoseRef.current = null;
        setSupernovaIntro((prev) => (prev.active ? { ...prev, active: false } : prev));
      }
      if (isExpandingPillContentRef.current) {
        commitPendingPillContentRef.current?.();
      }
      expandedRef.current = true;
      if (!alreadyOpen) {
        isSettledExpandedRef.current = false;
      }
      setIslandExpandedVisual(true);
      isClosingFromExpandedRef.current = false;
      pillHoveredRef.current = false;
      proximityRef.current = 1;
      persistentNovaActiveRef.current = true;
      persistentNovaWakeRef.current?.();
      syncDomShellFlags();

      if (!embeddedPreview) {
        const targetExpW = getMaxExpandedWidth();
        const targetExpH = expandedHeightRef.current;
        const { rx, ry } = computeZoneRect(targetExpW);
        pushHitRectIfNeeded(rx, ry, targetExpW, targetExpH, true);
        if (!alreadyOpen) {
          void novaApi.setIslandExpanded(true);
        }
      }

      if (!alreadyOpen && !opts?.silent) {
        playNovaCue("island_open", soundEnabledRef.current);
      }

      retargetGeometry();
    },
    [
      computeZoneRect,
      embeddedPreview,
      getMaxExpandedWidth,
      pushHitRectIfNeeded,
      retargetGeometry,
      syncDomShellFlags,
    ]
  );

  const closeIsland = useCallback(
    (opts?: { force?: boolean; silent?: boolean }) => {
      if (foldTimerRef.current) {
        window.clearTimeout(foldTimerRef.current);
        foldTimerRef.current = null;
      }
      if (!opts?.force && (pendingCountRef.current > 0 || islandPinnedRef.current)) {
        return;
      }
      if (opts?.force && islandPinnedRef.current) {
        islandPinnedRef.current = false;
        setIslandPinned(false);
      }

      const wasOpen = expandedRef.current;
      openedByUrgentRef.current = false;
      openedForAlertOnlyRef.current = false;
      suppressCollapseUntilMainReturnRef.current = false;
      islandDragDepthRef.current = 0;
      setIslandDragOver(false);
      setProjectMenuOpen(false);
      setProjectActionMenu(null);
      setDeleteProjectTarget(null);
      setNotiPopoverOpen(false);
      setFocusPopoverOpen(false);
      setAgentsView("workspace");
      expandedRef.current = false;
      isSettledExpandedRef.current = false;
      setIslandExpandedVisual(false);
      if (wasOpen) {
        isClosingFromExpandedRef.current = true;
      }
      pillHoveredRef.current = false;
      proximityRef.current = 0;
      persistentNovaActiveRef.current = true;
      persistentNovaWakeRef.current?.();
      syncDomShellFlags();

      if (!embeddedPreview) {
        const pillW = pillWidthRef.current;
        const { rx, ry } = computeZoneRect(pillW);
        pushHitRectIfNeeded(rx, ry, pillW, PILL_HEIGHT, true);
        if (wasOpen) {
          void novaApi.setIslandExpanded(false);
        }
      }

      if (wasOpen && !opts?.silent) {
        playNovaCue("island_close", soundEnabledRef.current);
      }

      retargetGeometry();
    },
    [computeZoneRect, embeddedPreview, pushHitRectIfNeeded, retargetGeometry, syncDomShellFlags]
  );

  useEffect(() => {
    if (embeddedPreview) return;
    const clearDragOverlay = () => {
      islandDragDepthRef.current = 0;
      setIslandDragOver(false);
    };
    window.addEventListener("drop", clearDragOverlay, false);
    window.addEventListener("dragend", clearDragOverlay, true);
    window.addEventListener("blur", clearDragOverlay);
    return () => {
      window.removeEventListener("drop", clearDragOverlay, false);
      window.removeEventListener("dragend", clearDragOverlay, true);
      window.removeEventListener("blur", clearDragOverlay);
    };
  }, [embeddedPreview]);

  useEffect(() => {
    if (embeddedPreview) return;
    const onFoldRequest = () => {
      if (expandedRef.current) {
        closeIsland({ force: true });
      }
    };
    window.addEventListener(NOVA_ISLAND_FOLD_EVENT, onFoldRequest);
    return () => window.removeEventListener(NOVA_ISLAND_FOLD_EVENT, onFoldRequest);
  }, [closeIsland, embeddedPreview]);

  const enterHover = useCallback(() => {
    if (supernovaActiveRef.current) return;
    pointerInsideRef.current = true;
    openedByUrgentRef.current = false;

    if (nativeDialogOpenRef.current) return;

    if (foldTimerRef.current) {
      window.clearTimeout(foldTimerRef.current);
      foldTimerRef.current = null;
    }

    if (expandedRef.current) return;
    if (suppressFullscreenRef.current && pendingCountRef.current === 0) {
      return;
    }
    if (pendingCountRef.current > 0) {
      islandModeRef.current = "alert";
      setIslandMode("alert");
      openedForAlertOnlyRef.current = true;
    } else {
      islandModeRef.current = "workspace";
      setIslandMode("workspace");
      openedForAlertOnlyRef.current = false;
    }
    openIsland();
  }, [openIsland]);

  useEffect(() => {
    const onModalClose = (event: Event) => {
      if (!expandedRef.current) return;
      const detail = (event as CustomEvent<IslandPopoverSelectDetail>).detail;
      const mainRect = getSettledMainIslandRect();
      const remainingExtraRects = detail?.fromRegionUnmount
        ? collectPopoverExtraRects(mainRect)
        : [];
      const res = resolveModalCloseCollapseLock({
        isIslandExpanded: expandedRef.current,
        clickX: detail?.clientX ?? -1,
        clickY: detail?.clientY ?? -1,
        fallbackPointer: lastPointerPosRef.current,
        mainRect,
        remainingExtraRects,
        fromRegionUnmount: Boolean(detail?.fromRegionUnmount),
        pointerWasInside:
          pointerInsideRef.current || suppressCollapseUntilMainReturnRef.current,
      });
      if (res.pointer) {
        lastPointerPosRef.current = res.pointer;
      }
      suppressCollapseUntilMainReturnRef.current = res.shouldSuppress;
      if (res.shouldSuppress) {
        if (foldTimerRef.current) {
          window.clearTimeout(foldTimerRef.current);
          foldTimerRef.current = null;
        }
      } else if (res.onMain || res.inRemainingModal) {
        pointerInsideRef.current = true;
      }
    };
    const onWindowPointerDownCapture = (e: PointerEvent) => {
      if (!expandedRef.current) return;
      if (Number.isFinite(e.clientX) && Number.isFinite(e.clientY)) {
        lastPointerPosRef.current = { x: e.clientX, y: e.clientY };
      }
      const target = e.target as Element | null;
      if (target?.closest("[data-nova-island-hover-region='true']")) {
        pointerInsideRef.current = true;
      }
    };
    window.addEventListener(ISLAND_POPOVER_SELECT_EVENT, onModalClose);
    window.addEventListener("pointerdown", onWindowPointerDownCapture, true);
    return () => {
      window.removeEventListener(ISLAND_POPOVER_SELECT_EVENT, onModalClose);
      window.removeEventListener("pointerdown", onWindowPointerDownCapture, true);
    };
  }, [collectPopoverExtraRects, getSettledMainIslandRect]);

  const leaveHover = useCallback(() => {
    if (!pointerInsideRef.current && !expandedRef.current) return;
    if (nativeDialogOpenRef.current) {
      pointerInsideRef.current = false;
      return;
    }
    if (suppressCollapseUntilMainReturnRef.current) {
      if (foldTimerRef.current) {
        window.clearTimeout(foldTimerRef.current);
        foldTimerRef.current = null;
      }
      return;
    }
    pointerInsideRef.current = false;

    if (!expandedRef.current) {
      if (pillHoveredRef.current || proximityRef.current !== 0) {
        pillHoveredRef.current = false;
        proximityRef.current = 0;
        applyProximityBorder();
        syncDomShellFlags();
      }
      return;
    }

    if (pendingCountRef.current > 0 || islandPinnedRef.current) return;
    if (foldTimerRef.current) window.clearTimeout(foldTimerRef.current);
    const sendTransitionHoldMs = Math.max(0, keepOpenAfterSendUntilRef.current - Date.now());
    foldTimerRef.current = window.setTimeout(() => {
      foldTimerRef.current = null;
      if (pointerInsideRef.current) return;
      closeIsland();
    }, Math.max(collapseDelayMsRef.current, sendTransitionHoldMs));
  }, [applyProximityBorder, closeIsland, syncDomShellFlags]);

  useEffect(
    () =>
      listenForNativeDialogState((open) => {
        nativeDialogOpenRef.current = open;
        if (open) {
          if (foldTimerRef.current) window.clearTimeout(foldTimerRef.current);
          foldTimerRef.current = null;
          return;
        }
        if (foldTimerRef.current) {
          window.clearTimeout(foldTimerRef.current);
          foldTimerRef.current = null;
        }
        if (expandedRef.current && !pointerInsideRef.current) {
          suppressCollapseUntilMainReturnRef.current = true;
        }
      }),
    []
  );

  useEffect(() => {
    if (embeddedPreview) return;
    warmNovaAudio(settings.soundEnabled);
  }, [embeddedPreview, settings.soundEnabled]);

  const enterSupernovaSingularity = useCallback(() => {
    supernovaActiveRef.current = true;
    pushHitRectIfNeeded(0, 0, 0, 0, true);
    if (shellRef.current) {
      shellRef.current.style.left = "0px";
      shellRef.current.style.top = "0px";
      shellRef.current.style.width = `${PILL_HEIGHT}px`;
      shellRef.current.style.height = `${PILL_HEIGHT}px`;
      shellRef.current.style.borderRadius = `${PILL_RADIUS}px`;
      shellRef.current.style.backgroundColor = "rgba(8, 8, 11, 0)";
      shellRef.current.style.borderColor = "rgba(255, 255, 255, 0)";
      shellRef.current.style.overflow = "visible";
      shellRef.current.style.pointerEvents = "none";
    }
    if (shadowRef.current) shadowRef.current.style.opacity = "0";
    if (persistentNovaRef.current) {
      persistentNovaRef.current.style.left = "0px";
      persistentNovaRef.current.style.top = "0px";
      persistentNovaRef.current.style.opacity = "0";
      persistentNovaRef.current.style.visibility = "hidden";
      persistentNovaRef.current.style.pointerEvents = "none";
    }
    if (pillLayerRef.current) {
      pillLayerRef.current.style.width = `${Math.max(0, pillWidthRef.current - 2).toFixed(2)}px`;
      pillLayerRef.current.style.opacity = "0";
      pillLayerRef.current.style.visibility = "hidden";
    }
    if (closedStatusRef.current) {
      closedStatusRef.current.style.opacity = "0";
      closedStatusRef.current.style.visibility = "hidden";
    }
    if (expandedLayerRef.current) {
      expandedLayerRef.current.style.visibility = "visible";
      expandedLayerRef.current.style.opacity = "0";
      expandedLayerRef.current.style.pointerEvents = "none";
    }
  }, [pushHitRectIfNeeded]);

  const prevSupernovaActiveStateRef = useRef(false);
  useLayoutEffect(() => {
    const wasActive = prevSupernovaActiveStateRef.current;
    prevSupernovaActiveStateRef.current = supernovaIntro.active;
    if (!wasActive || supernovaIntro.active) return;

    supernovaActiveRef.current = false;
    introNovaPoseRef.current = null;
    if (shellRef.current) {
      shellRef.current.style.backgroundColor = "";
      shellRef.current.style.borderColor = "";
      shellRef.current.style.overflow = "";
    }
    if (closedStatusRef.current) {
      closedStatusRef.current.style.opacity = "";
      closedStatusRef.current.style.transform = "";
      closedStatusRef.current.style.visibility = "";
    }
    if (persistentNovaRef.current) {
      persistentNovaRef.current.style.opacity = "1";
      persistentNovaRef.current.style.visibility = "visible";
      persistentNovaRef.current.style.pointerEvents = "auto";
    }
    if (!expandedRef.current) {
      widthTrackRef.current.jump(pillWidthRef.current);
      heightTrackRef.current.jump(PILL_HEIGHT);
      radiusTrackRef.current.jump(PILL_RADIUS);
    }
    persistentNovaActiveRef.current = true;
    persistentNovaWakeRef.current?.();
    syncDomShellFlags();
    applyFrameStyles(false);
  }, [applyFrameStyles, supernovaIntro.active, syncDomShellFlags]);

  useLayoutEffect(() => {
    const sizerEl = pillSizerRef.current ?? pillMeasureRef.current;
    const expEl = expandedMeasureRef.current;
    vpSizeRef.current = {
      w: window.innerWidth || 900,
      h: window.innerHeight || 690,
    };

    const measureTargetPillWidth = () => {
      if (!sizerEl) return pillWidthRef.current;
      return clamp(
        Math.ceil(sizerEl.offsetWidth) + PILL_BREATHING_EXTRA_PX,
        MIN_PILL_WIDTH,
        MAX_PILL_WIDTH
      );
    };

    const syncPillWidth = () => {
      if (!sizerEl) return;
      const measured = measureTargetPillWidth();
      if (Math.abs(measured - pillWidthRef.current) >= 1) {
        const firstMeasure =
          pillWidthRef.current === MIN_PILL_WIDTH && !widthTrackRef.current.animating;
        pillWidthRef.current = measured;
        if (!expandedRef.current && !supernovaActiveRef.current) {
          retargetGeometry({ immediate: firstMeasure });
        }
      }
    };

    const syncExpandedHeight = () => {
      if (!expEl) return;
      const rawH = Math.ceil(expEl.offsetHeight);
      const clampedH = clamp(rawH, 120, MAX_EXPANDED_HEIGHT);
      if (Math.abs(clampedH - expandedHeightRef.current) >= 1) {
        expandedHeightRef.current = clampedH;
        if (expandedRef.current) {
          if (!embeddedPreview) {
            const targetExpW = getMaxExpandedWidth();
            const { rx, ry } = computeZoneRect(targetExpW);
            pushHitRectIfNeeded(rx, ry, targetExpW, clampedH, true);
          }
          retargetGeometry();
        }
      }
    };

    if (expandedLayerRef.current) {
      const initExpW = getMaxExpandedWidth();
      lastAppliedExpWRef.current = initExpW;
      expandedLayerRef.current.style.width = `${initExpW}px`;
    }
    syncDomShellFlags();
    syncPillWidth();
    syncExpandedHeight();
    applyFrameStyles(false);

    if (!startupIntroPlayedRef.current && !embeddedPreview) {
      startupIntroPlayedRef.current = true;
      if (isTauriRuntime()) {
        const shell = shellRef.current;
        const expLayer = expandedLayerRef.current;
        const warmW = getMaxExpandedWidth();
        const warmH = expandedHeightRef.current;
        if (shell && expLayer) {
          shell.style.width = `${warmW}px`;
          shell.style.height = `${warmH}px`;
          shell.style.borderRadius = `${EXPANDED_RADIUS}px`;
          expLayer.style.width = `${warmW}px`;
          expLayer.style.visibility = "visible";
          expLayer.style.opacity = "0.02";
          if (topbarRef.current) topbarRef.current.style.opacity = "1";
          if (islandBodyRef.current) islandBodyRef.current.style.opacity = "1";
        }
        if (!prefersReducedMotion()) {
          supernovaActiveRef.current = true;
        }

        window.requestAnimationFrame(() => {
          if (!prefersReducedMotion()) {
            enterSupernovaSingularity();
            setSupernovaIntro((prev) => ({ active: true, key: prev.key + 1 }));
          } else {
            supernovaActiveRef.current = false;
            applyFrameStyles(false);
          }

          window.requestAnimationFrame(() => {
            void novaApi.revealIslandWindow();
          });
        });
      }
    }

    const ro = new ResizeObserver(() => {
      syncPillWidth();
      syncExpandedHeight();
    });
    if (sizerEl) ro.observe(sizerEl);
    if (expEl) ro.observe(expEl);

    const onWinResize = () => {
      vpSizeRef.current = {
        w: window.innerWidth || 900,
        h: window.innerHeight || 690,
      };
      if (expandedRef.current) retargetGeometry();
      else applyFrameStyles(false);
    };
    window.addEventListener("resize", onWinResize);

    return () => {
      ro.disconnect();
      window.removeEventListener("resize", onWinResize);
    };
  }, [
    applyFrameStyles,
    computeZoneRect,
    embeddedPreview,
    enterSupernovaSingularity,
    getMaxExpandedWidth,
    pushHitRectIfNeeded,
    retargetGeometry,
    syncDomShellFlags,
  ]);

  useLayoutEffect(() => {
    if (dockCommitTimerRef.current) {
      window.clearTimeout(dockCommitTimerRef.current);
      dockCommitTimerRef.current = null;
    }

    pendingClosedStatusRef.current = liveClosedStatus;
    const sizerEl = pillSizerRef.current;
    const nextW = sizerEl
      ? clamp(
          Math.ceil(sizerEl.offsetWidth) + PILL_BREATHING_EXTRA_PX,
          MIN_PILL_WIDTH,
          MAX_PILL_WIDTH
        )
      : pillWidthRef.current;
    const curW = widthTrackRef.current.value;
    const modeChanged = liveClosedStatus.mode !== displayedClosedStatus.mode;
    const headlineChanged =
      modeChanged ||
      liveClosedStatus.text !== displayedClosedStatus.text ||
      liveClosedStatus.cls !== displayedClosedStatus.cls;
    const subOnlyChanged =
      !headlineChanged && liveClosedStatus.sub !== displayedClosedStatus.sub;

    // Silent minute clock ticks (idle -> idle) or 1-second elapsed timer ticks never trigger blur-glide
    const isSilentTick =
      subOnlyChanged ||
      (liveClosedStatus.mode === "idle" &&
        displayedClosedStatus.mode === "idle" &&
        headlineChanged);

    // When transitioning from an active indicator into Idle, let the 4 motes finish merging (~145ms)
    // before cinching the pill width and blur-gliding into the Idle Date & Time readout.
    const shouldDelayDockIntoIdle =
      liveClosedStatus.mode === "idle" &&
      displayedClosedStatus.mode !== "idle" &&
      !expandedRef.current &&
      !supernovaActiveRef.current &&
      !prefersReducedMotion() &&
      heightTrackRef.current.value <= PILL_HEIGHT + 0.5;

    if (shouldDelayDockIntoIdle) {
      isExpandingPillContentRef.current = false;
      setPillAwaitingExpand(false);
      dockCommitTimerRef.current = window.setTimeout(() => {
        dockCommitTimerRef.current = null;
        setDisplayedClosedStatus(pendingClosedStatusRef.current);
        setPillTextAnimSeq((seq) => seq + 1);
        const measuredW = pillSizerRef.current
          ? clamp(
              Math.ceil(pillSizerRef.current.offsetWidth) + PILL_BREATHING_EXTRA_PX,
              MIN_PILL_WIDTH,
              MAX_PILL_WIDTH
            )
          : nextW;
        if (Math.abs(measuredW - pillWidthRef.current) >= 1) {
          pillWidthRef.current = measuredW;
          if (!expandedRef.current && !supernovaActiveRef.current) {
            retargetGeometry();
          }
        }
      }, 145);
      return;
    }

    const shouldExpandIslandFirst =
      headlineChanged &&
      !isSilentTick &&
      !expandedRef.current &&
      !supernovaActiveRef.current &&
      !prefersReducedMotion() &&
      heightTrackRef.current.value <= PILL_HEIGHT + 0.5 &&
      nextW > curW + 4;

    if (shouldExpandIslandFirst) {
      pillExpandStartWRef.current = curW;
      pillWidthRef.current = nextW;
      isExpandingPillContentRef.current = true;
      setPillAwaitingExpand(true);
      if (!embeddedPreview) {
        const { rx, ry } = computeZoneRect(nextW);
        pushHitRectIfNeeded(rx, ry, nextW, PILL_HEIGHT, true);
      }
      widthTrackRef.current.springTo(nextW, 0.2, ISLAND_OPEN_DAMPING);
      ensurePhysicsLoop();
      return;
    }

    if (!isExpandingPillContentRef.current) {
      if (headlineChanged || subOnlyChanged) {
        setDisplayedClosedStatus(liveClosedStatus);
        setPillAwaitingExpand(false);
        if (!supernovaActiveRef.current && !isSilentTick) {
          setPillTextAnimSeq((seq) => seq + 1);
        }
      }
      if (Math.abs(nextW - pillWidthRef.current) >= 1) {
        pillWidthRef.current = nextW;
        if (!expandedRef.current && !supernovaActiveRef.current) {
          retargetGeometry();
        }
      }
    } else if (nextW <= curW + 4) {
      pillWidthRef.current = nextW;
      commitPendingPillContentRef.current?.();
      if (!expandedRef.current && !supernovaActiveRef.current) {
        retargetGeometry();
      }
    }
  }, [
    computeZoneRect,
    displayedClosedStatus.cls,
    displayedClosedStatus.mode,
    displayedClosedStatus.sub,
    displayedClosedStatus.text,
    embeddedPreview,
    ensurePhysicsLoop,
    liveClosedStatus,
    pushHitRectIfNeeded,
    retargetGeometry,
  ]);

  useEffect(() => {
    return () => {
      if (rafIdRef.current) window.cancelAnimationFrame(rafIdRef.current);
      if (foldTimerRef.current) window.clearTimeout(foldTimerRef.current);
      if (dockCommitTimerRef.current) window.clearTimeout(dockCommitTimerRef.current);
    };
  }, []);

  useLayoutEffect(() => {
    const shell = shellRef.current;
    const expLayer = expandedLayerRef.current;
    const expEl = expandedMeasureRef.current;
    if (shell) {
      if (shell.scrollTop !== 0) shell.scrollTop = 0;
      if (shell.scrollLeft !== 0) shell.scrollLeft = 0;
    }
    const targetExpW = getMaxExpandedWidth();
    if (expLayer) {
      if (expLayer.scrollTop !== 0) expLayer.scrollTop = 0;
      if (expLayer.scrollLeft !== 0) expLayer.scrollLeft = 0;
      lastAppliedExpWRef.current = targetExpW;
      expLayer.style.width = `${targetExpW}px`;
    }
    if (expEl) {
      const rawH = Math.ceil(expEl.offsetHeight);
      expandedHeightRef.current = clamp(rawH, 120, MAX_EXPANDED_HEIGHT);
    }
    if (expandedRef.current) {
      if (topbarRef.current) {
        topbarRef.current.style.opacity = "1";
        topbarRef.current.style.transform = "";
      }
      if (islandBodyRef.current) {
        islandBodyRef.current.style.opacity = "1";
        islandBodyRef.current.style.transform = "";
      }
      if (!embeddedPreview) {
        const { rx, ry } = computeZoneRect(targetExpW);
        pushHitRectIfNeeded(rx, ry, targetExpW, expandedHeightRef.current, true);
      }
      retargetGeometry();
    }
  }, [
    activeModuleTab,
    computeZoneRect,
    embeddedPreview,
    getMaxExpandedWidth,
    islandMode,
    pushHitRectIfNeeded,
    retargetGeometry,
  ]);

  const switchAgentsView = useCallback(
    (nextView: "workspace" | "history") => {
      if (nextView === agentsView) return;
      setAgentsView(nextView);
    },
    [agentsView]
  );

  const switchModuleTab = useCallback(
    (nextTab: IslandModuleTabId) => {
      if (nextTab === activeModuleTab) return;
      setAgentsView("workspace");
      setActiveModuleTab(nextTab);
    },
    [activeModuleTab]
  );

  // Glide active tab underline smoothly via layout-space offsetLeft/offsetWidth (zero rAF reflows)
  useLayoutEffect(() => {
    const ink = tabInkRef.current;
    const btn = tabButtonRefs.current[activeModuleTab];
    if (!ink || !btn) return;
    const left = btn.offsetLeft;
    const width = btn.offsetWidth;
    if (width <= 0) return;
    const transform = `translate3d(${left}px, 0, 0)`;
    ink.style.transform = transform;
    ink.style.width = `${width}px`;
    ink.style.opacity = "1";
    if (!ink.classList.contains("is-ready")) {
      window.requestAnimationFrame(() => {
        tabInkRef.current?.classList.add("is-ready");
      });
    }
  }, [activeModuleTab, activeAgentCount, chatStreamingRun, islandMode]);

  useEffect(() => {
    const prevUrgent = prevUrgentCountRef.current;
    prevUrgentCountRef.current = totalUrgentCount;

    if (totalUrgentCount > 0) {
      if (totalUrgentCount > prevUrgent) {
        if (!expandedRef.current) {
          openedByUrgentRef.current = true;
          openedForAlertOnlyRef.current = true;
        }
        islandModeRef.current = "alert";
        setIslandMode("alert");
        if (!suppressFullscreenRef.current) {
          openIsland({ silent: true });
          if (pendingQuestions.length > 0 && !embeddedPreview) {
            void novaApi.focusIslandWindow();
          }
        }
      }
      return;
    }

    if (prevUrgent > 0 && totalUrgentCount === 0) {
      const shouldAutoFold = openedForAlertOnlyRef.current || openedByUrgentRef.current;
      openedByUrgentRef.current = false;
      openedForAlertOnlyRef.current = false;
      if (islandModeRef.current !== "workspace") {
        islandModeRef.current = "workspace";
        setIslandMode("workspace");
      }
      if (shouldAutoFold && expandedRef.current && !nativeDialogOpenRef.current) {
        closeIsland({ force: true, silent: true });
      }
    }
  }, [closeIsland, embeddedPreview, openIsland, pendingQuestions.length, totalUrgentCount]);

  const islandPointerHandlerRef = useRef<
    (payload: {
      inside: boolean;
      on_main?: boolean;
      fullscreen?: boolean;
      x: number;
      y: number;
      proximity?: number;
    }) => void
  >(() => {});

  islandPointerHandlerRef.current = ({
    inside,
    on_main,
    fullscreen,
    x,
    y,
    proximity = 0,
  }) => {
    lastPointerPosRef.current = { x, y };
    if (typeof fullscreen === "boolean") {
      liveFullscreenRef.current = fullscreen;
      suppressFullscreenRef.current = Boolean(
        suppressFullscreenSettingRef.current && fullscreen
      );
    }

    const mainRect = getSettledMainIslandRect();
    const onMain =
      typeof on_main === "boolean"
        ? on_main
        : x >= mainRect.x &&
          x <= mainRect.x + mainRect.w &&
          y >= mainRect.y &&
          y <= mainRect.y + mainRect.h;

    const step = stepIslandPointerHoverState({
      inside,
      onMain,
      suppressCollapseUntilMainReturn: suppressCollapseUntilMainReturnRef.current,
      pointerInside: pointerInsideRef.current,
      allowOutsideCollapse:
        expandedRef.current && openedByUrgentRef.current && pendingCountRef.current === 0,
    });
    suppressCollapseUntilMainReturnRef.current = step.nextSuppressCollapse;

    if (step.action === "enter") {
      if (supernovaActiveRef.current && !expandedRef.current) {
        if (pendingCountRef.current > 0) {
          islandModeRef.current = "alert";
          setIslandMode("alert");
          openedForAlertOnlyRef.current = true;
        }
        openIsland();
        return;
      }
      enterHover();
      return;
    }
    if (step.action === "hold") {
      if (foldTimerRef.current) {
        window.clearTimeout(foldTimerRef.current);
        foldTimerRef.current = null;
      }
      return;
    }
    if (step.action === "leave") {
      leaveHover();
    }

    if (
      !expandedRef.current &&
      !isMorphingRef.current &&
      !supernovaActiveRef.current &&
      !(suppressFullscreenRef.current && pendingCountRef.current === 0)
    ) {
      const nextProx = clamp(proximity, 0, 1);
      const nextNear = nextProx > 0.12;
      if (
        Math.abs(nextProx - proximityRef.current) > 0.004 ||
        (nextProx === 0 && proximityRef.current !== 0)
      ) {
        proximityRef.current = nextProx;
        applyProximityBorder();
      }
      if (nextNear !== pillHoveredRef.current) {
        if (nextNear) warmNovaAudio(soundEnabledRef.current);
        pillHoveredRef.current = nextNear;
        syncDomShellFlags();
      }
    }
  };

  useEffect(() => {
    if (embeddedPreview) return;
    let disposed = false;
    let unlisten: (() => void) | undefined;
    void novaApi
      .onIslandPointer((payload) => islandPointerHandlerRef.current(payload))
      .then((fn) => {
        if (disposed) {
          fn();
        } else {
          unlisten = fn;
        }
      });

    return () => {
      disposed = true;
      unlisten?.();
    };
  }, [embeddedPreview]);

  const useNativePointerPoll = !embeddedPreview && isTauriRuntime();

  useEffect(() => {
    if (embeddedPreview || useNativePointerPoll) return;
    const onPointerMove = (e: PointerEvent) => {
      lastPointerPosRef.current = { x: e.clientX, y: e.clientY };
      if (!expandedRef.current) return;
      const shellRect = shellRef.current?.getBoundingClientRect();
      const mainRect: HoverRect = shellRect
        ? { x: shellRect.left, y: shellRect.top, w: shellRect.width, h: shellRect.height }
        : getSettledMainIslandRect();
      const extraRects = collectPopoverExtraRects(mainRect);
      const hit = hitTestIslandRegions(e.clientX, e.clientY, mainRect, extraRects, true);
      const step = stepIslandPointerHoverState({
        inside: hit.inside,
        onMain: hit.onMain,
        suppressCollapseUntilMainReturn: suppressCollapseUntilMainReturnRef.current,
        pointerInside: pointerInsideRef.current,
      });
      suppressCollapseUntilMainReturnRef.current = step.nextSuppressCollapse;
      if (step.action === "enter") {
        enterHover();
      } else if (step.action === "hold") {
        if (foldTimerRef.current) {
          window.clearTimeout(foldTimerRef.current);
          foldTimerRef.current = null;
        }
      } else if (step.action === "leave") {
        leaveHover();
      }
    };
    window.addEventListener("pointermove", onPointerMove, { passive: true });
    return () => window.removeEventListener("pointermove", onPointerMove);
  }, [
    collectPopoverExtraRects,
    embeddedPreview,
    enterHover,
    getSettledMainIslandRect,
    leaveHover,
    useNativePointerPoll,
  ]);

  const handleShellPointerEnter = (e: React.MouseEvent) => {
    if (embeddedPreview) return;
    lastPointerPosRef.current = { x: e.clientX, y: e.clientY };
    if (useNativePointerPoll) {
      if (!expandedRef.current) {
        enterHover();
      }
      return;
    }
    suppressCollapseUntilMainReturnRef.current = false;
    enterHover();
  };

  const handleShellPointerLeave = (e: React.MouseEvent) => {
    if (useNativePointerPoll || embeddedPreview) return;
    lastPointerPosRef.current = { x: e.clientX, y: e.clientY };
    const shellRect = shellRef.current?.getBoundingClientRect();
    const mainRect: HoverRect = shellRect
      ? { x: shellRect.left, y: shellRect.top, w: shellRect.width, h: shellRect.height }
      : getSettledMainIslandRect();
    const extraRects = collectPopoverExtraRects(mainRect);
    const relatedInPopover =
      e.relatedTarget instanceof Element &&
      Boolean(e.relatedTarget.closest("[data-nova-island-hover-region='true']"));
    const hit = hitTestIslandRegions(
      e.clientX,
      e.clientY,
      mainRect,
      extraRects,
      expandedRef.current
    );
    const step = stepIslandPointerHoverState({
      inside: hit.inside || relatedInPopover,
      onMain: hit.onMain,
      suppressCollapseUntilMainReturn: suppressCollapseUntilMainReturnRef.current,
      pointerInside: pointerInsideRef.current,
    });
    suppressCollapseUntilMainReturnRef.current = step.nextSuppressCollapse;
    if (step.action === "leave") {
      leaveHover();
    }
  };

  const allProjectPaths = [
    ...(snapshot.recentWorkspaces ?? []).map((workspace) => workspace.path),
    ...cliSessions.map((session) => getSessionProjectPath(session)),
    ...addedWorkspacePaths,
  ].reduce<string[]>((unique, path) => {
    if (
      path &&
      !isInternalChatSandboxPath(path) &&
      !unique.some((existing) => existing.toLowerCase() === path.toLowerCase())
    ) {
      unique.push(path);
    }
    return unique;
  }, []);
  const projectPaths = allProjectPaths.filter(
    (path) => !hiddenProjectPaths.some((hidden) => hidden.toLowerCase() === path.toLowerCase())
  );
  const activeWorkspacePath =
    (selectedWorkspacePath &&
    projectPaths.some((path) => path.toLowerCase() === selectedWorkspacePath.toLowerCase())
      ? selectedWorkspacePath
      : projectPaths[0]) ?? "";
  const activeWorkspaceName =
    snapshot.recentWorkspaces?.find(
      (workspace) => workspace.path.toLowerCase() === activeWorkspacePath.toLowerCase()
    )?.name ||
    activeWorkspacePath.split(/[\\/]/).filter(Boolean).pop() ||
    "Agent";
  const resolvedDropTarget: "agents" | "chat" | "shelf" =
    activeModuleTab === "shelf"
      ? "shelf"
      : activeModuleTab === "agents" && Boolean(activeWorkspacePath)
        ? "agents"
        : "chat";
  const workspaceSessions = visibleCliSessions.filter(
    (session) =>
      getSessionProjectPath(session).toLowerCase() === activeWorkspacePath.toLowerCase()
  );
  const selectedSession = isNewChatDraft
    ? null
    : selectedSessionId
      ? workspaceSessions.find((session) => session.conversationId === selectedSessionId) || null
      : workspaceSessions[0] || null;

  useEffect(() => {
    if (activeWorkspacePath && !isNewChatDraft && selectedSessionId && !selectedSession) {
      setSelectedSessionId(null);
      setIsNewChatDraft(true);
    }
  }, [activeWorkspacePath, isNewChatDraft, selectedSessionId, selectedSession?.conversationId]);

  // Refresh live usage when the user opens the Island on the Agents tab and cache is >= 5m stale or reset passed
  useEffect(() => {
    if (
      embeddedPreview ||
      !islandExpandedVisual ||
      islandMode !== "workspace" ||
      activeModuleTab !== "agents"
    ) {
      return;
    }
    const provider = selectedSession?.runtimeProvider ?? resolveDefaultAgentProvider(snapshot);
    if (!supportsLiveCliUsage(provider)) return;
    if (!getAgentDescriptor(snapshot, provider)?.available) return;
    void refreshAgentUsageIfStale(provider, 5 * 60_000, { background: true }).catch(() => {});
  }, [
    embeddedPreview,
    islandExpandedVisual,
    islandMode,
    activeModuleTab,
    selectedSession?.runtimeProvider,
    snapshot,
  ]);

  useLayoutEffect(() => {
    if (!projectMenuOpen) {
      setProjectMenuPosition(null);
      setProjectActionMenu(null);
      return;
    }
    const rect = projectSwitcherRef.current?.getBoundingClientRect();
    if (!rect) return;
    const rawHeight = projectMenuRef.current?.scrollHeight ?? 180;
    const desiredHeight = Math.min(280, rawHeight);
    const menuWidth = projectMenuRef.current?.offsetWidth || 260;
    const placement = computePopoverPlacement({
      triggerRect: rect,
      desiredHeight,
      menuWidth,
      viewportW: window.innerWidth,
      viewportH: window.innerHeight,
      gap: 8,
      margin: 8,
    });
    setProjectMenuPosition({
      top: placement.top,
      left: placement.left,
      maxHeight: Math.max(72, Math.min(280, placement.availableHeight)),
    });
  }, [projectMenuOpen, projectPaths.length]);

  useLayoutEffect(() => {
    if (!deleteProjectTarget) {
      setDeleteModalBounds(null);
      return;
    }
    const host = shellRef.current;
    if (!host) return;
    const updateBounds = () => {
      const rect = host.getBoundingClientRect();
      setDeleteModalBounds({
        left: rect.left,
        top: rect.top,
        width: rect.width,
        height: rect.height,
        borderRadius: window.getComputedStyle(host).borderRadius || "24px",
      });
    };
    updateBounds();
    window.addEventListener("resize", updateBounds);
    const observer = new ResizeObserver(updateBounds);
    observer.observe(host);
    return () => {
      window.removeEventListener("resize", updateBounds);
      observer.disconnect();
    };
  }, [deleteProjectTarget]);

  useEffect(() => {
    if (!deleteProjectTarget) return;
    const onKeyDown = (event: KeyboardEvent) => {
      if (event.key === "Escape" && !deletingProject) {
        event.preventDefault();
        event.stopPropagation();
        setDeleteProjectTarget(null);
      }
    };
    window.addEventListener("keydown", onKeyDown, true);
    return () => window.removeEventListener("keydown", onKeyDown, true);
  }, [deleteProjectTarget, deletingProject]);

  useIslandHoverRegion(projectMenuOpen, projectMenuRef, projectMenuPosition);
  useIslandHoverRegion(Boolean(projectActionMenu), projectSubmenuRef, projectActionMenu);

  useEffect(() => {
    if (!projectMenuOpen) return;
    const closeOnOutsidePointer = (event: PointerEvent) => {
      if (
        !projectSwitcherRef.current?.contains(event.target as Node) &&
        !projectMenuRef.current?.contains(event.target as Node) &&
        !projectSubmenuRef.current?.contains(event.target as Node)
      ) {
        setProjectActionMenu(null);
        setProjectMenuOpen(false);
      }
    };
    const closeOnEscape = (event: KeyboardEvent) => {
      if (event.key === "Escape") {
        if (projectActionMenu) {
          setProjectActionMenu(null);
        } else {
          setProjectMenuOpen(false);
        }
      }
    };
    document.addEventListener("pointerdown", closeOnOutsidePointer);
    document.addEventListener("keydown", closeOnEscape);
    return () => {
      document.removeEventListener("pointerdown", closeOnOutsidePointer);
      document.removeEventListener("keydown", closeOnEscape);
    };
  }, [projectActionMenu, projectMenuOpen]);

  useEffect(() => {
    if (pendingQuestions.length > 0) return;
    let timer = 0;
    let cancelled = false;
    const focusComposer = (retries: number) => {
      if (cancelled) return;
      const input = document.querySelector<HTMLTextAreaElement>(
        ".nova-mission-full textarea.cockpit-input"
      );
      if (input) {
        input.focus({ preventScroll: true });
        const cursor = input.value.length;
        input.setSelectionRange(cursor, cursor);
      } else if (retries > 0) {
        timer = window.setTimeout(() => focusComposer(retries - 1), 40);
      }
    };
    timer = window.setTimeout(() => focusComposer(6), 30);
    return () => {
      cancelled = true;
      window.clearTimeout(timer);
    };
  }, [activeWorkspacePath, isNewChatDraft, pendingQuestions.length, selectedSession?.conversationId]);

  const selectWorkspaceForMission = (workspacePath: string) => {
    if (isInternalChatSandboxPath(workspacePath)) {
      setProjectMenuOpen(false);
      return;
    }
    const savedPaths = readRecentProjectPaths();
    const nextSavedPaths = [
      workspacePath,
      ...savedPaths.filter((path) => path.toLowerCase() !== workspacePath.toLowerCase()),
    ];
    writeRecentProjectPaths(nextSavedPaths);
    setAddedWorkspacePaths(nextSavedPaths);
    setHiddenProjectPaths((hidden) => {
      const next = hidden.filter((path) => path.toLowerCase() !== workspacePath.toLowerCase());
      writeStoredStringList("nova_hidden_project_tabs", next);
      return next;
    });
    setSelectedWorkspacePath(workspacePath);
    setProjectMenuOpen(false);
    setSelectedSessionId(null);
    setIsNewChatDraft(true);
  };

  const closeProjectTab = (workspacePath: string) => {
    setProjectMenuOpen(false);
    // Stop any running CLI chats in the closed workspace so they don't keep NOVA active in the background
    for (const s of cliSessions) {
      if (
        getSessionProjectPath(s).toLowerCase() === workspacePath.toLowerCase() &&
        (s.status === "active" || s.status === "waiting_approval")
      ) {
        manuallyClosedIdsRef.current.add(s.conversationId);
        void novaApi.stopSession(s.conversationId);
      }
    }
    const nextHidden = [
      ...hiddenProjectPaths.filter((path) => path.toLowerCase() !== workspacePath.toLowerCase()),
      workspacePath,
    ];
    setHiddenProjectPaths(nextHidden);
    setAddedWorkspacePaths((paths) =>
      paths.filter((path) => path.toLowerCase() !== workspacePath.toLowerCase())
    );
    writeRecentProjectPaths(
      readRecentProjectPaths().filter((path) => path.toLowerCase() !== workspacePath.toLowerCase())
    );
    writeStoredStringList(
      "nova_hidden_project_tabs",
      nextHidden
    );
    if (activeWorkspacePath.toLowerCase() === workspacePath.toLowerCase()) {
      const nextProject = projectPaths.find(
        (path) => path.toLowerCase() !== workspacePath.toLowerCase()
      );
      if (nextProject) selectWorkspaceForMission(nextProject);
      else {
        setSelectedWorkspacePath("");
        setSelectedSessionId(null);
        setIsNewChatDraft(false);
      }
    }
  };

  const confirmDeleteProject = async () => {
    if (!deleteProjectTarget || deletingProject) return;
    const target = deleteProjectTarget;
    setDeletingProject(true);
    try {
      markProjectDeletedFromMemory(target.path);
      closeProjectTab(target.path);
      await novaApi.forgetWorkspaceProject(target.path);
    } finally {
      setDeletingProject(false);
      setDeleteProjectTarget(null);
    }
  };

  const closeChatTab = (conversationId: string) => {
    const targetSession = cliSessions.find(
      (s) => s.conversationId === conversationId || s.cliConversationId === conversationId
    );
    if (
      targetSession &&
      (targetSession.status === "active" || targetSession.status === "waiting_approval")
    ) {
      manuallyClosedIdsRef.current.add(targetSession.conversationId);
      void novaApi.stopSession(targetSession.conversationId);
    }
    const idsToHide = [
      conversationId,
      ...(targetSession?.cliConversationId ? [targetSession.cliConversationId] : []),
    ];
    const nextHidden = [
      ...hiddenChatIds.filter((id) => !idsToHide.includes(id)),
      ...idsToHide,
    ];
    setHiddenChatIds(nextHidden);
    writeStoredStringList("nova_hidden_chat_tabs", nextHidden);
    if (selectedSessionId === conversationId || selectedSession?.conversationId === conversationId) {
      setSelectedSessionId(null);
      setIsNewChatDraft(true);
    }
  };

  const handleResumePastSession = (resumed: AgentSession) => {
    const resumedWorkspace = resumed.workspacePath?.trim();
    if (resumedWorkspace) {
      setHiddenProjectPaths((hidden) => {
        const next = hidden.filter(
          (path) => path.toLowerCase() !== resumedWorkspace.toLowerCase()
        );
        writeStoredStringList("nova_hidden_project_tabs", next);
        return next;
      });
      setAddedWorkspacePaths((paths) =>
        paths.some((path) => path.toLowerCase() === resumedWorkspace.toLowerCase())
          ? paths
          : [...paths, resumedWorkspace]
      );
      setSelectedWorkspacePath(resumedWorkspace);
    }
    const nextHidden = hiddenChatIds.filter(
      (id) => id !== resumed.conversationId && id !== resumed.cliConversationId
    );
    if (nextHidden.length !== hiddenChatIds.length) {
      setHiddenChatIds(nextHidden);
      try {
        localStorage.setItem("nova_hidden_chat_tabs", JSON.stringify(nextHidden));
      } catch {}
    }
    setIsNewChatDraft(false);
    setSelectedSessionId(resumed.conversationId);
    switchAgentsView("workspace");
  };

  const handleForkSession = async (session: AgentSession) => {
    if (forkingSessionId) return;
    setForkingSessionId(session.conversationId);
    try {
      const res = await novaApi.forkCliSession(
        session.cliConversationId || session.conversationId,
        session.workspacePath,
        session.runtimeProvider ?? "agy"
      );
      if (res.ok && res.session) {
        const forked = res.session;
        const nextHidden = hiddenChatIds.filter(
          (id) => id !== forked.conversationId && id !== forked.cliConversationId
        );
        if (nextHidden.length !== hiddenChatIds.length) {
          setHiddenChatIds(nextHidden);
          try {
            localStorage.setItem("nova_hidden_chat_tabs", JSON.stringify(nextHidden));
          } catch {}
        }
        setIsNewChatDraft(false);
        setSelectedSessionId(forked.conversationId);
      }
    } finally {
      setForkingSessionId(null);
    }
  };

  const addProjectFromFolder = async () => {
    setProjectMenuOpen(false);
    try {
      const { open } = await import("@tauri-apps/plugin-dialog");
      const selected = await withNativeDialog(() =>
        open({
          directory: true,
          multiple: false,
          title: "Select project folder",
        })
      );
      if (typeof selected === "string") selectWorkspaceForMission(selected);
    } catch {
      // The project picker remains available on the empty state if the native dialog cannot open.
    }
  };

  const handleMarkCalendarNotiDone = useCallback(
    (entry: CalendarNotificationItem) => {
      commitCalendarItems((prev) =>
        prev.map((it) =>
          it.id === entry.itemId
            ? { ...it, doneDates: { ...(it.doneDates || {}), [entry.doneKey]: true } }
            : it
        )
      );
      setDismissedCalNotiIds((prev) => (prev.includes(entry.id) ? prev : [...prev, entry.id]));
    },
    [commitCalendarItems]
  );

  const handleSnoozeCalendarNoti = useCallback((entry: CalendarNotificationItem) => {
    const wakeAt = Date.now() + 5 * 60_000;
    setSnoozedCalNotiUntil((prev) => ({ ...prev, [entry.id]: wakeAt }));
  }, []);

  const handleDismissCalendarNoti = useCallback((entry: CalendarNotificationItem) => {
    setDismissedCalNotiIds((prev) => (prev.includes(entry.id) ? prev : [...prev, entry.id]));
  }, []);

  const handleOpenCalendarNoti = useCallback(
    (entry: CalendarNotificationItem) => {
      islandModeRef.current = "workspace";
      setIslandMode("workspace");
      setProjectMenuOpen(false);
      switchModuleTab("calendar");
      setCalendarJumpTarget((prev) => ({
        dateKey: entry.dateKey,
        seq: (prev?.seq ?? 0) + 1,
      }));
    },
    [switchModuleTab]
  );

  const handleOpenAgentCompletionNoti = useCallback(
    (entry: AgentCompletionNotification) => {
      islandModeRef.current = "workspace";
      setIslandMode("workspace");
      setProjectMenuOpen(false);
      switchModuleTab("agents");
      const target = cliSessions.find(
        (s) => s.conversationId === entry.conversationId || s.cliConversationId === entry.conversationId
      );
      if (target) {
        handleResumePastSession(target);
      } else if (entry.workspacePath) {
        selectWorkspaceForMission(entry.workspacePath);
        setIsNewChatDraft(false);
        setSelectedSessionId(entry.conversationId);
      }
      setAgentCompletionNotis((prev) => prev.filter((item) => item.id !== entry.id));
    },
    [cliSessions, handleResumePastSession, selectWorkspaceForMission, switchModuleTab]
  );

  const handleOpenFocus = useCallback(() => {
    islandModeRef.current = "workspace";
    setIslandMode("workspace");
    setProjectMenuOpen(false);
    setNotiPopoverOpen(false);
    setFocusPopoverOpen(true);
  }, []);

  const handleClearAllNotifications = useCallback(() => {
    setDismissedCalNotiIds((prev) => {
      const next = new Set(prev);
      for (const item of calendarNotifications) {
        next.add(item.id);
      }
      return Array.from(next);
    });
    setFocusCompletionNotis([]);
    setAgentCompletionNotis([]);
    setDevEventNotis([]);
  }, [calendarNotifications]);

  const handleHandoffToAgents = useCallback(
    (payload: { prompt?: string; workspacePath?: string; files?: File[] }) => {
      if (payload.workspacePath) {
        selectWorkspaceForMission(payload.workspacePath);
      }
      islandModeRef.current = "workspace";
      setIslandMode("workspace");
      setSelectedSessionId(null);
      setIsNewChatDraft(true);
      if (payload.prompt) {
        setAgentHandoffDraft({
          prompt: payload.prompt,
          images: [],
          seq: Date.now(),
        });
      }
      if (payload.files && payload.files.length > 0) {
        enqueuePendingDroppedFiles("agents", payload.files);
        if (activeModuleTabRef.current === "agents") {
          window.dispatchEvent(
            new CustomEvent<File[]>(AGENT_DROP_FILES_EVENT, { detail: payload.files })
          );
        }
      }
      switchModuleTab("agents");
    },
    [selectWorkspaceForMission, switchModuleTab]
  );

  const handleHandoffToChat = useCallback(
    (payload: { prompt?: string; files?: File[] }) => {
      islandModeRef.current = "workspace";
      setIslandMode("workspace");
      if (payload.prompt) {
        setChatHandoffDraft({
          prompt: payload.prompt,
          seq: Date.now(),
        });
      }
      if (payload.files && payload.files.length > 0) {
        enqueuePendingDroppedFiles("chat", payload.files);
        if (activeModuleTabRef.current === "chat") {
          window.dispatchEvent(
            new CustomEvent<File[]>(CHAT_DROP_FILES_EVENT, { detail: payload.files })
          );
        }
      }
      switchModuleTab("chat");
    },
    [switchModuleTab]
  );

  const handleVisionSnip = useCallback(async () => {
    if (snipBusy) return;
    const prevTab = activeModuleTabRef.current;
    const wasPinned = islandPinnedRef.current;
    const wsTarget = activeWorkspacePath;
    setSnipBusy(true);
    try {
      closeIsland({ force: true, silent: true });
      await new Promise((r) => window.setTimeout(r, 220));
      const res = await novaApi.captureVisionSnip();

      if (wasPinned) {
        islandPinnedRef.current = true;
        setIslandPinned(true);
      }
      islandModeRef.current = "workspace";
      setIslandMode("workspace");
      openIsland({ silent: !res.dataUrl });

      if (!res.ok || res.cancelled || !res.dataUrl) {
        return;
      }
      const fileName = res.name || `snip-${Date.now()}.png`;
      void novaApi.shelfAdd({
        section: "file",
        kind: "image",
        title: fileName,
        dataUrl: res.dataUrl,
        mimeType: "image/png",
        source: "snip",
      });

      const resp = await fetch(res.dataUrl);
      const blob = await resp.blob();
      const file = new File([blob], fileName, { type: "image/png" });

      if (prevTab === "agents" && wsTarget) {
        handleHandoffToAgents({ files: [file], workspacePath: wsTarget });
      } else if (prevTab === "chat") {
        handleHandoffToChat({ files: [file] });
      } else {
        switchModuleTab("shelf");
      }
    } catch {
      openIsland({ silent: true });
    } finally {
      setSnipBusy(false);
    }
  }, [
    activeWorkspacePath,
    closeIsland,
    handleHandoffToAgents,
    handleHandoffToChat,
    openIsland,
    snipBusy,
    switchModuleTab,
  ]);

  useEffect(() => {
    if (embeddedPreview) return;
    const onEscape = (event: KeyboardEvent) => {
      if (
        event.key === "Escape" &&
        !event.defaultPrevented &&
        expandedRef.current &&
        !projectMenuOpen &&
        !projectActionMenu &&
        !deleteProjectTarget &&
        !notiPopoverOpen &&
        !focusPopoverOpen
      ) {
        closeIsland({ force: true });
      }
    };
    window.addEventListener("keydown", onEscape);
    return () => window.removeEventListener("keydown", onEscape);
  }, [
    closeIsland,
    deleteProjectTarget,
    embeddedPreview,
    focusPopoverOpen,
    notiPopoverOpen,
    projectActionMenu,
    projectMenuOpen,
  ]);

  return (
    <div
      ref={viewportRef}
      className={`nova-island-viewport zone-top-center ${
        embeddedPreview ? "embedded-viewport" : ""
      }`}
    >
      {!embeddedPreview && (
        <div ref={shadowRef} className="nova-island-shadow" aria-hidden="true" />
      )}
      {!embeddedPreview && supernovaIntro.active && (
        <SupernovaIntroOverlay
          active={supernovaIntro.active}
          runKey={supernovaIntro.key}
          soundEnabled={settings.soundEnabled}
          getPillMetrics={() => {
            const w = pillWidthRef.current;
            const { rx, ry } = computeZoneRect(w);
            return { x: rx, y: ry, w, h: PILL_HEIGHT };
          }}
          onIntroFrame={({ elapsed, centerX, heroY, pillX, pillY, pillW, pillH }) => {
            if (!supernovaActiveRef.current) return;
            const shell = shellRef.current;
            const shadow = shadowRef.current;
            const pillLayer = pillLayerRef.current;
            const pillMeasure = pillMeasureRef.current;
            if (!shell || !pillLayer || !pillMeasure) return;

            const easeOut3 = (v: number) => 1 - Math.pow(1 - clamp(v, 0, 1), 3);
            const easeInOut3 = (v: number) => {
              const x = clamp(v, 0, 1);
              return x < 0.5 ? 4 * x * x * x : 1 - Math.pow(-2 * x + 2, 3) / 2;
            };
            const easeOutBackHero = (v: number, overshoot = 1.55) => {
              const x = clamp(v, 0, 1);
              const c3 = overshoot + 1;
              return 1 + c3 * Math.pow(x - 1, 3) + overshoot * Math.pow(x - 1, 2);
            };

            const dockP = clamp((elapsed - 2.42) / 0.66, 0, 1);
            const unfurlP = clamp((elapsed - 3.08) / 0.6, 0, 1);
            const eDock = easeInOut3(dockP);
            const eUnfurl = easeOut3(unfurlP);

            const curShellW = pillH + (pillW - pillH) * eUnfurl;
            const curShellX = centerX - curShellW * 0.5;
            const shellReveal = clamp((dockP - 0.36) / 0.44, 0, 1);
            const rimGlow =
              dockP > 0.45 ? Math.sin(clamp((elapsed - 2.8) / 0.85, 0, 1) * Math.PI) : 0;

            shell.style.left = "0px";
            shell.style.top = "0px";
            shell.style.width = `${curShellW.toFixed(2)}px`;
            shell.style.height = `${pillH}px`;
            shell.style.borderRadius = `${(pillH * 0.5).toFixed(2)}px`;
            shell.style.transform = `translate3d(${curShellX.toFixed(2)}px, ${pillY.toFixed(2)}px, 0)`;
            shell.style.opacity = "1";
            shell.style.pointerEvents = "none";
            shell.style.overflow = dockP >= 0.94 ? "hidden" : "visible";
            if (dockP >= 0.96) {
              pushHitRectIfNeeded(pillX, pillY, pillW, pillH);
            }

            if (shellReveal <= 0.004) {
              shell.style.backgroundColor = "rgba(8, 8, 11, 0)";
              shell.style.borderColor = "rgba(255, 255, 255, 0)";
            } else {
              const restBorder = `rgba(255, 255, 255, ${(0.13 * shellReveal).toFixed(3)})`;
              shell.style.backgroundColor = `rgba(8, 8, 11, ${shellReveal.toFixed(3)})`;
              shell.style.borderColor =
                rimGlow > 0.01
                  ? `rgba(167, 139, 250, ${((0.2 + rimGlow * 0.68) * shellReveal).toFixed(3)})`
                  : restBorder;
            }

            if (shadow) {
              const sx = (curShellW + 36) / SHADOW_BASE_W;
              const sy = (pillH + 36) / SHADOW_BASE_H;
              shadow.style.opacity = (0.56 * shellReveal).toFixed(3);
              shadow.style.transform = `translate3d(${(curShellX - 18).toFixed(2)}px, ${(pillY - 8).toFixed(2)}px, 0) scale3d(${sx.toFixed(4)}, ${sy.toFixed(4)}, 1)`;
            }

            const innerPillW = Math.max(0, pillW - 2);
            pillInnerWidthRef.current = innerPillW;
            pillLayer.style.width = `${innerPillW.toFixed(2)}px`;
            pillLayer.style.transform = "translate3d(0, 0, 0)";

            const persistentOrb = persistentNovaRef.current;
            if (persistentOrb) {
              persistentOrb.style.left = "0px";
              persistentOrb.style.top = "0px";
            }
            if (elapsed < 0.86) {
              pillLayer.style.opacity = "0";
              pillLayer.style.visibility = "hidden";
              if (persistentOrb) {
                persistentOrb.style.opacity = "0";
                persistentOrb.style.visibility = "hidden";
              }
              introNovaPoseRef.current = {
                active: true,
                yaw: 0,
                pitch: 0.02,
                eyeOpen: 0.08,
                happySmile: 0,
                ringScale: 0.86,
                moonAngle: -1.9,
                moonTrail: 0,
                glowBoost: 0.7,
                blendToLive: 0,
              };
            } else {
              const act2P = clamp((elapsed - 0.86) / 1.56, 0, 1);
              const popScale =
                elapsed < 2.42 ? easeOutBackHero(clamp(act2P / 0.34, 0, 1), 1.55) : 1;
              const bobY =
                elapsed < 2.42 ? Math.sin(act2P * Math.PI * 2) * 3.5 * (1 - eDock) : 0;

              let wakeOpen = act2P < 0.16 ? 0.08 : clamp((act2P - 0.16) / 0.14, 0.08, 1);
              if (elapsed < 2.42) {
                const dIn = Math.abs(act2P - 0.56);
                const dOut = Math.abs(act2P - 0.92);
                const blinkDip = Math.min(dIn, dOut) < 0.038 ? Math.min(dIn, dOut) / 0.038 : 1;
                wakeOpen = Math.min(wakeOpen, 0.12 + 0.88 * blinkDip);
              }
              const yaw =
                elapsed < 2.42 && act2P > 0.28 && act2P < 0.55
                  ? Math.sin(((act2P - 0.28) / 0.27) * Math.PI * 2) * 0.36
                  : 0;
              const smile = elapsed < 2.42 && act2P > 0.56 && act2P < 0.92 ? 1 : 0;
              const moonAngle =
                elapsed < 2.42
                  ? -1.9 + easeOut3(act2P) * 2.48
                  : 0.58 + (elapsed - 2.42) * 0.55;
              const moonTrail =
                elapsed < 2.42 ? Math.sin(clamp(act2P / 0.7, 0, 1) * Math.PI) * 0.85 : 0;

              introNovaPoseRef.current = {
                active: true,
                yaw,
                pitch: smile ? 0.08 : 0.02,
                eyeOpen: wakeOpen,
                happySmile: smile,
                ringScale: 0.86 + 0.14 * easeOut3(clamp(act2P / 0.42, 0, 1)),
                moonAngle,
                moonTrail,
                glowBoost: elapsed < 2.42 ? (1 - act2P) * 0.7 : (1 - eDock) * 0.25,
                blendToLive: easeInOut3(clamp((elapsed - 3.12) / 0.55, 0, 1)),
              };
              persistentNovaActiveRef.current = true;
              persistentNovaWakeRef.current?.();

              const heroSize = 94 * popScale;
              const curSize = heroSize + (22 - heroSize) * eDock;
              const novaScale = Math.max(0.05, curSize / 96);

              // Natural Nova center inside the 1px-bordered 34px pill: (curShellX + 19, pillY + 17)
              const naturalNovaX = curShellX + 19;
              const naturalNovaY = pillY + pillH * 0.5;
              const targetDockX = centerX + (naturalNovaX - centerX) * eUnfurl;
              const targetDockY = naturalNovaY;
              const centerPxX = centerX + (targetDockX - centerX) * eDock;
              const centerPxY = heroY + bobY + (targetDockY - (heroY + bobY)) * eDock;

              // Position 24px persistent wrapper (origin 50% 50%) so its center lands at (centerPxX, centerPxY)
              const orbTx = centerPxX - (curShellX + 1) - 12;
              const orbTy = centerPxY - (pillY + 1) - 12;

              pillLayer.style.visibility = "visible";
              pillLayer.style.opacity = "1";
              pillLayer.style.pointerEvents = "none";

              if (persistentOrb) {
                persistentOrb.style.visibility = "visible";
                persistentOrb.style.opacity = "1";
                persistentOrb.style.pointerEvents = "none";
                persistentOrb.style.transform = `translate3d(${orbTx.toFixed(2)}px, ${orbTy.toFixed(
                  2
                )}px, 0) scale(${novaScale.toFixed(4)})`;
              }
            }

            if (closedStatusRef.current) {
              const labelReveal = clamp((eUnfurl - 0.16) / 0.84, 0, 1);
              closedStatusRef.current.style.visibility = labelReveal <= 0.004 ? "hidden" : "visible";
              closedStatusRef.current.style.opacity = labelReveal.toFixed(3);
              closedStatusRef.current.style.transform = `translate3d(${((1 - labelReveal) * -6).toFixed(2)}px, 0, 0)`;
            }
          }}
          onComplete={() => {
            setSupernovaIntro((prev) => ({ ...prev, active: false }));
          }}
        />
      )}
      <div
        ref={shellRef}
        className={`nova-island-shell ${supernovaIntro.active ? "is-supernova-intro" : ""} theme-obsidian aura-violet state-${novaState} ${
          embeddedPreview
            ? "is-expanded is-embedded"
            : expandedRef.current
              ? "is-expanded"
              : "is-folded"
        }${isMorphingRef.current ? " is-morphing" : ""}${
          !expandedRef.current && pillHoveredRef.current ? " is-prewake" : ""
        }`}
        onMouseEnter={handleShellPointerEnter}
        onMouseLeave={handleShellPointerLeave}
        onDragEnter={(e) => {
          if (!e.dataTransfer?.types?.includes("Files")) return;
          e.preventDefault();
          islandDragDepthRef.current += 1;
          setIslandDragOver(true);
          if (islandModeRef.current !== "workspace") {
            islandModeRef.current = "workspace";
            setIslandMode("workspace");
          }
          if (!expandedRef.current) {
            openIsland();
          }
        }}
        onDragOver={(e) => {
          if (!e.dataTransfer?.types?.includes("Files")) return;
          e.preventDefault();
          e.dataTransfer.dropEffect = "copy";
          setIslandDragOver(true);
        }}
        onDragLeave={(e) => {
          if (!e.dataTransfer?.types?.includes("Files")) return;
          islandDragDepthRef.current = Math.max(0, islandDragDepthRef.current - 1);
          if (islandDragDepthRef.current === 0) {
            setIslandDragOver(false);
          }
        }}
        onDrop={(e) => {
          if (!e.dataTransfer?.types?.includes("Files")) return;
          e.preventDefault();
          islandDragDepthRef.current = 0;
          setIslandDragOver(false);
          const dropped = extractFilesFromDataTransfer(e.dataTransfer);
          if (dropped.length === 0) return;
          keepOpenAfterSendUntilRef.current = Math.max(
            keepOpenAfterSendUntilRef.current,
            Date.now() + 1200
          );
          if (resolvedDropTarget === "shelf") {
            enqueuePendingShelfFiles(dropped);
            window.dispatchEvent(new CustomEvent<File[]>(SHELF_DROP_FILES_EVENT));
          } else if (resolvedDropTarget === "agents") {
            window.dispatchEvent(
              new CustomEvent<File[]>(AGENT_DROP_FILES_EVENT, { detail: dropped })
            );
          } else if (activeModuleTab !== "chat") {
            enqueuePendingDroppedFiles("chat", dropped);
            switchModuleTab("chat");
          } else {
            window.dispatchEvent(
              new CustomEvent<File[]>(CHAT_DROP_FILES_EVENT, { detail: dropped })
            );
          }
        }}
        onMouseDownCapture={(e) => {
          const el = e.target as HTMLElement | null;
          if (el?.closest("input, textarea, select, [contenteditable='true']")) {
            void novaApi.focusIslandWindow();
          }
        }}
      >
        {/* SINGLE PERSISTENT LIVING NOVA MASCOT (glides smoothly across folded pill, expanded topbar, Alert mode, and startup intro) */}
        <div ref={persistentNovaRef} className="nova-persistent-orb">
          <Nova
            state={novaState}
            size={supernovaIntro.active ? 96 : 24}
            renderScale={2}
            soundEnabled={settings.soundEnabled}
            activeRef={persistentNovaActiveRef}
            wakeRef={persistentNovaWakeRef}
            morphingRef={isMorphingRef}
            introPoseRef={introNovaPoseRef}
            fxRef={novaFxRef}
          />
        </div>

        {/* LAYER A: COMPACT FOLDED PILL */}
        <div ref={pillLayerRef} className="nova-pill-layer" aria-hidden={embeddedPreview}>
          <div ref={pillSizerRef} className="nova-pill-measure nova-pill-sizer" aria-hidden="true">
            <div className="nova-pill-orb-slot" />
            <div
              className={`nova-closed-status ${
                liveClosedStatus.mode === "idle" ? "is-idle-pill" : ""
              }${showIdleNotiBadge ? " has-idle-noti" : ""}`}
            >
              <span className={`nova-closed-label ${liveClosedStatus.cls}`}>
                <span>{liveClosedStatus.text}</span>
                {liveClosedStatus.sub && (
                  <span className="nova-closed-sub">{liveClosedStatus.sub}</span>
                )}
              </span>
              {showIdleNotiBadge && (
                <span
                  className={`nova-pill-noti-badge ${hasUrgentNotifications ? "is-urgent" : ""}`}
                >
                  {hasUrgentNotifications ? <BellRing size={10} /> : <Bell size={10} />}
                  <span>{idleNotiCountLabel}</span>
                </span>
              )}
              {liveClosedStatus.mode !== "idle" && (
                <span className="nova-pill-indicator-slot" />
              )}
            </div>
          </div>

          <div ref={pillMeasureRef} className="nova-pill-measure">
            <div className="nova-pill-orb-slot" aria-hidden="true" />
            <div
              ref={closedStatusRef}
              className={`nova-closed-status ${
                displayedClosedStatus.mode === "idle" ? "is-idle-pill" : ""
              }${displayedShowIdleNotiBadge ? " has-idle-noti" : ""}`}
            >
              <span
                key={pillTextAnimSeq}
                className={`nova-closed-label ${displayedClosedStatus.cls}${
                  pillAwaitingExpand
                    ? " is-awaiting-island"
                    : pillTextAnimSeq > 0
                      ? " nova-pill-blur-glide"
                      : ""
                }`}
              >
                <span>{displayedClosedStatus.text}</span>
                {displayedClosedStatus.sub && (
                  <span className="nova-closed-sub">{displayedClosedStatus.sub}</span>
                )}
              </span>
              {displayedShowIdleNotiBadge && (
                <button
                  type="button"
                  className={`nova-pill-noti-badge ${hasUrgentNotifications ? "is-urgent" : ""}`}
                  aria-label={`Open notifications (${notificationFeed.totalCount})`}
                  onClick={(e) => {
                    e.stopPropagation();
                    openedByUrgentRef.current = false;
                    openedForAlertOnlyRef.current = false;
                    islandModeRef.current = "workspace";
                    setIslandMode("workspace");
                    setProjectMenuOpen(false);
                    setNotiPopoverOpen(true);
                    openIsland();
                  }}
                >
                  {hasUrgentNotifications ? <BellRing size={10} /> : <Bell size={10} />}
                  <span>{idleNotiCountLabel}</span>
                </button>
              )}
              <span
                className={`nova-pill-indicator-slot ${
                  displayedClosedStatus.mode === "idle" ? "is-idle" : ""
                }`}
                aria-hidden="true"
              />
            </div>
          </div>

          <NovaPillIndicator
            mode={liveClosedStatus.mode}
            pillInnerWidthRef={pillInnerWidthRef}
            novaFxRef={novaFxRef}
            paused={islandExpandedVisual || supernovaIntro.active}
            focusProgress={computeFocusProgress(focusState, focusTickMs)}
          />
        </div>

        {/* LAYER B: EXPANDED DYNAMIC ISLAND (Dedicated Alert Mode vs Full Workspace) */}
        <div
          ref={expandedLayerRef}
          className={`nova-expanded-layer anchor-top-center ${
            islandMode === "alert" && totalUrgentCount > 0 ? "is-alert-mode" : ""
          }`}
          aria-hidden={!embeddedPreview}
        >
          <div ref={expandedMeasureRef} className="nova-expanded-inner">
            {islandMode === "alert" && totalUrgentCount > 0 ? (
              <AlertNotificationSurface
                pendingQuestions={pendingQuestions}
                pendingApprovals={pendingApprovals}
                cliSessions={cliSessions}
                topbarRef={topbarRef}
                identityMetaRef={topbarTabsRef}
                controlsRef={topbarControlsRef}
                bodyRef={islandBodyRef}
                onOpenFullIsland={() => {
                  openedForAlertOnlyRef.current = false;
                  openedByUrgentRef.current = false;
                  islandModeRef.current = "workspace";
                  setIslandMode("workspace");
                }}
                onMinimize={() => closeIsland({ force: true })}
              />
            ) : (
              <>
            <div ref={topbarRef} className="nova-island-topbar nova-instrument-topbar">
              <div className="nova-topbar-left">
                <div className="nova-brand-cluster" aria-hidden="true" />

                <div
                  ref={topbarTabsRef}
                  className="nova-island-module-tabs"
                  role="tablist"
                  aria-label="NOVA modules"
                >
                  {ISLAND_MODULE_TABS.map((tab) => {
                    const isActive = activeModuleTab === tab.id;
                    return (
                      <button
                        key={tab.id}
                        ref={(el) => {
                          tabButtonRefs.current[tab.id] = el;
                        }}
                        type="button"
                        role="tab"
                        id={`island-module-tab-${tab.id}`}
                        aria-selected={isActive}
                        aria-controls={`island-module-panel-${tab.id}`}
                        className={`nova-island-module-tab ${isActive ? "is-active" : ""}`}
                        onClick={() => switchModuleTab(tab.id)}
                        onDragEnter={(e) => {
                          if (!e.dataTransfer?.types?.includes("Files")) return;
                          if (
                            tab.id === "chat" ||
                            tab.id === "shelf" ||
                            (tab.id === "agents" && activeWorkspacePath)
                          ) {
                            switchModuleTab(tab.id);
                          }
                        }}
                      >
                        <NovaIcon name={tab.id} active={isActive} size={14} />
                        <span>{tab.label}</span>
                        {tab.id === "agents" && activeAgentCount > 0 && (
                          <span className="nova-module-tab-badge">{activeAgentCount}</span>
                        )}
                        {tab.id === "chat" && chatStreamingRun && (
                          <span className="nova-chat-tab-streaming-dot" aria-label="Streaming" />
                        )}
                      </button>
                    );
                  })}
                  <span ref={tabInkRef} className="nova-module-tab-ink" aria-hidden="true" />
                </div>
              </div>

              <div ref={topbarControlsRef} className="nova-header-controls">
                <FocusPopover
                  open={focusPopoverOpen}
                  onOpenChange={(nextOpen) => {
                    if (nextOpen) {
                      setProjectMenuOpen(false);
                      setNotiPopoverOpen(false);
                    }
                    setFocusPopoverOpen(nextOpen);
                  }}
                  state={focusState}
                  durations={focusDurations}
                  nowMs={focusState.status === "running" ? focusTickMs : Date.now()}
                  onStart={() => {
                    const now = Date.now();
                    setFocusTickMs(now);
                    setFocusState((prev) => startFocusTimer(prev, focusDurations, now));
                  }}
                  onPause={() => {
                    const now = Date.now();
                    setFocusTickMs(now);
                    setFocusState((prev) => pauseFocusTimer(prev, now));
                  }}
                  onReset={() => setFocusState((prev) => resetFocusTimer(prev, focusDurations))}
                  onSkip={() => {
                    const { nextState } = completeFocusBlock(
                      focusState,
                      focusDurations,
                      formatLocalDayKey()
                    );
                    setFocusState(nextState);
                  }}
                  onSelectPhase={(phase: FocusPhase) =>
                    setFocusState((prev) => selectFocusPhase(prev, phase, focusDurations))
                  }
                  onChangeLabel={(label) => setFocusState((prev) => ({ ...prev, label }))}
                />

                <NotificationsPopover
                  open={notiPopoverOpen}
                  onOpenChange={(nextOpen) => {
                    if (nextOpen) {
                      setProjectMenuOpen(false);
                      setFocusPopoverOpen(false);
                    }
                    setNotiPopoverOpen(nextOpen);
                  }}
                  feed={notificationFeed}
                  nowMs={nowTickMs}
                  use12Hour={use12HourTime}
                  onOpenAlertMode={() => {
                    islandModeRef.current = "alert";
                    setIslandMode("alert");
                  }}
                  onOpenCalendarEvent={handleOpenCalendarNoti}
                  onMarkCalendarDone={handleMarkCalendarNotiDone}
                  onSnoozeCalendar={handleSnoozeCalendarNoti}
                  onDismissCalendar={handleDismissCalendarNoti}
                  onOpenFocus={handleOpenFocus}
                  onDismissFocusCompletion={(id) =>
                    setFocusCompletionNotis((prev) => prev.filter((item) => item.id !== id))
                  }
                  onOpenAgentSession={handleOpenAgentCompletionNoti}
                  onDismissAgentCompletion={(id) =>
                    setAgentCompletionNotis((prev) => prev.filter((item) => item.id !== id))
                  }
                  onOpenDevEvent={(entry) => {
                    islandModeRef.current = "workspace";
                    setIslandMode("workspace");
                    if (entry.actionPrompt) {
                      handleHandoffToAgents({
                        prompt: entry.actionPrompt,
                        workspacePath: entry.workspacePath,
                      });
                    } else {
                      switchModuleTab("dev");
                    }
                    setDevEventNotis((prev) => prev.filter((item) => item.id !== entry.id));
                  }}
                  onDismissDevEvent={(id) =>
                    setDevEventNotis((prev) => prev.filter((item) => item.id !== id))
                  }
                  onClearAll={handleClearAllNotifications}
                />

                <button
                  type="button"
                  className={`nova-icon-btn nova-snip-btn ${snipBusy ? "is-busy" : ""}`}
                  title="Vision Snip (capture region)"
                  aria-label="Vision Snip"
                  disabled={snipBusy}
                  onClick={(e) => {
                    e.stopPropagation();
                    void handleVisionSnip();
                  }}
                >
                  <Scan size={14} />
                </button>

                {!embeddedPreview && (
                  <button
                    type="button"
                    className="nova-icon-btn"
                    title="NOVA Settings"
                    aria-label="Open NOVA Settings"
                    onClick={(e) => {
                      e.stopPropagation();
                      void novaApi.openHubWindow();
                    }}
                  >
                    <Settings size={14} />
                  </button>
                )}

                <button
                  type="button"
                  className={`nova-icon-btn nova-pin-btn ${islandPinned ? "is-pinned" : ""}`}
                  title={islandPinned ? "Unpin Island (Esc to fold)" : "Pin Island open"}
                  aria-label={islandPinned ? "Unpin Island" : "Pin Island open"}
                  aria-pressed={islandPinned}
                  onClick={(e) => {
                    e.stopPropagation();
                    if (islandPinnedRef.current) {
                      closeIsland({ force: true });
                    } else {
                      islandPinnedRef.current = true;
                      setIslandPinned(true);
                    }
                  }}
                >
                  <Pin size={14} />
                </button>
              </div>
            </div>

            <div ref={islandBodyRef} className="nova-island-body">
              <TabStage stageKey={activeModuleTab} className="nova-tab-panel-stage">
              {activeModuleTab === "agents" && (
                <div
                  className="nova-mission-layout"
                  role="tabpanel"
                  id="island-module-panel-agents"
                  aria-labelledby="island-module-tab-agents"
                >
                  {!activeWorkspacePath ? (
                    <div className="nova-agents-hero-pad">
                      <ProjectSelectHero
                        snapshot={snapshot}
                        compact
                        onSelectWorkspace={selectWorkspaceForMission}
                      />
                    </div>
                  ) : (
                    <div className="nova-mission-full">
                      <div className="nova-agents-context-bar">
                        <div className="nova-topbar-workspace-strip">
                          <div className="nova-project-switcher-wrap" ref={projectSwitcherRef}>
                            <div className="nova-project-switcher">
                              <button
                                type="button"
                                className="nova-project-switcher-select"
                                aria-haspopup="menu"
                                aria-expanded={projectMenuOpen}
                                onClick={() => {
                                  setNotiPopoverOpen(false);
                                  setFocusPopoverOpen(false);
                                  setProjectMenuOpen((open) => !open);
                                }}
                                title={activeWorkspacePath}
                              >
                                <FolderGit2 size={12} />
                                <span>
                                  {resolveWorkspaceLabel(
                                    activeWorkspacePath,
                                    snapshot.recentWorkspaces,
                                    sessions
                                  )}
                                </span>
                                <ChevronDown size={12} />
                              </button>
                            </div>
                            {projectMenuOpen &&
                              createPortal(
                                <div
                                  ref={projectMenuRef}
                                  className="nova-project-menu is-portaled"
                                  data-nova-island-hover-region={
                                    projectMenuPosition ? "true" : undefined
                                  }
                                  style={{
                                    top: `${projectMenuPosition?.top ?? -10000}px`,
                                    left: `${projectMenuPosition?.left ?? 8}px`,
                                    maxHeight: projectMenuPosition
                                      ? `${projectMenuPosition.maxHeight}px`
                                      : undefined,
                                    visibility: projectMenuPosition ? "visible" : "hidden",
                                  }}
                                  role="menu"
                                  aria-label="Choose project"
                                >
                                  <div className="nova-popover-heading">Projects</div>
                                  {projectPaths.map((path) => {
                                    const label = resolveWorkspaceLabel(
                                      path,
                                      snapshot.recentWorkspaces,
                                      sessions
                                    );
                                    const selected =
                                      activeWorkspacePath.toLowerCase() === path.toLowerCase();
                                    const actionsOpen = projectActionMenu?.path === path;
                                    return (
                                      <div
                                        key={path}
                                        className={`nova-project-menu-row ${selected ? "selected" : ""}`}
                                      >
                                        <button
                                          type="button"
                                          role="menuitemradio"
                                          aria-checked={selected}
                                          className="nova-project-menu-select"
                                          title={path}
                                          onClick={(e) => {
                                            notifyIslandPopoverSelect(e);
                                            selectWorkspaceForMission(path);
                                          }}
                                        >
                                          <FolderGit2 size={12} />
                                          <span>{label}</span>
                                          {selected && (
                                            <Check size={12} className="nova-project-menu-check" />
                                          )}
                                        </button>
                                        <button
                                          type="button"
                                          className={`nova-project-menu-close ${actionsOpen ? "is-active" : ""}`}
                                          aria-label={`Project options for ${label}`}
                                          aria-expanded={actionsOpen}
                                          title="Project options"
                                          onClick={(e) => {
                                            e.stopPropagation();
                                            const btnRect = e.currentTarget.getBoundingClientRect();
                                            const menuRect =
                                              projectMenuRef.current?.getBoundingClientRect();
                                            const submenuWidth = 148;
                                            const submenuHeight = 76;
                                            const rightLeft =
                                              (menuRect ? menuRect.right : btnRect.right) + 6;
                                            const leftFallback =
                                              (menuRect ? menuRect.left : btnRect.left) -
                                              submenuWidth -
                                              6;
                                            const left =
                                              rightLeft + submenuWidth <= window.innerWidth - 8
                                                ? rightLeft
                                                : Math.max(8, leftFallback);
                                            const top = Math.max(
                                              8,
                                              Math.min(
                                                btnRect.top - 6,
                                                window.innerHeight - submenuHeight - 8
                                              )
                                            );
                                            setProjectActionMenu((prev) =>
                                              prev?.path === path
                                                ? null
                                                : { path, label, top, left }
                                            );
                                          }}
                                        >
                                          <MoreHorizontal size={12} />
                                        </button>
                                      </div>
                                    );
                                  })}
                                  <div className="nova-project-menu-separator" />
                                  <button
                                    type="button"
                                    className="nova-project-menu-add"
                                    role="menuitem"
                                    onClick={(e) => {
                                      notifyIslandPopoverSelect(e);
                                      void addProjectFromFolder();
                                    }}
                                  >
                                    <Plus size={13} /> Add project folder
                                  </button>
                                </div>,
                                document.body
                              )}
                            {projectMenuOpen &&
                              projectActionMenu &&
                              createPortal(
                                <div
                                  ref={projectSubmenuRef}
                                  className="nova-project-submenu is-portaled"
                                  data-nova-island-hover-region="true"
                                  style={{
                                    top: `${projectActionMenu.top}px`,
                                    left: `${projectActionMenu.left}px`,
                                  }}
                                  role="menu"
                                  aria-label={`${projectActionMenu.label} options`}
                                >
                                  <button
                                    type="button"
                                    role="menuitem"
                                    className="nova-project-submenu-btn"
                                    title="Hide from switcher while keeping history"
                                    onClick={(e) => {
                                      notifyIslandPopoverSelect(e);
                                      const targetPath = projectActionMenu.path;
                                      setProjectActionMenu(null);
                                      closeProjectTab(targetPath);
                                    }}
                                  >
                                    <Archive size={12} />
                                    <span>Archive</span>
                                  </button>
                                  <button
                                    type="button"
                                    role="menuitem"
                                    className="nova-project-submenu-btn is-danger"
                                    title="Remove project and conversations from NOVA's memory (keeps files on disk)"
                                    onClick={(e) => {
                                      notifyIslandPopoverSelect(e);
                                      const target = projectActionMenu;
                                      const key = normalizeProjectPathKey(target.path);
                                      const activeCount = cliSessions.filter(
                                        (s) =>
                                          normalizeProjectPathKey(getSessionProjectPath(s)) === key &&
                                          (s.status === "active" ||
                                            s.status === "waiting_approval")
                                      ).length;
                                      setProjectActionMenu(null);
                                      setProjectMenuOpen(false);
                                      setDeleteProjectTarget({
                                        path: target.path,
                                        label: target.label,
                                        activeCount,
                                      });
                                    }}
                                  >
                                    <Trash2 size={12} />
                                    <span>Delete</span>
                                  </button>
                                </div>,
                                document.body
                              )}
                          </div>
                          <span className="nova-unified-divider" aria-hidden="true" />
                          <div
                            className="nova-chat-tabs nova-unified-chat-tabs"
                            aria-label="Chats in project"
                          >
                            {workspaceSessions.length === 0 ? (
                              <button
                                type="button"
                                className={`nova-chat-tab nova-chat-new-tab ${agentsView === "workspace" ? "selected" : ""}`}
                                aria-pressed={agentsView === "workspace"}
                                onClick={() => {
                                  switchAgentsView("workspace");
                                  setSelectedSessionId(null);
                                  setIsNewChatDraft(true);
                                }}
                              >
                                <Plus size={12} />
                                <span>New chat</span>
                              </button>
                            ) : (
                              <button
                                type="button"
                                className={`nova-chat-add nova-chat-add-icon nova-chat-new-tab ${
                                  agentsView === "workspace" && (isNewChatDraft || !selectedSession)
                                    ? "selected"
                                    : ""
                                }`}
                                aria-label="New chat"
                                title="New chat"
                                aria-pressed={agentsView === "workspace" && (isNewChatDraft || !selectedSession)}
                                onClick={() => {
                                  switchAgentsView("workspace");
                                  setSelectedSessionId(null);
                                  setIsNewChatDraft(true);
                                }}
                              >
                                <Plus size={14} />
                              </button>
                            )}
                            {workspaceSessions.map((session, index) => {
                              const agentDesc = getAgentDescriptor(
                                snapshot,
                                session.runtimeProvider ?? "agy"
                              );
                              const tabTitle =
                                session.customTitle?.trim() ||
                                session.lastUserInput?.trim() ||
                                `Chat ${index + 1}`;
                              const tabSelected =
                                agentsView === "workspace" &&
                                selectedSession?.conversationId === session.conversationId;
                              return (
                                <div
                                  key={session.conversationId}
                                  className={`nova-chat-tab ${tabSelected ? "selected" : ""}`}
                                  title={tabTitle || session.workspacePath}
                                >
                                  <button
                                    type="button"
                                    className="nova-chat-tab-main"
                                    onClick={() => {
                                      switchAgentsView("workspace");
                                      setSelectedSessionId(session.conversationId);
                                      setIsNewChatDraft(false);
                                    }}
                                  >
                                    <span className={`ws-status-dot status-${session.status}`} />
                                    <span
                                      className="nova-chat-agent-icon"
                                      title={agentDesc.displayName}
                                    >
                                      <AgentBrandIcon descriptor={agentDesc} />
                                    </span>
                                    {session.worktree?.status === "active" && (
                                      <span
                                        className="nova-chat-wt-icon"
                                        title={`Isolated worktree: ${session.worktree.branch}`}
                                      >
                                        <GitBranch size={11} />
                                      </span>
                                    )}
                                    <span className="nova-chat-tab-title">
                                      {tabTitle.slice(0, 28)}
                                    </span>
                                  </button>
                                  <button
                                    type="button"
                                    className="nova-tab-close"
                                    aria-label="Close chat tab"
                                    title="Close chat tab"
                                    onClick={() => closeChatTab(session.conversationId)}
                                  >
                                    <X size={10} />
                                  </button>
                                </div>
                              );
                            })}
                          </div>
                        </div>

                        <div className="nova-context-actions">
                          {selectedSession &&
                            !selectedSession.conversationId.startsWith("pending-") && (
                              <button
                                type="button"
                                className="nova-icon-btn nova-context-ide-btn"
                                disabled={
                                  Boolean(forkingSessionId) ||
                                  selectedSession.status === "active" ||
                                  selectedSession.status === "waiting_approval"
                                }
                                aria-label="Fork conversation"
                                title={
                                  (selectedSession.runtimeProvider ?? "agy") === "agy"
                                    ? "Fork conversation into a new branch (Antigravity ACP session/fork)"
                                    : (selectedSession.runtimeProvider ?? "agy") === "codex_cli"
                                      ? "Fork Codex session into a new branch (codex exec fork)"
                                      : "Fork Claude session into a new branch (claude --fork-session)"
                                }
                                onClick={() => void handleForkSession(selectedSession)}
                              >
                                {forkingSessionId === selectedSession.conversationId ? (
                                  <RefreshCw size={12} className="spinning" />
                                ) : (
                                  <GitFork size={13} />
                                )}
                              </button>
                            )}
                          <button
                            type="button"
                            className={`nova-icon-btn history-trigger-btn ${
                              agentsView === "history" ? "is-active" : ""
                            }`}
                            aria-label={agentsView === "history" ? "Back to workspace" : "Past conversations"}
                            aria-pressed={agentsView === "history"}
                            title={agentsView === "history" ? "Back to workspace" : "Past conversations"}
                            onClick={() =>
                              switchAgentsView(agentsView === "history" ? "workspace" : "history")
                            }
                          >
                            <HistorySubtabIcon active={agentsView === "history"} size={14} />
                          </button>
                          <button
                            type="button"
                            className="nova-icon-btn nova-context-ide-btn"
                            aria-label="Open workspace in Antigravity IDE"
                            title={`Open in IDE: ${selectedSession?.workspacePath || activeWorkspacePath}`}
                            onClick={() =>
                              void novaApi.openInEditor(
                                selectedSession?.workspacePath || activeWorkspacePath,
                                undefined,
                                "antigravity"
                              )
                            }
                          >
                            <ExternalLink size={13} />
                          </button>
                        </div>
                      </div>

                      <TabStage stageKey={agentsView} className="nova-cal-view-stage">
                        {agentsView === "history" ? (
                          <PastCliHistoryPanel
                            workspacePath={activeWorkspacePath}
                            openProjectPaths={projectPaths}
                            provider={selectedSession?.runtimeProvider ?? (snapshot.settings.defaultAgentProvider === "codex_cli" || snapshot.settings.defaultAgentProvider === "claude_cli" ? snapshot.settings.defaultAgentProvider : "agy")}
                            onSelectSession={handleResumePastSession}
                            onClose={() => switchAgentsView("workspace")}
                          />
                        ) : selectedSession ? (
                          <>
                            <div className="nova-session-detail nova-session-transcript-panel">
                              <WorktreeBanner session={selectedSession} />
                              <SessionTelemetryView
                                session={selectedSession}
                                compact
                                onRewoundPrompt={(restoredPrompt) =>
                                  setSessionRewindDraft({
                                    prompt: restoredPrompt,
                                    seq: Date.now(),
                                  })
                                }
                              />
                            </div>
                            <div className="nova-session-composer-dock">
                              <SessionCockpit
                                snapshot={snapshot}
                                session={selectedSession}
                                compact
                                initialPrompt={sessionRewindDraft?.prompt}
                                initialPromptSeq={sessionRewindDraft?.seq}
                                onRequestNewChat={() => {
                                  setSelectedSessionId(null);
                                  setIsNewChatDraft(true);
                                }}
                              />
                            </div>
                          </>
                        ) : (
                          <div className="nova-session-composer-dock nova-session-composer-dock-empty">
                            <NewRunBar
                              snapshot={snapshot}
                              workspacePath={activeWorkspacePath}
                              initialPrompt={agentHandoffDraft?.prompt}
                              initialPromptSeq={agentHandoffDraft?.seq}
                              initialImages={agentHandoffDraft?.images}
                              onStarted={() => {
                                keepOpenAfterSendUntilRef.current = Date.now() + 1200;
                                setIsNewChatDraft(false);
                              }}
                            />
                          </div>
                        )}
                      </TabStage>
                    </div>
                  )}
                </div>
              )}

              {activeModuleTab === "chat" && (
                <ChatPanel
                  snapshot={snapshot}
                  threads={chatThreads}
                  activeThread={activeChatThread}
                  streamingRun={chatStreamingRun}
                  secretsStatus={chatSecretsStatus}
                  onSelectThread={handleSelectChatThread}
                  onCreateThread={handleCreateChatThread}
                  onCloseThread={handleCloseChatThread}
                  onUpdateThread={handleUpdateChatThread}
                  onSaveEphemeralThread={handleSaveEphemeralChatThread}
                  onDeleteThread={handleDeleteChatThread}
                  onRefreshSecrets={refreshChatSecretsStatus}
                  onStartStreamingRun={(run) => setChatStreamingRun(run)}
                  onKeepOpen={() => {
                    keepOpenAfterSendUntilRef.current = Date.now() + 1400;
                  }}
                  initialPrompt={chatHandoffDraft?.prompt}
                  initialPromptSeq={chatHandoffDraft?.seq}
                  onHandoffToAgent={(handoff) => {
                    setAgentHandoffDraft({
                      prompt: handoff.prompt,
                      images: handoff.images.map((att) => ({
                        id: att.id,
                        name: att.name,
                        dataUrl: att.dataUrl,
                      })),
                      seq: Date.now(),
                    });
                    setSelectedSessionId(null);
                    setIsNewChatDraft(true);
                    switchModuleTab("agents");
                  }}
                />
              )}

              {activeModuleTab === "calendar" && (
                <CalendarPanel
                  settings={settings}
                  isActive={activeModuleTab === "calendar" && islandMode === "workspace"}
                  isExpanded={islandExpandedVisual}
                  items={calendarItems}
                  onCommitItems={commitCalendarItems}
                  focusDateKey={calendarJumpTarget?.dateKey ?? null}
                  focusDateSeq={calendarJumpTarget?.seq}
                />
              )}

              {activeModuleTab === "shelf" && (
                <ShelfPanel
                  isActive={activeModuleTab === "shelf" && islandMode === "workspace"}
                  activeWorkspacePath={activeWorkspacePath}
                  onSendToAgents={(payload) =>
                    handleHandoffToAgents({ ...payload, workspacePath: activeWorkspacePath })
                  }
                  onSendToChat={handleHandoffToChat}
                />
              )}

              {activeModuleTab === "dev" && (
                <DevPanel
                  isActive={activeModuleTab === "dev" && islandMode === "workspace"}
                  isExpanded={islandExpandedVisual}
                  activeWorkspacePath={activeWorkspacePath}
                  workspaces={projectPaths.map((p) => ({
                    name: resolveWorkspaceLabel(p, snapshot.recentWorkspaces, sessions),
                    path: p,
                  }))}
                  onSendToAgents={handleHandoffToAgents}
                />
              )}
              </TabStage>
            </div>
              </>
            )}
          </div>
        </div>
        {islandDragOver && islandExpandedVisual && (
          <div className="nova-island-drop-stage" aria-hidden="true">
            <div className="nova-island-drop-icon">
              <Upload size={17} />
            </div>
            <div className="nova-island-drop-title">
              {resolvedDropTarget === "shelf"
                ? "Drop to save to Shelf"
                : resolvedDropTarget === "agents"
                  ? `Drop to attach to Agent · ${activeWorkspaceName}`
                  : "Drop to attach to Chat"}
            </div>
            <div className="nova-island-drop-hint">Images · Code · Text · PDF</div>
          </div>
        )}
      </div>
      <ProjectDeleteModal
        target={deleteProjectTarget}
        bounds={deleteModalBounds}
        deleting={deletingProject}
        onCancel={() => setDeleteProjectTarget(null)}
        onConfirm={() => void confirmDeleteProject()}
      />
    </div>
  );
};
