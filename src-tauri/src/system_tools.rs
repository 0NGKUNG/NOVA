use crate::agy_hooks::nova_data_dir;
use crate::models::{ProcessAncestor, WorkspaceEntry};
use base64::Engine;
use std::collections::HashSet;
use std::path::{Path, PathBuf};
use std::process::Command;

fn silent_cmd(program: &str) -> Command {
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
        return Ok(());
    }
    #[cfg(not(windows))]
    {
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
    let _ = silent_cmd("taskkill")
        .args(["/PID", &pid.to_string(), "/T", "/F"])
        .output()
        .map_err(|e| format!("Failed to stop headless agent process: {e}"))?;
    Ok(())
}

fn detect_image_extension(mime_header: Option<&str>, bytes: &[u8]) -> &'static str {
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

fn sanitize_image_stem(name_hint: Option<&str>) -> String {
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
    } else if let Some(text) = text_content {
        if text.is_empty() || text.len() > MAX_TEXT_BYTES {
            return None;
        }
        text.as_bytes().to_vec()
    } else {
        return None;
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
        let path_str = p.to_string_lossy().trim_end_matches(['\\', '/']).to_string();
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
    let dir_buf = if workspace_path.trim().is_empty() {
        std::env::var_os("USERPROFILE")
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

    // Strict allowlist of permitted agent CLIs — never interpolate arbitrary executable names
    let cli_cmd = match agent_cli.trim() {
        "antigravity" => "antigravity",
        "claude" => "claude",
        "codex" => "codex",
        "gemini" => "gemini",
        "powershell" => "",
        other => return Err(format!("Unsupported agent CLI: {other}")),
    };

    let clean_prompt = initial_prompt
        .map(|p| p.trim())
        .filter(|p| !p.is_empty() && p.len() <= 8000);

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

/// Brings the terminal or IDE window owning an agent session to the foreground.
#[cfg(windows)]
pub fn focus_session_window(chain: &[ProcessAncestor], fallback_workspace: &str) -> Result<String, String> {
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
pub fn focus_session_window(_chain: &[ProcessAncestor], _fallback_workspace: &str) -> Result<String, String> {
    Ok("Window focus is supported on Windows".to_string())
}

/// Detects if the user's current foreground window covers the entire monitor (e.g., fullscreen video or game).
#[cfg(windows)]
pub fn is_foreground_fullscreen_on_monitor(
    target_monitor: Option<windows::Win32::Graphics::Gdi::HMONITOR>,
) -> bool {
    use windows::Win32::Foundation::RECT;
    use windows::Win32::Graphics::Gdi::{
        GetMonitorInfoW, MonitorFromWindow, MONITORINFO, MONITOR_DEFAULTTONEAREST,
    };
    use windows::Win32::UI::WindowsAndMessaging::{
        GetClassNameW, GetDesktopWindow, GetForegroundWindow, GetShellWindow, GetWindowLongW,
        GetWindowRect, GetWindowThreadProcessId, IsIconic, IsWindowVisible, GWL_EXSTYLE,
        GWL_STYLE, WS_CAPTION, WS_EX_NOACTIVATE, WS_EX_TOOLWINDOW, WS_EX_TRANSPARENT,
        WS_THICKFRAME,
    };

    unsafe {
        let fg = GetForegroundWindow();
        if fg.0.is_null() || fg == GetDesktopWindow() || fg == GetShellWindow() {
            return false;
        }
        if !IsWindowVisible(fg).as_bool() || IsIconic(fg).as_bool() {
            return false;
        }

        // Never treat NOVA's own overlay/hub windows as a fullscreen blocker.
        let mut fg_pid: u32 = 0;
        GetWindowThreadProcessId(fg, Some(&mut fg_pid));
        if fg_pid == std::process::id() {
            return false;
        }

        // Ignore click-through, toolwindow, and non-activating OS overlays.
        let ex_style = GetWindowLongW(fg, GWL_EXSTYLE) as u32;
        if ex_style & (WS_EX_TRANSPARENT.0 | WS_EX_TOOLWINDOW.0 | WS_EX_NOACTIVATE.0) != 0 {
            return false;
        }

        // Maximized browser and desktop windows carry caption/resizable styles.
        let style = GetWindowLongW(fg, GWL_STYLE) as u32;
        if style & (WS_CAPTION.0 | WS_THICKFRAME.0) != 0 {
            return false;
        }

        // Exclude Windows Desktop/Wallpaper hosts (`WorkerW`, `Progman`) and Shell/XAML flyouts
        // which report monitor-sized borderless rects whenever the user clicks the desktop or taskbar.
        let mut class_buf = [0u16; 128];
        let class_len = GetClassNameW(fg, &mut class_buf) as usize;
        if class_len > 0 {
            let class_name = String::from_utf16_lossy(&class_buf[..class_len]);
            if matches!(
                class_name.as_str(),
                "Progman"
                    | "WorkerW"
                    | "Shell_TrayWnd"
                    | "Shell_SecondaryTrayWnd"
                    | "Windows.UI.Core.CoreWindow"
                    | "XamlExplorerHostIslandWindow"
                    | "TopLevelWindowForOverflowXamlIsland"
                    | "MultitaskingViewFrame"
                    | "ForegroundStaging"
                    | "ApplicationFrameWindow"
                    | "ScreenClippingHost"
            ) {
                return false;
            }
        }

        let mut win_rect = RECT::default();
        if GetWindowRect(fg, &mut win_rect).is_err() {
            return false;
        }
        let mon = MonitorFromWindow(fg, MONITOR_DEFAULTTONEAREST);
        if let Some(expected_mon) = target_monitor {
            if !expected_mon.0.is_null() && mon != expected_mon {
                return false;
            }
        }
        let mut mi = MONITORINFO {
            cbSize: std::mem::size_of::<MONITORINFO>() as u32,
            ..Default::default()
        };
        if !GetMonitorInfoW(mon, &mut mi).as_bool() {
            return false;
        }
        let mr = mi.rcMonitor;
        win_rect.left <= mr.left
            && win_rect.top <= mr.top
            && win_rect.right >= mr.right
            && win_rect.bottom >= mr.bottom
    }
}

/// Captures the primary display as a PNG data URL (`data:image/png;base64,...`) for Workspace agent image attachments.
pub fn capture_screen_data_url() -> Result<String, String> {
    let temp_png = std::env::temp_dir().join(format!("nova-snip-{}.png", uuid::Uuid::new_v4()));
    let path_escaped = temp_png.to_string_lossy().replace('\'', "''");

    let ps_script = format!(
        "Add-Type -AssemblyName System.Windows.Forms,System.Drawing; \
         $b = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds; \
         $bmp = New-Object System.Drawing.Bitmap $b.Width, $b.Height; \
         $g = [System.Drawing.Graphics]::FromImage($bmp); \
         $g.CopyFromScreen($b.Location, [System.Drawing.Point]::Empty, $b.Size); \
         $bmp.Save('{path_escaped}', [System.Drawing.Imaging.ImageFormat]::Png); \
         $g.Dispose(); $bmp.Dispose();"
    );

    let out = silent_cmd("powershell")
        .args(["-NoProfile", "-Command", &ps_script])
        .output()
        .map_err(|e| format!("Screen capture failed: {e}"))?;

    if !out.status.success() {
        return Err(String::from_utf8_lossy(&out.stderr).trim().to_string());
    }

    let bytes = std::fs::read(&temp_png).map_err(|e| format!("Failed reading captured PNG: {e}"))?;
    let _ = std::fs::remove_file(&temp_png);
    let b64 = base64::engine::general_purpose::STANDARD.encode(&bytes);
    Ok(format!("data:image/png;base64,{b64}"))
}

pub fn is_snipping_overlay_class(class_name: &str) -> bool {
    let lower = class_name.trim().to_ascii_lowercase();
    lower == "screenclippinghost"
        || lower.contains("snipping")
        || lower.contains("screenclip")
}

#[cfg(windows)]
pub fn clipboard_sequence_number() -> u32 {
    unsafe { windows::Win32::System::DataExchange::GetClipboardSequenceNumber() }
}

#[cfg(not(windows))]
pub fn clipboard_sequence_number() -> u32 {
    0
}

#[cfg(windows)]
pub fn set_process_keep_awake(active: bool) {
    use windows::Win32::System::Power::{
        SetThreadExecutionState, ES_CONTINUOUS, ES_SYSTEM_REQUIRED,
    };
    unsafe {
        let flags = if active {
            ES_CONTINUOUS | ES_SYSTEM_REQUIRED
        } else {
            ES_CONTINUOUS
        };
        let _ = SetThreadExecutionState(flags);
    }
}

#[cfg(not(windows))]
pub fn set_process_keep_awake(_active: bool) {}

#[cfg(windows)]
fn foreground_window_class_name() -> String {
    use windows::Win32::UI::WindowsAndMessaging::{GetClassNameW, GetForegroundWindow};
    unsafe {
        let fg = GetForegroundWindow();
        if fg.0.is_null() {
            return String::new();
        }
        let mut buf = [0u16; 128];
        let len = GetClassNameW(fg, &mut buf) as usize;
        String::from_utf16_lossy(&buf[..len])
    }
}

/// Launches Windows interactive region snipping (`ms-screenclip:`) and waits for the captured
/// clipboard bitmap (or Escape cancellation). Falls back to full-screen capture if `ms-screenclip:`
/// cannot be launched. Returns `Ok(None)` when cancelled.
pub fn capture_vision_snip() -> Result<Option<(String, String, Option<String>)>, String> {
    #[cfg(windows)]
    {
        let before_seq = clipboard_sequence_number();
        let launch_ok = silent_cmd("explorer.exe").arg("ms-screenclip:").spawn().is_ok();
        if !launch_ok {
            let data_url = capture_screen_data_url()?;
            let saved = save_image_data_url_to_disk(&data_url, Some("vision-snip"))
                .map(|p| p.to_string_lossy().to_string());
            let name = format!("snip-{}.png", chrono::Local::now().format("%H%M%S"));
            return Ok(Some((data_url, name, saved)));
        }

        let started = std::time::Instant::now();
        let mut saw_clipper = false;
        let mut clipper_closed_since: Option<std::time::Instant> = None;

        while started.elapsed() < std::time::Duration::from_secs(35) {
            std::thread::sleep(std::time::Duration::from_millis(120));
            let cur_seq = clipboard_sequence_number();
            if cur_seq != before_seq {
                std::thread::sleep(std::time::Duration::from_millis(150));
                if let Ok(Some((data_url, _))) = read_clipboard_image_data_url() {
                    let saved = save_image_data_url_to_disk(&data_url, Some("vision-snip"))
                        .map(|p| p.to_string_lossy().to_string());
                    let name = format!("snip-{}.png", chrono::Local::now().format("%H%M%S"));
                    return Ok(Some((data_url, name, saved)));
                }
                // Clipboard changed to non-image before or during snip; re-anchor sequence.
            }

            let cls = foreground_window_class_name();
            if is_snipping_overlay_class(&cls) {
                saw_clipper = true;
                clipper_closed_since = None;
            } else if saw_clipper {
                let closed_at = clipper_closed_since.get_or_insert_with(std::time::Instant::now);
                if closed_at.elapsed() >= std::time::Duration::from_millis(900) {
                    // Check one last time in case clipboard flushed right as overlay closed.
                    if clipboard_sequence_number() != before_seq {
                        if let Ok(Some((data_url, _))) = read_clipboard_image_data_url() {
                            let saved = save_image_data_url_to_disk(&data_url, Some("vision-snip"))
                                .map(|p| p.to_string_lossy().to_string());
                            let name =
                                format!("snip-{}.png", chrono::Local::now().format("%H%M%S"));
                            return Ok(Some((data_url, name, saved)));
                        }
                    }
                    return Ok(None);
                }
            }
        }
        Ok(None)
    }
    #[cfg(not(windows))]
    {
        Ok(None)
    }
}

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
    Ok(())
}

/// Reads an image from the Windows Clipboard (either raw bitmap pixels or a copied Explorer image file)
/// and returns `(data_url, filename)` so `Ctrl+V` works even when copying image files from File Explorer.
pub fn read_clipboard_image_data_url() -> Result<Option<(String, String)>, String> {
    let temp_png = std::env::temp_dir().join(format!("nova-cb-{}.png", uuid::Uuid::new_v4()));
    let path_escaped = temp_png.to_string_lossy().replace('\'', "''");

    let ps_script = format!(
        "Add-Type -AssemblyName System.Windows.Forms,System.Drawing; \
         if ([System.Windows.Forms.Clipboard]::ContainsImage()) {{ \
             $img = [System.Windows.Forms.Clipboard]::GetImage(); \
             if ($null -ne $img) {{ \
                 $img.Save('{path_escaped}', [System.Drawing.Imaging.ImageFormat]::Png); \
                 $img.Dispose(); \
                 Write-Output 'BITMAP|clipboard.png'; \
             }} \
         }} elseif ([System.Windows.Forms.Clipboard]::ContainsFileDropList()) {{ \
             $files = [System.Windows.Forms.Clipboard]::GetFileDropList(); \
             foreach ($f in $files) {{ \
                 if ($f -match '\\.(png|jpg|jpeg|webp|gif|bmp)$') {{ \
                     Write-Output ('FILE|' + $f); \
                     break; \
                 }} \
             }} \
         }}"
    );

    let out = silent_cmd("powershell")
        .args(["-NoProfile", "-Sta", "-Command", &ps_script])
        .output()
        .map_err(|e| format!("Clipboard image check failed: {e}"))?;

    if !out.status.success() {
        let _ = std::fs::remove_file(&temp_png);
        return Ok(None);
    }

    let stdout = String::from_utf8_lossy(&out.stdout);
    let line = stdout.lines().map(str::trim).find(|l| !l.is_empty());
    let Some(line) = line else {
        let _ = std::fs::remove_file(&temp_png);
        return Ok(None);
    };

    if line.starts_with("BITMAP|") {
        let bytes = std::fs::read(&temp_png).map_err(|e| format!("Failed reading clipboard PNG: {e}"))?;
        let _ = std::fs::remove_file(&temp_png);
        if bytes.is_empty() || bytes.len() > 20 * 1024 * 1024 {
            return Ok(None);
        }
        let b64 = base64::engine::general_purpose::STANDARD.encode(&bytes);
        return Ok(Some((format!("data:image/png;base64,{b64}"), "clipboard.png".to_string())));
    }

    let _ = std::fs::remove_file(&temp_png);
    if let Some(file_path) = line.strip_prefix("FILE|") {
        let p = Path::new(file_path.trim());
        if !p.is_file() {
            return Ok(None);
        }
        let bytes = std::fs::read(p).map_err(|e| format!("Failed reading copied image file: {e}"))?;
        if bytes.is_empty() || bytes.len() > 20 * 1024 * 1024 {
            return Ok(None);
        }
        let ext = detect_image_extension(None, &bytes);
        let mime = match ext {
            "jpg" => "image/jpeg",
            "webp" => "image/webp",
            "gif" => "image/gif",
            "bmp" => "image/bmp",
            _ => "image/png",
        };
        let name = p
            .file_name()
            .map(|n| n.to_string_lossy().to_string())
            .unwrap_or_else(|| format!("clipboard.{ext}"));
        let b64 = base64::engine::general_purpose::STANDARD.encode(&bytes);
        return Ok(Some((format!("data:{mime};base64,{b64}"), name)));
    }

    Ok(None)
}

pub fn write_clipboard_text(text: &str) -> Result<(), String> {
    let mut cb = arboard::Clipboard::new().map_err(|e| e.to_string())?;
    cb.set_text(text.to_string()).map_err(|e| e.to_string())
}

pub fn read_clipboard_text() -> Result<Option<String>, String> {
    let mut cb = arboard::Clipboard::new().map_err(|e| e.to_string())?;
    match cb.get_text() {
        Ok(text) => Ok(Some(text)),
        Err(arboard::Error::ContentNotAvailable) => Ok(None),
        Err(e) => Err(e.to_string()),
    }
}

fn should_skip_workspace_dir(name: &str) -> bool {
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
    let mut cmd = tokio::process::Command::new("powershell.exe");
    #[cfg(windows)]
    {
        cmd.creation_flags(crate::agents::CREATE_NO_WINDOW);
    }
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

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn saves_text_and_binary_file_attachments_safely_with_sanitized_names() {
        assert_eq!(sanitize_attachment_filename("../../etc/passwd"), "passwd");
        assert_eq!(
            sanitize_attachment_filename(r"C:\Users\me\Desktop\my<bad>:doc.pdf"),
            "my_bad__doc.pdf"
        );
        assert_eq!(sanitize_attachment_filename("..."), "attachment.bin");

        let root = std::env::temp_dir().join(format!(
            "nova-att-test-{}",
            uuid::Uuid::new_v4().simple()
        ));
        let txt_path =
            save_file_attachment_to_dir(&root, "../notes/plan.md", Some("# Hello\nWorld"), None)
                .expect("text attachment should save");
        assert_eq!(txt_path.file_name().unwrap().to_str().unwrap(), "plan.md");
        assert_eq!(std::fs::read_to_string(&txt_path).unwrap(), "# Hello\nWorld");

        let bin_path = save_file_attachment_to_dir(
            &root,
            "spec.pdf",
            None,
            Some("data:application/pdf;base64,JVBERi0xLjQ="),
        )
        .expect("pdf base64 attachment should save");
        assert_eq!(bin_path.file_name().unwrap().to_str().unwrap(), "spec.pdf");
        assert_eq!(std::fs::read(&bin_path).unwrap(), b"%PDF-1.4");

        let parsed = parse_data_url_with_mime("data:application/pdf;base64,JVBERi0=")
            .expect("pdf data url should parse");
        assert_eq!(parsed.0, "application/pdf");

        let _ = std::fs::remove_dir_all(&root);
    }

    #[test]
    fn recognizes_snipping_overlay_classes_and_clipboard_seq_is_safe() {
        assert!(is_snipping_overlay_class("ScreenClippingHost"));
        assert!(is_snipping_overlay_class("SnippingToolWindow"));
        assert!(!is_snipping_overlay_class("Chrome_WidgetWin_1"));
        let _seq = clipboard_sequence_number();
    }
}
