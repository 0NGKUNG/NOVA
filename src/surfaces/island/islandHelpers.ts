import type { AgentSession, WorkspaceEntry } from "../../types";
import { pathBasename } from "../../lib/pathUtils";

export type IslandSurfaceMode = "workspace" | "alert";
export type IslandModuleTabId = "agents" | "chat" | "calendar" | "shelf" | "dev";

export interface IslandModuleTabDef {
  id: IslandModuleTabId;
  label: string;
}

export const ISLAND_MODULE_TABS: readonly IslandModuleTabDef[] = [
  { id: "agents", label: "Agents" },
  { id: "chat", label: "Chat" },
  { id: "calendar", label: "Calendar" },
  { id: "shelf", label: "Shelf" },
  { id: "dev", label: "Dev" },
];

export const PILL_HEIGHT = 34;
export const PILL_RADIUS = 17;
export const ALERT_WIDTH = 760;
export const EXPANDED_WIDTH = 760;
export const EXPANDED_RADIUS = 24;
export const MIN_PILL_WIDTH = 136;
export const PILL_BREATHING_EXTRA_PX = 6;
export const MAX_PILL_WIDTH = 360;
export const MAX_EXPANDED_HEIGHT = 540;
export const SHADOW_BASE_W = 880;
export const SHADOW_BASE_H = 520;

export function readStoredStringList(key: string): string[] {
  try {
    const parsed = JSON.parse(localStorage.getItem(key) || "[]");
    return Array.isArray(parsed) ? parsed.filter((v): v is string => typeof v === "string") : [];
  } catch {
    return [];
  }
}

export function writeStoredStringList(key: string, values: string[]): void {
  try {
    localStorage.setItem(key, JSON.stringify(values));
  } catch {}
}

export function getSessionProjectPath(
  session: Pick<AgentSession, "workspacePath" | "worktree">
): string {
  return session.worktree?.sourceWorkspacePath || session.workspacePath;
}

export function resolveWorkspaceLabel(
  workspacePath: string,
  recentWorkspaces?: WorkspaceEntry[] | null,
  sessions?: AgentSession[]
): string {
  const lower = workspacePath.toLowerCase();
  return (
    recentWorkspaces?.find((w) => w.path.toLowerCase() === lower)?.name ||
    sessions?.find((s) => s.workspacePath.toLowerCase() === lower)?.workspaceName ||
    pathBasename(workspacePath, workspacePath)
  );
}
