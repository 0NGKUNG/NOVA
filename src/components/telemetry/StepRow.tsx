import React, { useMemo, useState } from "react";
import { ChevronDown, ChevronRight, ExternalLink, Loader2, XCircle } from "lucide-react";
import { FileDiffPreview, SessionStep } from "../../types";
import { getFileBadgeMeta } from "../IdeMarkdown";
import { highlightCodeLine, openAt, parseUnifiedDiffToGutterLines } from "./telemetryFormat";

export const StepRow: React.FC<{
  st: SessionStep;
  turnDiffs: FileDiffPreview[];
  workspacePath: string;
  compact: boolean;
}> = ({ st, turnDiffs, workspacePath, compact }) => {
  const [cmdOpen, setCmdOpen] = useState(false);
  const [diffOpen, setDiffOpen] = useState(false);
  const badge = getFileBadgeMeta(st.filePath, st.verb);
  const hasStats = (st.addedLines ?? 0) > 0 || (st.removedLines ?? 0) > 0;
  const isFileLink = Boolean(st.filePath);
  const isExpandableCmd = !isFileLink && st.verb === "Ran" && Boolean(st.detail);

  const resolvedDiff = useMemo(() => {
    if (st.unifiedDiff && st.unifiedDiff.trim()) return st.unifiedDiff;
    if (st.filePath && hasStats) {
      const targetNorm = st.filePath.replace(/\\/g, "/").toLowerCase();
      const matched = turnDiffs.find(
        (d) => d.filePath.replace(/\\/g, "/").toLowerCase() === targetNorm && d.unifiedDiff.trim()
      );
      if (matched) return matched.unifiedDiff;
    }
    return null;
  }, [st.unifiedDiff, st.filePath, hasStats, turnDiffs]);

  const hasInlineDiff = Boolean(resolvedDiff);
  const gutterLines = useMemo(
    () => (diffOpen && resolvedDiff ? parseUnifiedDiffToGutterLines(resolvedDiff, st.startLine) : []),
    [diffOpen, resolvedDiff, st.startLine]
  );

  const handleRowClick = () => {
    if (hasInlineDiff) {
      setDiffOpen((v) => !v);
    } else if (isExpandableCmd) {
      setCmdOpen((v) => !v);
    } else if (isFileLink && st.filePath) {
      openAt(st.filePath, st.startLine, workspacePath);
    }
  };

  const maxLines = compact ? 70 : 140;

  return (
    <div className={`ide-step-wrap ${diffOpen ? "is-diff-open" : ""}`}>
      <div
        className={`ide-row st-${st.status} ${
          hasInlineDiff || isExpandableCmd || isFileLink ? "is-link" : ""
        }`}
        onClick={hasInlineDiff || isExpandableCmd || isFileLink ? handleRowClick : undefined}
        title={
          hasInlineDiff
            ? "Click to inspect inline diff (or click IDE to jump to workspace line)"
            : st.filePath ?? st.detail ?? st.summary
        }
      >
        <span className="ide-verb">{st.verb || "Ran"}</span>
        {st.verb !== "Ran" && <span className={`ide-badge ${badge.cls}`}>{badge.text}</span>}
        <span className="ide-target">{st.summary}</span>
        {st.lineRange && <span className="ide-range">{st.lineRange}</span>}
        {hasStats && (
          <span className="ide-stats">
            <em className="add">+{st.addedLines ?? 0}</em>
            <em className="del">-{st.removedLines ?? 0}</em>
          </span>
        )}
        {(hasInlineDiff || isExpandableCmd) && (
          <span className="ide-cmd-chev">
            {(hasInlineDiff ? diffOpen : cmdOpen) ? (
              <ChevronDown size={11} />
            ) : (
              <ChevronRight size={11} />
            )}
          </span>
        )}
        {isFileLink && st.filePath && (
          <button
            type="button"
            className="ide-step-ide-btn"
            title="Open workspace folder & jump to line in Antigravity IDE"
            onClick={(e) => {
              e.stopPropagation();
              openAt(st.filePath!, st.startLine, workspacePath);
            }}
          >
            <ExternalLink size={9.5} /> IDE
          </button>
        )}
        <span className="ide-state">
          {st.status === "running" && <Loader2 size={10} className="spin-icon" />}
          {st.status === "waiting" && <span className="step-dot step-dot-waiting" />}
          {st.status === "error" && <XCircle size={10} className="step-icon-error" />}
        </span>
      </div>
      {cmdOpen && st.detail && <code className="ide-cmd-expanded">$ {st.detail}</code>}
      {diffOpen && gutterLines.length > 0 && st.filePath && (
        <div className="ide-step-diff">
          <div className="ide-step-diff-bar">
            <span className="ide-step-diff-path">{st.filePath}</span>
            <button
              type="button"
              className="fc-action-mini"
              title="Open project workspace & navigate to changed line in Antigravity IDE"
              onClick={() => openAt(st.filePath!, st.startLine, workspacePath)}
            >
              <ExternalLink size={10} /> Jump to IDE
            </button>
          </div>
          <div className="fc-gutter-diff">
            {gutterLines.slice(0, maxLines).map((gl, idx) =>
              gl.kind === "sep" ? (
                <div key={idx} className="fc-gutter-sep">
                  <span className="fc-ln">⋯</span>
                  <span className="fc-bar" />
                  <span className="fc-code"> </span>
                </div>
              ) : (
                <div
                  key={idx}
                  className={`fc-gutter-row kind-${gl.kind}`}
                  onClick={() => openAt(st.filePath!, gl.lineNo ?? st.startLine, workspacePath)}
                  title={`Click to open ${st.summary}:${gl.lineNo ?? 1} in Antigravity IDE`}
                >
                  <span className="fc-ln">{gl.lineNo ?? ""}</span>
                  <span className="fc-bar" />
                  <span className="fc-code">{highlightCodeLine(gl.code)}</span>
                </div>
              )
            )}
          </div>
        </div>
      )}
    </div>
  );
};
