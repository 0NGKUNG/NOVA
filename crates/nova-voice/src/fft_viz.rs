//! Native real-time 24-band stereo center-out PipeWire audio visualizer (30 FPS).
//! Replaces `shell/scripts/nova-viz.py`, `parec`, and Python/numpy with direct
//! in-process PipeWire monitor capture and `rustfft`.

use crate::pipewire::PwCaptureStream;
use rustfft::num_complex::Complex;
use rustfft::{Fft, FftPlanner};
use std::io::Read;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;
use std::thread::{self, JoinHandle};

pub const SAMPLE_RATE: u32 = 48_000;
pub const FFT_SIZE: usize = 2048;
pub const HOP_SAMPLES: usize = 1600; // 33.33 ms per frame (30.0 FPS)
pub const HOP_BYTES: usize = HOP_SAMPLES * 2 * 2; // stereo s16le
pub const HALF_BANDS: usize = 12;
pub const NUM_BANDS: usize = HALF_BANDS * 2;
const F_MIN: f32 = 45.0;
const F_MAX: f32 = 11_500.0;
const DYNAMIC_RANGE_DB: f32 = 24.0;
const WINDOW_PEAK: f32 = 0.59;
const TILT_EXP: f32 = 0.36;
const ALPHA_UP: f32 = 0.65;
const ALPHA_DOWN: f32 = 0.28;
const FLUX_MAX: f32 = 0.0175;
const RFFT_BINS: usize = FFT_SIZE / 2 + 1;

/// Pure-Rust zero-allocation-per-frame stereo 24-band FFT analyzer matching `nova-viz.py`.
pub struct StereoFftAnalyzer {
    fft: Arc<dyn Fft<f32>>,
    window: [f32; FFT_SIZE],
    bands: [(usize, usize); HALF_BANDS],
    tilts: [f32; HALF_BANDS],
    ring_l: [f32; FFT_SIZE],
    ring_r: [f32; FFT_SIZE],
    fft_buf_l: Vec<Complex<f32>>,
    fft_buf_r: Vec<Complex<f32>>,
    fft_scratch: Vec<Complex<f32>>,
    spec_l: [f32; RFFT_BINS],
    spec_r: [f32; RFFT_BINS],
    smooth: [f32; NUM_BANDS],
    bed_dbs: [f32; NUM_BANDS],
    ref_db: f32,
    silent_zero_frames: u32,
}

impl Default for StereoFftAnalyzer {
    fn default() -> Self {
        Self::new()
    }
}

impl StereoFftAnalyzer {
    pub fn new() -> Self {
        let mut planner = FftPlanner::<f32>::new();
        let fft = planner.plan_fft_forward(FFT_SIZE);
        let scratch_len = fft.get_inplace_scratch_len();

        let mut window = [0.0f32; FFT_SIZE];
        let denom = (FFT_SIZE - 1) as f32;
        for (i, w) in window.iter_mut().enumerate() {
            let t = i as f32 / denom;
            *w = if t <= WINDOW_PEAK {
                0.5 * (1.0 - (std::f32::consts::PI * t / WINDOW_PEAK).cos())
            } else {
                0.5 * (1.0 + (std::f32::consts::PI * (t - WINDOW_PEAK) / (1.0 - WINDOW_PEAK)).cos())
            };
        }

        let mut edges = [0.0f32; HALF_BANDS + 1];
        let ratio = F_MAX / F_MIN;
        for (i, e) in edges.iter_mut().enumerate() {
            *e = F_MIN * ratio.powf(i as f32 / HALF_BANDS as f32);
        }

        let bin_hz = SAMPLE_RATE as f32 / FFT_SIZE as f32;
        let mut bands = [(0usize, 1usize); HALF_BANDS];
        let mut tilts = [1.0f32; HALF_BANDS];
        for b in 0..HALF_BANDS {
            let mut lo = (edges[b] / bin_hz).ceil() as usize;
            let mut hi = (edges[b + 1] / bin_hz).ceil() as usize;
            if lo >= RFFT_BINS {
                lo = RFFT_BINS - 1;
            }
            if hi <= lo {
                hi = (lo + 1).min(RFFT_BINS);
            }
            let f_center = (edges[b] * edges[b + 1]).sqrt();
            bands[b] = (lo, hi);
            tilts[b] = (f_center / 180.0).powf(TILT_EXP);
        }

        Self {
            fft,
            window,
            bands,
            tilts,
            ring_l: [0.0; FFT_SIZE],
            ring_r: [0.0; FFT_SIZE],
            fft_buf_l: vec![Complex::new(0.0, 0.0); FFT_SIZE],
            fft_buf_r: vec![Complex::new(0.0, 0.0); FFT_SIZE],
            fft_scratch: vec![Complex::new(0.0, 0.0); scratch_len],
            spec_l: [0.0; RFFT_BINS],
            spec_r: [0.0; RFFT_BINS],
            smooth: [0.0; NUM_BANDS],
            bed_dbs: [-60.0; NUM_BANDS],
            ref_db: -18.0,
            silent_zero_frames: 0,
        }
    }

    fn current_bars(&self) -> [u16; NUM_BANDS] {
        let mut out = [0u16; NUM_BANDS];
        for (i, slot) in out.iter_mut().enumerate() {
            *slot = (self.smooth[i].clamp(0.0, 100.0) * 10.0).round() as u16;
        }
        out
    }

    /// Processes one 1600-sample stereo s16le hop (`HOP_BYTES = 6400` bytes).
    /// Returns `None` once silence has decayed completely to avoid redundant IPC traffic.
    pub fn process_interleaved_s16(&mut self, pcm_le: &[u8]) -> Option<[u16; NUM_BANDS]> {
        if pcm_le.len() < HOP_BYTES {
            return None;
        }

        self.ring_l.copy_within(HOP_SAMPLES..FFT_SIZE, 0);
        self.ring_r.copy_within(HOP_SAMPLES..FFT_SIZE, 0);

        let inv = 1.0f32 / 32768.0;
        let mut sq_sum = 0.0f32;
        let tail_start = FFT_SIZE - HOP_SAMPLES;
        for i in 0..HOP_SAMPLES {
            let off = i * 4;
            let l = i16::from_le_bytes([pcm_le[off], pcm_le[off + 1]]) as f32 * inv;
            let r = i16::from_le_bytes([pcm_le[off + 2], pcm_le[off + 3]]) as f32 * inv;
            self.ring_l[tail_start + i] = l;
            self.ring_r[tail_start + i] = r;
            sq_sum += l * l + r * r;
        }

        let rms = (0.5 * sq_sum / HOP_SAMPLES as f32).sqrt();
        if rms < 1e-4 {
            let mut all_zero = true;
            for i in 0..NUM_BANDS {
                self.smooth[i] *= 0.70;
                if self.smooth[i] < 0.5 {
                    self.smooth[i] = 0.0;
                } else {
                    all_zero = false;
                }
                self.bed_dbs[i] += 0.36 * (-60.0 - self.bed_dbs[i]);
            }
            if all_zero {
                self.silent_zero_frames = self.silent_zero_frames.saturating_add(1);
                if self.silent_zero_frames <= 2 {
                    return Some(self.current_bars());
                }
                return None;
            }
            self.silent_zero_frames = 0;
            return Some(self.current_bars());
        }

        self.silent_zero_frames = 0;
        for i in 0..FFT_SIZE {
            let w = self.window[i];
            self.fft_buf_l[i] = Complex::new(self.ring_l[i] * w, 0.0);
            self.fft_buf_r[i] = Complex::new(self.ring_r[i] * w, 0.0);
        }

        self.fft
            .process_with_scratch(&mut self.fft_buf_l, &mut self.fft_scratch);
        self.fft
            .process_with_scratch(&mut self.fft_buf_r, &mut self.fft_scratch);

        let scale = 2.0 / FFT_SIZE as f32;
        for i in 0..RFFT_BINS {
            self.spec_l[i] = self.fft_buf_l[i].norm() * scale;
            self.spec_r[i] = self.fft_buf_r[i].norm() * scale;
        }

        let mut dbs = [-80.0f32; NUM_BANDS];
        let mut frame_max = -80.0f32;
        for b in 0..HALF_BANDS {
            let (lo, hi) = self.bands[b];
            let tilt = self.tilts[b];
            let count = (hi - lo).max(1) as f32;

            let (mut max_l, mut sum_sq_l) = (0.0f32, 0.0f32);
            let (mut max_r, mut sum_sq_r) = (0.0f32, 0.0f32);
            for k in lo..hi {
                let vl = self.spec_l[k];
                let vr = self.spec_r[k];
                if vl > max_l {
                    max_l = vl;
                }
                if vr > max_r {
                    max_r = vr;
                }
                sum_sq_l += vl * vl;
                sum_sq_r += vr * vr;
            }
            let mag_l = (0.55 * max_l + 0.45 * (sum_sq_l / count).sqrt()) * tilt;
            let mag_r = (0.55 * max_r + 0.45 * (sum_sq_r / count).sqrt()) * tilt;
            let db_l = 20.0 * (mag_l + 1e-7).log10();
            let db_r = 20.0 * (mag_r + 1e-7).log10();

            dbs[HALF_BANDS - 1 - b] = db_l;
            dbs[HALF_BANDS + b] = db_r;
            if db_l > frame_max {
                frame_max = db_l;
            }
            if db_r > frame_max {
                frame_max = db_r;
            }
        }

        if frame_max > self.ref_db {
            self.ref_db += 0.088 * (frame_max - self.ref_db);
        } else {
            self.ref_db += 0.007 * (frame_max - self.ref_db);
        }
        self.ref_db = self.ref_db.clamp(-42.0, -4.0);
        let floor_db = self.ref_db - DYNAMIC_RANGE_DB;

        let mut raw_targets = [0.0f32; NUM_BANDS];
        for i in 0..NUM_BANDS {
            let flux_db = dbs[i] - self.bed_dbs[i];
            self.bed_dbs[i] += 0.50 * (dbs[i] - self.bed_dbs[i]);
            let mut norm = ((dbs[i] - floor_db) / DYNAMIC_RANGE_DB).clamp(0.0, 1.0);
            if flux_db > 2.5 && norm > 0.02 {
                let boost = (((flux_db - 2.5) / 14.0) * FLUX_MAX).min(FLUX_MAX);
                norm = (norm + boost).min(1.0);
            }
            raw_targets[i] = norm.powf(1.65) * 100.0;
        }

        for i in 0..NUM_BANDS {
            let left = if i > 0 {
                raw_targets[i - 1]
            } else {
                raw_targets[i]
            };
            let right = if i + 1 < NUM_BANDS {
                raw_targets[i + 1]
            } else {
                raw_targets[i]
            };
            let mut target = 0.16 * left + 0.68 * raw_targets[i] + 0.16 * right;
            if target < 1.2 {
                target = 0.0;
            }
            let alpha = if target > self.smooth[i] {
                ALPHA_UP
            } else {
                ALPHA_DOWN
            };
            self.smooth[i] += alpha * (target - self.smooth[i]);
        }

        Some(self.current_bars())
    }
}

/// Manages a live PipeWire `@DEFAULT_MONITOR@` capture stream + background FFT worker thread.
pub struct NativeVizRunner {
    stop: Arc<AtomicBool>,
    capture: Option<PwCaptureStream>,
    worker: Option<JoinHandle<()>>,
}

impl NativeVizRunner {
    /// Starts capturing `@DEFAULT_MONITOR@` at 48 kHz stereo and invokes `on_bars` at ~30 FPS.
    /// Returning `false` from `on_bars` stops the runner cleanly.
    pub fn start<F>(on_bars: F) -> Result<Self, String>
    where
        F: Fn([u16; NUM_BANDS]) -> bool + Send + 'static,
    {
        let (capture, mut reader) =
            PwCaptureStream::open_sync("nova-viz", SAMPLE_RATE, 2, None, true, 1024)?;
        let stop = Arc::new(AtomicBool::new(false));
        let stop_bg = Arc::clone(&stop);

        let worker = thread::spawn(move || {
            let mut analyzer = StereoFftAnalyzer::new();
            let mut hop = vec![0u8; HOP_BYTES];
            while !stop_bg.load(Ordering::SeqCst) {
                let mut filled = 0usize;
                while filled < HOP_BYTES && !stop_bg.load(Ordering::SeqCst) {
                    match reader.read(&mut hop[filled..]) {
                        Ok(0) | Err(_) => return,
                        Ok(n) => filled += n,
                    }
                }
                if filled < HOP_BYTES {
                    return;
                }
                if let Some(bars) = analyzer.process_interleaved_s16(&hop) {
                    if !on_bars(bars) {
                        stop_bg.store(true, Ordering::SeqCst);
                        return;
                    }
                }
            }
        });

        Ok(Self {
            stop,
            capture: Some(capture),
            worker: Some(worker),
        })
    }

    pub fn stop(&mut self) {
        self.stop.store(true, Ordering::SeqCst);
        if let Some(mut cap) = self.capture.take() {
            cap.stop();
        }
        if let Some(handle) = self.worker.take() {
            let _ = handle.join();
        }
    }
}

impl Drop for NativeVizRunner {
    fn drop(&mut self) {
        self.stop();
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn synth_stereo_hop(freq_l: f32, amp_l: f32, freq_r: f32, amp_r: f32, start: usize) -> Vec<u8> {
        let mut out = Vec::with_capacity(HOP_BYTES);
        for i in 0..HOP_SAMPLES {
            let t = (start + i) as f32 / SAMPLE_RATE as f32;
            let l = (amp_l * (2.0 * std::f32::consts::PI * freq_l * t).sin() * 32767.0)
                .clamp(-32768.0, 32767.0) as i16;
            let r = (amp_r * (2.0 * std::f32::consts::PI * freq_r * t).sin() * 32767.0)
                .clamp(-32768.0, 32767.0) as i16;
            out.extend_from_slice(&l.to_le_bytes());
            out.extend_from_slice(&r.to_le_bytes());
        }
        out
    }

    #[test]
    fn stereo_center_out_isolates_left_and_right_sine_waves() {
        let mut az = StereoFftAnalyzer::new();
        let mut bars = [0u16; NUM_BANDS];
        for f in 0..6 {
            let hop = synth_stereo_hop(440.0, 0.5, 0.0, 0.0, f * HOP_SAMPLES);
            if let Some(b) = az.process_interleaved_s16(&hop) {
                bars = b;
            }
        }
        let max_l = *bars[0..HALF_BANDS].iter().max().unwrap();
        let max_r = *bars[HALF_BANDS..NUM_BANDS].iter().max().unwrap();
        assert!(max_l > 400, "expected strong left wing, got max_l={max_l}");
        assert!(max_r < 50, "expected quiet right wing, got max_r={max_r}");

        let mut az_r = StereoFftAnalyzer::new();
        let mut bars_r = [0u16; NUM_BANDS];
        for f in 0..6 {
            let hop = synth_stereo_hop(0.0, 0.0, 440.0, 0.5, f * HOP_SAMPLES);
            if let Some(b) = az_r.process_interleaved_s16(&hop) {
                bars_r = b;
            }
        }
        let rmax_l = *bars_r[0..HALF_BANDS].iter().max().unwrap();
        let rmax_r = *bars_r[HALF_BANDS..NUM_BANDS].iter().max().unwrap();
        assert!(rmax_r > 400, "expected strong right wing, got {rmax_r}");
        assert!(rmax_l < 50, "expected quiet left wing, got {rmax_l}");
    }

    #[test]
    fn bass_vs_treble_maps_center_out() {
        let mut az_bass = StereoFftAnalyzer::new();
        let mut bass_bars = [0u16; NUM_BANDS];
        for f in 0..6 {
            let hop = synth_stereo_hop(100.0, 0.5, 100.0, 0.5, f * HOP_SAMPLES);
            if let Some(b) = az_bass.process_interleaved_s16(&hop) {
                bass_bars = b;
            }
        }
        let mut az_hi = StereoFftAnalyzer::new();
        let mut hi_bars = [0u16; NUM_BANDS];
        for f in 0..6 {
            let hop = synth_stereo_hop(6000.0, 0.5, 6000.0, 0.5, f * HOP_SAMPLES);
            if let Some(b) = az_hi.process_interleaved_s16(&hop) {
                hi_bars = b;
            }
        }
        let peak_bass_r = (HALF_BANDS..NUM_BANDS)
            .max_by_key(|&i| bass_bars[i])
            .unwrap();
        let peak_hi_r = (HALF_BANDS..NUM_BANDS).max_by_key(|&i| hi_bars[i]).unwrap();
        assert!(
            peak_bass_r < peak_hi_r,
            "expected bass peak ({peak_bass_r}) closer to center than treble peak ({peak_hi_r})"
        );
    }

    #[test]
    fn silence_decays_to_zero_and_suppresses_idle_frames() {
        let mut az = StereoFftAnalyzer::new();
        for f in 0..4 {
            let hop = synth_stereo_hop(440.0, 0.5, 440.0, 0.5, f * HOP_SAMPLES);
            az.process_interleaved_s16(&hop);
        }
        let silence = vec![0u8; HOP_BYTES];
        let mut saw_none = false;
        let mut last_some = None;
        for _ in 0..40 {
            match az.process_interleaved_s16(&silence) {
                Some(b) => last_some = Some(b),
                None => {
                    saw_none = true;
                    break;
                }
            }
        }
        assert!(saw_none, "expected silence to suppress redundant frames");
        assert_eq!(last_some, Some([0u16; NUM_BANDS]));
    }
}
