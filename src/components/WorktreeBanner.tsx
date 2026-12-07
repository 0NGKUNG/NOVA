import React, { useEffect, useState } from "react";
import {
  Check,
  ChevronDown,
  ChevronRight,
  GitBranch,
  GitMerge,
  Loader2,
  Trash2,
  X,
} from "lucide-react";
import { AgentSession, WorktreeDiffSummary } from "../types";
import { novaApi } from "../lib/novaClient";

interface WorktreeBannerProps {
  session: AgentSession;
}

function fileStatusBadge(status: string): { code: string; cls: string } {
  switch (status) {
    case "added":
      return { code: "A", cls: "is-added" };
    case "deleted":
      return { code: "D", cls: "is-deleted" };
    case "renamed":
      return { code: "R", cls: "is-renamed" };
    default:
      return { code: "M", cls: "is-modified" };
  }
}

export const WorktreeBanner: React.FC<WorktreeBannerProps> = ({ session }) => {
  const worktree = session.worktree;
  const [drawerOpen, setDrawerOpen] = useState(false);
  const [diffOpen, setDiffOpen] = useState(false);
  const [loadingDiff, setLoadingDiff] = useState(false);
  const [diffSummary, setDiffSummary] = useState<WorktreeDiffSummary | null>(null);
  const [squashOpen, setSquashOpen] = useState(false);
  const [commitMessage, setCommitMessage] = useState("");
  const [discardConfirm, setDiscardConfirm] = useState(false);
  const [busyAction, setBusyAction] = useState<"apply" | "squash" | "discard" | null>(null);
  const [notice, setNotice] = useState<{ kind: "ok" | "err"; text: string } | null>(null);

  useEffect(() => {
    setDrawerOpen(false);
    setDiffOpen(false);
    setDiffSummary(null);
    setSquashOpen(false);
    setCommitMessage("");
    setDiscardConfirm(false);
    setBusyAction(null);
    setNotice(null);
  }, [session.conversationId]);

  if (!worktree) return null;

  const sessionRunning = session.status === "active" || session.status === "waiting_approval";

  if (worktree.status !== "active") {
    return (
      <div className="nova-worktree-banner is-settled">
        <div className="nova-wt-row">
          <div className="nova-wt-meta">
            <GitBranch size={12} className="nova-wt-icon" />
            <span className="nova-wt-branch">{worktree.branch}</span>
            <span className={`nova-wt-status-pill is-${worktree.status}`}>
              {worktree.status === "merged" ? "Merged" : "Discarded"}
            </span>
          </div>
        </div>
      </div>
    );
  }

  const loadDiff = async () => {
    setLoadingDiff(true);
    setNotice(null);
    try {
      const res = await novaApi.getSessionWorktreeDiff(session.conversationId);
      if (res.ok && res.diff) {
        setDiffSummary(res.diff);
      } else {
        setNotice({ kind: "err", text: res.error || "Failed inspecting worktree diff." });
      }
    } catch (err) {
      setNotice({
        kind: "err",
        text: err instanceof Error ? err.message : "Failed inspecting worktree diff.",
      });
    } finally {
      setLoadingDiff(false);
    }
  };

  const toggleReview = () => {
    if (drawerOpen) {
      setDrawerOpen(false);
      return;
    }
    setDrawerOpen(true);
    void loadDiff();
  };

  const handleMerge = async (mode: "apply" | "squash_commit") => {
    if (sessionRunning || busyAction) return;
    setBusyAction(mode === "apply" ? "apply" : "squash");
    setNotice(null);
    try {
      const res = await novaApi.mergeSessionWorktree({
        conversationId: session.conversationId,
        mode,
        commitMessage: mode === "squash_commit" ? commitMessage.trim() || undefined : undefined,
        cleanup: true,
      });
      if (res.ok) {
        setDrawerOpen(false);
        setNotice({ kind: "ok", text: res.message || "Worktree merged cleanly." });
      } else {
        setNotice({ kind: "err", text: res.error || "Merge failed (worktree preserved)." });
      }
    } catch (err) {
      setNotice({
        kind: "err",
        text: err instanceof Error ? err.message : "Merge failed (worktree preserved).",
      });
    } finally {
      setBusyAction(null);
    }
  };

  const handleDiscard = async () => {
    if (busyAction) return;
    setBusyAction("discard");
    setNotice(null);
    try {
      const res = await novaApi.discardSessionWorktree(session.conversationId);
      if (res.ok) {
        setDiscardConfirm(false);
        setDrawerOpen(false);
      } else {
        setNotice({ kind: "err", text: res.error || "Failed discarding worktree." });
      }
    } catch (err) {
      setNotice({
        kind: "err",
        text: err instanceof Error ? err.message : "Failed discarding worktree.",
      });
    } finally {
      setBusyAction(null);
    }
  };

  return (
    <div className="nova-worktree-banner">
      <div className="nova-wt-row">
        <div className="nova-wt-meta" title={`Isolated worktree: ${worktree.worktreePath}`}>
          <GitBranch size={12} className="nova-wt-icon" />
          <span className="nova-wt-label">Worktree</span>
          <span className="nova-wt-branch">{worktree.branch}</span>
          {worktree.baseBranch && <span className="nova-wt-base">from {worktree.baseBranch}</span>}
        </div>

        <div className="nova-wt-actions">
          <button
            type="button"
            className={`nova-wt-btn ${drawerOpen ? "is-active" : ""}`}
            onClick={toggleReview}
            disabled={Boolean(busyAction)}
          >
            {loadingDiff ? <Loader2 size={11} className="spinning" /> : <GitMerge size={11} />}
            <span>Review Diff</span>
          </button>

          {!discardConfirm ? (
            <button
              type="button"
              className="nova-wt-btn is-danger"
              onClick={() => setDiscardConfirm(true)}
              disabled={sessionRunning || Boolean(busyAction)}
              title={
                sessionRunning
                  ? "Stop the running session before discarding its worktree"
                  : "Discard worktree and branch"
              }
            >
              <Trash2 size={11} />
              <span>Discard</span>
            </button>
          ) : (
            <div className="nova-wt-confirm-group">
              <button
                type="button"
                className="nova-wt-btn is-danger-solid"
                onClick={() => void handleDiscard()}
                disabled={Boolean(busyAction)}
              >
                {busyAction === "discard" ? (
                  <Loader2 size={11} className="spinning" />
                ) : (
                  <Check size={11} />
                )}
                <span>Confirm discard</span>
              </button>
              <button
                type="button"
                className="nova-wt-btn"
                onClick={() => setDiscardConfirm(false)}
                disabled={Boolean(busyAction)}
                aria-label="Cancel discard"
              >
                <X size={11} />
              </button>
            </div>
          )}
        </div>
      </div>

      {notice && (
        <div className={`nova-wt-notice ${notice.kind === "err" ? "is-error" : "is-ok"}`}>
          <span>{notice.text}</span>
        </div>
      )}

      {drawerOpen && (
        <div className="nova-wt-drawer">
          {loadingDiff && !diffSummary ? (
            <div className="nova-wt-empty">Inspecting worktree diff…</div>
          ) : diffSummary ? (
            <>
              <div className="nova-wt-summary-bar">
                <div className="nova-wt-stats">
                  <span>
                    {diffSummary.files.length}{" "}
                    {diffSummary.files.length === 1 ? "file changed" : "files changed"}
                  </span>
                  {diffSummary.commitsAhead > 0 && (
                    <span>
                      {diffSummary.commitsAhead}{" "}
                      {diffSummary.commitsAhead === 1 ? "commit" : "commits"}
                    </span>
                  )}
                  {diffSummary.dirtyFiles > 0 && (
                    <span>{diffSummary.dirtyFiles} uncommitted</span>
                  )}
                  {diffSummary.mainWorkspaceDirty && (
                    <span className="nova-wt-warn-badge">Main workspace has local edits</span>
                  )}
                </div>
                <button
                  type="button"
                  className="nova-wt-btn"
                  onClick={() => void loadDiff()}
                  disabled={loadingDiff}
                >
                  Refresh
                </button>
              </div>

              {diffSummary.files.length > 0 ? (
                <div className="nova-wt-files">
                  {diffSummary.files.map((f) => {
                    const badge = fileStatusBadge(f.status);
                    return (
                      <div key={f.path} className="nova-wt-file-row">
                        <span className={`nova-wt-file-badge ${badge.cls}`}>{badge.code}</span>
                        <span className="nova-wt-file-path" title={f.path}>
                          {f.path}
                        </span>
                        <span className="nova-wt-file-counts">
                          {f.addedLines > 0 && (
                            <span className="is-add">+{f.addedLines}</span>
                          )}
                          {f.removedLines > 0 && (
                            <span className="is-del">-{f.removedLines}</span>
                          )}
                        </span>
                      </div>
                    );
                  })}
                </div>
              ) : (
                <div className="nova-wt-empty">No file changes compared to base commit.</div>
              )}

              {diffSummary.unifiedDiff.trim() && (
                <div className="nova-wt-diff-wrap">
                  <button
                    type="button"
                    className="nova-wt-diff-toggle"
                    onClick={() => setDiffOpen((prev) => !prev)}
                  >
                    {diffOpen ? <ChevronDown size={12} /> : <ChevronRight size={12} />}
                    <span>
                      {diffOpen ? "Hide unified diff" : "Show unified diff"}
                      {diffSummary.truncated ? " (truncated)" : ""}
                    </span>
                  </button>
                  {diffOpen && (
                    <pre className="nova-wt-diff-pre">
                      {diffSummary.unifiedDiff.split("\n").map((line, idx) => {
                        const cls = line.startsWith("+") && !line.startsWith("+++")
                          ? "is-add"
                          : line.startsWith("-") && !line.startsWith("---")
                            ? "is-del"
                            : line.startsWith("@@")
                              ? "is-hunk"
                              : "";
                        return (
                          <span key={idx} className={`nova-wt-diff-line ${cls}`}>
                            {line}
                            {"\n"}
                          </span>
                        );
                      })}
                    </pre>
                  )}
                </div>
              )}

              <div className="nova-wt-merge-bar">
                <button
                  type="button"
                  className="nova-wt-btn is-primary"
                  onClick={() => void handleMerge("apply")}
                  disabled={sessionRunning || Boolean(busyAction) || diffSummary.files.length === 0}
                  title="Apply all worktree changes onto the main working tree and remove the worktree"
                >
                  {busyAction === "apply" ? (
                    <Loader2 size={11} className="spinning" />
                  ) : (
                    <Check size={11} />
                  )}
                  <span>Apply to Workspace</span>
                </button>

                <button
                  type="button"
                  className={`nova-wt-btn ${squashOpen ? "is-active" : ""}`}
                  onClick={() => setSquashOpen((prev) => !prev)}
                  disabled={
                    sessionRunning ||
                    Boolean(busyAction) ||
                    diffSummary.mainWorkspaceDirty ||
                    diffSummary.files.length === 0
                  }
                  title={
                    diffSummary.mainWorkspaceDirty
                      ? "Main workspace has uncommitted changes; use Apply to Workspace instead"
                      : "Squash all changes into a single commit on main branch"
                  }
                >
                  <GitMerge size={11} />
                  <span>Squash &amp; Commit</span>
                </button>
              </div>

              {squashOpen && (
                <div className="nova-wt-squash-row">
                  <input
                    type="text"
                    className="nova-input nova-wt-commit-input"
                    placeholder={`nova: squash worktree ${worktree.branch}`}
                    value={commitMessage}
                    onChange={(e) => setCommitMessage(e.target.value)}
                    onKeyDown={(e) => {
                      if (e.key === "Enter") {
                        e.preventDefault();
                        void handleMerge("squash_commit");
                      }
                    }}
                  />
                  <button
                    type="button"
                    className="nova-wt-btn is-primary"
                    onClick={() => void handleMerge("squash_commit")}
                    disabled={sessionRunning || Boolean(busyAction)}
                  >
                    {busyAction === "squash" ? (
                      <Loader2 size={11} className="spinning" />
                    ) : (
                      <Check size={11} />
                    )}
                    <span>Commit</span>
                  </button>
                </div>
              )}
            </>
          ) : null}
        </div>
      )}
    </div>
  );
};
