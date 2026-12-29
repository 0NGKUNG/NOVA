//! Native XDG Desktop Portal `org.freedesktop.portal.FileChooser.OpenFile` client.
//! Uses pure-Rust `zbus` with zero external CLI dialog dependencies (no `zenity`).

use futures_util::StreamExt;
use std::collections::HashMap;
use std::path::PathBuf;
use std::time::Duration;
use zbus::{OwnedVariant, Variant};

const PORTAL_BUS: &str = "org.freedesktop.portal.Desktop";
const PORTAL_PATH: &str = "/org/freedesktop/portal/desktop";
const FILE_CHOOSER_IFACE: &str = "org.freedesktop.portal.FileChooser";
const REQUEST_IFACE: &str = "org.freedesktop.portal.Request";

/// Losslessly decodes a `file://` URI (including spaces and UTF-8/Thai percent escapes) into a `PathBuf`.
pub fn percent_decode_file_uri(uri: &str) -> Option<PathBuf> {
    let trimmed = uri.trim();
    let raw_path = if let Some(rest) = trimmed.strip_prefix("file://localhost") {
        rest
    } else {
        trimmed.strip_prefix("file://")?
    };
    if raw_path.is_empty() || !raw_path.starts_with('/') {
        return None;
    }

    let bytes = raw_path.as_bytes();
    let mut out = Vec::with_capacity(bytes.len());
    let mut i = 0;
    while i < bytes.len() {
        if bytes[i] == b'%' && i + 2 < bytes.len() {
            if let (Some(hi), Some(lo)) = (hex_nibble(bytes[i + 1]), hex_nibble(bytes[i + 2])) {
                out.push((hi << 4) | lo);
                i += 3;
                continue;
            }
        }
        out.push(bytes[i]);
        i += 1;
    }

    #[cfg(unix)]
    {
        use std::ffi::OsString;
        use std::os::unix::ffi::OsStringExt;
        Some(PathBuf::from(OsString::from_vec(out)))
    }
    #[cfg(not(unix))]
    {
        String::from_utf8(out).ok().map(PathBuf::from)
    }
}

fn hex_nibble(b: u8) -> Option<u8> {
    match b {
        b'0'..=b'9' => Some(b - b'0'),
        b'a'..=b'f' => Some(b - b'a' + 10),
        b'A'..=b'F' => Some(b - b'A' + 10),
        _ => None,
    }
}

/// Opens the native XDG Desktop Portal file chooser filtered to supported wallpaper image formats.
/// Returns `Ok(None)` when the user cancels or dismisses the dialog.
pub async fn pick_wallpaper_file() -> Result<Option<PathBuf>, String> {
    let conn = zbus::Connection::session()
        .await
        .map_err(|e| format!("Session D-Bus unavailable: {e}"))?;
    let unique = conn
        .unique_name()
        .ok_or_else(|| "D-Bus connection missing unique name.".to_string())?;
    let sender = unique.as_str().trim_start_matches(':').replace('.', "_");
    let handle_token = format!("nova_wp_{}", uuid::Uuid::new_v4().simple());
    let request_path = format!("/org/freedesktop/portal/desktop/request/{sender}/{handle_token}");

    // Subscribe to Response BEFORE invoking OpenFile to eliminate the portal race condition.
    let req_proxy = zbus::Proxy::new(&conn, PORTAL_BUS, request_path.as_str(), REQUEST_IFACE)
        .await
        .map_err(|e| format!("Failed creating portal request proxy: {e}"))?;
    let mut responses = req_proxy
        .receive_signal("Response")
        .await
        .map_err(|e| format!("Failed subscribing to portal response: {e}"))?;

    let filters: Vec<(&str, Vec<(u32, &str)>)> = vec![(
        "Images",
        vec![
            (0u32, "*.png"),
            (0u32, "*.jpg"),
            (0u32, "*.jpeg"),
            (0u32, "*.webp"),
            (0u32, "*.bmp"),
        ],
    )];

    let mut options: HashMap<&str, Variant<'_>> = HashMap::new();
    options.insert("handle_token", Variant::from(handle_token.as_str()));
    options.insert("accept_label", Variant::from("Import"));
    options.insert("multiple", Variant::from(false));
    options.insert("filters", Variant::from(filters));

    conn.call_method(
        Some(PORTAL_BUS),
        PORTAL_PATH,
        Some(FILE_CHOOSER_IFACE),
        "OpenFile",
        &("", "Import Wallpaper", options),
    )
    .await
    .map_err(|e| format!("FileChooser.OpenFile failed: {e}"))?;

    let msg = tokio::time::timeout(Duration::from_secs(180), responses.next())
        .await
        .map_err(|_| "File chooser timed out.".to_string())?
        .ok_or_else(|| "File chooser closed unexpectedly.".to_string())?;

    let (code, results): (u32, HashMap<String, OwnedVariant>) = msg
        .body()
        .deserialize()
        .map_err(|e| format!("Failed parsing portal response: {e}"))?;

    if code != 0 {
        return Ok(None);
    }

    let Some(uris_var) = results.get("uris") else {
        return Ok(None);
    };
    let uris = Vec::<String>::try_from(uris_var.clone())
        .map_err(|e| format!("Failed reading selected URIs: {e}"))?;
    let Some(first) = uris.first() else {
        return Ok(None);
    };
    let decoded = percent_decode_file_uri(first)
        .ok_or_else(|| "Selected file URI is not a valid local file.".to_string())?;
    Ok(Some(decoded))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn decodes_spaces_parens_and_thai_utf8_file_uris() {
        assert_eq!(
            percent_decode_file_uri("file:///home/user/My%20Wallpapers/sky%20(1).png"),
            Some(PathBuf::from("/home/user/My Wallpapers/sky (1).png"))
        );
        // "ภาพ" in UTF-8 percent encoding: %E0%B8%A0%E0%B8%B2%E0%B8%9E
        assert_eq!(
            percent_decode_file_uri("file://localhost/home/user/%E0%B8%A0%E0%B8%B2%E0%B8%9E.jpg"),
            Some(PathBuf::from("/home/user/ภาพ.jpg"))
        );
        assert_eq!(percent_decode_file_uri("https://example.com/a.png"), None);
        assert_eq!(percent_decode_file_uri("file://relative/path.png"), None);
    }
}
