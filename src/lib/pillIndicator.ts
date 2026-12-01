export type PillIndicatorMode =
  | "welcome"
  | "idle"
  | "working"
  | "done"
  | "alert"
  | "media"
  | "focus";

export type PillMotePhase =
  | "active"
  | "docking"
  | "docked"
  | "warping"
  | "toFocus"
  | "fromFocus";

export type PillTransitionKind = "dock" | "warp" | "toFocus" | "fromFocus" | "morph" | "noop";

export interface MoteTarget {
  tx: number;
  ty: number;
  tw: number;
  th: number;
  trot: number;
  talpha: number;
  tr: number;
  tg: number;
  tb: number;
}

export const MOON_BOTTOM_ANGLE = Math.PI * 0.5;

const DAY_NAMES = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"] as const;
const MONTH_NAMES = [
  "Jan",
  "Feb",
  "Mar",
  "Apr",
  "May",
  "Jun",
  "Jul",
  "Aug",
  "Sep",
  "Oct",
  "Nov",
  "Dec",
] as const;

export function resolvePillIndicatorColor(
  mode: PillIndicatorMode
): readonly [number, number, number] {
  if (mode === "done") return [52, 211, 153];
  if (mode === "alert") return [251, 191, 36];
  return [167, 139, 250];
}

export function formatIdleDateTime(date: Date, use12Hour = false): string {
  const day = DAY_NAMES[date.getDay()] ?? "Mon";
  const month = MONTH_NAMES[date.getMonth()] ?? "Jan";
  const dom = date.getDate();
  const mins = String(date.getMinutes()).padStart(2, "0");
  if (use12Hour) {
    const rawH = date.getHours();
    const meridiem = rawH >= 12 ? "PM" : "AM";
    const h12 = rawH % 12 || 12;
    return `${day} ${month} ${dom} · ${h12}:${mins} ${meridiem}`;
  }
  const hh = String(date.getHours()).padStart(2, "0");
  return `${day} ${month} ${dom} · ${hh}:${mins}`;
}

export function formatElapsedTimer(elapsedSec: number): string {
  const safe = Math.max(0, Math.floor(elapsedSec));
  const hours = Math.floor(safe / 3600);
  const mins = Math.floor((safe % 3600) / 60);
  const secs = safe % 60;
  if (hours > 0) {
    return `${hours}:${String(mins).padStart(2, "0")}:${String(secs).padStart(2, "0")}`;
  }
  return `${mins}:${String(secs).padStart(2, "0")}`;
}

/**
 * Shortest comfortable clockwise arc from `currentPhase` to Nova's 6 o'clock moon tangent (`PI / 2`),
 * allowing a tiny backward nudge if the moon just barely passed 6 o'clock so it never spins ~355° unnecessarily.
 */
export function computeShortestBottomArcDelta(currentPhase: number): number {
  const twoPi = Math.PI * 2;
  const norm = ((currentPhase % twoPi) + twoPi) % twoPi;
  let delta = (((MOON_BOTTOM_ANGLE - norm) % twoPi) + twoPi) % twoPi;
  if (delta > twoPi - 0.35) {
    delta -= twoPi;
  }
  return delta;
}

export function computePillTransitionKind(
  prevMode: PillIndicatorMode,
  nextMode: PillIndicatorMode,
  currentPhase: PillMotePhase
): PillTransitionKind {
  if (prevMode === nextMode) return "noop";
  if (nextMode === "idle") return "dock";
  if (prevMode === "idle" || currentPhase === "docked" || currentPhase === "docking") {
    return "warp";
  }
  if (nextMode === "focus") return "toFocus";
  if (prevMode === "focus") return "fromFocus";
  return "morph";
}

export function springStep(
  val: number,
  vel: number,
  target: number,
  stiffness: number,
  damping: number,
  dt: number
): [number, number] {
  const force = (target - val) * stiffness;
  const nextVel = (vel + force * dt) * Math.exp(-damping * dt);
  return [val + nextVel * dt, nextVel];
}

export function cubicBezier(
  p0: number,
  p1: number,
  p2: number,
  p3: number,
  t: number
): number {
  const u = 1 - t;
  return u * u * u * p0 + 3 * u * u * t * p1 + 3 * u * t * t * p2 + t * t * t * p3;
}

export function easeInOutSine(t: number): number {
  return -(Math.cos(Math.PI * t) - 1) / 2;
}

export function easeInOutCubic(t: number): number {
  return t < 0.5 ? 4 * t * t * t : 1 - Math.pow(-2 * t + 2, 3) / 2;
}

export function easeOutCubic(t: number): number {
  return 1 - Math.pow(1 - t, 3);
}

export function easeOutBack(p: number, c = 1.2): number {
  return 1 + (c + 1) * Math.pow(p - 1, 3) + c * Math.pow(p - 1, 2);
}

export function easeDockGlide(t: number): number {
  return 0.35 * easeInOutSine(t) + 0.65 * (t * t * (2.2 - 1.2 * t));
}

export function computeOrbitMoteTarget(
  index: number,
  timeSec: number,
  orbitAngle: number,
  isWorking: boolean
): MoteTarget {
  const ang = orbitAngle + (index * Math.PI) / 2;
  const rad = isWorking ? 4.8 + Math.sin(timeSec * 3.0) * 0.42 : 4.0;
  const size = isWorking ? 2.55 + (index === 0 ? 0.52 : 0.18 * Math.sin(timeSec * 5.6 + index)) : 2.5;
  const alpha = isWorking ? 0.68 + 0.32 * Math.sin(orbitAngle + index * 1.2) : 0.8;
  return {
    tx: Math.cos(ang) * rad,
    ty: Math.sin(ang) * rad,
    tw: size,
    th: size,
    trot: 0,
    talpha: alpha,
    tr: 167,
    tg: 139,
    tb: 250,
  };
}

export const DONE_CHECKMARK_SEGMENTS = [
  { x: -4.1, y: 0.3, w: 2.3, h: 4.0, rot: -0.78 },
  { x: -2.2, y: 2.0, w: 2.3, h: 4.0, rot: -0.78 },
  { x: 0.3, y: 0.9, w: 2.3, h: 4.8, rot: 0.74 },
  { x: 3.0, y: -1.8, w: 2.3, h: 4.9, rot: 0.74 },
] as const;

export const MEDIA_BAR_OFFSETS = [-6.0, -2.0, 2.0, 6.0] as const;

export function computeLocalMoteTargets(
  mode: PillIndicatorMode,
  index: number,
  timeSec: number,
  orbitAngle: number,
  mediaBands: readonly [number, number, number, number] = [6.4, 10.2, 8.2, 5.6]
): MoteTarget {
  const idx = Math.max(0, Math.min(3, index));
  if (mode === "welcome") return computeOrbitMoteTarget(idx, timeSec, orbitAngle, false);
  if (mode === "working") return computeOrbitMoteTarget(idx, timeSec, orbitAngle, true);

  if (mode === "done") {
    const seg = DONE_CHECKMARK_SEGMENTS[idx];
    return {
      tx: seg.x,
      ty: seg.y,
      tw: seg.w,
      th: seg.h,
      trot: seg.rot,
      talpha: 0.98,
      tr: 52,
      tg: 211,
      tb: 153,
    };
  }

  if (mode === "alert") {
    const pulse = 1 + Math.sin(timeSec * 5.2) * 0.04;
    const pts = [
      { x: 0, y: -4.2, w: 2.4 * pulse, h: 4.1 },
      { x: 0, y: -2.3, w: 2.4 * pulse, h: 4.3 },
      { x: 0, y: -0.5, w: 2.4 * pulse, h: 3.9 },
      { x: 0, y: 4.3, w: 2.55 * pulse, h: 2.55 * pulse },
    ][idx];
    return {
      tx: pts.x,
      ty: pts.y,
      tw: pts.w,
      th: pts.h,
      trot: 0,
      talpha: 1.0,
      tr: 251,
      tg: 191,
      tb: 36,
    };
  }

  if (mode === "media") {
    return {
      tx: MEDIA_BAR_OFFSETS[idx],
      ty: 0,
      tw: 2.35,
      th: Math.max(2.6, Math.min(15, mediaBands[idx] ?? 6)),
      trot: 0,
      talpha: 0.94,
      tr: 167,
      tg: 139,
      tb: 250,
    };
  }

  return {
    tx: 0,
    ty: 0,
    tw: 2.4,
    th: 2.4,
    trot: 0,
    talpha: 0,
    tr: 167,
    tg: 139,
    tb: 250,
  };
}
