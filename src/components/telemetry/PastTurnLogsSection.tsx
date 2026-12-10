import React, { useMemo } from "react";
import { Terminal } from "lucide-react";
import { AgentSession, SessionTurn } from "../../types";
import { extractEmbeddedArtifactPaths, IdeMarkdown } from "../IdeMarkdown";
import { aggregateSessionDiffs, deduplicateFocusGroups } from "./telemetryFormat";
import { FocusGroupSection } from "./FocusGroupSection";
import { FileChangesCard } from "./FileChangesCard";
import { AnsweredQuestionExchangeCard, SessionArtifactsList } from "./SessionArtifactsList";

export const PastTurnLogsSection: React.FC<{
  turn: SessionTurn;
  session: AgentSession;
  nowMs: number;
  compact: boolean;
}> = ({ turn, session, nowMs, compact }) => {
  const pastGroups = useMemo(
    () => deduplicateFocusGroups(turn.focusGroups ?? []),
    [turn.focusGroups]
  );
  const pastDiffs = turn.diffs ?? [];
  const pastFiles = useMemo(() => aggregateSessionDiffs(pastDiffs), [pastDiffs]);
  const pastQuestions = turn.questionExchanges ?? [];
  const pastArtifacts = turn.artifacts ?? [];
  const pastEmbeddedPaths = useMemo(
    () => extractEmbeddedArtifactPaths(turn.assistantOutput),
    [turn.assistantOutput]
  );

  const stepCount = useMemo(() => {
    const counted = pastGroups.reduce((acc, g) => acc + g.steps.length, 0);
    return counted > 0 ? counted : turn.toolCallsCount ?? 0;
  }, [pastGroups, turn.toolCallsCount]);

  const fileCount = pastFiles.length > 0 ? pastFiles.length : turn.filesTouchedCount ?? 0;
  const hasRichLogs =
    pastGroups.length > 0 ||
    pastFiles.length > 0 ||
    pastQuestions.length > 0 ||
    pastArtifacts.length > 0;
  const hasSummaryBadge = !hasRichLogs && (stepCount > 0 || fileCount > 0);

  if (!hasRichLogs && !hasSummaryBadge && !turn.assistantOutput) {
    return null;
  }

  const summaryLabel = `${stepCount} ${stepCount === 1 ? "tool" : "tools"} executed${
    fileCount ? ` • ${fileCount} ${fileCount === 1 ? "file" : "files"} touched` : ""
  }`;

  return (
    <>
      {hasSummaryBadge && (
        <div className="ide-past-tools-badge">
          <Terminal size={10} />
          <span>{summaryLabel}</span>
        </div>
      )}

      {pastGroups.length > 0 && (
        <div className="fg-list">
          {pastGroups.map((grp, gidx) => (
            <FocusGroupSection
              key={grp.id}
              group={grp}
              isLatest={gidx === pastGroups.length - 1}
              isLiveSession={false}
              nowMs={nowMs}
              compact={compact}
              workspacePath={session.workspacePath}
              turnDiffs={pastDiffs}
              conversationId={session.conversationId}
            />
          ))}
        </div>
      )}

      {pastQuestions.map((qx) => (
        <AnsweredQuestionExchangeCard key={qx.id} exchange={qx} />
      ))}

      {turn.assistantOutput && (
        <IdeMarkdown
          markdown={turn.assistantOutput}
          compact={compact}
          conversationId={session.conversationId}
        />
      )}

      {pastArtifacts.length > 0 && (
        <SessionArtifactsList
          artifacts={pastArtifacts}
          session={session}
          compact={compact}
          isLatestTurn={false}
          embeddedPaths={pastEmbeddedPaths}
        />
      )}

      {pastFiles.length > 0 && (
        <FileChangesCard
          session={session}
          files={pastFiles}
          compact={compact}
        />
      )}
    </>
  );
};
