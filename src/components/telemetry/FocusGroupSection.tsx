import React, { useEffect, useRef, useState } from "react";
import { ChevronDown, ChevronRight } from "lucide-react";
import { FileDiffPreview, FocusGroup } from "../../types";
import { IdeMarkdown } from "../IdeMarkdown";
import { formatElapsed } from "./telemetryFormat";
import { StepRow } from "./StepRow";

export const FocusGroupSection: React.FC<{
  group: FocusGroup;
  isLatest: boolean;
  isLiveSession: boolean;
  nowMs: number;
  compact: boolean;
  workspacePath: string;
  turnDiffs: FileDiffPreview[];
  conversationId?: string | null;
}> = ({
    group,
    isLatest,
    isLiveSession,
    nowMs,
    compact,
    workspacePath,
    turnDiffs,
    conversationId,
  }) => {
  const isRunningGroup = isLatest && isLiveSession && !group.endedAt;
  // Steps and processes auto-collapse by default. Only open while actively running.
  const [open, setOpen] = useState<boolean>(() => Boolean(isRunningGroup));
  const [userToggled, setUserToggled] = useState(false);
  const wasRunningRef = useRef(isRunningGroup);
  const stepsScrollRef = useRef<HTMLDivElement | null>(null);
  const [stepsScrolledUp, setStepsScrolledUp] = useState(false);

  useEffect(() => {
    // When the process finishes (was running, now completed), auto-collapse all processes!
    if (wasRunningRef.current && !isRunningGroup) {
      setOpen(false);
      setUserToggled(false);
    } else if (!userToggled) {
      setOpen(Boolean(isRunningGroup));
    }
    wasRunningRef.current = isRunningGroup;
  }, [isRunningGroup, userToggled]);

  useEffect(() => {
    if (open && isRunningGroup && !stepsScrolledUp && stepsScrollRef.current) {
      stepsScrollRef.current.scrollTop = stepsScrollRef.current.scrollHeight;
    }
  }, [open, isRunningGroup, stepsScrolledUp, group.steps.length]);

  const durationLabel = formatElapsed(group.startedAt, group.endedAt, nowMs);

  return (
    <>
      {group.preText && (
        <div className="fg-pre-text">
          <IdeMarkdown
            markdown={group.preText}
            compact={compact}
            conversationId={conversationId}
          />
        </div>
      )}
      {group.steps.length > 0 || isRunningGroup ? (
        <div className={`fg-group ${isRunningGroup ? "is-live" : ""} ${open ? "is-open" : ""}`}>
          <button
            type="button"
            className="fg-header"
            onClick={() => {
              setUserToggled(true);
              setOpen((v) => !v);
            }}
          >
            <span className="fg-title">{group.title}</span>
            {durationLabel && <span className="fg-time">{durationLabel}</span>}
            <span className="fg-chevron">
              {open ? <ChevronDown size={12} /> : <ChevronRight size={12} />}
            </span>
          </button>

          {open && group.steps.length > 0 && (
            <div
              ref={stepsScrollRef}
              className={`fg-steps ${compact ? "is-compact" : ""}`}
              onScroll={(e) => {
                const el = e.currentTarget;
                const nearBottom = el.scrollHeight - el.scrollTop - el.clientHeight <= 24;
                setStepsScrolledUp(!nearBottom);
              }}
            >
              {group.steps.map((st) => (
                <StepRow
                  key={st.id}
                  st={st}
                  turnDiffs={turnDiffs}
                  workspacePath={workspacePath}
                  compact={compact}
                />
              ))}
            </div>
          )}
        </div>
      ) : null}
    </>
  );
};
