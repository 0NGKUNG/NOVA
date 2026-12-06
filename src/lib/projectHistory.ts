const RECENT_PROJECTS_KEY = "nova_recent_projects_v2";
const PROJECT_DELETED_CUTOFFS_KEY = "nova_deleted_project_cutoffs";

export function normalizeProjectPathKey(rawPath: string): string {
  return rawPath
    .trim()
    .replace(/^\\\\\?\\/, "")
    .replace(/^\/\/\?\//, "")
    .replace(/\\/g, "/")
    .replace(/\/+$/, "")
    .toLowerCase();
}

export function isInternalChatSandboxPath(rawPath: string): boolean {
  const norm = normalizeProjectPathKey(rawPath);
  if (!norm) return false;
  return (
    norm === "chat_sandbox" ||
    norm.endsWith("/nova/chat_sandbox") ||
    norm.includes("/nova/chat_sandbox/")
  );
}

export function readDeletedProjectCutoffs(): Record<string, string> {
  try {
    const parsed: unknown = JSON.parse(
      localStorage.getItem(PROJECT_DELETED_CUTOFFS_KEY) || "{}"
    );
    if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) return {};
    const out: Record<string, string> = {};
    for (const [k, v] of Object.entries(parsed)) {
      if (typeof k === "string" && typeof v === "string" && k.trim() && v.trim()) {
        out[normalizeProjectPathKey(k)] = v;
      }
    }
    return out;
  } catch {
    return {};
  }
}

export function markProjectDeletedFromMemory(
  workspacePath: string,
  isoTimestamp = new Date().toISOString()
): Record<string, string> {
  const key = normalizeProjectPathKey(workspacePath);
  const current = readDeletedProjectCutoffs();
  if (!key) return current;
  const next = { ...current, [key]: isoTimestamp };
  try {
    localStorage.setItem(PROJECT_DELETED_CUTOFFS_KEY, JSON.stringify(next));
  } catch {}
  return next;
}

export function isSessionHiddenByDeletedProject(
  cwd?: string | null,
  updatedAt?: string | null,
  cutoffs?: Record<string, string>
): boolean {
  if (!cwd) return false;
  const key = normalizeProjectPathKey(cwd);
  if (!key) return false;
  const resolved = cutoffs ?? readDeletedProjectCutoffs();
  const cutoffIso = resolved[key];
  if (!cutoffIso) return false;
  if (!updatedAt) return true;
  const sessTs = Date.parse(updatedAt);
  const cutoffTs = Date.parse(cutoffIso);
  if (!Number.isFinite(sessTs) || !Number.isFinite(cutoffTs)) return true;
  return sessTs <= cutoffTs;
}

export function readRecentProjectPaths(): string[] {
  try {
    const stored: unknown = JSON.parse(localStorage.getItem(RECENT_PROJECTS_KEY) || "[]");
    if (!Array.isArray(stored)) return [];
    const paths: string[] = [];
    for (const value of stored) {
      if (typeof value !== "string") continue;
      const path = value.trim();
      if (
        path &&
        !isInternalChatSandboxPath(path) &&
        !paths.some((existing) => existing.toLowerCase() === path.toLowerCase())
      ) {
        paths.push(path);
      }
    }
    return paths;
  } catch {
    return [];
  }
}

export function writeRecentProjectPaths(paths: string[]): void {
  try {
    const filtered = paths.filter((path) => path && !isInternalChatSandboxPath(path));
    localStorage.setItem(RECENT_PROJECTS_KEY, JSON.stringify(filtered));
  } catch {}
}

export function workspaceLabelFromPath(rawPath: string): string {
  const cleaned = rawPath.trim().replace(/[\\/]+$/, "");
  if (!cleaned) return "";
  return cleaned.split(/[\\/]/).filter(Boolean).pop() || cleaned;
}

const HIDDEN_HISTORY_SESSIONS_KEY = "nova_hidden_history_session_ids";

export function readHiddenHistorySessionIds(): Set<string> {
  try {
    const parsed: unknown = JSON.parse(
      localStorage.getItem(HIDDEN_HISTORY_SESSIONS_KEY) || "[]"
    );
    if (!Array.isArray(parsed)) return new Set();
    return new Set(
      parsed.filter((v): v is string => typeof v === "string" && v.trim().length > 0)
    );
  } catch {
    return new Set();
  }
}

export function hideHistorySessionIds(sessionIds: readonly string[]): Set<string> {
  const next = readHiddenHistorySessionIds();
  for (const id of sessionIds) {
    const clean = id.trim();
    if (clean) next.add(clean);
  }
  try {
    localStorage.setItem(HIDDEN_HISTORY_SESSIONS_KEY, JSON.stringify([...next]));
  } catch {}
  return next;
}
