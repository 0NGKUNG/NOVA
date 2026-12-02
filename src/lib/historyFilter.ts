import { PastCliSession } from "../types";

/** Visible recent project chips shown before clicking "+N more". */
export const HISTORY_VISIBLE_PROJECTS_DEFAULT = 4;
/** Extra recent projects revealed under "+N more" (4 visible + 6 hidden = 10 max). */
export const HISTORY_EXTRA_PROJECTS_MAX = 6;
/** Maximum total recent project filter chips (older projects remain searchable via search bar). */
export const HISTORY_PROJECTS_CAP =
  HISTORY_VISIBLE_PROJECTS_DEFAULT + HISTORY_EXTRA_PROJECTS_MAX;

/** Initial recent (unpinned) chats shown before clicking "Show more". */
export const HISTORY_CHATS_PAGE_SIZE = 30;
/** Maximum browsable recent (unpinned) chats when not searching (Pinned + Search are never capped). */
export const HISTORY_CHATS_BROWSE_CAP = 100;

export interface HistoryProjectChip {
  /** Normalized lowercase path key for matching (forward slashes, no trailing slash). */
  key: string;
  /** Original path for tooltips / opening sessions. */
  path: string;
  /** Short folder display name. */
  name: string;
  /** Number of sessions belonging to this project. */
  count: number;
  /** ISO timestamp of the latest chat activity in this project. */
  latestUpdatedAt: string;
  /** True when this project matches the currently open workspace in NOVA. */
  isCurrentWorkspace: boolean;
}

export function normalizeHistoryProjectKey(cwd?: string | null): string {
  const trimmed = (cwd || "").trim().replace(/[\\/]+$/, "");
  if (!trimmed) return "";
  return trimmed.replace(/\\/g, "/").toLowerCase();
}

export function getHistoryProjectName(cwd?: string, explicitName?: string): string {
  const cleanExplicit = explicitName?.trim();
  if (cleanExplicit) return cleanExplicit;
  const trimmed = (cwd || "").trim().replace(/[\\/]+$/, "");
  if (!trimmed) return "";
  const parts = trimmed.split(/[\\/]/);
  return parts[parts.length - 1] || trimmed;
}

/**
 * Extracts up to `HISTORY_PROJECTS_CAP` (10) most recently active projects from saved sessions,
 * ensuring the currently active workspace (if present) stays visible in the first 4 chips.
 */
export function buildHistoryProjectChips(
  sessions: readonly PastCliSession[],
  activeWorkspacePath?: string
): {
  visible: HistoryProjectChip[];
  hidden: HistoryProjectChip[];
  allCapped: HistoryProjectChip[];
  totalProjects: number;
} {
  const activeKey = normalizeHistoryProjectKey(activeWorkspacePath);
  const map = new Map<string, HistoryProjectChip>();

  for (const s of sessions) {
    const key = normalizeHistoryProjectKey(s.cwd);
    if (!key) continue;
    const existing = map.get(key);
    if (existing) {
      existing.count += 1;
      if ((s.updatedAt || "") > existing.latestUpdatedAt) {
        existing.latestUpdatedAt = s.updatedAt || "";
      }
      if (!existing.name && s.workspaceName) {
        existing.name = s.workspaceName.trim();
      }
    } else {
      map.set(key, {
        key,
        path: s.cwd.trim(),
        name: getHistoryProjectName(s.cwd, s.workspaceName) || s.cwd.trim(),
        count: 1,
        latestUpdatedAt: s.updatedAt || "",
        isCurrentWorkspace: Boolean(activeKey && key === activeKey),
      });
    }
  }

  // Always include the currently open workspace even if it has 0 saved chats yet
  if (activeKey && activeWorkspacePath && !map.has(activeKey)) {
    map.set(activeKey, {
      key: activeKey,
      path: activeWorkspacePath.trim(),
      name: getHistoryProjectName(activeWorkspacePath) || activeWorkspacePath.trim(),
      count: 0,
      latestUpdatedAt: "",
      isCurrentWorkspace: true,
    });
  }

  const sorted = Array.from(map.values()).sort((a, b) => {
    if (a.isCurrentWorkspace !== b.isCurrentWorkspace) {
      return a.isCurrentWorkspace ? -1 : 1;
    }
    const tsCmp = b.latestUpdatedAt.localeCompare(a.latestUpdatedAt);
    if (tsCmp !== 0) return tsCmp;
    return a.name.localeCompare(b.name);
  });

  const allCapped = sorted.slice(0, HISTORY_PROJECTS_CAP);
  return {
    visible: allCapped.slice(0, HISTORY_VISIBLE_PROJECTS_DEFAULT),
    hidden: allCapped.slice(HISTORY_VISIBLE_PROJECTS_DEFAULT),
    allCapped,
    totalProjects: sorted.length,
  };
}

/**
 * Filters sessions by selected project key (`"all"` or normalized project path key) and search query,
 * then applies progressive pagination + the 100-chat browse cap to unpinned chats (while keeping
 * all Pinned chats and all Search results uncapped).
 */
export function filterAndSliceHistorySessions(params: {
  sessions: readonly PastCliSession[];
  selectedProjectKey: string;
  query: string;
  recentLimit: number;
}): {
  matchedTotal: number;
  pinned: PastCliSession[];
  visibleRecent: PastCliSession[];
  remainingBrowsable: number;
  hiddenBeyondBrowseCap: number;
  isSearching: boolean;
} {
  const { sessions, selectedProjectKey, query, recentLimit } = params;
  const q = query.trim().toLowerCase();
  const isSearching = q.length > 0;
  const filterByProject = selectedProjectKey !== "all" && selectedProjectKey.length > 0;

  const matched = sessions.filter((s) => {
    if (filterByProject) {
      if (normalizeHistoryProjectKey(s.cwd) !== selectedProjectKey) return false;
    }
    if (!isSearching) return true;
    const proj = getHistoryProjectName(s.cwd, s.workspaceName).toLowerCase();
    return (
      s.title.toLowerCase().includes(q) ||
      (s.originalTitle || "").toLowerCase().includes(q) ||
      proj.includes(q) ||
      s.cwd.toLowerCase().includes(q) ||
      s.sessionId.toLowerCase().includes(q)
    );
  });

  const pinned = matched.filter((s) => Boolean(s.pinned));
  const allRecent = matched.filter((s) => !s.pinned);

  if (isSearching) {
    return {
      matchedTotal: matched.length,
      pinned,
      visibleRecent: allRecent,
      remainingBrowsable: 0,
      hiddenBeyondBrowseCap: 0,
      isSearching: true,
    };
  }

  const browsableCap = Math.min(allRecent.length, HISTORY_CHATS_BROWSE_CAP);
  const clampedLimit = Math.min(Math.max(HISTORY_CHATS_PAGE_SIZE, recentLimit), browsableCap);
  const visibleRecent = allRecent.slice(0, clampedLimit);
  const remainingBrowsable = Math.max(0, browsableCap - visibleRecent.length);
  const hiddenBeyondBrowseCap = Math.max(0, allRecent.length - HISTORY_CHATS_BROWSE_CAP);

  return {
    matchedTotal: matched.length,
    pinned,
    visibleRecent,
    remainingBrowsable,
    hiddenBeyondBrowseCap,
    isSearching: false,
  };
}
