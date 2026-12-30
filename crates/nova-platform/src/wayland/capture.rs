//! Native Wayland screen capture via `zwlr_screencopy_manager_v1` + `wl_shm` + pure-Rust image encoding.

use super::{connect_wayland, create_shm_file};
use image::codecs::jpeg::JpegEncoder;
use image::codecs::png::PngEncoder;
use image::imageops::{
    crop_imm, flip_horizontal, resize, rotate180, rotate270, rotate90, FilterType,
};
use image::{ExtendedColorType, ImageEncoder, Rgb, RgbImage};
use memmap2::Mmap;
use std::collections::HashMap;
use std::os::fd::AsFd;
use wayland_client::globals::{registry_queue_init, GlobalListContents};
use wayland_client::protocol::{wl_buffer, wl_output, wl_registry, wl_shm, wl_shm_pool};
use wayland_client::{delegate_noop, Connection, Dispatch, Proxy, QueueHandle, WEnum};
use wayland_protocols::xdg::xdg_output::zv1::client::{zxdg_output_manager_v1, zxdg_output_v1};
use wayland_protocols_wlr::screencopy::v1::client::{
    zwlr_screencopy_frame_v1, zwlr_screencopy_manager_v1,
};

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct LogicalRect {
    pub x: i32,
    pub y: i32,
    pub width: i32,
    pub height: i32,
}

impl LogicalRect {
    pub fn intersects(&self, other: &LogicalRect) -> bool {
        self.width > 0
            && self.height > 0
            && other.width > 0
            && other.height > 0
            && self.x < other.x + other.width
            && self.x + self.width > other.x
            && self.y < other.y + other.height
            && self.y + self.height > other.y
    }

    pub fn right(&self) -> i32 {
        self.x + self.width
    }

    pub fn bottom(&self) -> i32 {
        self.y + self.height
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum CaptureTarget {
    Output(String),
    Region(LogicalRect),
    All,
}

pub struct CapturedImage {
    pub rgb: RgbImage,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ShmPixelFormat {
    Xrgb8888,
    Argb8888,
    Xbgr8888,
    Abgr8888,
    Bgrx8888,
    Bgra8888,
    Rgbx8888,
    Rgba8888,
    Xrgb2101010,
    Argb2101010,
    Xbgr2101010,
    Abgr2101010,
}

impl ShmPixelFormat {
    fn from_wl(fmt: wl_shm::Format) -> Option<Self> {
        match fmt {
            wl_shm::Format::Xrgb8888 => Some(Self::Xrgb8888),
            wl_shm::Format::Argb8888 => Some(Self::Argb8888),
            wl_shm::Format::Xbgr8888 => Some(Self::Xbgr8888),
            wl_shm::Format::Abgr8888 => Some(Self::Abgr8888),
            wl_shm::Format::Bgrx8888 => Some(Self::Bgrx8888),
            wl_shm::Format::Bgra8888 => Some(Self::Bgra8888),
            wl_shm::Format::Rgbx8888 => Some(Self::Rgbx8888),
            wl_shm::Format::Rgba8888 => Some(Self::Rgba8888),
            wl_shm::Format::Xrgb2101010 => Some(Self::Xrgb2101010),
            wl_shm::Format::Argb2101010 => Some(Self::Argb2101010),
            wl_shm::Format::Xbgr2101010 => Some(Self::Xbgr2101010),
            wl_shm::Format::Abgr2101010 => Some(Self::Abgr2101010),
            _ => None,
        }
    }

    fn to_wl(self) -> wl_shm::Format {
        match self {
            Self::Xrgb8888 => wl_shm::Format::Xrgb8888,
            Self::Argb8888 => wl_shm::Format::Argb8888,
            Self::Xbgr8888 => wl_shm::Format::Xbgr8888,
            Self::Abgr8888 => wl_shm::Format::Abgr8888,
            Self::Bgrx8888 => wl_shm::Format::Bgrx8888,
            Self::Bgra8888 => wl_shm::Format::Bgra8888,
            Self::Rgbx8888 => wl_shm::Format::Rgbx8888,
            Self::Rgba8888 => wl_shm::Format::Rgba8888,
            Self::Xrgb2101010 => wl_shm::Format::Xrgb2101010,
            Self::Argb2101010 => wl_shm::Format::Argb2101010,
            Self::Xbgr2101010 => wl_shm::Format::Xbgr2101010,
            Self::Abgr2101010 => wl_shm::Format::Abgr2101010,
        }
    }

    fn priority(self) -> u8 {
        match self {
            Self::Xrgb8888 => 0,
            Self::Argb8888 => 1,
            Self::Xbgr8888 => 2,
            Self::Abgr8888 => 3,
            Self::Bgrx8888 => 4,
            Self::Bgra8888 => 5,
            Self::Rgbx8888 => 6,
            Self::Rgba8888 => 7,
            Self::Xrgb2101010 => 8,
            Self::Argb2101010 => 9,
            Self::Xbgr2101010 => 10,
            Self::Abgr2101010 => 11,
        }
    }
}

/// Parses `grim -g` geometry strings like `"100,200 800x600"` or `"-1920,0 1920x1080"`.
pub fn parse_geometry_str(geom: &str) -> Result<LogicalRect, String> {
    let trimmed = geom.trim();
    let (pos_part, size_part) = trimmed
        .split_once(' ')
        .ok_or_else(|| format!("Invalid geometry '{trimmed}': expected 'x,y WxH'."))?;
    let (xs, ys) = pos_part
        .trim()
        .split_once(',')
        .ok_or_else(|| format!("Invalid geometry position '{pos_part}'."))?;
    let (ws, hs) = size_part
        .trim()
        .split_once('x')
        .ok_or_else(|| format!("Invalid geometry size '{size_part}'."))?;
    let x: i32 = xs
        .trim()
        .parse()
        .map_err(|_| format!("Invalid geometry x '{xs}'."))?;
    let y: i32 = ys
        .trim()
        .parse()
        .map_err(|_| format!("Invalid geometry y '{ys}'."))?;
    let width: i32 = ws
        .trim()
        .parse()
        .map_err(|_| format!("Invalid geometry width '{ws}'."))?;
    let height: i32 = hs
        .trim()
        .parse()
        .map_err(|_| format!("Invalid geometry height '{hs}'."))?;
    if width <= 0 || height <= 0 {
        return Err("Geometry width and height must be positive.".to_string());
    }
    Ok(LogicalRect {
        x,
        y,
        width,
        height,
    })
}

/// Converts a raw 32-bit-per-pixel Wayland SHM buffer (little-endian) into an `RgbImage`.
pub fn convert_shm_to_rgb(
    data: &[u8],
    width: u32,
    height: u32,
    stride: u32,
    format: ShmPixelFormat,
    y_invert: bool,
) -> Result<RgbImage, String> {
    if width == 0 || height == 0 {
        return Err("SHM buffer dimensions must be positive.".to_string());
    }
    let min_row_bytes = (width as usize)
        .checked_mul(4)
        .ok_or_else(|| "SHM row byte count overflow.".to_string())?;
    if (stride as usize) < min_row_bytes {
        return Err(format!(
            "SHM stride ({stride}) is smaller than row width bytes ({min_row_bytes})."
        ));
    }
    let needed = (stride as usize)
        .checked_mul(height as usize)
        .ok_or_else(|| "SHM buffer size overflow.".to_string())?;
    if data.len() < needed {
        return Err(format!(
            "SHM buffer too small: got {} bytes, need {needed}.",
            data.len()
        ));
    }

    let mut out = RgbImage::new(width, height);
    let stride_u = stride as usize;
    for y in 0..height {
        let src_y = if y_invert { height - 1 - y } else { y };
        let row = &data[src_y as usize * stride_u..src_y as usize * stride_u + min_row_bytes];
        for x in 0..width {
            let off = x as usize * 4;
            let [b0, b1, b2, b3] = [row[off], row[off + 1], row[off + 2], row[off + 3]];
            let (r, g, b) = match format {
                ShmPixelFormat::Xrgb8888 | ShmPixelFormat::Argb8888 => (b2, b1, b0),
                ShmPixelFormat::Xbgr8888 | ShmPixelFormat::Abgr8888 => (b0, b1, b2),
                ShmPixelFormat::Bgrx8888 | ShmPixelFormat::Bgra8888 => (b1, b2, b3),
                ShmPixelFormat::Rgbx8888 | ShmPixelFormat::Rgba8888 => (b3, b2, b1),
                ShmPixelFormat::Xrgb2101010 | ShmPixelFormat::Argb2101010 => {
                    let px = u32::from_le_bytes([b0, b1, b2, b3]);
                    (
                        (((px >> 20) & 0x3ff) >> 2) as u8,
                        (((px >> 10) & 0x3ff) >> 2) as u8,
                        ((px & 0x3ff) >> 2) as u8,
                    )
                }
                ShmPixelFormat::Xbgr2101010 | ShmPixelFormat::Abgr2101010 => {
                    let px = u32::from_le_bytes([b0, b1, b2, b3]);
                    (
                        ((px & 0x3ff) >> 2) as u8,
                        (((px >> 10) & 0x3ff) >> 2) as u8,
                        (((px >> 20) & 0x3ff) >> 2) as u8,
                    )
                }
            };
            out.put_pixel(x, y, Rgb([r, g, b]));
        }
    }
    Ok(out)
}

fn apply_output_transform(img: RgbImage, transform: wl_output::Transform) -> RgbImage {
    match transform {
        wl_output::Transform::Normal => img,
        wl_output::Transform::_90 => rotate90(&img),
        wl_output::Transform::_180 => rotate180(&img),
        wl_output::Transform::_270 => rotate270(&img),
        wl_output::Transform::Flipped => flip_horizontal(&img),
        wl_output::Transform::Flipped90 => rotate90(&flip_horizontal(&img)),
        wl_output::Transform::Flipped180 => rotate180(&flip_horizontal(&img)),
        wl_output::Transform::Flipped270 => rotate270(&flip_horizontal(&img)),
        _ => img,
    }
}

fn maybe_resize(img: &RgbImage, scale: f32) -> std::borrow::Cow<'_, RgbImage> {
    if !scale.is_finite() || scale <= 0.0 || (scale - 1.0).abs() <= 0.01 {
        return std::borrow::Cow::Borrowed(img);
    }
    let clamped = scale.clamp(0.05, 4.0);
    let new_w = ((img.width() as f32 * clamped).round() as u32).max(1);
    let new_h = ((img.height() as f32 * clamped).round() as u32).max(1);
    std::borrow::Cow::Owned(resize(img, new_w, new_h, FilterType::Triangle))
}

pub fn encode_rgb_jpeg(img: &RgbImage, scale: f32, quality: u8) -> Result<Vec<u8>, String> {
    let target = maybe_resize(img, scale);
    let mut buf = Vec::new();
    let enc = JpegEncoder::new_with_quality(&mut buf, quality.clamp(1, 100));
    enc.write_image(
        target.as_raw(),
        target.width(),
        target.height(),
        ExtendedColorType::Rgb8,
    )
    .map_err(|e| format!("Failed encoding JPEG: {e}"))?;
    Ok(buf)
}

pub fn encode_rgb_png(img: &RgbImage) -> Result<Vec<u8>, String> {
    let mut buf = Vec::new();
    let enc = PngEncoder::new(&mut buf);
    enc.write_image(
        img.as_raw(),
        img.width(),
        img.height(),
        ExtendedColorType::Rgb8,
    )
    .map_err(|e| format!("Failed encoding PNG: {e}"))?;
    Ok(buf)
}

pub fn encode_rgb_ppm(img: &RgbImage, scale: f32) -> Result<Vec<u8>, String> {
    let target = maybe_resize(img, scale);
    let header = format!("P6\n{} {}\n255\n", target.width(), target.height());
    let raw = target.as_raw();
    let mut buf = Vec::with_capacity(header.len() + raw.len());
    buf.extend_from_slice(header.as_bytes());
    buf.extend_from_slice(raw);
    Ok(buf)
}

#[derive(Clone)]
struct OutputInfo {
    proxy: wl_output::WlOutput,
    name: String,
    wl_x: i32,
    wl_y: i32,
    logical_x: Option<i32>,
    logical_y: Option<i32>,
    logical_w: Option<i32>,
    logical_h: Option<i32>,
    mode_w: i32,
    mode_h: i32,
    scale: i32,
    transform: wl_output::Transform,
}

impl OutputInfo {
    fn new(proxy: wl_output::WlOutput) -> Self {
        Self {
            proxy,
            name: String::new(),
            wl_x: 0,
            wl_y: 0,
            logical_x: None,
            logical_y: None,
            logical_w: None,
            logical_h: None,
            mode_w: 0,
            mode_h: 0,
            scale: 1,
            transform: wl_output::Transform::Normal,
        }
    }

    fn logical_rect(&self) -> LogicalRect {
        let s = self.scale.max(1);
        let x = self.logical_x.unwrap_or(self.wl_x);
        let y = self.logical_y.unwrap_or(self.wl_y);
        let (fallback_w, fallback_h) = match self.transform {
            wl_output::Transform::_90
            | wl_output::Transform::_270
            | wl_output::Transform::Flipped90
            | wl_output::Transform::Flipped270 => (self.mode_h / s, self.mode_w / s),
            _ => (self.mode_w / s, self.mode_h / s),
        };
        LogicalRect {
            x,
            y,
            width: self.logical_w.unwrap_or(fallback_w),
            height: self.logical_h.unwrap_or(fallback_h),
        }
    }
}

#[derive(Clone, Copy)]
struct ShmBufferOffer {
    format: ShmPixelFormat,
    width: u32,
    height: u32,
    stride: u32,
}

#[derive(Default)]
struct FrameState {
    offers: Vec<ShmBufferOffer>,
    buffer_done: bool,
    y_invert: bool,
    ready: bool,
    failed: bool,
}

struct CaptureState {
    outputs: Vec<OutputInfo>,
    xdg_to_output_idx: HashMap<u32, usize>,
    frame: FrameState,
}

delegate_noop!(CaptureState: ignore wl_shm::WlShm);
delegate_noop!(CaptureState: ignore wl_shm_pool::WlShmPool);
delegate_noop!(CaptureState: ignore wl_buffer::WlBuffer);
delegate_noop!(CaptureState: ignore zxdg_output_manager_v1::ZxdgOutputManagerV1);
delegate_noop!(CaptureState: ignore zwlr_screencopy_manager_v1::ZwlrScreencopyManagerV1);

impl Dispatch<wl_registry::WlRegistry, GlobalListContents> for CaptureState {
    fn event(
        _state: &mut Self,
        _proxy: &wl_registry::WlRegistry,
        _event: wl_registry::Event,
        _data: &GlobalListContents,
        _conn: &Connection,
        _qh: &QueueHandle<Self>,
    ) {
    }
}

impl Dispatch<wl_output::WlOutput, usize> for CaptureState {
    fn event(
        state: &mut Self,
        _proxy: &wl_output::WlOutput,
        event: wl_output::Event,
        idx: &usize,
        _conn: &Connection,
        _qh: &QueueHandle<Self>,
    ) {
        let Some(out) = state.outputs.get_mut(*idx) else {
            return;
        };
        match event {
            wl_output::Event::Geometry {
                x, y, transform, ..
            } => {
                out.wl_x = x;
                out.wl_y = y;
                if let WEnum::Value(tf) = transform {
                    out.transform = tf;
                }
            }
            wl_output::Event::Mode {
                flags: WEnum::Value(f),
                width,
                height,
                ..
            } if f.contains(wl_output::Mode::Current) => {
                out.mode_w = width;
                out.mode_h = height;
            }
            wl_output::Event::Scale { factor } => {
                out.scale = factor.max(1);
            }
            wl_output::Event::Name { name } if out.name.is_empty() => {
                out.name = name;
            }
            _ => {}
        }
    }
}

impl Dispatch<zxdg_output_v1::ZxdgOutputV1, ()> for CaptureState {
    fn event(
        state: &mut Self,
        proxy: &zxdg_output_v1::ZxdgOutputV1,
        event: zxdg_output_v1::Event,
        _data: &(),
        _conn: &Connection,
        _qh: &QueueHandle<Self>,
    ) {
        let Some(&idx) = state.xdg_to_output_idx.get(&proxy.id().protocol_id()) else {
            return;
        };
        let Some(out) = state.outputs.get_mut(idx) else {
            return;
        };
        match event {
            zxdg_output_v1::Event::Name { name } => out.name = name,
            zxdg_output_v1::Event::LogicalPosition { x, y } => {
                out.logical_x = Some(x);
                out.logical_y = Some(y);
            }
            zxdg_output_v1::Event::LogicalSize { width, height } => {
                out.logical_w = Some(width);
                out.logical_h = Some(height);
            }
            _ => {}
        }
    }
}

impl Dispatch<zwlr_screencopy_frame_v1::ZwlrScreencopyFrameV1, ()> for CaptureState {
    fn event(
        state: &mut Self,
        _proxy: &zwlr_screencopy_frame_v1::ZwlrScreencopyFrameV1,
        event: zwlr_screencopy_frame_v1::Event,
        _data: &(),
        _conn: &Connection,
        _qh: &QueueHandle<Self>,
    ) {
        match event {
            zwlr_screencopy_frame_v1::Event::Buffer {
                format: WEnum::Value(fmt),
                width,
                height,
                stride,
            } => {
                if let Some(supported) = ShmPixelFormat::from_wl(fmt) {
                    state.frame.offers.push(ShmBufferOffer {
                        format: supported,
                        width,
                        height,
                        stride,
                    });
                }
            }
            zwlr_screencopy_frame_v1::Event::BufferDone => {
                state.frame.buffer_done = true;
            }
            zwlr_screencopy_frame_v1::Event::Flags {
                flags: WEnum::Value(f),
            } => {
                state.frame.y_invert = f.contains(zwlr_screencopy_frame_v1::Flags::YInvert);
            }
            zwlr_screencopy_frame_v1::Event::Ready { .. } => {
                state.frame.ready = true;
            }
            zwlr_screencopy_frame_v1::Event::Failed => {
                state.frame.failed = true;
            }
            _ => {}
        }
    }
}

fn capture_single_output(
    manager: &zwlr_screencopy_manager_v1::ZwlrScreencopyManagerV1,
    shm: &wl_shm::WlShm,
    event_queue: &mut wayland_client::EventQueue<CaptureState>,
    state: &mut CaptureState,
    output: &OutputInfo,
) -> Result<RgbImage, String> {
    let qh = event_queue.handle();
    state.frame = FrameState::default();
    let frame = manager.capture_output(0, &output.proxy, &qh, ());

    let has_buffer_done = manager.version() >= 3;
    if has_buffer_done {
        while !state.frame.buffer_done && !state.frame.failed {
            event_queue
                .blocking_dispatch(state)
                .map_err(|e| format!("Wayland screencopy dispatch failed: {e}"))?;
        }
    } else {
        event_queue
            .roundtrip(state)
            .map_err(|e| format!("Wayland screencopy roundtrip failed: {e}"))?;
    }

    if state.frame.failed {
        frame.destroy();
        return Err("Compositor failed screencopy frame negotiation.".to_string());
    }

    let offer = state
        .frame
        .offers
        .iter()
        .copied()
        .min_by_key(|o| o.format.priority())
        .ok_or_else(|| "Compositor offered no supported wl_shm pixel format.".to_string())?;

    let byte_size = (offer.stride as usize)
        .checked_mul(offer.height as usize)
        .filter(|&n| n > 0)
        .ok_or_else(|| "Invalid SHM frame buffer size.".to_string())?;

    let shm_file = create_shm_file("nova-screencopy", byte_size)?;
    let pool = shm.create_pool(shm_file.as_fd(), byte_size as i32, &qh, ());
    let buffer = pool.create_buffer(
        0,
        offer.width as i32,
        offer.height as i32,
        offer.stride as i32,
        offer.format.to_wl(),
        &qh,
        (),
    );

    frame.copy(&buffer);

    while !state.frame.ready && !state.frame.failed {
        event_queue
            .blocking_dispatch(state)
            .map_err(|e| format!("Wayland screencopy copy dispatch failed: {e}"))?;
    }

    let result = if state.frame.failed {
        Err("Compositor reported screencopy capture failure.".to_string())
    } else {
        let mmap = unsafe { Mmap::map(&shm_file) }
            .map_err(|e| format!("Failed mapping screencopy SHM buffer: {e}"))?;
        convert_shm_to_rgb(
            &mmap,
            offer.width,
            offer.height,
            offer.stride,
            offer.format,
            state.frame.y_invert,
        )
        .map(|img| apply_output_transform(img, output.transform))
    };

    buffer.destroy();
    pool.destroy();
    frame.destroy();
    let _ = event_queue.roundtrip(state);

    result
}

fn crop_logical_from_output(
    img: &RgbImage,
    out_rect: LogicalRect,
    req_rect: LogicalRect,
) -> Result<RgbImage, String> {
    if out_rect.width <= 0 || out_rect.height <= 0 {
        return Err("Output has invalid logical dimensions.".to_string());
    }
    let sx = img.width() as f64 / out_rect.width as f64;
    let sy = img.height() as f64 / out_rect.height as f64;

    let rx0 = ((req_rect.x - out_rect.x) as f64 * sx).round() as i64;
    let ry0 = ((req_rect.y - out_rect.y) as f64 * sy).round() as i64;
    let rw = (req_rect.width as f64 * sx).round() as i64;
    let rh = (req_rect.height as f64 * sy).round() as i64;

    let x0 = rx0.clamp(0, img.width() as i64 - 1) as u32;
    let y0 = ry0.clamp(0, img.height() as i64 - 1) as u32;
    let x1 = (rx0 + rw).clamp(x0 as i64 + 1, img.width() as i64) as u32;
    let y1 = (ry0 + rh).clamp(y0 as i64 + 1, img.height() as i64) as u32;

    Ok(crop_imm(img, x0, y0, x1 - x0, y1 - y0).to_image())
}

fn composite_outputs(
    captured: Vec<(LogicalRect, RgbImage)>,
    bounds: LogicalRect,
) -> Result<RgbImage, String> {
    if bounds.width <= 0 || bounds.height <= 0 {
        return Err("Composite capture bounds must be positive.".to_string());
    }
    let max_scale = captured
        .iter()
        .filter(|(r, _)| r.width > 0 && r.height > 0)
        .map(|(r, img)| {
            let sx = img.width() as f64 / r.width as f64;
            let sy = img.height() as f64 / r.height as f64;
            sx.max(sy)
        })
        .fold(1.0f64, f64::max)
        .clamp(0.5, 4.0);

    let cw = ((bounds.width as f64 * max_scale).round() as u32).max(1);
    let ch = ((bounds.height as f64 * max_scale).round() as u32).max(1);
    let mut canvas = RgbImage::new(cw, ch);

    for (rect, img) in captured {
        let dst_x = ((rect.x - bounds.x) as f64 * max_scale).round() as i64;
        let dst_y = ((rect.y - bounds.y) as f64 * max_scale).round() as i64;
        let dst_w = ((rect.width as f64 * max_scale).round() as u32).max(1);
        let dst_h = ((rect.height as f64 * max_scale).round() as u32).max(1);
        let scaled = if img.width() != dst_w || img.height() != dst_h {
            resize(&img, dst_w, dst_h, FilterType::Triangle)
        } else {
            img
        };
        for sy in 0..scaled.height() {
            let cy = dst_y + sy as i64;
            if cy < 0 || cy >= ch as i64 {
                continue;
            }
            for sx in 0..scaled.width() {
                let cx = dst_x + sx as i64;
                if cx < 0 || cx >= cw as i64 {
                    continue;
                }
                canvas.put_pixel(cx as u32, cy as u32, *scaled.get_pixel(sx, sy));
            }
        }
    }
    Ok(canvas)
}

/// Captures a screen, output, or logical region directly from Wayland via `zwlr_screencopy_manager_v1`.
pub fn capture_rgb(target: &CaptureTarget) -> Result<CapturedImage, String> {
    let conn = connect_wayland()?;
    let (globals, mut event_queue) = registry_queue_init::<CaptureState>(&conn)
        .map_err(|e| format!("Failed initializing Wayland registry: {e}"))?;
    let qh = event_queue.handle();

    let shm: wl_shm::WlShm = globals
        .bind(&qh, 1..=1, ())
        .map_err(|e| format!("wl_shm unavailable: {e}"))?;
    let manager: zwlr_screencopy_manager_v1::ZwlrScreencopyManagerV1 = globals
        .bind(&qh, 1..=3, ())
        .map_err(|e| format!("zwlr_screencopy_manager_v1 unavailable: {e}"))?;
    let xdg_output_mgr: Option<zxdg_output_manager_v1::ZxdgOutputManagerV1> =
        globals.bind(&qh, 1..=3, ()).ok();

    let mut state = CaptureState {
        outputs: Vec::new(),
        xdg_to_output_idx: HashMap::new(),
        frame: FrameState::default(),
    };

    let output_globals: Vec<_> = globals.contents().with_list(|list| {
        list.iter()
            .filter(|g| g.interface == "wl_output")
            .cloned()
            .collect()
    });
    if output_globals.is_empty() {
        return Err("No Wayland outputs found.".to_string());
    }

    for (idx, g) in output_globals.into_iter().enumerate() {
        let ver = g.version.min(4);
        let out_proxy: wl_output::WlOutput = globals.registry().bind(g.name, ver, &qh, idx);
        state.outputs.push(OutputInfo::new(out_proxy));
    }

    let mut xdg_outputs = Vec::new();
    if let Some(ref mgr) = xdg_output_mgr {
        for (idx, out) in state.outputs.iter().enumerate() {
            let xo = mgr.get_xdg_output(&out.proxy, &qh, ());
            state.xdg_to_output_idx.insert(xo.id().protocol_id(), idx);
            xdg_outputs.push(xo);
        }
    }

    // Two roundtrips ensure wl_output and zxdg_output_v1 geometry/name events settle.
    event_queue
        .roundtrip(&mut state)
        .map_err(|e| format!("Wayland output discovery roundtrip failed: {e}"))?;
    event_queue
        .roundtrip(&mut state)
        .map_err(|e| format!("Wayland xdg_output roundtrip failed: {e}"))?;

    let outputs_snapshot = state.outputs.clone();

    let rgb = match target {
        CaptureTarget::Output(name) => {
            let clean = name.trim();
            let chosen = if clean.is_empty() {
                outputs_snapshot.first()
            } else {
                outputs_snapshot
                    .iter()
                    .find(|o| o.name == clean)
                    .or_else(|| {
                        if outputs_snapshot.len() == 1 {
                            outputs_snapshot.first()
                        } else {
                            None
                        }
                    })
            }
            .ok_or_else(|| format!("Wayland output '{clean}' not found."))?;
            capture_single_output(&manager, &shm, &mut event_queue, &mut state, chosen)?
        }
        CaptureTarget::Region(req) => {
            let intersecting: Vec<&OutputInfo> = outputs_snapshot
                .iter()
                .filter(|o| o.logical_rect().intersects(req))
                .collect();
            if intersecting.is_empty() {
                return Err(format!(
                    "No Wayland output intersects region {},{} {}x{}.",
                    req.x, req.y, req.width, req.height
                ));
            }
            if intersecting.len() == 1 {
                let out = intersecting[0];
                let raw = capture_single_output(&manager, &shm, &mut event_queue, &mut state, out)?;
                crop_logical_from_output(&raw, out.logical_rect(), *req)?
            } else {
                let mut parts = Vec::with_capacity(intersecting.len());
                for out in intersecting {
                    let raw =
                        capture_single_output(&manager, &shm, &mut event_queue, &mut state, out)?;
                    parts.push((out.logical_rect(), raw));
                }
                composite_outputs(parts, *req)?
            }
        }
        CaptureTarget::All => {
            let valid: Vec<&OutputInfo> = outputs_snapshot
                .iter()
                .filter(|o| {
                    let r = o.logical_rect();
                    r.width > 0 && r.height > 0
                })
                .collect();
            if valid.is_empty() {
                return Err("No active Wayland outputs with valid dimensions.".to_string());
            }
            if valid.len() == 1 {
                capture_single_output(&manager, &shm, &mut event_queue, &mut state, valid[0])?
            } else {
                let min_x = valid.iter().map(|o| o.logical_rect().x).min().unwrap_or(0);
                let min_y = valid.iter().map(|o| o.logical_rect().y).min().unwrap_or(0);
                let max_x = valid
                    .iter()
                    .map(|o| o.logical_rect().right())
                    .max()
                    .unwrap_or(0);
                let max_y = valid
                    .iter()
                    .map(|o| o.logical_rect().bottom())
                    .max()
                    .unwrap_or(0);
                let bounds = LogicalRect {
                    x: min_x,
                    y: min_y,
                    width: max_x - min_x,
                    height: max_y - min_y,
                };
                let mut parts = Vec::with_capacity(valid.len());
                for out in valid {
                    let raw =
                        capture_single_output(&manager, &shm, &mut event_queue, &mut state, out)?;
                    parts.push((out.logical_rect(), raw));
                }
                composite_outputs(parts, bounds)?
            }
        }
    };

    for xo in xdg_outputs {
        xo.destroy();
    }
    manager.destroy();
    let _ = event_queue.roundtrip(&mut state);

    Ok(CapturedImage { rgb })
}

pub fn capture_jpeg(target: &CaptureTarget, scale: f32, quality: u8) -> Result<Vec<u8>, String> {
    let img = capture_rgb(target)?;
    encode_rgb_jpeg(&img.rgb, scale, quality)
}

pub fn capture_png(target: &CaptureTarget) -> Result<Vec<u8>, String> {
    let img = capture_rgb(target)?;
    encode_rgb_png(&img.rgb)
}

pub fn capture_ppm(target: &CaptureTarget, scale: f32) -> Result<Vec<u8>, String> {
    let img = capture_rgb(target)?;
    encode_rgb_ppm(&img.rgb, scale)
}

struct ReusableShm {
    _file: std::fs::File,
    mmap: Mmap,
    pool: wl_shm_pool::WlShmPool,
    buffer: wl_buffer::WlBuffer,
    width: u32,
    height: u32,
    stride: u32,
    format: ShmPixelFormat,
}

impl Drop for ReusableShm {
    fn drop(&mut self) {
        self.buffer.destroy();
        self.pool.destroy();
    }
}

/// Persistent Wayland `zwlr_screencopy_manager_v1` capture session that reuses its
/// `wl_shm` pool & buffer across frames for low-overhead continuous video recording.
pub struct ScreencopySession {
    _conn: Connection,
    event_queue: wayland_client::EventQueue<CaptureState>,
    state: CaptureState,
    shm: wl_shm::WlShm,
    manager: zwlr_screencopy_manager_v1::ZwlrScreencopyManagerV1,
    xdg_outputs: Vec<zxdg_output_v1::ZxdgOutputV1>,
    output: OutputInfo,
    region: Option<LogicalRect>,
    reusable: Option<ReusableShm>,
    width: u32,
    height: u32,
}

impl ScreencopySession {
    pub fn open(target: CaptureTarget) -> Result<Self, String> {
        let conn = connect_wayland()?;
        let (globals, mut event_queue) = registry_queue_init::<CaptureState>(&conn)
            .map_err(|e| format!("Failed initializing Wayland registry: {e}"))?;
        let qh = event_queue.handle();

        let shm: wl_shm::WlShm = globals
            .bind(&qh, 1..=1, ())
            .map_err(|e| format!("wl_shm unavailable: {e}"))?;
        let manager: zwlr_screencopy_manager_v1::ZwlrScreencopyManagerV1 = globals
            .bind(&qh, 1..=3, ())
            .map_err(|e| format!("zwlr_screencopy_manager_v1 unavailable: {e}"))?;
        let xdg_output_mgr: Option<zxdg_output_manager_v1::ZxdgOutputManagerV1> =
            globals.bind(&qh, 1..=3, ()).ok();

        let mut state = CaptureState {
            outputs: Vec::new(),
            xdg_to_output_idx: HashMap::new(),
            frame: FrameState::default(),
        };

        let output_globals: Vec<_> = globals.contents().with_list(|list| {
            list.iter()
                .filter(|g| g.interface == "wl_output")
                .cloned()
                .collect()
        });
        if output_globals.is_empty() {
            return Err("No Wayland outputs found.".to_string());
        }

        for (idx, g) in output_globals.into_iter().enumerate() {
            let ver = g.version.min(4);
            let out_proxy: wl_output::WlOutput = globals.registry().bind(g.name, ver, &qh, idx);
            state.outputs.push(OutputInfo::new(out_proxy));
        }

        let mut xdg_outputs = Vec::new();
        if let Some(ref mgr) = xdg_output_mgr {
            for (idx, out) in state.outputs.iter().enumerate() {
                let xo = mgr.get_xdg_output(&out.proxy, &qh, ());
                state.xdg_to_output_idx.insert(xo.id().protocol_id(), idx);
                xdg_outputs.push(xo);
            }
        }

        event_queue
            .roundtrip(&mut state)
            .map_err(|e| format!("Wayland output discovery roundtrip failed: {e}"))?;
        event_queue
            .roundtrip(&mut state)
            .map_err(|e| format!("Wayland xdg_output roundtrip failed: {e}"))?;

        let (output, region) = match target {
            CaptureTarget::Output(name) => {
                let clean = name.trim();
                let chosen = if clean.is_empty() {
                    state.outputs.first()
                } else {
                    state.outputs.iter().find(|o| o.name == clean).or_else(|| {
                        if state.outputs.len() == 1 {
                            state.outputs.first()
                        } else {
                            None
                        }
                    })
                }
                .cloned()
                .ok_or_else(|| format!("Wayland output '{clean}' not found."))?;
                (chosen, None)
            }
            CaptureTarget::All => {
                let chosen = state
                    .outputs
                    .first()
                    .cloned()
                    .ok_or_else(|| "No Wayland outputs found.".to_string())?;
                (chosen, None)
            }
            CaptureTarget::Region(req) => {
                let chosen = state
                    .outputs
                    .iter()
                    .find(|o| o.logical_rect().intersects(&req))
                    .cloned()
                    .ok_or_else(|| {
                        format!(
                            "No Wayland output intersects region {},{} {}x{}.",
                            req.x, req.y, req.width, req.height
                        )
                    })?;
                let out_r = chosen.logical_rect();
                let x0 = req.x.max(out_r.x) - out_r.x;
                let y0 = req.y.max(out_r.y) - out_r.y;
                let x1 = req.right().min(out_r.right()) - out_r.x;
                let y1 = req.bottom().min(out_r.bottom()) - out_r.y;
                let w = (x1 - x0).max(2);
                let h = (y1 - y0).max(2);
                (
                    chosen,
                    Some(LogicalRect {
                        x: x0,
                        y: y0,
                        width: w,
                        height: h,
                    }),
                )
            }
        };

        let mut sess = Self {
            _conn: conn,
            event_queue,
            state,
            shm,
            manager,
            xdg_outputs,
            output,
            region,
            reusable: None,
            width: 0,
            height: 0,
        };

        // Negotiate actual physical dimensions from compositor once on open.
        let offer = sess.negotiate_frame_and_destroy()?;
        let (pw, ph) = match sess.output.transform {
            wl_output::Transform::_90
            | wl_output::Transform::_270
            | wl_output::Transform::Flipped90
            | wl_output::Transform::Flipped270 => (offer.height, offer.width),
            _ => (offer.width, offer.height),
        };
        sess.width = pw;
        sess.height = ph;
        Ok(sess)
    }

    pub fn dimensions(&self) -> (u32, u32) {
        (self.width, self.height)
    }

    fn request_frame(
        &self,
        qh: &QueueHandle<CaptureState>,
    ) -> zwlr_screencopy_frame_v1::ZwlrScreencopyFrameV1 {
        if let Some(r) = self.region {
            self.manager.capture_output_region(
                1,
                &self.output.proxy,
                r.x,
                r.y,
                r.width,
                r.height,
                qh,
                (),
            )
        } else {
            self.manager.capture_output(1, &self.output.proxy, qh, ())
        }
    }

    fn negotiate_offer(
        &mut self,
        frame: &zwlr_screencopy_frame_v1::ZwlrScreencopyFrameV1,
    ) -> Result<ShmBufferOffer, String> {
        let has_buffer_done = self.manager.version() >= 3;
        if has_buffer_done {
            while !self.state.frame.buffer_done && !self.state.frame.failed {
                self.event_queue
                    .blocking_dispatch(&mut self.state)
                    .map_err(|e| format!("Wayland screencopy dispatch failed: {e}"))?;
            }
        } else {
            self.event_queue
                .roundtrip(&mut self.state)
                .map_err(|e| format!("Wayland screencopy roundtrip failed: {e}"))?;
        }
        if self.state.frame.failed {
            frame.destroy();
            return Err("Compositor failed screencopy frame negotiation.".to_string());
        }
        self.state
            .frame
            .offers
            .iter()
            .copied()
            .min_by_key(|o| o.format.priority())
            .ok_or_else(|| {
                frame.destroy();
                "Compositor offered no supported wl_shm pixel format.".to_string()
            })
    }

    fn negotiate_frame_and_destroy(&mut self) -> Result<ShmBufferOffer, String> {
        let qh = self.event_queue.handle();
        self.state.frame = FrameState::default();
        let frame = self.request_frame(&qh);
        let offer = self.negotiate_offer(&frame)?;
        frame.destroy();
        let _ = self.event_queue.roundtrip(&mut self.state);
        Ok(offer)
    }

    fn ensure_buffer(
        &mut self,
        offer: ShmBufferOffer,
        qh: &QueueHandle<CaptureState>,
    ) -> Result<(), String> {
        let matches = self.reusable.as_ref().is_some_and(|r| {
            r.width == offer.width
                && r.height == offer.height
                && r.stride == offer.stride
                && r.format == offer.format
        });
        if matches {
            return Ok(());
        }
        self.reusable = None;
        let byte_size = (offer.stride as usize)
            .checked_mul(offer.height as usize)
            .filter(|&n| n > 0)
            .ok_or_else(|| "Invalid SHM frame buffer size.".to_string())?;
        let file = create_shm_file("nova-record", byte_size)?;
        let pool = self.shm.create_pool(file.as_fd(), byte_size as i32, qh, ());
        let buffer = pool.create_buffer(
            0,
            offer.width as i32,
            offer.height as i32,
            offer.stride as i32,
            offer.format.to_wl(),
            qh,
            (),
        );
        let mmap = unsafe { Mmap::map(&file) }
            .map_err(|e| format!("Failed mapping recording SHM buffer: {e}"))?;
        self.reusable = Some(ReusableShm {
            _file: file,
            mmap,
            pool,
            buffer,
            width: offer.width,
            height: offer.height,
            stride: offer.stride,
            format: offer.format,
        });
        Ok(())
    }

    /// Captures the next frame into the reused SHM buffer and calls `on_frame` with zero-copy
    /// BGRA/RGBA pixels when possible (falling back to RGB24 for rotated or 10-bit outputs).
    pub fn capture_next_frame<F>(&mut self, mut on_frame: F) -> Result<(), String>
    where
        F: FnMut(&[u8], u32, u32, u32, crate::vaapi::FramePixelFormat, bool) -> Result<(), String>,
    {
        let qh = self.event_queue.handle();
        self.state.frame = FrameState::default();
        let frame = self.request_frame(&qh);
        let offer = self.negotiate_offer(&frame)?;
        self.ensure_buffer(offer, &qh)?;

        if let Some(ref shm_buf) = self.reusable {
            frame.copy(&shm_buf.buffer);
        }

        while !self.state.frame.ready && !self.state.frame.failed {
            self.event_queue
                .blocking_dispatch(&mut self.state)
                .map_err(|e| format!("Wayland screencopy copy dispatch failed: {e}"))?;
        }

        let res = if self.state.frame.failed {
            Err("Compositor reported screencopy capture failure.".to_string())
        } else if let Some(ref shm_buf) = self.reusable {
            let y_invert = self.state.frame.y_invert;
            let fast_fmt = if self.output.transform == wl_output::Transform::Normal {
                match offer.format {
                    ShmPixelFormat::Xrgb8888 | ShmPixelFormat::Argb8888 => {
                        Some(crate::vaapi::FramePixelFormat::Bgra)
                    }
                    ShmPixelFormat::Xbgr8888 | ShmPixelFormat::Abgr8888 => {
                        Some(crate::vaapi::FramePixelFormat::Rgba)
                    }
                    _ => None,
                }
            } else {
                None
            };

            if let Some(pixfmt) = fast_fmt {
                on_frame(
                    &shm_buf.mmap,
                    offer.width,
                    offer.height,
                    offer.stride,
                    pixfmt,
                    y_invert,
                )
            } else {
                let rgb = convert_shm_to_rgb(
                    &shm_buf.mmap,
                    offer.width,
                    offer.height,
                    offer.stride,
                    offer.format,
                    y_invert,
                )?;
                let transformed = apply_output_transform(rgb, self.output.transform);
                let w = transformed.width();
                let h = transformed.height();
                let raw = transformed.into_raw();
                on_frame(
                    &raw,
                    w,
                    h,
                    w * 3,
                    crate::vaapi::FramePixelFormat::Rgb24,
                    false,
                )
            }
        } else {
            Err("Missing reusable SHM buffer.".to_string())
        };

        frame.destroy();
        res
    }
}

impl Drop for ScreencopySession {
    fn drop(&mut self) {
        self.reusable = None;
        for xo in self.xdg_outputs.drain(..) {
            xo.destroy();
        }
        self.manager.destroy();
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_geometry_strings_including_negative_offsets() {
        assert_eq!(
            parse_geometry_str("100,200 800x600").unwrap(),
            LogicalRect {
                x: 100,
                y: 200,
                width: 800,
                height: 600
            }
        );
        assert_eq!(
            parse_geometry_str("-1920,0 1920x1080").unwrap(),
            LogicalRect {
                x: -1920,
                y: 0,
                width: 1920,
                height: 1080
            }
        );
        assert!(parse_geometry_str("0,0 0x100").is_err());
        assert!(parse_geometry_str("invalid").is_err());
    }

    #[test]
    fn converts_8bit_and_10bit_shm_formats_and_y_invert() {
        // Xrgb8888 little-endian: [B, G, R, X]
        let raw_xrgb = vec![10, 20, 30, 255, 40, 50, 60, 255];
        let img = convert_shm_to_rgb(&raw_xrgb, 2, 1, 8, ShmPixelFormat::Xrgb8888, false).unwrap();
        assert_eq!(img.get_pixel(0, 0).0, [30, 20, 10]);
        assert_eq!(img.get_pixel(1, 0).0, [60, 50, 40]);

        // Y-invert: row 0 = red, row 1 = blue -> inverted puts blue at y=0
        let raw_inv = vec![0, 0, 255, 255, 255, 0, 0, 255];
        let img_inv =
            convert_shm_to_rgb(&raw_inv, 1, 2, 4, ShmPixelFormat::Argb8888, true).unwrap();
        assert_eq!(img_inv.get_pixel(0, 0).0, [0, 0, 255]);
        assert_eq!(img_inv.get_pixel(0, 1).0, [255, 0, 0]);

        // Xrgb2101010: R=1023 (top), G=512 (mid), B=0 (low)
        let px: u32 = (1023 << 20) | (512 << 10);
        let raw_10 = px.to_le_bytes().to_vec();
        let img_10 =
            convert_shm_to_rgb(&raw_10, 1, 1, 4, ShmPixelFormat::Xrgb2101010, false).unwrap();
        assert_eq!(img_10.get_pixel(0, 0).0, [255, 128, 0]);
    }

    #[test]
    fn encodes_jpeg_png_and_ppm_headers_correctly() {
        let img = RgbImage::from_pixel(4, 3, Rgb([12, 34, 56]));
        let jpg = encode_rgb_jpeg(&img, 1.0, 80).unwrap();
        assert!(jpg.starts_with(&[0xFF, 0xD8]));

        let png = encode_rgb_png(&img).unwrap();
        assert!(png.starts_with(&[0x89, b'P', b'N', b'G']));

        let ppm = encode_rgb_ppm(&img, 0.5).unwrap();
        assert!(ppm.starts_with(b"P6\n2 2\n255\n"));
        assert_eq!(ppm.len(), b"P6\n2 2\n255\n".len() + 2 * 2 * 3);
    }

    #[test]
    #[ignore = "requires live Wayland compositor with zwlr_screencopy_manager_v1"]
    fn live_wayland_capture_produces_valid_images() {
        let caps = super::super::probe_wayland_capabilities();
        assert!(caps.screencopy, "expected zwlr_screencopy_manager_v1");
        let jpg = capture_jpeg(&CaptureTarget::All, 0.25, 70).unwrap();
        assert!(jpg.starts_with(&[0xFF, 0xD8]));
        let png = capture_png(&CaptureTarget::All).unwrap();
        assert!(png.starts_with(&[0x89, b'P', b'N', b'G']));
        let ppm = capture_ppm(&CaptureTarget::All, 0.1).unwrap();
        assert!(ppm.starts_with(b"P6\n"));
    }
}
