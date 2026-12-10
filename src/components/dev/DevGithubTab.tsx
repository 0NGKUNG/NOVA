import React, { useState } from "react";
import { AlertTriangle, Bot, ExternalLink, Wrench } from "lucide-react";
import type { DevGhOverview } from "../../types";
import { novaApi } from "../../lib/novaClient";
import { buildStartIssuePrompt } from "../../lib/devStore";

type GhFilter = "prs" | "runs" | "issues";

export interface DevGithubTabProps {
  selectedWs: string;
  ghOverview: DevGhOverview | null;
  ghLoading: boolean;
  ghBusyRunId: number | null;
  onFixCiRun: (runId: number, name: string, branch: string) => void;
  onSendToAgents: (payload: { prompt: string; workspacePath?: string }) => void;
}

export const DevGithubTab: React.FC<DevGithubTabProps> = ({
  selectedWs,
  ghOverview,
  ghLoading,
  ghBusyRunId,
  onFixCiRun,
  onSendToAgents,
}) => {
  const [ghFilter, setGhFilter] = useState<GhFilter>("prs");

  return (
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
            <span className="nova-dev-count">{ghOverview?.prs.length ?? 0}</span>
          </button>
          <button
            type="button"
            role="tab"
            aria-selected={ghFilter === "runs"}
            className={`nova-chat-tab ${ghFilter === "runs" ? "is-active" : ""}`}
            onClick={() => setGhFilter("runs")}
          >
            <span>Actions CI</span>
            <span className="nova-dev-count">{ghOverview?.runs.length ?? 0}</span>
          </button>
          <button
            type="button"
            role="tab"
            aria-selected={ghFilter === "issues"}
            className={`nova-chat-tab ${ghFilter === "issues" ? "is-active" : ""}`}
            onClick={() => setGhFilter("issues")}
          >
            <span>Issues</span>
            <span className="nova-dev-count">{ghOverview?.issues.length ?? 0}</span>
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
        <div className="nova-dev-empty-line">Loading GitHub…</div>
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
                        onClick={() => onFixCiRun(run.id, run.name, run.branch)}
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
  );
};
