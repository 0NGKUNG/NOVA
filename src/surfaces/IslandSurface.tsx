import React, { useCallback, useEffect, useLayoutEffect, useMemo, useRef, useState } from "react";
import { createPortal } from "react-dom";
import {
  BellRing,
  Check,
  ChevronDown,
  Cpu,
  ExternalLink,
  FolderGit2,
  Plus,
  Settings,
  X,
} from "lucide-react";
import { AgentSession, NovaSnapshot } from "../types";
import { isTauriRuntime, novaApi } from "../lib/novaClient";
import { getRecentProjectPaths, rememberRecentProjectPath } from "../lib/projectHistory";
import { listenForNativeDialogState, withNativeDialog } from "../lib/nativeDialog";
import {
  buildPopoverExtraRects,
  computePopoverPlacement,
  hitTestIslandRegions,
  HoverRect,
  ISLAND_HOVER_REGION_EVENT,
  ISLAND_POPOVER_SELECT_EVENT,
  IslandPopoverSelectDetail,
  notifyIslandPopoverSelect,
  resolvePopoverSelectCollapseLock,
  stepIslandPointerHoverState,
} from "../lib/islandHover";
import { playNovaCue, warmNovaAudio } from "../lib/soundEngine";
import {
  clamp,
  ISLAND_CLOSE_DAMPING,
  ISLAND_CLOSE_RESPONSE,
  ISLAND_OPEN_DAMPING,
  ISLAND_OPEN_RESPONSE,
  prefersReducedMotion,
  revealCurve,
  TrackedValue,
} from "../lib/islandSpring";
import { Nova, NovaIntroPose, NovaState } from "../components/Nova";
import { SupernovaIntroOverlay } from "../components/SupernovaIntroOverlay";
import { AlertNotificationSurface } from "../components/AlertNotificationSurface";
import { SessionTelemetryView } from "../components/SessionTelemetryView";
import { AgentBrandIcon } from "../components/AgentComposer";
import { NewRunBar, SessionCockpit } from "../components/SessionCockpit";
import { PastCliHistoryPopover } from "../components/PastCliHistoryPopover";
import { getAgentDescriptor, isNovaCliSession } from "../agents/registry";
import { ProjectSelectHero } from "../components/ProjectSelectHero";

interface IslandSurfaceProps {
  snapshot: NovaSnapshot;
  embeddedPreview?: boolean;
}

type IslandSurfaceMode = "workspace" | "alert";
type IslandModuleTabId = "agents";

interface IslandModuleTabDef {
  id: IslandModuleTabId;
  label: string;
}

const ISLAND_MODULE_TABS: readonly IslandModuleTabDef[] = [
  { id: "agents", label: "Agents" },
];

const PILL_HEIGHT = 34;
const PILL_RADIUS = 17;
const ALERT_WIDTH = 540;
const EXPANDED_WIDTH = 760;
const EXPANDED_RADIUS = 24;
const MIN_PILL_WIDTH = 166;
const PILL_BREATHING_EXTRA_PX = 20;
const MAX_PILL_WIDTH = 360;
const MAX_EXPANDED_HEIGHT = 540;
const SHADOW_BASE_W = 880;
const SHADOW_BASE_H = 520;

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
  const [selectedSessionId, setSelectedSessionId] = useState<string | null>(null);
  const [isNewChatDraft, setIsNewChatDraft] = useState(true);
  const [selectedWorkspacePath, setSelectedWorkspacePath] = useState("");
  const [addedWorkspacePaths, setAddedWorkspacePaths] = useState<string[]>([]);
  const [projectMenuOpen, setProjectMenuOpen] = useState(false);
  const [projectMenuPosition, setProjectMenuPosition] = useState<{
    top: number;
    left: number;
    maxHeight: number;
  } | null>(null);
  const projectSwitcherRef = useRef<HTMLDivElement | null>(null);
  const projectMenuRef = useRef<HTMLDivElement | null>(null);
  const [recentProjectPaths, setRecentProjectPaths] = useState<string[]>(getRecentProjectPaths);
  const [hiddenProjectPaths, setHiddenProjectPaths] = useState<string[]>(() => {
    try {
      return JSON.parse(localStorage.getItem("nova_hidden_project_tabs") || "[]");
    } catch {
      return [];
    }
  });
  const [hiddenChatIds, setHiddenChatIds] = useState<string[]>(() => {
    try {
      return JSON.parse(localStorage.getItem("nova_hidden_chat_tabs") || "[]");
    } catch {
      return [];
    }
  });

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
  const topbarRef = useRef<HTMLDivElement | null>(null);
  const islandBodyRef = useRef<HTMLDivElement | null>(null);
  const pillLayerRef = useRef<HTMLDivElement | null>(null);
  const pillMeasureRef = useRef<HTMLDivElement | null>(null);
  const pillSizerRef = useRef<HTMLDivElement | null>(null);
  const closedStatusRef = useRef<HTMLDivElement | null>(null);
  const expandedLayerRef = useRef<HTMLDivElement | null>(null);
  const expandedMeasureRef = useRef<HTMLDivElement | null>(null);

  const pillNovaActiveRef = useRef<boolean>(!embeddedPreview);
  const pillNovaWakeRef = useRef<(() => void) | null>(null);
  const expNovaActiveRef = useRef<boolean>(embeddedPreview);
  const expNovaWakeRef = useRef<(() => void) | null>(null);
  const isMorphingRef = useRef<boolean>(false);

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

  soundEnabledRef.current = settings.soundEnabled;
  pendingCountRef.current = totalUrgentCount;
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
          !hiddenChatIdSet.has(s.conversationId) &&
          (!s.cliConversationId || !hiddenChatIdSet.has(s.cliConversationId)) &&
          !hiddenProjectSet.has(s.workspacePath.toLowerCase())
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

  const novaState: NovaState =
    totalUrgentCount > 0
      ? "alert"
      : activeAgentCount > 0 || activeAppSession
        ? "active"
        : "idle";

  const liveClosedStatus = useMemo(() => {
    if (pendingQuestions.length > 0) {
      return {
        cls: "closed-alert-text",
        text: `${pendingQuestions.length} question waiting`,
      };
    }
    if (pendingApprovals.length > 0) {
      return {
        cls: "closed-alert-text",
        text: `${pendingApprovals.length} approval waiting`,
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
          live.activeTool.length > 30 ? `${live.activeTool.slice(0, 30)}…` : live.activeTool;
      }
      return { cls: "closed-active-text", text: label };
    }
    if (activeAppSession) {
      const rawDetail =
        activeAppSession.activeTool ||
        activeAppSession.workspaceName ||
        "Running…";
      const clipped = rawDetail.length > 24 ? `${rawDetail.slice(0, 24)}…` : rawDetail;
      return { cls: "closed-active-text", text: `App · ${clipped}` };
    }
    return { cls: "closed-idle-text", text: "NOVA Ready" };
  }, [
    activeAgentCount,
    activeAppSession,
    visibleCliSessions,
    pendingApprovals.length,
    pendingQuestions.length,
  ]);

  const [displayedClosedStatus, setDisplayedClosedStatus] = useState(liveClosedStatus);
  const [pillAwaitingExpand, setPillAwaitingExpand] = useState(false);
  const [pillTextAnimSeq, setPillTextAnimSeq] = useState(0);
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
    if (pendingCountRef.current > 0) {
      const alpha = 0.58 + eased * 0.34;
      shell.style.borderColor = `rgba(251, 191, 36, ${alpha.toFixed(3)})`;
    } else {
      const rCh = Math.round(255 - eased * 32);
      const gCh = Math.round(255 - eased * 42);
      const alpha = 0.13 + eased * 0.23;
      shell.style.borderColor = `rgba(${rCh}, ${gCh}, 255, ${alpha.toFixed(3)})`;
    }
  }, [embeddedPreview]);

  const applyFrameStyles = useCallback(
    (stillMoving = false) => {
      const shell = shellRef.current;
      const pillLayer = pillLayerRef.current;
      const expandedLayer = expandedLayerRef.current;
      if (!shell || !pillLayer || !expandedLayer) return;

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
      const pw = clamp((w - basePillW) / spanW, 0, 1);
      const ph = clamp((h - PILL_HEIGHT) / spanH, 0, 1);
      const isOpening = expandedRef.current;
      const p = isOpening ? pw : Math.min(pw, ph);
      const { rx: shellX, ry: shellY } = computeZoneRect(w);
      const wakeScale = 1;

      shell.style.width = `${w.toFixed(2)}px`;
      shell.style.height = `${h.toFixed(2)}px`;
      shell.style.borderRadius = `${r.toFixed(2)}px`;
      if (shell.style.opacity) shell.style.opacity = "";
      if (shell.style.pointerEvents) shell.style.pointerEvents = "";
      applyProximityBorder();
      if (!embeddedPreview) {
        shell.style.transform =
          wakeScale > 1.0005
            ? `translate3d(${shellX.toFixed(2)}px, ${shellY.toFixed(2)}px, 0) scale3d(${wakeScale.toFixed(4)}, ${wakeScale.toFixed(4)}, 1)`
            : `translate3d(${shellX.toFixed(2)}px, ${shellY.toFixed(2)}px, 0)`;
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
        const shX = shellX - 18;
        const shY = shellY - 8;
        const shAlpha = 0.56 + 0.44 * p;
        shadowRef.current.style.opacity = shAlpha.toFixed(3);
        shadowRef.current.style.transform = `translate3d(${shX.toFixed(2)}px, ${shY.toFixed(
          2
        )}px, 0) scale3d(${sx.toFixed(4)}, ${sy.toFixed(4)}, 1)`;
      }

      const pillFadeWindow = isOpening ? 0.24 : 0.38;
      const rawPillAlpha = clamp(1 - p / pillFadeWindow, 0, 1);
      const pillAlpha = rawPillAlpha * rawPillAlpha * (3 - 2 * rawPillAlpha);
      if (pillAlpha <= 0.002) {
        if (isOpening) pillNovaActiveRef.current = false;
        pillLayer.style.opacity = "0";
        pillLayer.style.visibility = "visible";
        pillLayer.style.pointerEvents = "none";
      } else {
        const isFoldedWidthMorph = !isOpening && h <= PILL_HEIGHT + 0.5;
        const activePillBoxW = isFoldedWidthMorph ? w : basePillW;
        const innerPillW = Math.max(0, activePillBoxW - 2);
        const pillScale = isOpening ? 1 + (1 - pillAlpha) * 0.025 : 0.97 + pillAlpha * 0.03;
        const pillX = isFoldedWidthMorph ? 0 : (w - 2 - innerPillW) * 0.5;
        const pillSlideY = (1 - pillAlpha) * 2.5;
        pillLayer.style.width = `${innerPillW.toFixed(2)}px`;
        pillLayer.style.visibility = "visible";
        pillLayer.style.opacity = pillAlpha.toFixed(4);
        pillLayer.style.pointerEvents = !isOpening && p < 0.22 ? "auto" : "none";
        pillLayer.style.transform = `translate3d(${pillX.toFixed(2)}px, ${pillSlideY.toFixed(
          2
        )}px, 0) scale3d(${pillScale.toFixed(4)}, ${pillScale.toFixed(4)}, 1)`;
      }

      const rawExpAlpha = isOpening
        ? clamp((p - 0.14) / 0.78, 0, 1)
        : clamp((p - 0.48) / 0.52, 0, 1);
      const expAlpha = isOpening
        ? revealCurve(rawExpAlpha)
        : rawExpAlpha * rawExpAlpha * (3 - 2 * rawExpAlpha);

      if (isOpening) {
        const headerProgress = revealCurve(clamp((p - 0.04) / 0.42, 0, 1));
        const contentProgress = revealCurve(clamp((p - 0.24) / 0.62, 0, 1));
        if (topbarRef.current) {
          topbarRef.current.style.opacity = headerProgress.toFixed(4);
          topbarRef.current.style.transform = `translate3d(0, ${((1 - headerProgress) * -4).toFixed(2)}px, 0)`;
        }
        if (islandBodyRef.current) {
          islandBodyRef.current.style.opacity = contentProgress.toFixed(4);
          islandBodyRef.current.style.transform = `translate3d(0, ${((1 - contentProgress) * 5).toFixed(2)}px, 0)`;
        }
      } else {
        if (topbarRef.current && topbarRef.current.style.opacity !== "1") {
          topbarRef.current.style.opacity = "1";
          topbarRef.current.style.transform = "translate3d(0, 0, 0)";
        }
        if (islandBodyRef.current && islandBodyRef.current.style.opacity !== "1") {
          islandBodyRef.current.style.opacity = "1";
          islandBodyRef.current.style.transform = "translate3d(0, 0, 0)";
        }
      }

      if (expAlpha <= 0.002) {
        expandedLayer.style.visibility = "visible";
        expandedLayer.style.opacity = "0";
        expandedLayer.style.pointerEvents = "none";
      } else {
        const expScale = isOpening ? 0.968 + 0.032 * expAlpha : 0.945 + 0.055 * expAlpha;
        const expShiftY = (1 - expAlpha) * -6;
        const expX = (w - targetExpW) * 0.5;

        expandedLayer.style.visibility = "visible";
        expandedLayer.style.opacity = expAlpha.toFixed(4);
        expandedLayer.style.pointerEvents = isOpening && p > 0.52 ? "auto" : "none";
        expandedLayer.style.transform = `translate3d(${expX.toFixed(2)}px, ${expShiftY.toFixed(
          2
        )}px, 0) scale3d(${expScale.toFixed(4)}, ${expScale.toFixed(4)}, 1)`;
      }

      if (!embeddedPreview && !stillMoving) {
        const settleW = isOpening ? targetExpW : basePillW;
        const settleH = isOpening ? targetExpH : PILL_HEIGHT;
        const { rx: sRx, ry: sRy } = computeZoneRect(settleW);
        pushHitRectIfNeeded(sRx, sRy, settleW, settleH, true);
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
        shellRef.current?.classList.remove("is-morphing");
        pillNovaActiveRef.current = !expandedRef.current;
        expNovaActiveRef.current = expandedRef.current;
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
        widthTrackRef.current.jump(targetW);
        heightTrackRef.current.jump(targetH);
        radiusTrackRef.current.jump(targetR);
        applyFrameStyles(false);
        return;
      }

      const wResponse = isExp ? 0.24 : ISLAND_CLOSE_RESPONSE;
      const hResponse = isExp ? ISLAND_OPEN_RESPONSE : ISLAND_CLOSE_RESPONSE;
      const rResponse = isExp ? 0.27 : ISLAND_CLOSE_RESPONSE;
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
      pillHoveredRef.current = false;
      proximityRef.current = 1;
      expNovaActiveRef.current = true;
      expNovaWakeRef.current?.();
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
      if (!opts?.force && pendingCountRef.current > 0) {
        return;
      }

      const wasOpen = expandedRef.current;
      openedByUrgentRef.current = false;
      openedForAlertOnlyRef.current = false;
      suppressCollapseUntilMainReturnRef.current = false;
      setProjectMenuOpen(false);
      expandedRef.current = false;
      pillHoveredRef.current = false;
      proximityRef.current = 0;
      expNovaActiveRef.current = false;
      pillNovaActiveRef.current = true;
      pillNovaWakeRef.current?.();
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
    const onPopoverSelect = (event: Event) => {
      if (!expandedRef.current) return;
      const detail = (event as CustomEvent<IslandPopoverSelectDetail>).detail;
      const mainRect = getSettledMainIslandRect();
      const shouldSuppress = resolvePopoverSelectCollapseLock(
        detail?.clientX ?? -1,
        detail?.clientY ?? -1,
        lastPointerPosRef.current,
        mainRect
      );
      suppressCollapseUntilMainReturnRef.current = shouldSuppress;
      if (shouldSuppress) {
        if (foldTimerRef.current) {
          window.clearTimeout(foldTimerRef.current);
          foldTimerRef.current = null;
        }
      } else {
        pointerInsideRef.current = true;
      }
    };
    window.addEventListener(ISLAND_POPOVER_SELECT_EVENT, onPopoverSelect);
    return () => window.removeEventListener(ISLAND_POPOVER_SELECT_EVENT, onPopoverSelect);
  }, [getSettledMainIslandRect]);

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

    if (pendingCountRef.current > 0) return;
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
        keepOpenAfterSendUntilRef.current = Math.max(
          keepOpenAfterSendUntilRef.current,
          Date.now() + 900
        );
        if (!pointerInsideRef.current) leaveHover();
      }),
    [leaveHover]
  );

  useEffect(() => {
    if (embeddedPreview) return;
    warmNovaAudio(settings.soundEnabled);
  }, [embeddedPreview, settings.soundEnabled]);

  const enterSupernovaSingularity = useCallback(() => {
    supernovaActiveRef.current = true;
    pushHitRectIfNeeded(0, 0, 0, 0, true);
    if (shellRef.current) {
      shellRef.current.style.width = `${PILL_HEIGHT}px`;
      shellRef.current.style.height = `${PILL_HEIGHT}px`;
      shellRef.current.style.borderRadius = `${PILL_RADIUS}px`;
      shellRef.current.style.backgroundColor = "rgba(14, 14, 17, 0)";
      shellRef.current.style.borderColor = "rgba(255, 255, 255, 0)";
      shellRef.current.style.overflow = "visible";
      shellRef.current.style.pointerEvents = "none";
    }
    if (shadowRef.current) shadowRef.current.style.opacity = "0";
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
    const finishedNova = pillMeasureRef.current?.querySelector(
      ".nova-pill-orb-slot > canvas"
    ) as HTMLElement | null;
    if (finishedNova) {
      finishedNova.style.transform = "";
      finishedNova.style.transformOrigin = "";
    }
    if (!expandedRef.current) {
      widthTrackRef.current.jump(pillWidthRef.current);
      heightTrackRef.current.jump(PILL_HEIGHT);
      radiusTrackRef.current.jump(PILL_RADIUS);
      pillNovaActiveRef.current = true;
      pillNovaWakeRef.current?.();
    }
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
    const textChanged =
      liveClosedStatus.text !== displayedClosedStatus.text ||
      liveClosedStatus.cls !== displayedClosedStatus.cls;

    const shouldExpandIslandFirst =
      textChanged &&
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
      if (textChanged) {
        setDisplayedClosedStatus(liveClosedStatus);
        setPillAwaitingExpand(false);
        if (!supernovaActiveRef.current) {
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
    };
  }, []);

  useLayoutEffect(() => {
    const expLayer = expandedLayerRef.current;
    const expEl = expandedMeasureRef.current;
    const targetExpW = getMaxExpandedWidth();
    if (expLayer) {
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
        topbarRef.current.style.transform = "translate3d(0, 0, 0)";
      }
      if (islandBodyRef.current) {
        islandBodyRef.current.style.opacity = "1";
        islandBodyRef.current.style.transform = "translate3d(0, 0, 0)";
      }
      if (!embeddedPreview) {
        const { rx, ry } = computeZoneRect(targetExpW);
        pushHitRectIfNeeded(rx, ry, targetExpW, expandedHeightRef.current, true);
      }
      retargetGeometry();
    }
  }, [
    computeZoneRect,
    embeddedPreview,
    getMaxExpandedWidth,
    islandMode,
    pushHitRectIfNeeded,
    retargetGeometry,
  ]);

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
    ...cliSessions.map((session) => session.workspacePath),
    ...recentProjectPaths,
    ...addedWorkspacePaths,
  ].reduce<string[]>((unique, path) => {
    if (path && !unique.some((existing) => existing.toLowerCase() === path.toLowerCase())) {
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
  const workspaceSessions = visibleCliSessions.filter(
    (session) =>
      session.workspacePath.toLowerCase() === activeWorkspacePath.toLowerCase()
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

  useLayoutEffect(() => {
    if (!projectMenuOpen) {
      setProjectMenuPosition(null);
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
    if (!projectMenuOpen || !projectMenuPosition) return;
    const notify = () => window.dispatchEvent(new Event(ISLAND_HOVER_REGION_EVENT));
    notify();
    const el = projectMenuRef.current;
    const ro = el && typeof ResizeObserver !== "undefined" ? new ResizeObserver(notify) : null;
    if (el && ro) ro.observe(el);
    return () => {
      ro?.disconnect();
      notify();
    };
  }, [projectMenuOpen, projectMenuPosition]);

  useEffect(() => {
    if (!projectMenuOpen) return;
    const closeOnOutsidePointer = (event: PointerEvent) => {
      if (
        !projectSwitcherRef.current?.contains(event.target as Node) &&
        !projectMenuRef.current?.contains(event.target as Node)
      ) {
        setProjectMenuOpen(false);
      }
    };
    const closeOnEscape = (event: KeyboardEvent) => {
      if (event.key === "Escape") setProjectMenuOpen(false);
    };
    document.addEventListener("pointerdown", closeOnOutsidePointer);
    document.addEventListener("keydown", closeOnEscape);
    return () => {
      document.removeEventListener("pointerdown", closeOnOutsidePointer);
      document.removeEventListener("keydown", closeOnEscape);
    };
  }, [projectMenuOpen]);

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
    setRecentProjectPaths(rememberRecentProjectPath(workspacePath));
    setHiddenProjectPaths((hidden) => {
      const next = hidden.filter((path) => path.toLowerCase() !== workspacePath.toLowerCase());
      try {
        localStorage.setItem("nova_hidden_project_tabs", JSON.stringify(next));
      } catch {}
      return next;
    });
    setSelectedWorkspacePath(workspacePath);
    setProjectMenuOpen(false);
    setAddedWorkspacePaths((paths) =>
      paths.some((path) => path.toLowerCase() === workspacePath.toLowerCase())
        ? paths
        : [...paths, workspacePath]
    );
    setSelectedSessionId(null);
    setIsNewChatDraft(true);
  };

  const closeProjectTab = (workspacePath: string) => {
    setProjectMenuOpen(false);
    // Stop any running CLI chats in the closed workspace so they don't keep NOVA active in the background
    for (const s of cliSessions) {
      if (
        s.workspacePath.toLowerCase() === workspacePath.toLowerCase() &&
        (s.status === "active" || s.status === "waiting_approval")
      ) {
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
    try {
      localStorage.setItem("nova_hidden_project_tabs", JSON.stringify(nextHidden));
    } catch {}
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

  const closeChatTab = (conversationId: string) => {
    const targetSession = cliSessions.find(
      (s) => s.conversationId === conversationId || s.cliConversationId === conversationId
    );
    if (
      targetSession &&
      (targetSession.status === "active" || targetSession.status === "waiting_approval")
    ) {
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
    try {
      localStorage.setItem("nova_hidden_chat_tabs", JSON.stringify(nextHidden));
    } catch {}
    if (selectedSessionId === conversationId) {
      const nextSession = workspaceSessions.find(
        (session) => session.conversationId !== conversationId
      );
      setSelectedSessionId(nextSession?.conversationId ?? null);
      setIsNewChatDraft(false);
    }
  };

  const handleResumePastSession = (resumed: AgentSession) => {
    const resumedWorkspace = resumed.workspacePath?.trim();
    if (resumedWorkspace) {
      setRecentProjectPaths(rememberRecentProjectPath(resumedWorkspace));
      setHiddenProjectPaths((hidden) => {
        const next = hidden.filter(
          (path) => path.toLowerCase() !== resumedWorkspace.toLowerCase()
        );
        try {
          localStorage.setItem("nova_hidden_project_tabs", JSON.stringify(next));
        } catch {}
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
              shell.style.backgroundColor = "rgba(14, 14, 17, 0)";
              shell.style.borderColor = "rgba(255, 255, 255, 0)";
            } else {
              const restBorder =
                novaState === "alert"
                  ? `rgba(251, 191, 36, ${(0.58 * shellReveal).toFixed(3)})`
                  : `rgba(255, 255, 255, ${(0.13 * shellReveal).toFixed(3)})`;
              shell.style.backgroundColor = `rgba(14, 14, 17, ${shellReveal.toFixed(3)})`;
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
            pillLayer.style.width = `${innerPillW.toFixed(2)}px`;

            const novaEl = pillMeasure.querySelector(
              ".nova-pill-orb-slot > canvas"
            ) as HTMLElement | null;
            if (elapsed < 0.86) {
              pillLayer.style.opacity = "0";
              pillLayer.style.visibility = "hidden";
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
              pillNovaActiveRef.current = true;
              pillNovaWakeRef.current?.();

              const heroSize = 94 * popScale;
              const curSize = heroSize + (22 - heroSize) * eDock;
              const novaScale = Math.max(0.05, curSize / 96);

              // Natural Nova center inside the 1px-bordered 34px pill when pillLayer transform is 0,0:
              // x = curShellX + 1 (border) + 7 (padding-left) + 11 (22px slot / 2) = curShellX + 19
              // y = pillY + 1 (border) + 16 (32px inner height / 2) = pillY + 17 (= pillY + pillH * 0.5)
              const naturalNovaX = curShellX + 19;
              const naturalNovaY = pillY + pillH * 0.5;
              const targetDockX = centerX + (naturalNovaX - centerX) * eUnfurl;
              const targetDockY = naturalNovaY;
              const centerPxX = centerX + (targetDockX - centerX) * eDock;
              const centerPxY = heroY + bobY + (targetDockY - (heroY + bobY)) * eDock;

              const tx = centerPxX - naturalNovaX;
              const ty = centerPxY - naturalNovaY;

              pillLayer.style.visibility = "visible";
              pillLayer.style.opacity = "1";
              pillLayer.style.pointerEvents = "none";
              pillLayer.style.transform = `translate3d(${tx.toFixed(2)}px, ${ty.toFixed(2)}px, 0)`;

              if (novaEl) {
                novaEl.style.transformOrigin = "50% 50%";
                novaEl.style.transform = `scale(${novaScale.toFixed(4)})`;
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
        onMouseDownCapture={(e) => {
          const el = e.target as HTMLElement | null;
          if (el?.closest("input, textarea, select, [contenteditable='true']")) {
            void novaApi.focusIslandWindow();
          }
        }}
      >
        {/* LAYER A: COMPACT FOLDED PILL */}
        <div ref={pillLayerRef} className="nova-pill-layer" aria-hidden={embeddedPreview}>
          <div ref={pillSizerRef} className="nova-pill-measure nova-pill-sizer" aria-hidden="true">
            <div className="nova-pill-orb-slot" />
            <div className="nova-closed-status">
              <span className={`nova-closed-label ${liveClosedStatus.cls}`}>
                {liveClosedStatus.text}
              </span>
              <span className={`nova-pill-waveform state-${novaState}`}>
                <i />
                <i />
                <i />
                <i />
              </span>
            </div>
          </div>

          <div ref={pillMeasureRef} className="nova-pill-measure">
            <div className="nova-pill-orb-slot">
              <Nova
                state={novaState}
                size={supernovaIntro.active ? 96 : 22}
                renderScale={2}
                soundEnabled={settings.soundEnabled}
                activeRef={pillNovaActiveRef}
                wakeRef={pillNovaWakeRef}
                morphingRef={isMorphingRef}
                introPoseRef={introNovaPoseRef}
              />
            </div>
            <div ref={closedStatusRef} className="nova-closed-status">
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
                {displayedClosedStatus.text}
              </span>
              <span className={`nova-pill-waveform state-${novaState}`} aria-hidden="true">
                <i />
                <i />
                <i />
                <i />
              </span>
            </div>
          </div>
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
                soundEnabled={settings.soundEnabled}
                topbarRef={topbarRef}
                bodyRef={islandBodyRef}
                novaActiveRef={expNovaActiveRef}
                novaWakeRef={expNovaWakeRef}
                morphingRef={isMorphingRef}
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
                <div className="nova-brand-cluster">
                  <Nova
                    state={novaState}
                    size={24}
                    renderScale={2}
                    soundEnabled={settings.soundEnabled}
                    activeRef={expNovaActiveRef}
                    wakeRef={expNovaWakeRef}
                    morphingRef={isMorphingRef}
                  />
                </div>

                <div
                  className="nova-island-module-tabs"
                  role="tablist"
                  aria-label="NOVA modules"
                >
                  {ISLAND_MODULE_TABS.map((tab) => {
                    const isActive = activeModuleTab === tab.id;
                    return (
                      <button
                        key={tab.id}
                        type="button"
                        role="tab"
                        id={`island-module-tab-${tab.id}`}
                        aria-selected={isActive}
                        aria-controls={`island-module-panel-${tab.id}`}
                        className={`nova-island-module-tab ${isActive ? "is-active" : ""}`}
                        onClick={() => setActiveModuleTab(tab.id)}
                      >
                        <Cpu size={13} />
                        <span>{tab.label}</span>
                        {tab.id === "agents" && activeAgentCount > 0 && (
                          <span className="nova-module-tab-badge">{activeAgentCount}</span>
                        )}
                      </button>
                    );
                  })}
                </div>
              </div>

              <div className="nova-header-controls">
                {totalUrgentCount > 0 && (
                  <button
                    type="button"
                    className="nova-alert-return-btn"
                    title="View pending notification"
                    onClick={(e) => {
                      e.stopPropagation();
                      islandModeRef.current = "alert";
                      setIslandMode("alert");
                    }}
                  >
                    <BellRing size={12} />
                    <span>
                      {totalUrgentCount} {totalUrgentCount === 1 ? "alert" : "alerts"}
                    </span>
                  </button>
                )}

                {!embeddedPreview && (
                  <button
                    type="button"
                    className="nova-icon-btn"
                    title="NOVA Settings"
                    aria-label="Open NOVA Settings"
                    onClick={() => novaApi.openHubWindow()}
                  >
                    <Settings size={14} />
                  </button>
                )}

                <button
                  type="button"
                  className="nova-icon-btn"
                  title="Fold Island"
                  aria-label="Fold Island"
                  onClick={(e) => {
                    e.stopPropagation();
                    closeIsland({ force: true });
                  }}
                >
                  <X size={15} />
                </button>
              </div>
            </div>

            <div ref={islandBodyRef} className="nova-island-body">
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
                                onClick={() => setProjectMenuOpen((open) => !open)}
                                title={activeWorkspacePath}
                              >
                                <FolderGit2 size={12} />
                                <span>
                                  {snapshot.recentWorkspaces?.find(
                                    (workspace) =>
                                      workspace.path.toLowerCase() ===
                                      activeWorkspacePath.toLowerCase()
                                  )?.name ||
                                    sessions.find(
                                      (session) =>
                                        session.workspacePath.toLowerCase() ===
                                        activeWorkspacePath.toLowerCase()
                                    )?.workspaceName ||
                                    activeWorkspacePath.split(/[\\/]/).filter(Boolean).pop() ||
                                    activeWorkspacePath}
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
                                    const label =
                                      snapshot.recentWorkspaces?.find(
                                        (workspace) =>
                                          workspace.path.toLowerCase() === path.toLowerCase()
                                      )?.name ||
                                      sessions.find(
                                        (session) =>
                                          session.workspacePath.toLowerCase() === path.toLowerCase()
                                      )?.workspaceName ||
                                      path.split(/[\\/]/).filter(Boolean).pop() ||
                                      path;
                                    const selected =
                                      activeWorkspacePath.toLowerCase() === path.toLowerCase();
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
                                          className="nova-project-menu-close"
                                          aria-label={`Close ${label} project tab`}
                                          title="Close project tab"
                                          onClick={(e) => {
                                            notifyIslandPopoverSelect(e);
                                            closeProjectTab(path);
                                          }}
                                        >
                                          <X size={11} />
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
                          </div>
                          <span className="nova-unified-divider" aria-hidden="true" />
                          <div
                            className="nova-chat-tabs nova-unified-chat-tabs"
                            aria-label="Chats in project"
                          >
                            {workspaceSessions.map((session, index) => {
                              const agentDesc = getAgentDescriptor(
                                snapshot,
                                session.runtimeProvider ?? "agy"
                              );
                              const tabTitle =
                                session.customTitle?.trim() ||
                                session.lastUserInput?.trim() ||
                                `Chat ${index + 1}`;
                              return (
                                <div
                                  key={session.conversationId}
                                  className={`nova-chat-tab ${selectedSession?.conversationId === session.conversationId ? "selected" : ""}`}
                                  title={tabTitle || session.workspacePath}
                                >
                                  <button
                                    type="button"
                                    className="nova-chat-tab-main"
                                    onClick={() => {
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
                            {isNewChatDraft && (
                              <div className="nova-chat-tab selected">
                                <button
                                  type="button"
                                  className="nova-chat-tab-main"
                                  onClick={() => setIsNewChatDraft(true)}
                                >
                                  <span>New chat</span>
                                </button>
                                <button
                                  type="button"
                                  className="nova-tab-close"
                                  aria-label="Close new chat tab"
                                  title="Close chat tab"
                                  onClick={() => {
                                    setIsNewChatDraft(false);
                                    setSelectedSessionId(null);
                                  }}
                                >
                                  <X size={10} />
                                </button>
                              </div>
                            )}
                            <button
                              type="button"
                              className="nova-chat-add nova-chat-add-icon"
                              aria-label="New chat"
                              title="New chat"
                              onClick={() => {
                                setSelectedSessionId(null);
                                setIsNewChatDraft(true);
                              }}
                            >
                              <Plus size={14} />
                            </button>
                          </div>
                        </div>

                        <div className="nova-context-actions">
                          <PastCliHistoryPopover
                            workspacePath={activeWorkspacePath}
                            align="right"
                            onSelectSession={handleResumePastSession}
                          />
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

                      {selectedSession ? (
                        <>
                          <div className="nova-session-detail nova-session-transcript-panel">
                            <SessionTelemetryView session={selectedSession} compact />
                          </div>
                          <div className="nova-session-composer-dock">
                            <SessionCockpit
                              snapshot={snapshot}
                              session={selectedSession}
                              compact
                              onRequestNewChat={() => {
                                setSelectedSessionId(null);
                                setIsNewChatDraft(true);
                              }}
                            />
                          </div>
                        </>
                      ) : isNewChatDraft ? (
                        <div className="nova-session-composer-dock nova-session-composer-dock-empty">
                          <NewRunBar
                            snapshot={snapshot}
                            workspacePath={activeWorkspacePath}
                            onStarted={() => {
                              keepOpenAfterSendUntilRef.current = Date.now() + 1200;
                              setIsNewChatDraft(false);
                            }}
                          />
                        </div>
                      ) : (
                        <div className="nova-session-detail nova-new-chat-detail">
                          <div className="nova-new-chat-empty">
                            <FolderGit2 size={18} />
                            <span>No chat tab open</span>
                            <div className="nova-empty-chat-actions">
                              <button
                                type="button"
                                className="nova-btn nova-btn-ghost nova-btn-xs"
                                onClick={() => setIsNewChatDraft(true)}
                              >
                                <Plus size={12} /> New chat
                              </button>
                              <PastCliHistoryPopover
                                workspacePath={activeWorkspacePath}
                                label="Past chats"
                                onSelectSession={handleResumePastSession}
                              />
                            </div>
                          </div>
                        </div>
                      )}
                    </div>
                  )}
                </div>
              )}
            </div>
              </>
            )}
          </div>
        </div>
      </div>
    </div>
  );
};
