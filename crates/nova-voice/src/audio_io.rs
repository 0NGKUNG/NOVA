use crate::pipewire::{self, NativeAudioPlayer, PwCaptureReader, PwCaptureStream};
use nova_core::fs_utils::{atomic_write_text, nova_data_dir};
use serde::Serialize;
use std::fs;
use std::path::{Path, PathBuf};
use std::process::{Child, Command, Stdio};
use std::time::{Duration, Instant};

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct AudioToolsStatus {
    pub native_pipewire: bool,
    pub pw_record: bool,
    pub pw_play: bool,
    pub ffmpeg: bool,
    pub ffprobe: bool,
    pub mpv: bool,
}

pub struct NativeRecorderHandle {
    stream: PwCaptureStream,
}

impl NativeRecorderHandle {
    pub fn stop(&mut self) {
        self.stream.stop();
    }
}

pub enum NativePlayerHandle {
    Native(NativeAudioPlayer),
    External(Child),
}

impl NativePlayerHandle {
    pub fn is_finished(&mut self) -> bool {
        match self {
            Self::Native(p) => p.is_finished(),
            Self::External(c) => matches!(c.try_wait(), Ok(Some(_))),
        }
    }

    pub fn stop(&mut self) {
        match self {
            Self::Native(p) => p.stop(),
            Self::External(c) => {
                let _ = c.kill();
                let _ = c.wait();
            }
        }
    }
}

fn command_exists(bin: &str) -> bool {
    let Some(path_var) = std::env::var_os("PATH") else {
        return false;
    };
    std::env::split_paths(&path_var).any(|dir| {
        let p = dir.join(bin);
        p.is_file()
    })
}

pub fn detect_audio_tools() -> AudioToolsStatus {
    let pw_ok = pipewire::list_audio_devices().is_ok();
    AudioToolsStatus {
        native_pipewire: pw_ok,
        pw_record: pw_ok || command_exists("pw-record"),
        pw_play: pw_ok || command_exists("pw-play"),
        ffmpeg: command_exists("ffmpeg"),
        ffprobe: command_exists("ffprobe"),
        mpv: command_exists("mpv"),
    }
}

/// Parses `wpctl get-volume @DEFAULT_AUDIO_SOURCE@` output (e.g. `"Volume: 1.00 [MUTED]"`).
pub fn parse_wpctl_is_muted(stdout: &str) -> bool {
    stdout.contains("[MUTED]")
}

pub fn is_default_mic_muted() -> Option<bool> {
    pipewire::get_default_mic_muted()
}

pub fn set_default_mic_muted(muted: bool) -> bool {
    pipewire::set_default_mic_muted(muted)
}

/// Unmutes the default microphone if it is currently muted. Returns `true` if NOVA unmuted it
/// (so it should be muted back when the session ends).
pub fn auto_unmute_mic_for_session() -> bool {
    if is_default_mic_muted() == Some(true) {
        set_default_mic_muted(false)
    } else {
        false
    }
}

/// Re-mutes the default microphone only if NOVA auto-unmuted it at session start.
pub fn restore_mic_if_auto_unmuted(auto_unmuted: bool) {
    if auto_unmuted {
        let _ = set_default_mic_muted(true);
    }
}

pub fn recordings_dir() -> PathBuf {
    let dir = nova_data_dir().join("voice_recordings");
    let _ = fs::create_dir_all(&dir);
    dir
}

pub fn notes_dir() -> PathBuf {
    let dir = nova_data_dir().join("voice_notes");
    let _ = fs::create_dir_all(&dir);
    dir
}

pub fn tts_dir() -> PathBuf {
    let dir = nova_data_dir().join("voice_tts");
    let _ = fs::create_dir_all(&dir);
    dir
}

pub fn mime_type_for_audio_path(path: &Path) -> &'static str {
    let ext = path
        .extension()
        .and_then(|e| e.to_str())
        .map(|s| s.to_ascii_lowercase())
        .unwrap_or_default();
    match ext.as_str() {
        "wav" => "audio/wav",
        "mp3" => "audio/mp3",
        "flac" => "audio/flac",
        "ogg" | "opus" => "audio/ogg",
        "aac" => "audio/aac",
        "m4a" | "mp4" => "audio/mp4",
        "webm" => "audio/webm",
        "aiff" | "aif" => "audio/aiff",
        _ => "audio/wav",
    }
}

/// Picks the cleanest available PipeWire mic source (`rnnoise_source` > `nova_voice_clean` > default).
pub fn resolve_clean_mic_target() -> Option<String> {
    let devs = pipewire::list_audio_devices().ok()?;
    for preferred in ["rnnoise_source", "nova_voice_clean"] {
        if let Some(found) = devs.sources.iter().find(|n| n.name == preferred) {
            return Some(found.name.clone());
        }
    }
    None
}

pub fn pick_clean_mic_from_pactl(pactl_output: &str) -> Option<String> {
    let names: Vec<&str> = pactl_output
        .lines()
        .filter_map(|line| line.split_whitespace().nth(1))
        .collect();
    for preferred in ["rnnoise_source", "nova_voice_clean"] {
        if let Some(found) = names.iter().find(|n| **n == preferred) {
            return Some((*found).to_string());
        }
    }
    None
}

/// Picks the best mic source for full-duplex Live Voice (`nova_voice_clean` > `rnnoise_source` > default)
/// so WebRTC echo cancellation stays active even when an RNNoise source is also loaded.
pub fn resolve_live_mic_target() -> Option<String> {
    let devs = pipewire::list_audio_devices().ok()?;
    for preferred in ["nova_voice_clean", "rnnoise_source"] {
        if let Some(found) = devs.sources.iter().find(|n| n.name == preferred) {
            return Some(found.name.clone());
        }
    }
    None
}

pub fn pick_echo_cancel_mic_from_pactl(pactl_output: &str) -> Option<String> {
    let names: Vec<&str> = pactl_output
        .lines()
        .filter_map(|line| line.split_whitespace().nth(1))
        .collect();
    for preferred in ["nova_voice_clean", "rnnoise_source"] {
        if let Some(found) = names.iter().find(|n| **n == preferred) {
            return Some((*found).to_string());
        }
    }
    None
}

/// Picks the echo-cancellation reference sink (`nova_voice_echo_ref`) if loaded in PipeWire.
pub fn resolve_echo_cancel_sink() -> Option<String> {
    let devs = pipewire::list_audio_devices().ok()?;
    devs.sinks
        .iter()
        .find(|n| n.name == "nova_voice_echo_ref")
        .map(|n| n.name.clone())
}

pub fn pick_echo_cancel_sink_from_pactl(pactl_output: &str) -> Option<String> {
    pactl_output
        .lines()
        .filter_map(|line| line.split_whitespace().nth(1))
        .find(|n| *n == "nova_voice_echo_ref")
        .map(str::to_string)
}

#[allow(dead_code)] // Available helper for WAV recording flows
pub fn spawn_wav_recorder(out_path: &Path) -> Result<Child, String> {
    if !command_exists("pw-record") {
        return Err("PipeWire recorder 'pw-record' not found in PATH.".to_string());
    }
    if let Some(parent) = out_path.parent() {
        fs::create_dir_all(parent).map_err(|e| format!("Failed creating recordings dir: {e}"))?;
    }
    let mut cmd = Command::new("pw-record");
    cmd.arg("--rate")
        .arg("16000")
        .arg("--channels")
        .arg("1")
        .arg("--format")
        .arg("s16");
    if let Some(target) = resolve_clean_mic_target() {
        cmd.arg("--target").arg(target);
    }
    cmd.arg(out_path)
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::piped())
        .spawn()
        .map_err(|e| format!("Failed starting pw-record: {e}"))
}

/// Opens a native PipeWire 16 kHz s16le mono PCM capture stream (zero `pw-record` subprocess).
pub fn spawn_native_pcm_recorder() -> Result<(NativeRecorderHandle, PwCaptureReader), String> {
    let target = resolve_clean_mic_target();
    let (stream, reader) =
        PwCaptureStream::open_sync("nova-voice-rec", 16000, 1, target.as_deref(), false, 320)?;
    Ok((NativeRecorderHandle { stream }, reader))
}

/// Plays WAV files directly via native PipeWire; falls back to `mpv` only for compressed formats.
pub fn spawn_native_audio_player(path: &Path) -> Result<NativePlayerHandle, String> {
    let ext = path
        .extension()
        .and_then(|e| e.to_str())
        .map(|s| s.to_ascii_lowercase())
        .unwrap_or_default();
    if ext == "wav" {
        if let Ok(player) = NativeAudioPlayer::play_wav_file(path) {
            return Ok(NativePlayerHandle::Native(player));
        }
    }
    spawn_audio_player(path).map(NativePlayerHandle::External)
}

/// Sync raw 16 kHz s16le mono PCM recorder piped to stdout so NOVA can tee to WAV + drive live notch bars.
pub fn spawn_sync_pcm_recorder() -> Result<Child, String> {
    if !command_exists("pw-record") {
        return Err("PipeWire recorder 'pw-record' not found in PATH.".to_string());
    }
    let mut cmd = Command::new("pw-record");
    cmd.arg("--latency")
        .arg("20ms")
        .arg("--raw")
        .arg("--rate")
        .arg("16000")
        .arg("--channels")
        .arg("1")
        .arg("--format")
        .arg("s16");
    if let Some(target) = resolve_clean_mic_target() {
        cmd.arg("--target").arg(target);
    }
    cmd.arg("-")
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .spawn()
        .map_err(|e| format!("Failed starting raw pw-record: {e}"))
}

/// Sends SIGINT on Unix so `pw-record` flushes its WAV header cleanly before exiting.
pub fn stop_process_gracefully(child: &mut Child) {
    let pid = child.id();
    #[cfg(unix)]
    {
        let _ = Command::new("kill")
            .arg("-INT")
            .arg(pid.to_string())
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .status();
    }
    #[cfg(not(unix))]
    {
        let _ = child.kill();
    }

    let deadline = Instant::now() + Duration::from_millis(2500);
    loop {
        match child.try_wait() {
            Ok(Some(_)) => return,
            Ok(None) if Instant::now() < deadline => {
                std::thread::sleep(Duration::from_millis(50));
            }
            _ => {
                let _ = child.kill();
                let _ = child.wait();
                return;
            }
        }
    }
}

/// Parses RIFF/WAVE headers to compute PCM duration without spawning an external process.
pub fn wav_duration_secs(path: &Path) -> Option<f64> {
    let bytes = fs::read(path).ok()?;
    parse_wav_duration_bytes(&bytes)
}

pub fn parse_wav_duration_bytes(bytes: &[u8]) -> Option<f64> {
    if bytes.len() < 44 || &bytes[0..4] != b"RIFF" || &bytes[8..12] != b"WAVE" {
        return None;
    }
    let mut offset = 12usize;
    let mut byte_rate: Option<u32> = None;
    let mut data_size: Option<u32> = None;

    while offset + 8 <= bytes.len() {
        let chunk_id = &bytes[offset..offset + 4];
        let chunk_len = u32::from_le_bytes(bytes[offset + 4..offset + 8].try_into().ok()?);
        let payload_start = offset + 8;
        if chunk_id == b"fmt " && payload_start + 12 <= bytes.len() {
            byte_rate = Some(u32::from_le_bytes(
                bytes[payload_start + 8..payload_start + 12]
                    .try_into()
                    .ok()?,
            ));
        } else if chunk_id == b"data" {
            // If pw-record was killed before patching chunk_len, fall back to remaining file bytes.
            let remaining = bytes.len().saturating_sub(payload_start) as u32;
            data_size = Some(if chunk_len == 0 || chunk_len == u32::MAX {
                remaining
            } else {
                chunk_len.min(remaining)
            });
            break;
        }
        let padded = (chunk_len as usize).saturating_add((chunk_len as usize) & 1);
        offset = payload_start.checked_add(padded)?;
    }

    let br = byte_rate?;
    let ds = data_size?;
    if br == 0 {
        return None;
    }
    Some(ds as f64 / br as f64)
}

pub fn probe_audio_duration_secs(path: &Path) -> Option<f64> {
    let ext = path
        .extension()
        .and_then(|e| e.to_str())
        .map(|s| s.to_ascii_lowercase())
        .unwrap_or_default();
    if ext == "wav" {
        if let Some(d) = wav_duration_secs(path) {
            return Some(d);
        }
    }
    if !command_exists("ffprobe") {
        return None;
    }
    let out = Command::new("ffprobe")
        .args([
            "-v",
            "error",
            "-show_entries",
            "format=duration",
            "-of",
            "default=noprint_wrappers=1:nokey=1",
        ])
        .arg(path)
        .output()
        .ok()?;
    if !out.status.success() {
        return None;
    }
    String::from_utf8_lossy(&out.stdout)
        .trim()
        .parse::<f64>()
        .ok()
        .filter(|d| d.is_finite() && *d >= 0.0)
}

pub fn compress_audio_to_mp3(input_path: &Path, out_mp3: &Path) -> Result<PathBuf, String> {
    if !command_exists("ffmpeg") {
        return Err("ffmpeg is required to compress large recordings.".to_string());
    }
    let status = Command::new("ffmpeg")
        .args(["-y", "-loglevel", "error", "-i"])
        .arg(input_path)
        .args(["-vn", "-ac", "1", "-ar", "16000", "-b:a", "48k"])
        .arg(out_mp3)
        .stdout(Stdio::null())
        .stderr(Stdio::piped())
        .status()
        .map_err(|e| format!("Failed running ffmpeg compression: {e}"))?;
    if !status.success() {
        return Err(format!("ffmpeg compression exited with status {status}"));
    }
    Ok(out_mp3.to_path_buf())
}

pub fn split_audio_into_chunks(
    input_path: &Path,
    chunk_secs: u64,
    out_dir: &Path,
) -> Result<Vec<PathBuf>, String> {
    if !command_exists("ffmpeg") {
        return Err(
            "ffmpeg is required to split recordings longer than 14 minutes for speaker diarization."
                .to_string(),
        );
    }
    fs::create_dir_all(out_dir).map_err(|e| format!("Failed creating chunk dir: {e}"))?;
    let ext = input_path
        .extension()
        .and_then(|e| e.to_str())
        .unwrap_or("wav");
    let pattern = out_dir.join(format!("part_%03d.{ext}"));
    let status = Command::new("ffmpeg")
        .args(["-y", "-loglevel", "error", "-i"])
        .arg(input_path)
        .args(["-f", "segment", "-segment_time"])
        .arg(chunk_secs.to_string())
        .args(["-reset_timestamps", "1", "-c", "copy"])
        .arg(&pattern)
        .stdout(Stdio::null())
        .stderr(Stdio::piped())
        .status()
        .map_err(|e| format!("Failed running ffmpeg split: {e}"))?;
    if !status.success() {
        return Err(format!("ffmpeg split exited with status {status}"));
    }
    let mut parts: Vec<PathBuf> = fs::read_dir(out_dir)
        .map_err(|e| format!("Failed reading chunk dir: {e}"))?
        .flatten()
        .map(|e| e.path())
        .filter(|p| p.is_file())
        .collect();
    parts.sort();
    if parts.is_empty() {
        return Err("ffmpeg produced no audio chunks.".to_string());
    }
    Ok(parts)
}

pub fn spawn_audio_player(path: &Path) -> Result<Child, String> {
    let ext = path
        .extension()
        .and_then(|e| e.to_str())
        .map(|s| s.to_ascii_lowercase())
        .unwrap_or_default();
    if ext == "wav" && command_exists("pw-play") {
        return Command::new("pw-play")
            .arg(path)
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .spawn()
            .map_err(|e| format!("Failed starting pw-play: {e}"));
    }
    if command_exists("mpv") {
        return Command::new("mpv")
            .args(["--no-video", "--really-quiet"])
            .arg(path)
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .spawn()
            .map_err(|e| format!("Failed starting mpv: {e}"));
    }
    if command_exists("pw-play") {
        return Command::new("pw-play")
            .arg(path)
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .spawn()
            .map_err(|e| format!("Failed starting pw-play: {e}"));
    }
    Err("No audio player found (install PipeWire 'pw-play' or 'mpv').".to_string())
}

pub fn spawn_live_pcm_recorder_with_target(
    target: Option<&str>,
) -> Result<tokio::process::Child, String> {
    if !command_exists("pw-record") {
        return Err("PipeWire recorder 'pw-record' not found in PATH.".to_string());
    }
    let mut cmd = tokio::process::Command::new("pw-record");
    cmd.args([
        "--latency",
        "20ms",
        "--raw",
        "--rate",
        "16000",
        "--channels",
        "1",
        "--format",
        "s16",
    ]);
    if let Some(target) = target {
        cmd.arg("--target").arg(target);
    }
    cmd.arg("-")
        .kill_on_drop(true)
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .spawn()
        .map_err(|e| format!("Failed starting live pw-record: {e}"))
}

pub fn spawn_live_pcm_recorder() -> Result<tokio::process::Child, String> {
    let target = resolve_live_mic_target();
    spawn_live_pcm_recorder_with_target(target.as_deref())
}

pub fn spawn_live_pcm_player_with_sink(
    sink: Option<&str>,
) -> Result<tokio::process::Child, String> {
    if !command_exists("pw-play") {
        return Err("PipeWire player 'pw-play' not found in PATH.".to_string());
    }
    let mut cmd = tokio::process::Command::new("pw-play");
    cmd.args([
        "--latency",
        "60ms",
        "--raw",
        "--rate",
        "24000",
        "--channels",
        "1",
        "--format",
        "s16",
    ]);
    if let Some(sink) = sink {
        cmd.arg("--target").arg(sink);
    }
    cmd.arg("-")
        .kill_on_drop(true)
        .stdin(Stdio::piped())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn()
        .map_err(|e| format!("Failed starting live pw-play: {e}"))
}

pub fn spawn_live_pcm_player() -> Result<tokio::process::Child, String> {
    let sink = resolve_echo_cancel_sink();
    spawn_live_pcm_player_with_sink(sink.as_deref())
}

pub fn format_duration_mmss(secs: f64) -> String {
    let total = secs.max(0.0).round() as u64;
    let h = total / 3600;
    let m = (total % 3600) / 60;
    let s = total % 60;
    if h > 0 {
        format!("{h:02}:{m:02}:{s:02}")
    } else {
        format!("{m:02}:{s:02}")
    }
}

pub fn write_markdown_note(
    mode_id: &str,
    title: &str,
    duration_secs: Option<f64>,
    summary: Option<&str>,
    transcript: &str,
    source_audio: Option<&Path>,
) -> Result<PathBuf, String> {
    let stamp = chrono::Local::now().format("%Y%m%d-%H%M%S");
    let safe_mode: String = mode_id
        .chars()
        .filter(|c| c.is_ascii_alphanumeric() || *c == '-' || *c == '_')
        .collect();
    let mode_tag = if safe_mode.is_empty() {
        "voice".to_string()
    } else {
        safe_mode
    };
    let path = notes_dir().join(format!("{stamp}-{mode_tag}.md"));

    let created = chrono::Local::now().format("%Y-%m-%d %H:%M:%S");
    let mut md = format!("# {title}\n\n");
    md.push_str(&format!("- **Mode:** `{mode_tag}`\n"));
    md.push_str(&format!("- **Created:** {created}\n"));
    if let Some(d) = duration_secs {
        md.push_str(&format!("- **Duration:** {}\n", format_duration_mmss(d)));
    }
    if let Some(src) = source_audio {
        md.push_str(&format!("- **Audio:** `{}`\n", src.display()));
    }
    md.push('\n');

    if let Some(sum) = summary.map(str::trim).filter(|s| !s.is_empty()) {
        md.push_str(sum);
        md.push_str("\n\n---\n\n");
    }

    md.push_str("## Raw Transcript\n\n");
    md.push_str(transcript.trim());
    md.push('\n');

    atomic_write_text(&path, &md)?;
    Ok(path)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn live_mic_prefers_echo_cancel_over_rnnoise() {
        let out = "1\talsa_input.mic\tPipeWire\n2\trnnoise_source\tPipeWire\n3\tnova_voice_clean\tPipeWire\n";
        assert_eq!(
            pick_echo_cancel_mic_from_pactl(out),
            Some("nova_voice_clean".to_string())
        );
        assert_eq!(
            pick_clean_mic_from_pactl(out),
            Some("rnnoise_source".to_string())
        );
        assert_eq!(
            pick_echo_cancel_mic_from_pactl(
                "1\talsa_input.mic\tPipeWire\n2\trnnoise_source\tPipeWire\n"
            ),
            Some("rnnoise_source".to_string())
        );
    }
}
