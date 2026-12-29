use super::*;

pub(super) fn silent_cmd(program: &str) -> Command {
    crate::agents::silent_std_command(program)
}

/// Safely opens strictly validated http:// or https:// URLs without invoking cmd.exe shell parsing.
pub fn open_url_or_path(target: &str) -> Result<(), String> {
    let trimmed = target.trim();
    let lower = trimmed.to_ascii_lowercase();
    if !(lower.starts_with("https://") || lower.starts_with("http://")) {
        return Err("Only http:// and https:// URLs are permitted".to_string());
    }
    if trimmed.len() > 2048
        || trimmed
            .chars()
            .any(|c| c.is_control() || matches!(c, ' ' | '"' | '\'' | '`' | '\r' | '\n'))
    {
        return Err("Rejected malformed or unsafe URL characters".to_string());
    }

    #[cfg(windows)]
    {
        silent_cmd("rundll32.exe")
            .args(["url.dll,FileProtocolHandler", trimmed])
            .spawn()
            .map_err(|e| format!("Failed to open URL: {e}"))?;
        Ok(())
    }
    #[cfg(not(windows))]
    {
        silent_cmd("xdg-open")
            .arg(trimmed)
            .stdin(std::process::Stdio::null())
            .stdout(std::process::Stdio::null())
            .stderr(std::process::Stdio::null())
            .spawn()
            .map_err(|e| format!("Failed to open URL: {e}"))?;
        Ok(())
    }
}

pub fn open_in_editor(
    file_path: &str,
    line: Option<u32>,
    preferred_editor: Option<&str>,
    workspace_path: Option<&str>,
) -> Result<String, String> {
    let trimmed = file_path.trim();
    if trimmed.is_empty() || trimmed.chars().any(|c| c.is_control()) {
        return Err("Invalid editor target path".to_string());
    }
    let path_obj = Path::new(trimmed);
    if !path_obj.exists() {
        return Err("Target file or workspace path does not exist".to_string());
    }

    let valid_ws = workspace_path
        .map(str::trim)
        .filter(|w| !w.is_empty() && !w.chars().any(|c| c.is_control()) && Path::new(w).is_dir());

    let goto_target = match line {
        Some(l) if path_obj.is_file() => format!("{trimmed}:{l}"),
        _ => trimmed.to_string(),
    };

    let build_editor_args = |ws: Option<&str>| -> Vec<String> {
        if path_obj.is_file() {
            if let Some(w) = ws {
                vec![
                    "--reuse-window".to_string(),
                    w.to_string(),
                    "--goto".to_string(),
                    goto_target.clone(),
                ]
            } else {
                vec![
                    "--reuse-window".to_string(),
                    "--goto".to_string(),
                    goto_target.clone(),
                ]
            }
        } else {
            vec!["--reuse-window".to_string(), trimmed.to_string()]
        }
    };

    if preferred_editor.unwrap_or("antigravity") == "antigravity" {
        if let Some(local) = std::env::var_os("LOCALAPPDATA") {
            let ide_cmd = PathBuf::from(local)
                .join("Programs")
                .join("Antigravity IDE")
                .join("bin")
                .join("antigravity-ide.cmd");
            if ide_cmd.is_file() {
                let prog = ide_cmd.to_string_lossy().to_string();
                let args = build_editor_args(valid_ws);
                if silent_cmd(&prog).args(&args).spawn().is_ok() {
                    return Ok(format!("Opened {goto_target} in Antigravity IDE"));
                }
            }
        }
    }

    let candidates: Vec<&str> = match preferred_editor {
        Some("antigravity") => vec![
            "antigravity-ide.cmd",
            "antigravity.cmd",
            "antigravity",
            "code.cmd",
            "code",
        ],
        Some("cursor") => vec!["cursor.cmd", "cursor", "code.cmd"],
        _ => vec![
            "antigravity-ide.cmd",
            "antigravity.cmd",
            "code.cmd",
            "cursor.cmd",
            "code",
        ],
    };

    let args = build_editor_args(valid_ws);
    for bin in candidates {
        if silent_cmd(bin).args(&args).spawn().is_ok() {
            return Ok(format!("Opened {goto_target} via {bin}"));
        }
    }

    Err("No supported code editor CLI (Antigravity IDE, VS Code, Cursor) found".to_string())
}

/// Terminates a headless child process tree strictly spawned and tracked by NOVA (`bg_pids`).
pub fn kill_owned_child_tree(pid: u32) -> Result<(), String> {
    if pid <= 4 || pid == std::process::id() {
        return Err("Invalid child PID".to_string());
    }
    #[cfg(windows)]
    {
        let _ = silent_cmd("taskkill")
            .args(["/PID", &pid.to_string(), "/T", "/F"])
            .output()
            .map_err(|e| format!("Failed to stop headless agent process: {e}"))?;
    }
    #[cfg(not(windows))]
    {
        let pid_str = pid.to_string();
        let _ = silent_cmd("pkill").args(["-TERM", "-P", &pid_str]).output();
        let _ = silent_cmd("kill").args(["-TERM", &pid_str]).output();
    }
    Ok(())
}

/// Normalizes active NOVA CLI session workspaces without scanning unrelated Desktop/GitHub folders.
pub fn discover_recent_workspaces(active_paths: &[String]) -> Vec<WorkspaceEntry> {
    let mut seen = HashSet::new();
    let mut out = Vec::new();

    for ap in active_paths {
        if crate::chat::is_chat_sandbox_path(ap) {
            continue;
        }
        let p = Path::new(ap);
        let Ok(is_dir) = std::fs::metadata(p).map(|m| m.is_dir()) else {
            continue;
        };
        if !is_dir {
            continue;
        }
        let path_str = p
            .to_string_lossy()
            .trim_end_matches(['\\', '/'])
            .to_string();
        if path_str.is_empty() {
            continue;
        }
        let key = path_str.to_ascii_lowercase();
        if seen.insert(key) {
            let name = p
                .file_name()
                .map(|n| n.to_string_lossy().to_string())
                .filter(|n| !n.is_empty())
                .unwrap_or_else(|| path_str.clone());
            out.push(WorkspaceEntry {
                name,
                path: path_str,
            });
        }
    }

    out
}

pub fn launch_workspace_session(
    workspace_path: &str,
    agent_cli: &str,
    initial_prompt: Option<&str>,
) -> Result<String, String> {
    #[cfg(windows)]
    let default_home = std::env::var_os("USERPROFILE");
    #[cfg(not(windows))]
    let default_home = std::env::var_os("HOME");

    let dir_buf = if workspace_path.trim().is_empty() {
        default_home
            .map(std::path::PathBuf::from)
            .or_else(|| std::env::current_dir().ok())
            .unwrap_or_else(|| std::path::PathBuf::from("."))
    } else {
        std::path::PathBuf::from(workspace_path.trim())
    };

    if !dir_buf.is_dir() {
        return Err("Workspace path must be an existing directory".to_string());
    }
    let dir = dir_buf.to_string_lossy().to_string();

    let clean_prompt = initial_prompt
        .map(|p| p.trim())
        .filter(|p| !p.is_empty() && p.len() <= 8000);

    #[cfg(not(windows))]
    {
        let cli_cmd = match agent_cli.trim() {
            "antigravity" => "antigravity",
            "claude" => "claude",
            "codex" => "codex",
            "gemini" => "gemini",
            "bash" => "bash",
            "sh" => "sh",
            "kitty" | "terminal" => "",
            other => return Err(format!("Unsupported agent CLI: {other}")),
        };

        let mut cmd = Command::new("kitty");
        cmd.arg("--directory").arg(&dir);
        if let Some(p) = clean_prompt {
            cmd.env("NOVA_INITIAL_PROMPT", p);
        }
        if !cli_cmd.is_empty() {
            if clean_prompt.is_some() {
                cmd.args([
                    "sh",
                    "-c",
                    "exec \"$1\" \"$NOVA_INITIAL_PROMPT\"",
                    "_",
                    cli_cmd,
                ]);
            } else {
                cmd.arg(cli_cmd);
            }
        }
        cmd.stdin(std::process::Stdio::null())
            .stdout(std::process::Stdio::null())
            .stderr(std::process::Stdio::null())
            .spawn()
            .map_err(|e| format!("Failed launching kitty terminal: {e}"))?;

        Ok(format!("Launched session in kitty ({dir})"))
    }

    #[cfg(windows)]
    {
        // Strict allowlist of permitted agent CLIs — never interpolate arbitrary executable names
        let cli_cmd = match agent_cli.trim() {
            "antigravity" => "antigravity",
            "claude" => "claude",
            "codex" => "codex",
            "gemini" => "gemini",
            "powershell" => "",
            other => return Err(format!("Unsupported agent CLI: {other}")),
        };

        // Pass initial prompt via environment variable so user text is NEVER parsed as PowerShell syntax
        let ps_command = if cli_cmd.is_empty() {
            "Write-Host 'NOVA Workspace Terminal Ready' -ForegroundColor Cyan".to_string()
        } else if clean_prompt.is_some() {
            format!("& '{cli_cmd}' $env:NOVA_INITIAL_PROMPT")
        } else {
            format!("& '{cli_cmd}'")
        };

        // Prefer Windows Terminal (`wt.exe`), fallback to standalone PowerShell
        let mut wt = silent_cmd("wt.exe");
        if let Some(p) = clean_prompt {
            wt.env("NOVA_INITIAL_PROMPT", p);
        }
        if wt
            .args([
                "-d",
                &dir,
                "powershell",
                "-NoProfile",
                "-NoExit",
                "-Command",
                &ps_command,
            ])
            .spawn()
            .is_ok()
        {
            return Ok(format!("Launched session in Windows Terminal ({dir})"));
        }

        let mut ps = Command::new("powershell");
        if let Some(p) = clean_prompt {
            ps.env("NOVA_INITIAL_PROMPT", p);
        }
        ps.current_dir(&dir)
            .args(["-NoProfile", "-NoExit", "-Command", &ps_command])
            .spawn()
            .map_err(|e| format!("Failed launching terminal: {e}"))?;

        Ok(format!("Launched session in PowerShell ({dir})"))
    }
}

/// Brings the terminal or IDE window owning an agent session to the foreground.
#[cfg(windows)]
pub fn focus_session_window(
    chain: &[ProcessAncestor],
    fallback_workspace: &str,
) -> Result<String, String> {
    use windows::Win32::Foundation::{BOOL, HWND, LPARAM};
    use windows::Win32::UI::WindowsAndMessaging::{
        EnumWindows, GetWindowThreadProcessId, IsWindowVisible, SetForegroundWindow, ShowWindow,
        SW_RESTORE,
    };

    let target_pids: Vec<u32> = chain
        .iter()
        .filter(|p| {
            let n = p.name.to_ascii_lowercase();
            !n.contains("nova-hook") && !n.contains("conhost") && !n.contains("cmd.exe")
        })
        .map(|p| p.pid)
        .collect();

    struct SearchCtx {
        pids: Vec<u32>,
        found: Option<HWND>,
    }

    unsafe extern "system" fn enum_cb(hwnd: HWND, lparam: LPARAM) -> BOOL {
        let ctx = &mut *(lparam.0 as *mut SearchCtx);
        if !IsWindowVisible(hwnd).as_bool() {
            return BOOL(1);
        }
        let mut win_pid: u32 = 0;
        GetWindowThreadProcessId(hwnd, Some(&mut win_pid));
        if ctx.pids.contains(&win_pid) {
            ctx.found = Some(hwnd);
            return BOOL(0);
        }
        BOOL(1)
    }

    let mut ctx = SearchCtx {
        pids: target_pids,
        found: None,
    };

    unsafe {
        let _ = EnumWindows(Some(enum_cb), LPARAM(&mut ctx as *mut SearchCtx as isize));
        if let Some(hwnd) = ctx.found {
            let _ = ShowWindow(hwnd, SW_RESTORE);
            let _ = SetForegroundWindow(hwnd);
            return Ok("Focused active session window".to_string());
        }
    }

    if !fallback_workspace.is_empty() {
        return open_in_editor(fallback_workspace, None, Some("antigravity"), None);
    }
    Err("Could not locate session window".to_string())
}

#[cfg(not(windows))]
pub fn focus_session_window(
    chain: &[ProcessAncestor],
    fallback_workspace: &str,
) -> Result<String, String> {
    let target_pids: std::collections::HashSet<u32> = chain
        .iter()
        .filter(|p| !p.name.to_ascii_lowercase().contains("nova-hook"))
        .map(|p| p.pid)
        .collect();

    if !target_pids.is_empty() {
        if let Ok(out) = silent_cmd("hyprctl").args(["clients", "-j"]).output() {
            if out.status.success() {
                if let Ok(clients) = serde_json::from_slice::<Vec<serde_json::Value>>(&out.stdout) {
                    for client in clients {
                        if let Some(pid) = client.get("pid").and_then(|v| v.as_u64()) {
                            let pid_u32 = pid as u32;
                            if target_pids.contains(&pid_u32) {
                                let _ = silent_cmd("hyprctl")
                                    .args(["dispatch", "focuswindow", &format!("pid:{pid_u32}")])
                                    .output();
                                return Ok("Focused active session window".to_string());
                            }
                        }
                    }
                }
            }
        }
    }

    if !fallback_workspace.trim().is_empty() {
        if let Ok(msg) = open_in_editor(fallback_workspace, None, Some("antigravity"), None) {
            return Ok(msg);
        }
    }
    Ok("No matching Hyprland window found".to_string())
}

#[allow(dead_code)] // Cross-platform helper retained for file-reveal actions
pub fn open_in_explorer(target_path: &str, select_file: bool) -> Result<(), String> {
    let trimmed = target_path.trim();
    if trimmed.is_empty() || trimmed.chars().any(|c| c.is_control()) {
        return Err("Invalid path".to_string());
    }
    let p = Path::new(trimmed);
    if !p.exists() {
        return Err("Path does not exist".to_string());
    }
    #[cfg(windows)]
    {
        if select_file && p.is_file() {
            silent_cmd("explorer.exe")
                .arg(format!("/select,{trimmed}"))
                .spawn()
                .map_err(|e| format!("Failed opening Explorer: {e}"))?;
        } else {
            let dir = if p.is_file() {
                p.parent().unwrap_or(p)
            } else {
                p
            };
            silent_cmd("explorer.exe")
                .arg(dir)
                .spawn()
                .map_err(|e| format!("Failed opening Explorer: {e}"))?;
        }
    }
    #[cfg(not(windows))]
    {
        let dir = if select_file && p.is_file() {
            p.parent().unwrap_or(p)
        } else {
            p
        };
        silent_cmd("xdg-open")
            .arg(dir)
            .stdin(std::process::Stdio::null())
            .stdout(std::process::Stdio::null())
            .stderr(std::process::Stdio::null())
            .spawn()
            .map_err(|e| format!("Failed opening file manager: {e}"))?;
    }
    Ok(())
}
