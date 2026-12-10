import React, { useState } from "react";
import {
  Box,
  Check,
  Copy,
  ExternalLink,
  Play,
  RefreshCw,
  Square,
  Wrench,
  X,
} from "lucide-react";
import type { DevManagedTask, DevRuntimeOverview } from "../../types";
import { novaApi } from "../../lib/novaClient";
import { formatFileSize } from "../../lib/fileAttachments";

export interface DevRuntimeTabProps {
  runtime: DevRuntimeOverview | null;
  runtimeLoading: boolean;
  selectedWs: string;
  expandedTaskId: string | null;
  dockerLogsModal: { name: string; text: string } | null;
  onToggleTask: (taskId: string) => void;
  onCloseDockerLogs: () => void;
  onKillPid: (pid: number) => void;
  onStartScript: (scriptId: string) => void;
  onStopScript: (taskId: string) => void;
  onFixTaskInAgent: (task: DevManagedTask) => void;
  onDockerAction: (
    containerId: string,
    name: string,
    action: "start" | "stop" | "restart" | "logs"
  ) => void;
}

export const DevRuntimeTab: React.FC<DevRuntimeTabProps> = ({
  runtime,
  runtimeLoading,
  selectedWs,
  expandedTaskId,
  dockerLogsModal,
  onToggleTask,
  onCloseDockerLogs,
  onKillPid,
  onStartScript,
  onStopScript,
  onFixTaskInAgent,
  onDockerAction,
}) => {
  const [copiedPort, setCopiedPort] = useState<number | null>(null);

  return (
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
                      onClick={() => onKillPid(entry.pid)}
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
              ? "No project scripts found."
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
                onClick={() => onStartScript(sc.id)}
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
                    onClick={() => onToggleTask(task.id)}
                    onKeyDown={(e) => {
                      if (e.key === "Enter" || e.key === " ") {
                        e.preventDefault();
                        onToggleTask(task.id);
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
                          onClick={() => onFixTaskInAgent(task)}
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
                          onClick={() => onStopScript(task.id)}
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
                          onDockerAction(c.id, c.name, up ? "stop" : "start")
                        }
                      >
                        {up ? <Square size={10} /> : <Play size={10} />}
                      </button>
                      <button
                        type="button"
                        className="nova-dev-mini-btn"
                        title="Restart container"
                        onClick={() => onDockerAction(c.id, c.name, "restart")}
                      >
                        <RefreshCw size={10} />
                      </button>
                      <button
                        type="button"
                        className="nova-dev-pill-btn"
                        onClick={() => onDockerAction(c.id, c.name, "logs")}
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
              onClick={onCloseDockerLogs}
            >
              <X size={11} />
            </button>
          </div>
          <pre className="nova-dev-log-tail">{dockerLogsModal.text}</pre>
        </div>
      )}
    </div>
  );
};
