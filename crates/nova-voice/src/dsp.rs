//! Pure PCM audio DSP primitives and stateful processors for NOVA Live voice.

use std::collections::VecDeque;
use std::time::{Duration, Instant};

pub const LIVE_BAND_COUNT: usize = 18;

/// Computes normalized RMS amplitude (`0.0..=1.0`) for s16le mono PCM.
pub fn compute_pcm16_rms(pcm: &[u8]) -> f64 {
    let mut sum_sq = 0.0f64;
    let mut count = 0usize;
    for chunk in pcm.as_chunks::<2>().0 {
        let s = i16::from_le_bytes(*chunk) as f64 / 32768.0;
        sum_sq += s * s;
        count += 1;
    }
    if count == 0 {
        0.0
    } else {
        (sum_sq / count as f64).sqrt()
    }
}

/// Splits PCM chunks captured during the Live WebSocket handshake into speech chunks to flush
/// immediately on connect (including `preroll_chunks` before onset) or a primed silence pre-roll.
pub fn extract_startup_speech_chunks(
    chunks: &VecDeque<Vec<u8>>,
    speech_rms: f64,
    preroll_chunks: usize,
) -> (Vec<Vec<u8>>, VecDeque<Vec<u8>>) {
    if let Some(first_speech) = chunks
        .iter()
        .position(|c| compute_pcm16_rms(c) >= speech_rms)
    {
        let start = first_speech.saturating_sub(preroll_chunks);
        let to_send = chunks.iter().skip(start).cloned().collect();
        (to_send, VecDeque::new())
    } else {
        let keep_from = chunks.len().saturating_sub(preroll_chunks);
        let preroll = chunks.iter().skip(keep_from).cloned().collect();
        (Vec::new(), preroll)
    }
}

/// Computes 18 real frequency-band magnitudes (`0..=1000`) from s16le mono PCM using a
/// Hann-windowed Goertzel filter bank across human speech frequencies (110 Hz - 5.5 kHz).
/// Returns all zeros on silence or quiet room hiss so bars stay completely still when idle.
pub fn compute_pcm16_bands(pcm: &[u8], sample_rate_hz: f64) -> [u16; LIVE_BAND_COUNT] {
    let mut out = [0u16; LIVE_BAND_COUNT];
    let total_samples = pcm.len() / 2;
    if total_samples < 64 || sample_rate_hz <= 0.0 {
        return out;
    }

    // Use up to the latest 512 samples for snappy frequency resolution & tiny CPU cost.
    let win_len = total_samples.min(512);
    let start_byte = (total_samples - win_len) * 2;
    let slice = &pcm[start_byte..start_byte + win_len * 2];

    let mut samples = Vec::with_capacity(win_len);
    let mut sum_sq = 0.0f64;
    for chunk in slice.as_chunks::<2>().0 {
        let s = i16::from_le_bytes(*chunk) as f64 / 32768.0;
        sum_sq += s * s;
        samples.push(s);
    }

    let rms = (sum_sq / win_len as f64).sqrt();
    // Echo-cancelled 16 kHz mic input is much quieter than 24 kHz NOVA TTS; give mic calibrated gain.
    let is_mic = sample_rate_hz <= 17000.0;
    let noise_floor_rms = if is_mic { 0.010 } else { 0.022 };
    let input_gain = if is_mic { 4.2 } else { 1.0 };
    let curve_scale = if is_mic { 1.65 } else { 1.30 };
    if rms <= noise_floor_rms {
        return out;
    }

    // Apply Hann window to eliminate spectral leakage between speech harmonics.
    let denom = (win_len - 1).max(1) as f64;
    for (i, s) in samples.iter_mut().enumerate() {
        let w = 0.5 * (1.0 - (2.0 * std::f64::consts::PI * i as f64 / denom).cos());
        *s *= w;
    }

    // Log-spaced speech center frequencies (symmetric center-out: lowest warm tones in center).
    const HALF: usize = LIVE_BAND_COUNT / 2;
    let f_min = 120.0f64;
    let f_max = 4200.0f64.min(sample_rate_hz * 0.45);
    let ratio = f_max / f_min;
    let mut half_vals = [0u16; HALF];

    for (b, slot) in half_vals.iter_mut().enumerate() {
        let frac = b as f64 / (HALF - 1).max(1) as f64;
        let freq = f_min * ratio.powf(frac);
        let omega = 2.0 * std::f64::consts::PI * freq / sample_rate_hz;
        let coeff = 2.0 * omega.cos();
        let mut s_prev = 0.0f64;
        let mut s_prev2 = 0.0f64;
        for &x in &samples {
            let s = x + coeff * s_prev - s_prev2;
            s_prev2 = s_prev;
            s_prev = s;
        }
        let power = (s_prev2 * s_prev2 + s_prev * s_prev - coeff * s_prev * s_prev2).max(0.0);
        let mag = power.sqrt() / (win_len as f64 * 0.20);
        // Gentle tilt + soft-knee compression so both user mic and NOVA wave smoothly without clipping.
        let tilt = 1.0 + frac * 0.45;
        let x = (mag * input_gain * tilt).powf(0.68) * curve_scale;
        let soft = x / (1.0 + 0.50 * x);
        let gated = if soft < 0.04 {
            0.0
        } else {
            ((soft - 0.04) / 0.96).clamp(0.0, 1.0)
        };
        *slot = (gated * 1000.0).round() as u16;
    }

    // Place bass/vowel energy at the center and treble/consonants toward both outer edges.
    for i in 0..HALF {
        out[HALF - 1 - i] = half_vals[i];
        out[HALF + i] = half_vals[i];
    }
    out
}

/// Wraps raw s16le mono PCM bytes in a standard 44-byte RIFF/WAVE header.
pub fn wrap_pcm16_as_wav(pcm: &[u8], sample_rate_hz: u32) -> Vec<u8> {
    let data_len = pcm.len() as u32;
    let byte_rate = sample_rate_hz * 2; // mono, 16-bit
    let riff_len = 36u32.saturating_add(data_len);
    let mut wav = Vec::with_capacity(44 + pcm.len());
    wav.extend_from_slice(b"RIFF");
    wav.extend_from_slice(&riff_len.to_le_bytes());
    wav.extend_from_slice(b"WAVE");
    wav.extend_from_slice(b"fmt ");
    wav.extend_from_slice(&16u32.to_le_bytes()); // PCM fmt chunk size
    wav.extend_from_slice(&1u16.to_le_bytes()); // PCM format
    wav.extend_from_slice(&1u16.to_le_bytes()); // mono
    wav.extend_from_slice(&sample_rate_hz.to_le_bytes());
    wav.extend_from_slice(&byte_rate.to_le_bytes());
    wav.extend_from_slice(&2u16.to_le_bytes()); // block align
    wav.extend_from_slice(&16u16.to_le_bytes()); // bits per sample
    wav.extend_from_slice(b"data");
    wav.extend_from_slice(&data_len.to_le_bytes());
    wav.extend_from_slice(pcm);
    wav
}

/// Computes normalized RMS loudness (`0.0..=1.0`) from little-endian s16 mono PCM bytes,
/// applying a small noise-floor gate so quiet room hiss doesn't jitter the notch visualizer.
#[allow(dead_code)] // Utility for scalar notch visualizer level calculation
pub fn compute_pcm16_level(pcm: &[u8]) -> f32 {
    let samples = pcm.len() / 2;
    if samples == 0 {
        return 0.0;
    }
    let mut sum_sq = 0.0f64;
    for chunk in pcm.as_chunks::<2>().0 {
        let s = i16::from_le_bytes(*chunk) as f64 / 32768.0;
        sum_sq += s * s;
    }
    let rms = (sum_sq / samples as f64).sqrt();
    // Gate out quiet background floor (~ -36 dBFS) before perceptual boost.
    const NOISE_FLOOR_RMS: f64 = 0.015;
    if rms <= NOISE_FLOOR_RMS {
        return 0.0;
    }
    let gated = ((rms - NOISE_FLOOR_RMS) / (1.0 - NOISE_FLOOR_RMS)).clamp(0.0, 1.0);
    let boosted = (gated.sqrt() * 2.1).clamp(0.0, 1.0);
    (boosted * 1000.0).round() as f32 / 1000.0
}

/// Stateful attack/release smoother for 18-band live visualizer frames.
#[derive(Debug, Clone)]
pub struct BandSmoother {
    state: [f32; LIVE_BAND_COUNT],
}

impl Default for BandSmoother {
    fn default() -> Self {
        Self::new()
    }
}

impl BandSmoother {
    pub fn new() -> Self {
        Self {
            state: [0.0f32; LIVE_BAND_COUNT],
        }
    }

    pub fn smooth(&mut self, target: &[u16; LIVE_BAND_COUNT]) -> [u16; LIVE_BAND_COUNT] {
        let mut out = [0u16; LIVE_BAND_COUNT];
        for i in 0..LIVE_BAND_COUNT {
            let t = target[i] as f32;
            let prev = self.state[i];
            let next = if t >= prev {
                prev * 0.35 + t * 0.65
            } else {
                prev * 0.58 + t * 0.42
            };
            let clamped = if next < 8.0 { 0.0 } else { next.min(1000.0) };
            self.state[i] = clamped;
            out[i] = clamped.round() as u16;
        }
        out
    }

    pub fn decay_to_zero(&mut self) -> [u16; LIVE_BAND_COUNT] {
        let zeros = [0u16; LIVE_BAND_COUNT];
        self.smooth(&zeros)
    }
}

/// Action returned by `SilenceGate::process_chunk`.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum SilenceGateAction {
    Send {
        preroll: Vec<Vec<u8>>,
        chunk: Vec<u8>,
    },
    CloseStream,
    BufferSilence,
}

/// Silence gate with pre-roll buffering and hangover tail to avoid dead-air API usage.
#[derive(Debug, Clone)]
pub struct SilenceGate {
    enabled: bool,
    speech_rms: f64,
    hangover: Duration,
    preroll_capacity: usize,
    stream_open: bool,
    last_voice_at: Instant,
    preroll: VecDeque<Vec<u8>>,
    gated_silence_chunks: u64,
}

impl SilenceGate {
    pub fn new(
        enabled: bool,
        speech_rms: f64,
        hangover: Duration,
        preroll_capacity: usize,
        now: Instant,
    ) -> Self {
        Self {
            enabled,
            speech_rms,
            hangover,
            preroll_capacity,
            stream_open: !enabled,
            last_voice_at: now.checked_sub(Duration::from_secs(10)).unwrap_or(now),
            preroll: VecDeque::new(),
            gated_silence_chunks: 0,
        }
    }

    pub fn seed_from_startup(
        &mut self,
        chunks: &mut VecDeque<Vec<u8>>,
        now: Instant,
    ) -> Vec<Vec<u8>> {
        if chunks.is_empty() {
            return Vec::new();
        }
        if !self.enabled {
            return chunks.drain(..).collect();
        }
        let (speech, preroll) =
            extract_startup_speech_chunks(chunks, self.speech_rms, self.preroll_capacity);
        let skipped = chunks.len().saturating_sub(speech.len());
        self.gated_silence_chunks += skipped as u64;
        if speech.is_empty() {
            self.preroll = preroll;
        } else {
            self.stream_open = true;
            self.last_voice_at = now;
        }
        chunks.clear();
        speech
    }

    pub fn mark_speech(&mut self, now: Instant) {
        self.stream_open = true;
        self.last_voice_at = now;
    }

    pub fn process_chunk(&mut self, chunk: Vec<u8>, now: Instant) -> SilenceGateAction {
        if !self.enabled {
            return SilenceGateAction::Send {
                preroll: Vec::new(),
                chunk,
            };
        }
        let chunk_rms = compute_pcm16_rms(&chunk);
        if chunk_rms >= self.speech_rms {
            self.last_voice_at = now;
            if !self.stream_open {
                self.stream_open = true;
                let preroll: Vec<Vec<u8>> = self.preroll.drain(..).collect();
                return SilenceGateAction::Send { preroll, chunk };
            }
            SilenceGateAction::Send {
                preroll: Vec::new(),
                chunk,
            }
        } else if self.stream_open && now.duration_since(self.last_voice_at) >= self.hangover {
            self.stream_open = false;
            self.preroll.clear();
            self.gated_silence_chunks += 1;
            SilenceGateAction::CloseStream
        } else if !self.stream_open {
            if self.preroll.len() >= self.preroll_capacity {
                self.preroll.pop_front();
            }
            self.preroll.push_back(chunk);
            self.gated_silence_chunks += 1;
            SilenceGateAction::BufferSilence
        } else {
            SilenceGateAction::Send {
                preroll: Vec::new(),
                chunk,
            }
        }
    }

    pub fn gated_silence_chunks(&self) -> u64 {
        self.gated_silence_chunks
    }
}

/// Stateful full-duplex barge-in detector that honors configured `voice.json` thresholds directly.
#[derive(Debug, Clone)]
pub struct BargeInDetector {
    rms_threshold: f64,
    frames_needed: u8,
    post_start_guard: Duration,
    cooldown: Duration,
    preroll_max_frames: usize,
    loud_frames: u8,
    cooldown_until: Instant,
    preroll: VecDeque<Vec<u8>>,
}

impl BargeInDetector {
    pub fn new(
        rms_threshold: f64,
        frames_needed: u8,
        post_start_guard: Duration,
        cooldown: Duration,
        preroll_max_frames: usize,
        now: Instant,
    ) -> Self {
        Self {
            rms_threshold,
            frames_needed: frames_needed.max(1),
            post_start_guard,
            cooldown,
            preroll_max_frames,
            loud_frames: 0,
            cooldown_until: now,
            preroll: VecDeque::new(),
        }
    }

    /// Feeds one PCM mic frame while NOVA is speaking. Returns `Some(burst)` (pre-roll + current
    /// frame) when barge-in triggers, otherwise buffers the frame and returns `None`.
    pub fn feed_frame(
        &mut self,
        pcm: &[u8],
        now: Instant,
        turn_started_at: Instant,
    ) -> Option<Vec<u8>> {
        let can_barge =
            now >= (turn_started_at + self.post_start_guard) && now >= self.cooldown_until;
        if can_barge {
            let rms = compute_pcm16_rms(pcm);
            if rms >= self.rms_threshold {
                self.loud_frames = self.loud_frames.saturating_add(1);
            } else {
                self.loud_frames = self.loud_frames.saturating_sub(1);
            }
        } else {
            self.loud_frames = 0;
        }

        if self.loud_frames < self.frames_needed {
            if self.preroll.len() >= self.preroll_max_frames {
                self.preroll.pop_front();
            }
            self.preroll.push_back(pcm.to_vec());
            return None;
        }

        self.loud_frames = 0;
        self.cooldown_until = now + self.cooldown;
        let mut burst = Vec::with_capacity(self.preroll.len() * pcm.len() + pcm.len());
        while let Some(prev) = self.preroll.pop_front() {
            burst.extend_from_slice(&prev);
        }
        burst.extend_from_slice(pcm);
        Some(burst)
    }

    pub fn clear(&mut self) {
        self.preroll.clear();
        self.loud_frames = 0;
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn pcm_with_amp(amp: i16, samples: usize) -> Vec<u8> {
        let mut out = Vec::with_capacity(samples * 2);
        for _ in 0..samples {
            out.extend_from_slice(&amp.to_le_bytes());
        }
        out
    }

    #[test]
    fn band_smoother_attacks_faster_than_release_and_floors_near_zero() {
        let mut sm = BandSmoother::new();
        let mut peak = [0u16; LIVE_BAND_COUNT];
        peak[0] = 1000;
        let attacked = sm.smooth(&peak);
        assert_eq!(attacked[0], 650);
        let released = sm.decay_to_zero();
        assert_eq!(released[0], 377);

        let tiny = [10u16; LIVE_BAND_COUNT];
        let floored = sm.smooth(&tiny);
        assert_eq!(floored[1], 0); // 0.65 * 10 = 6.5 < 8.0 -> floored to 0
    }

    #[test]
    fn silence_gate_buffers_preroll_flushes_on_speech_and_closes_after_hangover() {
        let t0 = Instant::now();
        let mut gate = SilenceGate::new(true, 0.02, Duration::from_millis(200), 2, t0);
        let quiet = pcm_with_amp(10, 160);
        let loud = pcm_with_amp(3000, 160);

        assert_eq!(
            gate.process_chunk(quiet.clone(), t0),
            SilenceGateAction::BufferSilence
        );
        assert_eq!(
            gate.process_chunk(quiet.clone(), t0 + Duration::from_millis(20)),
            SilenceGateAction::BufferSilence
        );
        assert_eq!(gate.gated_silence_chunks(), 2);

        match gate.process_chunk(loud.clone(), t0 + Duration::from_millis(40)) {
            SilenceGateAction::Send { preroll, chunk } => {
                assert_eq!(preroll.len(), 2);
                assert_eq!(chunk, loud);
            }
            other => panic!("expected Send with preroll, got {other:?}"),
        }

        assert_eq!(
            gate.process_chunk(quiet.clone(), t0 + Duration::from_millis(150)),
            SilenceGateAction::Send {
                preroll: Vec::new(),
                chunk: quiet.clone()
            }
        );
        assert_eq!(
            gate.process_chunk(quiet, t0 + Duration::from_millis(260)),
            SilenceGateAction::CloseStream
        );
    }

    #[test]
    fn barge_in_detector_honors_exact_threshold_guard_and_cooldown() {
        let t0 = Instant::now();
        // Threshold 0.045 (~amp 1475), 3 frames needed
        let mut det = BargeInDetector::new(
            0.045,
            3,
            Duration::from_millis(200),
            Duration::from_millis(400),
            4,
            t0,
        );
        let loud_below = pcm_with_amp(1100, 160); // ~0.033 (below 0.045)
        let loud_above = pcm_with_amp(2000, 160); // ~0.061 (above 0.045)

        // Ignored during post-start guard
        assert!(det
            .feed_frame(&loud_above, t0 + Duration::from_millis(50), t0)
            .is_none());
        assert!(det
            .feed_frame(&loud_above, t0 + Duration::from_millis(100), t0)
            .is_none());

        // Below configured threshold never triggers
        for i in 0..5 {
            assert!(det
                .feed_frame(&loud_below, t0 + Duration::from_millis(250 + i * 20), t0)
                .is_none());
        }

        // Exactly 3 frames above threshold trigger and include pre-roll
        assert!(det
            .feed_frame(&loud_above, t0 + Duration::from_millis(400), t0)
            .is_none());
        assert!(det
            .feed_frame(&loud_above, t0 + Duration::from_millis(420), t0)
            .is_none());
        let burst = det
            .feed_frame(&loud_above, t0 + Duration::from_millis(440), t0)
            .expect("3rd frame should trigger barge-in");
        assert!(burst.len() >= loud_above.len() * 3);

        // Cooldown prevents immediate re-trigger
        for i in 0..4 {
            assert!(det
                .feed_frame(&loud_above, t0 + Duration::from_millis(460 + i * 20), t0)
                .is_none());
        }
    }

    #[test]
    fn rms_and_startup_speech_extraction_preserve_preroll() {
        let quiet = pcm_with_amp(0, 160);
        let loud = pcm_with_amp(3000, 160);
        assert_eq!(compute_pcm16_rms(&quiet), 0.0);
        assert!(compute_pcm16_rms(&loud) > 0.08);

        let mut q = VecDeque::new();
        q.push_back(quiet.clone());
        q.push_back(quiet.clone());
        q.push_back(loud.clone());
        let (speech, preroll) = extract_startup_speech_chunks(&q, 0.02, 1);
        assert_eq!(speech.len(), 2);
        assert!(preroll.is_empty());
    }
}
