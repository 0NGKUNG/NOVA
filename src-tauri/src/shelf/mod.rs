mod clipboard;
mod win_drag;
pub use clipboard::*;
pub use win_drag::*;

use crate::fs_utils::nova_data_dir;

use crate::models::ShelfItem;

use crate::system_tools::{
    open_in_explorer, parse_data_url_with_mime, sanitize_attachment_filename, write_clipboard_text,
};

use base64::Engine;

use std::collections::hash_map::DefaultHasher;

use std::collections::HashSet;

use std::fs;

use std::hash::{Hash, Hasher};

use std::path::{Path, PathBuf};

use std::sync::atomic::{AtomicU32, AtomicU64, Ordering};

use std::time::{SystemTime, UNIX_EPOCH};

const MAX_CLIPBOARD_UNPINNED: usize = 50;

const MAX_FILE_UNPINNED: usize = 30;

const MAX_INLINE_DATA_URL_BYTES: usize = 2 * 1024 * 1024;

const MAX_FALLBACK_INLINE_IMAGE_BYTES: usize = 6 * 1024 * 1024;

const MAX_BINARY_BYTES: usize = 20 * 1024 * 1024;

const MAX_TEXT_BYTES: usize = 512 * 1024;

#[cfg(windows)]
pub fn generate_image_preview_data_url(disk_path: &str, max_dim: u32) -> Option<String> {
    let p = Path::new(disk_path);
    if !p.is_file() {
        return None;
    }
    let escaped = disk_path.replace('\'', "''");
    let max_d = max_dim.max(128);
    let ps = format!(
        "Add-Type -AssemblyName System.Drawing; \
         $src = $null; $bmp = $null; $g = $null; $ms = $null; \
         try {{ \
           $src = [System.Drawing.Image]::FromFile('{escaped}'); \
           $w = [double]$src.Width; $h = [double]$src.Height; \
           if ($w -le 0 -or $h -le 0) {{ return }} \
           $scale = [Math]::Min(1.0, {max_d}.0 / [Math]::Max($w, $h)); \
           $nw = [Math]::Max(1, [int][Math]::Round($w * $scale)); \
           $nh = [Math]::Max(1, [int][Math]::Round($h * $scale)); \
           $bmp = New-Object System.Drawing.Bitmap($nw, $nh); \
           $g = [System.Drawing.Graphics]::FromImage($bmp); \
           $g.Clear([System.Drawing.Color]::FromArgb(13, 13, 19)); \
           $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic; \
           $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::HighQuality; \
           $g.DrawImage($src, 0, 0, $nw, $nh); \
           $codec = [System.Drawing.Imaging.ImageCodecInfo]::GetImageEncoders() | Where-Object {{ $_.MimeType -eq 'image/jpeg' }} | Select-Object -First 1; \
           $ep = New-Object System.Drawing.Imaging.EncoderParameters(1); \
           $ep.Param[0] = New-Object System.Drawing.Imaging.EncoderParameter([System.Drawing.Imaging.Encoder]::Quality, [long]82); \
           $ms = New-Object System.IO.MemoryStream; \
           if ($null -ne $codec) {{ $bmp.Save($ms, $codec, $ep) }} else {{ $bmp.Save($ms, [System.Drawing.Imaging.ImageFormat]::Jpeg) }}; \
           $ep.Dispose(); \
           $b64 = [Convert]::ToBase64String($ms.ToArray()); \
           Write-Output ('data:image/jpeg;base64,' + $b64); \
         }} catch {{ }} finally {{ \
           if ($null -ne $g) {{ $g.Dispose() }}; \
           if ($null -ne $bmp) {{ $bmp.Dispose() }}; \
           if ($null -ne $src) {{ $src.Dispose() }}; \
           if ($null -ne $ms) {{ $ms.Dispose() }}; \
         }}"
    );
    let out = crate::agents::silent_std_command("powershell")
        .args(["-NoProfile", "-Command", &ps])
        .output()
        .ok()?;
    if !out.status.success() {
        return None;
    }
    let stdout = String::from_utf8_lossy(&out.stdout);
    stdout
        .lines()
        .map(str::trim)
        .find(|l| l.starts_with("data:image/"))
        .map(ToString::to_string)
}

#[cfg(not(windows))]
pub fn generate_image_preview_data_url(_disk_path: &str, _max_dim: u32) -> Option<String> {
    None
}

fn backfill_image_preview_from_disk(disk_path: &str, mime_hint: Option<&str>) -> Option<String> {
    if let Some(preview) = generate_image_preview_data_url(disk_path, 1280) {
        return Some(preview);
    }
    let bytes = fs::read(disk_path).ok()?;
    if bytes.is_empty() || bytes.len() > MAX_FALLBACK_INLINE_IMAGE_BYTES {
        return None;
    }
    let mime = mime_hint
        .map(str::trim)
        .filter(|s| s.starts_with("image/"))
        .unwrap_or("image/png");
    let b64 = base64::engine::general_purpose::STANDARD.encode(&bytes);
    Some(format!("data:{mime};base64,{b64}"))
}

pub fn shelf_store_path() -> PathBuf {
    nova_data_dir().join("shelf.json")
}

pub fn shelf_files_dir() -> PathBuf {
    nova_data_dir().join("shelf").join("files")
}

pub fn compute_content_hash(section: &str, kind: &str, key_bytes: &[u8]) -> String {
    let mut hasher = DefaultHasher::new();
    section.hash(&mut hasher);
    kind.hash(&mut hasher);
    key_bytes.len().hash(&mut hasher);
    let sample_len = key_bytes.len().min(65_536);
    key_bytes[..sample_len].hash(&mut hasher);
    if key_bytes.len() > sample_len {
        key_bytes[key_bytes.len().saturating_sub(4096)..].hash(&mut hasher);
    }
    format!("{:016x}", hasher.finish())
}

pub fn make_text_preview(text: &str) -> (String, String) {
    let trimmed = text.trim();
    let first_line = trimmed
        .lines()
        .map(str::trim)
        .find(|l| !l.is_empty())
        .unwrap_or("Empty text");
    let title: String = first_line.chars().take(68).collect();
    let compact: String = trimmed
        .split_whitespace()
        .collect::<Vec<_>>()
        .join(" ")
        .chars()
        .take(220)
        .collect();
    (title, compact)
}

pub fn payload_fingerprint(item: &ShelfItem) -> Option<String> {
    if let Some(ref txt) = item.text_content {
        let trimmed = txt.trim();
        if !trimmed.is_empty() {
            let mut hasher = DefaultHasher::new();
            "text".hash(&mut hasher);
            trimmed.hash(&mut hasher);
            return Some(format!("text:{:016x}", hasher.finish()));
        }
    }
    if let Some(ref data_url) = item.data_url {
        let trimmed = data_url.trim();
        if !trimmed.is_empty() {
            let mut hasher = DefaultHasher::new();
            "data".hash(&mut hasher);
            trimmed.len().hash(&mut hasher);
            trimmed.hash(&mut hasher);
            return Some(format!("data:{:016x}", hasher.finish()));
        }
    }
    if item.size_bytes > 0 {
        let mut hasher = DefaultHasher::new();
        item.kind.hash(&mut hasher);
        item.size_bytes.hash(&mut hasher);
        item.title.trim().to_lowercase().hash(&mut hasher);
        return Some(format!("bin:{:016x}", hasher.finish()));
    }
    None
}

/// Normalizes legacy items (e.g. moving snips out of `"file"` into `"clipboard"`) and
/// removes cross-section or within-section duplicates while keeping `"file"` items over `"clipboard"`.
/// Returns disk paths of evicted duplicate items so callers can clean them up when desired.
pub fn normalize_and_dedupe_shelf_items(items: &mut Vec<ShelfItem>) -> Vec<Option<String>> {
    for it in items.iter_mut() {
        if it.section == "file" && it.source.as_deref() == Some("snip") {
            it.section = "clipboard".to_string();
        }
    }
    sort_shelf_items(items);

    let file_fps: HashSet<String> = items
        .iter()
        .filter(|it| it.section == "file")
        .filter_map(payload_fingerprint)
        .collect();

    let mut seen_keys: HashSet<String> = HashSet::new();
    let mut evicted_paths: Vec<Option<String>> = Vec::new();
    let mut retained: Vec<ShelfItem> = Vec::with_capacity(items.len());

    for it in items.drain(..) {
        if it.section == "clipboard" {
            if let Some(fp) = payload_fingerprint(&it) {
                if file_fps.contains(&fp) {
                    evicted_paths.push(it.disk_path);
                    continue;
                }
            }
        }
        let dedup_key = payload_fingerprint(&it)
            .map(|fp| format!("{}:{}", it.section, fp))
            .unwrap_or_else(|| format!("{}:{}", it.section, it.content_hash));
        if !seen_keys.insert(dedup_key) {
            evicted_paths.push(it.disk_path);
            continue;
        }
        retained.push(it);
    }

    *items = retained;
    evicted_paths
}

fn read_raw_shelf_items(path: &Path) -> Vec<ShelfItem> {
    fs::read_to_string(path)
        .ok()
        .and_then(|raw| serde_json::from_str::<Vec<ShelfItem>>(&raw).ok())
        .unwrap_or_default()
}

pub fn load_shelf_items() -> Vec<ShelfItem> {
    let path = shelf_store_path();
    let mut items = read_raw_shelf_items(&path);
    let before_len = items.len();
    let had_snip_in_file = items
        .iter()
        .any(|it| it.section == "file" && it.source.as_deref() == Some("snip"));
    let evicted = normalize_and_dedupe_shelf_items(&mut items);
    let mut healed_previews = false;
    for it in items.iter_mut() {
        if it.kind == "image"
            && it
                .data_url
                .as_deref()
                .map(str::trim)
                .filter(|s| !s.is_empty())
                .is_none()
        {
            if let Some(ref disk_path) = it.disk_path {
                if let Some(preview) =
                    backfill_image_preview_from_disk(disk_path, it.mime_type.as_deref())
                {
                    it.data_url = Some(preview);
                    healed_previews = true;
                }
            }
        }
    }
    if !evicted.is_empty() || had_snip_in_file || items.len() != before_len || healed_previews {
        for path_opt in evicted {
            remove_shelf_disk_artifact(path_opt.as_deref());
        }
        let _ = save_shelf_items(&items);
    }
    items
}

pub fn save_shelf_items_to(path: &Path, items: &[ShelfItem]) -> Result<(), String> {
    if let Some(parent) = path.parent() {
        fs::create_dir_all(parent).map_err(|e| format!("Failed creating shelf dir: {e}"))?;
    }
    let tmp = path.with_extension("json.tmp");
    let serialized = serde_json::to_string_pretty(items)
        .map_err(|e| format!("Failed serializing shelf items: {e}"))?;
    fs::write(&tmp, serialized).map_err(|e| format!("Failed writing shelf temp file: {e}"))?;
    let _ = fs::remove_file(path);
    fs::rename(&tmp, path).map_err(|e| format!("Failed replacing shelf file: {e}"))?;
    Ok(())
}

pub fn save_shelf_items(items: &[ShelfItem]) -> Result<(), String> {
    save_shelf_items_to(&shelf_store_path(), items)
}

fn remove_shelf_disk_artifact(disk_path: Option<&str>) {
    let Some(raw) = disk_path.map(str::trim).filter(|s| !s.is_empty()) else {
        return;
    };
    let p = Path::new(raw);
    let root = shelf_files_dir();
    if let Some(parent) = p.parent() {
        // Only remove folders strictly inside our shelf/files directory.
        if parent.parent() == Some(root.as_path()) && parent.is_dir() {
            let _ = fs::remove_dir_all(parent);
            return;
        }
    }
    if p.is_file() && p.starts_with(&root) {
        let _ = fs::remove_file(p);
    }
}

pub fn sort_shelf_items(items: &mut [ShelfItem]) {
    items.sort_by(|a, b| {
        b.pinned
            .cmp(&a.pinned)
            .then_with(|| b.created_at.cmp(&a.created_at))
    });
}

pub fn upsert_shelf_item(items: &mut Vec<ShelfItem>, mut incoming: ShelfItem) -> ShelfItem {
    let incoming_fp = payload_fingerprint(&incoming);

    // Never allow clipboard duplicates when an attached file with the same payload already exists.
    if incoming.section == "clipboard" {
        if let Some(ref fp) = incoming_fp {
            if let Some(existing_file) = items
                .iter()
                .find(|it| it.section == "file" && payload_fingerprint(it).as_ref() == Some(fp))
                .cloned()
            {
                remove_shelf_disk_artifact(incoming.disk_path.as_deref());
                return existing_file;
            }
        }
    }

    if !incoming.content_hash.is_empty() {
        if let Some(existing) = items
            .iter_mut()
            .find(|it| it.section == incoming.section && it.content_hash == incoming.content_hash)
        {
            existing.created_at = incoming.created_at.clone();
            if incoming.title != existing.title && !incoming.title.is_empty() {
                existing.title = incoming.title.clone();
            }
            if existing.disk_path.is_none() && incoming.disk_path.is_some() {
                existing.disk_path = incoming.disk_path.clone();
            } else if incoming.disk_path.is_some() && incoming.disk_path != existing.disk_path {
                // Clean up newly written duplicate file on disk if we already have one.
                remove_shelf_disk_artifact(incoming.disk_path.as_deref());
            }
            if existing.data_url.is_none() && incoming.data_url.is_some() {
                existing.data_url = incoming.data_url.clone();
            }
            let updated = existing.clone();
            sort_shelf_items(items);
            return updated;
        }
    }

    // Attaching a file supersedes any matching clipboard duplicate while preserving pin state.
    if incoming.section == "file" {
        if let Some(ref fp) = incoming_fp {
            let mut removed_paths: Vec<Option<String>> = Vec::new();
            items.retain(|it| {
                if it.section == "clipboard" && payload_fingerprint(it).as_ref() == Some(fp) {
                    if it.pinned {
                        incoming.pinned = true;
                    }
                    removed_paths.push(it.disk_path.clone());
                    false
                } else {
                    true
                }
            });
            for path_opt in removed_paths {
                remove_shelf_disk_artifact(path_opt.as_deref());
            }
        }
    }

    items.insert(0, incoming.clone());
    sort_shelf_items(items);

    // Enforce unpinned retention limits per section while never deleting pinned items.
    let mut evicted_paths: Vec<Option<String>> = Vec::new();
    for (sec, cap) in [
        ("clipboard", MAX_CLIPBOARD_UNPINNED),
        ("file", MAX_FILE_UNPINNED),
    ] {
        let mut unpinned_seen = 0usize;
        items.retain(|it| {
            if it.section != sec || it.pinned {
                return true;
            }
            unpinned_seen += 1;
            if unpinned_seen <= cap {
                true
            } else {
                evicted_paths.push(it.disk_path.clone());
                false
            }
        });
    }

    for path_opt in evicted_paths {
        remove_shelf_disk_artifact(path_opt.as_deref());
    }

    incoming.disk_path = items
        .iter()
        .find(|i| i.id == incoming.id)
        .and_then(|i| i.disk_path.clone());
    incoming
}

pub struct AddShelfParams {
    pub section: String,
    pub kind: String,
    pub title: Option<String>,
    pub text_content: Option<String>,
    pub mime_type: Option<String>,
    pub data_url: Option<String>,
    pub source: Option<String>,
    pub pinned: bool,
}

fn write_shelf_disk_file(item_id: &str, name: &str, bytes: &[u8]) -> Option<String> {
    let dir = shelf_files_dir().join(item_id);
    if fs::create_dir_all(&dir).is_err() {
        return None;
    }
    let safe_name = sanitize_attachment_filename(name);
    let out = dir.join(safe_name);
    if fs::write(&out, bytes).is_err() {
        return None;
    }
    Some(out.to_string_lossy().to_string())
}

pub fn build_and_store_shelf_item(
    items: &mut Vec<ShelfItem>,
    params: AddShelfParams,
) -> Result<ShelfItem, String> {
    let section = match params.section.trim() {
        "file" => "file".to_string(),
        "clipboard" => "clipboard".to_string(),
        other => return Err(format!("Unsupported shelf section: {other}")),
    };
    let kind = match params.kind.trim() {
        "text" | "image" | "file" => params.kind.trim().to_string(),
        other => return Err(format!("Unsupported shelf item kind: {other}")),
    };

    let id = uuid::Uuid::new_v4().to_string();
    let created_at = chrono::Utc::now().to_rfc3339();

    if kind == "text" {
        let text = params.text_content.unwrap_or_default();
        if text.trim().is_empty() {
            return Err("Text content cannot be empty".to_string());
        }
        let clipped: String = if text.len() > MAX_TEXT_BYTES {
            text.chars().take(128_000).collect()
        } else {
            text
        };
        let (auto_title, preview) = make_text_preview(&clipped);
        let title = params
            .title
            .map(|t| t.trim().to_string())
            .filter(|t| !t.is_empty())
            .unwrap_or(auto_title);
        let disk_path = if section == "file" {
            let safe_name = sanitize_attachment_filename(&title);
            write_shelf_disk_file(&id, &safe_name, clipped.as_bytes())
        } else {
            None
        };
        let content_hash = compute_content_hash(&section, "text", clipped.as_bytes());
        let item = ShelfItem {
            id,
            section,
            kind: "text".to_string(),
            title,
            preview,
            size_bytes: clipped.len() as u64,
            text_content: Some(clipped),
            mime_type: params.mime_type.or_else(|| Some("text/plain".to_string())),
            disk_path,
            data_url: None,
            pinned: params.pinned,
            source: params.source,
            created_at,
            content_hash,
        };
        return Ok(upsert_shelf_item(items, item));
    }

    // Image or File payload
    let raw_name = params
        .title
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .unwrap_or(if kind == "image" {
            "image.png"
        } else {
            "attachment.bin"
        });
    let safe_name = sanitize_attachment_filename(raw_name);

    let (bytes, resolved_mime, inline_data_url): (Vec<u8>, Option<String>, Option<String>) =
        if let Some(raw_data) = params.data_url.as_deref().map(str::trim).filter(|s| !s.is_empty()) {
            let (mime_opt, b64) = match parse_data_url_with_mime(raw_data) {
                Some((m, b)) => (Some(m), b),
                None => (params.mime_type.clone(), raw_data.to_string()),
            };
            let decoded = base64::engine::general_purpose::STANDARD
                .decode(&b64)
                .map_err(|_| "Invalid base64 attachment payload".to_string())?;
            if decoded.is_empty() || decoded.len() > MAX_BINARY_BYTES {
                return Err("Attachment exceeds 20 MB limit or is empty".to_string());
            }
            let keep_inline = kind == "image" && decoded.len() <= MAX_INLINE_DATA_URL_BYTES;
            let data_url_out = if keep_inline {
                let m = mime_opt
                    .clone()
                    .unwrap_or_else(|| "image/png".to_string());
                Some(format!("data:{m};base64,{b64}"))
            } else {
                None
            };
            (decoded, mime_opt.or(params.mime_type.clone()), data_url_out)
        } else if let Some(ref txt) = params.text_content {
            if txt.is_empty() || txt.len() > MAX_TEXT_BYTES * 2 {
                return Err("Text file exceeds limit or is empty".to_string());
            }
            (
                txt.as_bytes().to_vec(),
                params.mime_type.clone().or_else(|| Some("text/plain".to_string())),
                None,
            )
        } else {
            return Err("File payload missing dataUrl and textContent".to_string());
        };

    let size_bytes = bytes.len() as u64;
    let content_hash = compute_content_hash(&section, &kind, &bytes);
    let disk_path = write_shelf_disk_file(&id, &safe_name, &bytes);
    let resolved_data_url = if kind == "image" && inline_data_url.is_none() {
        disk_path
            .as_deref()
            .and_then(|p| generate_image_preview_data_url(p, 1280))
            .or_else(|| {
                if bytes.len() <= MAX_FALLBACK_INLINE_IMAGE_BYTES {
                    let m = resolved_mime
                        .as_deref()
                        .filter(|s| s.starts_with("image/"))
                        .unwrap_or("image/png");
                    let b64 = base64::engine::general_purpose::STANDARD.encode(&bytes);
                    Some(format!("data:{m};base64,{b64}"))
                } else {
                    None
                }
            })
    } else {
        inline_data_url
    };
    let preview = if kind == "image" {
        format!("Image · {}", safe_name)
    } else if let Some(ref txt) = params.text_content {
        make_text_preview(txt).1
    } else {
        resolved_mime
            .clone()
            .unwrap_or_else(|| "Binary file".to_string())
    };

    let item = ShelfItem {
        id,
        section,
        kind,
        title: safe_name,
        preview,
        text_content: params.text_content,
        mime_type: resolved_mime,
        size_bytes,
        disk_path,
        data_url: resolved_data_url,
        pinned: params.pinned,
        source: params.source,
        created_at,
        content_hash,
    };

    Ok(upsert_shelf_item(items, item))
}

pub fn add_shelf_item(params: AddShelfParams) -> Result<ShelfItem, String> {
    let mut items = load_shelf_items();
    let out = build_and_store_shelf_item(&mut items, params)?;
    save_shelf_items(&items)?;
    Ok(out)
}

pub fn set_shelf_item_pinned(id: &str, pinned: bool) -> Result<Vec<ShelfItem>, String> {
    let mut items = load_shelf_items();
    let Some(target) = items.iter_mut().find(|i| i.id == id) else {
        return Err("Shelf item not found".to_string());
    };
    target.pinned = pinned;
    sort_shelf_items(&mut items);
    save_shelf_items(&items)?;
    Ok(items)
}

pub fn delete_shelf_item(id: &str) -> Result<Vec<ShelfItem>, String> {
    let mut items = load_shelf_items();
    let mut removed_path: Option<String> = None;
    let before = items.len();
    items.retain(|it| {
        if it.id == id {
            removed_path = it.disk_path.clone();
            false
        } else {
            true
        }
    });
    if items.len() == before {
        return Err("Shelf item not found".to_string());
    }
    remove_shelf_disk_artifact(removed_path.as_deref());
    save_shelf_items(&items)?;
    Ok(items)
}

pub fn clear_unpinned_shelf_items_in(
    items: &mut Vec<ShelfItem>,
    section: Option<&str>,
    ids: Option<&[String]>,
) -> Vec<Option<String>> {
    let id_set: Option<HashSet<&str>> =
        ids.map(|list| list.iter().map(|s| s.as_str()).collect());
    let mut removed_paths: Vec<Option<String>> = Vec::new();
    items.retain(|it| {
        if it.pinned {
            return true;
        }
        let matches = match &id_set {
            Some(set) => set.contains(it.id.as_str()),
            None => section.map(|s| it.section == s).unwrap_or(true),
        };
        if matches {
            removed_paths.push(it.disk_path.clone());
            false
        } else {
            true
        }
    });
    removed_paths
}

pub fn clear_unpinned_shelf_items(
    section: Option<&str>,
    ids: Option<&[String]>,
) -> Result<Vec<ShelfItem>, String> {
    let mut items = load_shelf_items();
    let removed_paths = clear_unpinned_shelf_items_in(&mut items, section, ids);
    for path_opt in removed_paths {
        remove_shelf_disk_artifact(path_opt.as_deref());
    }
    save_shelf_items(&items)?;
    Ok(items)
}

pub fn validate_shelf_open_path(root: &Path, disk_path: &str) -> Result<PathBuf, String> {
    let trimmed = disk_path.trim();
    if trimmed.is_empty() || trimmed.chars().any(|c| c.is_control()) {
        return Err("Invalid Shelf file path".to_string());
    }
    let canon_root = root
        .canonicalize()
        .map_err(|_| "Shelf files directory not found".to_string())?;
    let canon_file = Path::new(trimmed)
        .canonicalize()
        .map_err(|_| "Shelf file does not exist on disk".to_string())?;
    if !canon_file.starts_with(&canon_root) || !canon_file.is_file() {
        return Err("Refused to open file outside Shelf directory".to_string());
    }
    Ok(canon_file)
}

pub fn open_shelf_item(id: &str) -> Result<(), String> {
    let items = load_shelf_items();
    let Some(item) = items.into_iter().find(|i| i.id == id) else {
        return Err("Shelf item not found".to_string());
    };
    let Some(disk_path) = item.disk_path else {
        return Err("Item does not have a file on disk".to_string());
    };
    let canon_file = validate_shelf_open_path(&shelf_files_dir(), &disk_path)?;
    #[cfg(windows)]
    {
        let target = canon_file.to_string_lossy().to_string();
        // Strip Win32 extended-length prefix (\\?\) before passing to explorer.exe
        let clean = target.strip_prefix(r"\\?\").unwrap_or(&target).to_string();
        crate::agents::silent_std_command("explorer.exe")
            .arg(&clean)
            .spawn()
            .map_err(|e| format!("Failed opening file: {e}"))?;
        Ok(())
    }
    #[cfg(not(windows))]
    {
        let _ = canon_file;
        Err("File launch is only implemented on Windows".to_string())
    }
}

pub fn reveal_shelf_item(id: &str) -> Result<(), String> {
    let items = load_shelf_items();
    let Some(item) = items.into_iter().find(|i| i.id == id) else {
        return Err("Shelf item not found".to_string());
    };
    let Some(disk_path) = item.disk_path else {
        return Err("Item does not have a file on disk".to_string());
    };
    open_in_explorer(&disk_path, true)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn shelf_dedupes_by_hash_keeps_pinned_and_enforces_unpinned_cap() {
        let mut items: Vec<ShelfItem> = Vec::new();
        let pinned = ShelfItem {
            id: "pin-1".to_string(),
            section: "clipboard".to_string(),
            kind: "text".to_string(),
            title: "Pinned token".to_string(),
            preview: "Pinned token".to_string(),
            text_content: Some("pinned-secret".to_string()),
            mime_type: Some("text/plain".to_string()),
            size_bytes: 13,
            disk_path: None,
            data_url: None,
            pinned: true,
            source: Some("manual".to_string()),
            created_at: "2026-01-01T00:00:00Z".to_string(),
            content_hash: compute_content_hash("clipboard", "text", b"pinned-secret"),
        };
        upsert_shelf_item(&mut items, pinned);

        for i in 0..55 {
            let txt = format!("entry-{i}");
            let it = ShelfItem {
                id: format!("id-{i}"),
                section: "clipboard".to_string(),
                kind: "text".to_string(),
                title: txt.clone(),
                preview: txt.clone(),
                text_content: Some(txt.clone()),
                mime_type: Some("text/plain".to_string()),
                size_bytes: txt.len() as u64,
                disk_path: None,
                data_url: None,
                pinned: false,
                source: Some("clipboard".to_string()),
                created_at: format!("2026-01-01T00:{:02}:00Z", i % 60),
                content_hash: compute_content_hash("clipboard", "text", txt.as_bytes()),
            };
            upsert_shelf_item(&mut items, it);
        }

        // Duplicate insert updates timestamp instead of adding another item
        let dup = ShelfItem {
            id: "dup-new".to_string(),
            section: "clipboard".to_string(),
            kind: "text".to_string(),
            title: "entry-54".to_string(),
            preview: "entry-54".to_string(),
            text_content: Some("entry-54".to_string()),
            mime_type: Some("text/plain".to_string()),
            size_bytes: 8,
            disk_path: None,
            data_url: None,
            pinned: false,
            source: Some("clipboard".to_string()),
            created_at: "2026-01-02T00:00:00Z".to_string(),
            content_hash: compute_content_hash("clipboard", "text", b"entry-54"),
        };
        upsert_shelf_item(&mut items, dup);

        assert!(items.iter().any(|i| i.id == "pin-1"));
        let unpinned_count = items.iter().filter(|i| !i.pinned).count();
        assert_eq!(unpinned_count, MAX_CLIPBOARD_UNPINNED);
        assert_eq!(items[0].id, "pin-1");
        assert_eq!(items[1].title, "entry-54");
    }

    #[test]
    fn shelf_cross_section_dedupe_and_snip_normalization() {
        let mut items: Vec<ShelfItem> = Vec::new();
        let img_data = "data:image/png;base64,iVBORw0KGgo=".to_string();

        let file_shot = ShelfItem {
            id: "file-1".to_string(),
            section: "file".to_string(),
            kind: "image".to_string(),
            title: "shot.png".to_string(),
            preview: "Image · shot.png".to_string(),
            text_content: None,
            mime_type: Some("image/png".to_string()),
            size_bytes: 12,
            disk_path: None,
            data_url: Some(img_data.clone()),
            pinned: false,
            source: Some("drop".to_string()),
            created_at: "2026-01-01T00:00:00Z".to_string(),
            content_hash: compute_content_hash("file", "image", img_data.as_bytes()),
        };
        upsert_shelf_item(&mut items, file_shot);

        // Background clipboard capture of identical image is skipped when file exists
        let clip_dup = ShelfItem {
            id: "clip-1".to_string(),
            section: "clipboard".to_string(),
            kind: "image".to_string(),
            title: "clipboard.png".to_string(),
            preview: "Image".to_string(),
            text_content: None,
            mime_type: Some("image/png".to_string()),
            size_bytes: 12,
            disk_path: None,
            data_url: Some(img_data.clone()),
            pinned: false,
            source: Some("clipboard".to_string()),
            created_at: "2026-01-01T00:01:00Z".to_string(),
            content_hash: compute_content_hash("clipboard", "image", img_data.as_bytes()),
        };
        upsert_shelf_item(&mut items, clip_dup);
        assert_eq!(items.len(), 1);
        assert_eq!(items[0].section, "file");

        // Legacy snip stored in "file" is normalized back into "clipboard", and
        // cross-section duplicates with identical text collapse keeping "file".
        let mut legacy = vec![
            ShelfItem {
                id: "legacy-snip".to_string(),
                section: "file".to_string(),
                kind: "image".to_string(),
                title: "snip.png".to_string(),
                preview: "Image".to_string(),
                text_content: None,
                mime_type: Some("image/png".to_string()),
                size_bytes: 12,
                disk_path: None,
                data_url: Some("data:image/png;base64,AAAA".to_string()),
                pinned: false,
                source: Some("snip".to_string()),
                created_at: "2026-01-01T00:02:00Z".to_string(),
                content_hash: "h1".to_string(),
            },
            ShelfItem {
                id: "clip-txt".to_string(),
                section: "clipboard".to_string(),
                kind: "text".to_string(),
                title: "hello".to_string(),
                preview: "hello".to_string(),
                text_content: Some("hello world".to_string()),
                mime_type: Some("text/plain".to_string()),
                size_bytes: 11,
                disk_path: None,
                data_url: None,
                pinned: false,
                source: Some("clipboard".to_string()),
                created_at: "2026-01-01T00:03:00Z".to_string(),
                content_hash: "h2".to_string(),
            },
            ShelfItem {
                id: "file-txt".to_string(),
                section: "file".to_string(),
                kind: "text".to_string(),
                title: "hello.txt".to_string(),
                preview: "hello world".to_string(),
                text_content: Some("hello world".to_string()),
                mime_type: Some("text/plain".to_string()),
                size_bytes: 11,
                disk_path: None,
                data_url: None,
                pinned: false,
                source: Some("drop".to_string()),
                created_at: "2026-01-01T00:01:00Z".to_string(),
                content_hash: "h3".to_string(),
            },
        ];
        normalize_and_dedupe_shelf_items(&mut legacy);
        assert_eq!(legacy.len(), 2);
        assert!(legacy.iter().any(|i| i.id == "legacy-snip" && i.section == "clipboard"));
        assert!(legacy.iter().any(|i| i.id == "file-txt" && i.section == "file"));
        assert!(!legacy.iter().any(|i| i.id == "clip-txt"));
    }

    #[test]
    fn open_shelf_item_enforces_missing_id_and_shelf_root_containment() {
        assert!(open_shelf_item("nonexistent-shelf-id-xyz").is_err());

        let base = std::env::temp_dir().join(format!("nova-shelf-open-test-{}", std::process::id()));
        let shelf_root = base.join("shelf_files");
        let inside_dir = shelf_root.join("item-1");
        let _ = fs::create_dir_all(&inside_dir);
        let inside_file = inside_dir.join("note.txt");
        let outside_file = base.join("outside.txt");
        fs::write(&inside_file, b"ok").unwrap();
        fs::write(&outside_file, b"nope").unwrap();

        assert!(validate_shelf_open_path(&shelf_root, &inside_file.to_string_lossy()).is_ok());
        assert!(validate_shelf_open_path(&shelf_root, &outside_file.to_string_lossy()).is_err());
        assert!(validate_shelf_open_path(&shelf_root, &inside_dir.to_string_lossy()).is_err());

        let _ = fs::remove_dir_all(&base);
    }

    #[test]
    fn attached_text_file_persists_disk_path_and_preserves_pinned_dedupe() {
        let mut items: Vec<ShelfItem> = Vec::new();
        let body = "const nova = 'unified shelf';".to_string();

        // Pinned clipboard snippet with identical content arrives first
        let clip = build_and_store_shelf_item(
            &mut items,
            AddShelfParams {
                section: "clipboard".to_string(),
                kind: "text".to_string(),
                title: None,
                text_content: Some(body.clone()),
                mime_type: Some("text/plain".to_string()),
                data_url: None,
                source: Some("clipboard".to_string()),
                pinned: true,
            },
        )
        .unwrap();
        assert!(clip.pinned);
        assert!(clip.disk_path.is_none());

        // Attached file with identical content supersedes it while preserving pinned=true and writing disk_path
        let file = build_and_store_shelf_item(
            &mut items,
            AddShelfParams {
                section: "file".to_string(),
                kind: "text".to_string(),
                title: Some("snippet.ts".to_string()),
                text_content: Some(body),
                mime_type: Some("text/typescript".to_string()),
                data_url: None,
                source: Some("drop".to_string()),
                pinned: false,
            },
        )
        .unwrap();

        assert_eq!(items.len(), 1);
        assert_eq!(items[0].section, "file");
        assert!(items[0].pinned);
        let saved_path = items[0]
            .disk_path
            .as_ref()
            .expect("attached text file must write disk_path")
            .clone();
        assert!(Path::new(&saved_path).is_file());

        remove_shelf_disk_artifact(Some(&saved_path));
        remove_shelf_disk_artifact(file.disk_path.as_deref());
    }

    #[test]
    fn clear_unpinned_scoped_by_ids_keeps_pinned_and_other_items() {
        let mut items = vec![
            ShelfItem {
                id: "img-unpinned".to_string(),
                section: "file".to_string(),
                kind: "image".to_string(),
                title: "shot.png".to_string(),
                preview: "Image".to_string(),
                text_content: None,
                mime_type: Some("image/png".to_string()),
                size_bytes: 100,
                disk_path: None,
                data_url: None,
                pinned: false,
                source: Some("drop".to_string()),
                created_at: "2026-01-01T00:00:00Z".to_string(),
                content_hash: "h1".to_string(),
            },
            ShelfItem {
                id: "img-pinned".to_string(),
                section: "clipboard".to_string(),
                kind: "image".to_string(),
                title: "keep.png".to_string(),
                preview: "Image".to_string(),
                text_content: None,
                mime_type: Some("image/png".to_string()),
                size_bytes: 100,
                disk_path: None,
                data_url: None,
                pinned: true,
                source: Some("clipboard".to_string()),
                created_at: "2026-01-01T00:01:00Z".to_string(),
                content_hash: "h2".to_string(),
            },
            ShelfItem {
                id: "doc-unpinned".to_string(),
                section: "file".to_string(),
                kind: "file".to_string(),
                title: "spec.pdf".to_string(),
                preview: "application/pdf".to_string(),
                text_content: None,
                mime_type: Some("application/pdf".to_string()),
                size_bytes: 200,
                disk_path: None,
                data_url: None,
                pinned: false,
                source: Some("drop".to_string()),
                created_at: "2026-01-01T00:02:00Z".to_string(),
                content_hash: "h3".to_string(),
            },
        ];
        let ids = vec!["img-unpinned".to_string(), "img-pinned".to_string()];
        let _ = clear_unpinned_shelf_items_in(&mut items, None, Some(&ids));
        assert_eq!(items.len(), 2);
        assert!(items.iter().any(|i| i.id == "img-pinned"));
        assert!(items.iter().any(|i| i.id == "doc-unpinned"));
    }

    #[cfg(windows)]
    #[test]
    fn generates_jpeg_preview_thumbnail_from_png_on_disk() {
        // Minimal 1x1 PNG bytes
        let png_b64 = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+X2Z0AAAAASUVORK5CYII=";
        let bytes = base64::engine::general_purpose::STANDARD
            .decode(png_b64)
            .unwrap();
        let tmp_dir =
            std::env::temp_dir().join(format!("nova-thumb-test-{}", std::process::id()));
        let _ = fs::create_dir_all(&tmp_dir);
        let png_path = tmp_dir.join("sample.png");
        fs::write(&png_path, &bytes).unwrap();

        let data_url =
            generate_image_preview_data_url(&png_path.to_string_lossy(), 1280)
                .expect("should encode JPEG preview data URL from PNG");
        assert!(data_url.starts_with("data:image/jpeg;base64,"));

        let _ = fs::remove_dir_all(&tmp_dir);
    }

    #[test]
    fn resolve_shelf_drag_payload_validates_files_containment_and_text_fallback() {
        let tmp_root =
            std::env::temp_dir().join(format!("nova-shelf-drag-test-{}", std::process::id()));
        let _ = fs::remove_dir_all(&tmp_root);
        fs::create_dir_all(&tmp_root).unwrap();
        let inside_a = tmp_root.join("a.png");
        let inside_b = tmp_root.join("b.txt");
        let outside = std::env::temp_dir().join(format!("nova-outside-{}.txt", std::process::id()));
        fs::write(&inside_a, b"png").unwrap();
        fs::write(&inside_b, b"txt").unwrap();
        fs::write(&outside, b"bad").unwrap();

        let mk_item = |id: &str, kind: &str, disk: Option<&Path>, text: Option<&str>| ShelfItem {
            id: id.to_string(),
            section: "file".to_string(),
            kind: kind.to_string(),
            title: id.to_string(),
            preview: text.unwrap_or("preview").to_string(),
            text_content: text.map(str::to_string),
            mime_type: None,
            size_bytes: 3,
            disk_path: disk.map(|p| p.to_string_lossy().to_string()),
            data_url: None,
            pinned: false,
            source: Some("drop".to_string()),
            created_at: "2026-01-01T00:00:00Z".to_string(),
            content_hash: id.to_string(),
        };

        let items = vec![
            mk_item("f1", "image", Some(&inside_a), None),
            mk_item("f2", "file", Some(&inside_b), Some("hello")),
            mk_item("escape", "file", Some(&outside), None),
            mk_item("t1", "text", None, Some("first line")),
            mk_item("t2", "text", None, Some("https://example.com")),
        ];

        let res_files = resolve_shelf_drag_payload_from(
            &items,
            &tmp_root,
            &["f2".to_string(), "f1".to_string()],
        )
        .unwrap();
        match res_files {
            ShelfDragPayload::Files(paths) => {
                assert_eq!(paths.len(), 2);
                assert_eq!(paths[0].file_name().unwrap(), "b.txt");
                assert_eq!(paths[1].file_name().unwrap(), "a.png");
            }
            other => panic!("expected Files payload, got {other:?}"),
        }

        let res_err = resolve_shelf_drag_payload_from(&items, &tmp_root, &["escape".to_string()]);
        assert!(res_err.is_err());

        let res_text = resolve_shelf_drag_payload_from(
            &items,
            &tmp_root,
            &["t1".to_string(), "t2".to_string()],
        )
        .unwrap();
        assert_eq!(
            res_text,
            ShelfDragPayload::Text("first line\n\nhttps://example.com".to_string())
        );

        let _ = fs::remove_dir_all(&tmp_root);
        let _ = fs::remove_file(&outside);
    }
}
