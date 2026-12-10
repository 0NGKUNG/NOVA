import { getOrCreateAudioContext, syncAudioKeepAlive } from "./soundEngine";

let cachedCosmicNoise: AudioBuffer | null = null;
let activeBootCleanup: (() => void) | null = null;

function getCosmicNoiseBuffer(ac: AudioContext): AudioBuffer {
  if (cachedCosmicNoise && cachedCosmicNoise.sampleRate === ac.sampleRate) {
    return cachedCosmicNoise;
  }
  const sr = ac.sampleRate;
  const buf = ac.createBuffer(1, Math.ceil(sr * 2.5), sr);
  const ch = buf.getChannelData(0);
  let b0 = 0;
  let b1 = 0;
  let b2 = 0;
  for (let i = 0; i < ch.length; i++) {
    const w = Math.random() * 2 - 1;
    b0 = 0.997 * b0 + w * 0.029;
    b1 = 0.985 * b1 + w * 0.032;
    b2 = 0.95 * b2 + w * 0.048;
    ch[i] = (b0 + b1 + b2 + w * 0.014) * 0.85;
  }
  cachedCosmicNoise = buf;
  return buf;
}

/**
 * NOVA Signature Boot Soundtrack — Pure 1B ("Event Horizon: Interstellar Organ & Sub")
 * Synced frame-accurately to Supernova Ignition:
 * - 0.00s: Deep horizon pipe-fifth inhale (C2 + G2 rising into C3/G3)
 * - 0.86s: 36.71 Hz tectonic sub-drop + C-Lydian cathedral pipe-organ drawbars
 * - 1.76s: Celestial bell harmonic (E5 -> B5) on NOVA's (^^) greeting smile
 * - 2.90s: Deep gravitational airlock dock seal
 * Self-disposes its temporary stereo reverb graph after 4.6s so 0% idle DSP remains.
 */
export function playSupernovaBootAudio(enabled: boolean) {
  if (!enabled) return;
  const ac = getOrCreateAudioContext();
  if (!ac) return;

  const schedule = () => {
    syncAudioKeepAlive(ac, true);
    activeBootCleanup?.();

    const master = ac.createGain();
    master.gain.value = 0.9;
    master.connect(ac.destination);

    const dryBus = ac.createGain();
    dryBus.gain.value = 1.0;
    dryBus.connect(master);

    const spaceBus = ac.createGain();
    spaceBus.gain.value = 0.52;

    const preLp = ac.createBiquadFilter();
    preLp.type = "lowpass";
    preLp.frequency.value = 2600;

    const dL = ac.createDelay(1.2);
    const dR = ac.createDelay(1.2);
    const dC = ac.createDelay(1.2);
    dL.delayTime.value = 0.17;
    dR.delayTime.value = 0.26;
    dC.delayTime.value = 0.37;

    const fbL = ac.createGain();
    const fbR = ac.createGain();
    const fbC = ac.createGain();
    fbL.gain.value = 0.44;
    fbR.gain.value = 0.44;
    fbC.gain.value = 0.34;

    const merger = ac.createChannelMerger(2);
    spaceBus.connect(preLp);
    preLp.connect(dL);
    preLp.connect(dR);
    preLp.connect(dC);

    dL.connect(fbL);
    fbL.connect(dR);
    dR.connect(fbR);
    fbR.connect(dL);
    dC.connect(fbC);
    fbC.connect(preLp);

    dL.connect(merger, 0, 0);
    dR.connect(merger, 0, 1);
    dC.connect(merger, 0, 0);
    dC.connect(merger, 0, 1);
    merger.connect(master);

    const disposableNodes: AudioNode[] = [
      master,
      dryBus,
      spaceBus,
      preLp,
      dL,
      dR,
      dC,
      fbL,
      fbR,
      fbC,
      merger,
    ];
    const stoppableSources: AudioScheduledSourceNode[] = [];

    const synthVoice = (opts: {
      freq: number;
      endFreq?: number;
      start: number;
      attack?: number;
      dur: number;
      peak: number;
      type?: OscillatorType;
      detune?: number;
      pan?: number;
      fStart?: number;
      fEnd?: number;
      q?: number;
      wet?: number;
      fmRatio?: number;
      fmDepth?: number;
    }) => {
      const {
        freq,
        endFreq = freq,
        start,
        attack = 0.02,
        dur,
        peak,
        type = "sine",
        detune = 0,
        pan = 0,
        fStart = 0,
        fEnd = 0,
        q = 1.4,
        wet = 0.4,
        fmRatio = 0,
        fmDepth = 0,
      } = opts;
      const t0 = ac.currentTime + start;
      const osc = ac.createOscillator();
      osc.type = type;
      osc.detune.value = detune;
      osc.frequency.setValueAtTime(Math.max(18, freq), t0);
      if (endFreq !== freq) {
        osc.frequency.exponentialRampToValueAtTime(Math.max(18, endFreq), t0 + dur);
      }

      if (fmRatio > 0 && fmDepth > 0) {
        const mod = ac.createOscillator();
        const modGain = ac.createGain();
        mod.type = "sine";
        mod.frequency.setValueAtTime(freq * fmRatio, t0);
        modGain.gain.setValueAtTime(fmDepth, t0);
        modGain.gain.exponentialRampToValueAtTime(0.4, t0 + dur);
        mod.connect(modGain);
        modGain.connect(osc.frequency);
        mod.start(t0);
        mod.stop(t0 + dur + 0.04);
        stoppableSources.push(mod);
        disposableNodes.push(mod, modGain);
      }

      const g = ac.createGain();
      g.gain.setValueAtTime(0.0001, t0);
      g.gain.linearRampToValueAtTime(peak, t0 + attack);
      g.gain.exponentialRampToValueAtTime(0.0001, t0 + dur);

      let last: AudioNode = osc;
      if (fStart > 0) {
        const flt = ac.createBiquadFilter();
        flt.type = "lowpass";
        flt.Q.value = q;
        flt.frequency.setValueAtTime(fStart, t0);
        if (fEnd > 0 && fEnd !== fStart) {
          flt.frequency.exponentialRampToValueAtTime(fEnd, t0 + dur * 0.78);
        }
        last.connect(flt);
        last = flt;
        disposableNodes.push(flt);
      }

      if (pan !== 0 && typeof ac.createStereoPanner === "function") {
        const sp = ac.createStereoPanner();
        sp.pan.value = pan;
        last.connect(sp);
        last = sp;
        disposableNodes.push(sp);
      }

      last.connect(g);
      g.connect(dryBus);

      if (wet > 0) {
        const ws = ac.createGain();
        ws.gain.value = wet;
        g.connect(ws);
        ws.connect(spaceBus);
        disposableNodes.push(ws);
      }

      osc.start(t0);
      osc.stop(t0 + dur + 0.04);
      stoppableSources.push(osc);
      disposableNodes.push(osc, g);
    };

    const spaceWind = (
      start: number,
      attack: number,
      dur: number,
      peak: number,
      bpStart: number,
      bpEnd: number,
      q: number,
      wet: number
    ) => {
      const t0 = ac.currentTime + start;
      const src = ac.createBufferSource();
      src.buffer = getCosmicNoiseBuffer(ac);
      const bp = ac.createBiquadFilter();
      bp.type = "bandpass";
      bp.Q.value = q;
      bp.frequency.setValueAtTime(bpStart, t0);
      bp.frequency.exponentialRampToValueAtTime(bpEnd, t0 + dur);

      const g = ac.createGain();
      g.gain.setValueAtTime(0.0001, t0);
      g.gain.linearRampToValueAtTime(peak, t0 + attack);
      g.gain.exponentialRampToValueAtTime(0.0001, t0 + dur);

      src.connect(bp);
      bp.connect(g);
      g.connect(dryBus);
      if (wet > 0) {
        const ws = ac.createGain();
        ws.gain.value = wet;
        g.connect(ws);
        ws.connect(spaceBus);
        disposableNodes.push(ws);
      }
      src.start(t0);
      src.stop(t0 + dur + 0.04);
      stoppableSources.push(src);
      disposableNodes.push(src, bp, g);
    };

    // Act I (0.00–0.86s): Deep dark-matter velvet inhale
    spaceWind(0.03, 0.72, 0.83, 0.085, 110, 880, 2.2, 0.45);
    synthVoice({ freq: 51.91, endFreq: 103.83, start: 0.04, attack: 0.56, dur: 0.82, peak: 0.082, type: "sine", wet: 0.15 });
    synthVoice({ freq: 233.08, endFreq: 293.66, start: 0.24, attack: 0.48, dur: 0.62, peak: 0.026, type: "sine", wet: 0.75 });

    // Act II (0.86s): Buttery 38.89 Hz Sub Cushion + Warm Ab-Lydian Silk Pad
    spaceWind(0.86, 0.025, 1.0, 0.095, 1150, 175, 1.4, 0.55);
    synthVoice({ freq: 116.54, endFreq: 38.89, start: 0.86, attack: 0.01, dur: 1.25, peak: 0.135, type: "sine", wet: 0 });

    const velvetPad: Array<{ f: number; p: number; pan: number; det: number; type: OscillatorType }> = [
      { f: 103.83, p: 0.052, pan: -0.34, det: -7, type: "sawtooth" },
      { f: 155.56, p: 0.048, pan: 0.34, det: 7, type: "sawtooth" },
      { f: 233.08, p: 0.044, pan: -0.22, det: -5, type: "triangle" },
      { f: 293.66, p: 0.04, pan: 0.22, det: 5, type: "sine" },
      { f: 349.23, p: 0.03, pan: 0, det: 0, type: "sine" },
    ];
    velvetPad.forEach((v) =>
      synthVoice({
        freq: v.f,
        start: 0.86,
        attack: 0.085,
        dur: 1.62,
        peak: v.p,
        type: v.type,
        detune: v.det,
        pan: v.pan,
        fStart: 280,
        fEnd: 1350,
        q: 1.5,
        wet: 0.78,
      })
    );

    // 1.76s (^^ Smile): Intimate Warm Frosted-Glass Harmonic (Bb4 -> F5)
    synthVoice({ freq: 466.16, start: 1.76, attack: 0.008, dur: 0.34, peak: 0.042, type: "sine", pan: -0.2, fmRatio: 2, fmDepth: 16, wet: 0.82 });
    synthVoice({ freq: 698.46, start: 1.9, attack: 0.008, dur: 0.48, peak: 0.045, type: "sine", pan: 0.2, fmRatio: 2, fmDepth: 14, wet: 0.88 });

    // 3.06s (Capsule Dock): Cushioned Magnetic Settle locked to 3.08s dock
    synthVoice({ freq: 103.83, endFreq: 46.25, start: 3.06, attack: 0.005, dur: 0.12, peak: 0.06, type: "sine", wet: 0 });
    synthVoice({ freq: 311.13, endFreq: 466.16, start: 3.07, attack: 0.008, dur: 0.26, peak: 0.035, type: "sine", wet: 0.5 });

    let disposed = false;
    const dispose = () => {
      if (disposed) return;
      disposed = true;
      window.clearTimeout(fadeTimerId);
      window.clearTimeout(disposeTimerId);
      if (activeBootCleanup === cleanup) activeBootCleanup = null;
      stoppableSources.forEach((s) => {
        try {
          s.stop();
        } catch {
          // ignore
        }
      });
      disposableNodes.forEach((n) => {
        try {
          n.disconnect();
        } catch {
          // ignore
        }
      });
    };

    const cleanup = () => {
      if (disposed) return;
      window.clearTimeout(fadeTimerId);
      window.clearTimeout(disposeTimerId);
      try {
        const now = ac.currentTime;
        master.gain.cancelScheduledValues(now);
        master.gain.setValueAtTime(master.gain.value, now);
        master.gain.linearRampToValueAtTime(0.0001, now + 0.12);
      } catch {
        // ignore
      }
      window.setTimeout(dispose, 150);
    };

    const fadeTimerId = window.setTimeout(() => {
      try {
        const now = ac.currentTime;
        master.gain.cancelScheduledValues(now);
        master.gain.setValueAtTime(master.gain.value, now);
        master.gain.linearRampToValueAtTime(0.0001, now + 0.7);
      } catch {
        // ignore
      }
    }, 5600);
    const disposeTimerId = window.setTimeout(dispose, 6400);
    activeBootCleanup = cleanup;
  };

  if (ac.state === "running") {
    schedule();
  } else if (ac.state === "suspended") {
    ac.resume()
      .then(() => schedule())
      .catch(() => {});
  }
}

export function stopSupernovaBootAudio() {
  activeBootCleanup?.();
}
