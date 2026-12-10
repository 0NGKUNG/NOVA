import React, { useCallback, useEffect, useMemo, useRef, useState } from "react";
import type { CalendarItem, NovaSettings } from "../../types";
import { novaApi } from "../../lib/novaClient";
import { loadCachedCalendarItems, saveCachedCalendarItems } from "../../lib/calendarStore";
import {
  completeFocusBlock,
  FocusTimerState,
  formatLocalDayKey,
  getFocusPhaseTitle,
  getPhaseDurationSec,
  loadFocusState,
  normalizeFocusDurations,
  resolveFocusRemainingSec,
  saveFocusState,
} from "../../lib/focusStore";
import type { FocusCompletionNotification } from "../../lib/notifications";
import { playNovaCue } from "../../lib/soundEngine";
import type { IslandSurfaceMode } from "./islandHelpers";

export function useIslandCalendarAndFocus(params: {
  settings: NovaSettings;
  expandedRef: React.RefObject<boolean>;
  islandModeRef: React.RefObject<IslandSurfaceMode>;
  focusPopoverOpenRef: React.RefObject<boolean>;
  suppressFullscreenRef: React.RefObject<boolean>;
  supernovaActiveRef: React.RefObject<boolean>;
  soundEnabledRef: React.RefObject<boolean>;
  onFocusCompleted: (noti: FocusCompletionNotification) => void;
}) {
  const {
    settings,
    expandedRef,
    islandModeRef,
    focusPopoverOpenRef,
    suppressFullscreenRef,
    supernovaActiveRef,
    soundEnabledRef,
    onFocusCompleted,
  } = params;

  const [calendarItems, setCalendarItems] = useState<CalendarItem[]>(() =>
    loadCachedCalendarItems()
  );
  const [calendarHydrated, setCalendarHydrated] = useState(false);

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
  const onFocusCompletedRef = useRef(onFocusCompleted);
  onFocusCompletedRef.current = onFocusCompleted;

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
      .catch(() => {})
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
      onFocusCompletedRef.current({
        id: `focus_done:${focusTickMs}`,
        kind: "focus_done",
        phase: completedPhase,
        title: doneTitle,
        summary,
        timestampMs: focusTickMs,
      });
    }
  }, [
    expandedRef,
    focusDurations,
    focusPopoverOpenRef,
    focusState,
    focusTickMs,
    islandModeRef,
    soundEnabledRef,
    supernovaActiveRef,
    suppressFullscreenRef,
  ]);

  return {
    calendarItems,
    calendarHydrated,
    commitCalendarItems,
    focusDurations,
    focusState,
    setFocusState,
    focusTickMs,
    setFocusTickMs,
  };
}
