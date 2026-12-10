import React, { useCallback, useEffect, useMemo, useRef, useState } from "react";
import {
  GitBranch,
  GitPullRequest,
  RefreshCw,
  Terminal,
} from "lucide-react";
import type {
  DevGhOverview,
  DevGitRepoStatus,
  DevManagedTask,
  DevRuntimeOverview,
  WorkspaceEntry,
} from "../types";
import { NOVA_DEV_EVENT, novaApi } from "../lib/novaClient";
import { pathBasename } from "../lib/pathUtils";
import { useIslandPopover } from "./IslandPopover";
import { NovaSelect } from "./NovaSelect";
import { TabStage } from "./TabStage";
import {
  buildFixCiFailurePrompt,
  buildFixScriptErrorPrompt,
  buildReviewGitDiffPrompt,
  detectErrorExcerptFromLogs,
  getCachedDevGh,
  getCachedDevGit,
  getCachedDevRuntime,
  setCachedDevGh,
  setCachedDevGit,
  setCachedDevRuntime,
} from "../lib/devStore";
import { DevHardwarePopover } from "./dev/DevHardwarePopover";
import { DevRuntimeTab } from "./dev/DevRuntimeTab";
import { DevGitTab } from "./dev/DevGitTab";
import { DevGithubTab } from "./dev/DevGithubTab";

type DevSubtab = "runtime" | "git" | "github";

export interface DevPanelProps {
  isActive: boolean;
  isExpanded: boolean;
  activeWorkspacePath: string;
  workspaces: WorkspaceEntry[];
  onSendToAgents: (payload: { prompt: string; workspacePath?: string }) => void;
}

export const DevPanel: React.FC<DevPanelProps> = ({
  isActive,
  isExpanded,
  activeWorkspacePath,
  workspaces,
  onSendToAgents,
}) => {
  const [subtab, setSubtab] = useState<DevSubtab>("runtime");
  const [selectedWs, setSelectedWs] = useState<string>(
    () => activeWorkspacePath || workspaces[0]?.path || ""
  );
  useEffect(() => {
    if (!selectedWs && (activeWorkspacePath || workspaces[0]?.path)) {
      setSelectedWs(activeWorkspacePath || workspaces[0]?.path || "");
    }
  }, [activeWorkspacePath, selectedWs, workspaces]);

  const workspacePaths = useMemo(
    () => Array.from(new Set([selectedWs, activeWorkspacePath, ...workspaces.map((w) => w.path)].filter(Boolean))),
    [selectedWs, activeWorkspacePath, workspaces]
  );

  // Runtime state (SWR-cached for instant tab switches)
  const [runtime, setRuntime] = useState<DevRuntimeOverview | null>(() =>
    getCachedDevRuntime()
  );
  const [runtimeLoading, setRuntimeLoading] = useState(false);
  const [expandedTaskId, setExpandedTaskId] = useState<string | null>(null);
  const [dockerLogsModal, setDockerLogsModal] = useState<{ name: string; text: string } | null>(
    null
  );

  // Hardware popover
  const [hwPopoverOpen, setHwPopoverOpen] = useState(false);
  const hwWrapRef = useRef<HTMLDivElement | null>(null);
  const hwMenuRef = useRef<HTMLDivElement | null>(null);
  const hwPos = useIslandPopover({
    open: hwPopoverOpen && isActive && isExpanded,
    onClose: () => setHwPopoverOpen(false),
    containerRef: hwWrapRef,
    menuRef: hwMenuRef,
    triggerSelector: ".nova-dev-hw-pill",
    align: "right",
    preferMoreSpace: true,
    captureEscape: true,
    measureWidth: () => 310,
    measureHeight: () => {
      const n = runtime?.hardware.topProcesses.length ?? 0;
      return Math.min(280, 68 + Math.max(1, n) * 34);
    },
    deps: [runtime?.hardware.topProcesses.length ?? 0],
  });

  // Git state
  const [gitRepos, setGitRepos] = useState<DevGitRepoStatus[]>(() => getCachedDevGit());
  const [gitLoading, setGitLoading] = useState(false);
  const [gitDiffView, setGitDiffView] = useState<{
    workspacePath: string;
    workspaceName: string;
    diff: string;
  } | null>(null);
  const [gitMessage, setGitMessage] = useState<string | null>(null);

  // GitHub state
  const [ghOverview, setGhOverview] = useState<DevGhOverview | null>(() =>
    getCachedDevGh(activeWorkspacePath || workspaces[0]?.path || "")
  );
  const [ghLoading, setGhLoading] = useState(false);
  const [ghBusyRunId, setGhBusyRunId] = useState<number | null>(null);

  useEffect(() => {
    setGhOverview(getCachedDevGh(selectedWs));
  }, [selectedWs]);

  const refreshRuntime = useCallback(async () => {
    setRuntimeLoading(true);
    try {
      const res = await novaApi.fetchDevRuntime(selectedWs || undefined, workspacePaths);
      if (res.ok && res.runtime) {
        setCachedDevRuntime(res.runtime);
        setRuntime(res.runtime);
      }
    } catch {
      // ignore
    } finally {
      setRuntimeLoading(false);
    }
  }, [selectedWs, workspacePaths]);

  const refreshGit = useCallback(async () => {
    setGitLoading(true);
    try {
      const res = await novaApi.fetchDevGitStatus(workspacePaths);
      if (res.ok && res.repos) {
        setCachedDevGit(res.repos);
        setGitRepos(res.repos);
      }
    } catch {
      // ignore
    } finally {
      setGitLoading(false);
    }
  }, [workspacePaths]);

  const refreshGh = useCallback(async () => {
    if (!selectedWs) return;
    setGhLoading(true);
    try {
      const res = await novaApi.fetchDevGhOverview(selectedWs);
      if (res.ok && res.gh) {
        setCachedDevGh(selectedWs, res.gh);
        setGhOverview(res.gh);
      }
    } catch {
      // ignore
    } finally {
      setGhLoading(false);
    }
  }, [selectedWs]);

  const refreshActiveSubtab = useCallback(() => {
    if (subtab === "runtime") void refreshRuntime();
    else if (subtab === "git") void refreshGit();
    else void refreshGh();
  }, [refreshGh, refreshGit, refreshRuntime, subtab]);

  useEffect(() => {
    if (!isActive || !isExpanded) return;
    refreshActiveSubtab();
  }, [isActive, isExpanded, subtab, selectedWs, refreshActiveSubtab]);

  // Poll running script logs + refresh on dev_event
  const hasRunningTask = useMemo(
    () => Boolean(runtime?.tasks.some((t) => t.status === "running")),
    [runtime?.tasks]
  );

  useEffect(() => {
    if (!isActive || !isExpanded || subtab !== "runtime" || !hasRunningTask) return;
    const id = window.setInterval(() => {
      void refreshRuntime();
    }, 1500);
    return () => window.clearInterval(id);
  }, [hasRunningTask, isActive, isExpanded, refreshRuntime, subtab]);

  useEffect(() => {
    const onDevEvent = () => {
      if (isActive && isExpanded && subtab === "runtime") {
        void refreshRuntime();
      }
    };
    window.addEventListener(NOVA_DEV_EVENT, onDevEvent);
    return () => window.removeEventListener(NOVA_DEV_EVENT, onDevEvent);
  }, [isActive, isExpanded, refreshRuntime, subtab]);

  const handleKillPid = async (pid: number) => {
    await novaApi.killDevProcess(pid);
    await refreshRuntime();
  };

  const handleStartScript = async (scriptId: string) => {
    if (!selectedWs) return;
    const res = await novaApi.startDevScript(selectedWs, scriptId);
    if (res.ok && res.task) {
      setExpandedTaskId(res.task.id);
    }
    await refreshRuntime();
  };

  const handleStopScript = async (taskId: string) => {
    await novaApi.stopDevScript(taskId);
    await refreshRuntime();
  };

  const handleFixTaskInAgent = (task: DevManagedTask) => {
    const excerpt =
      detectErrorExcerptFromLogs(task.tailLines) || `Script exited with code ${task.exitCode ?? -1}`;
    onSendToAgents({
      workspacePath: task.workspacePath,
      prompt: buildFixScriptErrorPrompt(task.label, task.workspacePath, excerpt),
    });
  };

  const handleDockerAction = async (
    containerId: string,
    name: string,
    action: "start" | "stop" | "restart" | "logs"
  ) => {
    const res = await novaApi.runDockerAction(containerId, action);
    if (action === "logs" && res.ok) {
      setDockerLogsModal({ name, text: res.output || "(no logs)" });
    } else {
      await refreshRuntime();
    }
  };

  const handleInspectDiff = async (repo: DevGitRepoStatus) => {
    const res = await novaApi.fetchDevGitDiff(repo.workspacePath);
    if (res.ok) {
      setGitDiffView({
        workspacePath: repo.workspacePath,
        workspaceName: repo.workspaceName,
        diff: res.diff?.trim() ? res.diff : "(no unstaged or uncommitted changes)",
      });
    }
  };

  const handleAgentGitAction = async (repo: DevGitRepoStatus, mode: "review" | "commit") => {
    const res = await novaApi.fetchDevGitDiff(repo.workspacePath);
    const diff = res.ok && res.diff ? res.diff : "(working tree clean)";
    onSendToAgents({
      workspacePath: repo.workspacePath,
      prompt: buildReviewGitDiffPrompt(repo.workspaceName, repo.branch, mode, diff),
    });
  };

  const handleFixCiRun = async (runId: number, name: string, branch: string) => {
    if (!selectedWs) return;
    setGhBusyRunId(runId);
    try {
      const res = await novaApi.fetchDevGhRunLog(selectedWs, runId);
      const excerpt = res.ok && res.log ? res.log : "No failed log output retrieved.";
      onSendToAgents({
        workspacePath: selectedWs,
        prompt: buildFixCiFailurePrompt(
          ghOverview?.repoName || selectedWs,
          name,
          branch,
          runId,
          excerpt
        ),
      });
    } finally {
      setGhBusyRunId(null);
    }
  };

  const isBusy =
    (subtab === "runtime" && runtimeLoading) ||
    (subtab === "git" && gitLoading) ||
    (subtab === "github" && ghLoading);

  return (
    <div
      className="nova-dev-panel"
      role="tabpanel"
      id="island-module-panel-dev"
      aria-labelledby="island-module-tab-dev"
    >
      {/* Flush Obsidian Context Bar */}
      <div className="nova-agents-context-bar">
        <div className="nova-topbar-workspace-strip">
          <div className="nova-dev-seg" role="tablist" aria-label="Dev sections">
            <button
              type="button"
              role="tab"
              aria-selected={subtab === "runtime"}
              className={`nova-dev-seg-btn ${subtab === "runtime" ? "is-active" : ""}`}
              onClick={() => setSubtab("runtime")}
            >
              <Terminal size={12} />
              <span>Runtime</span>
            </button>
            <button
              type="button"
              role="tab"
              aria-selected={subtab === "git"}
              className={`nova-dev-seg-btn ${subtab === "git" ? "is-active" : ""}`}
              onClick={() => setSubtab("git")}
            >
              <GitBranch size={12} />
              <span>Git</span>
            </button>
            <button
              type="button"
              role="tab"
              aria-selected={subtab === "github"}
              className={`nova-dev-seg-btn ${subtab === "github" ? "is-active" : ""}`}
              onClick={() => setSubtab("github")}
            >
              <GitPullRequest size={12} />
              <span>GitHub</span>
            </button>
          </div>

          {workspacePaths.length > 0 && (
            <>
              <span className="nova-unified-divider" aria-hidden="true" />
              <NovaSelect
                compact
                insideIslandPopover
                ariaLabel="Select Dev workspace"
                className="nova-dev-ws-select"
                value={selectedWs}
                options={workspacePaths.map((wp) => ({
                  value: wp,
                  label: pathBasename(wp, wp),
                }))}
                onChange={(nextWs) => setSelectedWs(nextWs)}
              />
            </>
          )}
        </div>

        <div className="nova-context-actions">
          <DevHardwarePopover
            open={hwPopoverOpen}
            pos={hwPos}
            wrapRef={hwWrapRef}
            menuRef={hwMenuRef}
            runtime={runtime}
            runtimeLoading={runtimeLoading}
            onToggle={() => setHwPopoverOpen((v) => !v)}
            onRefreshRuntime={() => void refreshRuntime()}
            onKillPid={(pid) => void handleKillPid(pid)}
          />

          <button
            type="button"
            className="nova-icon-btn"
            title="Refresh"
            aria-label="Refresh Dev tab"
            onClick={() => refreshActiveSubtab()}
          >
            <RefreshCw size={13} className={isBusy ? "spinning" : ""} />
          </button>
        </div>
      </div>

      {/* Subtab Stage */}
      <TabStage stageKey={subtab} className="nova-dev-stage">
        {subtab === "runtime" && (
          <DevRuntimeTab
            runtime={runtime}
            runtimeLoading={runtimeLoading}
            selectedWs={selectedWs}
            expandedTaskId={expandedTaskId}
            dockerLogsModal={dockerLogsModal}
            onToggleTask={(taskId) =>
              setExpandedTaskId(expandedTaskId === taskId ? null : taskId)
            }
            onCloseDockerLogs={() => setDockerLogsModal(null)}
            onKillPid={(pid) => void handleKillPid(pid)}
            onStartScript={(scriptId) => void handleStartScript(scriptId)}
            onStopScript={(taskId) => void handleStopScript(taskId)}
            onFixTaskInAgent={handleFixTaskInAgent}
            onDockerAction={(cid, name, action) =>
              void handleDockerAction(cid, name, action)
            }
          />
        )}

        {subtab === "git" && (
          <DevGitTab
            gitMessage={gitMessage}
            gitRepos={gitRepos}
            gitLoading={gitLoading}
            gitDiffView={gitDiffView}
            onSetGitMessage={setGitMessage}
            onRefreshGit={refreshGit}
            onInspectDiff={(repo) => void handleInspectDiff(repo)}
            onAgentGitAction={(repo, mode) => void handleAgentGitAction(repo, mode)}
            onCloseDiffView={() => setGitDiffView(null)}
            onSendToAgents={onSendToAgents}
          />
        )}

        {subtab === "github" && (
          <DevGithubTab
            selectedWs={selectedWs}
            ghOverview={ghOverview}
            ghLoading={ghLoading}
            ghBusyRunId={ghBusyRunId}
            onFixCiRun={(runId, name, branch) =>
              void handleFixCiRun(runId, name, branch)
            }
            onSendToAgents={onSendToAgents}
          />
        )}
      </TabStage>
    </div>
  );
};
