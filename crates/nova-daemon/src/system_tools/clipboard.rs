use base64::Engine;

/// Reads PNG/JPEG image from the Wayland clipboard (`wl-paste`) as a `data:` URL + filename.
pub fn read_clipboard_image_data_url() -> Result<Option<(String, String)>, String> {
    let Ok(types_out) = crate::agents::silent_std_command("wl-paste")
        .arg("--list-types")
        .output()
    else {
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

    let Ok(img_out) = crate::agents::silent_std_command("wl-paste")
        .args(["--type", mime])
        .output()
    else {
        return Ok(None);
    };
    if !img_out.status.success()
        || img_out.stdout.is_empty()
        || img_out.stdout.len() > 20 * 1024 * 1024
    {
        return Ok(None);
    }
    let b64 = base64::engine::general_purpose::STANDARD.encode(&img_out.stdout);
    let ext = if mime == "image/jpeg" { "jpg" } else { "png" };
    Ok(Some((
        format!("data:{mime};base64,{b64}"),
        format!("clipboard.{ext}"),
    )))
}

/// Writes UTF-8 text to the Wayland clipboard (`wl-copy`), falling back to `arboard`.
pub fn write_clipboard_text(text: &str) -> Result<(), String> {
    use std::io::Write;
    use std::process::Stdio;
    if let Ok(mut child) = crate::agents::silent_std_command("wl-copy")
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
    let mut cb = arboard::Clipboard::new().map_err(|e| e.to_string())?;
    cb.set_text(text.to_string()).map_err(|e| e.to_string())
}

/// Reads plain UTF-8 text from the Wayland clipboard (`wl-paste`), falling back to `arboard`.
pub fn read_clipboard_text() -> Result<Option<String>, String> {
    if let Ok(out) = crate::agents::silent_std_command("wl-paste")
        .args(["--no-newline", "--type", "text/plain"])
        .output()
    {
        if out.status.success() {
            let s = String::from_utf8_lossy(&out.stdout).to_string();
            return Ok((!s.is_empty()).then_some(s));
        }
        return Ok(None);
    }
    let mut cb = arboard::Clipboard::new().map_err(|e| e.to_string())?;
    match cb.get_text() {
        Ok(text) => Ok(Some(text)),
        Err(arboard::Error::ContentNotAvailable) => Ok(None),
        Err(e) => Err(e.to_string()),
    }
}
