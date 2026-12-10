import type {
  DevGhIssue,
  DevGhOverview,
  DevGitRepoStatus,
  DevHardwareSnapshot,
  DevRuntimeOverview,
} from "../types";
import { BYTES_PER_GIB } from "./formatBytes";

let cachedDevRuntime: DevRuntimeOverview | null = null;
let cachedDevGit: DevGitRepoStatus[] = [];
const cachedDevGhByWs = new Map<string, DevGhOverview>();

export function getCachedDevRuntime(): DevRuntimeOverview | null {
  return cachedDevRuntime;
}

export function setCachedDevRuntime(runtime: DevRuntimeOverview): void {
  cachedDevRuntime = runtime;
}

export function getCachedDevGit(): DevGitRepoStatus[] {
  return cachedDevGit;
}

export function setCachedDevGit(repos: DevGitRepoStatus[]): void {
  cachedDevGit = repos;
}

export function getCachedDevGh(workspacePath: string): DevGhOverview | null {
  const key = (workspacePath || "").trim().toLowerCase();
  if (!key) return null;
  return cachedDevGhByWs.get(key) ?? null;
}

export function setCachedDevGh(workspacePath: string, overview: DevGhOverview): void {
  const key = (workspacePath || "").trim().toLowerCase();
  if (!key) return;
  cachedDevGhByWs.set(key, overview);
}

export function formatHardwareCompact(hw?: DevHardwareSnapshot | null): string {
  if (!hw || hw.memoryTotalBytes <= 0) return "CPU — · RAM —";
  const cpu = Math.round(Math.max(0, Math.min(100, hw.cpuPercent || 0)));
  const usedGb = hw.memoryUsedBytes / BYTES_PER_GIB;
  const totalGb = hw.memoryTotalBytes / BYTES_PER_GIB;
  const ramStr = `${usedGb.toFixed(usedGb >= 10 ? 0 : 1)}/${totalGb.toFixed(0)}G`;
  if (hw.gpuPercent != null && Number.isFinite(hw.gpuPercent)) {
    return `CPU ${cpu}% · RAM ${ramStr} · GPU ${Math.round(hw.gpuPercent)}%`;
  }
  return `CPU ${cpu}% · RAM ${ramStr}`;
}

export function detectErrorExcerptFromLogs(lines: readonly string[]): string | null {
  if (lines.length === 0) return null;
  const errIdx = lines.findIndex((line) =>
    /error\[|error:|npm err!|panicked at|traceback|syntaxerror:|typeerror:|referenceerror:|build failed|test result:\s*failed|fatal:/i.test(
      line
    )
  );
  if (errIdx === -1) {
    return lines.slice(-15).join("\n");
  }
  const start = Math.max(0, errIdx - 2);
  const end = Math.min(lines.length, errIdx + 18);
  return lines.slice(start, end).join("\n");
}

export function buildFixScriptErrorPrompt(
  label: string,
  workspacePath: string,
  excerpt: string
): string {
  return `The project script \`${label}\` in \`${workspacePath}\` failed or logged errors. Diagnose and fix the root cause:\n\n\`\`\`\n${excerpt}\n\`\`\``;
}

export function buildFixCiFailurePrompt(
  repoName: string,
  workflowName: string,
  branch: string,
  runId: number,
  logExcerpt: string
): string {
  return `GitHub Actions workflow \`${workflowName}\` (run #${runId}) failed on branch \`${branch}\` in \`${repoName}\`. Diagnose and fix the failure:\n\n\`\`\`\n${logExcerpt}\n\`\`\``;
}

export function buildStartIssuePrompt(repoName: string, issue: DevGhIssue): string {
  const labels = issue.labels.length > 0 ? `\nLabels: ${issue.labels.join(", ")}` : "";
  const body = issue.body?.trim() ? `\n\n${issue.body.trim()}` : "";
  return `Implement GitHub Issue #${issue.number} in ${repoName}: "${issue.title}" (${issue.url})${labels}${body}\n\nStart by inspecting the relevant files, proposing a concise plan, and implementing the fix with tests.`;
}

export function buildReviewGitDiffPrompt(
  repoName: string,
  branch: string | null | undefined,
  mode: "review" | "commit",
  diff: string
): string {
  const header =
    mode === "commit"
      ? `Review the uncommitted changes in \`${repoName}\` (branch \`${branch || "HEAD"}\`), verify nothing broken is staged/unstaged, and create a clean, accurate commit.`
      : `Review the current uncommitted changes in \`${repoName}\` (branch \`${branch || "HEAD"}\`) for bugs, regressions, edge cases, and missing tests without modifying files unless requested.`;
  return `${header}\n\n\`\`\`diff\n${diff.slice(0, 18_000)}\n\`\`\``;
}
