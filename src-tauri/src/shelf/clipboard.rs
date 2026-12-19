use super::*;

pub(super) static SUPPRESSED_CLIPBOARD_SEQ: AtomicU32 = AtomicU32::new(0);

pub(super) static SUPPRESS_CLIPBOARD_UNTIL_MS: AtomicU64 = AtomicU64::new(0);

pub(super) fn now_epoch_ms() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_millis() as u64)
        .unwrap_or(0)
}

pub fn begin_shelf_clipboard_write() {
    SUPPRESS_CLIPBOARD_UNTIL_MS.store(now_epoch_ms().saturating_add(1500), Ordering::Release);
}

pub fn finish_shelf_clipboard_write() {
    let seq = crate::system_tools::clipboard_sequence_number();
    SUPPRESSED_CLIPBOARD_SEQ.store(seq, Ordering::Release);
    SUPPRESS_CLIPBOARD_UNTIL_MS.store(now_epoch_ms().saturating_add(1200), Ordering::Release);
}

pub fn should_suppress_clipboard_capture(seq: u32) -> bool {
    let now = now_epoch_ms();
    if now <= SUPPRESS_CLIPBOARD_UNTIL_MS.load(Ordering::Acquire) {
        return true;
    }
    seq != 0 && SUPPRESSED_CLIPBOARD_SEQ.load(Ordering::Acquire) == seq
}

pub fn copy_shelf_item_to_clipboard(id: &str) -> Result<(), String> {
    let items = load_shelf_items();
    let Some(item) = items.into_iter().find(|i| i.id == id) else {
        return Err("Shelf item not found".to_string());
    };

    begin_shelf_clipboard_write();

    if item.kind == "text" {
        let text = item.text_content.unwrap_or(item.preview);
        let res = write_clipboard_text(&text);
        if res.is_ok() {
            finish_shelf_clipboard_write();
        }
        return res;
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
                        finish_shelf_clipboard_write();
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
                    finish_shelf_clipboard_write();
                    return Ok(());
                }
            }
        }
    }

    #[cfg(not(windows))]
    {
        if item.kind == "image" {
            if let Some(ref disk_path) = item.disk_path {
                if Path::new(disk_path).is_file() {
                    if let Ok(bytes) = fs::read(disk_path) {
                        use std::io::Write;
                        use std::process::Stdio;
                        let mime = item.mime_type.as_deref().unwrap_or("image/png");
                        let mut child = crate::agents::silent_std_command("wl-copy")
                            .args(["--type", mime])
                            .stdin(Stdio::piped())
                            .stdout(Stdio::null())
                            .stderr(Stdio::null())
                            .spawn()
                            .map_err(|e| format!("Failed copying image via wl-copy: {e}"))?;
                        if let Some(mut stdin) = child.stdin.take() {
                            let _ = stdin.write_all(&bytes);
                        }
                        let status = child
                            .wait()
                            .map_err(|e| format!("wl-copy wait failed: {e}"))?;
                        if status.success() {
                            finish_shelf_clipboard_write();
                            return Ok(());
                        }
                    }
                }
            }
        }
    }

    if let Some(ref text) = item.text_content {
        let res = write_clipboard_text(text);
        if res.is_ok() {
            finish_shelf_clipboard_write();
        }
        return res;
    }
    if let Some(ref disk_path) = item.disk_path {
        let res = write_clipboard_text(disk_path);
        if res.is_ok() {
            finish_shelf_clipboard_write();
        }
        return res;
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

    begin_shelf_clipboard_write();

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
                finish_shelf_clipboard_write();
                return Ok(file_paths.len());
            }
            return Err("Failed writing file drop list to clipboard".to_string());
        }
        #[cfg(not(windows))]
        {
            let joined = file_paths.join("\n");
            write_clipboard_text(&joined)?;
            finish_shelf_clipboard_write();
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
    finish_shelf_clipboard_write();
    Ok(texts.len())
}
