use crate::agy_hooks::nova_data_dir;
use crate::models::ShelfItem;
use crate::system_tools::{
    open_in_explorer, parse_data_url_with_mime, sanitize_attachment_filename, write_clipboard_text,
};
use base64::Engine;
use std::collections::hash_map::DefaultHasher;
use std::fs;
use std::hash::{Hash, Hasher};
use std::path::{Path, PathBuf};

const MAX_CLIPBOARD_UNPINNED: usize = 50;
const MAX_FILE_UNPINNED: usize = 30;
const MAX_INLINE_DATA_URL_BYTES: usize = 2 * 1024 * 1024;
const MAX_BINARY_BYTES: usize = 20 * 1024 * 1024;
const MAX_TEXT_BYTES: usize = 512 * 1024;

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

pub fn load_shelf_items_from(path: &Path) -> Vec<ShelfItem> {
    fs::read_to_string(path)
        .ok()
        .and_then(|raw| serde_json::from_str::<Vec<ShelfItem>>(&raw).ok())
        .unwrap_or_default()
}

pub fn load_shelf_items() -> Vec<ShelfItem> {
    load_shelf_items_from(&shelf_store_path())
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
            disk_path: None,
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
        data_url: inline_data_url,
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

pub fn clear_unpinned_shelf_items(section: Option<&str>) -> Result<Vec<ShelfItem>, String> {
    let mut items = load_shelf_items();
    let mut removed_paths: Vec<Option<String>> = Vec::new();
    items.retain(|it| {
        let matches_section = section.map(|s| it.section == s).unwrap_or(true);
        if matches_section && !it.pinned {
            removed_paths.push(it.disk_path.clone());
            false
        } else {
            true
        }
    });
    for path_opt in removed_paths {
        remove_shelf_disk_artifact(path_opt.as_deref());
    }
    save_shelf_items(&items)?;
    Ok(items)
}

pub fn copy_shelf_item_to_clipboard(id: &str) -> Result<(), String> {
    let items = load_shelf_items();
    let Some(item) = items.into_iter().find(|i| i.id == id) else {
        return Err("Shelf item not found".to_string());
    };

    if item.kind == "text" {
        let text = item.text_content.unwrap_or(item.preview);
        return write_clipboard_text(&text);
    }

    #[cfg(windows)]
    {
        if item.kind == "image" {
            if let Some(ref disk_path) = item.disk_path {
                if Path::new(disk_path).is_file() {
                    let escaped = disk_path.replace('\'', "''");
                    let ps = format!(
                        "Add-Type -AssemblyName System.Windows.Forms,System.Drawing; \
                         $img = [System.Drawing.Image]::FromFile('{escaped}'); \
                         [System.Windows.Forms.Clipboard]::SetImage($img); \
                         $img.Dispose();"
                    );
                    let out = crate::agents::silent_std_command("powershell")
                        .args(["-NoProfile", "-Sta", "-Command", &ps])
                        .output()
                        .map_err(|e| format!("Failed copying image: {e}"))?;
                    if out.status.success() {
                        return Ok(());
                    }
                }
            }
        }

        if let Some(ref disk_path) = item.disk_path {
            if Path::new(disk_path).is_file() {
                let escaped = disk_path.replace('\'', "''");
                let ps = format!(
                    "Add-Type -AssemblyName System.Windows.Forms; \
                     $col = New-Object System.Collections.Specialized.StringCollection; \
                     [void]$col.Add('{escaped}'); \
                     [System.Windows.Forms.Clipboard]::SetFileDropList($col);"
                );
                let out = crate::agents::silent_std_command("powershell")
                    .args(["-NoProfile", "-Sta", "-Command", &ps])
                    .output()
                    .map_err(|e| format!("Failed copying file: {e}"))?;
                if out.status.success() {
                    return Ok(());
                }
            }
        }
    }

    if let Some(ref text) = item.text_content {
        return write_clipboard_text(text);
    }
    if let Some(ref disk_path) = item.disk_path {
        return write_clipboard_text(disk_path);
    }

    Err("Item has no copyable content".to_string())
}

pub fn copy_many_shelf_items_to_clipboard(ids: &[String]) -> Result<usize, String> {
    if ids.is_empty() {
        return Err("No Shelf items selected".to_string());
    }
    let id_set: std::collections::HashSet<&str> = ids.iter().map(|s| s.as_str()).collect();
    let items: Vec<ShelfItem> = load_shelf_items()
        .into_iter()
        .filter(|it| id_set.contains(it.id.as_str()))
        .collect();
    if items.is_empty() {
        return Err("Selected Shelf items not found".to_string());
    }

    let file_paths: Vec<String> = items
        .iter()
        .filter_map(|it| it.disk_path.as_ref())
        .filter(|p| Path::new(p).is_file())
        .cloned()
        .collect();

    if !file_paths.is_empty() {
        #[cfg(windows)]
        {
            let mut lines = String::from(
                "Add-Type -AssemblyName System.Windows.Forms; \
                 $col = New-Object System.Collections.Specialized.StringCollection; ",
            );
            for p in &file_paths {
                let escaped = p.replace('\'', "''");
                lines.push_str(&format!("[void]$col.Add('{escaped}'); "));
            }
            lines.push_str("[System.Windows.Forms.Clipboard]::SetFileDropList($col);");
            let out = crate::agents::silent_std_command("powershell")
                .args(["-NoProfile", "-Sta", "-Command", &lines])
                .output()
                .map_err(|e| format!("Failed copying files: {e}"))?;
            if out.status.success() {
                return Ok(file_paths.len());
            }
            return Err("Failed writing file drop list to clipboard".to_string());
        }
        #[cfg(not(windows))]
        {
            let joined = file_paths.join("\n");
            write_clipboard_text(&joined)?;
            return Ok(file_paths.len());
        }
    }

    let texts: Vec<String> = items
        .iter()
        .filter_map(|it| it.text_content.clone().or_else(|| Some(it.preview.clone())))
        .filter(|t| !t.trim().is_empty())
        .collect();
    if texts.is_empty() {
        return Err("Selected items have no copyable content".to_string());
    }
    write_clipboard_text(&texts.join("\n\n"))?;
    Ok(texts.len())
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
}
