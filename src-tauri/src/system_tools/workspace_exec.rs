use super::*;

pub(super) fn should_skip_workspace_dir(name: &str) -> bool {
    matches!(
        name.to_ascii_lowercase().as_str(),
        ".git"
            | "node_modules"
            | "target"
            | "dist"
            | "build"
            | ".next"
            | ".nuxt"
            | ".turbo"
            | ".cache"
            | ".venv"
            | "venv"
            | "__pycache__"
            | ".idea"
            | ".vscode"
            | "coverage"
            | "out"
            | "bin"
            | "obj"
    )
}

/// Walks a workspace directory (bounded to 4,000 scanned entries and depth 8) and returns
/// relative forward-slash file paths ranked by relevance to `query` for `@file` autocomplete.
pub fn search_workspace_files(
    workspace_path: &str,
    query: &str,
    limit: usize,
) -> Result<Vec<String>, String> {
    let root = Path::new(workspace_path.trim());
    if !root.is_dir() {
        return Err("Workspace directory does not exist".to_string());
    }

    let q_norm = query.trim().replace('\\', "/").to_ascii_lowercase();
    let max_results = limit.clamp(1, 100);
    let mut queue: std::collections::VecDeque<(PathBuf, usize)> = std::collections::VecDeque::new();
    queue.push_back((root.to_path_buf(), 0));

    let mut scanned = 0usize;
    let mut scored: Vec<(u8, usize, String)> = Vec::new();

    while let Some((dir, depth)) = queue.pop_front() {
        if scanned >= 4_000 {
            break;
        }
        let Ok(entries) = std::fs::read_dir(&dir) else {
            continue;
        };
        for entry in entries.flatten() {
            scanned += 1;
            if scanned >= 4_000 {
                break;
            }
            let path = entry.path();
            let file_name = entry.file_name().to_string_lossy().to_string();
            let Ok(ft) = entry.file_type() else {
                continue;
            };
            if ft.is_symlink() {
                continue;
            }
            if ft.is_dir() {
                if depth < 8 && !should_skip_workspace_dir(&file_name) {
                    queue.push_back((path, depth + 1));
                }
                continue;
            }
            if !ft.is_file() {
                continue;
            }
            let Ok(rel) = path.strip_prefix(root) else {
                continue;
            };
            let rel_str = rel.to_string_lossy().replace('\\', "/");
            if q_norm.is_empty() {
                scored.push((2, rel_str.len(), rel_str));
                continue;
            }
            let fname_lower = file_name.to_ascii_lowercase();
            let rel_lower = rel_str.to_ascii_lowercase();
            if fname_lower.starts_with(&q_norm) {
                scored.push((0, rel_str.len(), rel_str));
            } else if fname_lower.contains(&q_norm) {
                scored.push((1, rel_str.len(), rel_str));
            } else if rel_lower.contains(&q_norm) {
                scored.push((2, rel_str.len(), rel_str));
            }
        }
    }

    scored.sort_by(|a, b| a.0.cmp(&b.0).then(a.1.cmp(&b.1)).then(a.2.cmp(&b.2)));
    scored.truncate(max_results);
    Ok(scored.into_iter().map(|(_, _, p)| p).collect())
}

#[derive(Debug, Clone, serde::Serialize)]
#[serde(rename_all = "camelCase")]
pub struct InlineShellResult {
    pub exit_code: i32,
    pub stdout: String,
    pub stderr: String,
    pub duration_ms: u64,
    pub timed_out: bool,
}

/// Runs a quick inline `!cmd` PowerShell command silently in `workspace_path` with a 20s cap.
pub async fn exec_workspace_shell_command(
    workspace_path: &str,
    command: &str,
) -> Result<InlineShellResult, String> {
    let dir = Path::new(workspace_path.trim());
    if !dir.is_dir() {
        return Err("Workspace directory does not exist".to_string());
    }
    let clean_cmd = command.trim();
    if clean_cmd.is_empty() {
        return Err("Command cannot be empty".to_string());
    }

    let started = std::time::Instant::now();
    let mut cmd = crate::agents::silent_tokio_command("powershell.exe");
    cmd.current_dir(dir)
        .args(["-NoProfile", "-NonInteractive", "-Command", clean_cmd])
        .stdin(std::process::Stdio::null())
        .stdout(std::process::Stdio::piped())
        .stderr(std::process::Stdio::piped())
        .kill_on_drop(true);

    let truncate_output = |bytes: &[u8]| -> String {
        let s = String::from_utf8_lossy(bytes);
        const MAX_CHARS: usize = 16_000;
        if s.chars().count() <= MAX_CHARS {
            s.to_string()
        } else {
            let mut cut: String = s.chars().take(MAX_CHARS).collect();
            cut.push_str("\n… (output truncated)");
            cut
        }
    };

    match tokio::time::timeout(std::time::Duration::from_secs(20), cmd.output()).await {
        Ok(Ok(out)) => Ok(InlineShellResult {
            exit_code: out.status.code().unwrap_or(-1),
            stdout: truncate_output(&out.stdout),
            stderr: truncate_output(&out.stderr),
            duration_ms: started.elapsed().as_millis() as u64,
            timed_out: false,
        }),
        Ok(Err(e)) => Err(format!("Failed executing command: {e}")),
        Err(_) => Ok(InlineShellResult {
            exit_code: -1,
            stdout: String::new(),
            stderr: "Command timed out after 20 seconds.".to_string(),
            duration_ms: started.elapsed().as_millis() as u64,
            timed_out: true,
        }),
    }
}
