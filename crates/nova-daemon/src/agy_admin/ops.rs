use super::*;

/// Parses `agy conversations list` output into structured storage overview.
pub fn parse_agy_conversations_list(raw: &str) -> AgyConversationStorageOverview {
    let mut count: usize = 0;
    let mut total_size = String::new();
    let mut items = Vec::new();

    for line in raw.lines() {
        let trimmed = line.trim();
        if trimmed.is_empty() {
            continue;
        }
        if let Some(rest) = trimmed.strip_prefix("Saved conversations:") {
            let parts: Vec<&str> = rest.split_whitespace().collect();
            if let Some(num) = parts.first().and_then(|s| s.parse::<usize>().ok()) {
                count = num;
            }
            if let Some(start) = trimmed.find("(total ") {
                if let Some(end) = trimmed[start + 7..].find(')') {
                    total_size = trimmed[start + 7..start + 7 + end].trim().to_string();
                }
            }
            continue;
        }
        if trimmed.starts_with("ID ") || trimmed.starts_with("Showing ") {
            continue;
        }
        let tokens: Vec<&str> = trimmed.split_whitespace().collect();
        if tokens.len() < 6 {
            continue;
        }
        let id = tokens[0];
        if id.len() < 8 || !id.chars().all(|c| c.is_ascii_alphanumeric() || c == '-') {
            continue;
        }
        // Format: <ID> <NUM> <UNIT> <YYYY-MM-DD> <HH:MM> <STATUS> <TITLE...>
        let (size, date_idx) = if tokens.len() >= 7
            && tokens[3].len() == 10
            && tokens[3].contains('-')
            && tokens[4].contains(':')
        {
            (format!("{} {}", tokens[1], tokens[2]), 3usize)
        } else if tokens[2].len() == 10 && tokens[2].contains('-') && tokens[3].contains(':') {
            (tokens[1].to_string(), 2usize)
        } else {
            continue;
        };
        if tokens.len() <= date_idx + 2 {
            continue;
        }
        let modified = format!("{} {}", tokens[date_idx], tokens[date_idx + 1]);
        let status = tokens[date_idx + 2].to_string();
        let title = tokens[date_idx + 3..].join(" ");
        items.push(AgyConversationStorageItem {
            id: id.to_string(),
            size,
            modified,
            status,
            title,
        });
    }

    AgyConversationStorageOverview {
        count,
        total_size,
        items,
    }
}

/// Parses `agy remote-control status` output.
pub fn parse_agy_remote_control_status(raw: &str) -> AgyRemoteControlStatus {
    let mut status_text = String::new();
    let mut instance_name: Option<String> = None;

    for line in raw.lines() {
        let trimmed = line.trim();
        if let Some(rest) = trimmed.strip_prefix("Daemon status:") {
            status_text = rest.trim().to_string();
        } else if let Some(rest) = trimmed.strip_prefix("Instance name:") {
            let val = rest.trim();
            if !val.is_empty() && !val.to_ascii_lowercase().starts_with("not assigned") {
                instance_name = Some(val.to_string());
            }
        }
    }

    let lower = status_text.to_ascii_lowercase();
    let registered = !lower.is_empty() && !lower.contains("not registered");
    let running = lower.contains("running") || lower.contains("active") || lower.contains("online");
    AgyRemoteControlStatus {
        registered,
        running,
        status_text: if status_text.is_empty() {
            "unknown".to_string()
        } else {
            status_text
        },
        instance_name,
    }
}

/// Runs `agy conversations compact|clean` safely with validation.
pub async fn run_agy_conversations_action(
    action: &str,
    older_than: Option<&str>,
    keep_recent: Option<u32>,
    dry_run: bool,
    ids: &[String],
) -> Result<(String, AgyConversationStorageOverview), String> {
    let cli =
        agy::resolve_cli_path().ok_or_else(|| "Antigravity CLI (agy.exe) not found".to_string())?;

    let mut cli_args: Vec<String> = vec!["conversations".into()];
    match action {
        "compact" => {
            cli_args.push("compact".into());
            if dry_run {
                cli_args.push("--dry-run".into());
            } else {
                cli_args.push("--yes".into());
            }
        }
        "delete_backups" => {
            cli_args.push("compact".into());
            cli_args.push("--delete-backups".into());
            cli_args.push("--yes".into());
        }
        "undo_compact" => {
            cli_args.push("compact".into());
            cli_args.push("--undo".into());
            cli_args.push("--yes".into());
        }
        "clean" => {
            cli_args.push("clean".into());
            if dry_run {
                cli_args.push("--dry-run".into());
            } else {
                cli_args.push("--yes".into());
            }
            if let Some(dur) = older_than.map(str::trim).filter(|s| !s.is_empty()) {
                if !dur.chars().all(|c| c.is_ascii_alphanumeric()) {
                    return Err("Invalid duration format".into());
                }
                cli_args.push("--older-than".into());
                cli_args.push(dur.to_string());
            }
            if let Some(keep) = keep_recent {
                cli_args.push("--keep-recent".into());
                cli_args.push(keep.to_string());
            }
        }
        other => return Err(format!("Unsupported conversations action: {other}")),
    }

    for id in ids {
        let clean_id = id.trim();
        if !clean_id.is_empty() {
            if !clean_id
                .chars()
                .all(|c| c.is_ascii_alphanumeric() || c == '-')
            {
                return Err(format!("Invalid conversation ID '{clean_id}'"));
            }
            cli_args.push(clean_id.to_string());
        }
    }

    let refs: Vec<&str> = cli_args.iter().map(String::as_str).collect();
    let out = run_agy_subcommand(&cli, &refs, 45).await?;
    let list_out = run_agy_subcommand(
        &cli,
        &["conversations", "list", "--limit", "10", "--sort", "size"],
        10,
    )
    .await
    .unwrap_or_default();
    let overview = parse_agy_conversations_list(&list_out);
    Ok((out, overview))
}

/// Validates an Antigravity conversation ID before passing it to `agy conversations clean`.
pub fn validate_agy_conversation_id(raw: &str) -> Result<String, String> {
    let clean = raw.trim();
    if clean.len() < 4 || clean.len() > 128 || clean.starts_with('-') {
        return Err("Invalid Antigravity conversation ID.".into());
    }
    if !clean
        .bytes()
        .all(|b| b.is_ascii_alphanumeric() || b == b'-' || b == b'_')
    {
        return Err("Invalid Antigravity conversation ID.".into());
    }
    Ok(clean.to_string())
}

/// Permanently deletes specific Antigravity conversations on disk via `agy conversations clean --yes <id...>`.
pub async fn delete_agy_conversations(
    ids: &[String],
) -> Result<(Vec<String>, Vec<(String, String)>), String> {
    let mut unique_ids = Vec::new();
    let mut seen = std::collections::HashSet::new();
    for raw in ids {
        let valid = validate_agy_conversation_id(raw)?;
        if seen.insert(valid.clone()) {
            unique_ids.push(valid);
        }
    }
    if unique_ids.is_empty() {
        return Err("At least one conversation ID is required.".into());
    }
    let cli =
        agy::resolve_cli_path().ok_or_else(|| "Antigravity CLI (agy.exe) not found".to_string())?;

    let mut deleted = Vec::new();
    let mut failed = Vec::new();
    for chunk in unique_ids.chunks(25) {
        let mut args: Vec<&str> = vec!["conversations", "clean", "--yes"];
        args.extend(chunk.iter().map(String::as_str));
        match run_agy_subcommand(&cli, &args, 45).await {
            Ok(_) => deleted.extend(chunk.iter().cloned()),
            Err(_) => {
                // Fall back to single-ID clean so an already-deleted ID doesn't block valid siblings.
                for id in chunk {
                    match run_agy_subcommand(&cli, &["conversations", "clean", "--yes", id], 20)
                        .await
                    {
                        Ok(_) => deleted.push(id.clone()),
                        Err(err) if err.to_ascii_lowercase().contains("not found") => {
                            deleted.push(id.clone());
                        }
                        Err(err) => failed.push((id.clone(), err)),
                    }
                }
            }
        }
    }
    Ok((deleted, failed))
}

/// Starts or stops the `agy remote-control` background daemon.
pub async fn manage_agy_remote_control(
    action: &str,
    instance_name: Option<&str>,
    session_scoped: bool,
) -> Result<(String, AgyRemoteControlStatus), String> {
    let cli =
        agy::resolve_cli_path().ok_or_else(|| "Antigravity CLI (agy.exe) not found".to_string())?;
    let mut cli_args: Vec<String> = vec!["remote-control".into()];
    match action {
        "start" => {
            cli_args.push("start".into());
            if session_scoped {
                cli_args.push("--session".into());
            }
            if let Some(name) = instance_name.map(str::trim).filter(|s| !s.is_empty()) {
                if name.chars().any(|c| c.is_control()) || name.contains([';', '&', '|']) {
                    return Err("Invalid instance name".into());
                }
                cli_args.push("--name".into());
                cli_args.push(name.to_string());
            }
        }
        "stop" => cli_args.push("stop".into()),
        other => return Err(format!("Unsupported remote-control action: {other}")),
    }
    let refs: Vec<&str> = cli_args.iter().map(String::as_str).collect();
    let out = run_agy_subcommand(&cli, &refs, 20).await?;
    let status_raw = run_agy_subcommand(&cli, &["remote-control", "status"], 8)
        .await
        .unwrap_or_default();
    Ok((out, parse_agy_remote_control_status(&status_raw)))
}

pub async fn read_agy_changelog() -> Result<String, String> {
    let cli =
        agy::resolve_cli_path().ok_or_else(|| "Antigravity CLI (agy.exe) not found".to_string())?;
    let out = run_agy_subcommand(&cli, &["changelog"], 12).await?;
    if out.chars().count() > 14_000 {
        let truncated: String = out.chars().take(14_000).collect();
        Ok(format!("{truncated}\n\n…(truncated to 14,000 characters)"))
    } else {
        Ok(out)
    }
}

pub async fn run_agy_install() -> Result<String, String> {
    let cli =
        agy::resolve_cli_path().ok_or_else(|| "Antigravity CLI (agy.exe) not found".to_string())?;
    run_agy_subcommand(&cli, &["install"], 30).await
}

pub fn validate_mic_serve_addr(addr: &str) -> Result<String, String> {
    let clean = addr.trim();
    if clean.is_empty() {
        return Ok("127.0.0.1:4713".to_string());
    }
    let Some((host, port_str)) = clean.split_once(':') else {
        return Err("Mic-serve address must be `127.0.0.1:<port>` or `localhost:<port>`".into());
    };
    let host_lower = host.trim().to_ascii_lowercase();
    if host_lower != "127.0.0.1" && host_lower != "localhost" {
        return Err(
            "Mic-serve address must bind strictly to loopback (`127.0.0.1` or `localhost`)".into(),
        );
    }
    let port: u16 = port_str
        .trim()
        .parse()
        .map_err(|_| "Mic-serve port must be a valid number between 1024 and 65535".to_string())?;
    if port < 1024 {
        return Err("Mic-serve port must be 1024 or higher".into());
    }
    Ok(format!("{host_lower}:{port}"))
}

pub(super) struct ManagedMicServe {
    pub(super) child: Child,
    pub(super) addr: String,
    pub(super) pid: u32,
}

pub(super) fn managed_mic_serve_store() -> &'static Mutex<Option<ManagedMicServe>> {
    static STORE: OnceLock<Mutex<Option<ManagedMicServe>>> = OnceLock::new();
    STORE.get_or_init(|| Mutex::new(None))
}

pub fn get_agy_mic_serve_status() -> AgyMicServeStatus {
    let mut guard = crate::lock_unpoisoned(managed_mic_serve_store());
    if let Some(ref mut proc_entry) = *guard {
        match proc_entry.child.try_wait() {
            Ok(None) => {
                return AgyMicServeStatus {
                    running: true,
                    addr: proc_entry.addr.clone(),
                    pid: Some(proc_entry.pid),
                };
            }
            _ => {
                *guard = None;
            }
        }
    }
    AgyMicServeStatus {
        running: false,
        addr: "127.0.0.1:4713".to_string(),
        pid: None,
    }
}

pub fn start_agy_mic_serve(addr: Option<&str>) -> Result<AgyMicServeStatus, String> {
    let clean_addr = validate_mic_serve_addr(addr.unwrap_or(""))?;
    let cli =
        agy::resolve_cli_path().ok_or_else(|| "Antigravity CLI (agy.exe) not found".to_string())?;

    let mut guard = crate::lock_unpoisoned(managed_mic_serve_store());
    if let Some(ref mut existing) = *guard {
        if existing.child.try_wait().ok().flatten().is_none() {
            if existing.addr == clean_addr {
                return Ok(AgyMicServeStatus {
                    running: true,
                    addr: existing.addr.clone(),
                    pid: Some(existing.pid),
                });
            }
            let pid = existing.pid;
            let _ = kill_owned_child_tree(pid);
            let _ = existing.child.wait();
        }
        *guard = None;
    }

    let mut cmd = crate::agents::silent_std_command(cli);
    cmd.args(["mic-serve", "--addr", &clean_addr])
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null());
    let child = cmd
        .spawn()
        .map_err(|e| format!("Failed starting `agy mic-serve`: {e}"))?;
    let pid = child.id();
    *guard = Some(ManagedMicServe {
        child,
        addr: clean_addr.clone(),
        pid,
    });
    Ok(AgyMicServeStatus {
        running: true,
        addr: clean_addr,
        pid: Some(pid),
    })
}

pub fn stop_agy_mic_serve() -> AgyMicServeStatus {
    let entry = {
        let mut guard = crate::lock_unpoisoned(managed_mic_serve_store());
        guard.take()
    };
    if let Some(mut proc_entry) = entry {
        let _ = kill_owned_child_tree(proc_entry.pid);
        let _ = proc_entry.child.wait();
    }
    AgyMicServeStatus {
        running: false,
        addr: "127.0.0.1:4713".to_string(),
        pid: None,
    }
}

pub async fn ask_agy_btw(
    workspace_path: Option<&str>,
    conversation_id: Option<&str>,
    question: &str,
) -> Result<String, String> {
    let clean_q = question.trim();
    if clean_q.is_empty() {
        return Err("Question cannot be empty".into());
    }
    let cli =
        agy::resolve_cli_path().ok_or_else(|| "Antigravity CLI (agy.exe) not found".to_string())?;

    let mut cmd = silent_tokio_command(cli);
    agy::apply_no_browser_tokio_env(&mut cmd);
    if let Some(ws) = workspace_path
        .map(str::trim)
        .filter(|s| !s.is_empty() && Path::new(s).is_dir())
    {
        cmd.current_dir(ws);
    }
    if let Some(cid) = conversation_id.map(str::trim).filter(|s| {
        !s.is_empty()
            && !s.starts_with("pending-")
            && !s.starts_with("session-")
            && s.chars().all(|c| c.is_ascii_alphanumeric() || c == '-')
    }) {
        cmd.args(["--conversation", cid]);
    }
    let prompt_arg = format!("/btw {clean_q}");
    cmd.args(["--output-format", "json", "-p", &prompt_arg])
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .kill_on_drop(true);

    let output = tokio::time::timeout(Duration::from_secs(60), cmd.output())
        .await
        .map_err(|_| "Timed out waiting for `/btw` answer".to_string())?
        .map_err(|e| format!("Failed running `/btw`: {e}"))?;

    let stdout = String::from_utf8_lossy(&output.stdout).trim().to_string();
    let stderr = String::from_utf8_lossy(&output.stderr).trim().to_string();
    if !output.status.success() && stdout.is_empty() {
        return Err(if stderr.is_empty() {
            "`agy /btw` exited with error".into()
        } else {
            stderr
        });
    }
    if let Ok(val) = serde_json::from_str::<Value>(&stdout) {
        for key in ["response", "result", "text", "content"] {
            if let Some(s) = val
                .get(key)
                .and_then(Value::as_str)
                .map(str::trim)
                .filter(|s| !s.is_empty())
            {
                return Ok(s.to_string());
            }
        }
        if let Some(s) = val
            .pointer("/command/data/response")
            .and_then(Value::as_str)
            .map(str::trim)
            .filter(|s| !s.is_empty())
        {
            return Ok(s.to_string());
        }
    }
    if stdout.is_empty() && !stderr.is_empty() {
        Ok(stderr)
    } else {
        Ok(stdout)
    }
}

pub fn refresh_cached_custom_agents_from_cli() {
    if let Some(cli_path) = agy::resolve_cli_path() {
        if let Ok(out) = crate::agents::silent_std_command(&cli_path)
            .arg("agents")
            .output()
        {
            if out.status.success() {
                let raw = String::from_utf8_lossy(&out.stdout);
                let list: Vec<String> = raw
                    .lines()
                    .map(str::trim)
                    .filter(|l| !l.is_empty() && !l.starts_with("No ") && !l.contains(' '))
                    .map(str::to_string)
                    .collect();
                if let Ok(mut g) = cached_custom_agents_store().write() {
                    *g = list;
                }
            }
        }
    }
}

/// Runs `agy.exe update` and refreshes the cached CLI version.
pub async fn run_agy_cli_update() -> Result<(String, Option<String>), String> {
    let cli =
        agy::resolve_cli_path().ok_or_else(|| "Antigravity CLI (agy.exe) not found".to_string())?;
    let out = run_agy_subcommand(&cli, &["update"], 90).await?;
    let mut new_ver = cached_cli_version();
    if let Ok(v_out) = run_agy_subcommand(&cli, &["--version"], 8).await {
        let v = v_out.lines().next().unwrap_or("").trim().to_string();
        if !v.is_empty() {
            if let Ok(mut g) = cached_cli_version_store().write() {
                *g = Some(v.clone());
            }
            new_ver = Some(v);
        }
    }
    Ok((out, new_ver))
}
