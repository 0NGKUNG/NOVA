use super::*;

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
pub(super) fn foreground_window_class_name() -> String {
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

/// Reads an image from the system clipboard and returns `(data_url, filename)`.
#[cfg(windows)]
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

#[cfg(not(windows))]
pub fn read_clipboard_image_data_url() -> Result<Option<(String, String)>, String> {
    let Ok(types_out) = silent_cmd("wl-paste").arg("--list-types").output() else {
        return Ok(None);
    };
    if !types_out.status.success() {
        return Ok(None);
    }
    let types_str = String::from_utf8_lossy(&types_out.stdout);
    let mime = if types_str.lines().any(|l| l.trim() == "image/png") {
        "image/png"
    } else if types_str.lines().any(|l| l.trim() == "image/jpeg") {
        "image/jpeg"
    } else {
        return Ok(None);
    };

    let Ok(img_out) = silent_cmd("wl-paste").args(["--type", mime]).output() else {
        return Ok(None);
    };
    if !img_out.status.success() || img_out.stdout.is_empty() || img_out.stdout.len() > 20 * 1024 * 1024 {
        return Ok(None);
    }
    let b64 = base64::engine::general_purpose::STANDARD.encode(&img_out.stdout);
    let ext = if mime == "image/jpeg" { "jpg" } else { "png" };
    Ok(Some((format!("data:{mime};base64,{b64}"), format!("clipboard.{ext}"))))
}

pub fn write_clipboard_text(text: &str) -> Result<(), String> {
    #[cfg(not(windows))]
    {
        use std::io::Write;
        use std::process::Stdio;
        if let Ok(mut child) = silent_cmd("wl-copy")
            .stdin(Stdio::piped())
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .spawn()
        {
            if let Some(mut stdin) = child.stdin.take() {
                let _ = stdin.write_all(text.as_bytes());
            }
            if let Ok(status) = child.wait() {
                if status.success() {
                    return Ok(());
                }
            }
        }
    }
    let mut cb = arboard::Clipboard::new().map_err(|e| e.to_string())?;
    cb.set_text(text.to_string()).map_err(|e| e.to_string())
}

pub fn read_clipboard_text() -> Result<Option<String>, String> {
    #[cfg(not(windows))]
    {
        if let Ok(out) = silent_cmd("wl-paste").args(["--no-newline", "--type", "text/plain"]).output() {
            if out.status.success() {
                let s = String::from_utf8_lossy(&out.stdout).to_string();
                if s.is_empty() {
                    return Ok(None);
                }
                return Ok(Some(s));
            }
            return Ok(None);
        }
    }
    let mut cb = arboard::Clipboard::new().map_err(|e| e.to_string())?;
    match cb.get_text() {
        Ok(text) => Ok(Some(text)),
        Err(arboard::Error::ContentNotAvailable) => Ok(None),
        Err(e) => Err(e.to_string()),
    }
}
