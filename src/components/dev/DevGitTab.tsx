import React from "react";
import { Bot, Code2, FolderOpen, GitBranch, Terminal, Trash2, X } from "lucide-react";
import type { DevGitRepoStatus } from "../../types";
import { novaApi } from "../../lib/novaClient";
import { buildReviewGitDiffPrompt } from "../../lib/devStore";

export interface DevGitTabProps {
  gitMessage: string | null;
  gitRepos: DevGitRepoStatus[];
  gitLoading: boolean;
  gitDiffView: {
    workspacePath: string;
    workspaceName: string;
    diff: string;
  } | null;
  onSetGitMessage: (msg: string | null) => void;
  onRefreshGit: () => Promise<void>;
  onInspectDiff: (repo: DevGitRepoStatus) => void;
  onAgentGitAction: (repo: DevGitRepoStatus, mode: "review" | "commit") => void;
  onCloseDiffView: () => void;
  onSendToAgents: (payload: { prompt: string; workspacePath?: string }) => void;
}

export const DevGitTab: React.FC<DevGitTabProps> = ({
  gitMessage,
  gitRepos,
  gitLoading,
  gitDiffView,
  onSetGitMessage,
  onRefreshGit,
  onInspectDiff,
  onAgentGitAction,
  onCloseDiffView,
  onSendToAgents,
}) => {
  return (
    <div className="nova-dev-scroll">
      {gitMessage && (
        <div className="nova-dev-inline-note">
          <span>{gitMessage}</span>
          <button type="button" onClick={() => onSetGitMessage(null)}>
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
                            onSetGitMessage(
                              res.ok ? res.message || "Fetched" : res.error || "Fetch failed"
                            );
                            await onRefreshGit();
                          }}
                        >
                          Fetch
                        </button>
                        {dirtyCount > 0 && (
                          <>
                            <button
                              type="button"
                              className="nova-dev-pill-btn"
                              onClick={() => onInspectDiff(repo)}
                            >
                              Diff
                            </button>
                            <button
                              type="button"
                              className="nova-dev-pill-btn"
                              onClick={() => onAgentGitAction(repo, "review")}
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
                            onSetGitMessage(
                              res.ok ? res.message || "Removed" : res.error || "Failed"
                            );
                            await onRefreshGit();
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
                onClick={onCloseDiffView}
              >
                <X size={11} />
              </button>
            </div>
          </div>
          <pre className="nova-dev-log-tail">{gitDiffView.diff}</pre>
        </div>
      )}
    </div>
  );
};
