import React, { useEffect, useLayoutEffect, useRef } from "react";
import { isTauriRuntime, novaApi } from "../lib/novaClient";
import { playNovaCue } from "../lib/soundEngine";
import { computeShortestBottomArcDelta } from "../lib/pillIndicator";

export type NovaState = "idle" | "active" | "alert";

export interface NovaMotionBridge {
  alignMoonToBottom: (durationMs?: number) => void;
  triggerMoonImpact: (burstVel?: number) => void;
  triggerMoonWarpPulse: () => void;
  triggerDoneSmile: () => void;
}

export interface NovaIntroPose {
  active: boolean;
  yaw: number;
  pitch: number;
  eyeOpen: number;
  happySmile: number;
  ringScale: number;
  moonAngle: number;
  moonTrail: number;
  glowBoost: number;
  blendToLive: number;
}

interface NovaProps {
  state: NovaState;
  size?: number;
  renderScale?: number;
  paused?: boolean;
  soundEnabled?: boolean;
  activeRef?: React.MutableRefObject<boolean>;
  wakeRef?: React.MutableRefObject<(() => void) | null>;
  morphingRef?: React.MutableRefObject<boolean>;
  introPoseRef?: React.MutableRefObject<NovaIntroPose | null>;
  fxRef?: React.MutableRefObject<NovaMotionBridge | null>;
}

const VIOLET_RGB: [number, number, number] = [167, 139, 250];
const MOON_BOTTOM_ANGLE = Math.PI * 0.5;

// Spherical eye constants (yaw spacing & base upward pitch in radians)
const EYE_SP = 0.34;
const EYE_P = 0.06;
const BOOP_DURATION_MS = 960;

const SPARKLE_SEEDS = [
  { angle: -0.78, dist: 0.445, delay: 0.06, dur: 0.44, r: 0.056 },
  { angle: -2.28, dist: 0.455, delay: 0.11, dur: 0.42, r: 0.048 },
  { angle: 0.62, dist: 0.44, delay: 0.16, dur: 0.4, r: 0.044 },
  { angle: 2.38, dist: 0.45, delay: 0.09, dur: 0.45, r: 0.05 },
];

function drawRoundedPill(
  ctx: CanvasRenderingContext2D,
  x: number,
  y: number,
  w: number,
  h: number
) {
  const r = Math.max(0, Math.min(w * 0.5, h * 0.5));
  ctx.beginPath();
  ctx.moveTo(x + r, y);
  ctx.arcTo(x + w, y, x + w, y + h, r);
  ctx.arcTo(x + w, y + h, x, y + h, r);
  ctx.arcTo(x, y + h, x, y, r);
  ctx.arcTo(x, y, x + w, y, r);
  ctx.closePath();
}

function drawTinyStar(
  ctx: CanvasRenderingContext2D,
  x: number,
  y: number,
  outerR: number,
  alpha: number
) {
  if (alpha <= 0.02 || outerR <= 0.4) return;
  const innerR = outerR * 0.32;
  ctx.save();
  ctx.globalAlpha = Math.max(0, Math.min(1, alpha));
  ctx.fillStyle = "#ffffff";
  ctx.beginPath();
  for (let i = 0; i < 8; i++) {
    const a = (i * Math.PI) / 4;
    const r = i % 2 === 0 ? outerR : innerR;
    const px = x + Math.cos(a) * r;
    const py = y + Math.sin(a) * r;
    if (i === 0) ctx.moveTo(px, py);
    else ctx.lineTo(px, py);
  }
  ctx.closePath();
  ctx.fill();
  ctx.restore();
}

export const Nova: React.FC<NovaProps> = ({
  state,
  size = 34,
  renderScale = 1,
  paused = false,
  soundEnabled = true,
  activeRef,
  wakeRef,
  morphingRef,
  introPoseRef,
  fxRef,
}) => {
  const canvasRef = useRef<HTMLCanvasElement | null>(null);
  const stateRef = useRef<NovaState>(state);
  const pausedRef = useRef<boolean>(paused);
  const soundEnabledRef = useRef<boolean>(soundEnabled);
  const resumeRenderRef = useRef<(() => void) | null>(null);
  stateRef.current = state;
  pausedRef.current = paused;
  soundEnabledRef.current = soundEnabled;

  const isPaused = () => pausedRef.current || (activeRef ? !activeRef.current : false);

  useEffect(() => {
    if (!paused && (!activeRef || activeRef.current) && resumeRenderRef.current) {
      resumeRenderRef.current();
    }
  }, [paused, activeRef]);

  // Persistent gaze, blink, orbital phase, and click reaction state across re-renders
  const gazeRef = useRef({
    lookX: 0,
    lookY: 0,
    hasPointer: false,
    lastMoveMs: 0,
    yaw: 0,
    pitch: 0,
    phase: 0,
    moonPhase: 0,
    orbitBurstVel: 0,
    wanderX: 0,
    wanderY: 0,
    nextWanderMs: 0,
    blinkStartMs: 0,
    doubleBlinkAtMs: 0,
    nextBlinkMs: 0,
    boopStartMs: 0,
    boopSeedAngle: 0,
    doneSmileStartMs: 0,
    ffActive: false,
    ffStartMs: 0,
    ffDurMs: 340,
    ffFrom: 0,
    ffTo: 0,
    impactGlow: 0,
    warpOutStartMs: -9999,
  });

  const handleNovaClick = (e: React.MouseEvent<HTMLCanvasElement>) => {
    e.stopPropagation();
    if (introPoseRef?.current?.active) return;

    const nowMs = performance.now();
    const g = gazeRef.current;
    g.boopStartMs = nowMs;
    g.boopSeedAngle += 1.15;
    g.orbitBurstVel = Math.min(g.orbitBurstVel + 21.5, 34);
    playNovaCue("nova_boop", soundEnabledRef.current);
    resumeRenderRef.current?.();
  };

  useLayoutEffect(() => {
    const canvas = canvasRef.current;
    if (!canvas) return;
    const ctx = canvas.getContext("2d");
    if (!ctx) return;

    const dpr = window.devicePixelRatio || 1;
    const renderDpr = dpr * Math.max(1, renderScale);
    canvas.width = size * renderDpr;
    canvas.height = size * renderDpr;
    ctx.setTransform(renderDpr, 0, 0, renderDpr, 0, 0);

    let rafId = 0;
    let lastFrame = performance.now();
    let lastRectSync = 0;
    let cachedCenterX = 0;
    let cachedCenterY = 0;
    let hasCachedCenter = false;

    let cachedGradientKey = "";
    let cachedHalo: CanvasGradient | null = null;

    const syncCanvasCenter = (nowMs: number) => {
      const rect = canvas.getBoundingClientRect();
      if (rect.width > 0 && rect.height > 0) {
        cachedCenterX = rect.left + rect.width * 0.5;
        cachedCenterY = rect.top + rect.height * 0.5;
        hasCachedCenter = true;
        lastRectSync = nowMs;
      }
    };

    syncCanvasCenter(lastFrame);

    const g = gazeRef.current;
    if (g.nextBlinkMs === 0) {
      g.nextBlinkMs = lastFrame + 1600 + Math.random() * 2400;
      g.nextWanderMs = lastFrame + 2500 + Math.random() * 3000;
    }

    const updateGaze = (clientX: number, clientY: number) => {
      if (isPaused()) return;
      const nowMs = performance.now();
      if ((!hasCachedCenter || nowMs - lastRectSync > 1800) && !morphingRef?.current) {
        syncCanvasCenter(nowMs);
      }
      const centerX = hasCachedCenter ? cachedCenterX : (window.innerWidth || 900) * 0.5;
      const centerY = hasCachedCenter ? cachedCenterY : 28;

      const dx = clientX - centerX;
      const dy = clientY - centerY;

      g.lookX = Math.tanh(dx / 240);
      g.lookY = -Math.tanh(dy / 190);
      g.hasPointer = true;
      g.lastMoveMs = nowMs;
    };

    const onMouseMove = (event: MouseEvent) => updateGaze(event.clientX, event.clientY);
    window.addEventListener("mousemove", onMouseMove, { passive: true });
    const onResize = () => syncCanvasCenter(performance.now());
    window.addEventListener("resize", onResize);

    let unlistenPointer: (() => void) | undefined;
    if (isTauriRuntime()) {
      void novaApi.onIslandPointer(({ x, y }) => updateGaze(x, y)).then((unlisten) => {
        unlistenPointer = unlisten;
      });
    }

    const computeBlinkOpen = (nowMs: number): number => {
      if (g.doubleBlinkAtMs > 0 && nowMs >= g.doubleBlinkAtMs) {
        g.blinkStartMs = g.doubleBlinkAtMs;
        g.doubleBlinkAtMs = 0;
      }
      if (nowMs >= g.nextBlinkMs) {
        g.blinkStartMs = nowMs;
        if (Math.random() < 0.22) {
          g.doubleBlinkAtMs = nowMs + 230;
        }
        g.nextBlinkMs = nowMs + 2200 + Math.random() * 3200;
      }
      if (g.blinkStartMs <= 0) return 1;
      const elapsed = nowMs - g.blinkStartMs;
      if (elapsed < 70) {
        const t = elapsed / 70;
        const ease = t * t * (3 - 2 * t);
        return 1 - 0.94 * ease;
      }
      if (elapsed < 200) {
        const t = (elapsed - 70) / 130;
        const easeOut = 1 - (1 - t) * (1 - t);
        return 0.06 + 0.94 * easeOut;
      }
      g.blinkStartMs = 0;
      return 1;
    };

    const drawFrame = (advanceTime: boolean) => {
      const curState = stateRef.current;
      // Keep Nova's ring and aura harmonious violet on every state (never clash with yellow/green indicators)
      const [r, green, b] = VIOLET_RGB;

      const nowMs = performance.now();
      const dtMs = advanceTime ? Math.min(40, Math.max(1, nowMs - lastFrame)) : 0;
      const dtSec = dtMs / 1000;
      lastFrame = nowMs;

      const motionRate =
        curState === "alert" ? 0.0011 : curState === "active" ? 0.0009 : 0.00022;
      g.phase += dtMs * motionRate;

      let alignTrail = 0;
      if (g.ffActive) {
        const p = Math.min(1, Math.max(0, (nowMs - g.ffStartMs) / Math.max(1, g.ffDurMs)));
        const ease = p < 0.5 ? 4 * p * p * p : 1 - Math.pow(-2 * p + 2, 3) / 2;
        g.moonPhase = g.ffFrom + (g.ffTo - g.ffFrom) * ease;
        alignTrail = Math.sin(p * Math.PI) * 0.45;
        if (p >= 1) {
          g.ffActive = false;
          g.moonPhase = g.ffTo;
        }
      } else {
        const baseOrbitRate = curState === "idle" ? 0.0002 : curState === "active" ? 0.0004 : 0.0005;
        g.moonPhase += dtMs * baseOrbitRate;

        if (g.orbitBurstVel > 0.015 && dtSec > 0) {
          g.moonPhase += g.orbitBurstVel * dtSec;
          g.orbitBurstVel *= Math.exp(-2.45 * dtSec);
          if (g.orbitBurstVel < 0.015) g.orbitBurstVel = 0;
        }
      }

      if (g.impactGlow > 0.005 && dtSec > 0) {
        g.impactGlow *= Math.exp(-3.8 * dtSec);
      } else if (g.impactGlow <= 0.005) {
        g.impactGlow = 0;
      }

      const pointerRestingLong = !g.hasPointer || nowMs - g.lastMoveMs > 8500;
      if (pointerRestingLong && nowMs >= g.nextWanderMs) {
        g.wanderX = (Math.random() * 2 - 1) * 0.55;
        g.wanderY = (Math.random() * 2 - 1) * 0.25;
        g.nextWanderMs = nowMs + 2600 + Math.random() * 3400;
      }

      const activeLookX = pointerRestingLong ? g.wanderX : g.lookX;
      const activeLookY = pointerRestingLong ? g.wanderY : g.lookY;

      const tgYaw = activeLookX * 0.68;
      const tgPitch = activeLookY * 0.54;
      const kLook = dtSec > 0 ? 1 - Math.pow(0.0025, dtSec) : 0;
      g.yaw += (tgYaw - g.yaw) * kLook;
      g.pitch += (tgPitch - g.pitch) * kLook;

      const blinkOpen = computeBlinkOpen(nowMs);

      const intro = introPoseRef?.current;
      const inIntro = Boolean(intro?.active);

      // Cute Hop + Happy ^^ Smile + Comet Orbit click choreography
      let boopElapsed = -1;
      if (!inIntro && g.boopStartMs > 0) {
        boopElapsed = nowMs - g.boopStartMs;
        if (boopElapsed >= BOOP_DURATION_MS) {
          g.boopStartMs = 0;
          boopElapsed = -1;
        }
      }
      const boopP = boopElapsed >= 0 ? Math.min(1, boopElapsed / BOOP_DURATION_MS) : 0;

      let hopY = 0;
      let coreScaleX = 1;
      let coreScaleY = 1;
      let clickSmile = 0;
      let clickBlinkDip = 1;
      let clickGlow = 0;
      let clickRingBump = 0;
      let pulseRingP = -1;

      if (boopElapsed >= 0) {
        // 1) Squash-and-stretch hop (0..640ms), safely contained inside the canvas
        if (boopElapsed < 90) {
          const u = boopElapsed / 90;
          const s = Math.sin(u * Math.PI * 0.5);
          hopY = size * 0.026 * s;
          coreScaleX = 1 + 0.13 * s;
          coreScaleY = 1 - 0.13 * s;
        } else if (boopElapsed < 270) {
          const u = (boopElapsed - 90) / 180;
          const ease = 1 - Math.pow(1 - u, 3);
          const peak = Math.sin(u * Math.PI);
          hopY = size * (0.026 * (1 - ease) - 0.088 * peak);
          coreScaleX = 1 + 0.13 * (1 - ease) - 0.09 * peak;
          coreScaleY = 1 - 0.13 * (1 - ease) + 0.095 * peak;
        } else if (boopElapsed < 450) {
          const u = (boopElapsed - 270) / 180;
          const settle = Math.sin(u * Math.PI);
          hopY = size * 0.022 * settle;
          coreScaleX = 1 + 0.06 * settle;
          coreScaleY = 1 - 0.06 * settle;
        } else if (boopElapsed < 620) {
          const u = (boopElapsed - 450) / 170;
          const micro = Math.sin(u * Math.PI);
          hopY = -size * 0.016 * micro;
          coreScaleX = 1 - 0.022 * micro;
          coreScaleY = 1 + 0.022 * micro;
        }

        // 2) Happy ^^ smile with organic blink-in & blink-out
        if (boopElapsed < 55) {
          clickBlinkDip = 1 - 0.85 * (boopElapsed / 55);
        } else if (boopElapsed < 680) {
          clickSmile = 1;
        } else if (boopElapsed < 760) {
          clickBlinkDip = 0.15 + 0.85 * ((boopElapsed - 680) / 80);
        }

        // 3) Aura glow boost, ring breath, & expanding shockwave pulse
        if (boopElapsed < 620) {
          clickGlow = Math.sin((boopElapsed / 620) * Math.PI) * 0.56;
          clickRingBump = Math.sin((boopElapsed / 620) * Math.PI) * 0.065;
        }
        if (boopElapsed < 560) {
          pulseRingP = boopElapsed / 560;
        }
      } else if (!inIntro && g.doneSmileStartMs > 0) {
        // Brief happy ^^ smile when an agent completes a task cleanly
        const doneElapsed = nowMs - g.doneSmileStartMs;
        if (doneElapsed >= 1250) {
          g.doneSmileStartMs = 0;
        } else {
          if (doneElapsed < 360) {
            hopY = -size * 0.036 * Math.sin((doneElapsed / 360) * Math.PI);
          }
          if (doneElapsed < 60) {
            clickBlinkDip = 1 - 0.85 * (doneElapsed / 60);
          } else if (doneElapsed < 1100) {
            clickSmile = 1;
          } else if (doneElapsed < 1190) {
            clickBlinkDip = 0.15 + 0.85 * ((doneElapsed - 1100) / 90);
          }
        }
      }

      const clickTrail = !inIntro
        ? Math.max(alignTrail, Math.min(1, g.orbitBurstVel / 13.5))
        : 0;
      const liveEyeOpen = Math.min(blinkOpen, clickBlinkDip);

      const blend = inIntro ? Math.max(0, Math.min(1, intro!.blendToLive)) : 1;
      const smileCenterPull = clickSmile > 0.5 ? 0.55 : 0;
      const liveYaw = g.yaw * (1 - smileCenterPull);
      const livePitch = g.pitch * (1 - smileCenterPull) + (clickSmile > 0.5 ? 0.09 : 0);

      const drawYaw = inIntro ? intro!.yaw * (1 - blend) + liveYaw * blend : liveYaw;
      const drawPitch = inIntro ? intro!.pitch * (1 - blend) + livePitch * blend : livePitch;
      const eyeOpen = inIntro ? intro!.eyeOpen * (1 - blend) + liveEyeOpen * blend : liveEyeOpen;
      const happySmile = inIntro ? intro!.happySmile * (1 - blend) : clickSmile;
      const ringScale = inIntro
        ? intro!.ringScale * (1 - blend) + blend
        : 1 + clickRingBump + g.impactGlow * 0.025;
      const glowBoost = inIntro ? intro!.glowBoost * (1 - blend) : clickGlow + g.impactGlow * 0.28;
      const moonTrail = inIntro ? intro!.moonTrail * (1 - blend) : clickTrail;
      if (inIntro) {
        g.moonPhase = intro!.moonAngle;
      }

      ctx.clearRect(0, 0, size, size);
      const cx = size / 2;
      const cy = size / 2;
      const baseR = size * 0.34;

      const gradKey = `${r},${green},${b},${size}`;
      if (!cachedHalo || cachedGradientKey !== gradKey) {
        const halo = ctx.createRadialGradient(cx, cy, baseR * 0.15, cx, cy, size * 0.49);
        halo.addColorStop(0, `rgba(${r}, ${green}, ${b}, 0.3)`);
        halo.addColorStop(0.7, `rgba(${r}, ${green}, ${b}, 0.08)`);
        halo.addColorStop(1, `rgba(${r}, ${green}, ${b}, 0)`);
        cachedHalo = halo;
        cachedGradientKey = gradKey;
      }
      if (glowBoost > 0.01) {
        const boostHalo = ctx.createRadialGradient(cx, cy, baseR * 0.1, cx, cy, size * 0.5);
        boostHalo.addColorStop(
          0,
          `rgba(${r}, ${green}, ${b}, ${Math.min(0.72, 0.3 + glowBoost * 0.38)})`
        );
        boostHalo.addColorStop(
          0.68,
          `rgba(${r}, ${green}, ${b}, ${Math.min(0.28, 0.08 + glowBoost * 0.14)})`
        );
        boostHalo.addColorStop(1, `rgba(${r}, ${green}, ${b}, 0)`);
        ctx.fillStyle = boostHalo;
      } else {
        ctx.fillStyle = cachedHalo;
      }
      ctx.beginPath();
      ctx.arc(cx, cy, size * 0.49, 0, Math.PI * 2);
      ctx.fill();

      // Expanding soft aura ripple on click (stays cleanly inside 0.485 * size)
      if (pulseRingP >= 0 && pulseRingP < 1) {
        const easeOut = 1 - Math.pow(1 - pulseRingP, 3);
        const rippleR = baseR * 0.96 + (size * 0.485 - baseR * 0.96) * easeOut;
        const rippleAlpha = (1 - pulseRingP) * (1 - pulseRingP) * 0.72;
        ctx.strokeStyle = `rgba(${r}, ${green}, ${b}, ${rippleAlpha})`;
        ctx.lineWidth = Math.max(0.9, size * 0.042 * (1 - pulseRingP * 0.55));
        ctx.beginPath();
        ctx.arc(cx, cy, rippleR, 0, Math.PI * 2);
        ctx.stroke();
      }

      const ringRadius = baseR * 1.17 * ringScale;
      const ringAlpha = inIntro
        ? 0.68 * (1 - blend) + 0.56 * blend
        : 0.56 + clickGlow * 0.42;
      ctx.strokeStyle = `rgba(${r}, ${green}, ${b}, ${Math.min(0.96, ringAlpha)})`;
      ctx.lineWidth = Math.max(1, size * 0.042);
      ctx.beginPath();
      ctx.arc(cx, cy, ringRadius, 0, Math.PI * 2);
      ctx.stroke();

      const livePulse =
        curState === "idle"
          ? 1 + 0.006 * Math.sin(g.phase)
          : 1 + 0.025 * Math.sin(g.phase * 1.8);
      const pulse = inIntro ? 1 * (1 - blend) + livePulse * blend : livePulse;
      const coreR = baseR * 0.94 * pulse;

      // Apply squash-and-stretch hop transform to Nova's body & face
      ctx.save();
      ctx.translate(cx, cy + hopY);
      ctx.scale(coreScaleX, coreScaleY);
      ctx.translate(-cx, -cy);

      ctx.fillStyle = "#a78bfa";
      ctx.beginPath();
      ctx.arc(cx, cy, coreR, 0, Math.PI * 2);
      ctx.fill();

      ctx.save();
      ctx.beginPath();
      ctx.arc(cx, cy, coreR, 0, Math.PI * 2);
      ctx.clip();

      const eyeW = Math.max(1.5, size * 0.078);
      const eyeH = Math.max(3.3, size * 0.168);
      ctx.fillStyle = "rgba(3, 5, 12, 0.94)";
      ctx.strokeStyle = "rgba(3, 5, 12, 0.94)";

      for (const sd of [-1, 1]) {
        const eyeYaw = sd * EYE_SP + drawYaw;
        const eyePitch = EYE_P + drawPitch;
        const cp = Math.cos(eyePitch);
        if (Math.cos(eyeYaw) * cp <= 0.04) continue;

        const ex = cx + Math.sin(eyeYaw) * cp * (coreR * 0.86);
        const ey = cy - Math.sin(eyePitch) * (coreR * 0.84);
        const fx = Math.max(0.24, Math.cos(eyeYaw));
        const fy = Math.max(0.28, cp);
        const hh = Math.max(eyeH * eyeOpen, eyeW * 0.34);

        ctx.save();
        ctx.translate(ex, ey);
        ctx.scale(fx, fy);
        if (happySmile > 0.5) {
          // Subtle rosy-lavender cheek glint only on playful boop click
          if (boopElapsed >= 0 && clickSmile > 0.5) {
            ctx.fillStyle = "rgba(244, 180, 255, 0.34)";
            ctx.beginPath();
            ctx.ellipse(sd * eyeW * 0.65, eyeH * 0.42, eyeW * 0.62, eyeW * 0.32, 0, 0, Math.PI * 2);
            ctx.fill();
            ctx.fillStyle = "rgba(3, 5, 12, 0.94)";
          }
          ctx.lineWidth = Math.max(1.3, eyeW * 0.82);
          ctx.lineCap = "round";
          ctx.beginPath();
          ctx.arc(0, eyeH * 0.18, eyeW * 0.88, Math.PI * 1.15, Math.PI * 1.85);
          ctx.stroke();
        } else {
          drawRoundedPill(ctx, -eyeW * 0.5, -hh * 0.5, eyeW, hh);
          ctx.fill();
        }
        ctx.restore();
      }
      ctx.restore();
      ctx.restore();

      // Tiny starlight sparkles twinkling around the ring on click
      if (boopElapsed >= 0 && boopP < 0.72) {
        for (const sp of SPARKLE_SEEDS) {
          const localP = (boopP - sp.delay) / sp.dur;
          if (localP <= 0 || localP >= 1) continue;
          const env = Math.sin(localP * Math.PI);
          const a = sp.angle + g.boopSeedAngle;
          const dist = size * (sp.dist - 0.03 * (1 - localP));
          drawTinyStar(
            ctx,
            cx + Math.cos(a) * dist,
            cy + Math.sin(a) * dist,
            Math.max(1.1, size * sp.r * env),
            env * 0.92
          );
        }
      }

      const visibleMoonPhase = g.moonPhase;

      if (moonTrail > 0.02) {
        const steps = 10;
        for (let k = 1; k <= steps; k++) {
          const ta = visibleMoonPhase - k * 0.11 * moonTrail;
          ctx.fillStyle = `rgba(221, 214, 254, ${(1 - k / (steps + 1)) * 0.52 * moonTrail})`;
          ctx.beginPath();
          ctx.arc(
            cx + Math.cos(ta) * ringRadius,
            cy + Math.sin(ta) * ringRadius,
            Math.max(0.55, size * 0.038 * (1 - k / (steps + 2))),
            0,
            Math.PI * 2
          );
          ctx.fill();
        }
      }

      const moonX = cx + Math.cos(visibleMoonPhase) * ringRadius;
      const moonY = cy + Math.sin(visibleMoonPhase) * ringRadius;

      // Pure white round moon pulse when an action warps out to the right indicator
      const warpEl = !inIntro ? nowMs - g.warpOutStartMs : -1;
      let moonWarpBoost = 0;
      let moonScaleDip = 0;
      if (warpEl >= 0 && warpEl < 170) {
        const wp = warpEl / 170;
        moonWarpBoost = Math.sin(wp * Math.PI);
        moonScaleDip =
          wp < 0.45
            ? -0.24 * Math.sin((wp / 0.45) * Math.PI)
            : 0.14 * Math.sin(((wp - 0.45) / 0.55) * Math.PI);
      }

      ctx.fillStyle = `rgba(255, 255, 255, ${Math.min(
        0.95,
        0.2 + moonTrail * 0.22 + g.impactGlow * 0.32 + moonWarpBoost * 0.4
      )})`;
      ctx.beginPath();
      ctx.arc(
        moonX,
        moonY,
        Math.max(
          1.2,
          size * (0.085 + moonTrail * 0.022 + g.impactGlow * 0.045 + moonWarpBoost * 0.042)
        ),
        0,
        Math.PI * 2
      );
      ctx.fill();
      ctx.fillStyle = "rgba(255, 255, 255, 0.97)";
      ctx.beginPath();
      ctx.arc(
        moonX,
        moonY,
        Math.max(0.75, size * (0.043 + g.impactGlow * 0.012) + moonScaleDip),
        0,
        Math.PI * 2
      );
      ctx.fill();
    };

    const render = () => {
      if (isPaused()) {
        rafId = 0;
        return;
      }
      drawFrame(true);
      rafId = requestAnimationFrame(render);
    };

    drawFrame(false);

    const wake = () => {
      if (!rafId && !isPaused()) {
        lastFrame = performance.now();
        rafId = requestAnimationFrame(render);
      }
    };
    resumeRenderRef.current = wake;
    if (wakeRef) wakeRef.current = wake;

    if (fxRef) {
      fxRef.current = {
        alignMoonToBottom: (durationMs = 340) => {
          if (introPoseRef?.current?.active) return;
          const nowMs = performance.now();
          const delta = computeShortestBottomArcDelta(g.moonPhase);
          g.ffActive = true;
          g.ffStartMs = nowMs;
          g.ffDurMs = Math.max(60, durationMs);
          g.ffFrom = g.moonPhase;
          g.ffTo = g.moonPhase + delta;
          wake();
        },
        triggerMoonImpact: (burstVel = 13.8) => {
          if (introPoseRef?.current?.active) return;
          g.ffActive = false;
          g.moonPhase = MOON_BOTTOM_ANGLE;
          g.orbitBurstVel = Math.max(g.orbitBurstVel, burstVel);
          g.impactGlow = 0.62;
          wake();
        },
        triggerMoonWarpPulse: () => {
          if (introPoseRef?.current?.active) return;
          g.warpOutStartMs = performance.now();
          g.orbitBurstVel = Math.max(g.orbitBurstVel, 4.2);
          wake();
        },
        triggerDoneSmile: () => {
          if (introPoseRef?.current?.active) return;
          g.doneSmileStartMs = performance.now();
          wake();
        },
      };
    }

    if (!isPaused()) {
      rafId = requestAnimationFrame(render);
    }
    return () => {
      resumeRenderRef.current = null;
      if (wakeRef) wakeRef.current = null;
      if (fxRef) fxRef.current = null;
      if (rafId) cancelAnimationFrame(rafId);
      window.removeEventListener("mousemove", onMouseMove);
      window.removeEventListener("resize", onResize);
      unlistenPointer?.();
    };
  }, [fxRef, introPoseRef, renderScale, size, wakeRef]);

  return (
    <canvas
      ref={canvasRef}
      style={{ width: size, height: size, cursor: "pointer", flexShrink: 0 }}
      onClick={handleNovaClick}
      aria-label="Nova"
    />
  );
};
