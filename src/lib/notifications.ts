import type {
  CalendarItem,
  CalendarWeekStart,
  PendingApproval,
  PendingQuestion,
} from "../types";
import {
  CALENDAR_COLORS,
  extractNoteUrl,
  formatLocalDateKey,
  getOccurrencesForDate,
  parseClockTime,
  parseDateKey,
  stepDateKey,
} from "./calendarStore";

export type NovaNotificationKind =
  | "approval"
  | "question"
  | "calendar"
  | "focus_done"
  | "agent_done"
  | "dev_event";

export interface DevEventNotification {
  id: string;
  kind: "dev_event";
  tone: "ok" | "error" | "info";
  title: string;
  summary: string;
  workspacePath?: string;
  actionLabel?: string | null;
  actionPrompt?: string | null;
  timestampMs: number;
}

export interface FocusCompletionNotification {
  id: string;
  kind: "focus_done";
  phase: "focus" | "short_break" | "long_break";
  title: string;
  summary: string;
  timestampMs: number;
}

export interface CalendarNotificationItem {
  id: string;
  kind: "calendar";
  itemId: string;
  dateKey: string;
  doneKey: string;
  slotIdx: number;
  title: string;
  color: string;
  start: string;
  end: string;
  note: string;
  url: string | null;
  tag: string | null;
  isRep: boolean;
  minutesUntilStart: number;
  status: "upcoming" | "now";
  startMs: number;
  endMs: number;
}

export interface AgentCompletionNotification {
  id: string;
  kind: "agent_done";
  conversationId: string;
  workspacePath: string;
  workspaceName: string;
  title: string;
  summary: string;
  completedAt: string;
  timestampMs: number;
}

export type NovaNotificationEntry =
  | {
      id: string;
      kind: "question";
      question: PendingQuestion;
    }
  | {
      id: string;
      kind: "approval";
      approval: PendingApproval;
    }
  | CalendarNotificationItem
  | FocusCompletionNotification
  | AgentCompletionNotification
  | DevEventNotification;

export interface NotificationFeed {
  items: NovaNotificationEntry[];
  totalCount: number;
  urgentCount: number;
  dismissibleCount: number;
  hasCalendarNow: boolean;
}

export const MAX_AGENT_COMPLETION_NOTIFICATIONS = 12;
const DEFAULT_TIMESTAMP_EVENT_WINDOW_MS = 15 * 60_000;

export function computeCalendarNotifications(params: {
  items: readonly CalendarItem[];
  now: Date;
  leadMinutes: number;
  weekStart?: CalendarWeekStart;
  dismissedIds?: ReadonlySet<string>;
  snoozedUntilMs?: Readonly<Record<string, number>>;
}): CalendarNotificationItem[] {
  const {
    items,
    now,
    leadMinutes,
    weekStart = "monday",
    dismissedIds,
    snoozedUntilMs,
  } = params;

  if (!Number.isFinite(leadMinutes) || leadMinutes <= 0 || items.length === 0) {
    return [];
  }

  const nowMs = now.getTime();
  const todayKey = formatLocalDateKey(now);
  const dateKeys = [todayKey];
  const minutesIntoDay = now.getHours() * 60 + now.getMinutes();
  if (minutesIntoDay + leadMinutes >= 1440) {
    dateKeys.push(stepDateKey(todayKey, 1));
  }

  const leadWindowMs = leadMinutes * 60_000;
  const out: CalendarNotificationItem[] = [];

  for (const dateKey of dateKeys) {
    const baseDate = parseDateKey(dateKey);
    const occs = getOccurrencesForDate(items, dateKey, weekStart);

    for (const occ of occs) {
      const parsedStart = parseClockTime(occ.start);
      if (!parsedStart) continue;
      if (occ.item.doneDates?.[occ.doneKey]) continue;

      const id = `cal:${occ.item.id}:${occ.doneKey}`;
      if (dismissedIds?.has(id)) continue;
      if ((snoozedUntilMs?.[id] ?? 0) > nowMs) continue;

      const startMs = new Date(
        baseDate.getFullYear(),
        baseDate.getMonth(),
        baseDate.getDate(),
        parsedStart.hour24,
        parsedStart.minute,
        0,
        0
      ).getTime();

      const parsedEnd = parseClockTime(occ.end);
      let endMs = startMs + DEFAULT_TIMESTAMP_EVENT_WINDOW_MS;
      if (parsedEnd) {
        const candidateEndMs = new Date(
          baseDate.getFullYear(),
          baseDate.getMonth(),
          baseDate.getDate(),
          parsedEnd.hour24,
          parsedEnd.minute,
          0,
          0
        ).getTime();
        if (candidateEndMs > startMs) {
          endMs = candidateEndMs;
        }
      }

      if (nowMs < startMs - leadWindowMs || nowMs >= endMs) {
        continue;
      }

      const status: "upcoming" | "now" = nowMs >= startMs ? "now" : "upcoming";
      const minutesUntilStart =
        status === "now" ? 0 : Math.max(1, Math.ceil((startMs - nowMs) / 60_000));

      out.push({
        id,
        kind: "calendar",
        itemId: occ.item.id,
        dateKey,
        doneKey: occ.doneKey,
        slotIdx: occ.slotIdx,
        title: occ.item.title,
        color: occ.item.color || CALENDAR_COLORS[0],
        start: occ.start,
        end: occ.end,
        note: occ.note,
        url: extractNoteUrl(occ.note),
        tag: occ.item.tag ?? null,
        isRep: occ.isRep,
        minutesUntilStart,
        status,
        startMs,
        endMs,
      });
    }
  }

  out.sort((a, b) => {
    const timeCmp = a.startMs - b.startMs;
    if (timeCmp !== 0) return timeCmp;
    return a.title.localeCompare(b.title);
  });

  return out;
}

export function buildNotificationFeed(params: {
  pendingQuestions: readonly PendingQuestion[];
  pendingApprovals: readonly PendingApproval[];
  calendarNotifications: readonly CalendarNotificationItem[];
  agentCompletions: readonly AgentCompletionNotification[];
  focusCompletions?: readonly FocusCompletionNotification[];
  devEvents?: readonly DevEventNotification[];
}): NotificationFeed {
  const {
    pendingQuestions,
    pendingApprovals,
    calendarNotifications,
    agentCompletions,
    focusCompletions = [],
    devEvents = [],
  } = params;

  const sortedFocus = [...focusCompletions].sort((a, b) => b.timestampMs - a.timestampMs);
  const sortedDev = [...devEvents].sort((a, b) => b.timestampMs - a.timestampMs).slice(0, 12);
  const sortedCompletions = [...agentCompletions]
    .sort((a, b) => b.timestampMs - a.timestampMs)
    .slice(0, MAX_AGENT_COMPLETION_NOTIFICATIONS);

  const items: NovaNotificationEntry[] = [
    ...pendingQuestions.map((question) => ({
      id: `q:${question.id}`,
      kind: "question" as const,
      question,
    })),
    ...pendingApprovals.map((approval) => ({
      id: `a:${approval.id}`,
      kind: "approval" as const,
      approval,
    })),
    ...calendarNotifications,
    ...sortedFocus,
    ...sortedDev,
    ...sortedCompletions,
  ];

  const urgentCount = pendingQuestions.length + pendingApprovals.length;
  const dismissibleCount =
    calendarNotifications.length +
    sortedFocus.length +
    sortedDev.length +
    sortedCompletions.length;

  return {
    items,
    totalCount: items.length,
    urgentCount,
    dismissibleCount,
    hasCalendarNow: calendarNotifications.some((entry) => entry.status === "now"),
  };
}

export function formatCalendarCountdown(
  minutesUntilStart: number,
  status: "upcoming" | "now"
): string {
  if (status === "now") return "Now";
  if (minutesUntilStart <= 1) return "In 1m";
  return `In ${Math.round(minutesUntilStart)}m`;
}

export function formatRelativeAgo(timestampMs: number, nowMs: number = Date.now()): string {
  if (!Number.isFinite(timestampMs)) return "";
  const diffSec = Math.max(0, Math.floor((nowMs - timestampMs) / 1000));
  if (diffSec < 60) return "Just now";
  const mins = Math.floor(diffSec / 60);
  if (mins < 60) return `${mins}m ago`;
  const hours = Math.floor(mins / 60);
  if (hours < 24) return `${hours}h ago`;
  const days = Math.floor(hours / 24);
  return `${days}d ago`;
}
