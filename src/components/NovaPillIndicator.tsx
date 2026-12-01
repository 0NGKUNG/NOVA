import React, { useEffect, useLayoutEffect, useRef } from "react";
import { prefersReducedMotion } from "../lib/islandSpring";
import {
  computeLocalMoteTargets,
  computePillTransitionKind,
  cubicBezier,
  DONE_CHECKMARK_SEGMENTS,
  easeDockGlide,
  easeInOutCubic,
  easeOutBack,
  easeOutCubic,
  MEDIA_BAR_OFFSETS,
  PillIndicatorMode,
  PillMotePhase,
  resolvePillIndicatorColor,
  springStep,
} from "../lib/pillIndicator";
import type { NovaMotionBridge } from "./Nova";

interface NovaPillIndicatorProps {
  mode: PillIndicatorMode;
  pillInnerWidthRef: React.MutableRefObject<number>;
  novaFxRef: React.MutableRefObject<NovaMotionBridge | null>;
  paused?: boolean;
  /** Optional 0..1 remaining progress ratio for Focus dial mode (wired in Phase 3). */
  focusProgress?: number;
  /** Optional live 4-band audio heights (3..15px) for WASAPI Media bars (wired in Phase 3). */
  mediaBandsRef?: React.MutableRefObject<readonly [number, number, number, number] | null>;
}

interface MoteState {
  ox: number;
  oy: number;
  vox: number;
  voy: number;
  w: number;
  h: number;
  vw: number;
  vh: number;
  rot: number;
  vrot: number;
  alpha: number;
  valpha: number;
  r: number;
  g: number;
  b: number;
}

interface TrailPoint {
  x: number;
  y: number;
  life: number;
  r: number;
  g: number;
  b: number;
}

const PILL_INNER_H = 32;
const CY = 16;
// Exact 6 o'clock moon landing point of Nova (24px orb at nx=6, ny=4, scale=22/24 -> center (18, 16), r=8.75)
const MOON_BOTTOM_X = 18;
const MOON_BOTTOM_Y = 24.75;
const GLIDE_BOTTOM_Y = 28.4;

function drawFocusDial(
  ctx: CanvasRenderingContext2D,
  cx: number,
  cy: number,
  circleScale: number,
  arcProgress: number,
  rgb: readonly [number, number, number],
  bgAlpha = 1
): void {
  if (circleScale <= 0.02) return;
  const R = 6.2 * circleScale;
  const [r, g, b] = rgb;
  const aBg = Math.max(0, Math.min(1, bgAlpha));
  ctx.save();

  ctx.fillStyle = `rgba(255, 255, 255, ${(0.065 * aBg).toFixed(3)})`;
  ctx.beginPath();
  ctx.arc(cx, cy, R, 0, Math.PI * 2);
  ctx.fill();

  ctx.strokeStyle = `rgba(255, 255, 255, ${(0.18 * aBg).toFixed(3)})`;
  ctx.lineWidth = 2.0;
  ctx.beginPath();
  ctx.arc(cx, cy, R, 0, Math.PI * 2);
  ctx.stroke();

  const clamped = Math.max(0, Math.min(1, arcProgress));
  if (clamped > 0.005) {
    const startA = -Math.PI * 0.5;
    const endA = startA + Math.PI * 2 * clamped;

    ctx.fillStyle = `rgba(${r}, ${g}, ${b}, ${(0.22 * aBg).toFixed(3)})`;
    ctx.beginPath();
    ctx.moveTo(cx, cy);
    ctx.arc(cx, cy, Math.max(0.4, R - 0.8), startA, endA, false);
    ctx.closePath();
    ctx.fill();

    ctx.strokeStyle = `rgba(${r}, ${g}, ${b}, ${(0.98 * aBg).toFixed(3)})`;
    ctx.lineWidth = 2.1;
    ctx.lineCap = "round";
    ctx.beginPath();
    ctx.arc(cx, cy, R, startA, endA, false);
    ctx.stroke();
  }

  ctx.restore();
}

export const NovaPillIndicator: React.FC<NovaPillIndicatorProps> = ({
  mode,
  pillInnerWidthRef,
  novaFxRef,
  paused = false,
  focusProgress = 1,
  mediaBandsRef,
}) => {
  const canvasRef = useRef<HTMLCanvasElement | null>(null);
  const modeRef = useRef<PillIndicatorMode>(mode);
  const pausedRef = useRef<boolean>(paused);
  const focusProgressRef = useRef<number>(focusProgress);
  const wakeRef = useRef<(() => void) | null>(null);

  focusProgressRef.current = focusProgress;

  const engineRef = useRef({
    motePhase: (mode === "idle" ? "docked" : "active") as PillMotePhase,
    prevMode: mode as PillIndicatorMode,
    dockingFromFocus: false,
    orbitAngle: 0,
    orbitLockBlend: mode === "working" || mode === "welcome" ? 1 : 0,
    focusPieScale: mode === "focus" ? 1 : 0,
    focusPieVel: 0,
    transfer: {
      startMs: 0,
      mergeDur: 175,
      glideStart: 130,
      glideDur: 315,
      warpInDelay: 55,
      popDur: 85,
      splitDur: 340,
      toFocusDur: 480,
      fromFocusShrink: 175,
      startX: 148,
      color: resolvePillIndicatorColor(mode),
      impactFired: false,
      trail: [] as TrailPoint[],
    },
    motes: Array.from({ length: 4 }, (_, idx): MoteState => {
      const init = computeLocalMoteTargets(mode, idx, 0, 0);
      return {
        ox: init.tx,
        oy: init.ty,
        vox: 0,
        voy: 0,
        w: init.tw,
        h: init.th,
        vw: 0,
        vh: 0,
        rot: init.trot,
        vrot: 0,
        alpha: 0,
        valpha: 0,
        r: init.tr,
        g: init.tg,
        b: init.tb,
      };
    }),
  });

  // React to mode changes with bespoke physical transitions
  useEffect(() => {
    const eng = engineRef.current;
    const prev = eng.prevMode;
    modeRef.current = mode;
    if (prev === mode) return;
    eng.prevMode = mode;

    const now = performance.now();
    const reduced = prefersReducedMotion();

    if (mode === "done" && !pausedRef.current) {
      novaFxRef.current?.triggerDoneSmile();
    }

    // If reduced motion or pill is hidden while Island is expanded, snap cleanly without stale choreography
    if (reduced || pausedRef.current) {
      eng.transfer.trail.length = 0;
      if (mode === "idle") {
        eng.motePhase = "docked";
        eng.focusPieScale = 0;
      } else {
        eng.motePhase = "active";
        eng.orbitLockBlend = mode === "working" || mode === "welcome" ? 1 : 0;
        eng.focusPieScale = mode === "focus" ? 1 : 0;
        const t = now * 0.001;
        eng.motes.forEach((m, idx) => {
          const tgt = computeLocalMoteTargets(mode, idx, t, eng.orbitAngle);
          m.ox = tgt.tx;
          m.oy = tgt.ty;
          m.vox = 0;
          m.voy = 0;
          m.w = tgt.tw;
          m.h = tgt.th;
          m.rot = tgt.trot;
          m.alpha = tgt.talpha;
          m.r = tgt.tr;
          m.g = tgt.tg;
          m.b = tgt.tb;
        });
      }
      wakeRef.current?.();
      return;
    }

    const kind = computePillTransitionKind(prev, mode, eng.motePhase);
    if (kind === "dock") {
      const innerW = Math.max(80, pillInnerWidthRef.current || 164);
      eng.motePhase = "docking";
      eng.dockingFromFocus = prev === "focus";
      eng.transfer.startMs = now;
      eng.transfer.startX = Math.max(44, innerW - 18);
      eng.transfer.impactFired = false;
      eng.transfer.color = resolvePillIndicatorColor(prev);
      novaFxRef.current?.alignMoonToBottom(
        eng.transfer.glideStart + eng.transfer.glideDur * 0.96
      );
    } else if (kind === "warp") {
      eng.motePhase = "warping";
      eng.transfer.startMs = now;
      eng.transfer.color = resolvePillIndicatorColor(mode);
      eng.transfer.splitDur = mode === "media" ? 440 : mode === "focus" ? 460 : 340;
      if (mode === "working" || mode === "welcome") {
        eng.orbitLockBlend = 1;
      }
      if (mode === "focus") {
        eng.focusPieScale = 0;
        eng.focusPieVel = 0;
      }
      novaFxRef.current?.triggerMoonWarpPulse();
    } else if (kind === "toFocus") {
      eng.motePhase = "toFocus";
      eng.transfer.startMs = now;
      eng.transfer.color = [167, 139, 250];
      eng.focusPieScale = 0;
      eng.focusPieVel = 0;
    } else if (kind === "fromFocus") {
      eng.motePhase = "fromFocus";
      eng.transfer.startMs = now;
      eng.transfer.color = resolvePillIndicatorColor(mode);
      eng.transfer.splitDur = mode === "media" ? 440 : 340;
      if (mode === "working" || mode === "welcome") {
        eng.orbitLockBlend = 1;
      }
    } else if (kind === "morph") {
      if (mode === "working" || mode === "welcome") {
        eng.orbitLockBlend = 0;
      }
    }

    wakeRef.current?.();
  }, [mode, novaFxRef, pillInnerWidthRef]);

  // Wake or pause rAF when Island expands/folds
  useEffect(() => {
    pausedRef.current = paused;
    if (!paused) {
      wakeRef.current?.();
    }
  }, [paused]);

  useLayoutEffect(() => {
    const canvas = canvasRef.current;
    if (!canvas) return;
    const ctx = canvas.getContext("2d");
    if (!ctx) return;

    let rafId = 0;
    let lastFrameMs = performance.now();
    let cachedW = 0;
    let cachedH = 0;

    const drawRibbonTrail = (dt: number) => {
      const trail = engineRef.current.transfer.trail;
      for (let k = trail.length - 1; k >= 0; k--) {
        trail[k].life -= dt * 5.8;
        if (trail[k].life <= 0) trail.splice(k, 1);
      }
      if (trail.length < 2) return;
      for (let k = 0; k < trail.length - 1; k++) {
        const a = trail[k];
        const b = trail[k + 1];
        const life = Math.min(a.life, b.life);
        const frac = (k + 1) / trail.length;
        const alpha = Math.max(0, Math.min(0.55, life * frac * 0.58));
        ctx.strokeStyle = `rgba(${a.r},${a.g},${a.b},${alpha.toFixed(3)})`;
        ctx.lineWidth = Math.max(0.6, 2.0 * frac * Math.min(1, life * 1.4));
        ctx.lineCap = "round";
        ctx.beginPath();
        ctx.moveTo(a.x, a.y);
        ctx.lineTo(b.x, b.y);
        ctx.stroke();
      }
    };

    const drawFrame = (nowMs: number, dt: number): boolean => {
      const eng = engineRef.current;
      const curMode = modeRef.current;
      const innerW = Math.max(64, Math.ceil(pillInnerWidthRef.current || 164));
      const dpr = Math.min(2, window.devicePixelRatio || 1);
      const pxW = Math.round(innerW * dpr);
      const pxH = Math.round(PILL_INNER_H * dpr);

      if (cachedW !== pxW || cachedH !== pxH) {
        cachedW = pxW;
        cachedH = pxH;
        canvas.width = pxW;
        canvas.height = pxH;
      }

      ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
      ctx.clearRect(0, 0, innerW, PILL_INNER_H);

      eng.orbitAngle += dt * (curMode === "working" ? 3.8 : 1.15);

      drawRibbonTrail(dt);

      // Zero-CPU idle rest: once docked and comet ribbon faded, stop rAF completely!
      if (eng.motePhase === "docked") {
        return eng.transfer.trail.length > 0;
      }

      const rightX = Math.max(44, innerW - 18);
      const t = nowMs * 0.001;
      const focusProg = Math.max(0, Math.min(1, focusProgressRef.current));

      let mediaBands: readonly [number, number, number, number] = [6.4, 10.2, 8.2, 5.6];
      if (curMode === "media") {
        const external = mediaBandsRef?.current;
        if (external) {
          mediaBands = external;
        } else {
          const beatPhase = (t * (120 / 60)) % 1;
          const kick = Math.pow(Math.max(0, 1 - beatPhase * 3.4), 2.2);
          const snarePhase = (t * (120 / 60) + 0.5) % 1;
          const snare = Math.pow(Math.max(0, 1 - snarePhase * 4.2), 2.0);
          mediaBands = [
            4.0 + kick * 9.8 + Math.sin(t * 7.2) * 0.9,
            4.6 + (kick * 0.45 + snare * 0.85) * 8.8 + Math.sin(t * 11.4 + 1) * 1.1,
            4.3 + (snare * 0.7 + Math.abs(Math.sin(t * 5.8))) * 6.0,
            3.6 + Math.abs(Math.sin(t * 16.5 + 0.7)) * 6.2 + snare * 2.8,
          ];
        }
      }

      // ---- 1) ACTIVE -> IDLE: Merge (or Focus rewind+shrink) -> Bottom-Rim Glide -> 6 o'clock Moon Strike ----
      if (eng.motePhase === "docking") {
        const el = nowMs - eng.transfer.startMs;
        const mergeP = Math.min(1, Math.max(0, el / eng.transfer.mergeDur));
        const glideP = Math.max(
          0,
          Math.min(1, (el - eng.transfer.glideStart) / eng.transfer.glideDur)
        );

        const u = easeDockGlide(glideP);
        const sx = Math.min(eng.transfer.startX, rightX);
        const gx = cubicBezier(sx, sx - 12, MOON_BOTTOM_X + 34, MOON_BOTTOM_X, u);
        const gy = cubicBezier(CY, GLIDE_BOTTOM_Y, GLIDE_BOTTOM_Y + 0.3, MOON_BOTTOM_Y, u);

        if (glideP < 0.25) {
          const blendToSingle = glideP / 0.25;
          if (eng.dockingFromFocus) {
            const rewindP = Math.max(0, 1 - mergeP * 1.9);
            const circleS = Math.max(
              0,
              1 - easeInOutCubic(Math.max(0, (mergeP - 0.12) / 0.88))
            );
            drawFocusDial(ctx, gx, gy, circleS, focusProg * rewindP, eng.transfer.color, circleS);
            const dotR = 1.65 * Math.min(1, Math.max(0, (mergeP - 0.25) * 1.6));
            if (dotR > 0.2) {
              ctx.fillStyle = `rgba(248,246,255,${Math.min(1, mergeP * 1.3).toFixed(3)})`;
              ctx.beginPath();
              ctx.arc(gx, gy, dotR, 0, Math.PI * 2);
              ctx.fill();
            }
          } else {
            for (let i = 0; i < 4; i++) {
              const m = eng.motes[i];
              [m.ox, m.vox] = springStep(m.ox, m.vox, 0, 360, 22, dt);
              [m.oy, m.voy] = springStep(m.oy, m.voy, 0, 360, 22, dt);
              [m.w, m.vw] = springStep(m.w, m.vw, 2.8, 300, 20, dt);
              [m.h, m.vh] = springStep(m.h, m.vh, 2.8, 300, 20, dt);
              [m.rot, m.vrot] = springStep(m.rot, m.vrot, 0, 260, 18, dt);

              const whiten = Math.min(1, mergeP * 0.85 + blendToSingle * 0.15);
              const cr = Math.round(m.r + (248 - m.r) * whiten);
              const cg = Math.round(m.g + (245 - m.g) * whiten);
              const cb = Math.round(m.b + (255 - m.b) * whiten);
              const alpha = i === 0 ? 0.96 : 0.96 * (1 - blendToSingle);
              if (alpha <= 0.02) continue;

              ctx.save();
              ctx.translate(gx + m.ox, gy + m.oy);
              ctx.rotate(m.rot);
              ctx.fillStyle = `rgba(${cr},${cg},${cb},${alpha.toFixed(3)})`;
              ctx.beginPath();
              ctx.roundRect(-m.w / 2, -m.h / 2, m.w, m.h, Math.min(m.w, m.h) / 2);
              ctx.fill();
              ctx.restore();
            }
          }
        }

        if (glideP > 0.04) {
          const dotAlpha = Math.min(1, glideP / 0.18);
          eng.transfer.trail.push({ x: gx, y: gy, life: 1.0, r: 226, g: 220, b: 255 });
          if (glideP >= 0.25) {
            const rDot = 1.65 + Math.sin(glideP * Math.PI) * 0.32;
            ctx.fillStyle = `rgba(255,255,255,${dotAlpha.toFixed(3)})`;
            ctx.beginPath();
            ctx.arc(gx, gy, rDot, 0, Math.PI * 2);
            ctx.fill();
          }
        }

        if (glideP >= 1 && !eng.transfer.impactFired) {
          eng.transfer.impactFired = true;
          eng.motePhase = "docked";
          novaFxRef.current?.triggerMoonImpact(13.8);
        }
        return true;
      }

      // ---- 1.5) ANY ACTIVE -> FOCUS: 4 motes form bg circle first -> purple arc sweeps clockwise ----
      if (eng.motePhase === "toFocus") {
        const el = nowMs - eng.transfer.startMs;
        const totalP = Math.min(1, Math.max(0, el / eng.transfer.toFocusDur));
        const formP = Math.min(1, totalP / 0.46);
        const eForm = easeInOutCubic(formP);
        const sweepP = Math.max(0, Math.min(1, (totalP - 0.42) / 0.58));
        const eSweep = easeOutCubic(sweepP);

        const R = 6.2;
        const bgReveal = Math.max(0, Math.min(1, (formP - 0.35) / 0.65));
        if (bgReveal > 0.01) {
          const bgScale = 0.78 + 0.22 * easeOutCubic(bgReveal);
          drawFocusDial(ctx, rightX, CY, bgScale, focusProg * eSweep, [167, 139, 250], bgReveal);
        }

        const motesFade = 1 - Math.max(0, (formP - 0.52) / 0.48);
        if (motesFade > 0.01) {
          for (let i = 0; i < 4; i++) {
            const m = eng.motes[i];
            const ang = -Math.PI * 0.5 + (i * Math.PI) / 2;
            const tx = Math.cos(ang) * R;
            const ty = Math.sin(ang) * R;
            [m.ox, m.vox] = springStep(m.ox, m.vox, tx, 340, 22, dt);
            [m.oy, m.voy] = springStep(m.oy, m.voy, ty, 340, 22, dt);
            const tangentRot = ang + Math.PI * 0.5;
            [m.w, m.vw] = springStep(m.w, m.vw, 2.0 + 3.2 * eForm, 260, 20, dt);
            [m.h, m.vh] = springStep(m.h, m.vh, 2.0, 260, 20, dt);
            [m.rot, m.vrot] = springStep(m.rot, m.vrot, tangentRot, 240, 18, dt);
            m.r += (210 - m.r) * Math.min(1, dt * 14);
            m.g += (208 - m.g) * Math.min(1, dt * 14);
            m.b += (220 - m.b) * Math.min(1, dt * 14);

            ctx.save();
            ctx.translate(rightX + m.ox, CY + m.oy);
            ctx.rotate(m.rot);
            ctx.fillStyle = `rgba(${Math.round(m.r)},${Math.round(m.g)},${Math.round(m.b)},${(motesFade * 0.72).toFixed(3)})`;
            ctx.beginPath();
            ctx.roundRect(-m.w / 2, -m.h / 2, m.w, m.h, Math.min(m.w, m.h) / 2);
            ctx.fill();
            ctx.restore();
          }
        }

        eng.focusPieScale = 1;
        if (totalP >= 1) {
          eng.focusPieScale = 1;
          eng.focusPieVel = 0;
          eng.motePhase = "active";
        }
        return true;
      }

      // ---- 1.6) FOCUS -> ANY ACTIVE: rewind arc & shrink bg circle to 1 action-colored dot -> unfold ----
      if (eng.motePhase === "fromFocus") {
        const el = nowMs - eng.transfer.startMs;
        const shrinkP = Math.min(1, Math.max(0, el / eng.transfer.fromFocusShrink));
        const [ar, ag, ab] = eng.transfer.color;
        const arcLeft = Math.max(0, 1 - shrinkP * 1.85);
        const circleS = Math.max(
          0,
          1 - easeInOutCubic(Math.max(0, (shrinkP - 0.15) / 0.85))
        );
        if (circleS > 0.05) {
          drawFocusDial(ctx, rightX, CY, circleS, focusProg * arcLeft, [167, 139, 250], circleS);
        }
        const dotP = Math.max(0, Math.min(1, (shrinkP - 0.25) / 0.75));
        if (dotP > 0.02) {
          const dotR = 1.7 * easeOutCubic(dotP);
          ctx.fillStyle = `rgba(${ar},${ag},${ab},${Math.min(1, dotP * 1.4).toFixed(3)})`;
          ctx.beginPath();
          ctx.arc(rightX, CY, Math.max(0.5, dotR), 0, Math.PI * 2);
          ctx.fill();
        }
        if (shrinkP >= 1) {
          eng.motePhase = "warping";
          eng.transfer.startMs = nowMs - (eng.transfer.warpInDelay + eng.transfer.popDur * 0.65);
        }
        return true;
      }

      // ---- 2) IDLE -> ACTIVE: Action-Colored Dot Spawn -> Bespoke Physical Transformation ----
      if (eng.motePhase === "warping") {
        const el = nowMs - eng.transfer.startMs;
        if (el < eng.transfer.warpInDelay) return true;

        const sincePop = el - eng.transfer.warpInDelay;
        const popP = Math.min(1, Math.max(0, sincePop / eng.transfer.popDur));
        const splitP = Math.max(
          0,
          Math.min(1, (sincePop - eng.transfer.popDur * 0.65) / eng.transfer.splitDur)
        );
        const easeSplit = easeOutCubic(splitP);
        const [ar, ag, ab] = eng.transfer.color;
        const seedDiam = Math.max(0.6, 3.3 * easeOutBack(popP, 1.15));

        if (curMode === "focus") {
          const bgP = Math.min(1, splitP / 0.42);
          const sweepP = Math.max(0, Math.min(1, (splitP - 0.38) / 0.62));
          const circleScale = 0.26 + 0.74 * easeOutCubic(bgP);
          const dotToRingFade = Math.max(0, 1 - bgP * 1.35);

          if (dotToRingFade > 0.02) {
            ctx.fillStyle = `rgba(210,208,220,${(dotToRingFade * 0.72).toFixed(3)})`;
            ctx.beginPath();
            ctx.arc(rightX, CY, Math.max(0.6, seedDiam * 0.5 * (1 + bgP * 1.1)), 0, Math.PI * 2);
            ctx.fill();
          }

          if (bgP > 0.06) {
            drawFocusDial(
              ctx,
              rightX,
              CY,
              circleScale,
              focusProg * easeOutCubic(sweepP),
              eng.transfer.color,
              Math.min(1, bgP * 1.25)
            );
          }

          eng.focusPieScale = circleScale;
          if (splitP >= 1) {
            eng.focusPieScale = 1;
            eng.focusPieVel = 0;
            eng.motePhase = "active";
          }
          return true;
        }

        if (curMode === "media") {
          const lineP = Math.max(0, Math.min(1, splitP / 0.36));
          const divP = Math.max(0, Math.min(1, (splitP - 0.34) / 0.34));
          const riseP = Math.max(0, Math.min(1, (splitP - 0.62) / 0.38));

          const eLine = easeInOutCubic(lineP);
          const eDiv = easeOutCubic(divP);
          const eRise = easeOutCubic(riseP);

          for (let i = 0; i < 4; i++) {
            const m = eng.motes[i];
            const target = computeLocalMoteTargets("media", i, t, eng.orbitAngle, mediaBands);
            const lineSlotX = MEDIA_BAR_OFFSETS[i] * 0.84;
            const ox = lineSlotX * eLine + (MEDIA_BAR_OFFSETS[i] - lineSlotX) * eDiv;
            const lineSegW = seedDiam + (4.7 - seedDiam) * eLine;
            const mw = lineSegW + (2.35 - lineSegW) * eDiv;
            const baseH = seedDiam + (2.35 - seedDiam) * eLine;
            const mh = baseH + (target.th - baseH) * eRise;

            m.ox = ox;
            m.oy = 0;
            m.vox = 0;
            m.voy = 0;
            m.w = mw;
            m.h = mh;
            m.vw = 0;
            m.vh = 0;
            m.rot = 0;
            m.alpha = 0.94;
            m.r = ar;
            m.g = ag;
            m.b = ab;

            ctx.save();
            ctx.translate(rightX + ox, CY);
            ctx.fillStyle = `rgba(${ar},${ag},${ab},0.94)`;
            ctx.beginPath();
            ctx.roundRect(-mw / 2, -mh / 2, mw, mh, Math.min(mw, mh) / 2);
            ctx.fill();
            ctx.restore();
          }

          if (splitP >= 1) eng.motePhase = "active";
          return true;
        }

        for (let i = 0; i < 4; i++) {
          const m = eng.motes[i];
          const target = computeLocalMoteTargets(curMode, i, t, eng.orbitAngle, mediaBands);
          let ox = 0;
          let oy = 0;
          let mw = seedDiam;
          let mh = seedDiam;
          let rot = 0;
          let alpha = Math.min(1, popP * 1.4);

          if (curMode === "working" || curMode === "welcome") {
            const targetR = Math.hypot(target.tx, target.ty);
            const targetAng = Math.atan2(target.ty, target.tx);
            const spiralAng = targetAng - (1 - easeSplit) * 1.65;
            const curR = targetR * easeSplit;
            ox = Math.cos(spiralAng) * curR;
            oy = Math.sin(spiralAng) * curR;
            mw = seedDiam + (target.tw - seedDiam) * easeSplit;
            mh = seedDiam + (target.th - seedDiam) * easeSplit;
            alpha *= 0.92 + (target.talpha - 0.92) * easeSplit;
          } else if (curMode === "done") {
            const headPos = easeOutCubic(splitP) * 3;
            const segPos = Math.min(i, headPos);
            const lo = Math.floor(segPos);
            const hi = Math.min(3, lo + 1);
            const frac = segPos - lo;
            const pLo = DONE_CHECKMARK_SEGMENTS[lo];
            const pHi = DONE_CHECKMARK_SEGMENTS[hi];
            ox = pLo.x + (pHi.x - pLo.x) * frac;
            oy = pLo.y + (pHi.y - pLo.y) * frac;
            const localGrow = Math.max(0, Math.min(1, headPos - (i - 0.6)));
            const eGrow = easeOutCubic(localGrow);
            mw = seedDiam + (target.tw - seedDiam) * eGrow;
            mh = seedDiam + (target.th - seedDiam) * eGrow;
            rot = target.trot * eGrow;
            alpha *= 0.98;
          } else if (curMode === "alert") {
            const startY = -3.7;
            if (i < 3) {
              const stemP = easeOutCubic(Math.min(1, splitP * 1.25));
              ox = 0;
              oy = startY + (target.ty - startY) * stemP;
              mw = seedDiam + (target.tw - seedDiam) * stemP;
              mh = seedDiam + (target.th - seedDiam) * stemP;
            } else {
              const dropRaw = Math.max(0, Math.min(1, (splitP - 0.22) / 0.78));
              const dropE = easeOutBack(dropRaw, 1.35);
              const originY = -0.5;
              ox = 0;
              oy =
                dropRaw <= 0
                  ? startY + (originY - startY) * easeOutCubic(Math.min(1, splitP / 0.22))
                  : originY + (target.ty - originY) * dropE;
              mw = seedDiam + (target.tw - seedDiam) * Math.min(1, dropRaw * 1.4);
              mh = seedDiam + (target.th - seedDiam) * Math.min(1, dropRaw * 1.4);
            }
          }

          m.ox = ox;
          m.oy = oy;
          m.vox = 0;
          m.voy = 0;
          m.w = mw;
          m.h = mh;
          m.vw = 0;
          m.vh = 0;
          m.rot = rot;
          m.vrot = 0;
          m.alpha = alpha;
          m.valpha = 0;
          m.r = ar;
          m.g = ag;
          m.b = ab;

          ctx.save();
          ctx.translate(rightX + ox, CY + oy);
          ctx.rotate(rot);
          ctx.fillStyle = `rgba(${ar},${ag},${ab},${Math.max(0, Math.min(1, alpha)).toFixed(3)})`;
          const rw = Math.max(1.0, mw);
          const rh = Math.max(1.0, mh);
          ctx.beginPath();
          ctx.roundRect(-rw / 2, -rh / 2, rw, rh, Math.min(rw, rh) / 2);
          ctx.fill();
          ctx.restore();
        }

        if (splitP >= 1) {
          if (curMode === "working" || curMode === "welcome") eng.orbitLockBlend = 1;
          eng.motePhase = "active";
        }
        return true;
      }

      // ---- 3) ACTIVE RIGHT-LOCKED INDICATORS ----
      if (curMode === "focus") {
        [eng.focusPieScale, eng.focusPieVel] = springStep(
          eng.focusPieScale,
          eng.focusPieVel,
          1,
          240,
          18,
          dt
        );
        drawFocusDial(ctx, rightX, CY, Math.max(0, eng.focusPieScale), focusProg, [167, 139, 250], 1);
        return true;
      }

      const isOrbitState = curMode === "working" || curMode === "welcome";
      if (isOrbitState) {
        eng.orbitLockBlend = Math.min(1, eng.orbitLockBlend + dt * 3.8);
      } else {
        eng.orbitLockBlend = 0;
      }

      for (let i = 0; i < 4; i++) {
        const m = eng.motes[i];
        const target = computeLocalMoteTargets(curMode, i, t, eng.orbitAngle, mediaBands);

        if (isOrbitState && eng.orbitLockBlend >= 0.99) {
          m.ox = target.tx;
          m.oy = target.ty;
          m.vox = 0;
          m.voy = 0;
          m.w += (target.tw - m.w) * Math.min(1, dt * 14);
          m.h += (target.th - m.h) * Math.min(1, dt * 14);
          m.rot = 0;
          m.alpha += (target.talpha - m.alpha) * Math.min(1, dt * 14);
          m.r += (target.tr - m.r) * Math.min(1, dt * 12);
          m.g += (target.tg - m.g) * Math.min(1, dt * 12);
          m.b += (target.tb - m.b) * Math.min(1, dt * 12);
        } else {
          const stiff = curMode === "media" ? 260 : 195;
          const damp = curMode === "media" ? 19 : 16;
          [m.ox, m.vox] = springStep(m.ox, m.vox, target.tx, stiff, damp, dt);
          [m.oy, m.voy] = springStep(m.oy, m.voy, target.ty, stiff, damp, dt);
          if (isOrbitState) {
            const b = eng.orbitLockBlend * eng.orbitLockBlend;
            m.ox = m.ox * (1 - b) + target.tx * b;
            m.oy = m.oy * (1 - b) + target.ty * b;
          }
          [m.w, m.vw] = springStep(m.w, m.vw, target.tw, 230, 18, dt);
          [m.h, m.vh] = springStep(m.h, m.vh, target.th, curMode === "media" ? 360 : 230, 18, dt);
          [m.rot, m.vrot] = springStep(m.rot, m.vrot, target.trot, 200, 17, dt);
          [m.alpha, m.valpha] = springStep(m.alpha, m.valpha, target.talpha, 200, 16, dt);
          m.r += (target.tr - m.r) * Math.min(1, dt * 12);
          m.g += (target.tg - m.g) * Math.min(1, dt * 12);
          m.b += (target.tb - m.b) * Math.min(1, dt * 12);
        }

        ctx.save();
        ctx.translate(rightX + m.ox, CY + m.oy);
        ctx.rotate(m.rot);
        ctx.fillStyle = `rgba(${Math.round(m.r)},${Math.round(m.g)},${Math.round(m.b)},${Math.max(
          0,
          Math.min(1, m.alpha)
        ).toFixed(3)})`;
        const mw = Math.max(1.1, m.w);
        const mh = Math.max(1.1, m.h);
        ctx.beginPath();
        ctx.roundRect(-mw / 2, -mh / 2, mw, mh, Math.min(mw, mh) / 2);
        ctx.fill();
        ctx.restore();
      }

      return true;
    };

    const tick = (nowMs: number) => {
      if (pausedRef.current) {
        rafId = 0;
        return;
      }
      const dt = Math.min(0.04, Math.max(0.001, (nowMs - lastFrameMs) / 1000));
      lastFrameMs = nowMs;
      const keepRunning = drawFrame(nowMs, dt);
      if (keepRunning && !prefersReducedMotion()) {
        rafId = window.requestAnimationFrame(tick);
      } else {
        rafId = 0;
      }
    };

    const wake = () => {
      if (pausedRef.current) return;
      if (!rafId) {
        lastFrameMs = performance.now();
        if (prefersReducedMotion()) {
          drawFrame(lastFrameMs, 0.016);
        } else {
          rafId = window.requestAnimationFrame(tick);
        }
      }
    };

    wakeRef.current = wake;
    if (!pausedRef.current) {
      wake();
    }

    return () => {
      wakeRef.current = null;
      if (rafId) window.cancelAnimationFrame(rafId);
    };
  }, [mediaBandsRef, novaFxRef, pillInnerWidthRef]);

  return (
    <canvas
      ref={canvasRef}
      className="nova-pill-indicator-canvas"
      aria-hidden="true"
    />
  );
};
