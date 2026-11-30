import React, { useEffect, useMemo, useState } from "react";
import {
  ChevronLeft,
  ChevronRight,
  FolderGit2,
  PanelTopOpen,
  X,
} from "lucide-react";
import { AgentSession, PendingApproval, PendingQuestion } from "../types";
import { Nova } from "./Nova";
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
  soundEnabled: boolean;
  topbarRef: React.RefObject<HTMLDivElement | null>;
  bodyRef: React.RefObject<HTMLDivElement | null>;
  novaActiveRef: React.MutableRefObject<boolean>;
  novaWakeRef: React.MutableRefObject<(() => void) | null>;
  morphingRef: React.MutableRefObject<boolean>;
  onOpenFullIsland: () => void;
  onMinimize: () => void;
}

export const AlertNotificationSurface: React.FC<AlertNotificationSurfaceProps> = ({
  pendingQuestions,
  pendingApprovals,
  cliSessions,
  soundEnabled,
  topbarRef,
  bodyRef,
  novaActiveRef,
  novaWakeRef,
  morphingRef,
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

  const [activeIndex, setActiveIndex] = useState(0);

  useEffect(() => {
    setActiveIndex((prev) => {
      if (items.length === 0) return 0;
      return Math.min(prev, items.length - 1);
    });
  }, [items.length]);

  const activeItem = items[Math.min(activeIndex, Math.max(0, items.length - 1))];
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
          <Nova
            state="alert"
            size={26}
            renderScale={2}
            soundEnabled={soundEnabled}
            activeRef={novaActiveRef}
            wakeRef={novaWakeRef}
            morphingRef={morphingRef}
          />
          <div className="nova-alert-meta">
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

        <div className="nova-alert-controls">
          {items.length > 1 && (
            <div className="nova-alert-pager" aria-label="Pending notifications">
              <button
                type="button"
                className="nova-alert-pager-btn"
                disabled={activeIndex === 0}
                onClick={() => setActiveIndex((i) => Math.max(0, i - 1))}
                title="Previous alert"
              >
                <ChevronLeft size={13} />
              </button>
              <span className="nova-alert-pager-count">
                {activeIndex + 1}/{items.length}
              </span>
              <button
                type="button"
                className="nova-alert-pager-btn"
                disabled={activeIndex + 1 >= items.length}
                onClick={() => setActiveIndex((i) => Math.min(items.length - 1, i + 1))}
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
