import React, { useState } from "react";
import { ChevronDown, ChevronRight, ExternalLink, FileDiff, Undo2 } from "lucide-react";
import { AgentSession } from "../../types";
import { novaApi } from "../../lib/novaClient";
import { getFileBadgeMeta } from "../IdeMarkdown";
import { AggregatedFileChange, highlightCodeLine, openAt } from "./telemetryFormat";

export const FileChangesCard: React.FC<{
  session: AgentSession;
  files: AggregatedFileChange[];
  compact: boolean;
}> = ({ session, files, compact }) => {
  const [listOpen, setListOpen] = useState(false);
  const [openDiffKeys, setOpenDiffKeys] = useState<Record<string, boolean>>({});
  const [undoMsg, setUndoMsg] = useState<string | null>(null);

  const totalAdded = files.reduce((acc, f) => acc + f.addedLines, 0);
  const totalRemoved = files.reduce((acc, f) => acc + f.removedLines, 0);

  const toggleFileDiff = (key: string) => {
    setOpenDiffKeys((prev) => ({ ...prev, [key]: !prev[key] }));
  };

  const handleReviewClick = (e: React.MouseEvent) => {
    e.stopPropagation();
    const anyDiffOpen = files.some((f) => openDiffKeys[f.key]);
    if (listOpen && anyDiffOpen) {
      setOpenDiffKeys({});
      setListOpen(false);
      return;
    }
    setListOpen(true);
    const next: Record<string, boolean> = {};
    // Open the first 3 files automatically so Review immediately shows code hunks
    for (const f of files.slice(0, 3)) {
      next[f.key] = true;
    }
    setOpenDiffKeys(next);
  };

  return (
    <div className={`fc-card ${listOpen ? "is-open" : ""}`}>
      {/* Stage 1: Summary Bar (`8 files changed +826 -136 >` + `[ Review ]`) */}
      <div className="fc-summary-bar" onClick={() => setListOpen((v) => !v)}>
        <div className="fc-summary-left">
          <span className="fc-count">
            {files.length} {files.length === 1 ? "file changed" : "files changed"}
          </span>
          <span className="ide-stats">
            <em className="add">+{totalAdded}</em>
            <em className="del">-{totalRemoved}</em>
          </span>
          <span className="fc-chev">
            {listOpen ? <ChevronDown size={12} /> : <ChevronRight size={12} />}
          </span>
        </div>

        <button type="button" className="fc-review-btn" onClick={handleReviewClick}>
          <FileDiff size={12} />
          <span>Review</span>
        </button>
      </div>

      {undoMsg && <div className="ide-note-small fc-undo-msg">{undoMsg}</div>}

      {/* Stage 2: Expanded File Table */}
      {listOpen && (
        <div className="fc-file-list">
          {files.map((f) => {
            const badge = getFileBadgeMeta(f.filePath);
            const diffExpanded = Boolean(openDiffKeys[f.key]);
            const maxGutterLines = compact ? 90 : 180;

            return (
              <div
                key={f.key}
                className={`fc-file-block ${f.reverted ? "is-reverted" : ""}`}
              >
                <div className="fc-file-row" onClick={() => toggleFileDiff(f.key)}>
                  <span className={`ide-badge ${badge.cls}`}>{badge.text}</span>
                  <span className="fc-file-name">{f.fileName}</span>
                  {f.dirPath && <span className="fc-file-dir">{f.dirPath}</span>}

                  <div className="fc-file-right">
                    <span
                      className="fc-row-actions"
                      onClick={(e) => e.stopPropagation()}
                    >
                      <button
                        type="button"
                        className="fc-action-mini"
                        title="Open project workspace & jump to changed line in Antigravity IDE"
                        onClick={() => openAt(f.filePath, f.startLine, session.workspacePath)}
                      >
                        <ExternalLink size={10} /> IDE
                      </button>
                      {f.canUndo && (
                        <button
                          type="button"
                          className="fc-action-mini warn"
                          title="Undo latest edit on this file"
                          onClick={async () => {
                            const r = await novaApi.revertSessionDiff(
                              session.conversationId,
                              f.filePath
                            );
                            setUndoMsg(r.ok ? r.message ?? "Reverted" : r.error ?? "Failed");
                          }}
                        >
                          <Undo2 size={10} /> Undo
                        </button>
                      )}
                    </span>

                    <span className="ide-stats">
                      <em className="add">+{f.addedLines}</em>
                      <em className="del">-{f.removedLines}</em>
                    </span>
                  </div>
                </div>

                {/* Stage 3: Line-Numbered IDE Gutter Diff */}
                {diffExpanded && f.gutterLines.length > 0 && (
                  <div className="fc-gutter-diff">
                    {f.gutterLines.slice(0, maxGutterLines).map((gl, idx) =>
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
                          onClick={() =>
                            openAt(f.filePath, gl.lineNo ?? f.startLine, session.workspacePath)
                          }
                          title={`Click to open ${f.fileName}:${gl.lineNo ?? 1} in Antigravity IDE`}
                        >
                          <span className="fc-ln">{gl.lineNo ?? ""}</span>
                          <span className="fc-bar" />
                          <span className="fc-code">{highlightCodeLine(gl.code)}</span>
                        </div>
                      )
                    )}
                  </div>
                )}
              </div>
            );
          })}
        </div>
      )}
    </div>
  );
};
