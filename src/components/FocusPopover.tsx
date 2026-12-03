import React, { useRef } from "react";
import { createPortal } from "react-dom";
import { Pause, Play, RotateCcw, SkipForward, Timer, X } from "lucide-react";
import {
  computeFocusProgress,
  FocusDurations,
  FocusPhase,
  FocusTimerState,
  formatFocusClock,
  getFocusPhaseTitle,
  resolveFocusRemainingSec,
} from "../lib/focusStore";
import { notifyIslandPopoverSelect } from "../lib/islandHover";
import { useIslandPopover } from "./IslandPopover";

interface FocusPopoverProps {
  open: boolean;
  onOpenChange: (open: boolean) => void;
  state: FocusTimerState;
  durations: FocusDurations;
  nowMs: number;
  onStart: () => void;
  onPause: () => void;
  onReset: () => void;
  onSkip: () => void;
  onSelectPhase: (phase: FocusPhase) => void;
  onChangeLabel: (label: string) => void;
}

const PHASE_OPTIONS: ReadonlyArray<{ id: FocusPhase; label: string }> = [
  { id: "focus", label: "Focus" },
  { id: "short_break", label: "Short" },
  { id: "long_break", label: "Long" },
];

const RING_RADIUS = 48;
const RING_CIRCUMFERENCE = 2 * Math.PI * RING_RADIUS;
const TRIGGER_RING_RADIUS = 6;
const TRIGGER_RING_CIRCUMFERENCE = 2 * Math.PI * TRIGGER_RING_RADIUS;

export const FocusPopover: React.FC<FocusPopoverProps> = ({
  open,
  onOpenChange,
  state,
  durations,
  nowMs,
  onStart,
  onPause,
  onReset,
  onSkip,
  onSelectPhase,
  onChangeLabel,
}) => {
  const wrapRef = useRef<HTMLDivElement | null>(null);
  const menuRef = useRef<HTMLDivElement | null>(null);

  const position = useIslandPopover({
    open,
    onClose: () => onOpenChange(false),
    containerRef: wrapRef,
    menuRef,
    triggerSelector: ".nova-focus-trigger-btn",
    align: "right",
    preferMoreSpace: true,
    dockRightOfSelector: ".nova-island-shell",
    dockRightPreferredWidth: 316,
    dockRightMinWidth: 276,
    dockRightGap: 10,
    captureEscape: true,
    measureWidth: () => 316,
    measureHeight: () => 348,
    deps: [state.phase, state.status],
  });

  const remainingSec = resolveFocusRemainingSec(state, nowMs);
  const progress = computeFocusProgress(state, nowMs);
  const strokeDashoffset = RING_CIRCUMFERENCE * (1 - progress);
  const triggerStrokeDashoffset = TRIGGER_RING_CIRCUMFERENCE * (1 - progress);
  const isBreak = state.phase !== "focus";
  const isRunning = state.status === "running";
  const isActive = state.status === "running" || state.status === "paused";
  const cycleDotIndex = state.completedBlocks % 4;
  const activeMinutes =
    state.phase === "focus"
      ? durations.focusMinutes
      : state.phase === "short_break"
        ? durations.shortBreakMinutes
        : durations.longBreakMinutes;

  const triggerClock = formatFocusClock(remainingSec);
  const phaseTitle = getFocusPhaseTitle(state.phase);
  const triggerTitle = isActive
    ? `${phaseTitle} · ${triggerClock}${isRunning ? "" : " (Paused)"}`
    : "Focus Timer";

  return (
    <div ref={wrapRef} className="nova-focus-trigger-wrap">
      <button
        type="button"
        className={`nova-focus-trigger-btn ${open ? "is-open" : ""} ${
          isActive ? "is-active" : ""
        } ${isRunning ? "is-running" : state.status === "paused" ? "is-paused" : ""} ${
          isBreak ? "is-break" : ""
        }`}
        aria-haspopup="dialog"
        aria-expanded={open}
        aria-label={triggerTitle}
        title={triggerTitle}
        onClick={(e) => {
          e.stopPropagation();
          onOpenChange(!open);
        }}
      >
        {isActive ? (
          <>
            <svg
              className="nova-focus-trigger-ring"
              width="15"
              height="15"
              viewBox="0 0 16 16"
              aria-hidden="true"
            >
              <circle
                className="nova-focus-trigger-ring-track"
                cx="8"
                cy="8"
                r={TRIGGER_RING_RADIUS}
              />
              <circle
                className={`nova-focus-trigger-ring-fill ${isBreak ? "is-break" : ""}`}
                cx="8"
                cy="8"
                r={TRIGGER_RING_RADIUS}
                strokeDasharray={TRIGGER_RING_CIRCUMFERENCE}
                strokeDashoffset={triggerStrokeDashoffset}
              />
            </svg>
            <span className="nova-focus-trigger-time">{triggerClock}</span>
          </>
        ) : (
          <Timer size={13} />
        )}
      </button>

      {open &&
        createPortal(
          <div
            ref={menuRef}
            className={`nova-focus-popover is-portaled ${
              position?.dockedSide === "right" ? "is-docked-right" : ""
            }`}
            role="dialog"
            aria-label="Focus Timer"
            data-nova-island-hover-region={position ? "true" : undefined}
            style={{
              top: `${position?.top ?? -10000}px`,
              left: `${position?.left ?? 8}px`,
              width: position?.width ? `${position.width}px` : "316px",
              maxHeight: position ? `${position.maxHeight}px` : undefined,
              visibility: position ? "visible" : "hidden",
            }}
            onClick={(e) => e.stopPropagation()}
          >
            <div className="nova-focus-popover-head">
              <div className="nova-focus-popover-title">
                <Timer size={13} />
                <span>Focus</span>
              </div>
              <button
                type="button"
                className="nova-noti-close-btn"
                aria-label="Close Focus Timer"
                title="Close"
                onClick={(e) => {
                  notifyIslandPopoverSelect(e);
                  onOpenChange(false);
                }}
              >
                <X size={13} />
              </button>
            </div>

            <div className="nova-focus-popover-body">
              <div className="nova-focus-phase-bar" role="tablist" aria-label="Focus phase">
                {PHASE_OPTIONS.map((opt) => {
                  const active = state.phase === opt.id;
                  return (
                    <button
                      key={opt.id}
                      type="button"
                      role="tab"
                      aria-selected={active}
                      className={`nova-focus-phase-btn ${active ? "is-active" : ""}`}
                      onClick={() => onSelectPhase(opt.id)}
                    >
                      {opt.label}
                    </button>
                  );
                })}
              </div>

              <div className="nova-focus-ring-wrap">
                <svg
                  className="nova-focus-ring-svg"
                  width="112"
                  height="112"
                  viewBox="0 0 112 112"
                  aria-hidden="true"
                >
                  <circle className="nova-focus-ring-track" cx="56" cy="56" r={RING_RADIUS} />
                  <circle
                    className={`nova-focus-ring-fill ${isBreak ? "is-break" : ""}`}
                    cx="56"
                    cy="56"
                    r={RING_RADIUS}
                    strokeDasharray={RING_CIRCUMFERENCE}
                    strokeDashoffset={strokeDashoffset}
                  />
                </svg>
                <div className="nova-focus-clock-center">
                  <div className="nova-focus-clock-value">{triggerClock}</div>
                  <div className="nova-focus-clock-meta">
                    {isRunning
                      ? "Running"
                      : state.status === "paused"
                        ? "Paused"
                        : `${activeMinutes}m`}
                  </div>
                </div>
              </div>

              <input
                type="text"
                className="nova-focus-intent-input"
                placeholder="What are you focusing on?"
                maxLength={80}
                value={state.label}
                onChange={(e) => onChangeLabel(e.target.value)}
              />

              <div className="nova-focus-controls">
                <button
                  type="button"
                  className="nova-focus-icon-btn"
                  title="Reset timer"
                  aria-label="Reset timer"
                  onClick={onReset}
                >
                  <RotateCcw size={13} />
                </button>

                <button
                  type="button"
                  className={`nova-focus-primary-btn ${isRunning ? "is-running" : ""} ${
                    isBreak ? "is-break" : ""
                  }`}
                  onClick={isRunning ? onPause : onStart}
                >
                  {isRunning ? <Pause size={13} /> : <Play size={13} />}
                  <span>
                    {isRunning ? "Pause" : state.status === "paused" ? "Resume" : "Start"}
                  </span>
                </button>

                <button
                  type="button"
                  className="nova-focus-icon-btn"
                  title="Skip to next phase"
                  aria-label="Skip to next phase"
                  onClick={onSkip}
                >
                  <SkipForward size={13} />
                </button>
              </div>

              <div className="nova-focus-cycle-row">
                <div className="nova-focus-cycle-dots" aria-hidden="true">
                  {[0, 1, 2, 3].map((idx) => (
                    <span
                      key={idx}
                      className={`nova-focus-cycle-dot ${
                        idx < cycleDotIndex || (state.completedBlocks > 0 && cycleDotIndex === 0)
                          ? "is-filled"
                          : ""
                      }`}
                    />
                  ))}
                </div>
                <span className="nova-focus-cycle-count">
                  {state.completedBlocks} completed today
                </span>
              </div>
            </div>
          </div>,
          document.body
        )}
    </div>
  );
};
