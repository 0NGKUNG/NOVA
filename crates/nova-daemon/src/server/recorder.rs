//! Native VA-API screen recorder HTTP controller (`GET/POST /api/capture/record/*`).
//!
//! Streams frames from Wayland `ScreencopySession` directly into `nova_platform::vaapi::VaapiEncoder`
//! with optional PipeWire system/mic audio mixing into stereo AAC (`+faststart` MP4).

use crate::fs_utils::user_home_dir;
use crate::state::AppCore;
use axum::extract::State;
use axum::http::StatusCode;
use axum::response::IntoResponse;
use axum::Json;
use chrono::Local;
use nova_platform::vaapi::{VaapiEncoder, VaapiEncoderConfig, VideoCodec};
use nova_platform::wayland::capture::{CaptureTarget, LogicalRect, ScreencopySession};
use nova_voice::pipewire::PwCaptureStream;
use serde::Deserialize;
use serde_json::{json, Value};
use std::collections::VecDeque;
use std::io::Read;
use std::path::{Component, PathBuf};
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::{Arc, Mutex, OnceLock};
use std::thread::{self, JoinHandle};
use std::time::{Duration, Instant};

#[derive(Debug, Deserialize, Default)]
#[serde(rename_all = "camelCase")]
pub(super) struct RecordStartRequest {
    #[serde(default = "default_target")]
    target: String,
    #[serde(default)]
    output: Option<String>,
    #[serde(default)]
    x: Option<i32>,
    #[serde(default)]
    y: Option<i32>,
    #[serde(default)]
    width: Option<i32>,
    #[serde(default)]
    height: Option<i32>,
    #[serde(default)]
    fps: Option<u32>,
    #[serde(default)]
    codec: Option<String>,
    #[serde(default)]
    quality: Option<u32>,
    #[serde(default = "default_true")]
    audio_out: bool,
    #[serde(default)]
    audio_mic: bool,
    #[serde(default)]
    output_path: Option<String>,
}

fn default_target() -> String {
    "screen".to_string()
}

fn default_true() -> bool {
    true
}

fn is_safe_output_name(name: &str) -> bool {
    let t = name.trim();
    !t.is_empty()
        && t.len() <= 64
        && t.chars()
            .all(|c| c.is_ascii_alphanumeric() || matches!(c, '.' | '_' | '-'))
}

fn parse_record_target(req: &RecordStartRequest) -> Result<CaptureTarget, String> {
    match req.target.trim().to_ascii_lowercase().as_str() {
        "region" => {
            let x = req
                .x
                .ok_or_else(|| "Missing region x coordinate.".to_string())?;
            let y = req
                .y
                .ok_or_else(|| "Missing region y coordinate.".to_string())?;
            let width = req
                .width
                .ok_or_else(|| "Missing region width.".to_string())?;
            let height = req
                .height
                .ok_or_else(|| "Missing region height.".to_string())?;
            if width < 16 || height < 16 {
                return Err("Recording region must be at least 16x16.".to_string());
            }
            Ok(CaptureTarget::Region(LogicalRect {
                x,
                y,
                width,
                height,
            }))
        }
        "screen" | "output" => {
            let out = req
                .output
                .as_deref()
                .map(str::trim)
                .unwrap_or("")
                .to_string();
            if !out.is_empty() && !is_safe_output_name(&out) {
                return Err("Invalid output name.".to_string());
            }
            Ok(CaptureTarget::Output(out))
        }
        "all" => Ok(CaptureTarget::All),
        other => Err(format!(
            "Invalid recording target '{other}'. Use region, screen, or all."
        )),
    }
}

fn resolve_output_path(custom: Option<&str>) -> Result<PathBuf, String> {
    if let Some(raw) = custom.map(str::trim).filter(|s| !s.is_empty()) {
        let p = PathBuf::from(raw);
        if p.components().any(|c| matches!(c, Component::ParentDir)) {
            return Err("Output path cannot contain '..'.".to_string());
        }
        let is_mp4 = p
            .extension()
            .and_then(|e| e.to_str())
            .is_some_and(|e| e.eq_ignore_ascii_case("mp4"));
        if !is_mp4 {
            return Err("Output path must end with .mp4.".to_string());
        }
        let parent = p
            .parent()
            .filter(|d| !d.as_os_str().is_empty())
            .ok_or_else(|| "Output path must include a parent directory.".to_string())?;
        std::fs::create_dir_all(parent)
            .map_err(|e| format!("Failed creating output directory: {e}"))?;
        let canon_parent = std::fs::canonicalize(parent)
            .map_err(|e| format!("Failed resolving output directory: {e}"))?;
        let home_ok = user_home_dir()
            .and_then(|h| std::fs::canonicalize(h).ok())
            .is_some_and(|h| canon_parent.starts_with(h));
        let tmp_ok = canon_parent.starts_with("/tmp");
        if !home_ok && !tmp_ok {
            return Err("Output path must be inside your home directory or /tmp.".to_string());
        }
        return Ok(canon_parent.join(
            p.file_name()
                .ok_or_else(|| "Invalid output filename.".to_string())?,
        ));
    }

    let home =
        user_home_dir().ok_or_else(|| "Could not determine user home directory.".to_string())?;
    let dir = home.join("Videos").join("capture");
    std::fs::create_dir_all(&dir).map_err(|e| format!("Failed creating capture dir: {e}"))?;
    let ts = Local::now().format("%Y%m%d_%H%M%S");
    let mut out = dir.join(format!("rec_{ts}.mp4"));
    if out.exists() {
        let ms = Local::now().timestamp_subsec_millis();
        out = dir.join(format!("rec_{ts}_{ms:03}.mp4"));
    }
    Ok(out)
}

struct ActiveRecording {
    path: PathBuf,
    width: u32,
    height: u32,
    fps: u32,
    codec: VideoCodec,
    used_hw: bool,
    audio_out: bool,
    audio_mic: bool,
    started_at: Instant,
    frames: Arc<AtomicU64>,
    stop_flag: Arc<AtomicBool>,
    encoder: Option<Arc<VaapiEncoder>>,
    sys_cap: Option<PwCaptureStream>,
    mic_cap: Option<PwCaptureStream>,
    video_thread: Option<JoinHandle<()>>,
    audio_thread: Option<JoinHandle<()>>,
    mic_thread: Option<JoinHandle<()>>,
}

impl ActiveRecording {
    fn status_json(&self) -> Value {
        let filename = self
            .path
            .file_name()
            .map(|n| n.to_string_lossy().to_string())
            .unwrap_or_else(|| "recording.mp4".to_string());
        json!({
            "ok": true,
            "recording": true,
            "path": self.path.to_string_lossy().to_string(),
            "filename": filename,
            "width": self.width,
            "height": self.height,
            "fps": self.fps,
            "codec": self.codec.as_str(),
            "usedHw": self.used_hw,
            "audioOut": self.audio_out,
            "audioMic": self.audio_mic,
            "elapsedSecs": self.started_at.elapsed().as_secs(),
            "frames": self.frames.load(Ordering::Relaxed),
        })
    }

    fn finalize(mut self) -> Result<Value, String> {
        self.stop_flag.store(true, Ordering::SeqCst);
        if let Some(mut cap) = self.sys_cap.take() {
            cap.stop();
        }
        if let Some(mut cap) = self.mic_cap.take() {
            cap.stop();
        }
        if let Some(t) = self.video_thread.take() {
            let _ = t.join();
        }
        if let Some(t) = self.mic_thread.take() {
            let _ = t.join();
        }
        if let Some(t) = self.audio_thread.take() {
            let _ = t.join();
        }

        let elapsed = self.started_at.elapsed().as_secs();
        let frames = self.frames.load(Ordering::Relaxed);
        if let Some(arc_enc) = self.encoder.take() {
            match Arc::try_unwrap(arc_enc) {
                Ok(mut enc) => enc.finish()?,
                Err(_) => return Err("Encoder still held by worker thread.".to_string()),
            }
        }

        let bytes = std::fs::metadata(&self.path).map(|m| m.len()).unwrap_or(0);
        let filename = self
            .path
            .file_name()
            .map(|n| n.to_string_lossy().to_string())
            .unwrap_or_else(|| "recording.mp4".to_string());

        Ok(json!({
            "ok": true,
            "recording": false,
            "path": self.path.to_string_lossy().to_string(),
            "filename": filename,
            "width": self.width,
            "height": self.height,
            "fps": self.fps,
            "codec": self.codec.as_str(),
            "usedHw": self.used_hw,
            "audioOut": self.audio_out,
            "audioMic": self.audio_mic,
            "elapsedSecs": elapsed,
            "frames": frames,
            "bytes": bytes,
        }))
    }
}

fn recorder_slot() -> &'static Mutex<Option<ActiveRecording>> {
    static REC: OnceLock<Mutex<Option<ActiveRecording>>> = OnceLock::new();
    REC.get_or_init(|| Mutex::new(None))
}

fn idle_status_json() -> Value {
    json!({
        "ok": true,
        "recording": false,
        "path": null,
        "filename": null,
        "width": 0,
        "height": 0,
        "fps": 0,
        "codec": null,
        "usedHw": false,
        "audioOut": false,
        "audioMic": false,
        "elapsedSecs": 0,
        "frames": 0,
    })
}

pub(crate) fn shutdown_recorder() {
    let active = crate::lock_unpoisoned(recorder_slot()).take();
    if let Some(rec) = active {
        let _ = rec.finalize();
    }
}

pub(super) async fn api_record_status() -> Json<Value> {
    let guard = crate::lock_unpoisoned(recorder_slot());
    let out = guard
        .as_ref()
        .map(ActiveRecording::status_json)
        .unwrap_or_else(idle_status_json);
    Json(out)
}

pub(super) async fn api_record_start(
    State(core): State<AppCore>,
    body: Option<Json<RecordStartRequest>>,
) -> impl IntoResponse {
    let req = body.map(|b| b.0).unwrap_or_default();
    if crate::lock_unpoisoned(recorder_slot()).is_some() {
        return (
            StatusCode::CONFLICT,
            Json(json!({ "ok": false, "error": "Recording is already active." })),
        );
    }

    let target = match parse_record_target(&req) {
        Ok(t) => t,
        Err(e) => {
            return (
                StatusCode::BAD_REQUEST,
                Json(json!({ "ok": false, "error": e })),
            );
        }
    };
    let out_path = match resolve_output_path(req.output_path.as_deref()) {
        Ok(p) => p,
        Err(e) => {
            return (
                StatusCode::BAD_REQUEST,
                Json(json!({ "ok": false, "error": e })),
            );
        }
    };

    let fps = req.fps.unwrap_or(60).clamp(15, 120);
    let quality = req.quality.unwrap_or(22).clamp(14, 40);
    let codec = match req
        .codec
        .as_deref()
        .map(str::trim)
        .map(str::to_ascii_lowercase)
        .as_deref()
    {
        Some("hevc") | Some("h265") => VideoCodec::Hevc,
        _ => VideoCodec::H264,
    };
    let want_out = req.audio_out;
    let want_mic = req.audio_mic;

    let setup_res = tokio::task::spawn_blocking(move || -> Result<ActiveRecording, String> {
        let mut session = ScreencopySession::open(target)?;
        let (raw_w, raw_h) = session.dimensions();
        if raw_w < 16 || raw_h < 16 {
            return Err(format!("Invalid capture dimensions ({raw_w}x{raw_h})."));
        }

        let mut sys_pair = if want_out {
            PwCaptureStream::open_sync("nova-rec-out", 48_000, 2, None, true, 1024).ok()
        } else {
            None
        };
        let mut mic_pair = if want_mic {
            PwCaptureStream::open_sync("nova-rec-mic", 48_000, 1, None, false, 1024).ok()
        } else {
            None
        };
        let has_out = sys_pair.is_some();
        let has_mic = mic_pair.is_some();
        let enable_audio = has_out || has_mic;

        let enc_cfg = VaapiEncoderConfig {
            output_path: out_path.clone(),
            vaapi_device: None,
            width: raw_w,
            height: raw_h,
            fps,
            codec,
            quality,
            enable_audio,
        };
        let encoder = Arc::new(VaapiEncoder::open(&enc_cfg)?);
        let used_hw = encoder.used_hw();
        let enc_w = encoder.width();
        let enc_h = encoder.height();

        let stop_flag = Arc::new(AtomicBool::new(false));
        let frames = Arc::new(AtomicU64::new(0));
        let started_at = Instant::now();

        let v_stop = Arc::clone(&stop_flag);
        let v_frames = Arc::clone(&frames);
        let v_enc = Arc::clone(&encoder);
        let frame_interval = Duration::from_micros((1_000_000 / u64::from(fps)).max(1));

        let video_thread = thread::Builder::new()
            .name("nova-rec-video".to_string())
            .spawn(move || {
                let mut next_tick = started_at;
                while !v_stop.load(Ordering::SeqCst) {
                    let pts_us = started_at.elapsed().as_micros() as i64;
                    let push_res = session.capture_next_frame(|data, w, h, stride, fmt, y_inv| {
                        v_enc.push_video(data, w, h, stride, fmt, y_inv, pts_us)
                    });
                    if push_res.is_ok() {
                        v_frames.fetch_add(1, Ordering::Relaxed);
                    } else if v_stop.load(Ordering::SeqCst) {
                        break;
                    }
                    next_tick += frame_interval;
                    let now = Instant::now();
                    if next_tick > now {
                        thread::sleep(next_tick - now);
                    } else {
                        next_tick = now;
                    }
                }
            })
            .map_err(|e| format!("Failed spawning video recorder thread: {e}"))?;

        let mut sys_cap_handle = None;
        let mut mic_cap_handle = None;
        let mut audio_thread = None;
        let mut mic_thread = None;

        if has_out && has_mic {
            let (s_cap, mut s_reader) = sys_pair.take().unwrap();
            let (m_cap, mut m_reader) = mic_pair.take().unwrap();
            sys_cap_handle = Some(s_cap);
            mic_cap_handle = Some(m_cap);

            let mic_ring: Arc<Mutex<VecDeque<i16>>> =
                Arc::new(Mutex::new(VecDeque::with_capacity(48_000)));
            let m_ring_writer = Arc::clone(&mic_ring);
            let m_stop = Arc::clone(&stop_flag);
            mic_thread = Some(
                thread::Builder::new()
                    .name("nova-rec-mic".to_string())
                    .spawn(move || {
                        let mut buf = vec![0u8; 2048 * 2];
                        while !m_stop.load(Ordering::SeqCst) {
                            match m_reader.read(&mut buf) {
                                Ok(0) | Err(_) => break,
                                Ok(n) => {
                                    let (pairs, _) = buf[..n].as_chunks::<2>();
                                    if let Ok(mut q) = m_ring_writer.lock() {
                                        for &p in pairs {
                                            if q.len() >= 48_000 * 2 {
                                                q.pop_front();
                                            }
                                            q.push_back(i16::from_le_bytes(p));
                                        }
                                    }
                                }
                            }
                        }
                    })
                    .map_err(|e| format!("Failed spawning mic thread: {e}"))?,
            );

            let a_stop = Arc::clone(&stop_flag);
            let a_enc = Arc::clone(&encoder);
            audio_thread = Some(
                thread::Builder::new()
                    .name("nova-rec-audio".to_string())
                    .spawn(move || {
                        let mut buf = vec![0u8; 1024 * 4];
                        let mut mixed = Vec::with_capacity(1024 * 2);
                        while !a_stop.load(Ordering::SeqCst) {
                            match s_reader.read(&mut buf) {
                                Ok(0) | Err(_) => break,
                                Ok(n) => {
                                    let frames_n = n / 4;
                                    if frames_n == 0 {
                                        continue;
                                    }
                                    mixed.clear();
                                    let (quads, _) = buf[..frames_n * 4].as_chunks::<4>();
                                    let mut q = mic_ring.lock().ok();
                                    for &quad in quads {
                                        let sl = i16::from_le_bytes([quad[0], quad[1]]);
                                        let sr = i16::from_le_bytes([quad[2], quad[3]]);
                                        let m =
                                            q.as_mut().and_then(|dq| dq.pop_front()).unwrap_or(0);
                                        mixed.push(sl.saturating_add(m));
                                        mixed.push(sr.saturating_add(m));
                                    }
                                    drop(q);
                                    let _ = a_enc.push_audio_s16(&mixed);
                                }
                            }
                        }
                    })
                    .map_err(|e| format!("Failed spawning audio thread: {e}"))?,
            );
        } else if has_out {
            let (s_cap, mut s_reader) = sys_pair.take().unwrap();
            sys_cap_handle = Some(s_cap);
            let a_stop = Arc::clone(&stop_flag);
            let a_enc = Arc::clone(&encoder);
            audio_thread = Some(
                thread::Builder::new()
                    .name("nova-rec-audio".to_string())
                    .spawn(move || {
                        let mut buf = vec![0u8; 1024 * 4];
                        let mut pcm = Vec::with_capacity(1024 * 2);
                        while !a_stop.load(Ordering::SeqCst) {
                            match s_reader.read(&mut buf) {
                                Ok(0) | Err(_) => break,
                                Ok(n) => {
                                    let (pairs, _) = buf[..n].as_chunks::<2>();
                                    pcm.clear();
                                    for &p in pairs {
                                        pcm.push(i16::from_le_bytes(p));
                                    }
                                    let _ = a_enc.push_audio_s16(&pcm);
                                }
                            }
                        }
                    })
                    .map_err(|e| format!("Failed spawning audio thread: {e}"))?,
            );
        } else if has_mic {
            let (m_cap, mut m_reader) = mic_pair.take().unwrap();
            mic_cap_handle = Some(m_cap);
            let a_stop = Arc::clone(&stop_flag);
            let a_enc = Arc::clone(&encoder);
            audio_thread = Some(
                thread::Builder::new()
                    .name("nova-rec-audio".to_string())
                    .spawn(move || {
                        let mut buf = vec![0u8; 1024 * 2];
                        let mut stereo = Vec::with_capacity(1024 * 2);
                        while !a_stop.load(Ordering::SeqCst) {
                            match m_reader.read(&mut buf) {
                                Ok(0) | Err(_) => break,
                                Ok(n) => {
                                    let (pairs, _) = buf[..n].as_chunks::<2>();
                                    stereo.clear();
                                    for &p in pairs {
                                        let s = i16::from_le_bytes(p);
                                        stereo.push(s);
                                        stereo.push(s);
                                    }
                                    let _ = a_enc.push_audio_s16(&stereo);
                                }
                            }
                        }
                    })
                    .map_err(|e| format!("Failed spawning mic audio thread: {e}"))?,
            );
        }

        Ok(ActiveRecording {
            path: out_path,
            width: enc_w,
            height: enc_h,
            fps,
            codec,
            used_hw,
            audio_out: has_out,
            audio_mic: has_mic,
            started_at,
            frames,
            stop_flag,
            encoder: Some(encoder),
            sys_cap: sys_cap_handle,
            mic_cap: mic_cap_handle,
            video_thread: Some(video_thread),
            audio_thread,
            mic_thread,
        })
    })
    .await;

    match setup_res {
        Ok(Ok(active)) => {
            let snap = active.status_json();
            let conflict = {
                let mut slot = crate::lock_unpoisoned(recorder_slot());
                if slot.is_some() {
                    Some(active)
                } else {
                    *slot = Some(active);
                    None
                }
            };
            if let Some(dup) = conflict {
                let _ = tokio::task::spawn_blocking(move || dup.finalize()).await;
                return (
                    StatusCode::CONFLICT,
                    Json(json!({ "ok": false, "error": "Recording is already active." })),
                );
            }
            let mut ev = snap.clone();
            ev["type"] = json!("recording_state");
            ev["event"] = json!("started");
            let _ = core.events_tx.send(ev);
            (StatusCode::OK, Json(snap))
        }
        Ok(Err(err)) => (
            StatusCode::INTERNAL_SERVER_ERROR,
            Json(json!({ "ok": false, "error": err })),
        ),
        Err(err) => (
            StatusCode::INTERNAL_SERVER_ERROR,
            Json(json!({ "ok": false, "error": err.to_string() })),
        ),
    }
}

pub(super) async fn api_record_stop(State(core): State<AppCore>) -> impl IntoResponse {
    let active = crate::lock_unpoisoned(recorder_slot()).take();
    let Some(rec) = active else {
        return (StatusCode::OK, Json(idle_status_json()));
    };

    match tokio::task::spawn_blocking(move || rec.finalize()).await {
        Ok(Ok(summary)) => {
            let mut ev = summary.clone();
            ev["type"] = json!("recording_state");
            ev["event"] = json!("stopped");
            let _ = core.events_tx.send(ev);
            (StatusCode::OK, Json(summary))
        }
        Ok(Err(err)) => (
            StatusCode::INTERNAL_SERVER_ERROR,
            Json(json!({ "ok": false, "error": err })),
        ),
        Err(err) => (
            StatusCode::INTERNAL_SERVER_ERROR,
            Json(json!({ "ok": false, "error": err.to_string() })),
        ),
    }
}
