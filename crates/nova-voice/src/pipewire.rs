//! Safe Rust wrapper around NOVA's C99 PipeWire shim (`native/nova_pw.c`).
//! Replaces `pw-record`, `pw-play`, `pactl`, and `wpctl` with direct in-process PipeWire streams
//! and bounded graph/metadata/mute queries.

use serde::Serialize;
use serde_json::Value;
use std::ffi::{c_char, c_int, c_void, CStr, CString};
use std::fs::File;
use std::io::{self, Read};
use std::path::Path;
use std::pin::Pin;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{mpsc, Arc, Mutex};
use std::task::{Context, Poll};
use std::thread::{self, JoinHandle};
use std::time::{Duration, Instant};
use tokio::io::{AsyncRead, AsyncWrite, ReadBuf};

#[repr(C)]
struct NovaPwCapture {
    _private: [u8; 0],
}

#[repr(C)]
struct NovaPwPlayback {
    _private: [u8; 0],
}

type CaptureCb = extern "C" fn(data: *const u8, len: usize, userdata: *mut c_void);
type NodeCb = extern "C" fn(
    id: u32,
    name: *const c_char,
    description: *const c_char,
    media_class: *const c_char,
    userdata: *mut c_void,
);
type DefaultCb = extern "C" fn(key: *const c_char, val: *const c_char, userdata: *mut c_void);

extern "C" {
    fn nova_pw_capture_open(
        stream_name: *const c_char,
        sample_rate: u32,
        channels: u32,
        target_object: *const c_char,
        capture_sink: c_int,
        latency_frames: u32,
        cb: Option<CaptureCb>,
        userdata: *mut c_void,
    ) -> *mut NovaPwCapture;
    fn nova_pw_capture_close(cap: *mut NovaPwCapture);

    fn nova_pw_playback_open(
        stream_name: *const c_char,
        sample_rate: u32,
        channels: u32,
        target_object: *const c_char,
        latency_frames: u32,
    ) -> *mut NovaPwPlayback;
    fn nova_pw_playback_write(pb: *mut NovaPwPlayback, data: *const u8, len: usize) -> usize;
    fn nova_pw_playback_flush(pb: *mut NovaPwPlayback);
    fn nova_pw_playback_queued_bytes(pb: *mut NovaPwPlayback) -> usize;
    fn nova_pw_playback_close(pb: *mut NovaPwPlayback);

    fn nova_pw_list_graph(
        node_cb: Option<NodeCb>,
        default_cb: Option<DefaultCb>,
        userdata: *mut c_void,
    ) -> c_int;
    fn nova_pw_set_default(is_sink: c_int, node_name: *const c_char) -> c_int;
    fn nova_pw_get_default_source_mute(out_muted: *mut c_int) -> c_int;
    fn nova_pw_set_default_source_mute(muted: c_int) -> c_int;
}

#[derive(Debug, Clone, Serialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct PwAudioNode {
    pub id: u32,
    pub name: String,
    pub description: String,
    pub media_class: String,
}

#[derive(Debug, Clone, Serialize, Default, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct PwAudioDevices {
    pub sinks: Vec<PwAudioNode>,
    pub sources: Vec<PwAudioNode>,
    pub default_sink: String,
    pub default_source: String,
}

#[derive(Default)]
struct GraphCollector {
    sinks: Vec<PwAudioNode>,
    sources: Vec<PwAudioNode>,
    default_sink: String,
    cfg_sink: String,
    default_source: String,
    cfg_source: String,
}

fn cstr_to_string(ptr: *const c_char) -> String {
    if ptr.is_null() {
        return String::new();
    }
    unsafe { CStr::from_ptr(ptr) }
        .to_string_lossy()
        .into_owned()
}

pub fn parse_metadata_default_name(json_val: &str) -> Option<String> {
    let trimmed = json_val.trim();
    if trimmed.is_empty() {
        return None;
    }
    if let Ok(Value::Object(map)) = serde_json::from_str::<Value>(trimmed) {
        if let Some(name) = map.get("name").and_then(Value::as_str) {
            let clean = name.trim();
            if !clean.is_empty() {
                return Some(clean.to_string());
            }
        }
    }
    None
}

extern "C" fn on_graph_node(
    id: u32,
    name: *const c_char,
    description: *const c_char,
    media_class: *const c_char,
    userdata: *mut c_void,
) {
    let collector = unsafe { &mut *(userdata as *mut GraphCollector) };
    let node_name = cstr_to_string(name);
    if node_name.is_empty() {
        return;
    }
    let mclass = cstr_to_string(media_class);
    let desc = cstr_to_string(description);
    let node = PwAudioNode {
        id,
        name: node_name,
        description: if desc.is_empty() {
            cstr_to_string(name)
        } else {
            desc
        },
        media_class: mclass.clone(),
    };
    if mclass == "Audio/Sink" {
        collector.sinks.push(node);
    } else if mclass == "Audio/Source" && !node.name.ends_with(".monitor") {
        collector.sources.push(node);
    }
}

extern "C" fn on_graph_default(key: *const c_char, val: *const c_char, userdata: *mut c_void) {
    let collector = unsafe { &mut *(userdata as *mut GraphCollector) };
    let k = cstr_to_string(key);
    let v = cstr_to_string(val);
    let Some(name) = parse_metadata_default_name(&v) else {
        return;
    };
    match k.as_str() {
        "default.audio.sink" => collector.default_sink = name,
        "default.configured.audio.sink" => collector.cfg_sink = name,
        "default.audio.source" => collector.default_source = name,
        "default.configured.audio.source" => collector.cfg_source = name,
        _ => {}
    }
}

/// Enumerates live PipeWire `Audio/Sink` and `Audio/Source` nodes plus default routing.
pub fn list_audio_devices() -> Result<PwAudioDevices, String> {
    let mut collector = GraphCollector::default();
    let rc = unsafe {
        nova_pw_list_graph(
            Some(on_graph_node),
            Some(on_graph_default),
            &mut collector as *mut GraphCollector as *mut c_void,
        )
    };
    if rc < 0 {
        return Err(format!("PipeWire graph query failed (code {rc})."));
    }
    let default_sink = if !collector.default_sink.is_empty() {
        collector.default_sink
    } else {
        collector.cfg_sink
    };
    let default_source = if !collector.default_source.is_empty() {
        collector.default_source
    } else {
        collector.cfg_source
    };
    collector.sinks.sort_by(|a, b| a.name.cmp(&b.name));
    collector.sources.sort_by(|a, b| a.name.cmp(&b.name));
    Ok(PwAudioDevices {
        sinks: collector.sinks,
        sources: collector.sources,
        default_sink,
        default_source,
    })
}

pub fn set_default_sink(name: &str) -> Result<(), String> {
    let clean = name.trim();
    if clean.is_empty() {
        return Err("Sink name cannot be empty.".to_string());
    }
    let c_name = CString::new(clean).map_err(|_| "Invalid sink name.".to_string())?;
    let rc = unsafe { nova_pw_set_default(1, c_name.as_ptr()) };
    if rc < 0 {
        return Err(format!(
            "Failed setting default sink '{clean}' (code {rc})."
        ));
    }
    Ok(())
}

pub fn set_default_source(name: &str) -> Result<(), String> {
    let clean = name.trim();
    if clean.is_empty() {
        return Err("Source name cannot be empty.".to_string());
    }
    let c_name = CString::new(clean).map_err(|_| "Invalid source name.".to_string())?;
    let rc = unsafe { nova_pw_set_default(0, c_name.as_ptr()) };
    if rc < 0 {
        return Err(format!(
            "Failed setting default source '{clean}' (code {rc})."
        ));
    }
    Ok(())
}

pub fn get_default_mic_muted() -> Option<bool> {
    let mut muted: c_int = 0;
    let rc = unsafe { nova_pw_get_default_source_mute(&mut muted) };
    if rc == 0 {
        Some(muted != 0)
    } else {
        None
    }
}

pub fn set_default_mic_muted(muted: bool) -> bool {
    let rc = unsafe { nova_pw_set_default_source_mute(if muted { 1 } else { 0 }) };
    rc == 0
}

/* ============================================================================
 * Native Capture Stream
 * ============================================================================ */

struct CaptureState {
    sync_tx: Option<mpsc::SyncSender<Vec<u8>>>,
    async_tx: Option<tokio::sync::mpsc::Sender<Vec<u8>>>,
}

extern "C" fn on_capture_data(data: *const u8, len: usize, userdata: *mut c_void) {
    if data.is_null() || len == 0 || userdata.is_null() {
        return;
    }
    let state = unsafe { &*(userdata as *const CaptureState) };
    let chunk = unsafe { std::slice::from_raw_parts(data, len) }.to_vec();
    if let Some(tx) = &state.sync_tx {
        let _ = tx.try_send(chunk);
    } else if let Some(tx) = &state.async_tx {
        let _ = tx.try_send(chunk);
    }
}

pub struct PwCaptureStream {
    raw: *mut NovaPwCapture,
    state_ptr: *mut CaptureState,
    stop: Arc<AtomicBool>,
}

unsafe impl Send for PwCaptureStream {}
unsafe impl Sync for PwCaptureStream {}

impl PwCaptureStream {
    /// Opens a native PipeWire s16le capture stream backed by a bounded sync channel.
    pub fn open_sync(
        stream_name: &str,
        sample_rate: u32,
        channels: u32,
        target_object: Option<&str>,
        capture_sink: bool,
        latency_frames: u32,
    ) -> Result<(Self, PwCaptureReader), String> {
        let (tx, rx) = mpsc::sync_channel::<Vec<u8>>(64);
        let state = Box::new(CaptureState {
            sync_tx: Some(tx),
            async_tx: None,
        });
        let stop = Arc::new(AtomicBool::new(false));
        let raw_stream = Self::open_inner(
            stream_name,
            sample_rate,
            channels,
            target_object,
            capture_sink,
            latency_frames,
            state,
            Arc::clone(&stop),
        )?;
        let reader = PwCaptureReader {
            rx,
            pending: Vec::new(),
            pos: 0,
            stop,
        };
        Ok((raw_stream, reader))
    }

    /// Opens a native PipeWire s16le capture stream backed by a bounded Tokio channel.
    pub fn open_async(
        stream_name: &str,
        sample_rate: u32,
        channels: u32,
        target_object: Option<&str>,
        capture_sink: bool,
        latency_frames: u32,
    ) -> Result<(Self, AsyncPwCaptureReader), String> {
        let (tx, rx) = tokio::sync::mpsc::channel::<Vec<u8>>(64);
        let state = Box::new(CaptureState {
            sync_tx: None,
            async_tx: Some(tx),
        });
        let stop = Arc::new(AtomicBool::new(false));
        let raw_stream = Self::open_inner(
            stream_name,
            sample_rate,
            channels,
            target_object,
            capture_sink,
            latency_frames,
            state,
            Arc::clone(&stop),
        )?;
        let reader = AsyncPwCaptureReader {
            rx,
            pending: Vec::new(),
            pos: 0,
        };
        Ok((raw_stream, reader))
    }

    #[allow(clippy::too_many_arguments)]
    fn open_inner(
        stream_name: &str,
        sample_rate: u32,
        channels: u32,
        target_object: Option<&str>,
        capture_sink: bool,
        latency_frames: u32,
        state: Box<CaptureState>,
        stop: Arc<AtomicBool>,
    ) -> Result<Self, String> {
        let c_name =
            CString::new(stream_name).map_err(|_| "Invalid capture stream name.".to_string())?;
        let c_target = match target_object.map(str::trim).filter(|s| !s.is_empty()) {
            Some(t) => Some(CString::new(t).map_err(|_| "Invalid target object.".to_string())?),
            None => None,
        };
        let state_ptr = Box::into_raw(state);
        let raw = unsafe {
            nova_pw_capture_open(
                c_name.as_ptr(),
                sample_rate,
                channels,
                c_target.as_ref().map_or(std::ptr::null(), |s| s.as_ptr()),
                if capture_sink { 1 } else { 0 },
                latency_frames,
                Some(on_capture_data),
                state_ptr as *mut c_void,
            )
        };
        if raw.is_null() {
            unsafe { drop(Box::from_raw(state_ptr)) };
            return Err("Failed opening native PipeWire capture stream.".to_string());
        }
        Ok(Self {
            raw,
            state_ptr,
            stop,
        })
    }

    pub fn stop(&mut self) {
        self.stop.store(true, Ordering::SeqCst);
        if !self.raw.is_null() {
            unsafe { nova_pw_capture_close(self.raw) };
            self.raw = std::ptr::null_mut();
        }
        if !self.state_ptr.is_null() {
            unsafe { drop(Box::from_raw(self.state_ptr)) };
            self.state_ptr = std::ptr::null_mut();
        }
    }
}

impl Drop for PwCaptureStream {
    fn drop(&mut self) {
        self.stop();
    }
}

pub struct PwCaptureReader {
    rx: mpsc::Receiver<Vec<u8>>,
    pending: Vec<u8>,
    pos: usize,
    stop: Arc<AtomicBool>,
}

impl Read for PwCaptureReader {
    fn read(&mut self, buf: &mut [u8]) -> io::Result<usize> {
        if buf.is_empty() {
            return Ok(0);
        }
        while self.pos >= self.pending.len() {
            if self.stop.load(Ordering::SeqCst) {
                return Ok(0);
            }
            match self.rx.recv_timeout(Duration::from_millis(50)) {
                Ok(chunk) => {
                    self.pending = chunk;
                    self.pos = 0;
                }
                Err(mpsc::RecvTimeoutError::Timeout) => continue,
                Err(mpsc::RecvTimeoutError::Disconnected) => return Ok(0),
            }
        }
        let n = (self.pending.len() - self.pos).min(buf.len());
        buf[..n].copy_from_slice(&self.pending[self.pos..self.pos + n]);
        self.pos += n;
        Ok(n)
    }
}

pub struct AsyncPwCaptureReader {
    rx: tokio::sync::mpsc::Receiver<Vec<u8>>,
    pending: Vec<u8>,
    pos: usize,
}

impl AsyncRead for AsyncPwCaptureReader {
    fn poll_read(
        mut self: Pin<&mut Self>,
        cx: &mut Context<'_>,
        buf: &mut ReadBuf<'_>,
    ) -> Poll<io::Result<()>> {
        if buf.remaining() == 0 {
            return Poll::Ready(Ok(()));
        }
        while self.pos >= self.pending.len() {
            match self.rx.poll_recv(cx) {
                Poll::Ready(Some(chunk)) => {
                    self.pending = chunk;
                    self.pos = 0;
                }
                Poll::Ready(None) => return Poll::Ready(Ok(())),
                Poll::Pending => return Poll::Pending,
            }
        }
        let n = (self.pending.len() - self.pos).min(buf.remaining());
        buf.put_slice(&self.pending[self.pos..self.pos + n]);
        self.pos += n;
        Poll::Ready(Ok(()))
    }
}

/* ============================================================================
 * Native Playback Stream & Async Writer
 * ============================================================================ */

struct RawPlayback {
    raw: *mut NovaPwPlayback,
}

unsafe impl Send for RawPlayback {}
unsafe impl Sync for RawPlayback {}

impl Drop for RawPlayback {
    fn drop(&mut self) {
        if !self.raw.is_null() {
            unsafe { nova_pw_playback_close(self.raw) };
            self.raw = std::ptr::null_mut();
        }
    }
}

#[derive(Clone)]
pub struct PwPlaybackStream {
    inner: Arc<Mutex<Option<RawPlayback>>>,
}

impl PwPlaybackStream {
    pub fn open(
        stream_name: &str,
        sample_rate: u32,
        channels: u32,
        target_object: Option<&str>,
        latency_frames: u32,
    ) -> Result<Self, String> {
        let c_name =
            CString::new(stream_name).map_err(|_| "Invalid playback stream name.".to_string())?;
        let c_target = match target_object.map(str::trim).filter(|s| !s.is_empty()) {
            Some(t) => Some(CString::new(t).map_err(|_| "Invalid target object.".to_string())?),
            None => None,
        };
        let raw = unsafe {
            nova_pw_playback_open(
                c_name.as_ptr(),
                sample_rate,
                channels,
                c_target.as_ref().map_or(std::ptr::null(), |s| s.as_ptr()),
                latency_frames,
            )
        };
        if raw.is_null() {
            return Err("Failed opening native PipeWire playback stream.".to_string());
        }
        Ok(Self {
            inner: Arc::new(Mutex::new(Some(RawPlayback { raw }))),
        })
    }

    pub fn write_some(&self, data: &[u8]) -> usize {
        if data.is_empty() {
            return 0;
        }
        let guard = self.inner.lock().unwrap_or_else(|e| e.into_inner());
        let Some(pb) = guard.as_ref() else {
            return 0;
        };
        unsafe { nova_pw_playback_write(pb.raw, data.as_ptr(), data.len()) }
    }

    pub fn write_all_pcm(&self, mut data: &[u8], stop: &AtomicBool) {
        while !data.is_empty() && !stop.load(Ordering::SeqCst) {
            let n = self.write_some(data);
            if n == 0 {
                if self.is_closed() {
                    break;
                }
                thread::sleep(Duration::from_millis(5));
                continue;
            }
            data = &data[n..];
        }
    }

    pub fn flush(&self) {
        let guard = self.inner.lock().unwrap_or_else(|e| e.into_inner());
        if let Some(pb) = guard.as_ref() {
            unsafe { nova_pw_playback_flush(pb.raw) };
        }
    }

    pub fn queued_bytes(&self) -> usize {
        let guard = self.inner.lock().unwrap_or_else(|e| e.into_inner());
        match guard.as_ref() {
            Some(pb) => unsafe { nova_pw_playback_queued_bytes(pb.raw) },
            None => 0,
        }
    }

    pub fn wait_drain(&self, stop: &AtomicBool) {
        let deadline = Instant::now() + Duration::from_secs(12);
        while !stop.load(Ordering::SeqCst) && Instant::now() < deadline {
            if self.is_closed() || self.queued_bytes() == 0 {
                break;
            }
            thread::sleep(Duration::from_millis(20));
        }
    }

    pub fn is_closed(&self) -> bool {
        self.inner
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .is_none()
    }

    pub fn close(&self) {
        let taken = self.inner.lock().unwrap_or_else(|e| e.into_inner()).take();
        drop(taken);
    }

    pub fn async_writer(&self) -> AsyncPwPlaybackWriter {
        AsyncPwPlaybackWriter {
            stream: self.clone(),
        }
    }
}

pub struct AsyncPwPlaybackWriter {
    stream: PwPlaybackStream,
}

impl AsyncWrite for AsyncPwPlaybackWriter {
    fn poll_write(
        self: Pin<&mut Self>,
        _cx: &mut Context<'_>,
        buf: &[u8],
    ) -> Poll<io::Result<usize>> {
        if buf.is_empty() {
            return Poll::Ready(Ok(0));
        }
        let n = self.stream.write_some(buf);
        if n == 0 && !self.stream.is_closed() {
            Poll::Ready(Ok(buf.len().min(4096)))
        } else {
            Poll::Ready(Ok(n))
        }
    }

    fn poll_flush(self: Pin<&mut Self>, _cx: &mut Context<'_>) -> Poll<io::Result<()>> {
        Poll::Ready(Ok(()))
    }

    fn poll_shutdown(self: Pin<&mut Self>, _cx: &mut Context<'_>) -> Poll<io::Result<()>> {
        self.stream.close();
        Poll::Ready(Ok(()))
    }
}

/* ============================================================================
 * Pure-Rust WAV Header Parser & Native File Player
 * ============================================================================ */

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct WavSpec {
    pub sample_rate: u32,
    pub channels: u16,
    pub bits_per_sample: u16,
    pub data_offset: usize,
    pub data_len: usize,
}

pub fn parse_wav_spec(bytes: &[u8]) -> Result<WavSpec, String> {
    if bytes.len() < 44 || &bytes[0..4] != b"RIFF" || &bytes[8..12] != b"WAVE" {
        return Err("Not a valid RIFF/WAVE file.".to_string());
    }
    let mut offset = 12usize;
    let mut audio_format: Option<u16> = None;
    let mut channels: Option<u16> = None;
    let mut sample_rate: Option<u32> = None;
    let mut bits_per_sample: Option<u16> = None;
    let mut data_offset: Option<usize> = None;
    let mut data_len: Option<usize> = None;

    while offset + 8 <= bytes.len() {
        let chunk_id = &bytes[offset..offset + 4];
        let chunk_len = u32::from_le_bytes(
            bytes[offset + 4..offset + 8]
                .try_into()
                .map_err(|_| "Truncated WAV chunk length.".to_string())?,
        );
        let payload_start = offset + 8;
        if chunk_id == b"fmt " && payload_start + 16 <= bytes.len() {
            audio_format = Some(u16::from_le_bytes([
                bytes[payload_start],
                bytes[payload_start + 1],
            ]));
            channels = Some(u16::from_le_bytes([
                bytes[payload_start + 2],
                bytes[payload_start + 3],
            ]));
            sample_rate = Some(u32::from_le_bytes([
                bytes[payload_start + 4],
                bytes[payload_start + 5],
                bytes[payload_start + 6],
                bytes[payload_start + 7],
            ]));
            bits_per_sample = Some(u16::from_le_bytes([
                bytes[payload_start + 14],
                bytes[payload_start + 15],
            ]));
        } else if chunk_id == b"data" {
            let remaining = bytes.len().saturating_sub(payload_start);
            let len = if chunk_len == 0 || chunk_len == u32::MAX {
                remaining
            } else {
                (chunk_len as usize).min(remaining)
            };
            data_offset = Some(payload_start);
            data_len = Some(len);
            break;
        }
        let padded = (chunk_len as usize).saturating_add((chunk_len as usize) & 1);
        offset = match payload_start.checked_add(padded) {
            Some(next) => next,
            None => break,
        };
    }

    let fmt = audio_format.ok_or_else(|| "WAV missing fmt chunk.".to_string())?;
    let ch = channels.ok_or_else(|| "WAV missing channel count.".to_string())?;
    let sr = sample_rate.ok_or_else(|| "WAV missing sample rate.".to_string())?;
    let bps = bits_per_sample.ok_or_else(|| "WAV missing bit depth.".to_string())?;
    let doff = data_offset.ok_or_else(|| "WAV missing data chunk.".to_string())?;
    let dlen = data_len.unwrap_or(0);
    if fmt != 1 || bps != 16 || ch == 0 || sr == 0 {
        return Err(format!(
            "Unsupported WAV format (fmt={fmt}, ch={ch}, rate={sr}, bits={bps})."
        ));
    }
    Ok(WavSpec {
        sample_rate: sr,
        channels: ch,
        bits_per_sample: bps,
        data_offset: doff,
        data_len: dlen,
    })
}

pub struct NativeAudioPlayer {
    stop: Arc<AtomicBool>,
    finished: Arc<AtomicBool>,
    stream: PwPlaybackStream,
    worker: Option<JoinHandle<()>>,
}

impl NativeAudioPlayer {
    pub fn play_wav_file(path: &Path) -> Result<Self, String> {
        let mut bytes = Vec::new();
        File::open(path)
            .and_then(|mut f| f.read_to_end(&mut bytes))
            .map_err(|e| format!("Failed reading WAV file: {e}"))?;
        let spec = parse_wav_spec(&bytes)?;
        let pcm = bytes[spec.data_offset..spec.data_offset + spec.data_len].to_vec();
        let latency_frames = (spec.sample_rate / 20).max(256);
        let stream = PwPlaybackStream::open(
            "nova-tts",
            spec.sample_rate,
            spec.channels as u32,
            None,
            latency_frames,
        )?;
        let stop = Arc::new(AtomicBool::new(false));
        let finished = Arc::new(AtomicBool::new(false));
        let stop_bg = Arc::clone(&stop);
        let finished_bg = Arc::clone(&finished);
        let stream_bg = stream.clone();

        let worker = thread::spawn(move || {
            stream_bg.write_all_pcm(&pcm, &stop_bg);
            stream_bg.wait_drain(&stop_bg);
            stream_bg.close();
            finished_bg.store(true, Ordering::SeqCst);
        });

        Ok(Self {
            stop,
            finished,
            stream,
            worker: Some(worker),
        })
    }

    pub fn is_finished(&self) -> bool {
        self.finished.load(Ordering::SeqCst)
    }

    pub fn stop(&mut self) {
        self.stop.store(true, Ordering::SeqCst);
        self.stream.flush();
        self.stream.close();
        if let Some(handle) = self.worker.take() {
            let _ = handle.join();
        }
        self.finished.store(true, Ordering::SeqCst);
    }
}

impl Drop for NativeAudioPlayer {
    fn drop(&mut self) {
        self.stop();
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn build_test_wav(sample_rate: u32, channels: u16, pcm: &[u8]) -> Vec<u8> {
        let mut out = Vec::with_capacity(44 + pcm.len());
        let byte_rate = sample_rate * channels as u32 * 2;
        let block_align = channels * 2;
        out.extend_from_slice(b"RIFF");
        out.extend_from_slice(&((36 + pcm.len()) as u32).to_le_bytes());
        out.extend_from_slice(b"WAVEfmt ");
        out.extend_from_slice(&16u32.to_le_bytes());
        out.extend_from_slice(&1u16.to_le_bytes());
        out.extend_from_slice(&channels.to_le_bytes());
        out.extend_from_slice(&sample_rate.to_le_bytes());
        out.extend_from_slice(&byte_rate.to_le_bytes());
        out.extend_from_slice(&block_align.to_le_bytes());
        out.extend_from_slice(&16u16.to_le_bytes());
        out.extend_from_slice(b"data");
        out.extend_from_slice(&(pcm.len() as u32).to_le_bytes());
        out.extend_from_slice(pcm);
        out
    }

    #[test]
    fn parses_metadata_default_name_json() {
        assert_eq!(
            parse_metadata_default_name(r#"{"name":"alsa_output.pci-0000_00_1f.3.analog-stereo"}"#),
            Some("alsa_output.pci-0000_00_1f.3.analog-stereo".to_string())
        );
        assert_eq!(parse_metadata_default_name(""), None);
        assert_eq!(parse_metadata_default_name("{}"), None);
        assert_eq!(parse_metadata_default_name("not-json"), None);
    }

    #[test]
    fn parses_wav_header_for_native_playback() {
        let pcm = vec![0u8; 320];
        let wav = build_test_wav(24000, 1, &pcm);
        let spec = parse_wav_spec(&wav).unwrap();
        assert_eq!(spec.sample_rate, 24000);
        assert_eq!(spec.channels, 1);
        assert_eq!(spec.bits_per_sample, 16);
        assert_eq!(spec.data_offset, 44);
        assert_eq!(spec.data_len, 320);
        assert!(parse_wav_spec(b"BAD").is_err());
    }

    #[test]
    fn live_pipewire_lists_audio_devices() {
        if std::env::var_os("XDG_RUNTIME_DIR").is_none() {
            return;
        }
        let Ok(devs) = list_audio_devices() else {
            return;
        };
        assert!(!devs.sinks.is_empty(), "expected >= 1 PipeWire sink");
        assert!(devs.sources.iter().all(|s| !s.name.ends_with(".monitor")));
    }

    #[test]
    fn live_pipewire_playback_open_write_flush_close() {
        if std::env::var_os("XDG_RUNTIME_DIR").is_none() || list_audio_devices().is_err() {
            return;
        }
        let pb = PwPlaybackStream::open("nova-unit-test", 24000, 1, None, 1024).unwrap();
        let silence = vec![0u8; 4800];
        let wrote = pb.write_some(&silence);
        assert!(wrote > 0);
        pb.flush();
        assert_eq!(pb.queued_bytes(), 0);
        pb.close();
        assert!(pb.is_closed());
    }

    #[test]
    fn live_pipewire_capture_targets_nova_voice_clean() {
        if std::env::var_os("XDG_RUNTIME_DIR").is_none() {
            return;
        }
        let Ok(devs) = list_audio_devices() else {
            return;
        };
        if !devs.sources.iter().any(|s| s.name == "nova_voice_clean") {
            eprintln!("Skipping: nova_voice_clean not present");
            return;
        }
        let (mut cap, mut reader) = PwCaptureStream::open_sync(
            "nova-live-mic-test",
            16_000,
            1,
            Some("nova_voice_clean"),
            false,
            320,
        )
        .expect("open nova_voice_clean capture");
        std::thread::sleep(Duration::from_millis(250));
        let mut buf = vec![0u8; 4096];
        let n = reader.read(&mut buf).unwrap_or(0);
        let links = std::process::Command::new("pw-link")
            .arg("-l")
            .output()
            .map(|o| String::from_utf8_lossy(&o.stdout).to_string())
            .unwrap_or_default();
        let mut matched = Vec::new();
        let mut cur_src = String::new();
        for l in links.lines() {
            if !l.starts_with("  |") {
                cur_src = l.trim().to_string();
            } else if l.contains("nova-live-mic-test") {
                matched.push(format!("{cur_src} {l}"));
            }
        }
        eprintln!("read_bytes={n} links={matched:?}");
        cap.stop();
        assert!(n > 0, "expected audio bytes from nova_voice_clean");
        assert!(
            matched.iter().any(|l| l.contains("nova_voice_clean")),
            "expected nova-live-mic-test linked to nova_voice_clean, got: {matched:?}"
        );
    }
}
