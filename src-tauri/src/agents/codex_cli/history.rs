use super::*;

pub(super) fn collect_rollout_files(dir: &Path, out: &mut Vec<PathBuf>) {
    let Ok(entries) = std::fs::read_dir(dir) else {
        return;
    };
    for entry in entries.flatten() {
        let path = entry.path();
        if entry.file_type().map(|kind| kind.is_dir()).unwrap_or(false) {
            collect_rollout_files(&path, out);
        } else if path
            .file_name()
            .and_then(|n| n.to_str())
            .is_some_and(|n| n.starts_with("rollout-") && n.ends_with(".jsonl"))
        {
            out.push(path);
        }
    }
}

pub(super) fn rollout_cwd(path: &Path) -> Option<String> {
    use std::io::{BufRead, BufReader};
    let file = std::fs::File::open(path).ok()?;
    for line in BufReader::new(file).lines().take(8).flatten() {
        let value: Value = serde_json::from_str(&line).ok()?;
        if value.get("type").and_then(Value::as_str) == Some("session_meta") {
            return value
                .pointer("/payload/cwd")
                .and_then(Value::as_str)
                .map(str::to_string);
        }
    }
    None
}

pub(super) fn rollout_id(path: &Path) -> Option<String> {
    let stem = path.file_stem()?.to_str()?;
    if !stem.starts_with("rollout-") {
        return None;
    }
    let id = stem.get(stem.len().checked_sub(36)?..)?;
    uuid::Uuid::parse_str(id).ok()?;
    Some(id.to_string())
}

pub(super) fn rollout_title(path: &Path) -> Option<String> {
    use std::io::{BufRead, BufReader};
    let file = std::fs::File::open(path).ok()?;
    for line in BufReader::new(file).lines().take(256).flatten() {
        let Ok(value) = serde_json::from_str::<Value>(&line) else {
            continue;
        };
        if value.get("type").and_then(Value::as_str) != Some("response_item")
            || value.pointer("/payload/role").and_then(Value::as_str) != Some("user")
        {
            continue;
        }
        let Some(content) = value.pointer("/payload/content").and_then(Value::as_array) else {
            continue;
        };
        for part in content {
            let Some(text) = part.get("text").and_then(Value::as_str) else {
                continue;
            };
            let Some(first_line) = text.lines().map(str::trim).find(|line| !line.is_empty()) else {
                continue;
            };
            if first_line.starts_with("<environment_context>") {
                continue;
            }
            return Some(first_line.chars().take(120).collect());
        }
    }
    None
}

pub fn list_past_codex_sessions(
    codex_home: Option<PathBuf>,
    workspace_path: Option<&str>,
) -> Result<Vec<PastCliSession>, String> {
    let home = codex_home
        .or_else(default_codex_home)
        .ok_or_else(|| "Could not determine the Codex home directory.".to_string())?;
    let index_path = home.join("session_index.jsonl");
    let index = match std::fs::read_to_string(&index_path) {
        Ok(index) => index,
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => String::new(),
        Err(error) => return Err(format!("Could not read Codex session index: {error}")),
    };
    let mut rollout_files = Vec::new();
    collect_rollout_files(&home.join("sessions"), &mut rollout_files);

    let wanted = workspace_path.map(|p| p.trim_end_matches(['\\', '/']).to_ascii_lowercase());
    let matches_workspace = |cwd: &str| {
        !wanted
            .as_deref()
            .is_some_and(|want| cwd.trim_end_matches(['\\', '/']).to_ascii_lowercase() != want)
    };
    let mut sessions = Vec::new();
    let mut seen = std::collections::HashSet::new();
    for line in index.lines() {
        let Ok(row) = serde_json::from_str::<Value>(line) else {
            continue;
        };
        let Some(id) = row
            .get("id")
            .and_then(Value::as_str)
            .filter(|s| !s.is_empty())
        else {
            continue;
        };
        let Some(path) = rollout_files.iter().find(|p| {
            p.file_name()
                .and_then(|n| n.to_str())
                .is_some_and(|n| n.contains(id))
        }) else {
            continue;
        };
        let Some(cwd) = rollout_cwd(path) else {
            continue;
        };
        if crate::chat::is_chat_sandbox_path(&cwd)
            || !matches_workspace(&cwd)
            || !seen.insert(id.to_string())
        {
            continue;
        }
        let workspace_name = Path::new(&cwd)
            .file_name()
            .map(|s| s.to_string_lossy().to_string())
            .filter(|s| !s.is_empty())
            .unwrap_or_else(|| cwd.clone());
        let title = row
            .get("thread_name")
            .and_then(Value::as_str)
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .unwrap_or("Codex session")
            .to_string();
        let updated_at = row
            .get("updated_at")
            .map(|v| {
                v.as_str()
                    .map(str::to_string)
                    .unwrap_or_else(|| v.to_string())
            })
            .unwrap_or_default();
        sessions.push(PastCliSession {
            session_id: id.to_string(),
            cwd,
            workspace_name,
            title: title.clone(),
            original_title: Some(title),
            custom_title: None,
            updated_at,
            already_open: false,
            pinned: false,
            pinned_at: None,
        });
    }
    for path in &rollout_files {
        let Some(id) = rollout_id(path) else {
            continue;
        };
        if seen.contains(&id) {
            continue;
        }
        let Some(cwd) = rollout_cwd(path) else {
            continue;
        };
        if crate::chat::is_chat_sandbox_path(&cwd) || !matches_workspace(&cwd) {
            continue;
        }
        let workspace_name = Path::new(&cwd)
            .file_name()
            .map(|name| name.to_string_lossy().to_string())
            .filter(|name| !name.is_empty())
            .unwrap_or_else(|| cwd.clone());
        let title = rollout_title(path).unwrap_or_else(|| "Codex session".to_string());
        let updated_at = std::fs::metadata(path)
            .ok()
            .and_then(|meta| meta.modified().ok())
            .map(|time| chrono::DateTime::<chrono::Utc>::from(time).to_rfc3339())
            .unwrap_or_default();
        seen.insert(id.clone());
        sessions.push(PastCliSession {
            session_id: id,
            cwd,
            workspace_name,
            title: title.clone(),
            original_title: Some(title),
            custom_title: None,
            updated_at,
            already_open: false,
            pinned: false,
            pinned_at: None,
        });
    }
    crate::state::sort_past_cli_sessions(&mut sessions);
    Ok(sessions)
}
