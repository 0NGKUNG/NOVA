use super::*;

pub(super) fn detect_image_extension(mime_header: Option<&str>, bytes: &[u8]) -> &'static str {
    if bytes.starts_with(&[0x89, b'P', b'N', b'G', 0x0D, 0x0A, 0x1A, 0x0A]) {
        return "png";
    }
    if bytes.starts_with(&[0xFF, 0xD8, 0xFF]) {
        return "jpg";
    }
    if bytes.len() >= 12 && &bytes[0..4] == b"RIFF" && &bytes[8..12] == b"WEBP" {
        return "webp";
    }
    if bytes.starts_with(b"GIF87a") || bytes.starts_with(b"GIF89a") {
        return "gif";
    }
    if bytes.starts_with(b"BM") {
        return "bmp";
    }
    if let Some(hdr) = mime_header {
        let lower = hdr.to_ascii_lowercase();
        if lower.contains("image/jpeg") || lower.contains("image/jpg") {
            return "jpg";
        }
        if lower.contains("image/webp") {
            return "webp";
        }
        if lower.contains("image/gif") {
            return "gif";
        }
        if lower.contains("image/bmp") {
            return "bmp";
        }
    }
    "png"
}

pub(super) fn sanitize_image_stem(name_hint: Option<&str>) -> String {
    let Some(raw) = name_hint.map(str::trim).filter(|s| !s.is_empty()) else {
        return "snip".to_string();
    };
    let stem = Path::new(raw)
        .file_stem()
        .and_then(|s| s.to_str())
        .unwrap_or(raw);
    let cleaned: String = stem
        .chars()
        .map(|c| {
            if c.is_ascii_alphanumeric() || c == '-' || c == '_' {
                c
            } else {
                '-'
            }
        })
        .collect::<String>()
        .trim_matches('-')
        .chars()
        .take(28)
        .collect();
    if cleaned.is_empty() {
        "img".to_string()
    } else {
        cleaned
    }
}

/// Saves a base64 image data URL (`png`, `jpg`, `webp`, `gif`, `bmp`) to `%LOCALAPPDATA%\NOVA\snips\`
/// so both Antigravity IDE hooks and `agy.exe` can inspect attached images directly via `read_file`.
pub fn save_image_data_url_to_disk(data_url: &str, name_hint: Option<&str>) -> Option<PathBuf> {
    let trimmed = data_url.trim();
    let (mime_hdr, b64_part) = match trimmed.split_once(";base64,") {
        Some((h, b)) => (Some(h), b.trim()),
        None => (None, trimmed),
    };
    let bytes = base64::engine::general_purpose::STANDARD
        .decode(b64_part)
        .ok()?;
    if bytes.is_empty() || bytes.len() > 20 * 1024 * 1024 {
        return None;
    }

    let ext = detect_image_extension(mime_hdr, &bytes);
    let stem = sanitize_image_stem(name_hint);

    let snips_dir = nova_data_dir().join("snips");
    let _ = std::fs::create_dir_all(&snips_dir);

    // Prune older snips beyond 40 files to keep disk clean
    if let Ok(entries) = std::fs::read_dir(&snips_dir) {
        let mut files: Vec<PathBuf> = entries
            .flatten()
            .map(|e| e.path())
            .filter(|p| p.is_file())
            .collect();
        if files.len() > 40 {
            files.sort();
            for old in files.iter().take(files.len().saturating_sub(40)) {
                let _ = std::fs::remove_file(old);
            }
        }
    }

    let stamp = chrono::Local::now().format("%Y%m%d-%H%M%S");
    let short_id = &uuid::Uuid::new_v4().simple().to_string()[..6];
    let out_path = snips_dir.join(format!("{stem}-{stamp}-{short_id}.{ext}"));
    std::fs::write(&out_path, bytes).ok()?;
    Some(out_path)
}

/// Extracts `(mime_type, raw_base64)` from a `data:<mime>;base64,<payload>` URI.
pub fn parse_data_url_with_mime(data_url: &str) -> Option<(String, String)> {
    let trimmed = data_url.trim();
    let (header, b64) = trimmed.split_once(";base64,")?;
    let mime = header.strip_prefix("data:")?.trim();
    let b64_clean = b64.trim();
    if mime.is_empty() || b64_clean.is_empty() {
        return None;
    }
    Some((mime.to_ascii_lowercase(), b64_clean.to_string()))
}

pub fn sanitize_attachment_filename(name: &str) -> String {
    let raw = name.trim();
    // Split on both Windows and POSIX separators to discard any directory traversal segments
    let leaf = raw
        .rsplit(['/', '\\'])
        .find(|seg| !seg.trim().is_empty())
        .unwrap_or("");
    let cleaned: String = leaf
        .chars()
        .map(|c| {
            if c.is_control() || matches!(c, '<' | '>' | ':' | '"' | '/' | '\\' | '|' | '?' | '*') {
                '_'
            } else {
                c
            }
        })
        .collect::<String>()
        .trim_matches([' ', '.'])
        .chars()
        .take(96)
        .collect();
    if cleaned.is_empty() || cleaned == "." || cleaned == ".." {
        "attachment.bin".to_string()
    } else {
        cleaned
    }
}

pub fn save_file_attachment_to_dir(
    base_dir: &Path,
    name: &str,
    text_content: Option<&str>,
    data_url: Option<&str>,
) -> Option<PathBuf> {
    const MAX_BINARY_BYTES: usize = 20 * 1024 * 1024;
    const MAX_TEXT_BYTES: usize = 2 * 1024 * 1024;

    let bytes: Vec<u8> = if let Some(raw_data) = data_url.map(str::trim).filter(|s| !s.is_empty()) {
        let b64_part = match parse_data_url_with_mime(raw_data) {
            Some((_, b64)) => b64,
            None => raw_data.to_string(),
        };
        let decoded = base64::engine::general_purpose::STANDARD
            .decode(b64_part)
            .ok()?;
        if decoded.is_empty() || decoded.len() > MAX_BINARY_BYTES {
            return None;
        }
        decoded
    } else {
        let text = text_content?;
        if text.is_empty() || text.len() > MAX_TEXT_BYTES {
            return None;
        }
        text.as_bytes().to_vec()
    };

    let _ = std::fs::create_dir_all(base_dir);
    // Prune older attachment directories beyond 40 so disk stays clean
    if let Ok(entries) = std::fs::read_dir(base_dir) {
        let mut dirs: Vec<PathBuf> = entries
            .flatten()
            .map(|e| e.path())
            .filter(|p| p.is_dir())
            .collect();
        if dirs.len() > 40 {
            dirs.sort();
            for old in dirs.iter().take(dirs.len().saturating_sub(40)) {
                let _ = std::fs::remove_dir_all(old);
            }
        }
    }

    let safe_name = sanitize_attachment_filename(name);
    let stamp = chrono::Local::now().format("%Y%m%d-%H%M%S");
    let short_id = &uuid::Uuid::new_v4().simple().to_string()[..6];
    let folder = base_dir.join(format!("{stamp}-{short_id}"));
    std::fs::create_dir_all(&folder).ok()?;
    let out_path = folder.join(safe_name);
    std::fs::write(&out_path, bytes).ok()?;
    Some(out_path)
}

/// Saves a dropped/picked file attachment (text or base64 binary/PDF) to
/// `%LOCALAPPDATA%\NOVA\attachments\<stamp>-<id>\<filename>` for CLI/ACP `read_file` access.
pub fn save_file_attachment_to_disk(
    name: &str,
    text_content: Option<&str>,
    data_url: Option<&str>,
) -> Option<PathBuf> {
    let base_dir = nova_data_dir().join("attachments");
    save_file_attachment_to_dir(&base_dir, name, text_content, data_url)
}
