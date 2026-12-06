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
  ExternalLink,
  FileDiff,
  FileText,
  HelpCircle,
  Loader2,
  Play,
  Send,
  Terminal,
  Undo2,
  X,
  XCircle,
} from "lucide-react";
import {
  AgentSession,
  FileDiffPreview,
  FocusGroup,
  QuestionExchange,
  SessionArtifact,
  SessionRewindPreview,
  SessionStep,
  SessionTurn,
} from "../types";
import { novaApi } from "../lib/novaClient";
import { AgentEmbedWidget, normalizeEmbedSrcPath } from "./AgentEmbedWidget";
import { extractEmbeddedArtifactPaths, getFileBadgeMeta, IdeMarkdown } from "./IdeMarkdown";

function formatLiveProcessNote(note: string): string {
  const trimmed = note.trim();
  const lower = trimmed.toLowerCase();
  if (
    lower.includes("starting antigravity") ||
    lower.includes("warming up") ||
    lower.includes("starting turn") ||
    lower.includes("connecting to agent")
  ) {
    return "Initializing workspace & hooks…";
  }
  if (lower.includes("connected — preparing") || lower.includes("connected — waiting")) {
    return "Connected — preparing prompt…";
  }
  if (lower.includes("warm session")) {
    return "Warm session — reasoning…";
  }
  if (lower.includes("prompt accepted")) {
    return "Analyzing your request…";
  }
  if (lower.startsWith("running ")) {
    if (/read|open|list|find|search/.test(lower)) return "Opening and searching files…";
    if (/write|edit|patch|replace/.test(lower)) return "Editing files…";
    if (/command|shell|terminal|exec/.test(lower)) return "Running a command…";
    return "Working…";
  }
  if (lower.includes("generating response")) {
    return "Generating response…";
  }
  if (lower.includes("finalizing response")) {
    return "Finalizing response…";
  }
  return trimmed;
}

function getLiveActivityLabel(session: AgentSession, liveNote: string | null): string {
  if (session.status === "waiting_approval") return "Waiting for approval";
  const activeStep = session.steps.find((step) => step.status === "running")
    || [...(session.focusGroups ?? [])].reverse().flatMap((group) => [...group.steps].reverse()).find((step) => step.status === "running");
  if (activeStep) {
    const detail = `${activeStep.verb || "Working"} ${activeStep.summary}`.trim();
    if (detail.length > 82) return `${detail.slice(0, 79).trimEnd()}…`;
    return detail;
  }

  if (session.activeTool) {
    const tool = session.activeTool.trim();
    const lower = tool.toLowerCase();
    if (/read|open|list|find|search/.test(lower)) return "Opening and searching files…";
    if (/write|edit|patch|replace/.test(lower)) return "Editing files…";
    if (/command|shell|terminal|exec|ran/.test(lower)) return "Running a command…";
    if (tool.length > 82) return `${tool.slice(0, 79).trimEnd()}…`;
    return tool;
  }

  if (liveNote) return formatLiveProcessNote(liveNote);
  if (session.latestOutput) return "Writing a response…";
  if (session.latestThinking) return "Analyzing your request…";
  return "Thinking…";
}

interface SessionTelemetryViewProps {
  session: AgentSession;
  compact?: boolean;
  onRewoundPrompt?: (restoredPrompt: string) => void;
}

export function getPhaseLabel(session: AgentSession): {
  key: string;
  label: string;
} {
  const phase = session.phase || (session.status === "completed" ? "done" : session.status);
  if (session.status === "waiting_approval" || phase === "waiting_approval") {
    return { key: "waiting", label: "Waiting Approval" };
  }
  if (session.status === "error" || phase === "error") {
    return { key: "error", label: "Error" };
  }
  if (session.status === "completed" || phase === "done") {
    return { key: "done", label: "Completed" };
  }
  if (phase === "working") {
    return { key: "working", label: "Working" };
  }
  if (phase === "thinking" || session.status === "active") {
    return { key: "thinking", label: "Thinking…" };
  }
  return { key: "idle", label: "Idle" };
}

function formatElapsed(startedAt: string, endedAt: string | null | undefined, nowMs: number): string {
  const sMs = Date.parse(startedAt);
  if (!Number.isFinite(sMs)) return "";
  const eMs = endedAt ? Date.parse(endedAt) : nowMs;
  const endValid = Number.isFinite(eMs) ? eMs : nowMs;
  const totalSec = Math.max(1, Math.round((endValid - sMs) / 1000));
  if (totalSec < 60) return `${totalSec}s`;
  const m = Math.floor(totalSec / 60);
  const s = totalSec % 60;
  return s > 0 ? `${m}m ${s}s` : `${m}m`;
}

function openAt(path: string, line?: number | null, workspacePath?: string | null) {
  void novaApi.openInEditor(
    path,
    line ?? undefined,
    "antigravity",
    workspacePath ?? undefined
  );
}

function formatParentDir(filePath: string): string {
  const normalized = filePath.replace(/\\/g, "/");
  const idx = normalized.lastIndexOf("/");
  if (idx <= 0) return "";
  const dir = normalized.slice(0, idx);
  return dir.startsWith("/") ? dir : `/${dir}`;
}

interface GutterDiffLine {
  kind: "ctx" | "add" | "del" | "sep";
  lineNo: number | null;
  code: string;
}

function parseUnifiedDiffToGutterLines(unifiedDiff: string, fallbackStart?: number | null): GutterDiffLine[] {
  const rawLines = unifiedDiff.split("\n");
  const out: GutterDiffLine[] = [];
  let oldLine = fallbackStart ?? 1;
  let newLine = fallbackStart ?? 1;
  let seenHunk = false;

  for (const raw of rawLines) {
    if (raw.startsWith("--- ") || raw.startsWith("+++ ")) continue;
    const hunkMatch = raw.match(/^@@\s+-(\d+)(?:,\d+)?\s+\+(\d+)(?:,\d+)?\s+@@/);
    if (hunkMatch) {
      if (seenHunk && out.length > 0) {
        out.push({ kind: "sep", lineNo: null, code: "⋯" });
      }
      oldLine = Number(hunkMatch[1]);
      newLine = Number(hunkMatch[2]);
      seenHunk = true;
      continue;
    }
    if (raw.startsWith("@@")) continue;

    if (raw.startsWith("+")) {
      out.push({ kind: "add", lineNo: newLine++, code: raw.slice(1) });
    } else if (raw.startsWith("-")) {
      out.push({ kind: "del", lineNo: oldLine++, code: raw.slice(1) });
    } else if (raw.startsWith(" ")) {
      out.push({ kind: "ctx", lineNo: newLine, code: raw.slice(1) });
      oldLine++;
      newLine++;
    } else if (raw.length > 0) {
      out.push({ kind: "ctx", lineNo: newLine++, code: raw });
      oldLine++;
    }
  }
  return out;
}

/** Lightweight syntax token tinting for the dark IDE gutter diff view (matching Antigravity). */
function highlightCodeLine(code: string): React.ReactNode {
  if (!code) return " ";
  const trimmed = code.trimStart();
  if (trimmed.startsWith("//") || trimmed.startsWith("# ")) {
    return <span className="tok-comment">{code}</span>;
  }
  if (trimmed.startsWith("#[")) {
    return <span className="tok-attr">{code}</span>;
  }

  const tokenRe =
    /("(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'|`(?:\\.|[^`\\])*`)|\b(fn|pub|let|mut|use|if|else|match|return|async|await|struct|impl|enum|for|in|while|const|export|import|from|interface|type|function|void|true|false|null|None|Some|Ok|Err)\b|\b([A-Z][A-Za-z0-9_]*)\b/g;

  const parts: React.ReactNode[] = [];
  let last = 0;
  let m: RegExpExecArray | null;
  let k = 0;

  while ((m = tokenRe.exec(code)) !== null) {
    if (m.index > last) {
      parts.push(code.slice(last, m.index));
    }
    if (m[1] !== undefined) {
      parts.push(
        <span key={k++} className="tok-str">
          {m[1]}
        </span>
      );
    } else if (m[2] !== undefined) {
      parts.push(
        <span key={k++} className="tok-kw">
          {m[2]}
        </span>
      );
    } else if (m[3] !== undefined) {
      parts.push(
        <span key={k++} className="tok-type">
          {m[3]}
        </span>
      );
    }
    last = m.index + m[0].length;
  }
  if (last < code.length) {
    parts.push(code.slice(last));
  }
  return parts;
}

interface AggregatedFileChange {
  key: string;
  filePath: string;
  fileName: string;
  dirPath: string;
  addedLines: number;
  removedLines: number;
  startLine: number | null;
  canUndo: boolean;
  reverted: boolean;
  gutterLines: GutterDiffLine[];
}

function normalizePathForDedup(filePath?: string | null): string {
  return (filePath ?? "").replace(/\\/g, "/").replace(/\/+$/, "").toLowerCase();
}

function stepsMatchAction(a: SessionStep, b: SessionStep): boolean {
  if (
    (a.toolName ?? "") !== (b.toolName ?? "") ||
    (a.verb ?? "") !== (b.verb ?? "") ||
    a.summary !== b.summary ||
    (a.lineRange ?? "") !== (b.lineRange ?? "")
  ) {
    return false;
  }
  const pa = normalizePathForDedup(a.filePath);
  const pb = normalizePathForDedup(b.filePath);
  if (pa && pb && pa !== pb) return false;
  if (a.detail && b.detail && a.detail !== b.detail) return false;
  return true;
}

function mergeStepIntoList(dst: SessionStep[], incoming: SessionStep): void {
  if (incoming.callId) {
    const byCallId = dst.find((s) => s.callId === incoming.callId);
    if (byCallId) {
      if (incoming.event !== "Transcript") {
        byCallId.event = incoming.event;
        byCallId.status = incoming.status;
        byCallId.timestamp = incoming.timestamp;
      }
      if (incoming.detail != null) byCallId.detail = incoming.detail;
      if (incoming.filePath != null) byCallId.filePath = incoming.filePath;
      if (incoming.startLine != null) byCallId.startLine = incoming.startLine;
      if (incoming.addedLines != null) {
        byCallId.addedLines = incoming.addedLines;
        byCallId.removedLines = incoming.removedLines;
      }
      if (incoming.unifiedDiff != null) {
        byCallId.unifiedDiff = incoming.unifiedDiff;
      }
      return;
    }

    const trIdx = dst.findIndex(
      (s) => !s.callId && s.event === "Transcript" && stepsMatchAction(s, incoming)
    );
    if (trIdx >= 0) {
      const prevDiff = dst[trIdx].unifiedDiff;
      dst[trIdx] = { ...incoming, unifiedDiff: incoming.unifiedDiff ?? prevDiff };
      return;
    }
  } else if (incoming.event === "Transcript") {
    const hookMatches = dst.filter((s) => Boolean(s.callId) && stepsMatchAction(s, incoming)).length;
    const trMatches = dst.filter(
      (s) => !s.callId && s.event === "Transcript" && stepsMatchAction(s, incoming)
    ).length;
    if (hookMatches > trMatches) {
      if (incoming.unifiedDiff) {
        const match = dst.find(
          (s) => Boolean(s.callId) && !s.unifiedDiff && stepsMatchAction(s, incoming)
        );
        if (match) match.unifiedDiff = incoming.unifiedDiff;
      }
      return;
    }
  }

  if (dst.some((s) => s.id === incoming.id)) return;
  dst.push({ ...incoming });
}

export function deduplicateFocusGroups(rawGroups: FocusGroup[]): FocusGroup[] {
  const out: FocusGroup[] = [];
  for (const grp of rawGroups) {
    const cleanSteps: SessionStep[] = [];
    for (const st of grp.steps) {
      mergeStepIntoList(cleanSteps, st);
    }

    const prev = out[out.length - 1];
    const sameTitle =
      prev && prev.title.trim().toLowerCase() === grp.title.trim().toLowerCase();
    const canCombine = prev && (prev.steps.length === 0 || !grp.preText);

    if (prev && canCombine && (sameTitle || (!prev.explicitFocus && prev.steps.length === 0))) {
      if (grp.explicitFocus) {
        prev.title = grp.title;
        prev.explicitFocus = true;
      }
      if (grp.preText) {
        prev.preText = prev.preText ? `${prev.preText}\n\n${grp.preText}` : grp.preText;
      }
      prev.endedAt = grp.endedAt;
      for (const st of cleanSteps) {
        mergeStepIntoList(prev.steps, st);
      }
    } else {
      out.push({
        ...grp,
        steps: cleanSteps,
      });
    }
  }
  return out;
}

function aggregateSessionDiffs(diffs: FileDiffPreview[]): AggregatedFileChange[] {
  // `session.diffs` stores newest-first; iterate chronological (oldest -> newest)
  const chronological = [...diffs].reverse();
  const byFile = new Map<string, AggregatedFileChange>();
  const seenHunksByFile = new Map<string, Set<string>>();

  for (const d of chronological) {
    if (d.addedLines === 0 && d.removedLines === 0 && !d.unifiedDiff.trim()) continue;
    const normKey = d.filePath.replace(/\\/g, "/").toLowerCase();
    const diffSig = d.unifiedDiff.trim();
    if (!d.reverted && diffSig) {
      let seenSet = seenHunksByFile.get(normKey);
      if (!seenSet) {
        seenSet = new Set<string>();
        seenHunksByFile.set(normKey, seenSet);
      }
      if (seenSet.has(diffSig)) continue;
      seenSet.add(diffSig);
    }
    const parsedLines = parseUnifiedDiffToGutterLines(d.unifiedDiff, d.startLine);
    const existing = byFile.get(normKey);

    if (!existing) {
      const fileName = d.filePath.split(/[/\\]/).pop() || d.filePath;
      byFile.set(normKey, {
        key: normKey,
        filePath: d.filePath,
        fileName,
        dirPath: formatParentDir(d.filePath),
        addedLines: d.addedLines,
        removedLines: d.removedLines,
        startLine: d.startLine ?? null,
        canUndo: !d.reverted && d.undoTarget != null && d.undoReplacement != null,
        reverted: Boolean(d.reverted),
        gutterLines: parsedLines,
      });
    } else {
      existing.addedLines += d.addedLines;
      existing.removedLines += d.removedLines;
      if (d.startLine && (!existing.startLine || d.startLine < existing.startLine)) {
        existing.startLine = d.startLine;
      }
      existing.canUndo = !d.reverted && d.undoTarget != null && d.undoReplacement != null;
      existing.reverted = Boolean(d.reverted);
      if (parsedLines.length > 0) {
        if (existing.gutterLines.length > 0) {
          existing.gutterLines.push({ kind: "sep", lineNo: null, code: "⋯" });
        }
        existing.gutterLines.push(...parsedLines);
      }
    }
  }

  return Array.from(byFile.values());
}

const StepRow: React.FC<{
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

const FocusGroupSection: React.FC<{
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

/** 3-Stage Antigravity File Changes Card (Summary Pill -> File List -> Line-Numbered Gutter Diff) */
const FileChangesCard: React.FC<{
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

/** Settled Q&A summary card for completed `ask_question` exchanges in a turn */
const AnsweredQuestionExchangeCard: React.FC<{
  exchange: QuestionExchange;
}> = ({ exchange }) => {
  return (
    <div className="ide-qexchange-card">
      <div className="ide-qexchange-header">
        <HelpCircle size={12.5} className="ide-qexchange-icon" />
        <span>
          {exchange.skipped
            ? "Questions skipped (used recommended defaults)"
            : "Questions answered"}
        </span>
      </div>
      <div className="ide-qexchange-list">
        {exchange.questions.map((q, idx) => {
          const ans = exchange.answers[idx]?.trim() || "";
          return (
            <div key={`${exchange.id}-${idx}`} className="ide-qexchange-row">
              <div className="ide-qexchange-q">
                <span className="ide-qexchange-idx">{idx + 1}</span>
                <span>{q.question}</span>
              </div>
              <div className={`ide-qexchange-a ${!ans || exchange.skipped ? "is-skipped" : ""}`}>
                {exchange.skipped || !ans ? "Skipped" : ans}
              </div>
            </div>
          );
        })}
      </div>
    </div>
  );
};

/** Interactive Antigravity Artifact / Implementation Plan Card with inline Markdown or HTML preview & 1-click Proceed */
const SessionArtifactsList: React.FC<{
  artifacts: SessionArtifact[];
  session: AgentSession;
  compact: boolean;
  isLatestTurn: boolean;
  embeddedPaths?: Set<string>;
}> = ({ artifacts, session, compact, isLatestTurn, embeddedPaths }) => {
  const [expandedPaths, setExpandedPaths] = useState<Record<string, boolean>>({});
  const [loadedContent, setLoadedContent] = useState<Record<string, string>>({});
  const [loadingPaths, setLoadingPaths] = useState<Record<string, boolean>>({});
  const [loadErrors, setLoadErrors] = useState<Record<string, string>>({});
  const [feedbackOpenPaths, setFeedbackOpenPaths] = useState<Record<string, boolean>>({});
  const [feedbackDrafts, setFeedbackDrafts] = useState<Record<string, string>>({});
  const [sendingAction, setSendingAction] = useState<Record<string, boolean>>({});
  const [sentNotice, setSentNotice] = useState<Record<string, string>>({});

  const visibleArtifacts = useMemo(
    () =>
      artifacts.filter((a) => {
        if (a.requestFeedback) return true;
        if (a.userFacing === false) return false;
        if (embeddedPaths && embeddedPaths.size > 0) {
          const norm = normalizeEmbedSrcPath(a.path)
            .replace(/\\/g, "/")
            .replace(/\/+$/, "")
            .toLowerCase();
          if (embeddedPaths.has(norm)) return false;
        }
        return true;
      }),
    [artifacts, embeddedPaths]
  );

  if (visibleArtifacts.length === 0) return null;

  const isHtmlArtifact = (art: SessionArtifact) =>
    /\.(html|htm)$/i.test(art.fileName || art.path);

  const togglePreview = async (art: SessionArtifact) => {
    const key = art.path;
    const nextOpen = !expandedPaths[key];
    setExpandedPaths((prev) => ({ ...prev, [key]: nextOpen }));
    if (isHtmlArtifact(art)) {
      return;
    }
    if (nextOpen && loadedContent[key] === undefined && !loadingPaths[key]) {
      setLoadingPaths((prev) => ({ ...prev, [key]: true }));
      try {
        const res = await novaApi.readArtifact(art.path, session.conversationId);
        if (res.ok && typeof res.content === "string") {
          setLoadedContent((prev) => ({ ...prev, [key]: res.content! }));
          setLoadErrors((prev) => {
            const copy = { ...prev };
            delete copy[key];
            return copy;
          });
        } else {
          setLoadErrors((prev) => ({
            ...prev,
            [key]: res.error || "Unable to load artifact preview",
          }));
        }
      } catch (err) {
        setLoadErrors((prev) => ({ ...prev, [key]: String(err) }));
      } finally {
        setLoadingPaths((prev) => ({ ...prev, [key]: false }));
      }
    }
  };

  const sendArtifactReply = async (art: SessionArtifact, text: string, label: string) => {
    const key = art.path;
    if (!text.trim() || sendingAction[key]) return;
    setSendingAction((prev) => ({ ...prev, [key]: true }));
    try {
      const res = await novaApi.sendSessionPrompt({
        workspacePath: session.workspacePath,
        conversationId: session.conversationId,
        prompt: text.trim(),
      });
      if (res.ok) {
        setSentNotice((prev) => ({ ...prev, [key]: label }));
        setFeedbackOpenPaths((prev) => ({ ...prev, [key]: false }));
        setFeedbackDrafts((prev) => ({ ...prev, [key]: "" }));
      }
    } finally {
      setSendingAction((prev) => ({ ...prev, [key]: false }));
    }
  };

  return (
    <div className="ide-artifacts-stack">
      {visibleArtifacts.map((art) => {
        const key = art.path;
        const isHtml = isHtmlArtifact(art);
        const isOpen = Boolean(expandedPaths[key]);
        const isLoading = Boolean(loadingPaths[key]);
        const content = loadedContent[key];
        const err = loadErrors[key];
        const feedbackOpen = Boolean(feedbackOpenPaths[key]);
        const feedbackText = feedbackDrafts[key] ?? "";
        const isBusy = Boolean(sendingAction[key]);
        const notice = sentNotice[key];

        return (
          <div
            key={key}
            className={`ide-artifact-card ${art.requestFeedback ? "needs-feedback" : ""} ${
              isOpen ? "is-open" : ""
            }`}
          >
            <div className="ide-artifact-top" onClick={() => void togglePreview(art)}>
              <div className="ide-artifact-title-group">
                <span className="ide-artifact-badge">
                  <FileText size={12} />
                </span>
                <span className="ide-artifact-name">{art.fileName}</span>
                {art.requestFeedback && (
                  <span className="ide-artifact-review-pill">Review requested</span>
                )}
              </div>

              <div className="ide-artifact-actions" onClick={(e) => e.stopPropagation()}>
                <button
                  type="button"
                  className="fc-action-mini"
                  onClick={() => void togglePreview(art)}
                >
                  {isOpen ? <ChevronDown size={10} /> : <ChevronRight size={10} />}
                  <span>{isOpen ? "Hide" : isHtml ? "Preview" : "Read"}</span>
                </button>
                <button
                  type="button"
                  className="fc-action-mini"
                  onClick={() => openAt(art.path, undefined, session.workspacePath)}
                  title={art.path}
                >
                  <ExternalLink size={10} /> IDE
                </button>
                {art.requestFeedback && isLatestTurn && !notice && (
                  <>
                    <button
                      type="button"
                      className="fc-action-mini"
                      disabled={isBusy}
                      onClick={() =>
                        setFeedbackOpenPaths((prev) => ({ ...prev, [key]: !prev[key] }))
                      }
                    >
                      <span>Comment</span>
                    </button>
                    <button
                      type="button"
                      className="ide-artifact-proceed-btn"
                      disabled={isBusy}
                      onClick={() => void sendArtifactReply(art, "Proceed", "Proceed sent")}
                    >
                      <Play size={10} />
                      <span>Proceed</span>
                    </button>
                  </>
                )}
                {notice && <span className="ide-artifact-sent-pill">{notice}</span>}
              </div>
            </div>

            {art.summary && <div className="ide-artifact-summary">{art.summary}</div>}

            {feedbackOpen && (
              <div className="ide-artifact-feedback-bar">
                <input
                  type="text"
                  className="nova-input nova-input-xs"
                  value={feedbackText}
                  placeholder={`Add feedback on ${art.fileName}…`}
                  onChange={(e) =>
                    setFeedbackDrafts((prev) => ({ ...prev, [key]: e.target.value }))
                  }
                  onKeyDown={(e) => {
                    if (e.key === "Enter" && feedbackText.trim()) {
                      e.preventDefault();
                      void sendArtifactReply(
                        art,
                        `Feedback on ${art.fileName}: ${feedbackText.trim()}`,
                        "Feedback sent"
                      );
                    }
                  }}
                />
                <button
                  type="button"
                  className="ide-artifact-proceed-btn"
                  disabled={isBusy || !feedbackText.trim()}
                  onClick={() =>
                    void sendArtifactReply(
                      art,
                      `Feedback on ${art.fileName}: ${feedbackText.trim()}`,
                      "Feedback sent"
                    )
                  }
                >
                  <Send size={10} />
                  <span>Send</span>
                </button>
              </div>
            )}

            {isOpen && (
              <div className={`ide-artifact-body ${isHtml ? "is-html-embed" : ""}`}>
                {isHtml ? (
                  <AgentEmbedWidget
                    srcPath={art.path}
                    conversationId={session.conversationId}
                    compact={compact}
                    inline={false}
                    title={art.fileName}
                  />
                ) : (
                  <>
                    {isLoading && (
                      <div className="ide-live">
                        <Loader2 size={11} className="spin-icon" />
                        <span>Loading artifact…</span>
                      </div>
                    )}
                    {err && (
                      <div className="ide-error-box">
                        <XCircle size={12} />
                        <span>{err}</span>
                      </div>
                    )}
                    {!isLoading && !err && content !== undefined && (
                      <IdeMarkdown
                        markdown={content}
                        compact={compact}
                        conversationId={session.conversationId}
                      />
                    )}
                  </>
                )}
              </div>
            )}
          </div>
        );
      })}
    </div>
  );
};

const PastTurnLogsSection: React.FC<{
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

export function normalizePromptForDisplay(raw: string): string {
  let cur = raw.replace(/\r\n?/g, "\n").replace(/^\n+|\s+$/g, "");
  if (!cur.trim()) return "";

  // 1. Strip `<NOVA_HANDOFF_CONTEXT>...</NOVA_HANDOFF_CONTEXT>`
  cur = cur
    .replace(/^\s*<NOVA_HANDOFF_CONTEXT>[\s\S]*?<\/NOVA_HANDOFF_CONTEXT>[ \t]*\n*/i, "")
    .replace(/^\n+|\s+$/g, "");

  // 2. Strip legacy `[Context from preceding Antigravity IDE session ...]\n\n` prefix
  if (cur.trimStart().startsWith("[Context from preceding Antigravity IDE session")) {
    const trimmedCur = cur.trimStart();
    const summaryAnchor = Math.max(0, trimmedCur.indexOf("Last assistant summary:"));
    const tail = trimmedCur.slice(summaryAnchor);
    const dblClose = tail.indexOf("]\n\n");
    if (dblClose >= 0) {
      const after = tail.slice(dblClose + 3).replace(/^\n+|\s+$/g, "");
      if (after.trim()) cur = after;
    } else {
      const singleClose = tail.indexOf("]\n");
      if (singleClose >= 0) {
        const after = tail.slice(singleClose + 2).replace(/^\n+|\s+$/g, "");
        if (after.trim()) cur = after;
      }
    }
  }

  // 3. Clean NOVA's internal screenshot/images instruction suffix
  cur = cur.replace(
    /\n\n\[Attached Screenshot:\s*`([^`]+)`\s*—\s*inspect this image file[^\]]*\]$/,
    (_m, fullPath: string) => {
      const base = fullPath.split(/[/\\]/).pop() || "snip.png";
      return `\n\n📎 Attached screenshot: \`${base}\``;
    }
  );
  cur = cur.replace(
    /\n\n\[Attached Images — inspect each image file with read_file:\n([\s\S]*?)\]$/,
    (_m, listBlock: string) => {
      const names = Array.from(listBlock.matchAll(/`([^`]+)`/g)).map(
        (m) => `\`${m[1].split(/[/\\]/).pop() || "image.png"}\``
      );
      return names.length > 0 ? `\n\n📎 Attached images: ${names.join(", ")}` : "";
    }
  );

  // 4. Fallback for pre-truncated legacy handoff strings with no trailing prompt
  if (cur.trimStart().startsWith("[Context from preceding Antigravity IDE session")) {
    cur = cur
      .trim()
      .replace(/^\[/, "")
      .replace(/\]$/, "")
      .replace(/\s*Last user request:\s*/g, "\nLast user request: ")
      .replace(/\s*Last assistant summary:\s*/g, "\nLast assistant summary: ");
  }

  return cur;
}

function formatPromptRelativeAge(iso?: string | null): string | null {
  if (!iso) return null;
  const ms = Date.parse(iso);
  if (!Number.isFinite(ms)) return null;
  const diffSec = Math.max(0, Math.floor((Date.now() - ms) / 1000));
  if (diffSec < 45) return "just now";
  const mins = Math.floor(diffSec / 60);
  if (mins < 60) return `${mins}m ago`;
  const hours = Math.floor(mins / 60);
  if (hours < 24) return `${hours}h ago`;
  const days = Math.floor(hours / 24);
  return `${days}d ago`;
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

  const relAge = formatPromptRelativeAge(startedAt);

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
                      const base = f.path.split(/[\\/]/).pop() || f.path;
                      return (
                        <span key={`${f.kind}:${f.path}`} className="workspace-chip" title={f.path}>
                          {f.kind === "delete" ? "− " : "↺ "}
                          {base}
                        </span>
                      );
                    })}
                    {rewindPreviewFileLabels.length > 3 && (
                      <span className="muted-note" style={{ fontSize: 11 }}>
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
