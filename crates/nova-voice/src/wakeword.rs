//! Native in-process ONNX wake-word detection ("Hey NOVA") via `ort` + PipeWire.
//!
//! Runs the exact openWakeWord streaming pipeline without Python or subprocesses:
//!   16 kHz mono s16le PCM -> melspectrogram.onnx (x/10 + 2)
//!                         -> 76-frame sliding window -> embedding_model.onnx (96-dim)
//!                         -> 16-frame rolling window -> hey_nova.onnx (+ external .onnx.data)
//!                         -> optional linear verifier (<stem>_verifier.json)
//!                         -> optional Silero VAD gate (silero_vad.onnx)

use crate::pipewire::PwCaptureStream;
use ort::environment::Environment;
use ort::session::Session;
use ort::value::Tensor;
use serde::Deserialize;
use std::collections::VecDeque;
use std::io::Read;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex, OnceLock};
use std::thread::{self, JoinHandle};
use std::time::{Duration, Instant};

pub const SAMPLE_RATE: u32 = 16_000;
pub const CHUNK_SAMPLES: usize = 1280; // 80 ms frame at 16 kHz
pub const CHUNK_BYTES: usize = CHUNK_SAMPLES * 2; // s16le mono

const RAW_BUFFER_MAX: usize = SAMPLE_RATE as usize * 10; // 10 s history
const MEL_CONTEXT_SAMPLES: usize = 160 * 3; // 480 samples overlap (30 ms)
const MEL_DIM: usize = 32;
const MEL_WINDOW_FRAMES: usize = 76;
const MEL_BUFFER_MAX: usize = 10 * 97; // ~10 s of mel frames
const EMBED_DIM: usize = 96;
const EMBED_STEP: usize = 8;
const FEATURE_WINDOW_FRAMES: usize = 16;
const FEATURE_BUFFER_MAX: usize = 120; // ~10 s of embeddings
const FEATURE_FLAT_LEN: usize = FEATURE_WINDOW_FRAMES * EMBED_DIM; // 1536
const INIT_ZERO_FRAMES: usize = 5;
const VAD_SUB_CHUNK: usize = 160 * 4; // 640 samples (40 ms)
const VAD_HISTORY_MAX: usize = 125; // ~10 s at 80 ms frames
const VAD_STATE_LEN: usize = 2 * 64; // [2, 1, 64]

#[derive(Debug, Clone)]
pub struct WakeWordConfig {
    pub threshold: f32,
    pub cooldown_sec: f64,
    pub vad_threshold: f32,
    pub verifier_threshold: f32,
    pub model_override: Option<String>,
    pub wakeword_dir: Option<PathBuf>,
}

impl Default for WakeWordConfig {
    fn default() -> Self {
        Self {
            threshold: 0.40,
            cooldown_sec: 2.5,
            vad_threshold: 0.50,
            verifier_threshold: 0.10,
            model_override: None,
            wakeword_dir: None,
        }
    }
}

impl WakeWordConfig {
    /// Applies standard `NOVA_WAKEWORD_*` environment overrides on top of this config.
    pub fn with_env_overrides(mut self) -> Self {
        if let Some(v) = env_nonempty("NOVA_WAKEWORD_MODEL") {
            self.model_override = Some(v);
        }
        if let Some(v) = env_nonempty("NOVA_WAKEWORD_DIR") {
            self.wakeword_dir = Some(PathBuf::from(v));
        }
        if let Some(v) = env_nonempty("NOVA_WAKEWORD_THRESHOLD").and_then(|s| s.parse::<f32>().ok())
        {
            if v.is_finite() {
                self.threshold = v.clamp(0.05, 0.99);
            }
        }
        if let Some(v) = env_nonempty("NOVA_WAKEWORD_COOLDOWN").and_then(|s| s.parse::<f64>().ok())
        {
            if v.is_finite() {
                self.cooldown_sec = v.clamp(0.2, 30.0);
            }
        }
        if let Some(v) = env_nonempty("NOVA_WAKEWORD_VAD").and_then(|s| s.parse::<f32>().ok()) {
            if v.is_finite() {
                self.vad_threshold = v.clamp(0.0, 0.99);
            }
        }
        if let Some(v) =
            env_nonempty("NOVA_WAKEWORD_VERIFIER_THRESHOLD").and_then(|s| s.parse::<f32>().ok())
        {
            if v.is_finite() {
                self.verifier_threshold = v.clamp(0.0, 0.99);
            }
        }
        self
    }
}

#[derive(Debug, Clone)]
pub enum WakeWordEvent {
    Ready {
        model: String,
        verifier: bool,
        vad: f32,
    },
    Wake {
        model: String,
        score: f32,
    },
    Error {
        message: String,
    },
    Stopped,
}

#[derive(Debug, Clone)]
pub struct ResolvedWakeWordPaths {
    pub wakeword_model: PathBuf,
    pub model_label: String,
    pub melspec_model: PathBuf,
    pub embedding_model: PathBuf,
    pub vad_model: Option<PathBuf>,
    pub verifier_json: Option<PathBuf>,
}

fn env_nonempty(key: &str) -> Option<String> {
    std::env::var(key)
        .ok()
        .map(|s| s.trim().to_string())
        .filter(|s| !s.is_empty())
}

fn default_data_dir() -> Option<PathBuf> {
    if let Some(xdg) = env_nonempty("XDG_DATA_HOME") {
        return Some(PathBuf::from(xdg).join("nova"));
    }
    nova_core::fs_utils::user_home_dir().map(|h| h.join(".local/share/nova"))
}

fn find_backbone_in_venv(filename: &str) -> Option<PathBuf> {
    let lib_dir = default_data_dir()?.join("wakeword-venv/lib");
    let entries = std::fs::read_dir(lib_dir).ok()?;
    for entry in entries.flatten() {
        let name = entry.file_name();
        if !name.to_string_lossy().starts_with("python") {
            continue;
        }
        let candidate = entry
            .path()
            .join("site-packages/openwakeword/resources/models")
            .join(filename);
        if candidate.is_file() {
            return Some(candidate);
        }
    }
    None
}

fn find_backbone(filename: &str, dirs: &[PathBuf]) -> Option<PathBuf> {
    for dir in dirs {
        let candidate = dir.join(filename);
        if candidate.is_file() {
            return Some(candidate);
        }
    }
    find_backbone_in_venv(filename)
}

fn resolve_wakeword_model(
    cfg: &WakeWordConfig,
    wake_dir: &Path,
) -> Result<(PathBuf, String), String> {
    if let Some(raw) = cfg
        .model_override
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty())
    {
        let as_path = PathBuf::from(raw);
        if as_path.is_file() {
            return Ok((as_path, raw.to_string()));
        }
        let mut candidates = vec![
            wake_dir.join(raw),
            wake_dir.join(format!("{raw}.onnx")),
            wake_dir.join(format!("{raw}_v0.1.onnx")),
        ];
        if let Some(venv_match) = find_backbone_in_venv(raw)
            .or_else(|| find_backbone_in_venv(&format!("{raw}.onnx")))
            .or_else(|| find_backbone_in_venv(&format!("{raw}_v0.1.onnx")))
        {
            candidates.push(venv_match);
        }
        for c in candidates {
            if c.is_file() {
                let label = c.to_string_lossy().to_string();
                return Ok((c, label));
            }
        }
        return Err(format!("Wake-word model '{raw}' not found."));
    }

    let hey_nova = wake_dir.join("hey_nova.onnx");
    if hey_nova.is_file() {
        let label = hey_nova.to_string_lossy().to_string();
        return Ok((hey_nova, label));
    }
    let hey_jarvis = wake_dir.join("hey_jarvis_v0.1.onnx");
    if hey_jarvis.is_file() {
        return Ok((hey_jarvis, "hey_jarvis".to_string()));
    }
    if let Some(venv_jarvis) = find_backbone_in_venv("hey_jarvis_v0.1.onnx") {
        return Ok((venv_jarvis, "hey_jarvis".to_string()));
    }
    Err(format!(
        "No wake-word ONNX model found in {}.",
        wake_dir.display()
    ))
}

fn resolve_verifier(model_path: &Path, wake_dir: &Path) -> Option<PathBuf> {
    if let Some(env_ver) = env_nonempty("NOVA_WAKEWORD_VERIFIER") {
        let lower = env_ver.to_ascii_lowercase();
        if matches!(lower.as_str(), "0" | "false" | "none" | "off") {
            return None;
        }
        let p = PathBuf::from(env_ver);
        if p.is_file() {
            return Some(p);
        }
    }
    let stem = model_path.file_stem()?.to_string_lossy();
    let filename = format!("{stem}_verifier.json");
    if let Some(parent) = model_path.parent() {
        let sibling = parent.join(&filename);
        if sibling.is_file() {
            return Some(sibling);
        }
    }
    let in_wake_dir = wake_dir.join(&filename);
    if in_wake_dir.is_file() {
        return Some(in_wake_dir);
    }
    None
}

pub fn resolve_paths(cfg: &WakeWordConfig) -> Result<ResolvedWakeWordPaths, String> {
    let wake_dir = cfg
        .wakeword_dir
        .clone()
        .or_else(|| default_data_dir().map(|d| d.join("wakeword")))
        .ok_or_else(|| "Could not determine NOVA wakeword directory.".to_string())?;

    let (wakeword_model, model_label) = resolve_wakeword_model(cfg, &wake_dir)?;

    let mut search_dirs = vec![wake_dir.clone()];
    if let Some(parent) = wakeword_model.parent() {
        if parent != wake_dir {
            search_dirs.push(parent.to_path_buf());
        }
    }

    let melspec_model = find_backbone("melspectrogram.onnx", &search_dirs)
        .ok_or_else(|| "melspectrogram.onnx not found in wakeword directory.".to_string())?;
    let embedding_model = find_backbone("embedding_model.onnx", &search_dirs)
        .ok_or_else(|| "embedding_model.onnx not found in wakeword directory.".to_string())?;
    let vad_model = if cfg.vad_threshold > 0.0 {
        find_backbone("silero_vad.onnx", &search_dirs)
    } else {
        None
    };
    let verifier_json = resolve_verifier(&wakeword_model, &wake_dir);

    Ok(ResolvedWakeWordPaths {
        wakeword_model,
        model_label,
        melspec_model,
        embedding_model,
        vad_model,
        verifier_json,
    })
}

/// Pure-Rust StandardScaler + LogisticRegression verifier exported from scikit-learn `.pkl`.
#[derive(Debug, Clone, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct LinearVerifier {
    #[allow(dead_code)]
    format: String,
    feature_dim: usize,
    mean: Vec<f64>,
    scale: Vec<f64>,
    coef: Vec<f64>,
    intercept: f64,
}

impl LinearVerifier {
    pub fn load(path: &Path) -> Result<Self, String> {
        let raw = std::fs::read_to_string(path)
            .map_err(|e| format!("Failed reading verifier {}: {e}", path.display()))?;
        let verifier: Self = serde_json::from_str(&raw)
            .map_err(|e| format!("Failed parsing verifier {}: {e}", path.display()))?;
        verifier.validate()?;
        Ok(verifier)
    }

    fn validate(&self) -> Result<(), String> {
        if self.feature_dim != FEATURE_FLAT_LEN {
            return Err(format!(
                "Unexpected verifier featureDim {} (expected {FEATURE_FLAT_LEN}).",
                self.feature_dim
            ));
        }
        if self.mean.len() != self.feature_dim
            || self.scale.len() != self.feature_dim
            || self.coef.len() != self.feature_dim
        {
            return Err("Verifier vector lengths do not match featureDim.".to_string());
        }
        if !self.intercept.is_finite() {
            return Err("Verifier intercept is not finite.".to_string());
        }
        Ok(())
    }

    pub fn predict_proba(&self, features: &[f32]) -> f32 {
        debug_assert_eq!(features.len(), self.feature_dim);
        let mut z = self.intercept;
        for i in 0..self.feature_dim.min(features.len()) {
            let s = self.scale[i];
            let denom = if s.abs() < 1e-12 { 1.0 } else { s };
            let x_norm = (features[i] as f64 - self.mean[i]) / denom;
            z += self.coef[i] * x_norm;
        }
        let z_clamped = z.clamp(-60.0, 60.0);
        (1.0 / (1.0 + (-z_clamped).exp())) as f32
    }
}

struct SileroVad {
    session: Session,
    h: Vec<f32>,
    c: Vec<f32>,
    prediction_buffer: VecDeque<f32>,
}

impl SileroVad {
    fn load(env: &Environment, path: &Path) -> Result<Self, String> {
        let session = build_single_thread_session(env, path)?;
        Ok(Self {
            session,
            h: vec![0.0; VAD_STATE_LEN],
            c: vec![0.0; VAD_STATE_LEN],
            prediction_buffer: VecDeque::with_capacity(VAD_HISTORY_MAX),
        })
    }

    #[cfg(test)]
    fn reset_states(&mut self) {
        self.h.fill(0.0);
        self.c.fill(0.0);
        self.prediction_buffer.clear();
    }

    fn predict_chunk(&mut self, samples: &[i16]) -> Result<f32, String> {
        let mut sum = 0.0f32;
        let mut count = 0usize;

        for sub in samples.chunks(VAD_SUB_CHUNK) {
            let norm: Vec<f32> = sub.iter().map(|&s| s as f32 / 32767.0).collect();
            let input_t = Tensor::from_array(([1usize, norm.len()], norm))
                .map_err(|e| format!("VAD input tensor failed: {e}"))?;
            let h_t = Tensor::from_array(([2usize, 1usize, 64usize], self.h.clone()))
                .map_err(|e| format!("VAD h tensor failed: {e}"))?;
            let c_t = Tensor::from_array(([2usize, 1usize, 64usize], self.c.clone()))
                .map_err(|e| format!("VAD c tensor failed: {e}"))?;
            let sr_t = Tensor::from_array(([0usize; 0], vec![SAMPLE_RATE as i64]))
                .map_err(|e| format!("VAD sr tensor failed: {e}"))?;

            let outputs = self
                .session
                .run(ort::inputs![
                    "input" => input_t,
                    "h" => h_t,
                    "c" => c_t,
                    "sr" => sr_t,
                ])
                .map_err(|e| format!("VAD inference failed: {e}"))?;

            let (_, out_data) = outputs[0]
                .try_extract_tensor::<f32>()
                .map_err(|e| format!("VAD output extract failed: {e}"))?;
            let (_, hn_data) = outputs[1]
                .try_extract_tensor::<f32>()
                .map_err(|e| format!("VAD hn extract failed: {e}"))?;
            let (_, cn_data) = outputs[2]
                .try_extract_tensor::<f32>()
                .map_err(|e| format!("VAD cn extract failed: {e}"))?;

            if let Some(&p) = out_data.first() {
                sum += p;
                count += 1;
            }
            if hn_data.len() == VAD_STATE_LEN {
                self.h.copy_from_slice(hn_data);
            }
            if cn_data.len() == VAD_STATE_LEN {
                self.c.copy_from_slice(cn_data);
            }
        }

        let avg = if count > 0 { sum / count as f32 } else { 0.0 };
        if self.prediction_buffer.len() >= VAD_HISTORY_MAX {
            self.prediction_buffer.pop_front();
        }
        self.prediction_buffer.push_back(avg);
        Ok(avg)
    }

    /// Exact parity with openWakeWord: `max(list(prediction_buffer)[-7:-4])`.
    fn recent_speech_max(&self) -> f32 {
        let len = self.prediction_buffer.len();
        if len < 5 {
            return 0.0;
        }
        let start = len.saturating_sub(7);
        let end = len - 4;
        let mut mx = 0.0f32;
        for i in start..end {
            if let Some(&v) = self.prediction_buffer.get(i) {
                if v > mx {
                    mx = v;
                }
            }
        }
        mx
    }
}

fn build_single_thread_session(env: &Environment, path: &Path) -> Result<Session, String> {
    Session::builder(env)
        .map_err(|e| format!("ORT session builder failed: {e}"))?
        .with_intra_threads(1)
        .map_err(|e| format!("ORT intra threads failed: {e}"))?
        .with_inter_threads(1)
        .map_err(|e| format!("ORT inter threads failed: {e}"))?
        .commit_from_file(path)
        .map_err(|e| format!("Failed loading ONNX model {}: {e}", path.display()))
}

fn run_melspec(session: &mut Session, raw_f32: Vec<f32>) -> Result<Vec<[f32; MEL_DIM]>, String> {
    let n_samples = raw_f32.len();
    let input_t = Tensor::from_array(([1usize, n_samples], raw_f32))
        .map_err(|e| format!("Melspec tensor failed: {e}"))?;
    let outputs = session
        .run(ort::inputs!["input" => input_t])
        .map_err(|e| format!("Melspec inference failed: {e}"))?;
    let (_, data) = outputs[0]
        .try_extract_tensor::<f32>()
        .map_err(|e| format!("Melspec output extract failed: {e}"))?;

    let (frames_slice, _) = data.as_chunks::<MEL_DIM>();
    let mut rows = Vec::with_capacity(frames_slice.len());
    for frame in frames_slice {
        let mut row = [0.0f32; MEL_DIM];
        for (dst, &v) in row.iter_mut().zip(frame.iter()) {
            *dst = v / 10.0 + 2.0;
        }
        rows.push(row);
    }
    Ok(rows)
}

fn run_embedding(
    session: &mut Session,
    window: &[[f32; MEL_DIM]],
) -> Result<[f32; EMBED_DIM], String> {
    let mut flat = Vec::with_capacity(MEL_WINDOW_FRAMES * MEL_DIM);
    for row in window {
        flat.extend_from_slice(row);
    }
    let input_t = Tensor::from_array(([1usize, MEL_WINDOW_FRAMES, MEL_DIM, 1usize], flat))
        .map_err(|e| format!("Embedding tensor failed: {e}"))?;
    let outputs = session
        .run(ort::inputs!["input_1" => input_t])
        .map_err(|e| format!("Embedding inference failed: {e}"))?;
    let (_, data) = outputs[0]
        .try_extract_tensor::<f32>()
        .map_err(|e| format!("Embedding output extract failed: {e}"))?;
    if data.len() < EMBED_DIM {
        return Err(format!(
            "Embedding output too short ({} < {EMBED_DIM}).",
            data.len()
        ));
    }
    let mut emb = [0.0f32; EMBED_DIM];
    emb.copy_from_slice(&data[..EMBED_DIM]);
    Ok(emb)
}

pub struct WakeWordEngine {
    config: WakeWordConfig,
    paths: ResolvedWakeWordPaths,
    melspec: Session,
    embedding: Session,
    wakeword: Session,
    wakeword_input_name: String,
    vad: Option<SileroVad>,
    verifier: Option<LinearVerifier>,
    raw_data: VecDeque<i16>,
    mel_buffer: VecDeque<[f32; MEL_DIM]>,
    feature_buffer: VecDeque<[f32; EMBED_DIM]>,
    frames_seen: usize,
}

fn shared_ort_env() -> Result<&'static Environment, String> {
    static ORT_ENV: OnceLock<Result<Environment, String>> = OnceLock::new();
    ORT_ENV
        .get_or_init(|| {
            ort::init()
                .with_name("nova-wakeword")
                .with_telemetry(false)
                .build()
                .map_err(|e| format!("Failed initializing ONNX Runtime: {e}"))
        })
        .as_ref()
        .map_err(Clone::clone)
}

impl WakeWordEngine {
    pub fn new(config: &WakeWordConfig) -> Result<Self, String> {
        let cfg = config.clone().with_env_overrides();
        let paths = resolve_paths(&cfg)?;

        let env = shared_ort_env()?;

        let mut melspec = build_single_thread_session(env, &paths.melspec_model)?;
        let mut embedding = build_single_thread_session(env, &paths.embedding_model)?;
        let wakeword = build_single_thread_session(env, &paths.wakeword_model)?;
        let wakeword_input_name = wakeword
            .inputs()
            .first()
            .map(|i| i.name().to_string())
            .unwrap_or_else(|| "x".to_string());

        let vad = match paths.vad_model.as_deref() {
            Some(p) => Some(SileroVad::load(env, p)?),
            None => None,
        };
        let verifier = match paths.verifier_json.as_deref() {
            Some(p) => Some(LinearVerifier::load(p)?),
            None => None,
        };

        // Match AudioFeatures.__init__: start mel buffer with 76 rows of 1.0,
        // and seed feature buffer with embeddings over 10 s of silence.
        let mut mel_buffer = VecDeque::with_capacity(MEL_BUFFER_MAX);
        for _ in 0..MEL_WINDOW_FRAMES {
            mel_buffer.push_back([1.0f32; MEL_DIM]);
        }

        let silence_mel = run_melspec(&mut melspec, vec![0.0f32; RAW_BUFFER_MAX])?;
        let mut feature_buffer = VecDeque::with_capacity(FEATURE_BUFFER_MAX);
        let mut start = 0usize;
        while start + MEL_WINDOW_FRAMES <= silence_mel.len() {
            let emb = run_embedding(
                &mut embedding,
                &silence_mel[start..start + MEL_WINDOW_FRAMES],
            )?;
            if feature_buffer.len() >= FEATURE_BUFFER_MAX {
                feature_buffer.pop_front();
            }
            feature_buffer.push_back(emb);
            start += EMBED_STEP;
        }
        while feature_buffer.len() < FEATURE_WINDOW_FRAMES {
            feature_buffer.push_back([0.0f32; EMBED_DIM]);
        }

        Ok(Self {
            config: cfg,
            paths,
            melspec,
            embedding,
            wakeword,
            wakeword_input_name,
            vad,
            verifier,
            raw_data: VecDeque::with_capacity(RAW_BUFFER_MAX),
            mel_buffer,
            feature_buffer,
            frames_seen: 0,
        })
    }

    pub fn model_label(&self) -> &str {
        &self.paths.model_label
    }

    pub fn has_verifier(&self) -> bool {
        self.verifier.is_some()
    }

    pub fn vad_threshold(&self) -> f32 {
        if self.vad.is_some() {
            self.config.vad_threshold
        } else {
            0.0
        }
    }

    pub fn threshold(&self) -> f32 {
        self.config.threshold
    }

    pub fn cooldown_sec(&self) -> f64 {
        self.config.cooldown_sec
    }

    pub fn reset(&mut self) {
        self.frames_seen = 0;
    }

    #[cfg(test)]
    fn reset_vad(&mut self) {
        if let Some(ref mut v) = self.vad {
            v.reset_states();
        }
    }

    /// Processes a single 16 kHz mono s16le frame (normally 1280 samples / 80 ms)
    /// and returns the wake score in `0.0..=1.0`.
    pub fn process_chunk(&mut self, samples: &[i16]) -> Result<f32, String> {
        // 1. Append raw audio to 10 s ring history
        for &s in samples {
            if self.raw_data.len() >= RAW_BUFFER_MAX {
                self.raw_data.pop_front();
            }
            self.raw_data.push_back(s);
        }

        // 2. Streaming melspectrogram on last (samples.len() + 480) raw i16 samples cast directly to f32
        let take_n = self.raw_data.len().min(samples.len() + MEL_CONTEXT_SAMPLES);
        let start_raw = self.raw_data.len() - take_n;
        let raw_f32: Vec<f32> = self
            .raw_data
            .iter()
            .skip(start_raw)
            .map(|&s| s as f32)
            .collect();

        let new_mels = run_melspec(&mut self.melspec, raw_f32)?;
        for row in new_mels {
            if self.mel_buffer.len() >= MEL_BUFFER_MAX {
                self.mel_buffer.pop_front();
            }
            self.mel_buffer.push_back(row);
        }

        // 3. Embedding over last 76 mel frames
        if self.mel_buffer.len() >= MEL_WINDOW_FRAMES {
            let start_mel = self.mel_buffer.len() - MEL_WINDOW_FRAMES;
            let mut window = Vec::with_capacity(MEL_WINDOW_FRAMES);
            for row in self.mel_buffer.iter().skip(start_mel) {
                window.push(*row);
            }
            let emb = run_embedding(&mut self.embedding, &window)?;
            if self.feature_buffer.len() >= FEATURE_BUFFER_MAX {
                self.feature_buffer.pop_front();
            }
            self.feature_buffer.push_back(emb);
        }

        // 4. Wake-word classifier over last 16 embedding frames
        let mut feat_flat = Vec::with_capacity(FEATURE_FLAT_LEN);
        let start_feat = self
            .feature_buffer
            .len()
            .saturating_sub(FEATURE_WINDOW_FRAMES);
        for row in self.feature_buffer.iter().skip(start_feat) {
            feat_flat.extend_from_slice(row);
        }
        while feat_flat.len() < FEATURE_FLAT_LEN {
            feat_flat.push(0.0);
        }

        let ww_input = Tensor::from_array((
            [1usize, FEATURE_WINDOW_FRAMES, EMBED_DIM],
            feat_flat.clone(),
        ))
        .map_err(|e| format!("Wakeword tensor failed: {e}"))?;

        let outputs = self
            .wakeword
            .run(ort::inputs![self.wakeword_input_name.as_str() => ww_input])
            .map_err(|e| format!("Wakeword inference failed: {e}"))?;
        let (_, ww_data) = outputs[0]
            .try_extract_tensor::<f32>()
            .map_err(|e| format!("Wakeword output extract failed: {e}"))?;
        let mut score = ww_data.first().copied().unwrap_or(0.0);

        // 5. Optional personalized linear verifier
        if let Some(ref verifier) = self.verifier {
            if score >= self.config.verifier_threshold {
                score = verifier.predict_proba(&feat_flat);
            }
        }

        // 6. Suppress first 5 frames after init/reset (matches openWakeWord)
        if self.frames_seen < INIT_ZERO_FRAMES {
            score = 0.0;
        }
        self.frames_seen = self.frames_seen.saturating_add(1);

        // 7. Optional Silero VAD gate (last 0.4–0.56 s window)
        if let Some(ref mut vad) = self.vad {
            if self.config.vad_threshold > 0.0 {
                let _ = vad.predict_chunk(samples)?;
                if vad.recent_speech_max() < self.config.vad_threshold {
                    score = 0.0;
                }
            }
        }

        Ok(score)
    }
}

/// Manages a background thread running `WakeWordEngine` on a 16 kHz mono `PwCaptureStream`.
pub struct NativeWakeWordRunner {
    stop: Arc<AtomicBool>,
    capture: Arc<Mutex<Option<PwCaptureStream>>>,
    worker: Option<JoinHandle<()>>,
}

impl NativeWakeWordRunner {
    pub fn start<F>(
        config: WakeWordConfig,
        target: Option<String>,
        on_event: F,
    ) -> Result<Self, String>
    where
        F: Fn(WakeWordEvent) + Send + 'static,
    {
        let stop = Arc::new(AtomicBool::new(false));
        let stop_bg = Arc::clone(&stop);
        let capture = Arc::new(Mutex::new(None));
        let capture_bg = Arc::clone(&capture);

        let worker = thread::Builder::new()
            .name("nova-wakeword".to_string())
            .spawn(move || {
                let mut engine = match WakeWordEngine::new(&config) {
                    Ok(e) => e,
                    Err(message) => {
                        on_event(WakeWordEvent::Error { message });
                        return;
                    }
                };

                if stop_bg.load(Ordering::SeqCst) {
                    on_event(WakeWordEvent::Stopped);
                    return;
                }

                let (cap_stream, mut reader) = match PwCaptureStream::open_sync(
                    "nova-wakeword",
                    SAMPLE_RATE,
                    1,
                    target.as_deref(),
                    false,
                    CHUNK_SAMPLES as u32,
                ) {
                    Ok(pair) => pair,
                    Err(message) => {
                        on_event(WakeWordEvent::Error { message });
                        return;
                    }
                };

                if stop_bg.load(Ordering::SeqCst) {
                    drop(cap_stream);
                    on_event(WakeWordEvent::Stopped);
                    return;
                }

                if let Ok(mut guard) = capture_bg.lock() {
                    *guard = Some(cap_stream);
                }

                let model_label = engine.model_label().to_string();
                let threshold = engine.threshold();
                let cooldown = Duration::from_secs_f64(engine.cooldown_sec());
                let mut last_wake: Option<Instant> = None;

                on_event(WakeWordEvent::Ready {
                    model: model_label.clone(),
                    verifier: engine.has_verifier(),
                    vad: engine.vad_threshold(),
                });

                let mut raw_buf = vec![0u8; CHUNK_BYTES];
                let mut samples = vec![0i16; CHUNK_SAMPLES];

                while !stop_bg.load(Ordering::SeqCst) {
                    let mut filled = 0usize;
                    while filled < CHUNK_BYTES && !stop_bg.load(Ordering::SeqCst) {
                        match reader.read(&mut raw_buf[filled..]) {
                            Ok(0) => {
                                if !stop_bg.load(Ordering::SeqCst) {
                                    on_event(WakeWordEvent::Error {
                                        message: "PipeWire capture stream ended unexpectedly."
                                            .to_string(),
                                    });
                                }
                                on_event(WakeWordEvent::Stopped);
                                return;
                            }
                            Ok(n) => filled += n,
                            Err(e) => {
                                if !stop_bg.load(Ordering::SeqCst) {
                                    on_event(WakeWordEvent::Error {
                                        message: format!("PipeWire read error: {e}"),
                                    });
                                }
                                on_event(WakeWordEvent::Stopped);
                                return;
                            }
                        }
                    }

                    if filled < CHUNK_BYTES || stop_bg.load(Ordering::SeqCst) {
                        break;
                    }

                    let (pairs, _) = raw_buf.as_chunks::<2>();
                    for (dst, &pair) in samples.iter_mut().zip(pairs.iter()) {
                        *dst = i16::from_le_bytes(pair);
                    }

                    match engine.process_chunk(&samples) {
                        Ok(score) => {
                            let now = Instant::now();
                            let cooled = last_wake
                                .map(|prev| now.duration_since(prev) >= cooldown)
                                .unwrap_or(true);
                            if score >= threshold && cooled {
                                last_wake = Some(now);
                                engine.reset();
                                on_event(WakeWordEvent::Wake {
                                    model: model_label.clone(),
                                    score,
                                });
                            }
                        }
                        Err(message) => {
                            on_event(WakeWordEvent::Error { message });
                            break;
                        }
                    }
                }

                on_event(WakeWordEvent::Stopped);
            })
            .map_err(|e| format!("Failed spawning wakeword thread: {e}"))?;

        Ok(Self {
            stop,
            capture,
            worker: Some(worker),
        })
    }

    pub fn stop(&mut self) {
        self.stop.store(true, Ordering::SeqCst);
        if let Ok(mut guard) = self.capture.lock() {
            if let Some(mut cap) = guard.take() {
                cap.stop();
            }
        }
        if let Some(handle) = self.worker.take() {
            let _ = handle.join();
        }
    }
}

impl Drop for NativeWakeWordRunner {
    fn drop(&mut self) {
        self.stop();
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn linear_verifier_math_and_sigmoid() {
        let v = LinearVerifier {
            format: "nova-linear-verifier-v1".into(),
            feature_dim: FEATURE_FLAT_LEN,
            mean: vec![0.0; FEATURE_FLAT_LEN],
            scale: vec![2.0; FEATURE_FLAT_LEN],
            coef: {
                let mut c = vec![0.0; FEATURE_FLAT_LEN];
                c[0] = 4.0;
                c
            },
            intercept: 0.0,
        };
        let mut feats = vec![0.0f32; FEATURE_FLAT_LEN];
        assert!((v.predict_proba(&feats) - 0.5).abs() < 1e-5);
        feats[0] = 1.0; // (1.0 - 0.0) / 2.0 * 4.0 = 2.0 -> sigmoid(2.0) ≈ 0.8808
        assert!((v.predict_proba(&feats) - 0.880797).abs() < 1e-4);
        feats[0] = -1.0; // sigmoid(-2.0) ≈ 0.1192
        assert!((v.predict_proba(&feats) - 0.119203).abs() < 1e-4);
    }

    fn read_wav_s16_mono(path: &Path) -> Option<Vec<i16>> {
        let bytes = std::fs::read(path).ok()?;
        if bytes.len() < 44 || &bytes[0..4] != b"RIFF" || &bytes[8..12] != b"WAVE" {
            return None;
        }
        let mut pos = 12usize;
        while pos + 8 <= bytes.len() {
            let chunk_id = &bytes[pos..pos + 4];
            let chunk_len = u32::from_le_bytes([
                bytes[pos + 4],
                bytes[pos + 5],
                bytes[pos + 6],
                bytes[pos + 7],
            ]) as usize;
            let data_start = pos + 8;
            if chunk_id == b"data" {
                let end = data_start.saturating_add(chunk_len).min(bytes.len());
                let (pairs, _) = bytes[data_start..end].as_chunks::<2>();
                let samples = pairs.iter().map(|&p| i16::from_le_bytes(p)).collect();
                return Some(samples);
            }
            pos = data_start.saturating_add(chunk_len + (chunk_len % 2));
        }
        None
    }

    fn score_wav(engine: &mut WakeWordEngine, wav_path: &Path) -> f32 {
        engine.reset();
        engine.reset_vad();
        let mut data = read_wav_s16_mono(wav_path).expect("valid wav");
        data.resize(data.len() + SAMPLE_RATE as usize, 0);
        let mut mx = 0.0f32;
        let (chunks, _) = data.as_chunks::<CHUNK_SAMPLES>();
        for chunk in chunks {
            let s = engine.process_chunk(chunk).expect("process_chunk");
            if s > mx {
                mx = s;
            }
        }
        mx
    }

    #[test]
    fn wakeword_engine_real_samples_pos_vs_neg() {
        let Some(wake_dir) = default_data_dir().map(|d| d.join("wakeword")) else {
            return;
        };
        let model = wake_dir.join("hey_nova.onnx");
        let pos_dir = wake_dir.join("samples/pos");
        let neg_wav = wake_dir.join("samples/neg/neg_01.wav");
        if !model.is_file() || !pos_dir.is_dir() || !neg_wav.is_file() {
            eprintln!("Skipping real ONNX wakeword test: models/samples not present.");
            return;
        }

        let cfg = WakeWordConfig {
            wakeword_dir: Some(wake_dir),
            ..Default::default()
        };
        let mut engine = WakeWordEngine::new(&cfg).expect("WakeWordEngine::new");
        assert!(engine.has_verifier(), "expected hey_nova_verifier.json");

        for name in [
            "pos_01.wav",
            "pos_02.wav",
            "pos_03.wav",
            "pos_07.wav",
            "pos_08.wav",
        ] {
            let p = pos_dir.join(name);
            let score = score_wav(&mut engine, &p);
            eprintln!("{name}: {score:.4}");
            assert!(score >= 0.85, "expected {name} >= 0.85, got {score:.4}");
        }

        let neg_score = score_wav(&mut engine, &neg_wav);
        eprintln!("neg_01.wav: {neg_score:.4}");
        assert!(
            neg_score < 0.05,
            "expected neg_01.wav < 0.05, got {neg_score:.4}"
        );

        // Regression guard: re-initializing WakeWordEngine in the same process must reuse ORT env.
        drop(engine);
        let mut engine2 = WakeWordEngine::new(&cfg).expect("second WakeWordEngine::new");
        let pos1_again = score_wav(&mut engine2, &pos_dir.join("pos_01.wav"));
        eprintln!("pos_01.wav (2nd engine): {pos1_again:.4}");
        assert!(
            pos1_again >= 0.85,
            "expected 2nd engine pos_01.wav >= 0.85, got {pos1_again:.4}"
        );
    }
}
