import React, { useEffect, useMemo, useState } from "react";
import {
  ChevronLeft,
  ChevronRight,
  FolderGit2,
  PanelTopOpen,
  X,
} from "lucide-react";
import { AgentSession, PendingApproval, PendingQuestion } from "../types";
import { ApprovalCard } from "./ApprovalCard";
import { QuestionCard } from "./QuestionCard";

type AlertQueueItem =
  | {
      id: string;
      kind: "question";
      conversationId: string;
      workspaceName: string;
      isHeadlessCli: boolean;
      question: PendingQuestion;
    }
  | {
      id: string;
      kind: "approval";
      conversationId: string;
      workspaceName: string;
      isHeadlessCli: boolean;
      approval: PendingApproval;
    };

interface AlertNotificationSurfaceProps {
  pendingQuestions: PendingQuestion[];
  pendingApprovals: PendingApproval[];
  cliSessions: AgentSession[];
  topbarRef: React.RefObject<HTMLDivElement | null>;
  identityMetaRef: React.RefObject<HTMLDivElement | null>;
  controlsRef: React.RefObject<HTMLDivElement | null>;
  bodyRef: React.RefObject<HTMLDivElement | null>;
  onOpenFullIsland: () => void;
  onMinimize: () => void;
}

export const AlertNotificationSurface: React.FC<AlertNotificationSurfaceProps> = ({
  pendingQuestions,
  pendingApprovals,
  cliSessions,
  topbarRef,
  identityMetaRef,
  controlsRef,
  bodyRef,
  onOpenFullIsland,
  onMinimize,
}) => {
  const items = useMemo<AlertQueueItem[]>(
    () => [
      ...pendingQuestions.map((question) => ({
        id: `q:${question.id}`,
        kind: "question" as const,
        conversationId: question.conversationId,
        workspaceName: question.workspaceName,
        isHeadlessCli: Boolean(question.isHeadlessCli),
        question,
      })),
      ...pendingApprovals.map((approval) => ({
        id: `a:${approval.id}`,
        kind: "approval" as const,
        conversationId: approval.conversationId,
        workspaceName: approval.workspaceName,
        isHeadlessCli: Boolean(approval.isHeadlessCli),
        approval,
      })),
    ],
    [pendingApprovals, pendingQuestions]
  );

  const [activeItemId, setActiveItemId] = useState<string | null>(
    () => items[0]?.id ?? null
  );

  const resolvedIndex = useMemo(() => {
    if (items.length === 0) return 0;
    if (activeItemId) {
      const idx = items.findIndex((item) => item.id === activeItemId);
      if (idx >= 0) return idx;
    }
    return 0;
  }, [activeItemId, items]);

  useEffect(() => {
    const resolved = items[resolvedIndex]?.id ?? null;
    if (resolved !== activeItemId) {
      setActiveItemId(resolved);
    }
  }, [activeItemId, items, resolvedIndex]);

  const activeItem = items[resolvedIndex];
  if (!activeItem) return null;

  const isCliOrigin =
    activeItem.isHeadlessCli ||
    cliSessions.some(
      (s) =>
        s.conversationId === activeItem.conversationId ||
        s.cliConversationId === activeItem.conversationId
    );

  const sourceLabel = activeItem.isHeadlessCli
    ? "NOVA"
    : isCliOrigin
      ? "AGY CLI"
      : "Antigravity App";
  const kindLabel = activeItem.kind === "question" ? "Needs Your Choice" : "Approval Needed";

  return (
    <div className="nova-alert-surface" role="dialog" aria-label={kindLabel}>
      <div ref={topbarRef} className="nova-alert-topbar">
        <div className="nova-alert-identity">
          <div className="nova-alert-orb-slot" aria-hidden="true" />
          <div ref={identityMetaRef} className="nova-alert-meta">
            <span className={`nova-alert-source ${isCliOrigin ? "is-nova" : "is-app"}`}>
              <span className="nova-alert-source-dot" aria-hidden="true" />
              {sourceLabel}
            </span>
            <span className="nova-alert-kind">{kindLabel}</span>
            {activeItem.workspaceName && (
              <span className="nova-alert-workspace" title={activeItem.workspaceName}>
                <FolderGit2 size={11} />
                <span>{activeItem.workspaceName}</span>
              </span>
            )}
          </div>
        </div>

        <div ref={controlsRef} className="nova-alert-controls">
          {items.length > 1 && (
            <div className="nova-alert-pager" aria-label="Pending notifications">
              <button
                type="button"
                className="nova-alert-pager-btn"
                disabled={resolvedIndex === 0}
                onClick={() => {
                  const prevItem = items[resolvedIndex - 1];
                  if (prevItem) setActiveItemId(prevItem.id);
                }}
                title="Previous alert"
              >
                <ChevronLeft size={13} />
              </button>
              <span className="nova-alert-pager-count">
                {resolvedIndex + 1}/{items.length}
              </span>
              <button
                type="button"
                className="nova-alert-pager-btn"
                disabled={resolvedIndex + 1 >= items.length}
                onClick={() => {
                  const nextItem = items[resolvedIndex + 1];
                  if (nextItem) setActiveItemId(nextItem.id);
                }}
                title="Next alert"
              >
                <ChevronRight size={13} />
              </button>
            </div>
          )}

          <button
            type="button"
            className="nova-icon-btn nova-alert-icon-btn"
            title="Open Island"
            onClick={(e) => {
              e.stopPropagation();
              onOpenFullIsland();
            }}
          >
            <PanelTopOpen size={13} />
          </button>

          <button
            type="button"
            className="nova-icon-btn nova-alert-icon-btn"
            title="Fold Island"
            onClick={(e) => {
              e.stopPropagation();
              onMinimize();
            }}
          >
            <X size={14} />
          </button>
        </div>
      </div>

      <div ref={bodyRef} className="nova-alert-body">
        {activeItem.kind === "question" ? (
          <QuestionCard key={activeItem.id} pending={activeItem.question} compact />
        ) : (
          <ApprovalCard key={activeItem.id} approval={activeItem.approval} />
        )}
      </div>
    </div>
  );
};
