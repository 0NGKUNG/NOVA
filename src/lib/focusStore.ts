export type FocusPhase = "focus" | "short_break" | "long_break";
export type FocusStatus = "idle" | "running" | "paused";

export interface FocusDurations {
  focusMinutes: number;
  shortBreakMinutes: number;
  longBreakMinutes: number;
}

export interface FocusTimerState {
  phase: FocusPhase;
  status: FocusStatus;
  totalSec: number;
  remainingSec: number;
  endAtMs: number | null;
  completedBlocks: number;
  completedDateKey: string;
  label: string;
}

export const FOCUS_STORAGE_KEY = "nova_focus_state_v1";

export function formatLocalDayKey(date: Date = new Date()): string {
  const y = date.getFullYear();
  const m = String(date.getMonth() + 1).padStart(2, "0");
  const d = String(date.getDate()).padStart(2, "0");
  return `${y}-${m}-${d}`;
}

export function normalizeFocusDurations(raw?: Partial<FocusDurations>): FocusDurations {
  const clampMin = (val: unknown, fallback: number, min: number, max: number) => {
    const n = Number(val);
    if (!Number.isFinite(n)) return fallback;
    return Math.max(min, Math.min(max, Math.round(n)));
  };
  return {
    focusMinutes: clampMin(raw?.focusMinutes, 25, 1, 180),
    shortBreakMinutes: clampMin(raw?.shortBreakMinutes, 5, 1, 60),
    longBreakMinutes: clampMin(raw?.longBreakMinutes, 15, 1, 90),
  };
}

export function getPhaseDurationSec(phase: FocusPhase, durations: FocusDurations): number {
  const mins =
    phase === "focus"
      ? durations.focusMinutes
      : phase === "short_break"
        ? durations.shortBreakMinutes
        : durations.longBreakMinutes;
  return Math.max(60, Math.round(mins * 60));
}

export function createInitialFocusState(
  durations: FocusDurations,
  todayKey: string = formatLocalDayKey()
): FocusTimerState {
  const totalSec = getPhaseDurationSec("focus", durations);
  return {
    phase: "focus",
    status: "idle",
    totalSec,
    remainingSec: totalSec,
    endAtMs: null,
    completedBlocks: 0,
    completedDateKey: todayKey,
    label: "",
  };
}

export function resolveFocusRemainingSec(
  state: FocusTimerState,
  nowMs: number = Date.now()
): number {
  if (state.status === "running" && state.endAtMs !== null) {
    return Math.max(0, Math.ceil((state.endAtMs - nowMs) / 1000));
  }
  return Math.max(0, Math.round(state.remainingSec));
}

export function computeFocusProgress(
  state: FocusTimerState,
  nowMs: number = Date.now()
): number {
  const total = Math.max(1, state.totalSec);
  const rem = resolveFocusRemainingSec(state, nowMs);
  return Math.max(0, Math.min(1, rem / total));
}

export function startFocusTimer(
  state: FocusTimerState,
  durations: FocusDurations,
  nowMs: number = Date.now()
): FocusTimerState {
  if (state.status === "running") return state;
  const baseTotal = state.totalSec > 0 ? state.totalSec : getPhaseDurationSec(state.phase, durations);
  const rem =
    state.status === "paused" && state.remainingSec > 0
      ? Math.round(state.remainingSec)
      : baseTotal;
  return {
    ...state,
    status: "running",
    totalSec: baseTotal,
    remainingSec: rem,
    endAtMs: nowMs + rem * 1000,
  };
}

export function pauseFocusTimer(
  state: FocusTimerState,
  nowMs: number = Date.now()
): FocusTimerState {
  if (state.status !== "running") return state;
  const rem = resolveFocusRemainingSec(state, nowMs);
  return {
    ...state,
    status: "paused",
    remainingSec: rem,
    endAtMs: null,
  };
}

export function resetFocusTimer(
  state: FocusTimerState,
  durations: FocusDurations
): FocusTimerState {
  const totalSec = getPhaseDurationSec(state.phase, durations);
  return {
    ...state,
    status: "idle",
    totalSec,
    remainingSec: totalSec,
    endAtMs: null,
  };
}

export function selectFocusPhase(
  state: FocusTimerState,
  phase: FocusPhase,
  durations: FocusDurations
): FocusTimerState {
  const totalSec = getPhaseDurationSec(phase, durations);
  return {
    ...state,
    phase,
    status: "idle",
    totalSec,
    remainingSec: totalSec,
    endAtMs: null,
  };
}

export function rollOverFocusDay(
  state: FocusTimerState,
  todayKey: string = formatLocalDayKey()
): FocusTimerState {
  if (state.completedDateKey === todayKey) return state;
  return {
    ...state,
    completedBlocks: 0,
    completedDateKey: todayKey,
  };
}

export function completeFocusBlock(
  state: FocusTimerState,
  durations: FocusDurations,
  todayKey: string = formatLocalDayKey()
): { nextState: FocusTimerState; completedPhase: FocusPhase } {
  const synced = rollOverFocusDay(state, todayKey);
  const completedPhase = synced.phase;
  let nextCompletedBlocks = synced.completedBlocks;
  let nextPhase: FocusPhase = "focus";

  if (completedPhase === "focus") {
    nextCompletedBlocks += 1;
    nextPhase = nextCompletedBlocks % 4 === 0 ? "long_break" : "short_break";
  }

  const nextTotal = getPhaseDurationSec(nextPhase, durations);
  return {
    completedPhase,
    nextState: {
      ...synced,
      phase: nextPhase,
      status: "idle",
      totalSec: nextTotal,
      remainingSec: nextTotal,
      endAtMs: null,
      completedBlocks: nextCompletedBlocks,
      completedDateKey: todayKey,
    },
  };
}

export function formatFocusClock(totalSeconds: number): string {
  const safe = Math.max(0, Math.floor(totalSeconds));
  const hours = Math.floor(safe / 3600);
  const mins = Math.floor((safe % 3600) / 60);
  const secs = safe % 60;
  if (hours > 0) {
    return `${hours}:${String(mins).padStart(2, "0")}:${String(secs).padStart(2, "0")}`;
  }
  return `${String(mins).padStart(2, "0")}:${String(secs).padStart(2, "0")}`;
}

export function getFocusPhaseTitle(phase: FocusPhase): string {
  switch (phase) {
    case "short_break":
      return "Short Break";
    case "long_break":
      return "Long Break";
    default:
      return "Focus";
  }
}

export function loadFocusState(
  durations: FocusDurations,
  todayKey: string = formatLocalDayKey()
): FocusTimerState {
  const fallback = createInitialFocusState(durations, todayKey);
  if (typeof window === "undefined") return fallback;
  try {
    const raw = window.localStorage.getItem(FOCUS_STORAGE_KEY);
    if (!raw) return fallback;
    const parsed = JSON.parse(raw) as Partial<FocusTimerState>;
    const phase: FocusPhase =
      parsed.phase === "short_break" || parsed.phase === "long_break"
        ? parsed.phase
        : "focus";
    const status: FocusStatus =
      parsed.status === "running" || parsed.status === "paused"
        ? parsed.status
        : "idle";
    const totalSec =
      typeof parsed.totalSec === "number" && parsed.totalSec > 0
        ? Math.round(parsed.totalSec)
        : getPhaseDurationSec(phase, durations);
    const remainingSec =
      typeof parsed.remainingSec === "number" && parsed.remainingSec >= 0
        ? Math.min(totalSec, Math.round(parsed.remainingSec))
        : totalSec;
    const endAtMs =
      status === "running" && typeof parsed.endAtMs === "number" && Number.isFinite(parsed.endAtMs)
        ? parsed.endAtMs
        : null;
    const sameDay = parsed.completedDateKey === todayKey;
    const completedBlocks =
      sameDay && typeof parsed.completedBlocks === "number" && parsed.completedBlocks >= 0
        ? Math.floor(parsed.completedBlocks)
        : 0;

    return {
      phase,
      status: status === "running" && endAtMs === null ? "paused" : status,
      totalSec,
      remainingSec,
      endAtMs,
      completedBlocks,
      completedDateKey: todayKey,
      label: typeof parsed.label === "string" ? parsed.label.slice(0, 80) : "",
    };
  } catch {
    return fallback;
  }
}

export function saveFocusState(state: FocusTimerState): void {
  if (typeof window === "undefined") return;
  try {
    window.localStorage.setItem(FOCUS_STORAGE_KEY, JSON.stringify(state));
  } catch {
    // ignore storage errors
  }
}
