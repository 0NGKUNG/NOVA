use super::schema::{LiveFunctionCall, LiveToolOutcome};
use crate::chat::voice::audio_io::notes_dir;
use chrono::{DateTime, Local};
use serde_json::{json, Value};
use std::fs;
use std::io::Read;
use std::path::{Component, Path, PathBuf};
use std::process::{Command, Stdio};

const MAX_TEXT_READ_BYTES: u64 = 512 * 1024;
const MAX_FIND_RESULTS: usize = 25;
const MAX_GREP_LINES: usize = 25;
const MAX_GREP_LINE_CHARS: usize = 160;

const SENSITIVE_COMPONENTS: &[&str] = &[
    ".ssh",
    ".gnupg",
    ".aws",
    ".kube",
    ".password-store",
    ".git",
    "ipc.token",
    "secrets.json",
    "auth.token",
    ".netrc",
    ".npmrc",
    "id_rsa",
    "id_ed25519",
    "cookies.sqlite",
    "logins.json",
    "key4.db",
    "cert9.db",
];

fn ok_outcome(response: Value, summary: String) -> LiveToolOutcome {
    LiveToolOutcome {
        response,
        post_action: None,
        summary,
        inline_image: None,
    }
}

fn err_outcome(error: String, summary: String) -> LiveToolOutcome {
    LiveToolOutcome {
        response: json!({ "ok": false, "error": error }),
        post_action: None,
        summary,
        inline_image: None,
    }
}

pub(super) fn home_dir() -> Result<PathBuf, String> {
    std::env::var_os("HOME")
        .filter(|h| !h.is_empty())
        .map(PathBuf::from)
        .ok_or_else(|| "HOME environment variable is not set.".to_string())
}

pub fn to_portable_path(path: &Path) -> String {
    if let Ok(home) = home_dir() {
        if let Ok(rel) = path.strip_prefix(&home) {
            let s = rel.to_string_lossy();
            return if s.is_empty() {
                "~".to_string()
            } else {
                format!("~/{s}")
            };
        }
    }
    path.to_string_lossy().to_string()
}

pub fn is_sensitive_path(path: &Path) -> bool {
    for comp in path.components() {
        if let Component::Normal(os) = comp {
            let name = os.to_string_lossy().to_ascii_lowercase();
            if SENSITIVE_COMPONENTS.contains(&name.as_str()) {
                return true;
            }
            if name == ".env" || name.starts_with(".env.") {
                return true;
            }
        }
    }
    false
}

pub fn is_safe_note_filename(name: &str) -> bool {
    let trimmed = name.trim();
    if trimmed.is_empty() || trimmed.len() > 128 || !trimmed.ends_with(".md") {
        return false;
    }
    !trimmed.contains('/')
        && !trimmed.contains('\\')
        && !trimmed.contains("..")
        && !trimmed.chars().any(char::is_control)
}

pub(super) fn resolve_safe_user_path(raw: &str, must_exist: bool) -> Result<PathBuf, String> {
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return Err("Path cannot be empty.".to_string());
    }
    if trimmed.chars().any(char::is_control) {
        return Err("Path contains invalid control characters.".to_string());
    }
    let home = home_dir()?;
    let home_canon = fs::canonicalize(&home).unwrap_or_else(|_| home.clone());

    let expanded = if trimmed == "~" {
        home.clone()
    } else if let Some(rest) = trimmed.strip_prefix("~/") {
        home.join(rest)
    } else {
        let p = PathBuf::from(trimmed);
        if p.is_absolute() {
            p
        } else {
            home.join(p)
        }
    };

    if is_sensitive_path(&expanded) {
        return Err("Access to sensitive credential/token paths is blocked.".to_string());
    }

    let resolved = if must_exist {
        if !expanded.exists() {
            return Err(format!(
                "Path does not exist: {}",
                to_portable_path(&expanded)
            ));
        }
        fs::canonicalize(&expanded).map_err(|e| format!("Failed resolving path: {e}"))?
    } else {
        let parent = expanded
            .parent()
            .ok_or_else(|| "Invalid destination path.".to_string())?;
        let file_name = expanded
            .file_name()
            .ok_or_else(|| "Invalid destination filename.".to_string())?;
        let parent_canon = fs::canonicalize(parent)
            .map_err(|e| format!("Destination folder does not exist: {e}"))?;
        parent_canon.join(file_name)
    };

    if !resolved.starts_with(&home_canon) {
        return Err("Path must stay inside the user's home directory.".to_string());
    }
    if is_sensitive_path(&resolved) {
        return Err("Access to sensitive credential/token paths is blocked.".to_string());
    }
    Ok(resolved)
}

fn resolve_search_roots(scope: Option<&str>) -> Result<Vec<PathBuf>, String> {
    let home = home_dir()?;
    let cleaned = scope.unwrap_or("").trim().to_ascii_lowercase();
    if cleaned.is_empty() || cleaned == "all" {
        let defaults = ["Documents", "Downloads", "Projects", "Desktop"];
        let roots: Vec<PathBuf> = defaults
            .iter()
            .map(|d| home.join(d))
            .filter(|p| p.is_dir())
            .collect();
        if roots.is_empty() {
            return Ok(vec![home]);
        }
        return Ok(roots);
    }

    let named = match cleaned.as_str() {
        "documents" | "docs" => Some(home.join("Documents")),
        "downloads" => Some(home.join("Downloads")),
        "projects" | "code" => Some(home.join("Projects")),
        "desktop" => Some(home.join("Desktop")),
        "notes" | "voice_notes" => Some(notes_dir()),
        _ => None,
    };
    if let Some(dir) = named {
        if dir.is_dir() {
            return Ok(vec![dir]);
        }
        return Err(format!("Folder does not exist: {}", to_portable_path(&dir)));
    }

    let raw_scope = scope.unwrap_or("").trim();
    let custom = resolve_safe_user_path(raw_scope, true)?;
    if !custom.is_dir() {
        return Err("Search scope must be a directory.".to_string());
    }
    Ok(vec![custom])
}

fn is_safe_extension(ext: &str) -> bool {
    !ext.is_empty() && ext.len() <= 12 && ext.chars().all(|c| c.is_ascii_alphanumeric())
}

fn is_safe_timespan(span: &str) -> bool {
    if span.len() < 2 || span.len() > 10 {
        return false;
    }
    let (num, unit) = span.split_at(span.len() - 1);
    !num.is_empty()
        && num.chars().all(|c| c.is_ascii_digit())
        && matches!(unit, "s" | "m" | "h" | "d" | "w")
}

fn truncate_chars(s: &str, max_chars: usize) -> (String, bool) {
    let mut out = String::new();
    let mut iter = s.chars();
    for _ in 0..max_chars {
        match iter.next() {
            Some(c) => out.push(c),
            None => return (out, false),
        }
    }
    if iter.next().is_some() {
        (out, true)
    } else {
        (out, false)
    }
}

fn parse_timespan_duration(span: &str) -> Option<std::time::Duration> {
    if !is_safe_timespan(span) {
        return None;
    }
    let (num, unit) = span.split_at(span.len() - 1);
    let n: u64 = num.parse().ok()?;
    let secs = match unit {
        "s" => n,
        "m" => n.saturating_mul(60),
        "h" => n.saturating_mul(3600),
        "d" => n.saturating_mul(86_400),
        "w" => n.saturating_mul(7 * 86_400),
        _ => return None,
    };
    Some(std::time::Duration::from_secs(secs))
}

fn should_skip_walk_entry(path: &Path) -> bool {
    if is_sensitive_path(path) {
        return true;
    }
    if let Some(name) = path.file_name().and_then(|n| n.to_str()) {
        let low = name.to_ascii_lowercase();
        if matches!(
            low.as_str(),
            ".git" | "target" | "node_modules" | "secrets.json"
        ) || low.starts_with(".env")
            || low.ends_with(".token")
        {
            return true;
        }
    }
    false
}

fn find_files_native(
    roots: &[PathBuf],
    query: &str,
    ext: Option<&str>,
    changed_within: Option<std::time::Duration>,
    max_results: usize,
) -> Vec<Value> {
    let re = if query.is_empty() || query == "." {
        None
    } else {
        regex::RegexBuilder::new(query)
            .case_insensitive(true)
            .build()
            .ok()
            .or_else(|| {
                regex::RegexBuilder::new(&regex::escape(query))
                    .case_insensitive(true)
                    .build()
                    .ok()
            })
    };
    let cutoff = changed_within.and_then(|d| std::time::SystemTime::now().checked_sub(d));
    let mut files = Vec::new();
    for root in roots {
        if files.len() >= max_results {
            break;
        }
        let walker = ignore::WalkBuilder::new(root)
            .hidden(true)
            .filter_entry(|e| !should_skip_walk_entry(e.path()))
            .build();
        for entry in walker.flatten() {
            if files.len() >= max_results {
                break;
            }
            if entry.depth() == 0 {
                continue;
            }
            let p = entry.path();
            if is_sensitive_path(p) {
                continue;
            }
            let ext_out = p
                .extension()
                .and_then(|e| e.to_str())
                .unwrap_or("")
                .to_ascii_lowercase();
            if let Some(want_ext) = ext {
                if !p.is_file() || ext_out != want_ext {
                    continue;
                }
            }
            if let Some(min_time) = cutoff {
                let mtime = entry.metadata().ok().and_then(|m| m.modified().ok());
                if mtime.is_none_or(|t| t < min_time) {
                    continue;
                }
            }
            let name = p
                .file_name()
                .and_then(|n| n.to_str())
                .unwrap_or("")
                .to_string();
            if let Some(ref pat) = re {
                let hay = p.to_string_lossy();
                if !pat.is_match(&name) && !pat.is_match(&hay) {
                    continue;
                }
            }
            files.push(json!({
                "path": to_portable_path(p),
                "name": name,
                "ext": ext_out,
                "isDir": p.is_dir(),
            }));
        }
    }
    files
}

fn grep_files_native(roots: &[PathBuf], query: &str, max_lines: usize) -> Vec<Value> {
    const MAX_GREP_FILE_BYTES: u64 = 2 * 1024 * 1024;
    const MAX_PER_FILE: usize = 3;
    let needle = query.to_ascii_lowercase();
    let mut matches = Vec::new();
    for root in roots {
        if matches.len() >= max_lines {
            break;
        }
        let walker = ignore::WalkBuilder::new(root)
            .hidden(true)
            .filter_entry(|e| !should_skip_walk_entry(e.path()))
            .build();
        for entry in walker.flatten() {
            if matches.len() >= max_lines {
                break;
            }
            let p = entry.path();
            if !p.is_file() || is_sensitive_path(p) {
                continue;
            }
            let Ok(meta) = entry.metadata() else {
                continue;
            };
            if meta.len() > MAX_GREP_FILE_BYTES {
                continue;
            }
            let Ok(bytes) = fs::read(p) else {
                continue;
            };
            if bytes.contains(&0) {
                continue;
            }
            let text = String::from_utf8_lossy(&bytes);
            let mut file_hits = 0usize;
            for (idx, line) in text.lines().enumerate() {
                if line.to_ascii_lowercase().contains(&needle) {
                    let (snippet, _) = truncate_chars(line.trim(), MAX_GREP_LINE_CHARS);
                    matches.push(json!({
                        "path": to_portable_path(p),
                        "line": idx + 1,
                        "snippet": snippet,
                    }));
                    file_hits += 1;
                    if file_hits >= MAX_PER_FILE || matches.len() >= max_lines {
                        break;
                    }
                }
            }
        }
    }
    matches
}

fn extract_pdf_text_native(
    path: &Path,
    page_start: Option<i64>,
    page_end: Option<i64>,
) -> Result<String, String> {
    let owned = path.to_path_buf();
    let pages_res = std::panic::catch_unwind(move || pdf_extract::extract_text_by_pages(&owned))
        .map_err(|_| "PDF parser panicked on malformed document.".to_string())?;
    let pages = pages_res.map_err(|e| format!("PDF extraction failed: {e}"))?;
    if pages.is_empty() {
        return Ok(String::new());
    }
    let start_idx = page_start
        .filter(|&p| p >= 1)
        .map(|p| (p as usize).saturating_sub(1))
        .unwrap_or(0)
        .min(pages.len());
    let end_idx = page_end
        .filter(|&p| p >= 1)
        .map(|p| (p as usize).min(pages.len()))
        .unwrap_or(pages.len())
        .max(start_idx);
    Ok(pages[start_idx..end_idx].join("\n\n"))
}

fn exec_desktop_files(args: &Value) -> LiveToolOutcome {
    let action = args
        .get("action")
        .and_then(Value::as_str)
        .unwrap_or("")
        .trim()
        .to_ascii_lowercase();

    match action.as_str() {
        "find" => {
            let roots = match resolve_search_roots(args.get("scope").and_then(Value::as_str)) {
                Ok(r) => r,
                Err(e) => return err_outcome(e.clone(), e),
            };
            let query = args
                .get("query")
                .and_then(Value::as_str)
                .map(str::trim)
                .unwrap_or("");
            let ext = args
                .get("extension")
                .and_then(Value::as_str)
                .map(|s| s.trim().trim_start_matches('.').to_ascii_lowercase())
                .filter(|s| !s.is_empty());
            if let Some(ref e) = ext {
                if !is_safe_extension(e) {
                    let msg = format!("Invalid file extension '{e}'.");
                    return err_outcome(msg.clone(), msg);
                }
            }
            let within = args
                .get("changed_within")
                .and_then(Value::as_str)
                .map(str::trim)
                .filter(|s| !s.is_empty());
            if let Some(w) = within {
                if !is_safe_timespan(w) {
                    let msg =
                        "Invalid changed_within value (use e.g. '24h', '7d', '2w').".to_string();
                    return err_outcome(msg.clone(), msg);
                }
            }

            let within_dur = match within {
                Some(w) => match parse_timespan_duration(w) {
                    Some(d) => Some(d),
                    None => {
                        let msg = "Invalid changed_within value (use e.g. '24h', '7d', '2w')."
                            .to_string();
                        return err_outcome(msg.clone(), msg);
                    }
                },
                None => None,
            };
            let files =
                find_files_native(&roots, query, ext.as_deref(), within_dur, MAX_FIND_RESULTS);
            let count = files.len();
            ok_outcome(
                json!({ "ok": true, "count": count, "files": files }),
                format!("Found {count} file(s)"),
            )
        }
        "grep" => {
            let query = args
                .get("query")
                .and_then(Value::as_str)
                .map(str::trim)
                .unwrap_or("");
            if query.is_empty() {
                let msg = "Provide query text to search inside files.".to_string();
                return err_outcome(msg.clone(), msg);
            }
            let roots = match resolve_search_roots(args.get("scope").and_then(Value::as_str)) {
                Ok(r) => r,
                Err(e) => return err_outcome(e.clone(), e),
            };
            let matches = grep_files_native(&roots, query, MAX_GREP_LINES);
            let count = matches.len();
            ok_outcome(
                json!({ "ok": true, "query": query, "count": count, "matches": matches }),
                format!("Found {count} text match(es)"),
            )
        }
        "read_text" => {
            let raw_path = args.get("path").and_then(Value::as_str).unwrap_or("");
            let path = match resolve_safe_user_path(raw_path, true) {
                Ok(p) => p,
                Err(e) => return err_outcome(e.clone(), e),
            };
            if !path.is_file() {
                let msg = "Target path is not a regular file.".to_string();
                return err_outcome(msg.clone(), msg);
            }
            let max_chars = args
                .get("max_chars")
                .and_then(Value::as_u64)
                .unwrap_or(4000)
                .clamp(200, 10_000) as usize;
            let ext = path
                .extension()
                .and_then(|e| e.to_str())
                .unwrap_or("")
                .to_ascii_lowercase();

            let (raw_text, source_kind) = if ext == "pdf" {
                let p1 = args.get("page_start").and_then(Value::as_i64);
                let p2 = args.get("page_end").and_then(Value::as_i64);
                match extract_pdf_text_native(&path, p1, p2) {
                    Ok(txt) => (txt, "pdf"),
                    Err(err) => return err_outcome(err, "PDF extraction failed".to_string()),
                }
            } else {
                let file = match fs::File::open(&path) {
                    Ok(f) => f,
                    Err(e) => {
                        return err_outcome(
                            format!("Failed opening file: {e}"),
                            "Read failed".to_string(),
                        )
                    }
                };
                let mut buf = Vec::new();
                if let Err(e) = file.take(MAX_TEXT_READ_BYTES).read_to_end(&mut buf) {
                    return err_outcome(
                        format!("Failed reading file: {e}"),
                        "Read failed".to_string(),
                    );
                }
                match String::from_utf8(buf) {
                    Ok(s) => (s, "text"),
                    Err(_) => {
                        let msg = "File appears to be binary or non-UTF-8.".to_string();
                        return err_outcome(msg.clone(), msg);
                    }
                }
            };

            let (content, truncated) = truncate_chars(&raw_text, max_chars);
            let portable = to_portable_path(&path);
            let fname = path
                .file_name()
                .and_then(|n| n.to_str())
                .unwrap_or("file")
                .to_string();
            ok_outcome(
                json!({
                    "ok": true,
                    "path": portable,
                    "kind": source_kind,
                    "truncated": truncated,
                    "content": content,
                }),
                format!("Read {fname} ({source_kind})"),
            )
        }
        "open" => {
            let raw_path = args.get("path").and_then(Value::as_str).unwrap_or("");
            let path = match resolve_safe_user_path(raw_path, true) {
                Ok(p) => p,
                Err(e) => return err_outcome(e.clone(), e),
            };
            let app = args
                .get("app")
                .and_then(Value::as_str)
                .unwrap_or("default")
                .trim()
                .to_ascii_lowercase();
            let bin = match app.as_str() {
                "" | "default" | "xdg-open" => "xdg-open",
                "rnote" => "rnote",
                "nautilus" | "files" => "nautilus",
                "zen" | "browser" => "zen-browser",
                other => {
                    let msg = format!(
                        "Unsupported open app '{other}'. Use default, rnote, nautilus, or zen."
                    );
                    return err_outcome(msg.clone(), msg);
                }
            };
            let mut cmd = Command::new("setsid");
            super::apply_session_env(&mut cmd);
            let res = cmd
                .arg("-f")
                .arg(bin)
                .arg(&path)
                .stdin(Stdio::null())
                .stdout(Stdio::null())
                .stderr(Stdio::null())
                .spawn();
            match res {
                Ok(_) => {
                    let portable = to_portable_path(&path);
                    let fname = path
                        .file_name()
                        .and_then(|n| n.to_str())
                        .unwrap_or("item")
                        .to_string();
                    ok_outcome(
                        json!({ "ok": true, "opened": portable, "app": bin }),
                        format!("Opened {fname} ({bin})"),
                    )
                }
                Err(e) => err_outcome(
                    format!("Failed launching {bin}: {e}"),
                    format!("Open failed ({bin})"),
                ),
            }
        }
        other => {
            let msg = format!(
                "Unknown desktop_files action '{other}'. Use find, grep, read_text, or open."
            );
            err_outcome(msg.clone(), msg)
        }
    }
}

fn list_note_files() -> Result<Vec<(PathBuf, String, u64, std::time::SystemTime)>, String> {
    let dir = notes_dir();
    if !dir.is_dir() {
        return Ok(Vec::new());
    }
    let mut items = Vec::new();
    let entries = fs::read_dir(&dir).map_err(|e| format!("Failed reading voice_notes dir: {e}"))?;
    for entry in entries.flatten() {
        let p = entry.path();
        if !p.is_file() {
            continue;
        }
        let Some(fname) = p.file_name().and_then(|n| n.to_str()).map(str::to_string) else {
            continue;
        };
        if !is_safe_note_filename(&fname) {
            continue;
        }
        let meta = entry.metadata().ok();
        let bytes = meta.as_ref().map(|m| m.len()).unwrap_or(0);
        let modified = meta
            .and_then(|m| m.modified().ok())
            .unwrap_or(std::time::UNIX_EPOCH);
        items.push((p, fname, bytes, modified));
    }
    items.sort_by_key(|a| std::cmp::Reverse(a.3));
    Ok(items)
}

fn format_mtime(t: std::time::SystemTime) -> String {
    let dt: DateTime<Local> = t.into();
    dt.format("%Y-%m-%d %H:%M").to_string()
}

fn exec_voice_notes(args: &Value) -> LiveToolOutcome {
    let action = args
        .get("action")
        .and_then(Value::as_str)
        .unwrap_or("")
        .trim()
        .to_ascii_lowercase();

    match action.as_str() {
        "list" => {
            let limit = args
                .get("limit")
                .and_then(Value::as_u64)
                .unwrap_or(15)
                .clamp(1, 40) as usize;
            let items = match list_note_files() {
                Ok(i) => i,
                Err(e) => return err_outcome(e.clone(), e),
            };
            let notes: Vec<Value> = items
                .into_iter()
                .take(limit)
                .map(|(path, fname, bytes, mtime)| {
                    let preview = fs::read_to_string(&path)
                        .ok()
                        .and_then(|body| {
                            body.lines()
                                .map(str::trim)
                                .find(|l| !l.is_empty())
                                .map(|l| truncate_chars(l, 80).0)
                        })
                        .unwrap_or_default();
                    json!({
                        "filename": fname,
                        "modified": format_mtime(mtime),
                        "bytes": bytes,
                        "preview": preview,
                    })
                })
                .collect();
            let count = notes.len();
            ok_outcome(
                json!({ "ok": true, "count": count, "notes": notes }),
                format!("Listed {count} note(s)"),
            )
        }
        "search" => {
            let query = args
                .get("query")
                .and_then(Value::as_str)
                .map(str::trim)
                .unwrap_or("");
            if query.is_empty() {
                let msg = "Provide query to search voice notes.".to_string();
                return err_outcome(msg.clone(), msg);
            }
            let limit = args
                .get("limit")
                .and_then(Value::as_u64)
                .unwrap_or(10)
                .clamp(1, 25) as usize;
            let q_lower = query.to_ascii_lowercase();
            let items = match list_note_files() {
                Ok(i) => i,
                Err(e) => return err_outcome(e.clone(), e),
            };
            let mut hits = Vec::new();
            for (path, fname, _, mtime) in items {
                if hits.len() >= limit {
                    break;
                }
                let body = fs::read_to_string(&path).unwrap_or_default();
                let name_hit = fname.to_ascii_lowercase().contains(&q_lower);
                let line_hit = body
                    .lines()
                    .find(|l| l.to_ascii_lowercase().contains(&q_lower))
                    .map(|l| truncate_chars(l.trim(), 140).0);
                if name_hit || line_hit.is_some() {
                    hits.push(json!({
                        "filename": fname,
                        "modified": format_mtime(mtime),
                        "snippet": line_hit.unwrap_or_default(),
                    }));
                }
            }
            let count = hits.len();
            ok_outcome(
                json!({ "ok": true, "query": query, "count": count, "notes": hits }),
                format!("Found {count} matching note(s)"),
            )
        }
        "read" => {
            let raw_name = args
                .get("filename")
                .or_else(|| args.get("query"))
                .and_then(Value::as_str)
                .map(str::trim)
                .unwrap_or("");
            if raw_name.is_empty() {
                let msg = "Provide filename (or unique substring) to read a note.".to_string();
                return err_outcome(msg.clone(), msg);
            }
            let max_chars = args
                .get("max_chars")
                .and_then(Value::as_u64)
                .unwrap_or(6000)
                .clamp(200, 12_000) as usize;
            let items = match list_note_files() {
                Ok(i) => i,
                Err(e) => return err_outcome(e.clone(), e),
            };
            let needle = raw_name.to_ascii_lowercase();
            let chosen = if is_safe_note_filename(raw_name) {
                items.into_iter().find(|(_, f, _, _)| f == raw_name)
            } else {
                let matches: Vec<_> = items
                    .into_iter()
                    .filter(|(_, f, _, _)| f.to_ascii_lowercase().contains(&needle))
                    .collect();
                if matches.len() > 1 {
                    let names = matches
                        .iter()
                        .take(5)
                        .map(|(_, f, _, _)| f.as_str())
                        .collect::<Vec<_>>()
                        .join(", ");
                    let msg =
                        format!("Multiple notes matched ({names}). Specify the exact filename.");
                    return err_outcome(msg.clone(), msg);
                }
                matches.into_iter().next()
            };
            let Some((path, fname, _, mtime)) = chosen else {
                let msg = format!("Note '{raw_name}' not found.");
                return err_outcome(msg.clone(), msg);
            };
            let body = match fs::read_to_string(&path) {
                Ok(s) => s,
                Err(e) => {
                    return err_outcome(
                        format!("Failed reading note: {e}"),
                        "Read note failed".to_string(),
                    )
                }
            };
            let (content, truncated) = truncate_chars(&body, max_chars);
            ok_outcome(
                json!({
                    "ok": true,
                    "filename": fname,
                    "modified": format_mtime(mtime),
                    "truncated": truncated,
                    "content": content,
                }),
                format!("Read note {fname}"),
            )
        }
        "create" => {
            let content = args
                .get("content")
                .and_then(Value::as_str)
                .unwrap_or("")
                .trim();
            if content.is_empty() {
                let msg = "Note content cannot be empty.".to_string();
                return err_outcome(msg.clone(), msg);
            }
            let title = args
                .get("title")
                .and_then(Value::as_str)
                .map(str::trim)
                .filter(|s| !s.is_empty());
            let dir = notes_dir();
            if let Err(e) = fs::create_dir_all(&dir) {
                return err_outcome(
                    format!("Failed creating voice_notes directory: {e}"),
                    "Create note failed".to_string(),
                );
            }
            let stamp = Local::now().format("%Y%m%d-%H%M%S").to_string();
            let fname = format!("{stamp}-note.md");
            let dest = dir.join(&fname);
            let now_human = Local::now().format("%Y-%m-%d %H:%M").to_string();
            let body = if let Some(t) = title {
                format!("# {t}\n\n_Created {now_human}_\n\n{content}\n")
            } else {
                format!("# Voice Note\n\n_Created {now_human}_\n\n{content}\n")
            };
            if let Err(e) = fs::write(&dest, body) {
                return err_outcome(
                    format!("Failed writing note: {e}"),
                    "Create note failed".to_string(),
                );
            }
            ok_outcome(
                json!({
                    "ok": true,
                    "filename": fname,
                    "path": to_portable_path(&dest),
                }),
                format!("Saved note {fname}"),
            )
        }
        other => {
            let msg =
                format!("Unknown voice_notes action '{other}'. Use list, search, read, or create.");
            err_outcome(msg.clone(), msg)
        }
    }
}

pub(super) fn exec_files_tool(call: &LiveFunctionCall) -> LiveToolOutcome {
    match call.name.as_str() {
        "desktop_files" => exec_desktop_files(&call.args),
        "voice_notes" => exec_voice_notes(&call.args),
        _ => unreachable!(),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn native_find_and_grep_filter_extensions_binaries_and_secrets() {
        let root = std::env::temp_dir().join(format!("nova-files-test-{}", uuid::Uuid::new_v4()));
        fs::create_dir_all(root.join("sub")).unwrap();
        fs::write(
            root.join("notes.md"),
            "Hello NOVA\nhello again\nHELLO 3\nHELLO 4\n",
        )
        .unwrap();
        fs::write(root.join("script.py"), "print('hello')\n").unwrap();
        fs::write(root.join("bin.dat"), b"hello\0world").unwrap();
        fs::write(root.join("secrets.json"), "hello secret").unwrap();
        fs::write(root.join(".env"), "hello env").unwrap();

        let md_files = find_files_native(
            std::slice::from_ref(&root),
            "note",
            Some("md"),
            Some(std::time::Duration::from_secs(3600)),
            10,
        );
        assert_eq!(md_files.len(), 1);
        assert_eq!(md_files[0]["name"], "notes.md");

        let all_hello = find_files_native(std::slice::from_ref(&root), "", None, None, 10);
        assert!(all_hello.iter().all(|f| {
            let n = f["name"].as_str().unwrap_or("");
            n != "secrets.json" && n != ".env"
        }));

        let hits = grep_files_native(std::slice::from_ref(&root), "hello", 20);
        let note_hits = hits
            .iter()
            .filter(|m| m["path"].as_str().unwrap_or("").ends_with("notes.md"))
            .count();
        assert_eq!(note_hits, 3, "per-file cap of 3 must apply");
        assert!(hits.iter().all(|m| {
            let p = m["path"].as_str().unwrap_or("");
            !p.ends_with("bin.dat") && !p.ends_with("secrets.json") && !p.ends_with(".env")
        }));

        let _ = fs::remove_dir_all(&root);
    }
}
