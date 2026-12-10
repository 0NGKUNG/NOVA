import React from "react";
import { AgentSession, FileDiffPreview, FocusGroup, SessionStep } from "../../types";
import { novaApi } from "../../lib/novaClient";
import { normalizePathKey, pathBasename } from "../../lib/pathUtils";

export function formatLiveProcessNote(note: string): string {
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

export function getLiveActivityLabel(session: AgentSession, liveNote: string | null): string {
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

export function formatElapsed(startedAt: string, endedAt: string | null | undefined, nowMs: number): string {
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

export function openAt(path: string, line?: number | null, workspacePath?: string | null) {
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

export interface GutterDiffLine {
  kind: "ctx" | "add" | "del" | "sep";
  lineNo: number | null;
  code: string;
}

export function parseUnifiedDiffToGutterLines(unifiedDiff: string, fallbackStart?: number | null): GutterDiffLine[] {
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
export function highlightCodeLine(code: string): React.ReactNode {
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

export interface AggregatedFileChange {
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

function stepsMatchAction(a: SessionStep, b: SessionStep): boolean {
  if (
    (a.toolName ?? "") !== (b.toolName ?? "") ||
    (a.verb ?? "") !== (b.verb ?? "") ||
    a.summary !== b.summary ||
    (a.lineRange ?? "") !== (b.lineRange ?? "")
  ) {
    return false;
  }
  const pa = normalizePathKey(a.filePath);
  const pb = normalizePathKey(b.filePath);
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

export function aggregateSessionDiffs(diffs: FileDiffPreview[]): AggregatedFileChange[] {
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
      const fileName = pathBasename(d.filePath, d.filePath);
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
      const base = pathBasename(fullPath, "snip.png");
      return `\n\n📎 Attached screenshot: \`${base}\``;
    }
  );
  cur = cur.replace(
    /\n\n\[Attached Images — inspect each image file with read_file:\n([\s\S]*?)\]$/,
    (_m, listBlock: string) => {
      const names = Array.from(listBlock.matchAll(/`([^`]+)`/g)).map(
        (m) => `\`${pathBasename(m[1], "image.png")}\``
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
