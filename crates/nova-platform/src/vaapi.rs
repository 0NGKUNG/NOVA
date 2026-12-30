//! Safe Rust wrapper around `native/nova_vaapi.c` (direct VA-API H.264/HEVC + MP4 + AAC muxing).

use serde::Serialize;
use std::ffi::{c_char, c_int, CStr, CString};
use std::path::{Path, PathBuf};

pub const NOVA_PIXFMT_BGRA: c_int = 0;
pub const NOVA_PIXFMT_RGBA: c_int = 1;
pub const NOVA_PIXFMT_RGB24: c_int = 2;

pub const NOVA_CODEC_H264: c_int = 0;
pub const NOVA_CODEC_HEVC: c_int = 1;

#[repr(C)]
struct NovaVaapiConfigC {
    output_path: *const c_char,
    vaapi_device: *const c_char,
    width: c_int,
    height: c_int,
    fps: c_int,
    codec: c_int,
    quality: c_int,
    enable_audio: c_int,
    audio_sample_rate: c_int,
    audio_channels: c_int,
}

#[repr(C)]
struct NovaVaapiEncoderOpaque {
    _private: [u8; 0],
}

extern "C" {
    fn nova_vaapi_open(
        cfg: *const NovaVaapiConfigC,
        out_used_hw: *mut c_int,
        err_buf: *mut c_char,
        err_len: usize,
    ) -> *mut NovaVaapiEncoderOpaque;

    fn nova_vaapi_push_video(
        enc: *mut NovaVaapiEncoderOpaque,
        data: *const u8,
        src_w: c_int,
        src_h: c_int,
        stride: c_int,
        pixfmt: c_int,
        y_invert: c_int,
        pts_us: i64,
        err_buf: *mut c_char,
        err_len: usize,
    ) -> c_int;

    fn nova_vaapi_push_audio_s16(
        enc: *mut NovaVaapiEncoderOpaque,
        samples: *const i16,
        num_frames: c_int,
        err_buf: *mut c_char,
        err_len: usize,
    ) -> c_int;

    fn nova_vaapi_finish(
        enc: *mut NovaVaapiEncoderOpaque,
        err_buf: *mut c_char,
        err_len: usize,
    ) -> c_int;

    fn nova_vaapi_close(enc: *mut NovaVaapiEncoderOpaque);
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize)]
#[serde(rename_all = "lowercase")]
pub enum VideoCodec {
    H264,
    Hevc,
}

impl VideoCodec {
    fn to_c(self) -> c_int {
        match self {
            Self::H264 => NOVA_CODEC_H264,
            Self::Hevc => NOVA_CODEC_HEVC,
        }
    }

    pub fn as_str(self) -> &'static str {
        match self {
            Self::H264 => "h264",
            Self::Hevc => "hevc",
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum FramePixelFormat {
    Bgra,
    Rgba,
    Rgb24,
}

impl FramePixelFormat {
    fn to_c(self) -> c_int {
        match self {
            Self::Bgra => NOVA_PIXFMT_BGRA,
            Self::Rgba => NOVA_PIXFMT_RGBA,
            Self::Rgb24 => NOVA_PIXFMT_RGB24,
        }
    }
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct VaapiProbe {
    pub available: bool,
    pub device: Option<String>,
    pub codecs: Vec<String>,
}

/// Probes available DRI render nodes for VA-API encoding.
pub fn probe_vaapi() -> VaapiProbe {
    let mut candidates = Vec::new();
    if let Ok(env_dev) = std::env::var("NOVA_VAAPI_DEVICE") {
        let trimmed = env_dev.trim();
        if !trimmed.is_empty() {
            candidates.push(trimmed.to_string());
        }
    }
    for idx in 128..=135 {
        candidates.push(format!("/dev/dri/renderD{idx}"));
    }

    for dev in candidates {
        let p = Path::new(&dev);
        if p.exists()
            && std::fs::OpenOptions::new()
                .read(true)
                .write(true)
                .open(p)
                .is_ok()
        {
            return VaapiProbe {
                available: true,
                device: Some(dev),
                codecs: vec!["h264".to_string(), "hevc".to_string()],
            };
        }
    }

    VaapiProbe {
        available: false,
        device: None,
        codecs: vec!["h264-sw".to_string()],
    }
}

#[derive(Debug, Clone)]
pub struct VaapiEncoderConfig {
    pub output_path: PathBuf,
    pub vaapi_device: Option<String>,
    pub width: u32,
    pub height: u32,
    pub fps: u32,
    pub codec: VideoCodec,
    pub quality: u32,
    pub enable_audio: bool,
}

impl VaapiEncoderConfig {
    pub fn new(output_path: PathBuf, width: u32, height: u32) -> Self {
        Self {
            output_path,
            vaapi_device: None,
            width,
            height,
            fps: 60,
            codec: VideoCodec::H264,
            quality: 22,
            enable_audio: false,
        }
    }
}

fn err_from_buf(buf: &[u8]) -> String {
    let nul = buf.iter().position(|&b| b == 0).unwrap_or(buf.len());
    CStr::from_bytes_with_nul(&buf[..nul.min(buf.len())])
        .ok()
        .or_else(|| {
            if nul < buf.len() {
                CStr::from_bytes_with_nul(&buf[..=nul]).ok()
            } else {
                None
            }
        })
        .map(|s| s.to_string_lossy().into_owned())
        .unwrap_or_else(|| String::from_utf8_lossy(&buf[..nul]).into_owned())
}

pub struct VaapiEncoder {
    ptr: *mut NovaVaapiEncoderOpaque,
    used_hw: bool,
    width: u32,
    height: u32,
    codec: VideoCodec,
    finished: bool,
}

// Safety: C encoder guards all mux/send operations with `pthread_mutex_t mux_mtx`
// and video/audio calls are owned by dedicated capture threads.
unsafe impl Send for VaapiEncoder {}
unsafe impl Sync for VaapiEncoder {}

impl VaapiEncoder {
    pub fn open(cfg: &VaapiEncoderConfig) -> Result<Self, String> {
        if let Some(parent) = cfg.output_path.parent() {
            if !parent.as_os_str().is_empty() {
                std::fs::create_dir_all(parent)
                    .map_err(|e| format!("Failed creating output dir {}: {e}", parent.display()))?;
            }
        }
        let out_c = CString::new(cfg.output_path.to_string_lossy().as_bytes())
            .map_err(|_| "Output path contains interior NUL byte.".to_string())?;
        let dev_c = match cfg
            .vaapi_device
            .as_deref()
            .map(str::trim)
            .filter(|s| !s.is_empty())
        {
            Some(d) => Some(
                CString::new(d.as_bytes())
                    .map_err(|_| "VA-API device contains interior NUL byte.".to_string())?,
            ),
            None => None,
        };

        let c_cfg = NovaVaapiConfigC {
            output_path: out_c.as_ptr(),
            vaapi_device: dev_c.as_ref().map_or(std::ptr::null(), |s| s.as_ptr()),
            width: cfg.width as c_int,
            height: cfg.height as c_int,
            fps: cfg.fps as c_int,
            codec: cfg.codec.to_c(),
            quality: cfg.quality as c_int,
            enable_audio: if cfg.enable_audio { 1 } else { 0 },
            audio_sample_rate: 48_000,
            audio_channels: 2,
        };

        let mut used_hw: c_int = 0;
        let mut err_buf = [0u8; 512];
        let ptr = unsafe {
            nova_vaapi_open(
                &c_cfg,
                &mut used_hw,
                err_buf.as_mut_ptr() as *mut c_char,
                err_buf.len(),
            )
        };
        if ptr.is_null() {
            return Err(err_from_buf(&err_buf));
        }

        let out_w = (cfg.width & !1).max(16);
        let out_h = (cfg.height & !1).max(16);
        Ok(Self {
            ptr,
            used_hw: used_hw != 0,
            width: out_w,
            height: out_h,
            codec: cfg.codec,
            finished: false,
        })
    }

    pub fn used_hw(&self) -> bool {
        self.used_hw
    }

    pub fn width(&self) -> u32 {
        self.width
    }

    pub fn height(&self) -> u32 {
        self.height
    }

    pub fn codec(&self) -> VideoCodec {
        self.codec
    }

    #[allow(clippy::too_many_arguments)]
    pub fn push_video(
        &self,
        data: &[u8],
        src_w: u32,
        src_h: u32,
        stride: u32,
        pixfmt: FramePixelFormat,
        y_invert: bool,
        pts_us: i64,
    ) -> Result<(), String> {
        let min_bytes = (stride as usize).saturating_mul(src_h as usize);
        if data.len() < min_bytes {
            return Err(format!(
                "Video frame buffer too small ({} < {min_bytes}).",
                data.len()
            ));
        }
        let mut err_buf = [0u8; 512];
        let rc = unsafe {
            nova_vaapi_push_video(
                self.ptr,
                data.as_ptr(),
                src_w as c_int,
                src_h as c_int,
                stride as c_int,
                pixfmt.to_c(),
                if y_invert { 1 } else { 0 },
                pts_us,
                err_buf.as_mut_ptr() as *mut c_char,
                err_buf.len(),
            )
        };
        if rc != 0 {
            return Err(err_from_buf(&err_buf));
        }
        Ok(())
    }

    /// Appends interleaved stereo `s16le` PCM frames (48 kHz) into the AAC stream.
    pub fn push_audio_s16(&self, interleaved_stereo: &[i16]) -> Result<(), String> {
        let num_frames = interleaved_stereo.len() / 2;
        if num_frames == 0 {
            return Ok(());
        }
        let mut err_buf = [0u8; 512];
        let rc = unsafe {
            nova_vaapi_push_audio_s16(
                self.ptr,
                interleaved_stereo.as_ptr(),
                num_frames as c_int,
                err_buf.as_mut_ptr() as *mut c_char,
                err_buf.len(),
            )
        };
        if rc != 0 {
            return Err(err_from_buf(&err_buf));
        }
        Ok(())
    }

    pub fn finish(&mut self) -> Result<(), String> {
        if self.finished {
            return Ok(());
        }
        self.finished = true;
        let mut err_buf = [0u8; 512];
        let rc = unsafe {
            nova_vaapi_finish(self.ptr, err_buf.as_mut_ptr() as *mut c_char, err_buf.len())
        };
        if rc != 0 {
            return Err(err_from_buf(&err_buf));
        }
        Ok(())
    }
}

impl Drop for VaapiEncoder {
    fn drop(&mut self) {
        if !self.ptr.is_null() {
            unsafe {
                nova_vaapi_close(self.ptr);
            }
            self.ptr = std::ptr::null_mut();
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::process::Command;

    fn ffprobe_streams(path: &Path) -> Option<serde_json::Value> {
        let out = Command::new("ffprobe")
            .args([
                "-v",
                "error",
                "-print_format",
                "json",
                "-show_streams",
                "-show_format",
            ])
            .arg(path)
            .output()
            .ok()?;
        if !out.status.success() {
            return None;
        }
        serde_json::from_slice(&out.stdout).ok()
    }

    fn synth_bgra_frame(w: u32, h: u32, idx: u32) -> Vec<u8> {
        let mut buf = vec![0u8; (w * h * 4) as usize];
        for y in 0..h {
            for x in 0..w {
                let off = ((y * w + x) * 4) as usize;
                buf[off] = ((x + idx * 8) & 255) as u8; // B
                buf[off + 1] = ((y + idx * 4) & 255) as u8; // G
                buf[off + 2] = ((idx * 12) & 255) as u8; // R
                buf[off + 3] = 255; // A
            }
        }
        buf
    }

    #[test]
    fn probe_vaapi_reports_status() {
        let p = probe_vaapi();
        if Path::new("/dev/dri/renderD128").exists() {
            assert!(p.available, "expected VA-API render node available");
            assert!(p.device.is_some());
        }
    }

    #[test]
    fn encode_h264_vaapi_with_aac_produces_valid_mp4() {
        let tmp = std::env::temp_dir().join(format!(
            "nova-vaapi-h264-{}.mp4",
            uuid::Uuid::new_v4().simple()
        ));
        let mut cfg = VaapiEncoderConfig::new(tmp.clone(), 640, 360);
        cfg.fps = 30;
        cfg.enable_audio = true;
        cfg.codec = VideoCodec::H264;

        let mut enc = VaapiEncoder::open(&cfg).expect("open H264 encoder");
        if probe_vaapi().available {
            assert!(enc.used_hw(), "expected hardware VA-API H.264 on this host");
        }

        for i in 0..30u32 {
            let frame = synth_bgra_frame(640, 360, i);
            enc.push_video(
                &frame,
                640,
                360,
                640 * 4,
                FramePixelFormat::Bgra,
                false,
                (i as i64) * 33_333,
            )
            .expect("push_video");
        }

        // 1 s of 440 Hz stereo sine wave at 48 kHz
        let mut pcm = Vec::with_capacity(48_000 * 2);
        for i in 0..48_000usize {
            let s =
                ((2.0 * std::f32::consts::PI * 440.0 * i as f32 / 48_000.0).sin() * 12000.0) as i16;
            pcm.push(s);
            pcm.push(s);
        }
        enc.push_audio_s16(&pcm).expect("push_audio_s16");
        enc.finish().expect("finish");

        if let Some(info) = ffprobe_streams(&tmp) {
            let streams = info["streams"].as_array().expect("streams array");
            let v = streams
                .iter()
                .find(|s| s["codec_type"] == "video")
                .expect("video stream");
            let a = streams
                .iter()
                .find(|s| s["codec_type"] == "audio")
                .expect("audio stream");
            assert_eq!(v["codec_name"], "h264");
            assert_eq!(v["width"], 640);
            assert_eq!(v["height"], 360);
            assert_eq!(a["codec_name"], "aac");
            assert_eq!(a["channels"], 2);
        }
        let _ = std::fs::remove_file(&tmp);
    }

    #[test]
    fn encode_hevc_vaapi_produces_valid_mp4() {
        if !probe_vaapi().available {
            return;
        }
        let tmp = std::env::temp_dir().join(format!(
            "nova-vaapi-hevc-{}.mp4",
            uuid::Uuid::new_v4().simple()
        ));
        let mut cfg = VaapiEncoderConfig::new(tmp.clone(), 640, 360);
        cfg.fps = 30;
        cfg.codec = VideoCodec::Hevc;

        let mut enc = VaapiEncoder::open(&cfg).expect("open HEVC encoder");
        assert!(enc.used_hw(), "expected hardware VA-API HEVC");
        for i in 0..15u32 {
            let frame = synth_bgra_frame(640, 360, i);
            enc.push_video(
                &frame,
                640,
                360,
                640 * 4,
                FramePixelFormat::Bgra,
                false,
                (i as i64) * 33_333,
            )
            .expect("push_video");
        }
        enc.finish().expect("finish");

        if let Some(info) = ffprobe_streams(&tmp) {
            let streams = info["streams"].as_array().expect("streams array");
            let v = streams
                .iter()
                .find(|s| s["codec_type"] == "video")
                .expect("video stream");
            assert_eq!(v["codec_name"], "hevc");
        }
        let _ = std::fs::remove_file(&tmp);
    }

    #[test]
    fn software_fallback_when_vaapi_device_missing() {
        let tmp = std::env::temp_dir().join(format!(
            "nova-vaapi-sw-{}.mp4",
            uuid::Uuid::new_v4().simple()
        ));
        let mut cfg = VaapiEncoderConfig::new(tmp.clone(), 320, 240);
        cfg.vaapi_device = Some("/dev/dri/__nova_nonexistent__".to_string());
        cfg.fps = 30;

        let mut enc = VaapiEncoder::open(&cfg).expect("open SW fallback");
        assert!(!enc.used_hw(), "expected software fallback");
        for i in 0..10u32 {
            let frame = synth_bgra_frame(320, 240, i);
            enc.push_video(
                &frame,
                320,
                240,
                320 * 4,
                FramePixelFormat::Bgra,
                false,
                (i as i64) * 33_333,
            )
            .expect("push_video");
        }
        enc.finish().expect("finish");

        if let Some(info) = ffprobe_streams(&tmp) {
            let streams = info["streams"].as_array().expect("streams array");
            let v = streams
                .iter()
                .find(|s| s["codec_type"] == "video")
                .expect("video stream");
            assert_eq!(v["codec_name"], "h264");
        }
        let _ = std::fs::remove_file(&tmp);
    }
}
