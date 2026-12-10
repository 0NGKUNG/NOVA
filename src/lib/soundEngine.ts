// Zero-Latency Pre-Baked Stereo Velvet WebAudio Chime Engine + Pure 1B Interstellar Supernova Boot Synth
export type SoundCue =
  | "ready"
  | "calendar_reminder"
  | "step"
  | "approval_needed"
  | "approved"
  | "denied"
  | "island_open"
  | "island_close"
  | "nova_boop";

const ALL_SOUND_CUES: readonly SoundCue[] = [
  "ready",
  "calendar_reminder",
  "step",
  "approval_needed",
  "approved",
  "denied",
  "island_open",
  "island_close",
  "nova_boop",
];

interface VelvetToneSpec {
  f0: number;
  f1?: number;
  start: number;
  attack: number;
  dur: number;
  peak: number;
  pan?: number;
  wet?: number;
  type?: "sine" | "triangle";
  decayFloor?: number;
}

const VELVET_CUE_RECIPES: Record<
  Exclude<SoundCue, "island_open" | "island_close" | "nova_boop">,
  { totalSec: number; lpHz: number; tones: VelvetToneSpec[] }
> = {
  ready: {
    totalSec: 0.34,
    lpHz: 2300,
    tones: [
      { f0: 622.25, start: 0, attack: 0.007, dur: 0.145, peak: 0.044, pan: -0.14, wet: 0.18 },
      { f0: 830.61, start: 0.068, attack: 0.008, dur: 0.22, peak: 0.046, pan: 0.14, wet: 0.26 },
      { f0: 1244.51, start: 0.072, attack: 0.006, dur: 0.13, peak: 0.011, pan: 0.18, wet: 0.2 },
    ],
  },
  calendar_reminder: {
    totalSec: 0.42,
    lpHz: 2400,
    tones: [
      { f0: 523.25, start: 0, attack: 0.008, dur: 0.15, peak: 0.036, pan: -0.18, wet: 0.2 },
      { f0: 622.25, start: 0.075, attack: 0.008, dur: 0.17, peak: 0.038, pan: 0.0, wet: 0.24 },
      { f0: 783.99, start: 0.15, attack: 0.009, dur: 0.23, peak: 0.04, pan: 0.18, wet: 0.28 },
    ],
  },
  approval_needed: {
    totalSec: 0.46,
    lpHz: 2200,
    tones: [
      { f0: 523.25, start: 0, attack: 0.007, dur: 0.14, peak: 0.046, pan: -0.16, wet: 0.2, type: "triangle" },
      { f0: 698.46, start: 0.085, attack: 0.007, dur: 0.15, peak: 0.048, pan: 0.0, wet: 0.22, type: "triangle" },
      { f0: 932.33, start: 0.17, attack: 0.008, dur: 0.25, peak: 0.05, pan: 0.16, wet: 0.28 },
    ],
  },
  approved: {
    totalSec: 0.28,
    lpHz: 2250,
    tones: [
      { f0: 622.25, start: 0, attack: 0.006, dur: 0.11, peak: 0.042, pan: -0.12, wet: 0.16 },
      { f0: 932.33, start: 0.056, attack: 0.007, dur: 0.18, peak: 0.044, pan: 0.14, wet: 0.22 },
    ],
  },
  denied: {
    totalSec: 0.29,
    lpHz: 1450,
    tones: [
      { f0: 311.13, f1: 293.66, start: 0, attack: 0.007, dur: 0.12, peak: 0.044, pan: -0.1, wet: 0.12, type: "triangle" },
      { f0: 233.08, f1: 207.65, start: 0.075, attack: 0.008, dur: 0.17, peak: 0.042, pan: 0.1, wet: 0.15 },
      { f0: 92.5, start: 0.075, attack: 0.008, dur: 0.14, peak: 0.028, pan: 0, wet: 0 },
    ],
  },
  step: {
    totalSec: 0.11,
    lpHz: 2000,
    tones: [
      { f0: 783.99, start: 0, attack: 0.005, dur: 0.075, peak: 0.024, pan: 0.06, wet: 0.1 },
    ],
  },
};

let audioCtx: AudioContext | null = null;
let cachedSampleRate = 0;
const bufferCache = new Map<SoundCue, AudioBuffer>();
const lastCueFiredAt = new Map<SoundCue, number>();
let keepAliveSource: AudioBufferSourceNode | null = null;
let unlockListenersAttached = false;
let shouldHoldKeepAlive = false;

function sampleVelvetWave(phase01: number, type: "sine" | "triangle"): number {
  if (type === "sine") {
    return Math.sin(phase01 * Math.PI * 2);
  }
  return 1 - 4 * Math.abs(Math.round(phase01 - 0.25) - (phase01 - 0.25));
}

function renderStereoVelvetBuffer(
  ac: AudioContext,
  opts: {
    totalSec: number;
    lpHz: number;
    delayLSec?: number;
    delayRSec?: number;
    tailSec?: number;
    tones: readonly VelvetToneSpec[];
  }
): AudioBuffer {
  const sr = ac.sampleRate;
  const len = Math.max(1, Math.ceil(opts.totalSec * sr));
  const buf = ac.createBuffer(2, len, sr);
  const outL = buf.getChannelData(0);
  const outR = buf.getChannelData(1);
  const wetSend = new Float32Array(len);

  for (const tone of opts.tones) {
    const f0 = tone.f0;
    const f1 = tone.f1 ?? f0;
    const sIdx = Math.max(0, Math.floor(tone.start * sr));
    const eIdx = Math.min(len, Math.ceil((tone.start + tone.dur) * sr));
    const decaySpan = Math.max(0.01, tone.dur - tone.attack);
    const panAngle = (((tone.pan ?? 0) + 1) * Math.PI) / 4;
    const gainL = Math.cos(panAngle);
    const gainR = Math.sin(panAngle);
    const waveType = tone.type ?? "sine";
    const decayFloor = tone.decayFloor ?? 0.0014;
    const wet = tone.wet ?? 0;
    let phase = 0;

    for (let i = sIdx; i < eIdx; i++) {
      const t = (i - sIdx) / sr;
      const prog = t / tone.dur;
      const freq = f1 === f0 ? f0 : f0 * Math.pow(f1 / f0, prog);
      let env: number;
      if (t < tone.attack) {
        env = tone.peak * 0.5 * (1 - Math.cos(Math.PI * (t / tone.attack)));
      } else {
        env = tone.peak * Math.pow(decayFloor, (t - tone.attack) / decaySpan);
      }
      const rem = tone.dur - t;
      if (rem < 0.008) {
        env *= Math.max(0, rem / 0.008);
      }
      const sample = sampleVelvetWave(phase, waveType) * env;
      outL[i] += sample * gainL;
      outR[i] += sample * gainR;
      if (wet > 0) wetSend[i] += sample * wet;
      phase += freq / sr;
      if (phase >= 1) phase -= 1;
    }
  }

  const rc = 1 / (2 * Math.PI * opts.lpHz);
  const dt = 1 / sr;
  const alpha = dt / (rc + dt);
  let lp = 0;
  for (let i = 0; i < len; i++) {
    lp += alpha * (wetSend[i] - lp);
    wetSend[i] = lp;
  }

  const delayL = Math.floor((opts.delayLSec ?? 0.022) * sr);
  const delayR = Math.floor((opts.delayRSec ?? 0.034) * sr);
  const endFadeSamples = Math.max(1, Math.floor((opts.tailSec ?? 0.04) * sr));
  for (let i = 0; i < len; i++) {
    const tailFade = i > len - endFadeSamples ? (len - i) / endFadeSamples : 1;
    if (i >= delayL) outL[i] += wetSend[i - delayL] * tailFade;
    if (i >= delayR) outR[i] += wetSend[i - delayR] * tailFade;
    outL[i] *= tailFade;
    outR[i] *= tailFade;
  }

  return buf;
}

// Pre-bakes the softened Capsule Dock stem from Pure 1D ("Event Horizon Velvet Dark")
// into a zero-latency 2-channel stereo AudioBuffer:
// - Expand (`island_open`): 46.25 -> 103.83 Hz velvet magnetic cushion + Eb4 -> Bb4 (311.13 -> 466.16 Hz) glide
// - Collapse (`island_close`): 103.83 -> 46.25 Hz airlock settle + Bb4 -> Eb4 (466.16 -> 311.13 Hz) reverse glide
function buildDockHoverBuffer(ac: AudioContext, direction: "open" | "close"): AudioBuffer {
  return renderStereoVelvetBuffer(ac, {
    totalSec: direction === "open" ? 0.27 : 0.25,
    lpHz: 1650,
    delayLSec: 0.028,
    delayRSec: 0.041,
    tailSec: 0.045,
    tones:
      direction === "open"
        ? [
            { f0: 46.25, f1: 103.83, start: 0, attack: 0.012, dur: 0.135, peak: 0.036, pan: 0, wet: 0, decayFloor: 0.0018 },
            { f0: 311.13, f1: 466.16, start: 0.008, attack: 0.016, dur: 0.215, peak: 0.021, pan: 0.08, wet: 0.11, decayFloor: 0.0018 },
          ]
        : [
            { f0: 103.83, f1: 46.25, start: 0, attack: 0.01, dur: 0.125, peak: 0.034, pan: 0, wet: 0, decayFloor: 0.0018 },
            { f0: 466.16, f1: 311.13, start: 0.006, attack: 0.015, dur: 0.195, peak: 0.019, pan: -0.08, wet: 0.09, decayFloor: 0.0018 },
          ],
  });
}

// Pre-bakes a soft, playful cosmic chirp in NOVA's Ab-Lydian signature palette (Bb4 -> C5 bounce + F5 frosted bell)
function buildNovaBoopBuffer(ac: AudioContext): AudioBuffer {
  return renderStereoVelvetBuffer(ac, {
    totalSec: 0.28,
    lpHz: 2200,
    delayLSec: 0.022,
    delayRSec: 0.034,
    tailSec: 0.04,
    tones: [
      { f0: 466.16, f1: 523.25, start: 0, attack: 0.006, dur: 0.095, peak: 0.036, pan: -0.1, wet: 0.14 },
      { f0: 698.46, f1: 710.0, start: 0.048, attack: 0.008, dur: 0.195, peak: 0.04, pan: 0.12, wet: 0.24 },
      { f0: 1396.91, start: 0.052, attack: 0.006, dur: 0.11, peak: 0.009, pan: 0.16, wet: 0.2 },
    ],
  });
}

function buildCueBuffer(ac: AudioContext, cue: SoundCue): AudioBuffer {
  if (cue === "island_open") return buildDockHoverBuffer(ac, "open");
  if (cue === "island_close") return buildDockHoverBuffer(ac, "close");
  if (cue === "nova_boop") return buildNovaBoopBuffer(ac);

  const recipe = VELVET_CUE_RECIPES[cue];
  return renderStereoVelvetBuffer(ac, {
    totalSec: recipe.totalSec,
    lpHz: recipe.lpHz,
    tones: recipe.tones,
  });
}

function ensureBuffers(ac: AudioContext) {
  if (cachedSampleRate === ac.sampleRate && bufferCache.size === ALL_SOUND_CUES.length) return;
  bufferCache.clear();
  cachedSampleRate = ac.sampleRate;
  ALL_SOUND_CUES.forEach((cue) => {
    bufferCache.set(cue, buildCueBuffer(ac, cue));
  });
}

// Keeps Chromium's SilentSinkSuspender & Windows WASAPI / Bluetooth / USB DAC stream awake
// using a -87 dBFS (4.5e-5 amplitude = ~1.5 LSB in 16-bit PCM so WASAPI never quantizes it to 0x0000!)
// 19 Hz sub-audible AC loop — 100% physically inaudible and zero DC offset.
export function syncAudioKeepAlive(ac: AudioContext, shouldKeepAlive: boolean) {
  shouldHoldKeepAlive = shouldKeepAlive;
  if (!shouldKeepAlive) {
    if (keepAliveSource) {
      try {
        keepAliveSource.stop();
        keepAliveSource.disconnect();
      } catch {
        // ignore
      }
      keepAliveSource = null;
    }
    return;
  }

  if (keepAliveSource || ac.state !== "running") return;

  const sr = ac.sampleRate;
  const frames = sr;
  const kaBuf = ac.createBuffer(1, frames, sr);
  const ch = kaBuf.getChannelData(0);
  const twoPi19 = (Math.PI * 2 * 19) / sr;
  for (let i = 0; i < frames; i++) {
    ch[i] = 4.5e-5 * Math.sin(i * twoPi19);
  }

  const src = ac.createBufferSource();
  src.buffer = kaBuf;
  src.loop = true;
  src.connect(ac.destination);
  src.start();
  keepAliveSource = src;
}

const syncKeepAlive = syncAudioKeepAlive;

function attachUnlockListeners() {
  if (unlockListenersAttached || typeof window === "undefined") return;
  unlockListenersAttached = true;
  const unlock = () => {
    if (audioCtx && audioCtx.state !== "running" && audioCtx.state !== "closed") {
      audioCtx
        .resume()
        .then(() => {
          if (audioCtx && shouldHoldKeepAlive) syncKeepAlive(audioCtx, true);
        })
        .catch(() => {});
    }
  };
  window.addEventListener("pointerdown", unlock, { passive: true });
  window.addEventListener("pointermove", unlock, { passive: true });
  window.addEventListener("keydown", unlock, { passive: true });
}

export function getOrCreateAudioContext(): AudioContext | null {
  if (typeof window === "undefined") return null;
  if (!audioCtx || audioCtx.state === "closed") {
    const Ctor =
      window.AudioContext ||
      (window as unknown as { webkitAudioContext: typeof AudioContext }).webkitAudioContext;
    if (!Ctor) return null;
    keepAliveSource = null;
    audioCtx = new Ctor({ latencyHint: "interactive" });
    audioCtx.onstatechange = () => {
      if (!audioCtx) return;
      if (audioCtx.state === "running" && shouldHoldKeepAlive) {
        syncKeepAlive(audioCtx, true);
      } else if (
        shouldHoldKeepAlive &&
        (audioCtx.state === "suspended" || (audioCtx.state as string) === "interrupted")
      ) {
        audioCtx.resume().catch(() => {});
      }
    };
    attachUnlockListeners();
  }
  ensureBuffers(audioCtx);
  return audioCtx;
}

const getOrCreateContext = getOrCreateAudioContext;

export function warmNovaAudio(enabled: boolean) {
  if (!enabled) {
    shouldHoldKeepAlive = false;
    if (audioCtx) syncKeepAlive(audioCtx, false);
    return;
  }
  shouldHoldKeepAlive = true;
  const ac = getOrCreateContext();
  if (!ac) return;
  if (ac.state !== "running") {
    ac.resume()
      .then(() => syncKeepAlive(ac, true))
      .catch(() => {});
  } else {
    syncKeepAlive(ac, true);
  }
}

function fireBuffer(ac: AudioContext, cue: SoundCue) {
  const nowMs = performance.now();
  const prevMs = lastCueFiredAt.get(cue) ?? -1000;
  if (nowMs - prevMs < 42) return;
  lastCueFiredAt.set(cue, nowMs);

  const buf = bufferCache.get(cue) ?? buildCueBuffer(ac, cue);
  const src = ac.createBufferSource();
  src.buffer = buf;
  const outputGain = ac.createGain();
  outputGain.gain.value = 1.25; // A gentle ~2 dB lift across short UI cues.
  src.connect(outputGain);
  outputGain.connect(ac.destination);
  src.start();
}

export function playNovaCue(cue: SoundCue, enabled: boolean) {
  if (!enabled) return;
  const ac = getOrCreateContext();
  if (!ac) return;

  if (ac.state === "running") {
    syncKeepAlive(ac, true);
    fireBuffer(ac, cue);
    return;
  }

  const requestedAt = performance.now();
  const maxDelayMs = cue === "island_open" || cue === "island_close" ? 260 : 400;
  ac.resume()
    .then(() => {
      syncKeepAlive(ac, true);
      if (performance.now() - requestedAt <= maxDelayMs) {
        fireBuffer(ac, cue);
      }
    })
    .catch(() => {});
}

export { playSupernovaBootAudio, stopSupernovaBootAudio } from "./supernovaBootAudio";
