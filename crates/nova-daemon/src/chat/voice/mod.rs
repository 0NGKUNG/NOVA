pub use nova_voice::audio_io;
pub mod commands;
pub mod gemini_audio;
pub mod live;
pub mod live_tools;
pub use nova_voice::modes;

pub use commands::*;
pub use gemini_audio::*;
pub use live::*;
pub use live_tools::*;
pub use nova_voice::audio_io::*;
pub use nova_voice::modes::*;

use crate::state::AppCore;
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::path::{Path, PathBuf};
use std::process::Child;
use std::sync::{Mutex, OnceLock};
use std::time::{Duration, Instant};

#[derive(Debug, Clone, Copy, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "snake_case")]
pub enum VoiceStateKind {
    Idle,
    Recording,
    Transcribing,
    Summarizing,
    Speaking,
    LiveTalk,
    LiveTranslate,
}

struct VoiceRuntime {
    state: VoiceStateKind,
    active_mode_id: String,
    recording_mode_id: Option<String>,
    recording_title: Option<String>,
    recording_path: Option<PathBuf>,
    recording_started_at: Option<Instant>,
    recording_dispatch_command: bool,
    recording_diarize: bool,
    active_job_id: Option<String>,
    last_transcript: Option<String>,
    last_summary: Option<String>,
    last_note_path: Option<String>,
    last_tts_path: Option<String>,
    last_error: Option<String>,
    auto_speak: bool,
    mic_auto_unmuted: bool,
    recorder_child: Option<Child>,
    recording_writer: Option<std::thread::JoinHandle<()>>,
    player_child: Option<Child>,
    live_handle: Option<LiveSessionHandle>,
    prev_live_abort: Option<tokio::task::AbortHandle>,
}

impl Default for VoiceRuntime {
    fn default() -> Self {
        Self {
            state: VoiceStateKind::Idle,
            active_mode_id: "note-record".to_string(),
            recording_mode_id: None,
            recording_title: None,
            recording_path: None,
            recording_started_at: None,
            recording_dispatch_command: false,
            recording_diarize: false,
            active_job_id: None,
            last_transcript: None,
            last_summary: None,
            last_note_path: None,
            last_tts_path: None,
            last_error: None,
            auto_speak: false,
            mic_auto_unmuted: false,
            recorder_child: None,
            recording_writer: None,
            player_child: None,
            live_handle: None,
            prev_live_abort: None,
        }
    }
}

fn runtime() -> &'static Mutex<VoiceRuntime> {
    static RT: OnceLock<Mutex<VoiceRuntime>> = OnceLock::new();
    RT.get_or_init(|| Mutex::new(VoiceRuntime::default()))
}

fn emit_voice_state(core: &AppCore) {
    let status = get_voice_status();
    let _ = core.events_tx.send(json!({
        "type": "voice_state",
        "status": status,
    }));
}

fn reap_finished_player(rt: &mut VoiceRuntime) {
    if let Some(child) = rt.player_child.as_mut() {
        if let Ok(Some(_)) = child.try_wait() {
            rt.player_child = None;
            if rt.state == VoiceStateKind::Speaking {
                rt.state = VoiceStateKind::Idle;
            }
        }
    }
}

pub fn get_voice_status() -> Value {
    let mut rt = crate::lock_unpoisoned(runtime());
    reap_finished_player(&mut rt);
    let recording_elapsed_secs = rt
        .recording_started_at
        .map(|t| (t.elapsed().as_secs_f64() * 10.0).round() / 10.0);
    json!({
        "state": rt.state,
        "activeModeId": rt.active_mode_id,
        "recordingModeId": rt.recording_mode_id,
        "recordingTitle": rt.recording_title,
        "recordingPath": rt.recording_path.as_ref().map(|p| p.to_string_lossy().to_string()),
        "recordingElapsedSecs": recording_elapsed_secs,
        "activeJobId": rt.active_job_id,
        "autoSpeak": rt.auto_speak,
        "micAutoUnmuted": rt.mic_auto_unmuted,
        "liveSessionId": rt.live_handle.as_ref().map(|h| h.session_id.clone()),
        "liveModeId": rt.live_handle.as_ref().map(|h| h.mode_id.clone()),
        "lastTranscript": rt.last_transcript,
        "lastSummary": rt.last_summary,
        "lastNotePath": rt.last_note_path,
        "lastTtsPath": rt.last_tts_path,
        "lastError": rt.last_error,
        "audioTools": detect_audio_tools(),
    })
}

pub fn set_active_voice_mode(core: &AppCore, mode_id: &str) -> Result<VoiceModePreset, String> {
    let mode =
        find_voice_mode(mode_id).ok_or_else(|| format!("Unknown voice mode '{mode_id}'."))?;
    {
        let mut rt = crate::lock_unpoisoned(runtime());
        rt.active_mode_id = mode.id.clone();
        rt.last_error = None;
    }
    emit_voice_state(core);
    Ok(mode)
}

pub fn set_auto_speak(core: &AppCore, enabled: bool) -> Value {
    {
        let mut rt = crate::lock_unpoisoned(runtime());
        rt.auto_speak = enabled;
    }
    emit_voice_state(core);
    get_voice_status()
}

/// Resolves a voice mode's system prompt if `persona_id` matches a built-in or custom voice mode.
pub fn resolve_voice_mode_prompt(persona_id: &str) -> Option<String> {
    find_voice_mode(persona_id)
        .map(|m| m.system_prompt)
        .filter(|s| !s.trim().is_empty())
}

#[derive(Debug, Clone, Deserialize, Default)]
#[serde(rename_all = "camelCase")]
pub struct VoiceRecordStartRequest {
    #[serde(default)]
    pub mode_id: Option<String>,
    #[serde(default)]
    pub title: Option<String>,
    #[serde(default)]
    pub dispatch_command: bool,
    #[serde(default)]
    pub diarize: Option<bool>,
}

#[derive(Debug, Clone, Deserialize, Default)]
#[serde(rename_all = "camelCase")]
pub struct VoiceRecordStopRequest {
    #[serde(default)]
    pub mode_id: Option<String>,
    #[serde(default)]
    pub title: Option<String>,
    #[serde(default)]
    pub instructions: Option<String>,
    #[serde(default)]
    pub speak: Option<bool>,
    #[serde(default)]
    pub wait: bool,
    #[serde(default)]
    pub dispatch_command: Option<bool>,
}

#[derive(Debug, Clone, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct VoiceProcessFileRequest {
    pub audio_path: String,
    #[serde(default)]
    pub mode_id: Option<String>,
    #[serde(default)]
    pub title: Option<String>,
    #[serde(default)]
    pub instructions: Option<String>,
    #[serde(default)]
    pub speak: Option<bool>,
    #[serde(default)]
    pub wait: bool,
}

#[derive(Debug, Clone, Deserialize, Default)]
#[serde(rename_all = "camelCase")]
pub struct TtsRequest {
    #[serde(default)]
    pub text: Option<String>,
    #[serde(default)]
    pub model: Option<String>,
    #[serde(default)]
    pub voice: Option<String>,
    #[serde(default)]
    pub style: Option<String>,
    #[serde(default = "default_true_flag")]
    pub play: bool,
    #[serde(default)]
    pub return_base64: bool,
}

fn default_true_flag() -> bool {
    true
}

#[derive(Debug, Clone, Deserialize, Default)]
#[serde(rename_all = "camelCase")]
pub struct LiveStartRequest {
    #[serde(default)]
    pub mode_id: Option<String>,
    #[serde(default)]
    pub topic: Option<String>,
    #[serde(default)]
    pub target_language_code: Option<String>,
    #[serde(default)]
    pub voice: Option<String>,
}

fn write_wav_header_placeholder(
    file: &mut std::fs::File,
    sample_rate: u32,
    channels: u16,
    bits: u16,
) -> std::io::Result<()> {
    use std::io::Write;
    let byte_rate = sample_rate * channels as u32 * (bits as u32 / 8);
    let block_align = channels * (bits / 8);
    let mut hdr = [0u8; 44];
    hdr[0..4].copy_from_slice(b"RIFF");
    hdr[4..8].copy_from_slice(&36u32.to_le_bytes());
    hdr[8..12].copy_from_slice(b"WAVE");
    hdr[12..16].copy_from_slice(b"fmt ");
    hdr[16..20].copy_from_slice(&16u32.to_le_bytes());
    hdr[20..22].copy_from_slice(&1u16.to_le_bytes()); // PCM
    hdr[22..24].copy_from_slice(&channels.to_le_bytes());
    hdr[24..28].copy_from_slice(&sample_rate.to_le_bytes());
    hdr[28..32].copy_from_slice(&byte_rate.to_le_bytes());
    hdr[32..34].copy_from_slice(&block_align.to_le_bytes());
    hdr[34..36].copy_from_slice(&bits.to_le_bytes());
    hdr[36..40].copy_from_slice(b"data");
    hdr[40..44].copy_from_slice(&0u32.to_le_bytes());
    file.write_all(&hdr)
}

fn spawn_pcm_wav_tee(
    mut stdout: std::process::ChildStdout,
    out_path: PathBuf,
    core: AppCore,
) -> std::thread::JoinHandle<()> {
    std::thread::spawn(move || {
        use std::io::{Read, Seek, SeekFrom, Write};
        if let Some(parent) = out_path.parent() {
            let _ = std::fs::create_dir_all(parent);
        }
        let Ok(mut file) = std::fs::File::create(&out_path) else {
            return;
        };
        let _ = write_wav_header_placeholder(&mut file, 16000, 1, 16);

        let mut buf = [0u8; 640]; // 20 ms at 16 kHz s16le mono
        let mut vis_accum = Vec::<u8>::with_capacity(1280);
        let mut data_bytes: u64 = 0;
        let mut active_sent = false;
        let mut last_emit = Instant::now() - Duration::from_millis(50);

        loop {
            match stdout.read(&mut buf) {
                Ok(0) | Err(_) => break,
                Ok(n) => {
                    let chunk = &buf[..n];
                    if file.write_all(chunk).is_ok() {
                        data_bytes = data_bytes.saturating_add(n as u64);
                    }
                    vis_accum.extend_from_slice(chunk);
                    while vis_accum.len() >= 640 {
                        let slice: Vec<u8> = vis_accum.drain(..640).collect();
                        if last_emit.elapsed() >= Duration::from_millis(18) {
                            let bands = compute_pcm16_bands(&slice, 16000.0);
                            let peak = bands.iter().copied().max().unwrap_or(0) as f32 / 1000.0;
                            if peak > 0.0 || active_sent {
                                active_sent = peak > 0.0;
                                let _ = core.events_tx.send(json!({
                                    "type": "voice_live",
                                    "event": "level",
                                    "speaker": "recording",
                                    "level": peak,
                                    "bands": bands,
                                }));
                            }
                            last_emit = Instant::now();
                        }
                    }
                }
            }
        }

        let data_u32 = data_bytes.min(u32::MAX as u64 - 36) as u32;
        if file.seek(SeekFrom::Start(4)).is_ok() {
            let _ = file.write_all(&data_u32.saturating_add(36).to_le_bytes());
        }
        if file.seek(SeekFrom::Start(40)).is_ok() {
            let _ = file.write_all(&data_u32.to_le_bytes());
        }
        let _ = file.flush();

        let zeros = [0u16; LIVE_BAND_COUNT];
        let _ = core.events_tx.send(json!({
            "type": "voice_live",
            "event": "level",
            "speaker": "idle",
            "level": 0.0,
            "bands": zeros,
        }));
    })
}

pub fn start_recording(core: &AppCore, req: VoiceRecordStartRequest) -> Result<Value, String> {
    start_recording_inner(core, req, None)
}

fn start_recording_inner(
    core: &AppCore,
    req: VoiceRecordStartRequest,
    inherited_mic_auto_unmuted: Option<bool>,
) -> Result<Value, String> {
    let resolved_mode_id = {
        let rt = crate::lock_unpoisoned(runtime());
        req.mode_id
            .as_deref()
            .filter(|s| !s.trim().is_empty())
            .unwrap_or(&rt.active_mode_id)
            .to_string()
    };
    let mode = find_voice_mode(&resolved_mode_id)
        .ok_or_else(|| format!("Unknown voice mode '{resolved_mode_id}'."))?;
    if matches!(
        mode.kind,
        VoiceModeKind::LiveTalk | VoiceModeKind::LiveTranslate
    ) {
        return Err(format!(
            "Mode '{}' is a live talk session. Use /api/chat/live/start (or command '{}').",
            mode.id, mode.id
        ));
    }

    // Fail fast if Gemini key is missing so users don't record an hour with no key.
    let _ = require_gemini_api_key()?;

    let stamp = chrono::Local::now().format("%Y%m%d-%H%M%S");
    let path = recordings_dir().join(format!("{stamp}-{}.wav", mode.id));

    {
        let mut rt = crate::lock_unpoisoned(runtime());
        reap_finished_player(&mut rt);
        if rt.recorder_child.is_some() {
            return Err(
                "Already recording. Stop or cancel the current recording first.".to_string(),
            );
        }
        if rt.live_handle.is_some() {
            return Err("A live talk session is active. Stop it before recording.".to_string());
        }
    }

    let auto_unmuted = match inherited_mic_auto_unmuted {
        Some(flag) => flag,
        None => auto_unmute_mic_for_session(),
    };
    let mut child = match spawn_sync_pcm_recorder() {
        Ok(c) => c,
        Err(e) => {
            restore_mic_if_auto_unmuted(auto_unmuted);
            return Err(e);
        }
    };
    let writer = child
        .stdout
        .take()
        .map(|stdout| spawn_pcm_wav_tee(stdout, path.clone(), core.clone()));

    {
        let mut rt = crate::lock_unpoisoned(runtime());
        rt.state = VoiceStateKind::Recording;
        rt.active_mode_id = mode.id.clone();
        rt.recording_mode_id = Some(mode.id.clone());
        rt.recording_title = req
            .title
            .map(|s| s.trim().to_string())
            .filter(|s| !s.is_empty());
        rt.recording_path = Some(path.clone());
        rt.recording_started_at = Some(Instant::now());
        rt.recording_dispatch_command = req.dispatch_command;
        rt.recording_diarize = req.diarize.unwrap_or(mode.diarization);
        rt.mic_auto_unmuted = auto_unmuted;
        rt.recorder_child = Some(child);
        rt.recording_writer = writer;
        rt.last_error = None;
    }

    emit_voice_state(core);
    Ok(json!({
        "ok": true,
        "state": "recording",
        "modeId": mode.id,
        "modeName": mode.name,
        "status": get_voice_status(),
    }))
}

pub fn cancel_active(core: &AppCore) -> Value {
    let mut cancelled = Vec::new();
    let (rec_child, rec_writer, rec_path, play_child, live_tx, mic_restore) = {
        let mut rt = crate::lock_unpoisoned(runtime());
        let rec = rt.recorder_child.take();
        let writer = rt.recording_writer.take();
        let path = rt.recording_path.take();
        rt.recording_mode_id = None;
        rt.recording_title = None;
        rt.recording_started_at = None;
        rt.recording_dispatch_command = false;
        rt.recording_diarize = false;
        let play = rt.player_child.take();
        let live = rt.live_handle.take().map(|h| h.tx);
        let mic = std::mem::take(&mut rt.mic_auto_unmuted);
        rt.state = VoiceStateKind::Idle;
        (rec, writer, path, play, live, mic)
    };

    if rec_child.is_some() {
        cancelled.push("recording");
    }
    if play_child.is_some() {
        cancelled.push("tts");
    }
    if let Some(tx) = live_tx {
        let _ = tx.try_send(LiveControlMsg::Stop);
        cancelled.push("live");
    }
    let cleanup = move || {
        if let Some(mut c) = rec_child {
            stop_process_gracefully(&mut c);
            if let Some(w) = rec_writer {
                let _ = w.join();
            }
            if let Some(p) = rec_path {
                let _ = std::fs::remove_file(p);
            }
        }
        if let Some(mut p) = play_child {
            let _ = p.kill();
            let _ = p.wait();
        }
        restore_mic_if_auto_unmuted(mic_restore);
    };
    if let Ok(handle) = tokio::runtime::Handle::try_current() {
        handle.spawn_blocking(cleanup);
    } else {
        cleanup();
    }

    emit_voice_state(core);
    json!({
        "ok": true,
        "cancelled": cancelled,
        "status": get_voice_status(),
    })
}

pub async fn stop_and_process_recording(
    core: AppCore,
    req: VoiceRecordStopRequest,
) -> Result<Value, String> {
    let (
        mut child,
        rec_writer,
        wav_path,
        mode_id,
        rec_title,
        rec_dispatch,
        rec_diarize,
        auto_speak,
        mic_restore,
    ) = {
        let mut rt = crate::lock_unpoisoned(runtime());
        let Some(c) = rt.recorder_child.take() else {
            return Err("No active recording to stop.".to_string());
        };
        let writer = rt.recording_writer.take();
        let path = rt
            .recording_path
            .take()
            .ok_or_else(|| "Recording path missing.".to_string())?;
        let mode = req
            .mode_id
            .clone()
            .filter(|s| !s.trim().is_empty())
            .or_else(|| rt.recording_mode_id.take())
            .unwrap_or_else(|| rt.active_mode_id.clone());
        rt.recording_mode_id = None;
        let title = req
            .title
            .clone()
            .filter(|s| !s.trim().is_empty())
            .or_else(|| rt.recording_title.take());
        let dispatch = req
            .dispatch_command
            .unwrap_or(rt.recording_dispatch_command);
        let diarize = std::mem::take(&mut rt.recording_diarize);
        rt.recording_dispatch_command = false;
        rt.recording_started_at = None;
        let mic = std::mem::take(&mut rt.mic_auto_unmuted);
        rt.state = VoiceStateKind::Transcribing;
        (
            c,
            writer,
            path,
            mode,
            title,
            dispatch,
            diarize,
            rt.auto_speak,
            mic,
        )
    };

    tokio::task::spawn_blocking(move || {
        stop_process_gracefully(&mut child);
        if let Some(w) = rec_writer {
            let _ = w.join();
        }
        restore_mic_if_auto_unmuted(mic_restore);
    })
    .await
    .map_err(|e| format!("Failed waiting for recorder stop: {e}"))?;

    let mut mode =
        find_voice_mode(&mode_id).ok_or_else(|| format!("Unknown voice mode '{mode_id}'."))?;
    if rec_diarize {
        mode.diarization = true;
        mode.transcription_mode = "verbatim".to_string();
    }
    let job_id = format!("voicejob-{}", uuid::Uuid::new_v4().simple());
    {
        let mut rt = crate::lock_unpoisoned(runtime());
        rt.active_job_id = Some(job_id.clone());
        rt.last_error = None;
    }
    emit_voice_state(&core);

    let speak = req.speak.unwrap_or(mode.auto_speak || auto_speak);
    let instructions = req.instructions.clone();
    let core_bg = core.clone();
    let job_id_bg = job_id.clone();

    if req.wait {
        let out = run_audio_pipeline(
            core_bg,
            job_id_bg,
            wav_path,
            mode,
            rec_title,
            instructions,
            speak,
            rec_dispatch,
        )
        .await;
        match out {
            Ok(v) => Ok(v),
            Err(e) => Err(e),
        }
    } else {
        tokio::spawn(async move {
            let _ = run_audio_pipeline(
                core_bg,
                job_id_bg,
                wav_path,
                mode,
                rec_title,
                instructions,
                speak,
                rec_dispatch,
            )
            .await;
        });
        Ok(json!({
            "ok": true,
            "jobId": job_id,
            "state": "transcribing",
            "modeId": mode_id,
            "status": get_voice_status(),
        }))
    }
}

pub async fn process_audio_file(
    core: AppCore,
    req: VoiceProcessFileRequest,
) -> Result<Value, String> {
    let raw_path = req.audio_path.trim();
    if raw_path.is_empty() {
        return Err("audioPath is required.".to_string());
    }
    let path = PathBuf::from(raw_path);
    if !path.is_file() {
        return Err(format!("Audio file not found: {}", path.display()));
    }
    let mode_id = {
        let rt = crate::lock_unpoisoned(runtime());
        req.mode_id
            .as_deref()
            .filter(|s| !s.trim().is_empty())
            .unwrap_or(&rt.active_mode_id)
            .to_string()
    };
    let mode =
        find_voice_mode(&mode_id).ok_or_else(|| format!("Unknown voice mode '{mode_id}'."))?;
    let _ = require_gemini_api_key()?;

    let job_id = format!("voicejob-{}", uuid::Uuid::new_v4().simple());
    let auto_speak = {
        let mut rt = crate::lock_unpoisoned(runtime());
        rt.state = VoiceStateKind::Transcribing;
        rt.active_job_id = Some(job_id.clone());
        rt.last_error = None;
        rt.auto_speak
    };
    emit_voice_state(&core);

    let speak = req.speak.unwrap_or(mode.auto_speak || auto_speak);
    if req.wait {
        run_audio_pipeline(
            core,
            job_id,
            path,
            mode,
            req.title,
            req.instructions,
            speak,
            false,
        )
        .await
    } else {
        let core_bg = core.clone();
        let job_id_bg = job_id.clone();
        tokio::spawn(async move {
            let _ = run_audio_pipeline(
                core_bg,
                job_id_bg,
                path,
                mode,
                req.title,
                req.instructions,
                speak,
                false,
            )
            .await;
        });
        Ok(json!({
            "ok": true,
            "jobId": job_id,
            "state": "transcribing",
            "modeId": mode_id,
            "status": get_voice_status(),
        }))
    }
}

#[allow(clippy::too_many_arguments)]
async fn run_audio_pipeline(
    core: AppCore,
    job_id: String,
    source_path: PathBuf,
    mode: VoiceModePreset,
    custom_title: Option<String>,
    instructions: Option<String>,
    speak_output: bool,
    dispatch_as_command: bool,
) -> Result<Value, String> {
    let outcome = run_audio_pipeline_inner(
        &core,
        &job_id,
        &source_path,
        &mode,
        custom_title.as_deref(),
        instructions.as_deref(),
        speak_output,
        dispatch_as_command,
    )
    .await;

    match outcome {
        Ok(val) => {
            {
                let mut rt = crate::lock_unpoisoned(runtime());
                if rt.active_job_id.as_deref() == Some(&job_id) {
                    rt.active_job_id = None;
                }
                if rt.state != VoiceStateKind::Speaking
                    && rt.recorder_child.is_none()
                    && rt.live_handle.is_none()
                {
                    rt.state = VoiceStateKind::Idle;
                }
            }
            emit_voice_state(&core);
            Ok(val)
        }
        Err(err) => {
            {
                let mut rt = crate::lock_unpoisoned(runtime());
                if rt.active_job_id.as_deref() == Some(&job_id) {
                    rt.active_job_id = None;
                }
                rt.last_error = Some(err.clone());
                if rt.recorder_child.is_none() && rt.live_handle.is_none() {
                    rt.state = VoiceStateKind::Idle;
                }
            }
            let _ = core.events_tx.send(json!({
                "type": "voice_job",
                "event": "error",
                "jobId": job_id,
                "modeId": mode.id,
                "error": err,
            }));
            emit_voice_state(&core);
            Err(err)
        }
    }
}

#[allow(clippy::too_many_arguments)]
async fn run_audio_pipeline_inner(
    core: &AppCore,
    job_id: &str,
    source_path: &Path,
    mode: &VoiceModePreset,
    custom_title: Option<&str>,
    instructions: Option<&str>,
    speak_output: bool,
    dispatch_as_command: bool,
) -> Result<Value, String> {
    let candidates = gemini_api_key_candidates()?;
    let client = reqwest::Client::builder()
        .timeout(Duration::from_secs(300))
        .build()
        .map_err(|e| format!("HTTP client error: {e}"))?;

    let source_path_prep = source_path.to_path_buf();
    let (duration_secs, src_len, upload_path, compressed_tmp) =
        tokio::task::spawn_blocking(move || {
            let duration_secs = probe_audio_duration_secs(&source_path_prep);
            let src_len = std::fs::metadata(&source_path_prep)
                .map(|m| m.len())
                .unwrap_or(0);
            let mut compressed_tmp = None;
            let upload_path = if src_len > 8 * 1024 * 1024
                && source_path_prep
                    .extension()
                    .and_then(|e| e.to_str())
                    .is_some_and(|e| e.eq_ignore_ascii_case("wav"))
                && detect_audio_tools().ffmpeg
            {
                let mp3 = source_path_prep.with_extension("mp3");
                match compress_audio_to_mp3(&source_path_prep, &mp3) {
                    Ok(p) => {
                        compressed_tmp = Some(p.clone());
                        p
                    }
                    Err(_) => source_path_prep.clone(),
                }
            } else {
                source_path_prep.clone()
            };
            (duration_secs, src_len, upload_path, compressed_tmp)
        })
        .await
        .map_err(|e| format!("Audio preparation task failed: {e}"))?;
    if src_len == 0 {
        return Err("Recording is empty (0 bytes). Check your microphone input.".to_string());
    }

    // Compress large WAVs into 48 kbps mono MP3 before upload to save bandwidth & upload time.
    let mut temp_files = Vec::<PathBuf>::new();
    let mut temp_dirs = Vec::<PathBuf>::new();
    if let Some(p) = compressed_tmp {
        temp_files.push(p);
    }
    let mime = mime_type_for_audio_path(&upload_path);

    let transcript = if mode.diarization
        && duration_secs
            .map(|d| d > DIARIZATION_CHUNK_SECS as f64)
            .unwrap_or(false)
    {
        let chunk_dir = recordings_dir().join(format!("chunks-{job_id}"));
        temp_dirs.push(chunk_dir.clone());
        let upload_for_split = upload_path.clone();
        let chunk_dir_for_split = chunk_dir.clone();
        let chunks = tokio::task::spawn_blocking(move || {
            split_audio_into_chunks(
                &upload_for_split,
                DIARIZATION_CHUNK_SECS,
                &chunk_dir_for_split,
            )
        })
        .await
        .map_err(|e| format!("Audio split task failed: {e}"))??;
        let mut combined = Vec::new();
        for (idx, chunk) in chunks.iter().enumerate() {
            let chunk_for_probe = chunk.clone();
            let chunk_dur =
                tokio::task::spawn_blocking(move || probe_audio_duration_secs(&chunk_for_probe))
                    .await
                    .unwrap_or(None);
            let start_mark = format_duration_mmss((idx as u64 * DIARIZATION_CHUNK_SECS) as f64);
            let mut part_res = Err("No usable Gemini API key.".to_string());
            for (ci, (tier, api_key)) in candidates.iter().enumerate() {
                let has_fb = ci + 1 < candidates.len();
                match transcribe_audio_file(
                    &client,
                    api_key,
                    chunk,
                    mime_type_for_audio_path(chunk),
                    "verbatim",
                    true,
                    &mode.language_codes,
                    &mode.custom_vocabulary,
                    None,
                    chunk_dur,
                )
                .await
                {
                    Ok(t) => {
                        crate::chat::pool::mark_gemini_key_used(api_key);
                        eprintln!("[nova-voice] transcribe chunk {} tier={tier}", idx + 1);
                        part_res = Ok(t);
                        break;
                    }
                    Err(e) if is_gemini_quota_error(&e) => {
                        crate::chat::pool::mark_gemini_key_quota_hit(api_key, &e);
                        part_res = Err(e);
                        if !has_fb {
                            break;
                        }
                        eprintln!("[nova-voice] {tier} key quota hit on transcribe chunk {}, falling back", idx + 1);
                    }
                    Err(e) => {
                        part_res = Err(e);
                        break;
                    }
                }
            }
            let part_text = part_res?;
            if !part_text.trim().is_empty() {
                combined.push(format!(
                    "### Part {} (from {start_mark})\n\n{}",
                    idx + 1,
                    part_text.trim()
                ));
            }
        }
        combined.join("\n\n")
    } else {
        let mut tr_res = Err("No usable Gemini API key.".to_string());
        for (ci, (tier, api_key)) in candidates.iter().enumerate() {
            let has_fb = ci + 1 < candidates.len();
            match transcribe_audio_file(
                &client,
                api_key,
                &upload_path,
                mime,
                &mode.transcription_mode,
                mode.diarization,
                &mode.language_codes,
                &mode.custom_vocabulary,
                None,
                duration_secs,
            )
            .await
            {
                Ok(t) => {
                    crate::chat::pool::mark_gemini_key_used(api_key);
                    eprintln!("[nova-voice] transcribe tier={tier}");
                    tr_res = Ok(t);
                    break;
                }
                Err(e) if is_gemini_quota_error(&e) => {
                    crate::chat::pool::mark_gemini_key_quota_hit(api_key, &e);
                    tr_res = Err(e);
                    if !has_fb {
                        break;
                    }
                    eprintln!("[nova-voice] {tier} key quota hit on transcribe, falling back");
                }
                Err(e) => {
                    tr_res = Err(e);
                    break;
                }
            }
        }
        tr_res?
    };

    for f in temp_files {
        let _ = std::fs::remove_file(f);
    }
    for d in temp_dirs {
        let _ = std::fs::remove_dir_all(d);
    }

    if transcript.trim().is_empty() {
        return Err("No speech was detected in the recording.".to_string());
    }

    {
        let mut rt = crate::lock_unpoisoned(runtime());
        rt.last_transcript = Some(transcript.clone());
    }

    // Optional Jarvis PTT voice command dispatch!
    if dispatch_as_command && mode.kind == VoiceModeKind::TranscribeOnly {
        let dispatched = Box::pin(execute_jarvis_command(core.clone(), &transcript, None)).await;
        return Ok(json!({
            "ok": true,
            "jobId": job_id,
            "modeId": mode.id,
            "transcript": transcript,
            "durationSecs": duration_secs,
            "dispatched": dispatched.unwrap_or_else(|e| json!({ "ok": false, "error": e })),
        }));
    }

    let summary = if mode.kind == VoiceModeKind::TranscribeAndSummarize {
        {
            let mut rt = crate::lock_unpoisoned(runtime());
            rt.state = VoiceStateKind::Summarizing;
        }
        emit_voice_state(core);

        let sum_model = mode
            .summary_model
            .as_deref()
            .filter(|s| !s.trim().is_empty())
            .unwrap_or(DEFAULT_SUMMARY_MODEL);
        let mut sum_res = Err("No usable Gemini API key.".to_string());
        for (ci, (tier, api_key)) in candidates.iter().enumerate() {
            let has_fb = ci + 1 < candidates.len();
            match summarize_transcript_gemini(
                &client,
                api_key,
                sum_model,
                &mode.system_prompt,
                &transcript,
                instructions,
            )
            .await
            {
                Ok(t) => {
                    crate::chat::pool::mark_gemini_key_used(api_key);
                    eprintln!("[nova-voice] summarize tier={tier}");
                    sum_res = Ok(t);
                    break;
                }
                Err(e) if is_gemini_quota_error(&e) => {
                    crate::chat::pool::mark_gemini_key_quota_hit(api_key, &e);
                    sum_res = Err(e);
                    if !has_fb {
                        break;
                    }
                    eprintln!("[nova-voice] {tier} key quota hit on summarize, falling back");
                }
                Err(e) => {
                    sum_res = Err(e);
                    break;
                }
            }
        }
        let text = sum_res?;
        Some(text)
    } else {
        None
    };

    let title = custom_title
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(str::to_string)
        .unwrap_or_else(|| {
            format!(
                "{} ({})",
                mode.name,
                chrono::Local::now().format("%Y-%m-%d %H:%M")
            )
        });

    let note_mode_id = mode.id.clone();
    let note_title = title.clone();
    let note_summary = summary.clone();
    let note_transcript = transcript.clone();
    let note_source_path = source_path.to_path_buf();
    let note_path = tokio::task::spawn_blocking(move || {
        write_markdown_note(
            &note_mode_id,
            &note_title,
            duration_secs,
            note_summary.as_deref(),
            &note_transcript,
            Some(&note_source_path),
        )
    })
    .await
    .map_err(|e| format!("Note write task failed: {e}"))??;
    let note_path_str = note_path.to_string_lossy().to_string();

    {
        let mut rt = crate::lock_unpoisoned(runtime());
        if let Some(ref s) = summary {
            rt.last_summary = Some(s.clone());
        }
        rt.last_note_path = Some(note_path_str.clone());
        rt.last_error = None;
    }

    let result = json!({
        "ok": true,
        "jobId": job_id,
        "modeId": mode.id,
        "title": title,
        "durationSecs": duration_secs,
        "transcript": transcript,
        "summary": summary,
        "notePath": note_path_str,
        "audioPath": source_path.to_string_lossy().to_string(),
    });

    let _ = core.events_tx.send(json!({
        "type": "voice_job",
        "event": "done",
        "jobId": job_id,
        "modeId": mode.id,
        "title": title,
        "durationSecs": duration_secs,
        "transcript": result["transcript"],
        "summary": result["summary"],
        "notePath": result["notePath"],
    }));

    if speak_output {
        let to_speak = summary.as_deref().unwrap_or(&transcript);
        let _ = speak_text(
            core,
            TtsRequest {
                text: Some(to_speak.to_string()),
                model: None,
                voice: mode.voice.clone(),
                style: None,
                play: true,
                return_base64: false,
            },
        )
        .await;
    }

    Ok(result)
}

pub async fn speak_text(core: &AppCore, req: TtsRequest) -> Result<Value, String> {
    let text = match req.text.as_deref().map(str::trim).filter(|s| !s.is_empty()) {
        Some(t) => t.to_string(),
        None => {
            let rt = crate::lock_unpoisoned(runtime());
            rt.last_summary
                .clone()
                .or_else(|| rt.last_transcript.clone())
                .ok_or_else(|| {
                    "No text provided and no recent note/transcript to read.".to_string()
                })?
        }
    };

    let candidates = gemini_api_key_candidates()?;
    let client = reqwest::Client::builder()
        .timeout(Duration::from_secs(120))
        .build()
        .map_err(|e| format!("HTTP client error: {e}"))?;

    let mut tts_res = Err("No usable Gemini API key.".to_string());
    for (ci, (tier, api_key)) in candidates.iter().enumerate() {
        let has_fb = ci + 1 < candidates.len();
        match synthesize_speech_wav(
            &client,
            api_key,
            &text,
            req.model.as_deref(),
            req.voice.as_deref(),
            req.style.as_deref(),
        )
        .await
        {
            Ok(out) => {
                crate::chat::pool::mark_gemini_key_used(api_key);
                eprintln!("[nova-voice] tts tier={tier}");
                tts_res = Ok(out);
                break;
            }
            Err(e) if is_gemini_quota_error(&e) => {
                crate::chat::pool::mark_gemini_key_quota_hit(api_key, &e);
                tts_res = Err(e);
                if !has_fb {
                    break;
                }
                eprintln!("[nova-voice] {tier} key quota hit on tts, falling back");
            }
            Err(e) => {
                tts_res = Err(e);
                break;
            }
        }
    }
    let (mime, wav_bytes) = tts_res?;

    let stamp = chrono::Local::now().format("%Y%m%d-%H%M%S-%3f");
    let out_path = tts_dir().join(format!("tts-{stamp}.wav"));
    tokio::fs::write(&out_path, &wav_bytes)
        .await
        .map_err(|e| format!("Failed saving TTS audio: {e}"))?;
    let out_path_str = out_path.to_string_lossy().to_string();

    if req.play {
        let old_player = {
            let mut rt = crate::lock_unpoisoned(runtime());
            rt.player_child.take()
        };
        let out_path_for_play = out_path.clone();
        let child = tokio::task::spawn_blocking(move || {
            if let Some(mut old) = old_player {
                let _ = old.kill();
                let _ = old.wait();
            }
            spawn_audio_player(&out_path_for_play)
        })
        .await
        .map_err(|e| format!("Audio player task failed: {e}"))??;
        {
            let mut rt = crate::lock_unpoisoned(runtime());
            rt.player_child = Some(child);
            rt.last_tts_path = Some(out_path_str.clone());
            if rt.recorder_child.is_none() && rt.live_handle.is_none() {
                rt.state = VoiceStateKind::Speaking;
            }
            rt.last_error = None;
        }
    } else {
        let mut rt = crate::lock_unpoisoned(runtime());
        rt.last_tts_path = Some(out_path_str.clone());
        rt.last_error = None;
    }
    emit_voice_state(core);

    let mut resp = json!({
        "ok": true,
        "mimeType": mime,
        "audioPath": out_path_str,
        "bytes": wav_bytes.len(),
        "playing": req.play,
    });
    if req.return_base64 {
        use base64::Engine;
        resp["data"] = json!(base64::engine::general_purpose::STANDARD.encode(&wav_bytes));
    }
    Ok(resp)
}

pub fn stop_tts(core: &AppCore) -> bool {
    let old = {
        let mut rt = crate::lock_unpoisoned(runtime());
        let p = rt.player_child.take();
        if p.is_some() && rt.state == VoiceStateKind::Speaking {
            rt.state = VoiceStateKind::Idle;
        }
        p
    };
    if let Some(mut c) = old {
        let mut kill_fn = move || {
            let _ = c.kill();
            let _ = c.wait();
        };
        if let Ok(handle) = tokio::runtime::Handle::try_current() {
            handle.spawn_blocking(kill_fn);
        } else {
            kill_fn();
        }
        emit_voice_state(core);
        true
    } else {
        false
    }
}

pub fn start_live_session(core: &AppCore, req: LiveStartRequest) -> Result<Value, String> {
    let mode_id = req
        .mode_id
        .as_deref()
        .filter(|s| !s.trim().is_empty())
        .unwrap_or("live");
    let mode =
        find_voice_mode(mode_id).ok_or_else(|| format!("Unknown voice mode '{mode_id}'."))?;
    if !matches!(
        mode.kind,
        VoiceModeKind::LiveTalk | VoiceModeKind::LiveTranslate
    ) {
        return Err(format!(
            "Mode '{}' is not a live talk/translate mode. Use 'quiz' or 'translate'.",
            mode.id
        ));
    }

    let stale_abort = {
        let mut rt = crate::lock_unpoisoned(runtime());
        reap_finished_player(&mut rt);
        if rt.recorder_child.is_some() {
            return Err("Stop the active recording before starting a live session.".to_string());
        }
        if rt.live_handle.is_some() {
            return Err("A live session is already running.".to_string());
        }
        rt.prev_live_abort.take()
    };
    if let Some(old_abort) = stale_abort {
        old_abort.abort();
    }

    let _ = require_gemini_api_key()?;
    let auto_unmuted = auto_unmute_mic_for_session();
    {
        let mut rt = crate::lock_unpoisoned(runtime());
        rt.mic_auto_unmuted = auto_unmuted;
    }

    let core_fin = core.clone();
    let mode_kind_fin = mode.kind;
    let mode_name_fin = mode.name.clone();
    let handle = match spawn_live_session(
        core.clone(),
        mode.clone(),
        req.topic,
        req.target_language_code,
        req.voice,
        Box::new(
            move |fin_session_id, transcript, note_path, err, post_action| {
                let transcript_for_mem = transcript.clone();
                let (is_current, mic_restore) = {
                    let mut rt = crate::lock_unpoisoned(runtime());
                    let is_current = rt
                        .live_handle
                        .as_ref()
                        .is_some_and(|h| h.session_id == fin_session_id);
                    if is_current {
                        rt.live_handle = None;
                        rt.prev_live_abort = None;
                        let mic = std::mem::take(&mut rt.mic_auto_unmuted);
                        if let Some(t) = transcript {
                            rt.last_transcript = Some(t);
                        }
                        if let Some(np) = note_path {
                            rt.last_note_path = Some(np);
                        }
                        if let Some(e) = err {
                            rt.last_error = Some(e);
                        }
                        if rt.recorder_child.is_none() && rt.player_child.is_none() {
                            rt.state = VoiceStateKind::Idle;
                        }
                        (true, Some(mic))
                    } else if rt.live_handle.is_none() && rt.state == VoiceStateKind::Idle {
                        rt.prev_live_abort = None;
                        let mic = std::mem::take(&mut rt.mic_auto_unmuted);
                        if let Some(t) = transcript {
                            rt.last_transcript = Some(t);
                        }
                        if let Some(np) = note_path {
                            rt.last_note_path = Some(np);
                        }
                        if let Some(e) = err {
                            rt.last_error = Some(e);
                        }
                        (false, Some(mic))
                    } else {
                        // A newer live session has already taken ownership; never clobber its handle/mic/state.
                        (false, None)
                    }
                };

                if is_current {
                    if let Some(LivePostAction::StartRecording { title, diarize }) = post_action {
                        // Hand the unmuted mic straight to Recording with zero mute flicker.
                        let mic = mic_restore.unwrap_or(false);
                        if let Err(e) = start_recording_inner(
                            &core_fin,
                            VoiceRecordStartRequest {
                                mode_id: Some("ptt".to_string()),
                                title,
                                dispatch_command: false,
                                diarize: Some(diarize),
                            },
                            Some(mic),
                        ) {
                            eprintln!("[nova-live] handoff to recording failed: {e}");
                            let _ = core_fin.events_tx.send(json!({
                                "type": "voice_job",
                                "event": "error",
                                "error": format!("Could not start recording: {e}"),
                            }));
                            restore_mic_if_auto_unmuted_bg(mic);
                            emit_voice_state(&core_fin);
                        }
                    } else {
                        if let Some(mic) = mic_restore {
                            restore_mic_if_auto_unmuted_bg(mic);
                        }
                        emit_voice_state(&core_fin);
                    }
                } else if let Some(mic) = mic_restore {
                    restore_mic_if_auto_unmuted_bg(mic);
                    emit_voice_state(&core_fin);
                }

                // Auto-extract lasting facts + 1-line recap after LiveTalk / Quiz (skip LiveTranslate).
                if mode_kind_fin != VoiceModeKind::LiveTranslate {
                    if let Some(t) = transcript_for_mem {
                        if t.trim().chars().count()
                            >= crate::chat::memory::MIN_TRANSCRIPT_CHARS_FOR_EXTRACT
                        {
                            let core_mem = core_fin.clone();
                            let label_mem = mode_name_fin.clone();
                            tokio::spawn(async move {
                                match crate::chat::memory::extract_and_merge_session_memory(
                                    &label_mem, &t,
                                )
                                .await
                                {
                                    Ok(Some(res)) => {
                                        let _ = core_mem.events_tx.send(json!({
                                            "type": "memory_updated",
                                            "addedFacts": res.added_facts,
                                            "recap": res.recap,
                                        }));
                                    }
                                    Ok(None) => {}
                                    Err(e) => {
                                        eprintln!("[nova-memory] live extract failed: {e}");
                                    }
                                }
                            });
                        }
                    }
                }
            },
        ),
    ) {
        Ok(h) => h,
        Err(e) => {
            let mic_restore = {
                let mut rt = crate::lock_unpoisoned(runtime());
                std::mem::take(&mut rt.mic_auto_unmuted)
            };
            restore_mic_if_auto_unmuted(mic_restore);
            return Err(e);
        }
    };

    let session_id = handle.session_id.clone();
    {
        let mut rt = crate::lock_unpoisoned(runtime());
        rt.active_mode_id = mode.id.clone();
        rt.state = if mode.kind == VoiceModeKind::LiveTranslate {
            VoiceStateKind::LiveTranslate
        } else {
            VoiceStateKind::LiveTalk
        };
        rt.live_handle = Some(handle);
        rt.last_error = None;
    }
    emit_voice_state(core);

    Ok(json!({
        "ok": true,
        "sessionId": session_id,
        "modeId": mode.id,
        "modeKind": mode.kind,
        "status": get_voice_status(),
    }))
}

pub async fn send_live_text(text: &str) -> Result<(), String> {
    let trimmed = text.trim();
    if trimmed.is_empty() {
        return Err("Text cannot be empty.".to_string());
    }
    let (tx, kind) = {
        let rt = crate::lock_unpoisoned(runtime());
        let Some(h) = rt.live_handle.as_ref() else {
            return Err("No active live session.".to_string());
        };
        (h.tx.clone(), h.mode_kind)
    };
    if kind == VoiceModeKind::LiveTranslate {
        return Err(
            "gemini-4-live-translate is audio-only and does not accept text input.".to_string(),
        );
    }
    tx.send(LiveControlMsg::SendText(trimmed.to_string()))
        .await
        .map_err(|_| "Live session is already closed.".to_string())
}

pub async fn toggle_live_session(core: AppCore, req: LiveStartRequest) -> Result<Value, String> {
    let (live_active, rec_active) = {
        let rt = crate::lock_unpoisoned(runtime());
        (rt.live_handle.is_some(), rt.recorder_child.is_some())
    };
    if live_active {
        let stopped = stop_live_session(&core);
        return Ok(json!({
            "ok": true,
            "active": false,
            "stopped": stopped,
            "status": get_voice_status(),
        }));
    }
    if rec_active {
        let res = stop_and_process_recording(core, VoiceRecordStopRequest::default()).await?;
        return Ok(json!({
            "ok": true,
            "active": false,
            "stopped": "recording",
            "result": res,
            "status": get_voice_status(),
        }));
    }
    let mode_id = req.mode_id.or_else(|| Some("live".to_string()));
    let res = start_live_session(&core, LiveStartRequest { mode_id, ..req })?;
    Ok(json!({
        "ok": true,
        "active": true,
        "session": res,
        "status": get_voice_status(),
    }))
}

pub fn stop_live_session(core: &AppCore) -> bool {
    let taken = {
        let mut rt = crate::lock_unpoisoned(runtime());
        rt.live_handle.take()
    };
    if let Some(handle) = taken {
        let _ = handle.tx.try_send(LiveControlMsg::Stop);
        let abort_handle = handle.abort_handle.clone();
        let stop_sid = handle.session_id.clone();
        {
            let mut rt = crate::lock_unpoisoned(runtime());
            rt.prev_live_abort = Some(handle.abort_handle);
            if rt.recorder_child.is_none() && rt.player_child.is_none() {
                rt.state = VoiceStateKind::Idle;
            }
        }
        // Force-abort stuck session within 450ms so pw-record/pw-play (kill_on_drop) cannot linger.
        // Also restore mic mute state if the task is aborted before on_finish can run.
        tokio::spawn(async move {
            tokio::time::sleep(Duration::from_millis(450)).await;
            let mic_restore = {
                let Ok(mut rt) = runtime().lock() else {
                    return;
                };
                let should_abort = rt
                    .live_handle
                    .as_ref()
                    .is_none_or(|h| h.session_id != stop_sid);
                if should_abort {
                    abort_handle.abort();
                    std::mem::take(&mut rt.mic_auto_unmuted)
                } else {
                    false
                }
            };
            restore_mic_if_auto_unmuted_bg(mic_restore);
        });
        emit_voice_state(core);
        true
    } else {
        false
    }
}

/// Cleans up active voice sessions, child recorders/players, and auto-unmuted mic state on daemon exit.
pub fn shutdown_cleanup(core: &AppCore) {
    let _ = stop_live_session(core);
    let (rec_child, play_child, mic_restore) = {
        let Ok(mut rt) = runtime().lock() else {
            return;
        };
        if let Some(abort) = rt.prev_live_abort.take() {
            abort.abort();
        }
        (
            rt.recorder_child.take(),
            rt.player_child.take(),
            std::mem::take(&mut rt.mic_auto_unmuted),
        )
    };
    if let Some(mut rec) = rec_child {
        stop_process_gracefully(&mut rec);
    }
    if let Some(mut play) = play_child {
        let _ = play.kill();
        let _ = play.wait();
    }
    restore_mic_if_auto_unmuted(mic_restore);
}

pub async fn toggle_recording(
    core: AppCore,
    mode_id: Option<String>,
    title: Option<String>,
    wait: bool,
) -> Result<Value, String> {
    let currently_recording = {
        let rt = crate::lock_unpoisoned(runtime());
        rt.recorder_child.is_some()
    };
    if currently_recording {
        stop_and_process_recording(
            core,
            VoiceRecordStopRequest {
                mode_id,
                title,
                wait,
                ..Default::default()
            },
        )
        .await
    } else {
        start_recording(
            &core,
            VoiceRecordStartRequest {
                mode_id,
                title,
                dispatch_command: false,
                diarize: None,
            },
        )
    }
}

fn restore_mic_if_auto_unmuted_bg(auto_unmuted: bool) {
    if !auto_unmuted {
        return;
    }
    if let Ok(handle) = tokio::runtime::Handle::try_current() {
        handle.spawn_blocking(move || restore_mic_if_auto_unmuted(auto_unmuted));
    } else {
        restore_mic_if_auto_unmuted(auto_unmuted);
    }
}

#[cfg(test)]
mod tests;
