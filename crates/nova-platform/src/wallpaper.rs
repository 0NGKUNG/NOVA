//! Native wallpaper directory scanner, validator, and pure-Rust k-means palette extractor.

use image::imageops::FilterType;
use image::{GenericImageView, ImageReader};
use serde::{Deserialize, Serialize};
use std::collections::{HashMap, HashSet};
use std::fs;
use std::path::{Path, PathBuf};
use std::sync::{Mutex, OnceLock};
use std::time::UNIX_EPOCH;

const MAX_WALLPAPER_BYTES: u64 = 40 * 1024 * 1024;
const ALLOWED_EXTS: &[&str] = &["png", "jpg", "jpeg", "webp", "bmp"];

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct WallpaperItem {
    pub path: String,
    pub url: String,
    pub name: String,
    pub size_bytes: u64,
    pub modified_unix: u64,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct WallpaperPalette {
    pub accent: String,
    pub swatches: Vec<String>,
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

pub fn path_to_file_url(path: &Path) -> String {
    format!("file://{}", percent_encode_path(&path.to_string_lossy()))
}

fn expand_tilde(raw: &str, home: &Path) -> PathBuf {
    let s = raw.trim();
    if s == "~" {
        home.to_path_buf()
    } else if let Some(rest) = s.strip_prefix("~/") {
        home.join(rest)
    } else {
        PathBuf::from(s)
    }
}

fn has_allowed_ext(path: &Path) -> bool {
    path.extension()
        .and_then(|e| e.to_str())
        .map(|s| s.to_ascii_lowercase())
        .is_some_and(|ext| ALLOWED_EXTS.contains(&ext.as_str()))
}

pub fn validate_wallpaper_path(raw: &str) -> Result<PathBuf, String> {
    let home = nova_core::fs_utils::user_home_dir()
        .ok_or_else(|| "Could not determine user home directory.".to_string())?;
    validate_wallpaper_path_in_home(raw, &home)
}

pub(crate) fn validate_wallpaper_path_in_home(raw: &str, home: &Path) -> Result<PathBuf, String> {
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return Err("Wallpaper path cannot be empty.".to_string());
    }
    let expanded = expand_tilde(trimmed, home);
    let canon_home = fs::canonicalize(home).unwrap_or_else(|_| home.to_path_buf());
    let canon =
        fs::canonicalize(&expanded).map_err(|e| format!("Wallpaper file not found: {e}"))?;
    if !canon.starts_with(&canon_home) {
        return Err("Wallpaper must be inside your home directory.".to_string());
    }
    if !has_allowed_ext(&canon) {
        return Err(
            "Unsupported wallpaper extension. Use png, jpg, jpeg, webp, or bmp.".to_string(),
        );
    }
    let meta =
        fs::metadata(&canon).map_err(|e| format!("Failed reading wallpaper metadata: {e}"))?;
    if !meta.is_file() {
        return Err("Wallpaper path is not a regular file.".to_string());
    }
    if meta.len() == 0 || meta.len() > MAX_WALLPAPER_BYTES {
        return Err("Wallpaper must be non-empty and under 40 MB.".to_string());
    }
    Ok(canon)
}

/// Imports an external image file into `~/Pictures/wallpapers/` atomically, avoiding duplicate copies.
pub fn import_wallpaper_file(src: &Path) -> Result<PathBuf, String> {
    let home = nova_core::fs_utils::user_home_dir()
        .ok_or_else(|| "Could not determine user home directory.".to_string())?;
    import_wallpaper_file_into_home(src, &home)
}

pub(crate) fn import_wallpaper_file_into_home(src: &Path, home: &Path) -> Result<PathBuf, String> {
    let canon = fs::canonicalize(src).map_err(|e| format!("Selected file not found: {e}"))?;
    let meta = fs::metadata(&canon).map_err(|e| format!("Failed reading selected file: {e}"))?;
    if !meta.is_file() {
        return Err("Selected path is not a regular file.".to_string());
    }
    if !has_allowed_ext(&canon) {
        return Err(
            "Unsupported wallpaper extension. Use png, jpg, jpeg, webp, or bmp.".to_string(),
        );
    }
    if meta.len() == 0 || meta.len() > MAX_WALLPAPER_BYTES {
        return Err("Wallpaper must be non-empty and under 40 MB.".to_string());
    }

    // Fast header check so corrupt/renamed files are rejected before copying.
    let (w, h) = ImageReader::open(&canon)
        .and_then(|r| r.with_guessed_format())
        .map_err(|e| format!("Failed opening image: {e}"))?
        .into_dimensions()
        .map_err(|e| format!("Invalid or corrupted image file: {e}"))?;
    if w == 0 || h == 0 {
        return Err("Image has zero dimensions.".to_string());
    }

    let dest_dir = home.join("Pictures").join("wallpapers");
    fs::create_dir_all(&dest_dir)
        .map_err(|e| format!("Failed creating wallpapers directory: {e}"))?;
    let canon_dest_dir = fs::canonicalize(&dest_dir).unwrap_or_else(|_| dest_dir.clone());
    if canon.starts_with(&canon_dest_dir) {
        return Ok(canon);
    }

    let orig_name = canon
        .file_name()
        .and_then(|n| n.to_str())
        .ok_or_else(|| "Selected filename is invalid.".to_string())?;
    let mut dest = canon_dest_dir.join(orig_name);
    if dest.exists() {
        let same_bytes = fs::metadata(&dest)
            .ok()
            .is_some_and(|dm| dm.len() == meta.len())
            && fs::read(&dest).ok() == fs::read(&canon).ok();
        if same_bytes {
            return Ok(fs::canonicalize(&dest).unwrap_or(dest));
        }
        let stem = canon
            .file_stem()
            .and_then(|s| s.to_str())
            .filter(|s| !s.is_empty())
            .unwrap_or("wallpaper");
        let ext = canon.extension().and_then(|e| e.to_str()).unwrap_or("png");
        let mut found = None;
        for n in 1..=999 {
            let candidate = canon_dest_dir.join(format!("{stem}-{n}.{ext}"));
            if !candidate.exists() {
                found = Some(candidate);
                break;
            }
            let cand_same = fs::metadata(&candidate)
                .ok()
                .is_some_and(|dm| dm.len() == meta.len())
                && fs::read(&candidate).ok() == fs::read(&canon).ok();
            if cand_same {
                return Ok(fs::canonicalize(&candidate).unwrap_or(candidate));
            }
        }
        dest = found.ok_or_else(|| "Too many wallpaper files share that name.".to_string())?;
    }

    let tmp = canon_dest_dir.join(format!(".import-{}.tmp", uuid::Uuid::new_v4()));
    if let Err(e) = fs::copy(&canon, &tmp) {
        let _ = fs::remove_file(&tmp);
        return Err(format!("Failed copying wallpaper: {e}"));
    }
    if let Err(e) = fs::rename(&tmp, &dest) {
        let _ = fs::remove_file(&tmp);
        return Err(format!("Failed finalizing imported wallpaper: {e}"));
    }
    Ok(fs::canonicalize(&dest).unwrap_or(dest))
}

fn scan_dir_depth2(
    dir: &Path,
    depth: usize,
    seen: &mut HashSet<PathBuf>,
    out: &mut Vec<WallpaperItem>,
) {
    let Ok(rd) = fs::read_dir(dir) else {
        return;
    };
    for entry in rd.flatten() {
        let name_os = entry.file_name();
        let name = name_os.to_string_lossy().to_string();
        if name.starts_with('.') {
            continue;
        }
        let path = entry.path();
        let Ok(meta) = fs::metadata(&path) else {
            continue;
        };
        if meta.is_dir() && depth < 2 {
            scan_dir_depth2(&path, depth + 1, seen, out);
            continue;
        }
        if !meta.is_file() || !has_allowed_ext(&path) {
            continue;
        }
        if meta.len() == 0 || meta.len() > MAX_WALLPAPER_BYTES {
            continue;
        }
        let canon = fs::canonicalize(&path).unwrap_or(path);
        if !seen.insert(canon.clone()) {
            continue;
        }
        let modified_unix = meta
            .modified()
            .ok()
            .and_then(|t| t.duration_since(UNIX_EPOCH).ok())
            .map(|d| d.as_secs())
            .unwrap_or(0);
        out.push(WallpaperItem {
            path: canon.to_string_lossy().to_string(),
            url: path_to_file_url(&canon),
            name,
            size_bytes: meta.len(),
            modified_unix,
        });
    }
}

pub fn list_wallpapers(extra_dirs: &[String]) -> Vec<WallpaperItem> {
    let Some(home) = nova_core::fs_utils::user_home_dir() else {
        return Vec::new();
    };
    let mut dirs = vec![
        home.join("Pictures").join("wallpapers"),
        home.join("Pictures").join("Wallpapers"),
        home.join("Wallpapers"),
    ];
    let canon_home = fs::canonicalize(&home).unwrap_or_else(|_| home.clone());
    for raw in extra_dirs {
        let expanded = expand_tilde(raw, &home);
        if let Ok(canon) = fs::canonicalize(&expanded) {
            if canon.starts_with(&canon_home) && canon.is_dir() {
                dirs.push(canon);
            }
        }
    }
    let mut seen = HashSet::new();
    let mut items = Vec::new();
    for dir in dirs {
        if dir.is_dir() {
            scan_dir_depth2(&dir, 0, &mut seen, &mut items);
        }
    }
    items.sort_by(|a, b| {
        b.modified_unix
            .cmp(&a.modified_unix)
            .then_with(|| a.name.cmp(&b.name))
    });
    items
}

/// Parses `path = ...` or `wallpaper = ..., ...` from a legacy `hyprpaper.conf` text.
pub fn parse_hyprpaper_conf_path(txt: &str, home: &Path) -> Option<String> {
    for line in txt.lines() {
        let st = line.trim();
        if st.is_empty() || st.starts_with('#') {
            continue;
        }
        if let Some(rest) = st.strip_prefix("path") {
            if let Some(val) = rest.trim_start().strip_prefix('=') {
                let p = expand_tilde(val.trim(), home);
                if p.is_file() && has_allowed_ext(&p) {
                    return Some(
                        fs::canonicalize(&p)
                            .unwrap_or(p)
                            .to_string_lossy()
                            .to_string(),
                    );
                }
            }
        }
        if let Some(rest) = st.strip_prefix("wallpaper") {
            if let Some(val) = rest.trim_start().strip_prefix('=') {
                if let Some((_mon, path_part)) = val.split_once(',') {
                    let p = expand_tilde(path_part.trim(), home);
                    if p.is_file() && has_allowed_ext(&p) {
                        return Some(
                            fs::canonicalize(&p)
                                .unwrap_or(p)
                                .to_string_lossy()
                                .to_string(),
                        );
                    }
                }
            }
        }
    }
    None
}

/// One-time bootstrap: reads legacy `hyprpaper.conf` if present, else returns newest image in wallpaper dirs.
pub fn detect_initial_wallpaper_path() -> Option<String> {
    if let Some(home) = nova_core::fs_utils::user_home_dir() {
        let cfg_base = std::env::var_os("XDG_CONFIG_HOME")
            .filter(|v| !v.is_empty())
            .map(PathBuf::from)
            .unwrap_or_else(|| home.join(".config"));
        let conf = cfg_base.join("hypr").join("hyprpaper.conf");
        if let Ok(txt) = fs::read_to_string(&conf) {
            if let Some(p) = parse_hyprpaper_conf_path(&txt, &home) {
                return Some(p);
            }
        }
    }
    list_wallpapers(&[]).into_iter().next().map(|i| i.path)
}

// ---- Pure-Rust k-means palette extraction ----

fn rgb_to_hsl(r: f64, g: f64, b: f64) -> (f64, f64, f64) {
    let max = r.max(g).max(b);
    let min = r.min(g).min(b);
    let l = 0.5 * (max + min);
    let d = max - min;
    if d < 1e-6 {
        return (0.0, 0.0, l);
    }
    let s = if l > 0.5 {
        d / (2.0 - max - min)
    } else {
        d / (max + min)
    };
    let h = if (max - r).abs() < 1e-6 {
        ((g - b) / d + if g < b { 6.0 } else { 0.0 }) / 6.0
    } else if (max - g).abs() < 1e-6 {
        ((b - r) / d + 2.0) / 6.0
    } else {
        ((r - g) / d + 4.0) / 6.0
    };
    (h, s, l)
}

fn hue_to_rgb(p: f64, q: f64, mut t: f64) -> f64 {
    if t < 0.0 {
        t += 1.0;
    }
    if t > 1.0 {
        t -= 1.0;
    }
    if t < 1.0 / 6.0 {
        return p + (q - p) * 6.0 * t;
    }
    if t < 0.5 {
        return q;
    }
    if t < 2.0 / 3.0 {
        return p + (q - p) * (2.0 / 3.0 - t) * 6.0;
    }
    p
}

fn hsl_to_hex(h: f64, s: f64, l: f64) -> String {
    let (r, g, b) = if s < 1e-6 {
        (l, l, l)
    } else {
        let q = if l < 0.5 {
            l * (1.0 + s)
        } else {
            l + s - l * s
        };
        let p = 2.0 * l - q;
        (
            hue_to_rgb(p, q, h + 1.0 / 3.0),
            hue_to_rgb(p, q, h),
            hue_to_rgb(p, q, h - 1.0 / 3.0),
        )
    };
    let to_u8 = |v: f64| (v.clamp(0.0, 1.0) * 255.0).round() as u8;
    format!("#{:02x}{:02x}{:02x}", to_u8(r), to_u8(g), to_u8(b))
}

fn normalize_for_dark_ui(rgb: [f64; 3]) -> (String, f64) {
    let (h, s, l) = rgb_to_hsl(rgb[0] / 255.0, rgb[1] / 255.0, rgb[2] / 255.0);
    let ns = if s < 0.08 { 0.35 } else { s.clamp(0.48, 0.88) };
    let nl = l.clamp(0.62, 0.78);
    (hsl_to_hex(h, ns, nl), h)
}

fn hue_distance(a: f64, b: f64) -> f64 {
    let d = (a - b).abs();
    d.min(1.0 - d)
}

fn palette_cache() -> &'static Mutex<HashMap<String, WallpaperPalette>> {
    static CACHE: OnceLock<Mutex<HashMap<String, WallpaperPalette>>> = OnceLock::new();
    CACHE.get_or_init(|| Mutex::new(HashMap::new()))
}

fn extract_palette_from_rgb_samples(samples: &[[f64; 3]]) -> WallpaperPalette {
    const K: usize = 6;
    const ITERS: usize = 12;

    if samples.is_empty() {
        return WallpaperPalette {
            accent: "#89b4fa".to_string(),
            swatches: vec!["#89b4fa".to_string()],
        };
    }

    // Deterministic evenly spaced initial centroids.
    let mut centroids = [[0.0f64; 3]; K];
    for (ci, c) in centroids.iter_mut().enumerate() {
        let idx = ((ci * samples.len()) / K).min(samples.len() - 1);
        *c = samples[idx];
    }

    let mut counts = [0usize; K];
    for _ in 0..ITERS {
        let mut sums = [[0.0f64; 3]; K];
        counts = [0usize; K];
        for p in samples {
            let mut best = 0usize;
            let mut best_d = f64::MAX;
            for (ci, c) in centroids.iter().enumerate() {
                let dr = p[0] - c[0];
                let dg = p[1] - c[1];
                let db = p[2] - c[2];
                let d = dr * dr + dg * dg + db * db;
                if d < best_d {
                    best_d = d;
                    best = ci;
                }
            }
            sums[best][0] += p[0];
            sums[best][1] += p[1];
            sums[best][2] += p[2];
            counts[best] += 1;
        }
        for ci in 0..K {
            if counts[ci] > 0 {
                let n = counts[ci] as f64;
                centroids[ci] = [sums[ci][0] / n, sums[ci][1] / n, sums[ci][2] / n];
            }
        }
    }

    let total = samples.len().max(1) as f64;
    let mut scored: Vec<(f64, [f64; 3])> = Vec::with_capacity(K);
    for ci in 0..K {
        if counts[ci] == 0 {
            continue;
        }
        let c = centroids[ci];
        let max_c = c[0].max(c[1]).max(c[2]) / 255.0;
        let min_c = c[0].min(c[1]).min(c[2]) / 255.0;
        let chroma = max_c - min_c;
        let luma = (0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2]) / 255.0;
        let weight = (counts[ci] as f64 / total).sqrt();
        let luma_pref = (1.0 - (luma - 0.55).abs() * 0.7).max(0.15);
        let score = (chroma + 0.04) * luma_pref * weight;
        scored.push((score, c));
    }
    scored.sort_by(|a, b| b.0.total_cmp(&a.0));

    let mut swatches: Vec<String> = Vec::new();
    let mut hues: Vec<f64> = Vec::new();
    for (_sc, rgb) in &scored {
        let (hex, h) = normalize_for_dark_ui(*rgb);
        let distinct = hues.iter().all(|&eh| hue_distance(eh, h) >= 0.07);
        if (distinct || swatches.is_empty()) && !swatches.contains(&hex) {
            swatches.push(hex);
            hues.push(h);
        }
        if swatches.len() >= 5 {
            break;
        }
    }
    if swatches.is_empty() {
        swatches.push("#89b4fa".to_string());
    }
    WallpaperPalette {
        accent: swatches[0].clone(),
        swatches,
    }
}

pub fn extract_wallpaper_palette(path: &Path) -> Result<WallpaperPalette, String> {
    let canon = fs::canonicalize(path).map_err(|e| format!("Wallpaper not found: {e}"))?;
    let meta = fs::metadata(&canon).map_err(|e| format!("Failed reading wallpaper: {e}"))?;
    let mtime_ns = meta
        .modified()
        .ok()
        .and_then(|t| t.duration_since(UNIX_EPOCH).ok())
        .map(|d| d.as_nanos())
        .unwrap_or(0);
    let cache_key = format!("{}|{}|{mtime_ns}", canon.display(), meta.len());

    if let Some(hit) = palette_cache()
        .lock()
        .unwrap_or_else(|e| e.into_inner())
        .get(&cache_key)
        .cloned()
    {
        return Ok(hit);
    }

    let decoded = ImageReader::open(&canon)
        .and_then(|r| r.with_guessed_format())
        .map_err(|e| format!("Failed opening wallpaper: {e}"))?
        .decode()
        .map_err(|e| format!("Failed decoding wallpaper: {e}"))?;
    let (ow, oh) = decoded.dimensions();
    if ow == 0 || oh == 0 {
        return Err("Wallpaper image has zero dimensions.".to_string());
    }
    let scale = (96.0 / ow.max(oh) as f32).min(1.0);
    let sw = 16u32.max((ow as f32 * scale).round() as u32);
    let sh = 16u32.max((oh as f32 * scale).round() as u32);
    let small = decoded.resize_exact(sw, sh, FilterType::Triangle).to_rgb8();

    let samples: Vec<[f64; 3]> = small
        .pixels()
        .map(|p| [p[0] as f64, p[1] as f64, p[2] as f64])
        .collect();
    let palette = extract_palette_from_rgb_samples(&samples);

    palette_cache()
        .lock()
        .unwrap_or_else(|e| e.into_inner())
        .insert(cache_key, palette.clone());
    Ok(palette)
}

#[cfg(test)]
mod tests {
    use super::*;
    use image::{ImageFormat, Rgb, RgbImage};

    #[test]
    fn kmeans_extracts_vibrant_dark_ui_readable_accents() {
        let mut samples = Vec::new();
        for _ in 0..80 {
            samples.push([20.0, 24.0, 35.0]);
        }
        for _ in 0..120 {
            samples.push([245.0, 130.0, 60.0]);
        }
        let pal = extract_palette_from_rgb_samples(&samples);
        assert!(pal.accent.starts_with('#') && pal.accent.len() == 7);
        let r = u8::from_str_radix(&pal.accent[1..3], 16).unwrap();
        let g = u8::from_str_radix(&pal.accent[3..5], 16).unwrap();
        let b = u8::from_str_radix(&pal.accent[5..7], 16).unwrap();
        assert!(
            r > b && g > b,
            "peach/orange dominant image should yield warm accent, got {}",
            pal.accent
        );
        assert!(!pal.swatches.is_empty() && pal.swatches.len() <= 5);
    }

    #[test]
    fn parses_hyprpaper_conf_formats() {
        let dir = std::env::temp_dir().join(format!("nova-hp-conf-{}", uuid::Uuid::new_v4()));
        fs::create_dir_all(&dir).unwrap();
        let img = dir.join("wall.png");
        RgbImage::from_pixel(4, 4, Rgb([10, 20, 30]))
            .save_with_format(&img, ImageFormat::Png)
            .unwrap();

        let modern = format!(
            "wallpaper {{\n    monitor =\n    path = {}\n}}\n",
            img.display()
        );
        assert_eq!(
            parse_hyprpaper_conf_path(&modern, &dir).as_deref(),
            Some(fs::canonicalize(&img).unwrap().to_string_lossy().as_ref())
        );

        let legacy = format!("wallpaper = eDP-1, {}\n", img.display());
        assert_eq!(
            parse_hyprpaper_conf_path(&legacy, &dir).as_deref(),
            Some(fs::canonicalize(&img).unwrap().to_string_lossy().as_ref())
        );
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn scans_and_validates_wallpapers_safely() {
        let home = std::env::temp_dir().join(format!("nova-wall-scan-{}", uuid::Uuid::new_v4()));
        let wdir = home.join("Pictures").join("wallpapers");
        fs::create_dir_all(&wdir).unwrap();
        let good = wdir.join("sky.png");
        let hidden = wdir.join(".hidden.png");
        let bad = wdir.join("notes.txt");
        let outside =
            std::env::temp_dir().join(format!("nova-outside-{}.png", uuid::Uuid::new_v4()));

        RgbImage::from_pixel(8, 8, Rgb([50, 120, 220]))
            .save_with_format(&good, ImageFormat::Png)
            .unwrap();
        fs::write(&hidden, b"x").unwrap();
        fs::write(&bad, b"txt").unwrap();
        fs::write(&outside, b"png").unwrap();

        assert!(validate_wallpaper_path_in_home(&good.to_string_lossy(), &home).is_ok());
        assert!(validate_wallpaper_path_in_home(&bad.to_string_lossy(), &home).is_err());
        assert!(validate_wallpaper_path_in_home(&outside.to_string_lossy(), &home).is_err());

        let mut seen = HashSet::new();
        let mut items = Vec::new();
        scan_dir_depth2(&wdir, 0, &mut seen, &mut items);
        assert_eq!(items.len(), 1);
        assert_eq!(items[0].name, "sky.png");

        let _ = fs::remove_file(&outside);
        let _ = fs::remove_dir_all(&home);
    }

    #[test]
    fn imports_wallpapers_atomically_with_dedup_and_collision_handling() {
        let root = std::env::temp_dir().join(format!("nova-wall-imp-{}", uuid::Uuid::new_v4()));
        let home = root.join("home");
        let src_dir = root.join("downloads");
        fs::create_dir_all(&home).unwrap();
        fs::create_dir_all(&src_dir).unwrap();

        let src_a = src_dir.join("sunset.png");
        RgbImage::from_pixel(8, 8, Rgb([240, 120, 40]))
            .save_with_format(&src_a, ImageFormat::Png)
            .unwrap();

        let first = import_wallpaper_file_into_home(&src_a, &home).unwrap();
        assert_eq!(
            first,
            fs::canonicalize(home.join("Pictures/wallpapers/sunset.png")).unwrap()
        );

        // Re-importing the exact same file reuses existing copy without creating -1.
        let dup = import_wallpaper_file_into_home(&src_a, &home).unwrap();
        assert_eq!(dup, first);

        // Importing a different image with the same name writes sunset-1.png.
        let src_b = src_dir.join("other");
        fs::create_dir_all(&src_b).unwrap();
        let src_b_img = src_b.join("sunset.png");
        RgbImage::from_pixel(8, 8, Rgb([30, 80, 220]))
            .save_with_format(&src_b_img, ImageFormat::Png)
            .unwrap();
        let collided = import_wallpaper_file_into_home(&src_b_img, &home).unwrap();
        assert_eq!(
            collided,
            fs::canonicalize(home.join("Pictures/wallpapers/sunset-1.png")).unwrap()
        );

        // Rejects non-image extension and corrupt/empty files.
        let txt = src_dir.join("notes.txt");
        fs::write(&txt, b"hello").unwrap();
        assert!(import_wallpaper_file_into_home(&txt, &home).is_err());

        let corrupt = src_dir.join("broken.png");
        fs::write(&corrupt, b"not a real png").unwrap();
        assert!(import_wallpaper_file_into_home(&corrupt, &home).is_err());

        let empty = src_dir.join("empty.png");
        fs::write(&empty, b"").unwrap();
        assert!(import_wallpaper_file_into_home(&empty, &home).is_err());

        let _ = fs::remove_dir_all(&root);
    }
}
