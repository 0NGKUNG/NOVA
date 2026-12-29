//! Pure-Rust album-art border cropping and JPEG annotation overlays (retires `magick` and `crop-art-border.py`).

use image::codecs::jpeg::JpegEncoder;
use image::imageops::FilterType;
use image::{DynamicImage, GenericImageView, ImageFormat, ImageReader, Rgb, RgbImage};
use std::collections::HashMap;
use std::fs;
use std::io::Cursor;
use std::path::{Path, PathBuf};
use std::time::{SystemTime, UNIX_EPOCH};

const ALGO_VER: &str = "v4";
const MAX_IMAGE_BYTES: u64 = 25 * 1024 * 1024;
const CACHE_MAX_FILES: usize = 200;
const CACHE_MAX_BYTES: u64 = 50 * 1024 * 1024;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct OverlayMark {
    pub id: u32,
    pub x1: i64,
    pub y1: i64,
    pub x2: i64,
    pub y2: i64,
}

fn cache_dir() -> PathBuf {
    let base = std::env::var_os("XDG_CACHE_HOME")
        .filter(|v| !v.is_empty())
        .map(PathBuf::from)
        .or_else(|| nova_core::fs_utils::user_home_dir().map(|h| h.join(".cache")))
        .unwrap_or_else(std::env::temp_dir);
    base.join("nova-art-crops")
}

fn percent_decode(s: &str) -> String {
    let bytes = s.as_bytes();
    let mut out = Vec::with_capacity(bytes.len());
    let mut i = 0usize;
    while i < bytes.len() {
        if bytes[i] == b'%' && i + 2 < bytes.len() {
            if let (Some(h), Some(l)) = (hex_val(bytes[i + 1]), hex_val(bytes[i + 2])) {
                out.push((h << 4) | l);
                i += 3;
                continue;
            }
        }
        out.push(bytes[i]);
        i += 1;
    }
    String::from_utf8_lossy(&out).to_string()
}

fn hex_val(b: u8) -> Option<u8> {
    match b {
        b'0'..=b'9' => Some(b - b'0'),
        b'a'..=b'f' => Some(b - b'a' + 10),
        b'A'..=b'F' => Some(b - b'A' + 10),
        _ => None,
    }
}

fn percent_encode_path(path: &str) -> String {
    let mut out = String::with_capacity(path.len() + 16);
    for b in path.bytes() {
        match b {
            b'A'..=b'Z' | b'a'..=b'z' | b'0'..=b'9' | b'-' | b'_' | b'.' | b'~' | b'/' => {
                out.push(b as char);
            }
            _ => out.push_str(&format!("%{b:02X}")),
        }
    }
    out
}

fn to_local_path(raw: &str) -> String {
    let s = raw.trim();
    if let Some(rest) = s.strip_prefix("file://") {
        let stripped = rest.strip_prefix("localhost").unwrap_or(rest);
        let path_part = stripped.split(['?', '#']).next().unwrap_or(stripped);
        percent_decode(path_part)
    } else {
        s.to_string()
    }
}

fn to_file_url(path: &str) -> String {
    format!("file://{}", percent_encode_path(path))
}

fn hash_128_hex(input: &str) -> String {
    let mut h1: u64 = 0xcbf29ce484222325;
    let mut h2: u64 = 0x84222325cbf29ce4;
    for &b in input.as_bytes() {
        h1 = (h1 ^ b as u64).wrapping_mul(0x100000001b3);
        h2 = (h2 ^ b as u64).wrapping_mul(0x0100019300010007);
    }
    format!("{h1:016x}{h2:016x}")
}

fn prune_cache_dir(dir: &Path, max_files: usize, max_bytes: u64) {
    let Ok(rd) = fs::read_dir(dir) else {
        return;
    };
    let mut items: Vec<(SystemTime, u64, PathBuf)> = Vec::new();
    let mut total_bytes: u64 = 0;
    for entry in rd.flatten() {
        let p = entry.path();
        let Ok(meta) = entry.metadata() else {
            continue;
        };
        if !meta.is_file() {
            continue;
        }
        let mtime = meta.modified().unwrap_or(UNIX_EPOCH);
        let len = meta.len();
        total_bytes = total_bytes.saturating_add(len);
        items.push((mtime, len, p));
    }
    if items.len() <= max_files && total_bytes <= max_bytes {
        return;
    }
    items.sort_by_key(|it| it.0);
    let mut remaining = items.len();
    for (_mt, len, path) in items {
        if remaining <= max_files && total_bytes <= max_bytes {
            break;
        }
        if fs::remove_file(&path).is_ok() {
            remaining = remaining.saturating_sub(1);
            total_bytes = total_bytes.saturating_sub(len);
        }
    }
}

fn to_rgb_on_black(img: &DynamicImage) -> RgbImage {
    let rgba = img.to_rgba8();
    let (w, h) = rgba.dimensions();
    let mut out = RgbImage::new(w, h);
    for (x, y, p) in rgba.enumerate_pixels() {
        let a = p[3] as u32;
        let r = ((p[0] as u32 * a) / 255) as u8;
        let g = ((p[1] as u32 * a) / 255) as u8;
        let b = ((p[2] as u32 * a) / 255) as u8;
        out.put_pixel(x, y, Rgb([r, g, b]));
    }
    out
}

#[inline]
fn color_dist(p: [f32; 3], q: [f32; 3]) -> f32 {
    let dr = p[0] - q[0];
    let dg = p[1] - q[1];
    let db = p[2] - q[2];
    (dr * dr + dg * dg + db * db).sqrt()
}

struct SmallBuf {
    w: usize,
    h: usize,
    px: Vec<[f32; 3]>,
}

impl SmallBuf {
    fn from_rgb(img: &RgbImage) -> Self {
        let w = img.width() as usize;
        let h = img.height() as usize;
        let mut px = Vec::with_capacity(w * h);
        for y in 0..h {
            for x in 0..w {
                let p = img.get_pixel(x as u32, y as u32);
                px.push([p[0] as f32, p[1] as f32, p[2] as f32]);
            }
        }
        Self { w, h, px }
    }

    #[inline]
    fn get(&self, x: usize, y: usize) -> [f32; 3] {
        self.px[y * self.w + x]
    }
}

fn dominant_color(pixels: &[[f32; 3]]) -> [f32; 3] {
    if pixels.is_empty() {
        return [0.0, 0.0, 0.0];
    }
    let mut counts: HashMap<u32, usize> = HashMap::new();
    for p in pixels {
        let qr = (p[0] as i32 / 16).clamp(0, 15) as u32;
        let qg = (p[1] as i32 / 16).clamp(0, 15) as u32;
        let qb = (p[2] as i32 / 16).clamp(0, 15) as u32;
        let key = (qr << 8) | (qg << 4) | qb;
        *counts.entry(key).or_insert(0) += 1;
    }
    let best = counts
        .into_iter()
        .max_by_key(|&(_, c)| c)
        .map(|(k, _)| k)
        .unwrap_or(0);
    let mut rs = Vec::new();
    let mut gs = Vec::new();
    let mut bs = Vec::new();
    for p in pixels {
        let qr = (p[0] as i32 / 16).clamp(0, 15) as u32;
        let qg = (p[1] as i32 / 16).clamp(0, 15) as u32;
        let qb = (p[2] as i32 / 16).clamp(0, 15) as u32;
        if ((qr << 8) | (qg << 4) | qb) == best {
            rs.push(p[0]);
            gs.push(p[1]);
            bs.push(p[2]);
        }
    }
    let median = |mut v: Vec<f32>| -> f32 {
        if v.is_empty() {
            return 0.0;
        }
        v.sort_by(|a, b| a.total_cmp(b));
        let m = v.len() / 2;
        if v.len() % 2 == 1 {
            v[m]
        } else {
            0.5 * (v[m - 1] + v[m])
        }
    };
    [median(rs), median(gs), median(bs)]
}

fn match_fraction(pixels: &[[f32; 3]], ref_col: [f32; 3], tol: f32) -> f32 {
    if pixels.is_empty() {
        return 0.0;
    }
    let hits = pixels
        .iter()
        .filter(|&&p| color_dist(p, ref_col) <= tol)
        .count();
    hits as f32 / pixels.len() as f32
}

fn scan_border_run(
    fracs: &[f32],
    from_end: bool,
    threshold: f32,
    max_px: usize,
    max_gap: usize,
) -> usize {
    let limit = fracs.len().min(max_px);
    let mut last_good = 0usize;
    let mut gap = 0usize;
    for i in 0..limit {
        let f = if from_end {
            fracs[fracs.len() - 1 - i]
        } else {
            fracs[i]
        };
        if f >= threshold {
            last_good = i + 1;
            gap = 0;
        } else {
            gap += 1;
            if gap > max_gap {
                break;
            }
        }
    }
    last_good
}

fn rect_pixels(buf: &SmallBuf, x0: usize, y0: usize, x1: usize, y1: usize) -> Vec<[f32; 3]> {
    let mut out = Vec::with_capacity((x1.saturating_sub(x0)) * (y1.saturating_sub(y0)));
    for y in y0..y1 {
        for x in x0..x1 {
            out.push(buf.get(x, y));
        }
    }
    out
}

fn line_fracs_row(
    buf: &SmallBuf,
    x0: usize,
    y0: usize,
    x1: usize,
    y1: usize,
    ref_col: [f32; 3],
    tol: f32,
) -> Vec<f32> {
    let w = x1.saturating_sub(x0).max(1) as f32;
    (y0..y1)
        .map(|y| {
            let mut hits = 0usize;
            for x in x0..x1 {
                if color_dist(buf.get(x, y), ref_col) <= tol {
                    hits += 1;
                }
            }
            hits as f32 / w
        })
        .collect()
}

fn line_fracs_col(
    buf: &SmallBuf,
    x0: usize,
    y0: usize,
    x1: usize,
    y1: usize,
    ref_col: [f32; 3],
    tol: f32,
) -> Vec<f32> {
    let h = y1.saturating_sub(y0).max(1) as f32;
    (x0..x1)
        .map(|x| {
            let mut hits = 0usize;
            for y in y0..y1 {
                if color_dist(buf.get(x, y), ref_col) <= tol {
                    hits += 1;
                }
            }
            hits as f32 / h
        })
        .collect()
}

fn strip_thin_outer_bezel(
    buf: &SmallBuf,
    x0: usize,
    y0: usize,
    x1: usize,
    y1: usize,
) -> (usize, usize, usize, usize) {
    let cw = x1.saturating_sub(x0);
    let ch = y1.saturating_sub(y0);
    if cw < 4 || ch < 4 {
        return (x0, y0, x1, y1);
    }
    let max_y = (ch as f32 * 0.12) as usize;
    let max_x = (cw as f32 * 0.12) as usize;

    let peel_row = |sy0: usize, sy1: usize, from_end: bool| -> usize {
        let edge = rect_pixels(buf, x0, sy0, x1, sy1);
        let ref_c = dominant_color(&edge);
        if match_fraction(&edge, ref_c, 26.0) < 0.72 {
            return 0;
        }
        let fracs = line_fracs_row(buf, x0, y0, x1, y1, ref_c, 26.0);
        scan_border_run(&fracs, from_end, 0.70, max_y, 1)
    };
    let peel_col = |sx0: usize, sx1: usize, from_end: bool| -> usize {
        let edge = rect_pixels(buf, sx0, y0, sx1, y1);
        let ref_c = dominant_color(&edge);
        if match_fraction(&edge, ref_c, 26.0) < 0.72 {
            return 0;
        }
        let fracs = line_fracs_col(buf, x0, y0, x1, y1, ref_c, 26.0);
        scan_border_run(&fracs, from_end, 0.70, max_x, 1)
    };

    let top = peel_row(y0, (y0 + 2).min(y1), false);
    let bot = peel_row(y1.saturating_sub(2).max(y0), y1, true);
    let lft = peel_col(x0, (x0 + 2).min(x1), false);
    let rgt = peel_col(x1.saturating_sub(2).max(x0), x1, true);
    (
        x0 + lft,
        y0 + top,
        x1.saturating_sub(rgt),
        y1.saturating_sub(bot),
    )
}

#[derive(Clone, Copy)]
enum Side {
    Top,
    Bot,
    Left,
    Right,
}

fn detect_side_panel(
    buf: &SmallBuf,
    x0: usize,
    y0: usize,
    x1: usize,
    y1: usize,
    side: Side,
) -> usize {
    let cw = x1.saturating_sub(x0);
    let ch = y1.saturating_sub(y0);
    if cw < 6 || ch < 6 {
        return 0;
    }

    let (band, max_px, fracs_is_row, from_end) = match side {
        Side::Top => (
            rect_pixels(
                buf,
                x0,
                y0,
                x1,
                y0 + 3usize.max((ch as f32 * 0.10) as usize).min(ch),
            ),
            (ch as f32 * 0.44) as usize,
            true,
            false,
        ),
        Side::Bot => (
            rect_pixels(
                buf,
                x0,
                y0 + ch.saturating_sub(3).min((ch as f32 * 0.88) as usize),
                x1,
                y1,
            ),
            (ch as f32 * 0.50) as usize,
            true,
            true,
        ),
        Side::Left => (
            rect_pixels(
                buf,
                x0,
                y0,
                x0 + 3usize.max((cw as f32 * 0.08) as usize).min(cw),
                y1,
            ),
            (cw as f32 * 0.28) as usize,
            false,
            false,
        ),
        Side::Right => (
            rect_pixels(
                buf,
                x0 + cw.saturating_sub(3).min((cw as f32 * 0.92) as usize),
                y0,
                x1,
                y1,
            ),
            (cw as f32 * 0.28) as usize,
            false,
            true,
        ),
    };

    let ref_c = dominant_color(&band);
    if match_fraction(&band, ref_c, 30.0) < 0.52 {
        return 0;
    }
    let fracs = if fracs_is_row {
        line_fracs_row(buf, x0, y0, x1, y1, ref_c, 34.0)
    } else {
        line_fracs_col(buf, x0, y0, x1, y1, ref_c, 34.0)
    };
    let len = fracs.len();
    let val_at = |i: usize| {
        if from_end {
            fracs[len - 1 - i]
        } else {
            fracs[i]
        }
    };

    let mut start_idx = 0usize;
    while start_idx < 3usize.min(max_px).min(len) && val_at(start_idx) < 0.40 {
        start_idx += 1;
    }
    if start_idx >= max_px || start_idx >= len || val_at(start_idx) < 0.56 {
        return 0;
    }

    let max_gap = match side {
        Side::Top | Side::Bot => 2usize.max((ch as f32 * 0.105) as usize),
        Side::Left | Side::Right => 2usize.max((cw as f32 * 0.05) as usize),
    };
    let mut last_good = start_idx;
    let mut gap = 0usize;
    let end = len.min(max_px);
    for i in start_idx..end {
        if val_at(i) >= 0.56 {
            last_good = i + 1;
            gap = 0;
        } else {
            gap += 1;
            if gap > max_gap {
                break;
            }
        }
    }
    if last_good < 4 {
        return 0;
    }

    let slc = match side {
        Side::Top => rect_pixels(buf, x0, y0, x1, (y0 + last_good).min(y1)),
        Side::Bot => rect_pixels(buf, x0, y1.saturating_sub(last_good).max(y0), x1, y1),
        Side::Left => rect_pixels(buf, x0, y0, (x0 + last_good).min(x1), y1),
        Side::Right => rect_pixels(buf, x1.saturating_sub(last_good).max(x0), y0, x1, y1),
    };
    if match_fraction(&slc, ref_c, 38.0) < 0.58 {
        return 0;
    }
    last_good
}

fn inner_texture_stats(buf: &SmallBuf, x0: usize, y0: usize, x1: usize, y1: usize) -> (f32, f32) {
    let w = x1.saturating_sub(x0);
    let h = y1.saturating_sub(y0);
    let count = (w * h) as f32;
    if count <= 1.0 {
        return (0.0, 0.0);
    }
    let mut mean = [0.0f32; 3];
    for y in y0..y1 {
        for x in x0..x1 {
            let p = buf.get(x, y);
            mean[0] += p[0];
            mean[1] += p[1];
            mean[2] += p[2];
        }
    }
    mean[0] /= count;
    mean[1] /= count;
    mean[2] /= count;

    let mut var = [0.0f32; 3];
    for y in y0..y1 {
        for x in x0..x1 {
            let p = buf.get(x, y);
            var[0] += (p[0] - mean[0]).powi(2);
            var[1] += (p[1] - mean[1]).powi(2);
            var[2] += (p[2] - mean[2]).powi(2);
        }
    }
    let std_avg =
        ((var[0] / count).sqrt() + (var[1] / count).sqrt() + (var[2] / count).sqrt()) / 3.0;

    let mut gx = 0.0f32;
    let mut gx_n = 0.0f32;
    if w > 1 {
        for y in y0..y1 {
            for x in x0..(x1 - 1) {
                let a = buf.get(x, y);
                let b = buf.get(x + 1, y);
                gx += (b[0] - a[0]).abs() + (b[1] - a[1]).abs() + (b[2] - a[2]).abs();
                gx_n += 3.0;
            }
        }
    }
    let mut gy = 0.0f32;
    let mut gy_n = 0.0f32;
    if h > 1 {
        for y in y0..(y1 - 1) {
            for x in x0..x1 {
                let a = buf.get(x, y);
                let b = buf.get(x, y + 1);
                gy += (b[0] - a[0]).abs() + (b[1] - a[1]).abs() + (b[2] - a[2]).abs();
                gy_n += 3.0;
            }
        }
    }
    let grad = if gx_n > 0.0 { gx / gx_n } else { 0.0 } + if gy_n > 0.0 { gy / gy_n } else { 0.0 };
    (std_avg, grad)
}

/// Detects normalized crop bounds `(fx0, fy0, fx1, fy1)` in `[0.0, 1.0]` for bordered artwork,
/// returning `None` for normal full-bleed covers.
pub fn detect_art_crop_box(img: &RgbImage) -> Option<(f32, f32, f32, f32)> {
    let buf = SmallBuf::from_rgb(img);
    let sw = buf.w;
    let sh = buf.h;
    if sw < 20 || sh < 20 {
        return None;
    }

    let (x0, y0, x1, y1) = strip_thin_outer_bezel(&buf, 0, 0, sw, sh);
    let cw = x1.saturating_sub(x0);
    let ch = y1.saturating_sub(y0);
    if ch < 20 || cw < 20 {
        return None;
    }

    let t = detect_side_panel(&buf, x0, y0, x1, y1, Side::Top);
    let b = detect_side_panel(&buf, x0, y0, x1, y1, Side::Bot);
    let vy0 = y0 + t.min(ch.saturating_sub(10));
    let vy1 = (y1.saturating_sub(b)).max(vy0 + 10).min(y1);
    let mut l = detect_side_panel(&buf, x0, vy0, x1, vy1, Side::Left);
    let mut r = detect_side_panel(&buf, x0, vy0, x1, vy1, Side::Right);

    let vx0_base = x0 + l;
    let vx1_base = x1.saturating_sub(r).max(vx0_base + 10).min(x1);
    if vx1_base.saturating_sub(vx0_base) >= 16 {
        let (vx0, _, vx1, _) = strip_thin_outer_bezel(&buf, vx0_base, vy0, vx1_base, vy1);
        l += vx0.saturating_sub(vx0_base);
        r += vx1_base.saturating_sub(vx1);
    }

    let mut nx0 = x0 + l;
    let mut ny0 = y0 + t;
    let mut nx1 = x1.saturating_sub(r);
    let mut ny1 = y1.saturating_sub(b);
    if nx1 <= nx0 || ny1 <= ny0 {
        return None;
    }

    let nw = nx1 - nx0;
    let nh = ny1 - ny0;
    if (nh as f32) < sh as f32 * 0.28 || (nw as f32) < sw as f32 * 0.30 {
        return None;
    }
    let area_kept = (nh * nw) as f32 / (sh * sw) as f32;
    if !(0.26..=0.94).contains(&area_kept) {
        return None;
    }

    let removed_top = ny0 as f32 / sh as f32;
    let removed_bot = (sh - ny1) as f32 / sh as f32;
    let removed_lft = nx0 as f32 / sw as f32;
    let removed_rgt = (sw - nx1) as f32 / sw as f32;
    let max_rm = removed_top
        .max(removed_bot)
        .max(removed_lft)
        .max(removed_rgt);
    if max_rm < 0.08 && (removed_top + removed_bot) < 0.11 && (removed_lft + removed_rgt) < 0.11 {
        return None;
    }

    let (inner_std, inner_grad) = inner_texture_stats(&buf, nx0, ny0, nx1, ny1);
    if inner_std < 26.0 && inner_grad < 14.0 {
        return None;
    }

    let inset_y = 1usize.max((sh as f32 * 0.012).round() as usize);
    let inset_x = 1usize.max((sw as f32 * 0.012).round() as usize);
    if ny0 > 0 {
        ny0 = (ny0 + inset_y).min(ny1.saturating_sub(10));
    }
    if ny1 < sh {
        ny1 = ny1.saturating_sub(inset_y).max(ny0 + 10);
    }
    if nx0 > 0 {
        nx0 = (nx0 + inset_x).min(nx1.saturating_sub(10));
    }
    if nx1 < sw {
        nx1 = nx1.saturating_sub(inset_x).max(nx0 + 10);
    }

    let fx0 = nx0 as f32 / sw as f32;
    let fy0 = ny0 as f32 / sh as f32;
    let fx1 = nx1 as f32 / sw as f32;
    let fy1 = ny1 as f32 / sh as f32;
    if (fx1 - fx0) < 0.28 || (fy1 - fy0) < 0.25 {
        return None;
    }
    Some((fx0, fy0, fx1, fy1))
}

fn crop_album_art_with_cache(raw_url: &str, cdir: &Path) -> String {
    let trimmed = raw_url.trim();
    if trimmed.is_empty() {
        return String::new();
    }
    if !trimmed.starts_with("file://") && !trimmed.starts_with('/') {
        return trimmed.to_string();
    }

    let local = to_local_path(trimmed);
    let Ok(src) = fs::canonicalize(&local) else {
        return trimmed.to_string();
    };
    let Ok(meta) = fs::metadata(&src) else {
        return trimmed.to_string();
    };
    if !meta.is_file() || meta.len() == 0 || meta.len() > MAX_IMAGE_BYTES {
        return to_file_url(&src.to_string_lossy());
    }

    let _ = fs::create_dir_all(cdir);
    let mtime_ns = meta
        .modified()
        .ok()
        .and_then(|t| t.duration_since(UNIX_EPOCH).ok())
        .map(|d| d.as_nanos())
        .unwrap_or(0);
    let key = hash_128_hex(&format!(
        "{ALGO_VER}|{}|{}|{mtime_ns}",
        src.display(),
        meta.len()
    ));
    let out_png = cdir.join(format!("{key}.png"));
    let nocrop = cdir.join(format!("{key}.nocrop"));

    if out_png.is_file() {
        return to_file_url(&out_png.to_string_lossy());
    }
    if nocrop.is_file() {
        return to_file_url(&src.to_string_lossy());
    }

    let decoded = match ImageReader::open(&src)
        .and_then(|r| r.with_guessed_format())
        .map_err(|e| e.to_string())
        .and_then(|r| r.decode().map_err(|e| e.to_string()))
    {
        Ok(img) => img,
        Err(_) => return to_file_url(&src.to_string_lossy()),
    };

    let (ow, oh) = decoded.dimensions();
    if ow == 0 || oh == 0 {
        return to_file_url(&src.to_string_lossy());
    }
    let scale = (180.0 / (ow.max(oh) as f32)).min(1.0);
    let sw = 24u32.max((ow as f32 * scale).round() as u32);
    let sh = 24u32.max((oh as f32 * scale).round() as u32);
    let small_rgb = to_rgb_on_black(&decoded.resize_exact(sw, sh, FilterType::Triangle));

    let Some((fx0, fy0, fx1, fy1)) = detect_art_crop_box(&small_rgb) else {
        let _ = fs::write(&nocrop, b"");
        prune_cache_dir(cdir, CACHE_MAX_FILES, CACHE_MAX_BYTES);
        return to_file_url(&src.to_string_lossy());
    };

    let cx = ((fx0 * ow as f32).round().max(0.0) as u32).min(ow.saturating_sub(1));
    let cy = ((fy0 * oh as f32).round().max(0.0) as u32).min(oh.saturating_sub(1));
    let cw = (16u32.max(((fx1 - fx0) * ow as f32).round() as u32)).min(ow - cx);
    let ch = (16u32.max(((fy1 - fy0) * oh as f32).round() as u32)).min(oh - cy);

    let cropped = decoded.crop_imm(cx, cy, cw, ch);
    let tmp = cdir.join(format!("{key}.tmp.{}.png", std::process::id()));
    if cropped.save_with_format(&tmp, ImageFormat::Png).is_ok()
        && fs::rename(&tmp, &out_png).is_ok()
    {
        prune_cache_dir(cdir, CACHE_MAX_FILES, CACHE_MAX_BYTES);
        to_file_url(&out_png.to_string_lossy())
    } else {
        let _ = fs::remove_file(&tmp);
        to_file_url(&src.to_string_lossy())
    }
}

/// Crops flat letterbox/poster borders from local album artwork and caches the resulting PNG.
pub fn crop_album_art_border(raw_url: &str) -> Result<String, String> {
    Ok(crop_album_art_with_cache(raw_url, &cache_dir()))
}

// ---- Pure-Rust JPEG annotation overlay (replaces `magick -draw`) ----

#[inline]
fn blend_px(img: &mut RgbImage, x: i64, y: i64, col: [u8; 3], alpha: f32) {
    let w = img.width() as i64;
    let h = img.height() as i64;
    if x < 0 || y < 0 || x >= w || y >= h || alpha <= 0.0 {
        return;
    }
    let a = alpha.clamp(0.0, 1.0);
    let p = img.get_pixel_mut(x as u32, y as u32);
    let inv = 1.0 - a;
    p[0] = (p[0] as f32 * inv + col[0] as f32 * a)
        .round()
        .clamp(0.0, 255.0) as u8;
    p[1] = (p[1] as f32 * inv + col[1] as f32 * a)
        .round()
        .clamp(0.0, 255.0) as u8;
    p[2] = (p[2] as f32 * inv + col[2] as f32 * a)
        .round()
        .clamp(0.0, 255.0) as u8;
}

#[derive(Clone, Copy)]
struct StrokeStyle {
    col: [u8; 3],
    alpha: f32,
    thickness: i64,
}

fn draw_line(img: &mut RgbImage, x0: i64, y0: i64, x1: i64, y1: i64, style: StrokeStyle) {
    let dx = (x1 - x0).abs();
    let dy = (y1 - y0).abs();
    let steps = dx.max(dy).max(1);
    let half = (style.thickness - 1).max(0) / 2;
    for s in 0..=steps {
        let t = s as f32 / steps as f32;
        let x = (x0 as f32 + (x1 - x0) as f32 * t).round() as i64;
        let y = (y0 as f32 + (y1 - y0) as f32 * t).round() as i64;
        if half == 0 {
            blend_px(img, x, y, style.col, style.alpha);
        } else {
            for oy in -half..=half {
                for ox in -half..=half {
                    blend_px(img, x + ox, y + oy, style.col, style.alpha);
                }
            }
        }
    }
}

fn fill_rect(img: &mut RgbImage, x1: i64, y1: i64, x2: i64, y2: i64, col: [u8; 3], alpha: f32) {
    for y in y1..=y2 {
        for x in x1..=x2 {
            blend_px(img, x, y, col, alpha);
        }
    }
}

fn stroke_rect(img: &mut RgbImage, x1: i64, y1: i64, x2: i64, y2: i64, style: StrokeStyle) {
    draw_line(img, x1, y1, x2, y1, style);
    draw_line(img, x1, y2, x2, y2, style);
    draw_line(img, x1, y1, x1, y2, style);
    draw_line(img, x2, y1, x2, y2, style);
}

fn stroke_circle(
    img: &mut RgbImage,
    cx: i64,
    cy: i64,
    radius: f32,
    col: [u8; 3],
    alpha: f32,
    thickness: f32,
) {
    let r_out = radius + thickness * 0.5;
    let r_in = (radius - thickness * 0.5).max(0.0);
    let pad = r_out.ceil() as i64 + 1;
    for y in (cy - pad)..=(cy + pad) {
        for x in (cx - pad)..=(cx + pad) {
            let dx = (x - cx) as f32;
            let dy = (y - cy) as f32;
            let d = (dx * dx + dy * dy).sqrt();
            if d >= r_in && d <= r_out {
                blend_px(img, x, y, col, alpha);
            }
        }
    }
}

fn digit_glyph(ch: char) -> [u8; 7] {
    match ch {
        '0' => [
            0b01110, 0b10001, 0b10011, 0b10101, 0b11001, 0b10001, 0b01110,
        ],
        '1' => [
            0b00100, 0b01100, 0b00100, 0b00100, 0b00100, 0b00100, 0b01110,
        ],
        '2' => [
            0b01110, 0b10001, 0b00001, 0b00110, 0b01000, 0b10000, 0b11111,
        ],
        '3' => [
            0b11110, 0b00001, 0b00001, 0b01110, 0b00001, 0b00001, 0b11110,
        ],
        '4' => [
            0b00010, 0b00110, 0b01010, 0b10010, 0b11111, 0b00010, 0b00010,
        ],
        '5' => [
            0b11111, 0b10000, 0b10000, 0b11110, 0b00001, 0b00001, 0b11110,
        ],
        '6' => [
            0b01110, 0b10000, 0b10000, 0b11110, 0b10001, 0b10001, 0b01110,
        ],
        '7' => [
            0b11111, 0b00001, 0b00010, 0b00100, 0b01000, 0b01000, 0b01000,
        ],
        '8' => [
            0b01110, 0b10001, 0b10001, 0b01110, 0b10001, 0b10001, 0b01110,
        ],
        '9' => [
            0b01110, 0b10001, 0b10001, 0b01111, 0b00001, 0b00001, 0b01110,
        ],
        _ => [0; 7],
    }
}

fn draw_digits(
    img: &mut RgbImage,
    x: i64,
    y: i64,
    text: &str,
    col: [u8; 3],
    halo: Option<[u8; 3]>,
) {
    let mut cx = x;
    for ch in text.chars() {
        let rows = digit_glyph(ch);
        if let Some(hcol) = halo {
            for (ry, row) in rows.iter().enumerate() {
                for rx in 0..5 {
                    if (row >> (4 - rx)) & 1 == 1 {
                        for dy in -1..=1 {
                            for dx in -1..=1 {
                                if dx != 0 || dy != 0 {
                                    blend_px(img, cx + rx + dx, y + ry as i64 + dy, hcol, 0.90);
                                }
                            }
                        }
                    }
                }
            }
        }
        for (ry, row) in rows.iter().enumerate() {
            for rx in 0..5 {
                if (row >> (4 - rx)) & 1 == 1 {
                    blend_px(img, cx + rx, y + ry as i64, col, 0.98);
                }
            }
        }
        cx += 6;
    }
}

/// Renders an optional 0..1000 grounding grid, Set-of-Marks boxes, and crosshair reticle onto JPEG bytes.
pub fn overlay_annotated_jpeg(
    jpeg: &[u8],
    draw_grid: bool,
    crosshair_norm: Option<(f64, f64)>,
    marks: &[OverlayMark],
) -> Result<Vec<u8>, String> {
    if !draw_grid && crosshair_norm.is_none() && marks.is_empty() {
        return Ok(jpeg.to_vec());
    }
    let mut img = image::load_from_memory_with_format(jpeg, ImageFormat::Jpeg)
        .map_err(|e| format!("Failed decoding JPEG for overlay: {e}"))?
        .to_rgb8();
    let w = img.width() as i64;
    let h = img.height() as i64;
    if w == 0 || h == 0 {
        return Err("JPEG has zero dimensions.".to_string());
    }

    if draw_grid {
        let blue = [137, 180, 250];
        let text_col = [205, 214, 244];
        let halo_col = [17, 17, 27];
        for step in (50..=950).step_by(100) {
            let px = ((step as f64 / 1000.0) * w as f64).round() as i64;
            let py = ((step as f64 / 1000.0) * h as f64).round() as i64;
            let st = StrokeStyle {
                col: blue,
                alpha: 0.14,
                thickness: 1,
            };
            draw_line(&mut img, px, 0, px, h - 1, st);
            draw_line(&mut img, 0, py, w - 1, py, st);
        }
        for step in (100..=900).step_by(100) {
            let px = ((step as f64 / 1000.0) * w as f64).round() as i64;
            let py = ((step as f64 / 1000.0) * h as f64).round() as i64;
            let st = StrokeStyle {
                col: blue,
                alpha: if step == 500 { 0.52 } else { 0.32 },
                thickness: 1,
            };
            draw_line(&mut img, px, 0, px, h - 1, st);
            draw_line(&mut img, 0, py, w - 1, py, st);
        }
        for step in (100..=900).step_by(100) {
            let px = ((step as f64 / 1000.0) * w as f64).round() as i64;
            let py = ((step as f64 / 1000.0) * h as f64).round() as i64;
            let lx = (px + 3).min(w - 22).max(2);
            let ly = (py - 8).max(12).min(h - 10);
            let label = step.to_string();
            draw_digits(&mut img, lx, 5, &label, text_col, Some(halo_col));
            draw_digits(&mut img, 4, ly, &label, text_col, Some(halo_col));
        }
    }

    if !marks.is_empty() {
        let peach = [250, 179, 135];
        let pill_bg = [17, 17, 27];
        for m in marks {
            let x1 = m.x1.clamp(0, w - 1);
            let y1 = m.y1.clamp(0, h - 1);
            let x2 = m.x2.clamp(x1 + 1, w - 1);
            let y2 = m.y2.clamp(y1 + 1, h - 1);
            let label = m.id.to_string();
            let pill_w = 6 + (label.len() as i64) * 6;
            let px2 = (x1 + pill_w).min(w - 1);
            let py2 = (y1 + 12).min(h - 1);
            stroke_rect(
                &mut img,
                x1,
                y1,
                x2,
                y2,
                StrokeStyle {
                    col: peach,
                    alpha: 0.85,
                    thickness: 2,
                },
            );
            fill_rect(&mut img, x1, y1, px2, py2, pill_bg, 0.88);
            stroke_rect(
                &mut img,
                x1,
                y1,
                px2,
                py2,
                StrokeStyle {
                    col: peach,
                    alpha: 0.95,
                    thickness: 1,
                },
            );
            draw_digits(&mut img, x1 + 3, y1 + 3, &label, peach, None);
        }
    }

    if let Some((nx, ny)) = crosshair_norm {
        let cx = (nx.clamp(0.0, 1.0) * w as f64).round() as i64;
        let cy = (ny.clamp(0.0, 1.0) * h as f64).round() as i64;
        let cx_c = cx.clamp(0, w - 1);
        let cy_c = cy.clamp(0, h - 1);
        let white = [255, 255, 255];
        let pink = [243, 139, 168];
        let tx1 = (cx_c - 18).max(0);
        let tx2 = (cx_c + 18).min(w - 1);
        let ty1 = (cy_c - 18).max(0);
        let ty2 = (cy_c + 18).min(h - 1);
        let white_st = StrokeStyle {
            col: white,
            alpha: 0.95,
            thickness: 4,
        };
        let pink_st = StrokeStyle {
            col: pink,
            alpha: 0.98,
            thickness: 2,
        };
        stroke_circle(&mut img, cx_c, cy_c, 10.0, white, 0.95, 4.0);
        draw_line(&mut img, tx1, cy_c, tx2, cy_c, white_st);
        draw_line(&mut img, cx_c, ty1, cx_c, ty2, white_st);
        stroke_circle(&mut img, cx_c, cy_c, 10.0, pink, 0.98, 2.0);
        draw_line(&mut img, tx1, cy_c, tx2, cy_c, pink_st);
        draw_line(&mut img, cx_c, ty1, cx_c, ty2, pink_st);
    }

    let mut out = Vec::new();
    let mut cursor = Cursor::new(&mut out);
    JpegEncoder::new_with_quality(&mut cursor, 82)
        .encode_image(&img)
        .map_err(|e| format!("Failed encoding annotated JPEG: {e}"))?;
    Ok(out)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn make_textured_square(size: u32) -> RgbImage {
        let mut img = RgbImage::new(size, size);
        for y in 0..size {
            for x in 0..size {
                let r = ((x.wrapping_mul(37) ^ y.wrapping_mul(17)) % 256) as u8;
                let g = ((x.wrapping_mul(13) + y.wrapping_mul(29)) % 256) as u8;
                let b = ((x.wrapping_mul(7) ^ y.wrapping_mul(53)) % 256) as u8;
                img.put_pixel(x, y, Rgb([r, g, b]));
            }
        }
        img
    }

    #[test]
    fn crops_solid_bordered_art_and_leaves_full_bleed_untouched() {
        let full = make_textured_square(120);
        assert_eq!(detect_art_crop_box(&full), None);

        let mut bordered = RgbImage::from_pixel(120, 120, Rgb([10, 10, 12]));
        let inner = make_textured_square(70);
        for y in 0..70 {
            for x in 0..70 {
                bordered.put_pixel(x + 25, y + 25, *inner.get_pixel(x, y));
            }
        }
        let crop = detect_art_crop_box(&bordered).expect("bordered art should be cropped");
        assert!(crop.0 > 0.15 && crop.1 > 0.15 && crop.2 < 0.85 && crop.3 < 0.85);

        // Cache roundtrip test
        let tmp = std::env::temp_dir().join(format!("nova-art-test-{}", uuid::Uuid::new_v4()));
        let cache = tmp.join("cache");
        fs::create_dir_all(&tmp).unwrap();
        let src = tmp.join("cover.png");
        bordered.save_with_format(&src, ImageFormat::Png).unwrap();
        let out_url = crop_album_art_with_cache(&src.to_string_lossy(), &cache);
        assert!(out_url.starts_with("file://"));
        assert!(out_url.contains("nova-art-test-") && out_url.ends_with(".png"));
        assert!(out_url != to_file_url(&src.to_string_lossy()));
        let _ = fs::remove_dir_all(&tmp);
    }

    #[test]
    fn overlay_annotated_jpeg_preserves_size_and_modifies_pixels() {
        let base = RgbImage::from_pixel(200, 120, Rgb([30, 32, 48]));
        let mut raw = Vec::new();
        JpegEncoder::new_with_quality(&mut Cursor::new(&mut raw), 90)
            .encode_image(&base)
            .unwrap();
        let marks = [OverlayMark {
            id: 3,
            x1: 20,
            y1: 20,
            x2: 80,
            y2: 60,
        }];
        let annotated = overlay_annotated_jpeg(&raw, true, Some((0.5, 0.5)), &marks).unwrap();
        assert_ne!(annotated, raw);
        let decoded = image::load_from_memory_with_format(&annotated, ImageFormat::Jpeg)
            .unwrap()
            .to_rgb8();
        assert_eq!(decoded.dimensions(), (200, 120));
        assert_ne!(decoded.get_pixel(100, 60), &Rgb([30, 32, 48]));
    }
}
