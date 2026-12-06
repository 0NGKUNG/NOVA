import React, { useCallback, useEffect, useMemo, useRef, useState } from "react";
import {
  ArrowLeft,
  ArrowRight,
  Check,
  ChevronDown,
  ChevronUp,
  CornerDownLeft,
  ExternalLink,
  HelpCircle,
  X,
} from "lucide-react";
import { PendingQuestion } from "../types";
import { novaApi } from "../lib/novaClient";

interface QuestionStepDraft {
  selectedIndices: number[];
  otherSelected: boolean;
  otherText: string;
}

interface QuestionCardProps {
  pending: PendingQuestion;
  compact?: boolean;
}

export function formatQuestionDraftAnswer(
  options: string[],
  isMultiSelect: boolean,
  draft: QuestionStepDraft
): string {
  const picked = draft.selectedIndices
    .filter((i) => i >= 0 && i < options.length)
    .map((i) => options[i]);
  const custom = draft.otherText.trim();

  if (isMultiSelect) {
    const parts = [...picked];
    if (draft.otherSelected && custom) {
      parts.push(custom);
    }
    return parts.join("; ");
  }

  if (draft.otherSelected) {
    return custom;
  }
  return picked[0] ?? "";
}

export const QuestionCard: React.FC<QuestionCardProps> = ({
  pending,
  compact = false,
}) => {
  const totalQuestions = Math.max(1, pending.questions.length);
  const [stepIdx, setStepIdx] = useState(0);
  const [focusedIdx, setFocusedIdx] = useState(0);
  const [collapsed, setCollapsed] = useState(false);
  const [busy, setBusy] = useState(false);

  const [drafts, setDrafts] = useState<QuestionStepDraft[]>(() =>
    pending.questions.map((q) => ({
      selectedIndices: q.options.length > 0 && !q.isMultiSelect ? [0] : [],
      otherSelected: q.options.length === 0,
      otherText: "",
    }))
  );

  const otherInputRef = useRef<HTMLInputElement | null>(null);
  const optionBtnRefs = useRef<Array<HTMLButtonElement | null>>([]);
  const otherRowRef = useRef<HTMLDivElement | null>(null);

  useEffect(() => {
    setStepIdx(0);
    setFocusedIdx(0);
    setCollapsed(false);
    setDrafts(
      pending.questions.map((q) => ({
        selectedIndices: q.options.length > 0 && !q.isMultiSelect ? [0] : [],
        otherSelected: q.options.length === 0,
        otherText: "",
      }))
    );
  }, [pending.id, pending.questions]);

  const safeIdx = Math.min(stepIdx, totalQuestions - 1);
  useEffect(() => {
    setFocusedIdx(0);
    otherInputRef.current?.blur();
  }, [safeIdx]);
  const currentQ = pending.questions[safeIdx] ?? {
    question: "Question",
    options: [],
    isMultiSelect: false,
  };
  const isMulti = Boolean(currentQ.isMultiSelect);
  const currentDraft = drafts[safeIdx] ?? {
    selectedIndices: [],
    otherSelected: false,
    otherText: "",
  };

  const updateCurrentDraft = useCallback(
    (updater: (prev: QuestionStepDraft) => QuestionStepDraft) => {
      setDrafts((prev) =>
        prev.map((d, idx) => (idx === safeIdx ? updater(d) : d))
      );
    },
    [safeIdx]
  );

  const selectOption = useCallback(
    (optIdx: number) => {
      updateCurrentDraft((prev) => {
        if (isMulti) {
          const exists = prev.selectedIndices.includes(optIdx);
          const nextIndices = exists
            ? prev.selectedIndices.filter((x) => x !== optIdx)
            : [...prev.selectedIndices, optIdx].sort((a, b) => a - b);
          return { ...prev, selectedIndices: nextIndices };
        }
        return {
          ...prev,
          selectedIndices: [optIdx],
          otherSelected: false,
        };
      });
    },
    [isMulti, updateCurrentDraft]
  );

  const selectOtherRow = useCallback((shouldFocus = true) => {
    updateCurrentDraft((prev) => {
      if (isMulti) {
        return {
          ...prev,
          otherSelected: prev.otherText.trim().length > 0,
        };
      }
      return {
        ...prev,
        selectedIndices: [],
        otherSelected: true,
      };
    });
    if (shouldFocus) {
      window.setTimeout(() => otherInputRef.current?.focus({ preventScroll: true }), 10);
    }
  }, [isMulti, updateCurrentDraft]);

  const toggleOtherBadge = useCallback(() => {
    if (!isMulti) {
      selectOtherRow(true);
      return;
    }
    if (currentDraft.otherSelected) {
      updateCurrentDraft((prev) => ({ ...prev, otherSelected: false }));
      otherInputRef.current?.blur();
      return;
    }
    if (currentDraft.otherText.trim().length > 0) {
      updateCurrentDraft((prev) => ({ ...prev, otherSelected: true }));
    } else {
      window.setTimeout(() => otherInputRef.current?.focus({ preventScroll: true }), 10);
    }
  }, [currentDraft.otherSelected, currentDraft.otherText, isMulti, selectOtherRow, updateCurrentDraft]);

  const currentStepValid = useMemo(() => {
    const ans = formatQuestionDraftAnswer(
      currentQ.options,
      isMulti,
      currentDraft
    );
    return ans.trim().length > 0;
  }, [currentDraft, currentQ.options, isMulti]);

  const submitAll = useCallback(
    async (opts?: { skipped?: boolean; passthroughToIde?: boolean }) => {
      if (busy) return;
      setBusy(true);
      try {
        const compiledAnswers = pending.questions.map((q, idx) => {
          const d = drafts[idx] ?? {
            selectedIndices: [],
            otherSelected: false,
            otherText: "",
          };
          return formatQuestionDraftAnswer(
            q.options,
            Boolean(q.isMultiSelect),
            d
          );
        });
        await novaApi.resolveQuestion({
          questionId: pending.id,
          answers: compiledAnswers,
          skipped: opts?.skipped,
          passthroughToIde: opts?.passthroughToIde,
        });
      } finally {
        setBusy(false);
      }
    },
    [busy, drafts, pending.id, pending.questions]
  );

  const handleContinue = useCallback(() => {
    if (busy) return;
    if (safeIdx + 1 < totalQuestions) {
      setStepIdx(safeIdx + 1);
      return;
    }
    void submitAll();
  }, [busy, safeIdx, submitAll, totalQuestions]);

  const handleSkipCurrentOrAll = useCallback(() => {
    if (busy) return;
    if (safeIdx + 1 < totalQuestions) {
      updateCurrentDraft(() => ({
        selectedIndices: [],
        otherSelected: false,
        otherText: "",
      }));
      setStepIdx(safeIdx + 1);
      return;
    }
    const anyPriorAnswered = drafts.some((d, idx) => {
      if (idx === safeIdx) return false;
      const q = pending.questions[idx];
      if (!q) return false;
      return formatQuestionDraftAnswer(q.options, Boolean(q.isMultiSelect), d).trim().length > 0;
    });
    if (anyPriorAnswered) {
      const nextDrafts = drafts.map((d, idx) =>
        idx === safeIdx
          ? { selectedIndices: [], otherSelected: false, otherText: "" }
          : d
      );
      setBusy(true);
      const compiledAnswers = pending.questions.map((q, idx) =>
        formatQuestionDraftAnswer(q.options, Boolean(q.isMultiSelect), nextDrafts[idx])
      );
      void novaApi
        .resolveQuestion({
          questionId: pending.id,
          answers: compiledAnswers,
          skipped: false,
        })
        .finally(() => setBusy(false));
    } else {
      void submitAll({ skipped: true });
    }
  }, [busy, drafts, pending.id, pending.questions, safeIdx, submitAll, totalQuestions, updateCurrentDraft]);

  const focusAndScrollRow = useCallback((idx: number, optCount: number) => {
    window.requestAnimationFrame(() => {
      if (idx < optCount) {
        optionBtnRefs.current[idx]?.scrollIntoView({ block: "nearest" });
      } else {
        otherRowRef.current?.scrollIntoView({ block: "nearest" });
      }
    });
  }, []);

  // Global keyboard navigation while card is open (`ArrowUp`/`ArrowDown`, `1`-`9`, `Space`, `ArrowLeft`/`ArrowRight`, `Enter`)
  useEffect(() => {
    if (collapsed) return;
    const optCount = currentQ.options.length;
    const totalRows = optCount + 1;

    const onKeyDown = (e: KeyboardEvent) => {
      if (busy) return;
      if (e.ctrlKey || e.metaKey || e.altKey) return;
      const target = e.target as HTMLElement | null;
      const inOtherInput = target === otherInputRef.current;
      const inAnyInput = Boolean(target?.closest("input, textarea, select"));

      if (inAnyInput && !inOtherInput) return;

      if (e.key === "ArrowDown" || e.key === "ArrowUp") {
        e.preventDefault();
        e.stopPropagation();
        const delta = e.key === "ArrowDown" ? 1 : -1;
        const nextIdx = (focusedIdx + delta + totalRows) % totalRows;
        setFocusedIdx(nextIdx);
        focusAndScrollRow(nextIdx, optCount);

        if (nextIdx < optCount) {
          if (inOtherInput) otherInputRef.current?.blur();
          if (!isMulti) selectOption(nextIdx);
        } else {
          if (!isMulti) {
            selectOtherRow(true);
          } else {
            window.setTimeout(() => otherInputRef.current?.focus({ preventScroll: true }), 10);
          }
        }
        return;
      }

      if (e.key === "Escape" && inOtherInput) {
        e.preventDefault();
        e.stopPropagation();
        otherInputRef.current?.blur();
        return;
      }

      if (e.key === "Enter" && !e.shiftKey) {
        if (currentStepValid) {
          e.preventDefault();
          e.stopPropagation();
          handleContinue();
        }
        return;
      }

      if (inAnyInput) return;

      if (e.key === " " && isMulti) {
        e.preventDefault();
        e.stopPropagation();
        if (focusedIdx < optCount) {
          selectOption(focusedIdx);
        } else {
          toggleOtherBadge();
        }
        return;
      }

      if (e.key === "ArrowLeft" && safeIdx > 0) {
        e.preventDefault();
        e.stopPropagation();
        setStepIdx(safeIdx - 1);
        return;
      }
      if (e.key === "ArrowRight" && safeIdx + 1 < totalQuestions) {
        e.preventDefault();
        e.stopPropagation();
        setStepIdx(safeIdx + 1);
        return;
      }

      const digit = Number(e.key);
      if (Number.isInteger(digit) && digit >= 1) {
        if (digit <= optCount) {
          e.preventDefault();
          e.stopPropagation();
          setFocusedIdx(digit - 1);
          focusAndScrollRow(digit - 1, optCount);
          selectOption(digit - 1);
        } else if (digit === optCount + 1) {
          e.preventDefault();
          e.stopPropagation();
          setFocusedIdx(optCount);
          focusAndScrollRow(optCount, optCount);
          selectOtherRow(true);
        }
      }
    };

    window.addEventListener("keydown", onKeyDown, true);
    return () => window.removeEventListener("keydown", onKeyDown, true);
  }, [
    busy,
    collapsed,
    currentQ.options.length,
    currentStepValid,
    focusAndScrollRow,
    focusedIdx,
    handleContinue,
    isMulti,
    safeIdx,
    selectOption,
    selectOtherRow,
    toggleOtherBadge,
    totalQuestions,
  ]);

  const otherBadgeNum = currentQ.options.length + 1;

  return (
    <div
      className={`nova-question-card ${collapsed ? "is-collapsed" : ""} ${
        compact ? "is-compact" : ""
      }`}
    >
      <div className="nova-qcard-header">
        <div
          className="nova-qcard-title-row"
          onClick={() => collapsed && setCollapsed(false)}
        >
          {!compact && (
            <span className="nova-qcard-icon-wrap" aria-hidden="true">
              <HelpCircle size={15} />
              <span className="nova-qcard-unread-dot" />
            </span>
          )}
          <span className="nova-qcard-question">{currentQ.question}</span>
        </div>

        <div className="nova-qcard-controls">
          {totalQuestions > 1 && (
            <div className="nova-qcard-pager" aria-label="Question navigation">
              <button
                type="button"
                className="nova-qcard-nav-btn"
                disabled={safeIdx === 0 || busy}
                onClick={() => setStepIdx((i) => Math.max(0, i - 1))}
                title="Previous question"
              >
                <ArrowLeft size={12.5} />
              </button>
              <span className="nova-qcard-step-count">
                {safeIdx + 1}/{totalQuestions}
              </span>
              <button
                type="button"
                className="nova-qcard-nav-btn"
                disabled={safeIdx + 1 >= totalQuestions || busy}
                onClick={() => setStepIdx((i) => Math.min(totalQuestions - 1, i + 1))}
                title="Next question"
              >
                <ArrowRight size={12.5} />
              </button>
            </div>
          )}

          {!compact && (
            <>
              <button
                type="button"
                className="nova-qcard-nav-btn"
                onClick={() => setCollapsed((v) => !v)}
                title={collapsed ? "Expand question" : "Collapse question"}
              >
                {collapsed ? <ChevronUp size={13} /> : <ChevronDown size={13} />}
              </button>

              <button
                type="button"
                className="nova-qcard-nav-btn"
                disabled={busy}
                onClick={() => void submitAll({ skipped: true })}
                title="Dismiss / Skip"
              >
                <X size={13.5} />
              </button>
            </>
          )}
        </div>
      </div>

      {!collapsed && (
        <>
          <div className="nova-qcard-options" role={isMulti ? "group" : "radiogroup"}>
            {currentQ.options.map((opt, idx) => {
              const selected = currentDraft.selectedIndices.includes(idx);
              const isFocused = focusedIdx === idx;
              return (
                <button
                  key={`${idx}-${opt}`}
                  ref={(el) => {
                    optionBtnRefs.current[idx] = el;
                  }}
                  type="button"
                  role={isMulti ? "checkbox" : "radio"}
                  aria-checked={selected}
                  disabled={busy}
                  className={`nova-qcard-option ${selected ? "is-selected" : ""} ${
                    isFocused ? "is-focused" : ""
                  }`}
                  onClick={() => {
                    setFocusedIdx(idx);
                    selectOption(idx);
                  }}
                  onDoubleClick={() => {
                    if (!isMulti) {
                      setFocusedIdx(idx);
                      selectOption(idx);
                      window.setTimeout(() => handleContinue(), 0);
                    }
                  }}
                >
                  <span className={`nova-qcard-num ${selected ? "is-selected" : ""}`}>
                    {isMulti && selected ? <Check size={11} strokeWidth={2.6} /> : idx + 1}
                  </span>
                  <span className="nova-qcard-option-text">{opt}</span>
                </button>
              );
            })}

            <div
              ref={otherRowRef}
              className={`nova-qcard-other-row ${
                currentDraft.otherSelected ? "is-selected" : ""
              } ${focusedIdx === currentQ.options.length ? "is-focused" : ""}`}
              onClick={() => {
                setFocusedIdx(currentQ.options.length);
                selectOtherRow(true);
              }}
            >
              <button
                type="button"
                className={`nova-qcard-num ${
                  currentDraft.otherSelected ? "is-selected" : ""
                }`}
                onClick={(e) => {
                  e.stopPropagation();
                  setFocusedIdx(currentQ.options.length);
                  toggleOtherBadge();
                }}
              >
                {isMulti && currentDraft.otherSelected ? (
                  <Check size={11} strokeWidth={2.6} />
                ) : (
                  otherBadgeNum
                )}
              </button>

              <input
                ref={otherInputRef}
                type="text"
                className="nova-qcard-other-input"
                disabled={busy}
                value={currentDraft.otherText}
                placeholder="Write a custom answer…"
                onFocus={() => {
                  setFocusedIdx(currentQ.options.length);
                  if (!isMulti && !currentDraft.otherSelected) {
                    updateCurrentDraft((prev) => ({
                      ...prev,
                      selectedIndices: [],
                      otherSelected: true,
                    }));
                  }
                }}
                onChange={(e) => {
                  const val = e.target.value;
                  const hasText = val.trim().length > 0;
                  updateCurrentDraft((prev) => ({
                    ...prev,
                    selectedIndices:
                      !isMulti && hasText ? [] : prev.selectedIndices,
                    otherSelected: isMulti ? hasText : true,
                    otherText: val,
                  }));
                }}
                onBlur={() => {
                  if (
                    isMulti &&
                    currentDraft.otherText.trim().length === 0 &&
                    currentDraft.otherSelected
                  ) {
                    updateCurrentDraft((prev) => ({ ...prev, otherSelected: false }));
                  }
                }}
              />
            </div>
          </div>

          <div className="nova-qcard-footer">
            <span className="nova-qcard-kbd-hint">
              ↑↓ Move{isMulti ? " · Space Toggle" : ""} · 1–{otherBadgeNum} Pick · ↵ Continue
            </span>

            <div className="nova-qcard-footer-actions">
              {!pending.isHeadlessCli && (
                <button
                  type="button"
                  className="nova-qcard-ide-btn"
                  disabled={busy}
                  onClick={() => void submitAll({ passthroughToIde: true })}
                  title="Hand off to Antigravity App"
                >
                  <ExternalLink size={11} />
                  <span>App</span>
                </button>
              )}

              <button
                type="button"
                className="nova-qcard-skip-btn"
                disabled={busy}
                onClick={handleSkipCurrentOrAll}
              >
                Skip
              </button>

              <button
                type="button"
                className="nova-qcard-continue-btn"
                disabled={busy || !currentStepValid}
                onClick={handleContinue}
              >
                <span>Continue</span>
                <CornerDownLeft size={12} />
              </button>
            </div>
          </div>
        </>
      )}
    </div>
  );
};
