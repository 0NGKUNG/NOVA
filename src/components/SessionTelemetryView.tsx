import React, { useCallback, useEffect, useLayoutEffect, useMemo, useRef, useState } from "react";
import { createPortal } from "react-dom";
import {
  ArrowDown,
  Check,
  ChevronDown,
  ChevronRight,
  Circle,
  Copy,
  CornerDownLeft,
  Loader2,
  Undo2,
  X,
  XCircle,
} from "lucide-react";
import { AgentSession, FocusGroup, SessionRewindPreview, SessionTurn } from "../types";
import { novaApi } from "../lib/novaClient";
import { pathBasename } from "../lib/pathUtils";
import { formatRelativeTime } from "../lib/timeFormat";
import { extractEmbeddedArtifactPaths, IdeMarkdown } from "./IdeMarkdown";
import {
  aggregateSessionDiffs,
  deduplicateFocusGroups,
  formatElapsed,
  getLiveActivityLabel,
  getPhaseLabel,
  normalizePromptForDisplay,
} from "./telemetry/telemetryFormat";
import { FocusGroupSection } from "./telemetry/FocusGroupSection";
import { FileChangesCard } from "./telemetry/FileChangesCard";
import { AnsweredQuestionExchangeCard, SessionArtifactsList } from "./telemetry/SessionArtifactsList";
import { PastTurnLogsSection } from "./telemetry/PastTurnLogsSection";

export interface SessionTelemetryViewProps {
  session: AgentSession;
  compact?: boolean;
  onRewoundPrompt?: (restoredPrompt: string) => void;
}

const ExpandablePrompt: React.FC<{
  prompt: string;
  startedAt?: string | null;
  canUndo?: boolean;
  undoDisabled?: boolean;
  actionsVisible?: boolean;
  onUndoClick?: () => void;
}> = ({ prompt, startedAt, canUndo = false, undoDisabled = false, actionsVisible = false, onUndoClick }) => {
  const formattedPrompt = useMemo(() => normalizePromptForDisplay(prompt), [prompt]);
  const [copied, setCopied] = useState(false);

  if (!formattedPrompt) return null;

  const relAge =
    formatRelativeTime(startedAt, {
      style: "ago",
      justNowThresholdSec: 45,
      justNowLabel: "just now",
    }) || null;

  return (
    <div className={`ide-prompt-outer${actionsVisible || copied ? " is-actions-visible" : ""}`}>
      <div className="ide-prompt-wrap">
        <div className="ide-prompt-body">{formattedPrompt}</div>
      </div>
      <div className="ide-prompt-actions-row">
        {relAge && <span className="ide-prompt-age">{relAge}</span>}
        <button
          type="button"
          className="ide-prompt-action-btn"
          title="Copy prompt"
          aria-label="Copy prompt"
          onClick={() => {
            void novaApi.copyToClipboard(formattedPrompt);
            setCopied(true);
            window.setTimeout(() => setCopied(false), 1200);
          }}
        >
          {copied ? <Check size={12} /> : <Copy size={12} />}
        </button>
        {canUndo && onUndoClick && (
          <button
            type="button"
            className="ide-prompt-action-btn"
            title={undoDisabled ? "Wait for current turn to finish before undoing" : "Undo to this point"}
            aria-label="Undo to this point"
            disabled={undoDisabled}
            onClick={onUndoClick}
          >
            <Undo2 size={12} />
          </button>
        )}
      </div>
    </div>
  );
};

export const SessionTelemetryView: React.FC<SessionTelemetryViewProps> = ({
  session,
  compact = false,
  onRewoundPrompt,
}) => {
  // Steps and processes are auto-collapsed on default
  const [planOpen, setPlanOpen] = useState(false);
  const [nowMs, setNowMs] = useState(() => Date.now());
  const [rewindTargetIdx, setRewindTargetIdx] = useState<number | null>(null);
  const [rewindPreview, setRewindPreview] = useState<SessionRewindPreview | null>(null);
  const [rewindLoading, setRewindLoading] = useState(false);
  const [rewindExecuting, setRewindExecuting] = useState(false);
  const [rewindError, setRewindError] = useState<string | null>(null);
  const [rewindRevertCode, setRewindRevertCode] = useState(true);
  const [overlayBounds, setOverlayBounds] = useState<{
    left: number;
    top: number;
    width: number;
    height: number;
    borderRadius: string;
  } | null>(null);
  const feedWrapRef = useRef<HTMLDivElement | null>(null);

  const isAgySession =
    session.runtimeProvider === "agy" ||
    session.runtimeProvider === "codex_cli" ||
    session.runtimeProvider === "claude_cli" ||
    session.agent === "agy" ||
    session.agent === "antigravity" ||
    session.agent === "codex" ||
    session.agent === "codex_cli" ||
    session.agent === "claude" ||
    session.agent === "claude_code" ||
    session.agent === "claude_cli";

  useEffect(() => {
    setRewindTargetIdx(null);
    setRewindPreview(null);
    setRewindError(null);
  }, [session.conversationId]);

  const isLive = session.status === "active" || session.status === "waiting_approval";
  const prevLiveRef = useRef(isLive);

  useEffect(() => {
    // When turn/process finishes, auto-collapse plan steps
    if (prevLiveRef.current && !isLive) {
      setPlanOpen(false);
    }
    prevLiveRef.current = isLive;
  }, [isLive]);

  useEffect(() => {
    if (!isLive) return;
    setNowMs(Date.now());
    const id = window.setInterval(() => setNowMs(Date.now()), 1000);
    return () => window.clearInterval(id);
  }, [isLive, session.conversationId]);

  const planSteps = session.planSteps ?? [];
  const doneCount = planSteps.filter((s) => s.status === "done").length;
  const phase = getPhaseLabel(session);

  const groups: FocusGroup[] = useMemo(() => {
    if (session.focusGroups && session.focusGroups.length > 0) {
      return deduplicateFocusGroups(session.focusGroups);
    }
    if (session.steps.length > 0) {
      const chrono = [...session.steps].reverse();
      return deduplicateFocusGroups([
        {
          id: "fallback-group",
          title: session.currentFocus || "Explored & edited files",
          explicitFocus: Boolean(session.currentFocus),
          startedAt: chrono[0]?.timestamp || session.startedAt,
          endedAt: isLive ? null : session.updatedAt,
          steps: chrono,
        },
      ]);
    }
    if (isLive && session.currentFocus) {
      return [
        {
          id: "live-focus-init",
          title: session.currentFocus,
          explicitFocus: true,
          startedAt: session.updatedAt || session.startedAt,
          endedAt: null,
          steps: [],
        },
      ];
    }
    return [];
  }, [
    session.focusGroups,
    session.steps,
    session.currentFocus,
    session.startedAt,
    session.updatedAt,
    isLive,
  ]);

  const visibleGroups = groups;
  const liveNote = isLive ? session.midProcessNote || null : null;
  const liveActivity = isLive ? getLiveActivityLabel(session, liveNote) : null;
  const renderedMarkdown = session.latestOutput ? session.latestOutput : null;
  const activeEmbeddedPaths = useMemo(
    () => extractEmbeddedArtifactPaths(renderedMarkdown),
    [renderedMarkdown]
  );
  const errorText = session.lastError ? session.lastError : null;

  const aggregatedFiles = useMemo(
    () => aggregateSessionDiffs(session.diffs),
    [session.diffs]
  );

  const currentPlanStep =
    planSteps.find((s) => s.status === "in_progress") ??
    planSteps.find((s) => s.status === "failed") ??
    planSteps.find((s) => s.status === "pending") ??
    planSteps[planSteps.length - 1];
  const visiblePlan = planOpen ? planSteps : currentPlanStep ? [currentPlanStep] : [];

  const effectiveTurns: SessionTurn[] = useMemo(() => {
    if (session.turns && session.turns.length > 0) {
      return session.turns;
    }
    if (session.lastUserInput) {
      return [
        {
          id: "turn-latest",
          userPrompt: session.lastUserInput,
          assistantOutput: session.latestOutput,
          thinking: session.latestThinking,
          modelName: session.modelName,
          toolCallsCount: session.commandsCount,
          filesTouchedCount: session.filesTouchedCount,
          startedAt: session.startedAt,
          completedAt: !isLive ? session.updatedAt : undefined,
          isActive: isLive,
        },
      ];
    }
    return [];
  }, [
    session.turns,
    session.lastUserInput,
    session.latestOutput,
    session.latestThinking,
    session.modelName,
    session.commandsCount,
    session.filesTouchedCount,
    session.startedAt,
    session.updatedAt,
    isLive,
  ]);

  const feedRef = useRef<HTMLDivElement | null>(null);
  const [userScrolledUp, setUserScrolledUp] = useState(false);

  const handleScroll = useCallback(() => {
    const el = feedRef.current;
    if (!el) return;
    const isNearBottom = el.scrollHeight - el.scrollTop - el.clientHeight <= 48;
    setUserScrolledUp(!isNearBottom);
  }, []);

  const scrollToBottom = useCallback(() => {
    const el = feedRef.current;
    if (!el) return;
    el.scrollTo({ top: el.scrollHeight, behavior: "smooth" });
    setUserScrolledUp(false);
  }, []);

  useEffect(() => {
    setUserScrolledUp(false);
    if (feedRef.current) {
      feedRef.current.scrollTop = feedRef.current.scrollHeight;
    }
  }, [session.conversationId]);

  useEffect(() => {
    if (!userScrolledUp && feedRef.current) {
      feedRef.current.scrollTop = feedRef.current.scrollHeight;
    }
  }, [effectiveTurns.length, session.latestOutput, liveNote, userScrolledUp]);

  const closeRewindModal = useCallback(() => {
    setRewindTargetIdx(null);
    setRewindPreview(null);
    setRewindError(null);
  }, []);

  const openRewindConfirm = async (turnIdx: number) => {
    if (isLive || rewindExecuting) return;
    if (rewindTargetIdx === turnIdx && rewindPreview) {
      closeRewindModal();
      return;
    }
    setRewindTargetIdx(turnIdx);
    setRewindPreview(null);
    setRewindError(null);
    setRewindRevertCode(true);
    setRewindLoading(true);
    try {
      const res = await novaApi.previewSessionRewind(session.conversationId, turnIdx);
      if (res.ok && res.preview) {
        setRewindPreview(res.preview);
        if (!res.preview.canRevertCode && Boolean(res.preview.warning)) {
          setRewindRevertCode(false);
        }
      } else {
        setRewindError(res.error || "Could not prepare rewind preview.");
      }
    } catch (err) {
      setRewindError(err instanceof Error ? err.message : "Could not prepare rewind preview.");
    } finally {
      setRewindLoading(false);
    }
  };

  const executeRewind = useCallback(async (turnIdx: number, revertCode: boolean) => {
    if (rewindExecuting) return;
    setRewindExecuting(true);
    setRewindError(null);
    try {
      const res = await novaApi.rewindSession(session.conversationId, turnIdx, revertCode);
      if (res.ok && res.result) {
        closeRewindModal();
        onRewoundPrompt?.(res.result.restoredPrompt);
      } else {
        setRewindError(res.error || "Failed rewinding conversation.");
      }
    } catch (err) {
      setRewindError(err instanceof Error ? err.message : "Failed rewinding conversation.");
    } finally {
      setRewindExecuting(false);
    }
  }, [closeRewindModal, onRewoundPrompt, rewindExecuting, session.conversationId]);

  const rewindTotalFiles =
    (rewindPreview?.filesToRevert.length ?? 0) + (rewindPreview?.filesToDelete.length ?? 0);
  const rewindPreviewFileLabels = rewindPreview
    ? [
        ...rewindPreview.filesToRevert.map((p) => ({ path: p, kind: "revert" as const })),
        ...rewindPreview.filesToDelete.map((p) => ({ path: p, kind: "delete" as const })),
      ]
    : [];
  const effectiveRevertCode = Boolean(
    rewindRevertCode && rewindPreview?.canRevertCode && rewindTotalFiles > 0
  );
  const revertToggleDisabled = Boolean(
    rewindLoading ||
      rewindExecuting ||
      (rewindPreview && !rewindPreview.canRevertCode && Boolean(rewindPreview.warning))
  );

  useLayoutEffect(() => {
    if (rewindTargetIdx === null) {
      setOverlayBounds(null);
      return;
    }
    const host =
      (feedWrapRef.current?.closest(
        ".nova-island-shell, .hub-main-shell, .hub-body"
      ) as HTMLElement | null) ?? feedWrapRef.current;
    if (!host) return;

    const updateBounds = () => {
      const rect = host.getBoundingClientRect();
      setOverlayBounds({
        left: rect.left,
        top: rect.top,
        width: rect.width,
        height: rect.height,
        borderRadius: window.getComputedStyle(host).borderRadius || "16px",
      });
    };
    updateBounds();
    window.addEventListener("resize", updateBounds);
    const observer = new ResizeObserver(updateBounds);
    observer.observe(host);
    return () => {
      window.removeEventListener("resize", updateBounds);
      observer.disconnect();
    };
  }, [rewindTargetIdx]);

  useEffect(() => {
    if (rewindTargetIdx === null) return;
    const onKeyDown = (e: KeyboardEvent) => {
      if (e.key === "Escape" && !rewindExecuting) {
        e.preventDefault();
        e.stopPropagation();
        closeRewindModal();
      } else if (e.key === "Enter" && !rewindLoading && !rewindExecuting && rewindPreview) {
        e.preventDefault();
        e.stopPropagation();
        void executeRewind(rewindTargetIdx, effectiveRevertCode);
      }
    };
    window.addEventListener("keydown", onKeyDown, true);
    return () => window.removeEventListener("keydown", onKeyDown, true);
  }, [
    closeRewindModal,
    effectiveRevertCode,
    executeRewind,
    rewindExecuting,
    rewindLoading,
    rewindPreview,
    rewindTargetIdx,
  ]);

  return (
    <div ref={feedWrapRef} className="ide-conversation-feed-wrap">
      <div ref={feedRef} className="ide-conversation-feed" onScroll={handleScroll}>
        {effectiveTurns.map((turn, idx) => {
          const isLatest = idx === effectiveTurns.length - 1;
          const showingRewind = rewindTargetIdx === idx;
          return (
            <div
              key={turn.id || `turn-${idx}`}
              className={`ide-turn-card ${isLatest ? "is-active-turn" : "is-past-turn"}`}
            >
              {/* Turn divider if there are multiple turns or if it's not turn 0 */}
              {effectiveTurns.length > 1 && (
                <div className="ide-turn-divider">
                  <span className="ide-turn-line" />
                  <span className="ide-turn-tag">
                    Turn {idx + 1}
                    {turn.startedAt
                      ? ` • ${new Date(turn.startedAt).toLocaleTimeString([], {
                          hour: "2-digit",
                          minute: "2-digit",
                        })}`
                      : ""}
                  </span>
                  <span className="ide-turn-line" />
                </div>
              )}

              {/* 1. Prompt + relative time / Copy / Undo to this point */}
              <ExpandablePrompt
                prompt={turn.userPrompt}
                startedAt={turn.startedAt}
                canUndo={isAgySession}
                undoDisabled={isLive || rewindExecuting}
                actionsVisible={showingRewind}
                onUndoClick={() => void openRewindConfirm(idx)}
              />

              {/* Past turn: direct focus-group logs, full assistant response, and file changes card */}
              {!isLatest && (
                <PastTurnLogsSection
                  turn={turn}
                  session={session}
                  nowMs={nowMs}
                  compact={compact}
                />
              )}

              {/* Active / Latest turn: rich live execution components */}
              {isLatest && (
                <>
                  {/* 2. Plan steps (ONLY if the current turn generated update_steps) */}
                  {planSteps.length > 0 && (
                    <div
                      className={`ide-plan ${planOpen ? "is-open" : "is-collapsed"}`}
                      onClick={!planOpen ? () => setPlanOpen(true) : undefined}
                    >
                      <button
                        type="button"
                        className="ide-plan-counter"
                        onClick={(e) => {
                          e.stopPropagation();
                          setPlanOpen((v) => !v);
                        }}
                        title={planOpen ? "Collapse steps" : "Expand steps"}
                      >
                        {planOpen ? <ChevronDown size={11} /> : <ChevronRight size={11} />}
                        <span>
                          {doneCount}/{planSteps.length}
                        </span>
                      </button>
                      <div className="ide-plan-list">
                        {visiblePlan.map((ps, sidx) => (
                          <div key={`${sidx}-${ps.title}`} className={`ide-plan-row p-${ps.status}`}>
                            {ps.status === "done" ? (
                              <Check size={11} className="icon-done" />
                            ) : ps.status === "in_progress" ? (
                              <Loader2 size={11} className="icon-running spin-icon" />
                            ) : ps.status === "failed" ? (
                              <XCircle size={11} className="icon-error" />
                            ) : (
                              <Circle size={9} className="icon-pending" />
                            )}
                            <span className="ide-plan-title">{ps.title}</span>
                          </div>
                        ))}
                      </div>
                    </div>
                  )}

                  {/* 3. Two-Layer Real-Time Process: Interleaved White Prose + Topic + Scrollable Steps */}
                  {visibleGroups.length > 0 && (
                    <div className="fg-list">
                      {visibleGroups.map((grp, gidx) => (
                        <FocusGroupSection
                          key={grp.id}
                          group={grp}
                          isLatest={gidx === visibleGroups.length - 1}
                          isLiveSession={isLive}
                          nowMs={nowMs}
                          compact={compact}
                          workspacePath={session.workspacePath}
                          turnDiffs={session.diffs}
                          conversationId={session.conversationId}
                        />
                      ))}
                    </div>
                  )}

                  {/* 3b. Settled Q&A cards from `ask_question` tool calls in this turn */}
                  {(session.questionExchanges ?? turn.questionExchanges ?? []).map((qx) => (
                    <AnsweredQuestionExchangeCard key={qx.id} exchange={qx} />
                  ))}

                  {/* 4a. Minimal single-line live spinner ONLY before any focus group, plan, or output exists */}
                  {isLive && visibleGroups.length === 0 && !renderedMarkdown && planSteps.length === 0 && (
                    <div className={`ide-live ${phase.key === "thinking" || isLive ? "pulse" : ""}`}>
                      <Loader2 size={11} className="spin-icon" />
                      <span>{liveActivity}</span>
                      <span className="ide-live-elapsed">
                        {formatElapsed(turn.startedAt || session.startedAt, null, nowMs)}
                      </span>
                    </div>
                  )}

                  {/* 4b. Borderless IDE Markdown output (streams live and stays on completion) */}
                  {renderedMarkdown && (
                    <IdeMarkdown
                      markdown={renderedMarkdown}
                      compact={compact}
                      conversationId={session.conversationId}
                    />
                  )}

                  {/* 4b-ii. Interactive Artifact / Plan Review Cards (`Proceed` + Inline Markdown Reader) */}
                  {(session.artifacts ?? turn.artifacts ?? []).length > 0 && (
                    <SessionArtifactsList
                      artifacts={session.artifacts ?? turn.artifacts ?? []}
                      session={session}
                      compact={compact}
                      isLatestTurn
                      embeddedPaths={activeEmbeddedPaths}
                    />
                  )}

                  {/* 4c. Keep CLI errors visible even if the agent retries and later succeeds. */}
                  {errorText && (
                    <div className="ide-error-box">
                      <XCircle size={12} />
                      <span>{errorText}</span>
                    </div>
                  )}

                  {/* 5. Antigravity 3-Stage File Changes Card (`8 files changed +826 -136 >` + `[ Review ]`) */}
                  {aggregatedFiles.length > 0 && (
                    <FileChangesCard
                      session={session}
                      files={aggregatedFiles}
                      compact={compact}
                    />
                  )}
                </>
              )}
            </div>
          );
        })}
      </div>

      {/* Floating Jump to Latest Button when scrolled up */}
      {userScrolledUp && (
        <button
          type="button"
          className="ide-jump-bottom-btn"
          onClick={scrollToBottom}
          aria-label="Jump to latest"
          title="Jump to latest"
        >
          <ArrowDown size={14} strokeWidth={2.2} />
        </button>
      )}

      {rewindTargetIdx !== null &&
        createPortal(
          <div
            className="ide-rewind-overlay"
            data-nova-island-hover-region="true"
            style={
              overlayBounds
                ? {
                    left: `${overlayBounds.left}px`,
                    top: `${overlayBounds.top}px`,
                    width: `${overlayBounds.width}px`,
                    height: `${overlayBounds.height}px`,
                    borderRadius: overlayBounds.borderRadius,
                  }
                : { inset: 0 }
            }
            onClick={() => {
              if (!rewindExecuting) closeRewindModal();
            }}
          >
            <div
              className="ide-rewind-confirm-card"
              role="dialog"
              aria-modal="true"
              aria-label="Confirm Undo"
              onClick={(e) => e.stopPropagation()}
            >
              <div className="ide-rewind-confirm-head">
                <strong>Confirm Undo</strong>
                <button
                  type="button"
                  className="ide-rewind-close-btn"
                  aria-label="Close Confirm Undo"
                  disabled={rewindExecuting}
                  onClick={closeRewindModal}
                >
                  <X size={14} />
                </button>
              </div>

              <div className="ide-rewind-confirm-desc">
                {rewindLoading
                  ? "Checking file changes…"
                  : rewindPreview
                    ? !rewindPreview.canRevertCode || rewindTotalFiles === 0
                      ? "This undo action will not make any code changes."
                      : rewindRevertCode
                        ? `Rewinds ${rewindPreview.droppedTurnsCount} turn${
                            rewindPreview.droppedTurnsCount === 1 ? "" : "s"
                          } and reverts ${rewindTotalFiles} file${rewindTotalFiles === 1 ? "" : "s"}.`
                        : "This undo action will not make any code changes."
                    : "Rewinds this turn and restores the prompt."}
              </div>

              {rewindRevertCode &&
                rewindPreview?.canRevertCode &&
                rewindPreviewFileLabels.length > 0 && (
                  <div className="ide-rewind-files">
                    {rewindPreviewFileLabels.slice(0, 3).map((f) => {
                      const base = pathBasename(f.path, f.path);
                      return (
                        <span key={`${f.kind}:${f.path}`} className="workspace-chip" title={f.path}>
                          {f.kind === "delete" ? "− " : "↺ "}
                          {base}
                        </span>
                      );
                    })}
                    {rewindPreviewFileLabels.length > 3 && (
                      <span className="muted-note ide-rewind-more">
                        +{rewindPreviewFileLabels.length - 3} more
                      </span>
                    )}
                  </div>
                )}

              {rewindPreview?.warning && (
                <div className="ide-rewind-warning">{rewindPreview.warning}</div>
              )}

              {rewindError && <div className="ide-rewind-error">{rewindError}</div>}

              <button
                type="button"
                role="checkbox"
                aria-checked={rewindRevertCode}
                className="ide-rewind-checkbox-row"
                disabled={revertToggleDisabled}
                onClick={() => setRewindRevertCode((prev) => !prev)}
              >
                <span className={`ide-rewind-checkbox-box${rewindRevertCode ? " is-checked" : ""}`}>
                  {rewindRevertCode && <Check size={11} strokeWidth={2.6} />}
                </span>
                <span>Revert file changes</span>
              </button>

              <div className="ide-rewind-actions">
                <button
                  type="button"
                  className="ide-rewind-cancel-btn"
                  disabled={rewindExecuting}
                  onClick={closeRewindModal}
                >
                  Cancel
                </button>
                <button
                  type="button"
                  className="ide-rewind-confirm-btn"
                  disabled={rewindLoading || rewindExecuting || Boolean(rewindError)}
                  onClick={() => void executeRewind(rewindTargetIdx, effectiveRevertCode)}
                >
                  <span>{rewindExecuting ? "Working…" : "Confirm"}</span>
                  <CornerDownLeft size={12} />
                </button>
              </div>
            </div>
          </div>,
          document.body
        )}
    </div>
  );
};

