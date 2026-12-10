import React, { useCallback, useEffect, useMemo, useRef, useState } from "react";
import type { CalendarItem, NovaSettings, NovaSnapshot } from "../../types";
import { NOVA_DEV_EVENT } from "../../lib/novaClient";
import { formatIdleDateTime } from "../../lib/pillIndicator";
import {
  AgentCompletionNotification,
  buildNotificationFeed,
  CalendarNotificationItem,
  computeCalendarNotifications,
  DevEventNotification,
  FocusCompletionNotification,
} from "../../lib/notifications";
import { playNovaCue } from "../../lib/soundEngine";

export function useIslandNotifications(params: {
  settings: NovaSettings;
  calendarItems: CalendarItem[];
  calendarHydrated: boolean;
  commitCalendarItems: (updater: (prev: CalendarItem[]) => CalendarItem[]) => void;
  pendingQuestions: NonNullable<NovaSnapshot["pendingQuestions"]>;
  pendingApprovals: NovaSnapshot["pendingApprovals"];
  suppressFullscreenRef: React.RefObject<boolean>;
  supernovaActiveRef: React.RefObject<boolean>;
  soundEnabledRef: React.RefObject<boolean>;
}) {
  const {
    settings,
    calendarItems,
    calendarHydrated,
    commitCalendarItems,
    pendingQuestions,
    pendingApprovals,
    suppressFullscreenRef,
    supernovaActiveRef,
    soundEnabledRef,
  } = params;

  const use12HourTime = settings.timeFormat === "12h";
  const [idleClockText, setIdleClockText] = useState<string>(() =>
    formatIdleDateTime(new Date(), use12HourTime)
  );
  const [nowTickMs, setNowTickMs] = useState<number>(() => Date.now());
  const [dismissedCalNotiIds, setDismissedCalNotiIds] = useState<string[]>([]);
  const [snoozedCalNotiUntil, setSnoozedCalNotiUntil] = useState<Record<string, number>>({});
  const [agentCompletionNotis, setAgentCompletionNotis] = useState<AgentCompletionNotification[]>(
    []
  );
  const [focusCompletionNotis, setFocusCompletionNotis] = useState<FocusCompletionNotification[]>(
    []
  );
  const [devEventNotis, setDevEventNotis] = useState<DevEventNotification[]>([]);
  const seenCalNotiIdsRef = useRef<Set<string>>(new Set());
  const postHydrationSeededRef = useRef<boolean>(false);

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
  }, [soundEnabledRef]);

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
  }, [
    calendarHydrated,
    calendarNotifications,
    soundEnabledRef,
    supernovaActiveRef,
    suppressFullscreenRef,
  ]);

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

  return {
    use12HourTime,
    idleClockText,
    nowTickMs,
    notificationFeed,
    agentCompletionNotis,
    setAgentCompletionNotis,
    focusCompletionNotis,
    setFocusCompletionNotis,
    setDevEventNotis,
    handleMarkCalendarNotiDone,
    handleSnoozeCalendarNoti,
    handleDismissCalendarNoti,
    handleClearAllNotifications,
  };
}
