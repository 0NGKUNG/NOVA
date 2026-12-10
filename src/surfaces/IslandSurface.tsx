import React, {
  startTransition,
  useCallback,
  useEffect,
  useLayoutEffect,
  useMemo,
  useRef,
  useState,
} from "react";
import { Upload } from "lucide-react";
import { NovaSnapshot } from "../types";
import {
  isTauriRuntime,
  NOVA_ISLAND_FOLD_EVENT,
  novaApi,
} from "../lib/novaClient";
import { listenForNativeDialogState } from "../lib/nativeDialog";
import {
  completeFocusBlock,
  computeFocusProgress,
  FocusPhase,
  formatFocusClock,
  formatLocalDayKey,
  getFocusPhaseTitle,
  pauseFocusTimer,
  resetFocusTimer,
  resolveFocusRemainingSec,
  selectFocusPhase,
  startFocusTimer,
} from "../lib/focusStore";
import {
  AgentCompletionNotification,
  CalendarNotificationItem,
  FocusCompletionNotification,
  MAX_AGENT_COMPLETION_NOTIFICATIONS,
} from "../lib/notifications";
import {
  buildPopoverExtraRects,
  hitTestIslandRegions,
  HoverRect,
  ISLAND_HOVER_REGION_EVENT,
  ISLAND_POPOVER_SELECT_EVENT,
  IslandPopoverSelectDetail,
  resolveModalCloseCollapseLock,
  stepIslandPointerHoverState,
} from "../lib/islandHover";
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
import {
  formatElapsedTimer,
  PillIndicatorMode,
} from "../lib/pillIndicator";
import { SupernovaIntroOverlay } from "../components/SupernovaIntroOverlay";
import { AlertNotificationSurface } from "../components/AlertNotificationSurface";
import {
  AGENT_DROP_FILES_EVENT,
  CHAT_DROP_FILES_EVENT,
  enqueuePendingDroppedFiles,
  extractFilesFromDataTransfer,
} from "../lib/fileAttachments";
import { TabStage } from "../components/TabStage";
import {
  getAgentDescriptor,
  isNovaCliSession,
} from "../agents/registry";
import { refreshAgentUsageIfStale } from "../agents/usageCache";
import { pathBasename } from "../lib/pathUtils";
import { CalendarPanel } from "../components/CalendarPanel";
import { ChatPanel } from "../components/ChatPanel";
import { ShelfPanel } from "../components/ShelfPanel";
import { DevPanel } from "../components/DevPanel";
import { enqueuePendingShelfFiles, SHELF_DROP_FILES_EVENT } from "../lib/shelfStore";
import { AttachedImageItem } from "../components/AgentComposer";
import {
  ALERT_WIDTH,
  EXPANDED_RADIUS,
  EXPANDED_WIDTH,
  IslandModuleTabId,
  IslandSurfaceMode,
  MAX_EXPANDED_HEIGHT,
  MAX_PILL_WIDTH,
  MIN_PILL_WIDTH,
  PILL_BREATHING_EXTRA_PX,
  PILL_HEIGHT,
  PILL_RADIUS,
  resolveWorkspaceLabel,
  SHADOW_BASE_H,
  SHADOW_BASE_W,
} from "./island/islandHelpers";
import { ProjectDeleteModal } from "./island/ProjectDeleteModal";
import { useIslandChatState } from "./island/useIslandChatState";
import { useIslandCalendarAndFocus } from "./island/useIslandCalendarAndFocus";
import { useIslandNotifications } from "./island/useIslandNotifications";
import { useIslandProjectTabs } from "./island/useIslandProjectTabs";
import { IslandFoldedPill } from "./island/IslandFoldedPill";
import { IslandTopBar } from "./island/IslandTopBar";
import { IslandAgentsWorkspaceView } from "./island/IslandAgentsWorkspaceView";

interface IslandSurfaceProps {
  snapshot: NovaSnapshot;
}

export const IslandSurface: React.FC<IslandSurfaceProps> = ({ snapshot }) => {
  const { settings, sessions, pendingApprovals } = snapshot;
  const pendingQuestions = snapshot.pendingQuestions ?? [];
  const totalUrgentCount = pendingApprovals.length + pendingQuestions.length;

  const [islandMode, setIslandMode] = useState<IslandSurfaceMode>("workspace");
  const islandModeRef = useRef<IslandSurfaceMode>("workspace");
  const [activeModuleTab, setActiveModuleTab] = useState<IslandModuleTabId>("agents");
  const [agentsView, setAgentsView] = useState<"workspace" | "history">("workspace");
  const tabButtonRefs = useRef<Partial<Record<IslandModuleTabId, HTMLButtonElement | null>>>({});
  const tabInkRef = useRef<HTMLSpanElement | null>(null);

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
  const [islandExpandedVisual, setIslandExpandedVisual] = useState<boolean>(false);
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
  const [islandPinned, setIslandPinned] = useState(false);
  const islandPinnedRef = useRef(false);
  islandPinnedRef.current = islandPinned;
  const [snipBusy, setSnipBusy] = useState(false);
  const [notiPopoverOpen, setNotiPopoverOpen] = useState(false);
  const [focusPopoverOpen, setFocusPopoverOpen] = useState(false);
  const focusPopoverOpenRef = useRef<boolean>(false);
  focusPopoverOpenRef.current = focusPopoverOpen;
  const [calendarJumpTarget, setCalendarJumpTarget] = useState<{
    dateKey: string;
    seq: number;
  } | null>(null);
  const activeModuleTabRef = useRef<IslandModuleTabId>(activeModuleTab);
  activeModuleTabRef.current = activeModuleTab;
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
  const expandedRef = useRef<boolean>(false);
  const isSettledExpandedRef = useRef<boolean>(false);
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
  const islandDragOverRef = useRef<boolean>(false);
  const shelfDragOutRef = useRef<boolean>(false);
  const internalDragActiveRef = useRef<boolean>(false);
  const shelfDragOutCooldownUntilRef = useRef<number>(0);
  const islandDragDepthRef = useRef(0);
  const dropStageRef = useRef<HTMLDivElement | null>(null);
  const dropOverlayActive = islandDragOver && islandExpandedVisual;
  const [dropStageMounted, setDropStageMounted] = useState(false);
  const [dropOverlayVisible, setDropOverlayVisible] = useState(false);

  soundEnabledRef.current = settings.soundEnabled;
  pendingCountRef.current = totalUrgentCount;

  useEffect(() => {
    if (!islandExpandedVisual) {
      setDropOverlayVisible(false);
      setDropStageMounted(false);
      return;
    }
    if (dropOverlayActive) {
      setDropStageMounted(true);
      const raf = window.requestAnimationFrame(() => {
        setDropOverlayVisible(true);
      });
      return () => window.cancelAnimationFrame(raf);
    }
    setDropOverlayVisible(false);
    const timer = window.setTimeout(() => {
      setDropStageMounted(false);
    }, 160);
    return () => window.clearTimeout(timer);
  }, [dropOverlayActive, islandExpandedVisual]);

  const isSelfDragSuppressed = () =>
    shelfDragOutRef.current ||
    internalDragActiveRef.current ||
    Date.now() < shelfDragOutCooldownUntilRef.current;

  // Prevent WebView2 from accidentally navigating to a dropped file:// URL anywhere on the window
  // and block any drag originating inside the Island (DOM image drags or Shelf drag-out) from dropping back in.
  useEffect(() => {
    const clearDrag = () => {
      internalDragActiveRef.current = false;
      islandDragDepthRef.current = 0;
      islandDragOverRef.current = false;
      setIslandDragOver(false);
    };
    const onWinDragStart = () => {
      internalDragActiveRef.current = true;
      islandDragDepthRef.current = 0;
      islandDragOverRef.current = false;
      setIslandDragOver(false);
    };
    const onWinDragOver = (e: DragEvent) => {
      if (isSelfDragSuppressed()) {
        e.preventDefault();
        if (e.dataTransfer) {
          e.dataTransfer.dropEffect = "none";
        }
        return;
      }
      if (e.dataTransfer?.types?.includes("Files")) {
        e.preventDefault();
      }
    };
    const onWinDrop = (e: DragEvent) => {
      if (isSelfDragSuppressed() || e.dataTransfer?.types?.includes("Files")) {
        e.preventDefault();
      }
      clearDrag();
    };
    window.addEventListener("dragstart", onWinDragStart, true);
    window.addEventListener("dragover", onWinDragOver);
    window.addEventListener("drop", onWinDrop);
    window.addEventListener("dragend", clearDrag, true);
    return () => {
      window.removeEventListener("dragstart", onWinDragStart, true);
      window.removeEventListener("dragover", onWinDragOver);
      window.removeEventListener("drop", onWinDrop);
      window.removeEventListener("dragend", clearDrag, true);
    };
  }, []);
  collapseDelayMsRef.current = Math.max(0, Math.min(60_000, settings.islandCollapseDelayMs ?? 0));
  suppressFullscreenSettingRef.current = Boolean(settings.suppressFullscreen);
  suppressFullscreenRef.current = Boolean(settings.suppressFullscreen && liveFullscreenRef.current);

  const widthTrackRef = useRef<TrackedValue>(new TrackedValue(MIN_PILL_WIDTH));
  const heightTrackRef = useRef<TrackedValue>(new TrackedValue(PILL_HEIGHT));
  const radiusTrackRef = useRef<TrackedValue>(new TrackedValue(PILL_RADIUS));
  const rafIdRef = useRef<number>(0);
  const lastFrameMsRef = useRef<number>(0);
  const pushedRectRef = useRef<{ x: number; y: number; w: number; h: number }>({
    x: -1,
    y: -1,
    w: -1,
    h: -1,
  });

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

  const {
    cliSessions,
    visibleCliSessions,
    activeAgentCount,
    activeAppSession,
    isAnyAgentWorking,
    selectedSessionId,
    setSelectedSessionId,
    isNewChatDraft,
    setIsNewChatDraft,
    forkingSessionId,
    projectMenuOpen,
    setProjectMenuOpen,
    projectMenuPosition,
    projectActionMenu,
    setProjectActionMenu,
    deleteProjectTarget,
    setDeleteProjectTarget,
    deletingProject,
    deleteModalBounds,
    projectSwitcherRef,
    projectMenuRef,
    projectSubmenuRef,
    projectPaths,
    activeWorkspacePath,
    activeWorkspaceName,
    workspaceSessions,
    selectedSession,
    selectWorkspaceForMission,
    closeProjectTab,
    confirmDeleteProject,
    closeChatTab,
    handleResumePastSession,
    handleForkSession,
    addProjectFromFolder,
  } = useIslandProjectTabs({
    snapshot,
    sessions,
    showAppActivityInPill: Boolean(settings.showAppActivityInPill),
    islandExpandedVisual,
    islandMode,
    activeModuleTab,
    switchAgentsView,
    shellRef,
    manuallyClosedIdsRef,
    pendingQuestionsCount: pendingQuestions.length,
  });
  const selectedSessionIdRef = useRef<string | null>(selectedSessionId);
  selectedSessionIdRef.current = selectedSessionId;

  const {
    chatThreads,
    activeChatThread,
    chatStreamingRun,
    setChatStreamingRun,
    chatSecretsStatus,
    refreshChatSecretsStatus,
    handleSelectChatThread,
    handleCreateChatThread,
    handleCloseChatThread,
    handleUpdateChatThread,
    handleSaveEphemeralChatThread,
    handleDeleteChatThread,
  } = useIslandChatState(settings.chat);

  const focusCompletionSetterRef = useRef<
    React.Dispatch<React.SetStateAction<FocusCompletionNotification[]>> | null
  >(null);

  const {
    calendarItems,
    calendarHydrated,
    commitCalendarItems,
    focusDurations,
    focusState,
    setFocusState,
    focusTickMs,
    setFocusTickMs,
  } = useIslandCalendarAndFocus({
    settings,
    expandedRef,
    islandModeRef,
    focusPopoverOpenRef,
    suppressFullscreenRef,
    supernovaActiveRef,
    soundEnabledRef,
    onFocusCompleted: (noti) => {
      focusCompletionSetterRef.current?.((prev) => [noti, ...prev.slice(0, 5)]);
    },
  });

  const {
    use12HourTime,
    idleClockText,
    nowTickMs,
    notificationFeed,
    setAgentCompletionNotis,
    focusCompletionNotis,
    setFocusCompletionNotis,
    setDevEventNotis,
    handleMarkCalendarNotiDone,
    handleSnoozeCalendarNoti,
    handleDismissCalendarNoti,
    handleClearAllNotifications,
  } = useIslandNotifications({
    settings,
    calendarItems,
    calendarHydrated,
    commitCalendarItems,
    pendingQuestions,
    pendingApprovals,
    suppressFullscreenRef,
    supernovaActiveRef,
    soundEnabledRef,
  });
  focusCompletionSetterRef.current = setFocusCompletionNotis;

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
      if (!available || !wasBusy || nowBusy) continue;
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
  }, [agyBusy, codexBusy, agyDesc?.available, codexDesc?.available]);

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
  }, [focusCompletionNotis.length, focusPopoverOpen, islandExpandedVisual, islandMode, setFocusCompletionNotis]);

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
              pathBasename(s.workspacePath, "Workspace"),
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

  const readLiveViewportSize = useCallback(() => {
    const winW = typeof window !== "undefined" ? window.innerWidth : 0;
    const winH = typeof window !== "undefined" ? window.innerHeight : 0;
    const nextW = Math.round(winW > 0 ? winW : vpSizeRef.current.w || 900);
    const nextH = Math.round(winH > 0 ? winH : vpSizeRef.current.h || 690);
    if (vpSizeRef.current.w !== nextW || vpSizeRef.current.h !== nextH) {
      vpSizeRef.current = { w: nextW, h: nextH };
    }
    return vpSizeRef.current;
  }, []);

  const measurePillSizerWidth = useCallback((el: HTMLElement) => {
    const rectW = el.getBoundingClientRect().width;
    return Math.ceil(rectW > 0 ? rectW : el.offsetWidth);
  }, []);

  const getMaxExpandedWidth = useCallback(() => {
    const vw = readLiveViewportSize().w;
    const baseWidth = islandModeRef.current === "alert" ? ALERT_WIDTH : EXPANDED_WIDTH;
    let w = vw > 420 ? Math.min(baseWidth, vw - 24) : baseWidth;
    if ((vw - w) % 2 !== 0) {
      w = w > 320 ? w - 1 : w + 1;
    }
    return w;
  }, [readLiveViewportSize]);

  const computeZoneRect = useCallback(
    (boxW: number) => {
      const vpW = readLiveViewportSize().w;
      return { rx: (vpW - boxW) * 0.5, ry: 8 };
    },
    [readLiveViewportSize]
  );

  const computePillTargetWidth = useCallback(
    (rawContentW: number) => {
      const vpW = readLiveViewportSize().w;
      let w = clamp(
        Math.ceil(rawContentW) + PILL_BREATHING_EXTRA_PX,
        MIN_PILL_WIDTH,
        MAX_PILL_WIDTH
      );
      if ((vpW - w) % 2 !== 0) {
        w = w < MAX_PILL_WIDTH ? w + 1 : w - 1;
      }
      return w;
    },
    [readLiveViewportSize]
  );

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
    [collectPopoverExtraRects]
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
    if (expandedRef.current) {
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
    const alpha = 0.13 + eased * 0.23;
    shell.style.borderColor = `rgba(255, 255, 255, ${alpha.toFixed(3)})`;
  }, []);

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
      const renderedW = stillMoving ? w : Math.round(w);
      const renderedH = stillMoving ? h : Math.round(h);
      const renderedR = stillMoving ? r : Math.round(r);
      const { rx: shellX, ry: shellY } = computeZoneRect(renderedW);
      const wakeScale = 1;
      const shellPosMoving = stillMoving && (!isExpandedResize || widthTrackRef.current.animating);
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

      if (shadowRef.current) {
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
      const pillFadeWindow = isOpening ? 0.24 : 0.28;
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
          if (dropStageRef.current) {
            dropStageRef.current.style.opacity = "";
            dropStageRef.current.style.transform = "";
          }
        } else if (isOpening) {
          // Pure GPU opacity crossfade with stationary coordinates (zero mask rasterization or vertical drift)
          const topBgAlpha = revealCurve(clamp((pw - 0.14) / 0.34, 0, 1));
          const tabsAlpha = revealCurve(clamp((pw - 0.18) / 0.38, 0, 1));
          const rightAlpha = revealCurve(clamp((pw - 0.36) / 0.38, 0, 1));
          const bodyAlpha =
            revealCurve(clamp((ph - 0.18) / 0.48, 0, 1)) *
            revealCurve(clamp((pw - 0.22) / 0.42, 0, 1));
          const dropAlpha =
            revealCurve(clamp((ph - 0.16) / 0.48, 0, 1)) *
            revealCurve(clamp((pw - 0.20) / 0.42, 0, 1));

          if (topbarRef.current) {
            topbarRef.current.style.opacity = topBgAlpha.toFixed(4);
            topbarRef.current.style.transform = "";
          }
          if (topbarTabsRef.current) {
            topbarTabsRef.current.style.clipPath = "";
            topbarTabsRef.current.style.maskImage = "";
            topbarTabsRef.current.style.webkitMaskImage = "";
            topbarTabsRef.current.style.opacity = tabsAlpha.toFixed(4);
            topbarTabsRef.current.style.transform = "";
          }
          if (topbarControlsRef.current) {
            topbarControlsRef.current.style.opacity = rightAlpha.toFixed(4);
            topbarControlsRef.current.style.transform = "";
          }
          if (islandBodyRef.current) {
            islandBodyRef.current.style.opacity = bodyAlpha.toFixed(4);
            islandBodyRef.current.style.transform = "";
          }
          if (dropStageRef.current) {
            dropStageRef.current.style.opacity = stillMoving ? dropAlpha.toFixed(4) : "";
            dropStageRef.current.style.transform = "";
          }
        } else {
          // Collapse: smooth stationary opacity fade-out timed so content clears before edges close in
          const s = (v: number) => v * v * (3 - 2 * v);
          const tabsAlpha = s(clamp((pw - 0.44) / 0.44, 0, 1));
          const rightAlpha = s(clamp((pw - 0.52) / 0.38, 0, 1));
          const bodyAlpha = s(clamp((ph - 0.42) / 0.48, 0, 1));
          const topAlpha = Math.max(tabsAlpha, s(clamp((ph - 0.28) / 0.46, 0, 1)));

          if (topbarRef.current) {
            topbarRef.current.style.opacity = topAlpha.toFixed(4);
            topbarRef.current.style.transform = "";
          }
          if (topbarTabsRef.current) {
            topbarTabsRef.current.style.clipPath = "";
            topbarTabsRef.current.style.maskImage = "";
            topbarTabsRef.current.style.webkitMaskImage = "";
            topbarTabsRef.current.style.opacity = tabsAlpha.toFixed(4);
            topbarTabsRef.current.style.transform = "";
          }
          if (topbarControlsRef.current) {
            topbarControlsRef.current.style.opacity = rightAlpha.toFixed(4);
            topbarControlsRef.current.style.transform = "";
          }
          if (islandBodyRef.current) {
            islandBodyRef.current.style.opacity = bodyAlpha.toFixed(4);
            islandBodyRef.current.style.transform = "";
          }
          if (dropStageRef.current) {
            dropStageRef.current.style.opacity = "0";
          }
        }
      }

      if (!stillMoving) {
        const settleW = Math.round(isOpening ? targetExpW : basePillW);
        const settleH = Math.round(isOpening ? targetExpH : PILL_HEIGHT);
        const { rx: sRx, ry: sRy } = computeZoneRect(settleW);
        pushHitRectIfNeeded(Math.round(sRx), Math.round(sRy), settleW, settleH, true);
      }
    },
    [applyProximityBorder, computeZoneRect, getMaxExpandedWidth, pushHitRectIfNeeded]
  );

  const ensurePhysicsLoop = useCallback(() => {
    if (rafIdRef.current) return;
    lastFrameMsRef.current = performance.now();
    isMorphingRef.current = true;
    shellRef.current?.classList.add("is-morphing");
    let isFirstFrame = true;

    const stepFrame = (now: number) => {
      const rawDt = Math.max(0.001, (now - lastFrameMsRef.current) / 1000);
      const dt = isFirstFrame ? Math.min(rawDt, 1 / 60) : Math.min(0.032, rawDt);
      isFirstFrame = false;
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

      // Expand: width subtly leads (0.215s) while height follows tightly (0.25s) for a unified organic bloom
      // Already-expanded tab/content resize: crisp 0.22s height glide
      // Collapse: height subtly leads (0.215s) while width cinches smoothly (0.24s) without an L-shaped flat-bar stall
      const isExpResize = isExp && isSettledExpandedRef.current;
      const wResponse = isExp ? 0.215 : ISLAND_CLOSE_RESPONSE;
      const hResponse = isExpResize ? 0.22 : isExp ? ISLAND_OPEN_RESPONSE : 0.215;
      const rResponse = isExp ? 0.23 : 0.22;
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
      startTransition(() => {
        setIslandExpandedVisual(true);
      });
      isClosingFromExpandedRef.current = false;
      pillHoveredRef.current = false;
      proximityRef.current = 1;
      persistentNovaActiveRef.current = true;
      persistentNovaWakeRef.current?.();
      syncDomShellFlags();

      const targetExpW = getMaxExpandedWidth();
      const targetExpH = expandedHeightRef.current;
      const { rx, ry } = computeZoneRect(targetExpW);
      pushHitRectIfNeeded(rx, ry, targetExpW, targetExpH, true);
      if (!alreadyOpen) {
        void novaApi.setIslandExpanded(true);
      }

      if (!alreadyOpen && !opts?.silent) {
        playNovaCue("island_open", soundEnabledRef.current);
      }

      retargetGeometry();
    },
    [
      computeZoneRect,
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
      islandDragOverRef.current = false;
      expandedRef.current = false;
      isSettledExpandedRef.current = false;
      startTransition(() => {
        setIslandDragOver(false);
        setProjectMenuOpen(false);
        setProjectActionMenu(null);
        setDeleteProjectTarget(null);
        setNotiPopoverOpen(false);
        setFocusPopoverOpen(false);
        setAgentsView("workspace");
        setIslandExpandedVisual(false);
      });
      if (wasOpen) {
        isClosingFromExpandedRef.current = true;
      }
      pillHoveredRef.current = false;
      proximityRef.current = 0;
      persistentNovaActiveRef.current = true;
      persistentNovaWakeRef.current?.();
      syncDomShellFlags();

      const pillW = pillWidthRef.current;
      const { rx, ry } = computeZoneRect(pillW);
      pushHitRectIfNeeded(rx, ry, pillW, PILL_HEIGHT, true);
      if (wasOpen) {
        void novaApi.setIslandExpanded(false);
      }

      if (wasOpen && !opts?.silent) {
        playNovaCue("island_close", soundEnabledRef.current);
      }

      retargetGeometry();
    },
    [computeZoneRect, pushHitRectIfNeeded, retargetGeometry, syncDomShellFlags]
  );

  useEffect(() => {
    const clearDragOverlay = () => {
      islandDragDepthRef.current = 0;
      islandDragOverRef.current = false;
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
  }, []);

  useEffect(() => {
    const onFoldRequest = () => {
      if (expandedRef.current) {
        closeIsland({ force: true });
      }
    };
    window.addEventListener(NOVA_ISLAND_FOLD_EVENT, onFoldRequest);
    return () => window.removeEventListener(NOVA_ISLAND_FOLD_EVENT, onFoldRequest);
  }, [closeIsland]);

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
    warmNovaAudio(settings.soundEnabled);
  }, [settings.soundEnabled]);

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
    const viewportEl = viewportRef.current;
    const sizerEl = pillSizerRef.current ?? pillMeasureRef.current;
    const expEl = expandedMeasureRef.current;
    readLiveViewportSize();

    const measureTargetPillWidth = () => {
      if (!sizerEl) return pillWidthRef.current;
      return computePillTargetWidth(measurePillSizerWidth(sizerEl));
    };

    const syncPillWidth = (opts?: { forceImmediateIfIdle?: boolean }) => {
      if (!sizerEl) return;
      const measured = measureTargetPillWidth();
      if (Math.abs(measured - pillWidthRef.current) >= 1) {
        const firstMeasure =
          pillWidthRef.current === MIN_PILL_WIDTH && !widthTrackRef.current.animating;
        const immediate =
          firstMeasure ||
          Boolean(opts?.forceImmediateIfIdle && !widthTrackRef.current.animating);
        pillWidthRef.current = measured;
        if (!expandedRef.current && !supernovaActiveRef.current) {
          retargetGeometry({ immediate });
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
          const targetExpW = getMaxExpandedWidth();
          const { rx, ry } = computeZoneRect(targetExpW);
          pushHitRectIfNeeded(rx, ry, targetExpW, clampedH, true);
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

    if (!startupIntroPlayedRef.current) {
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

    const handleViewportResize = (observedW?: number, observedH?: number) => {
      if (observedW && observedW > 0 && observedH && observedH > 0) {
        vpSizeRef.current = { w: Math.round(observedW), h: Math.round(observedH) };
      } else {
        readLiveViewportSize();
      }
      if (expandedRef.current) {
        retargetGeometry();
      } else if (!supernovaActiveRef.current) {
        syncPillWidth({ forceImmediateIfIdle: true });
        applyFrameStyles(widthTrackRef.current.animating || heightTrackRef.current.animating);
        if (!widthTrackRef.current.animating) {
          const settledW = pillWidthRef.current;
          const { rx, ry } = computeZoneRect(settledW);
          pushHitRectIfNeeded(Math.round(rx), Math.round(ry), settledW, PILL_HEIGHT, true);
        }
      }
    };

    const ro = new ResizeObserver((entries) => {
      let viewportResized = false;
      let observedVpW = 0;
      let observedVpH = 0;
      for (const entry of entries) {
        if (viewportEl && entry.target === viewportEl) {
          viewportResized = true;
          observedVpW = entry.contentRect.width;
          observedVpH = entry.contentRect.height;
        }
      }
      if (viewportResized) {
        handleViewportResize(observedVpW, observedVpH);
      } else {
        syncPillWidth();
      }
      syncExpandedHeight();
    });
    if (viewportEl) ro.observe(viewportEl);
    if (sizerEl) ro.observe(sizerEl);
    if (expEl) ro.observe(expEl);

    const onWinResize = () => handleViewportResize();
    window.addEventListener("resize", onWinResize);

    return () => {
      ro.disconnect();
      window.removeEventListener("resize", onWinResize);
    };
  }, [
    applyFrameStyles,
    computePillTargetWidth,
    computeZoneRect,
    enterSupernovaSingularity,
    getMaxExpandedWidth,
    measurePillSizerWidth,
    pushHitRectIfNeeded,
    readLiveViewportSize,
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
      ? computePillTargetWidth(measurePillSizerWidth(sizerEl))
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
          ? computePillTargetWidth(measurePillSizerWidth(pillSizerRef.current))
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
      const { rx, ry } = computeZoneRect(nextW);
      pushHitRectIfNeeded(rx, ry, nextW, PILL_HEIGHT, true);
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
    computePillTargetWidth,
    computeZoneRect,
    displayedClosedStatus.cls,
    displayedClosedStatus.mode,
    displayedClosedStatus.sub,
    displayedClosedStatus.text,
    ensurePhysicsLoop,
    idleNotiCountLabel,
    liveClosedStatus,
    measurePillSizerWidth,
    pushHitRectIfNeeded,
    retargetGeometry,
    showIdleNotiBadge,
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
      const { rx, ry } = computeZoneRect(targetExpW);
      pushHitRectIfNeeded(rx, ry, targetExpW, expandedHeightRef.current, true);
      retargetGeometry();
    }
  }, [
    activeModuleTab,
    computeZoneRect,
    getMaxExpandedWidth,
    islandMode,
    pushHitRectIfNeeded,
    retargetGeometry,
  ]);

  const resolvedDropTarget: "agents" | "chat" | "shelf" =
    activeModuleTab === "shelf"
      ? "shelf"
      : activeModuleTab === "agents" && Boolean(activeWorkspacePath)
        ? "agents"
        : "chat";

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
          if (pendingQuestions.length > 0) {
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
  }, [closeIsland, openIsland, pendingQuestions.length, totalUrgentCount]);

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
  }, []);

  const useNativePointerPoll = isTauriRuntime();

  useEffect(() => {
    if (useNativePointerPoll) return;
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
    enterHover,
    getSettledMainIslandRect,
    leaveHover,
    useNativePointerPoll,
  ]);

  const handleShellPointerEnter = (e: React.MouseEvent) => {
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
    if (useNativePointerPoll) return;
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
        section: "clipboard",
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
    focusPopoverOpen,
    notiPopoverOpen,
    projectActionMenu,
    projectMenuOpen,
  ]);

  return (
    <div ref={viewportRef} className="nova-island-viewport zone-top-center">
      <div ref={shadowRef} className="nova-island-shadow" aria-hidden="true" />
      {supernovaIntro.active && (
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
          className={`nova-island-shell ${supernovaIntro.active ? "is-supernova-intro" : ""} theme-obsidian state-${novaState} ${
            expandedRef.current ? "is-expanded" : "is-folded"
          }${isMorphingRef.current ? " is-morphing" : ""}${
            !expandedRef.current && pillHoveredRef.current ? " is-prewake" : ""
          }${dropOverlayActive ? " is-drag-over" : ""}`}
        onMouseEnter={handleShellPointerEnter}
        onMouseLeave={handleShellPointerLeave}
        onDragEnter={(e) => {
          if (isSelfDragSuppressed()) return;
          if (!e.dataTransfer?.types?.includes("Files")) return;
          e.preventDefault();
          islandDragDepthRef.current += 1;
          islandDragOverRef.current = true;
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
          if (isSelfDragSuppressed()) {
            e.preventDefault();
            if (e.dataTransfer) {
              e.dataTransfer.dropEffect = "none";
            }
            return;
          }
          if (!e.dataTransfer?.types?.includes("Files")) return;
          e.preventDefault();
          e.dataTransfer.dropEffect = "copy";
          islandDragOverRef.current = true;
          setIslandDragOver(true);
        }}
        onDragLeave={(e) => {
          if (!e.dataTransfer?.types?.includes("Files")) return;
          islandDragDepthRef.current = Math.max(0, islandDragDepthRef.current - 1);
          if (islandDragDepthRef.current === 0) {
            islandDragOverRef.current = false;
            setIslandDragOver(false);
          }
        }}
        onDrop={(e) => {
          if (isSelfDragSuppressed()) {
            e.preventDefault();
            return;
          }
          if (!e.dataTransfer?.types?.includes("Files")) return;
          e.preventDefault();
          islandDragDepthRef.current = 0;
          islandDragOverRef.current = false;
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
        <IslandFoldedPill
          pillLayerRef={pillLayerRef}
          pillSizerRef={pillSizerRef}
          pillMeasureRef={pillMeasureRef}
          closedStatusRef={closedStatusRef}
          pillInnerWidthRef={pillInnerWidthRef}
          novaFxRef={novaFxRef}
          liveClosedStatus={liveClosedStatus}
          displayedClosedStatus={displayedClosedStatus}
          showIdleNotiBadge={showIdleNotiBadge}
          displayedShowIdleNotiBadge={displayedShowIdleNotiBadge}
          idleNotiCountLabel={idleNotiCountLabel}
          totalNotificationCount={notificationFeed.totalCount}
          hasUrgentNotifications={hasUrgentNotifications}
          pillAwaitingExpand={pillAwaitingExpand}
          pillTextAnimSeq={pillTextAnimSeq}
          islandExpandedVisual={islandExpandedVisual}
          supernovaIntroActive={supernovaIntro.active}
          focusProgress={computeFocusProgress(focusState, focusTickMs)}
          onOpenNotifications={() => {
            openedByUrgentRef.current = false;
            openedForAlertOnlyRef.current = false;
            islandModeRef.current = "workspace";
            setIslandMode("workspace");
            setProjectMenuOpen(false);
            setNotiPopoverOpen(true);
            openIsland();
          }}
        />

        {/* LAYER B: EXPANDED DYNAMIC ISLAND (Dedicated Alert Mode vs Full Workspace) */}
        <div
          ref={expandedLayerRef}
          className={`nova-expanded-layer anchor-top-center ${
            islandMode === "alert" && totalUrgentCount > 0 ? "is-alert-mode" : ""
          }`}
          aria-hidden={true}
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
            <IslandTopBar
              topbarRef={topbarRef}
              topbarTabsRef={topbarTabsRef}
              topbarControlsRef={topbarControlsRef}
              tabButtonRefs={tabButtonRefs}
              tabInkRef={tabInkRef}
              activeModuleTab={activeModuleTab}
              activeAgentCount={activeAgentCount}
              chatStreaming={Boolean(chatStreamingRun)}
              activeWorkspacePath={activeWorkspacePath}
              isSelfDragSuppressed={isSelfDragSuppressed}
              onSelectTab={switchModuleTab}
              focusPopoverOpen={focusPopoverOpen}
              onFocusPopoverOpenChange={(nextOpen) => {
                if (nextOpen) {
                  setProjectMenuOpen(false);
                  setNotiPopoverOpen(false);
                }
                setFocusPopoverOpen(nextOpen);
              }}
              focusState={focusState}
              focusDurations={focusDurations}
              focusNowMs={focusState.status === "running" ? focusTickMs : Date.now()}
              onFocusStart={() => {
                const now = Date.now();
                setFocusTickMs(now);
                setFocusState((prev) => startFocusTimer(prev, focusDurations, now));
              }}
              onFocusPause={() => {
                const now = Date.now();
                setFocusTickMs(now);
                setFocusState((prev) => pauseFocusTimer(prev, now));
              }}
              onFocusReset={() => setFocusState((prev) => resetFocusTimer(prev, focusDurations))}
              onFocusSkip={() => {
                const { nextState } = completeFocusBlock(
                  focusState,
                  focusDurations,
                  formatLocalDayKey()
                );
                setFocusState(nextState);
              }}
              onFocusSelectPhase={(phase: FocusPhase) =>
                setFocusState((prev) => selectFocusPhase(prev, phase, focusDurations))
              }
              onFocusChangeLabel={(label) => setFocusState((prev) => ({ ...prev, label }))}
              notiPopoverOpen={notiPopoverOpen}
              onNotiPopoverOpenChange={(nextOpen) => {
                if (nextOpen) {
                  setProjectMenuOpen(false);
                  setFocusPopoverOpen(false);
                }
                setNotiPopoverOpen(nextOpen);
              }}
              notificationFeed={notificationFeed}
              nowTickMs={nowTickMs}
              use12HourTime={use12HourTime}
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
              onClearAllNotifications={handleClearAllNotifications}
              snipBusy={snipBusy}
              onVisionSnip={() => void handleVisionSnip()}
              islandPinned={islandPinned}
              onTogglePin={() => {
                const next = !islandPinnedRef.current;
                islandPinnedRef.current = next;
                setIslandPinned(next);
                if (!next && foldTimerRef.current) {
                  window.clearTimeout(foldTimerRef.current);
                  foldTimerRef.current = null;
                }
              }}
            />

            <div ref={islandBodyRef} className="nova-island-body">
              <TabStage stageKey={activeModuleTab} className="nova-tab-panel-stage">
              {activeModuleTab === "agents" && (
                <IslandAgentsWorkspaceView
                  snapshot={snapshot}
                  sessions={sessions}
                  cliSessions={cliSessions}
                  agentsView={agentsView}
                  switchAgentsView={switchAgentsView}
                  activeWorkspacePath={activeWorkspacePath}
                  projectPaths={projectPaths}
                  workspaceSessions={workspaceSessions}
                  selectedSession={selectedSession}
                  isNewChatDraft={isNewChatDraft}
                  forkingSessionId={forkingSessionId}
                  projectMenuOpen={projectMenuOpen}
                  projectMenuPosition={projectMenuPosition}
                  projectActionMenu={projectActionMenu}
                  projectSwitcherRef={projectSwitcherRef}
                  projectMenuRef={projectMenuRef}
                  projectSubmenuRef={projectSubmenuRef}
                  agentHandoffDraft={agentHandoffDraft}
                  sessionRewindDraft={sessionRewindDraft}
                  onSetSessionRewindDraft={setSessionRewindDraft}
                  onToggleProjectMenu={() => {
                    setNotiPopoverOpen(false);
                    setFocusPopoverOpen(false);
                    setProjectMenuOpen((open) => !open);
                  }}
                  onSetProjectActionMenu={setProjectActionMenu}
                  onCloseProjectMenu={() => setProjectMenuOpen(false)}
                  onRequestDeleteProject={setDeleteProjectTarget}
                  onSelectWorkspace={selectWorkspaceForMission}
                  onCloseProjectTab={closeProjectTab}
                  onAddProjectFromFolder={() => void addProjectFromFolder()}
                  onNewChatDraft={() => {
                    setSelectedSessionId(null);
                    setIsNewChatDraft(true);
                  }}
                  onSelectSession={(conversationId) => {
                    setSelectedSessionId(conversationId);
                    setIsNewChatDraft(false);
                  }}
                  onCloseChatTab={closeChatTab}
                  onForkSession={(session) => void handleForkSession(session)}
                  onResumePastSession={handleResumePastSession}
                  onRunStarted={() => {
                    keepOpenAfterSendUntilRef.current = Date.now() + 1200;
                    setIsNewChatDraft(false);
                  }}
                />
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
                  autoClearSelection={settings.shelfAutoClearSelection !== false}
                  onShelfDragOutChange={(active) => {
                    shelfDragOutRef.current = active;
                    if (active) {
                      islandDragDepthRef.current = 0;
                      islandDragOverRef.current = false;
                      setIslandDragOver(false);
                    } else {
                      shelfDragOutCooldownUntilRef.current = Date.now() + 500;
                    }
                  }}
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
        {dropStageMounted && islandExpandedVisual && (
          <div
            ref={dropStageRef}
            className={`nova-island-drop-stage ${dropOverlayVisible ? "is-visible" : ""}`}
            aria-hidden="true"
          >
            <div className="nova-island-drop-inner">
              <div className="nova-island-drop-icon">
                <Upload size={16} />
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
