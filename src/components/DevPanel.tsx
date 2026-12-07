import React, { useCallback, useEffect, useMemo, useRef, useState } from "react";
import { createPortal } from "react-dom";
import {
  AlertTriangle,
  Bot,
  Box,
  Check,
  Code2,
  Copy,
  ExternalLink,
  FolderOpen,
  GitBranch,
  GitPullRequest,
  Play,
  RefreshCw,
  Square,
  Terminal,
  Trash2,
  Wrench,
  X,
} from "lucide-react";
import type {
  DevGhOverview,
  DevGitRepoStatus,
  DevManagedTask,
  DevRuntimeOverview,
  WorkspaceEntry,
} from "../types";
import { NOVA_DEV_EVENT, novaApi } from "../lib/novaClient";
import { formatFileSize } from "../lib/fileAttachments";
import { useIslandPopover } from "./IslandPopover";
import { NovaSelect } from "./NovaSelect";
import { TabStage } from "./TabStage";
import {
  buildFixCiFailurePrompt,
  buildFixScriptErrorPrompt,
  buildReviewGitDiffPrompt,
  buildStartIssuePrompt,
  detectErrorExcerptFromLogs,
  formatHardwareCompact,
  getCachedDevGh,
  getCachedDevGit,
  getCachedDevRuntime,
  setCachedDevGh,
  setCachedDevGit,
  setCachedDevRuntime,
} from "../lib/devStore";

type DevSubtab = "runtime" | "git" | "github";
type GhFilter = "prs" | "runs" | "issues";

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
  const [copiedPort, setCopiedPort] = useState<number | null>(null);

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
  const [ghFilter, setGhFilter] = useState<GhFilter>("prs");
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
                  label: wp.split(/[\\/]/).filter(Boolean).pop() || wp,
                }))}
                onChange={(nextWs) => setSelectedWs(nextWs)}
              />
            </>
          )}
        </div>

        <div className="nova-context-actions">
          <div ref={hwWrapRef} className="nova-dev-hw-wrap">
            <button
              type="button"
              className={`nova-dev-hw-pill ${hwPopoverOpen ? "is-open" : ""}`}
              title="System & top processes"
              onClick={(e) => {
                e.stopPropagation();
                if (!runtime && !runtimeLoading) void refreshRuntime();
                setHwPopoverOpen((v) => !v);
              }}
            >
              <span>{formatHardwareCompact(runtime?.hardware)}</span>
            </button>
            {hwPopoverOpen &&
              hwPos &&
              createPortal(
                <div
                  ref={hwMenuRef}
                  className="nova-dev-hw-popover is-portaled"
                  role="dialog"
                  aria-label="System processes"
                  data-nova-island-hover-region="true"
                  style={{
                    top: `${hwPos.top}px`,
                    left: `${hwPos.left}px`,
                    width: "310px",
                    maxHeight: `${hwPos.maxHeight}px`,
                  }}
                  onClick={(e) => e.stopPropagation()}
                >
                  <div className="nova-dev-hw-head">
                    <span>Top Processes</span>
                    <span className="nova-dev-hw-sub">
                      {formatHardwareCompact(runtime?.hardware)}
                    </span>
                  </div>
                  <div className="nova-dev-hw-list">
                    {(runtime?.hardware.topProcesses ?? []).map((p) => (
                      <div key={p.pid} className="nova-dev-hw-row">
                        <span className="nova-dev-hw-name" title={`${p.name} (${p.pid})`}>
                          {p.name}
                        </span>
                        <span className="nova-dev-hw-stat">
                          {Math.round(p.cpuPercent)}% · {formatFileSize(p.memoryBytes)}
                        </span>
                        {p.killable && (
                          <button
                            type="button"
                            className="nova-dev-mini-btn is-danger"
                            title={`Kill PID ${p.pid}`}
                            onClick={() => void handleKillPid(p.pid)}
                          >
                            <X size={11} />
                          </button>
                        )}
                      </div>
                    ))}
                  </div>
                </div>,
                document.body
              )}
          </div>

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
          <div className="nova-dev-scroll">
            {/* Active Localhost Ports */}
            <div className="nova-dev-section">
              <div className="nova-dev-section-head">
                <span>Localhost Ports</span>
                <span className="nova-dev-count">{runtime?.ports.length ?? 0}</span>
              </div>
              {!runtime && runtimeLoading ? (
                <div className="nova-dev-empty-line">Scanning…</div>
              ) : !runtime || runtime.ports.length === 0 ? (
                <div className="nova-dev-empty-line">No active dev servers detected.</div>
              ) : (
                <div className="nova-dev-rows">
                  {runtime.ports.map((entry) => (
                    <div key={`${entry.port}-${entry.pid}`} className="nova-dev-row">
                      <div className="nova-dev-row-main">
                        <span className="nova-dev-port-badge">:{entry.port}</span>
                        <span className="nova-dev-row-title">
                          {entry.workspaceName
                            ? `${entry.workspaceName} · ${entry.processName}`
                            : entry.processName}
                        </span>
                        <span className="nova-dev-row-meta">
                          PID {entry.pid}
                          {entry.memoryBytes > 0
                            ? ` · ${formatFileSize(entry.memoryBytes)}`
                            : ""}
                        </span>
                      </div>
                      <div className="nova-dev-row-actions">
                        <button
                          type="button"
                          className="nova-dev-mini-btn"
                          title={`Open ${entry.url}`}
                          onClick={() => void novaApi.openExternalUrl(entry.url)}
                        >
                          <ExternalLink size={11} />
                        </button>
                        <button
                          type="button"
                          className={`nova-dev-mini-btn ${copiedPort === entry.port ? "is-ok" : ""}`}
                          title="Copy URL"
                          onClick={() => {
                            void novaApi.copyToClipboard(entry.url);
                            setCopiedPort(entry.port);
                            window.setTimeout(() => setCopiedPort(null), 1200);
                          }}
                        >
                          {copiedPort === entry.port ? <Check size={11} /> : <Copy size={11} />}
                        </button>
                        {!entry.protected && (
                          <button
                            type="button"
                            className="nova-dev-mini-btn is-danger"
                            title={`Kill ${entry.processName} (${entry.pid})`}
                            onClick={() => void handleKillPid(entry.pid)}
                          >
                            <X size={11} />
                          </button>
                        )}
                      </div>
                    </div>
                  ))}
                </div>
              )}
            </div>

            {/* Project Scripts & Managed Tasks */}
            <div className="nova-dev-section">
              <div className="nova-dev-section-head">
                <span>Project Scripts</span>
                <span className="nova-dev-count">{runtime?.scripts.length ?? 0}</span>
              </div>
              {!runtime && runtimeLoading ? (
                <div className="nova-dev-empty-line">Scanning scripts…</div>
              ) : !runtime || runtime.scripts.length === 0 ? (
                <div className="nova-dev-empty-line">
                  {selectedWs
                    ? "No package.json, Cargo.toml, Makefile, or justfile scripts found."
                    : "Select a project workspace to run scripts."}
                </div>
              ) : (
                <div className="nova-dev-script-chips">
                  {runtime.scripts.map((sc) => (
                    <button
                      key={sc.id}
                      type="button"
                      className="nova-dev-script-chip"
                      title={`${sc.command} (${sc.source})`}
                      onClick={() => void handleStartScript(sc.id)}
                    >
                      <Play size={10} />
                      <span>{sc.label}</span>
                    </button>
                  ))}
                </div>
              )}

              {runtime && runtime.tasks.length > 0 && (
                <div className="nova-dev-tasks">
                  {runtime.tasks.map((task) => {
                    const isOpen = expandedTaskId === task.id;
                    const isRunning = task.status === "running";
                    const isErr = task.status === "exited_err" || task.errorDetected;
                    return (
                      <div key={task.id} className="nova-dev-task-card">
                        <div
                          className="nova-dev-task-head"
                          role="button"
                          tabIndex={0}
                          onClick={() => setExpandedTaskId(isOpen ? null : task.id)}
                          onKeyDown={(e) => {
                            if (e.key === "Enter" || e.key === " ") {
                              e.preventDefault();
                              setExpandedTaskId(isOpen ? null : task.id);
                            }
                          }}
                        >
                          <div className="nova-dev-row-main">
                            <span
                              className={`nova-dev-status-dot ${
                                isRunning ? "is-running" : isErr ? "is-err" : "is-ok"
                              }`}
                            />
                            <span className="nova-dev-row-title">{task.label}</span>
                            <span className="nova-dev-row-meta">
                              {isRunning
                                ? "running"
                                : `exit ${task.exitCode ?? 0} · ${task.logCount} lines`}
                            </span>
                          </div>
                          <div
                            className="nova-dev-row-actions"
                            onClick={(e) => e.stopPropagation()}
                          >
                            {isErr && (
                              <button
                                type="button"
                                className="nova-dev-pill-btn is-warn"
                                onClick={() => handleFixTaskInAgent(task)}
                              >
                                <Wrench size={10} />
                                <span>Fix in Agent</span>
                              </button>
                            )}
                            {isRunning && (
                              <button
                                type="button"
                                className="nova-dev-mini-btn is-danger"
                                title="Stop script"
                                onClick={() => void handleStopScript(task.id)}
                              >
                                <Square size={10} />
                              </button>
                            )}
                          </div>
                        </div>
                        {isOpen && (
                          <pre className="nova-dev-log-tail">
                            {task.tailLines.length > 0
                              ? task.tailLines.join("\n")
                              : "(waiting for output…)"}
                          </pre>
                        )}
                      </div>
                    );
                  })}
                </div>
              )}
            </div>

            {/* Docker Containers (auto-hidden if Docker isn't running) */}
            {runtime?.docker.available && (
              <div className="nova-dev-section">
                <div className="nova-dev-section-head">
                  <span>Docker Containers</span>
                  <span className="nova-dev-count">{runtime.docker.containers.length}</span>
                </div>
                {runtime.docker.containers.length === 0 ? (
                  <div className="nova-dev-empty-line">No containers found.</div>
                ) : (
                  <div className="nova-dev-rows">
                    {runtime.docker.containers.map((c) => {
                      const up = c.state.toLowerCase() === "running";
                      return (
                        <div key={c.id} className="nova-dev-row">
                          <div className="nova-dev-row-main">
                            <Box size={12} className="nova-dev-muted-icon" />
                            <span className="nova-dev-row-title">{c.name}</span>
                            <span className="nova-dev-row-meta">
                              {c.image} · {c.status}
                            </span>
                          </div>
                          <div className="nova-dev-row-actions">
                            <button
                              type="button"
                              className="nova-dev-mini-btn"
                              title={up ? "Stop container" : "Start container"}
                              onClick={() =>
                                void handleDockerAction(c.id, c.name, up ? "stop" : "start")
                              }
                            >
                              {up ? <Square size={10} /> : <Play size={10} />}
                            </button>
                            <button
                              type="button"
                              className="nova-dev-mini-btn"
                              title="Restart container"
                              onClick={() => void handleDockerAction(c.id, c.name, "restart")}
                            >
                              <RefreshCw size={10} />
                            </button>
                            <button
                              type="button"
                              className="nova-dev-pill-btn"
                              onClick={() => void handleDockerAction(c.id, c.name, "logs")}
                            >
                              Logs
                            </button>
                          </div>
                        </div>
                      );
                    })}
                  </div>
                )}
              </div>
            )}

            {dockerLogsModal && (
              <div className="nova-dev-section">
                <div className="nova-dev-section-head">
                  <span>Docker Logs · {dockerLogsModal.name}</span>
                  <button
                    type="button"
                    className="nova-dev-mini-btn"
                    onClick={() => setDockerLogsModal(null)}
                  >
                    <X size={11} />
                  </button>
                </div>
                <pre className="nova-dev-log-tail">{dockerLogsModal.text}</pre>
              </div>
            )}
          </div>
        )}

        {subtab === "git" && (
          <div className="nova-dev-scroll">
            {gitMessage && (
              <div className="nova-dev-inline-note">
                <span>{gitMessage}</span>
                <button type="button" onClick={() => setGitMessage(null)}>
                  <X size={11} />
                </button>
              </div>
            )}

            {gitRepos.length === 0 ? (
              <div className="nova-dev-empty-line">
                {gitLoading ? "Scanning workspaces…" : "No active project workspaces."}
              </div>
            ) : (
              <div className="nova-dev-git-list">
                {gitRepos.map((repo) => {
                  const dirtyCount = repo.staged + repo.unstaged + repo.untracked;
                  const extraWorktrees = repo.worktrees.filter((w) => !w.isMain);
                  return (
                    <div key={repo.workspacePath} className="nova-dev-git-card">
                      <div className="nova-dev-git-head">
                        <div className="nova-dev-row-main">
                          <GitBranch size={13} className="nova-dev-muted-icon" />
                          <span className="nova-dev-row-title">{repo.workspaceName}</span>
                          {repo.isGitRepo ? (
                            <>
                              <span className="nova-dev-branch-pill">
                                {repo.branch || "HEAD"}
                              </span>
                              {dirtyCount > 0 && (
                                <span className="nova-dev-dirty-pill">
                                  {dirtyCount} changed
                                </span>
                              )}
                              {(repo.ahead > 0 || repo.behind > 0) && (
                                <span className="nova-dev-row-meta">
                                  {repo.ahead > 0 ? `↑${repo.ahead} ` : ""}
                                  {repo.behind > 0 ? `↓${repo.behind}` : ""}
                                </span>
                              )}
                            </>
                          ) : (
                            <span className="nova-dev-row-meta">Not a git repo</span>
                          )}
                        </div>

                        <div className="nova-dev-row-actions">
                          <button
                            type="button"
                            className="nova-dev-mini-btn"
                            title="Open in IDE"
                            onClick={() =>
                              void novaApi.openInEditor(
                                repo.workspacePath,
                                undefined,
                                undefined,
                                repo.workspacePath
                              )
                            }
                          >
                            <Code2 size={11} />
                          </button>
                          <button
                            type="button"
                            className="nova-dev-mini-btn"
                            title="Open Terminal"
                            onClick={() =>
                              void novaApi.launchSession(repo.workspacePath, "powershell")
                            }
                          >
                            <Terminal size={11} />
                          </button>
                          <button
                            type="button"
                            className="nova-dev-mini-btn"
                            title="Open in Explorer"
                            onClick={() => void novaApi.openInExplorer(repo.workspacePath)}
                          >
                            <FolderOpen size={11} />
                          </button>
                          {repo.isGitRepo && (
                            <>
                              <button
                                type="button"
                                className="nova-dev-pill-btn"
                                onClick={async () => {
                                  const res = await novaApi.fetchDevGitFetch(repo.workspacePath);
                                  setGitMessage(res.ok ? res.message || "Fetched" : res.error || "Fetch failed");
                                  await refreshGit();
                                }}
                              >
                                Fetch
                              </button>
                              {dirtyCount > 0 && (
                                <>
                                  <button
                                    type="button"
                                    className="nova-dev-pill-btn"
                                    onClick={() => void handleInspectDiff(repo)}
                                  >
                                    Diff
                                  </button>
                                  <button
                                    type="button"
                                    className="nova-dev-pill-btn"
                                    onClick={() => void handleAgentGitAction(repo, "review")}
                                  >
                                    <Bot size={10} />
                                    <span>Review</span>
                                  </button>
                                </>
                              )}
                            </>
                          )}
                        </div>
                      </div>

                      {extraWorktrees.length > 0 && (
                        <div className="nova-dev-worktrees">
                          {extraWorktrees.map((wt) => (
                            <div key={wt.path} className="nova-dev-wt-row">
                              <span className="nova-dev-row-meta">
                                Worktree: {wt.branch || wt.head || wt.path}
                                {wt.isNova ? " · NOVA" : ""}
                                {wt.prunable ? " · stale" : ""}
                              </span>
                              <button
                                type="button"
                                className="nova-dev-mini-btn is-danger"
                                title="Remove / Prune worktree"
                                onClick={async () => {
                                  const res = await novaApi.pruneDevGitWorktree(
                                    repo.workspacePath,
                                    wt.path
                                  );
                                  setGitMessage(res.ok ? res.message || "Removed" : res.error || "Failed");
                                  await refreshGit();
                                }}
                              >
                                <Trash2 size={11} />
                              </button>
                            </div>
                          ))}
                        </div>
                      )}
                    </div>
                  );
                })}
              </div>
            )}

            {gitDiffView && (
              <div className="nova-dev-section">
                <div className="nova-dev-section-head">
                  <span>Diff · {gitDiffView.workspaceName}</span>
                  <div className="nova-dev-row-actions">
                    <button
                      type="button"
                      className="nova-dev-pill-btn"
                      onClick={() =>
                        onSendToAgents({
                          workspacePath: gitDiffView.workspacePath,
                          prompt: buildReviewGitDiffPrompt(
                            gitDiffView.workspaceName,
                            null,
                            "commit",
                            gitDiffView.diff
                          ),
                        })
                      }
                    >
                      <Bot size={10} />
                      <span>Commit in Agent</span>
                    </button>
                    <button
                      type="button"
                      className="nova-dev-mini-btn"
                      onClick={() => setGitDiffView(null)}
                    >
                      <X size={11} />
                    </button>
                  </div>
                </div>
                <pre className="nova-dev-log-tail">{gitDiffView.diff}</pre>
              </div>
            )}
          </div>
        )}

        {subtab === "github" && (
          <div className="nova-dev-scroll">
            <div className="nova-dev-gh-toolbar">
              <div className="nova-chat-tabs nova-unified-chat-tabs" role="tablist">
                <button
                  type="button"
                  role="tab"
                  aria-selected={ghFilter === "prs"}
                  className={`nova-chat-tab ${ghFilter === "prs" ? "is-active" : ""}`}
                  onClick={() => setGhFilter("prs")}
                >
                  <span>PRs</span>
                  <span className="nova-shelf-tab-count">{ghOverview?.prs.length ?? 0}</span>
                </button>
                <button
                  type="button"
                  role="tab"
                  aria-selected={ghFilter === "runs"}
                  className={`nova-chat-tab ${ghFilter === "runs" ? "is-active" : ""}`}
                  onClick={() => setGhFilter("runs")}
                >
                  <span>Actions CI</span>
                  <span className="nova-shelf-tab-count">{ghOverview?.runs.length ?? 0}</span>
                </button>
                <button
                  type="button"
                  role="tab"
                  aria-selected={ghFilter === "issues"}
                  className={`nova-chat-tab ${ghFilter === "issues" ? "is-active" : ""}`}
                  onClick={() => setGhFilter("issues")}
                >
                  <span>Issues</span>
                  <span className="nova-shelf-tab-count">{ghOverview?.issues.length ?? 0}</span>
                </button>
              </div>

              {ghOverview?.repoName && (
                <button
                  type="button"
                  className="nova-dev-pill-btn"
                  onClick={() =>
                    ghOverview.repoUrl && void novaApi.openExternalUrl(ghOverview.repoUrl)
                  }
                >
                  <span>{ghOverview.repoName}</span>
                  <ExternalLink size={10} />
                </button>
              )}
            </div>

            {ghOverview?.error ? (
              <div className="nova-dev-empty-line">
                <AlertTriangle size={12} />
                <span>{ghOverview.error}</span>
              </div>
            ) : ghLoading && !ghOverview ? (
              <div className="nova-dev-empty-line">Loading GitHub status via gh CLI…</div>
            ) : ghFilter === "prs" ? (
              (ghOverview?.prs.length ?? 0) === 0 ? (
                <div className="nova-dev-empty-line">No open pull requests.</div>
              ) : (
                <div className="nova-dev-rows">
                  {ghOverview!.prs.map((pr) => (
                    <div key={pr.number} className="nova-dev-row">
                      <div className="nova-dev-row-main">
                        <span
                          className={`nova-dev-status-dot ${
                            pr.checksState === "fail"
                              ? "is-err"
                              : pr.checksState === "pending"
                                ? "is-running"
                                : pr.checksState === "pass"
                                  ? "is-ok"
                                  : ""
                          }`}
                        />
                        <span className="nova-dev-port-badge">#{pr.number}</span>
                        <span className="nova-dev-row-title">{pr.title}</span>
                        <span className="nova-dev-row-meta">
                          {pr.headRef}
                          {pr.isDraft ? " · draft" : ""}
                        </span>
                      </div>
                      <div className="nova-dev-row-actions">
                        <button
                          type="button"
                          className="nova-dev-mini-btn"
                          title="Open PR in browser"
                          onClick={() => void novaApi.openExternalUrl(pr.url)}
                        >
                          <ExternalLink size={11} />
                        </button>
                      </div>
                    </div>
                  ))}
                </div>
              )
            ) : ghFilter === "runs" ? (
              (ghOverview?.runs.length ?? 0) === 0 ? (
                <div className="nova-dev-empty-line">No recent GitHub Actions runs.</div>
              ) : (
                <div className="nova-dev-rows">
                  {ghOverview!.runs.map((run) => {
                    const failed =
                      run.conclusion === "failure" ||
                      run.conclusion === "timed_out" ||
                      run.conclusion === "cancelled";
                    const running = run.status !== "completed";
                    return (
                      <div key={run.id} className="nova-dev-row">
                        <div className="nova-dev-row-main">
                          <span
                            className={`nova-dev-status-dot ${
                              running ? "is-running" : failed ? "is-err" : "is-ok"
                            }`}
                          />
                          <span className="nova-dev-row-title">
                            {run.displayTitle || run.name}
                          </span>
                          <span className="nova-dev-row-meta">
                            {run.branch} · {running ? run.status : run.conclusion || "done"}
                          </span>
                        </div>
                        <div className="nova-dev-row-actions">
                          {failed && (
                            <button
                              type="button"
                              className="nova-dev-pill-btn is-warn"
                              disabled={ghBusyRunId === run.id}
                              onClick={() =>
                                void handleFixCiRun(run.id, run.name, run.branch)
                              }
                            >
                              <Wrench size={10} />
                              <span>
                                {ghBusyRunId === run.id ? "Loading…" : "Fix in Agent"}
                              </span>
                            </button>
                          )}
                          <button
                            type="button"
                            className="nova-dev-mini-btn"
                            title="Open workflow run"
                            onClick={() => void novaApi.openExternalUrl(run.url)}
                          >
                            <ExternalLink size={11} />
                          </button>
                        </div>
                      </div>
                    );
                  })}
                </div>
              )
            ) : (ghOverview?.issues.length ?? 0) === 0 ? (
              <div className="nova-dev-empty-line">No open issues.</div>
            ) : (
              <div className="nova-dev-rows">
                {ghOverview!.issues.map((issue) => (
                  <div key={issue.number} className="nova-dev-row">
                    <div className="nova-dev-row-main">
                      <span className="nova-dev-port-badge">#{issue.number}</span>
                      <span className="nova-dev-row-title">{issue.title}</span>
                      {issue.labels.length > 0 && (
                        <span className="nova-dev-row-meta">
                          {issue.labels.slice(0, 2).join(", ")}
                        </span>
                      )}
                    </div>
                    <div className="nova-dev-row-actions">
                      <button
                        type="button"
                        className="nova-dev-pill-btn"
                        onClick={() =>
                          onSendToAgents({
                            workspacePath: selectedWs,
                            prompt: buildStartIssuePrompt(
                              ghOverview?.repoName || selectedWs,
                              issue
                            ),
                          })
                        }
                      >
                        <Bot size={10} />
                        <span>Start in Agent</span>
                      </button>
                      <button
                        type="button"
                        className="nova-dev-mini-btn"
                        title="Open issue"
                        onClick={() => void novaApi.openExternalUrl(issue.url)}
                      >
                        <ExternalLink size={11} />
                      </button>
                    </div>
                  </div>
                ))}
              </div>
            )}
          </div>
        )}
      </TabStage>
    </div>
  );
};
