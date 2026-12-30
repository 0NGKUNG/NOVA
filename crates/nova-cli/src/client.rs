//! Minimal loopback HTTP/1.1 client and Quickshell IPC helpers for `nova` CLI.

use nova_core::fs_utils::user_home_dir;
use serde_json::Value;
use std::io::{Read, Write};
use std::net::{SocketAddr, TcpStream};
use std::path::PathBuf;
use std::process::Command;
use std::time::Duration;

pub const DAEMON_PORT: u16 = 47920;

pub fn data_dir() -> Option<PathBuf> {
    if let Ok(xdg) = std::env::var("XDG_DATA_HOME") {
        let trimmed = xdg.trim();
        if !trimmed.is_empty() {
            return Some(PathBuf::from(trimmed).join("nova"));
        }
    }
    user_home_dir().map(|h| h.join(".local/share/nova"))
}

pub fn token_path() -> Option<PathBuf> {
    data_dir().map(|d| d.join("ipc.token"))
}

pub fn read_ipc_token() -> Result<String, String> {
    let path =
        token_path().ok_or_else(|| "Could not determine NOVA data directory.".to_string())?;
    let raw = std::fs::read_to_string(&path)
        .map_err(|e| format!("Failed reading IPC token {}: {e}", path.display()))?;
    let clean = raw.trim().to_string();
    if clean.is_empty() {
        return Err(format!("IPC token file {} is empty.", path.display()));
    }
    Ok(clean)
}

fn decode_chunked_body(raw: &[u8]) -> Result<Vec<u8>, String> {
    let mut out = Vec::new();
    let mut pos = 0usize;
    loop {
        let line_end = raw[pos..]
            .windows(2)
            .position(|w| w == b"\r\n")
            .ok_or_else(|| "Malformed chunked HTTP response.".to_string())?
            + pos;
        let size_line = std::str::from_utf8(&raw[pos..line_end])
            .map_err(|_| "Invalid UTF-8 in chunk size line.".to_string())?;
        let hex = size_line.split(';').next().unwrap_or("").trim();
        let size =
            usize::from_str_radix(hex, 16).map_err(|_| format!("Invalid chunk size '{hex}'."))?;
        pos = line_end + 2;
        if size == 0 {
            break;
        }
        if pos + size > raw.len() {
            return Err("Truncated chunked HTTP response body.".to_string());
        }
        out.extend_from_slice(&raw[pos..pos + size]);
        pos += size;
        if raw[pos..].starts_with(b"\r\n") {
            pos += 2;
        }
    }
    Ok(out)
}

pub(crate) fn parse_http_response(raw: &[u8]) -> Result<(u16, Value), String> {
    let header_end = raw
        .windows(4)
        .position(|w| w == b"\r\n\r\n")
        .ok_or_else(|| "Malformed HTTP response (missing header terminator).".to_string())?;
    let header_text = std::str::from_utf8(&raw[..header_end])
        .map_err(|_| "Invalid UTF-8 in HTTP response headers.".to_string())?;
    let mut lines = header_text.split("\r\n");
    let status_line = lines
        .next()
        .ok_or_else(|| "Missing HTTP status line.".to_string())?;
    let status = status_line
        .split_whitespace()
        .nth(1)
        .and_then(|s| s.parse::<u16>().ok())
        .ok_or_else(|| format!("Invalid HTTP status line: {status_line}"))?;

    let mut is_chunked = false;
    for line in lines {
        if let Some((k, v)) = line.split_once(':') {
            if k.trim().eq_ignore_ascii_case("transfer-encoding")
                && v.to_ascii_lowercase().contains("chunked")
            {
                is_chunked = true;
            }
        }
    }

    let body_raw = &raw[header_end + 4..];
    let body_bytes = if is_chunked {
        decode_chunked_body(body_raw)?
    } else {
        body_raw.to_vec()
    };

    let body_str = String::from_utf8_lossy(&body_bytes);
    let trimmed = body_str.trim();
    let val = if trimmed.is_empty() {
        Value::Null
    } else {
        serde_json::from_str(trimmed).unwrap_or_else(|_| Value::String(trimmed.to_string()))
    };
    Ok((status, val))
}

pub fn daemon_request(
    method: &str,
    path: &str,
    body: Option<&Value>,
    timeout_secs: u64,
) -> Result<(u16, Value), String> {
    let addr = SocketAddr::from(([127, 0, 0, 1], DAEMON_PORT));
    let timeout = Duration::from_secs(timeout_secs.max(1));
    let mut stream = TcpStream::connect_timeout(&addr, Duration::from_secs(3))
        .map_err(|e| format!("Could not connect to nova-daemon (127.0.0.1:{DAEMON_PORT}): {e}"))?;
    let _ = stream.set_read_timeout(Some(timeout));
    let _ = stream.set_write_timeout(Some(timeout));

    let payload_bytes = match body {
        Some(v) => serde_json::to_vec(v).map_err(|e| format!("JSON encode error: {e}"))?,
        None => Vec::new(),
    };

    let mut req = format!(
        "{method} {path} HTTP/1.1\r\nHost: 127.0.0.1:{DAEMON_PORT}\r\nConnection: close\r\n"
    );
    if path != "/api/health" {
        let tok = read_ipc_token()?;
        req.push_str(&format!("X-Nova-Token: {tok}\r\n"));
    }
    if !payload_bytes.is_empty() || method == "POST" {
        req.push_str("Content-Type: application/json\r\n");
        req.push_str(&format!("Content-Length: {}\r\n", payload_bytes.len()));
    }
    req.push_str("\r\n");

    stream
        .write_all(req.as_bytes())
        .map_err(|e| format!("HTTP write failed: {e}"))?;
    if !payload_bytes.is_empty() {
        stream
            .write_all(&payload_bytes)
            .map_err(|e| format!("HTTP body write failed: {e}"))?;
    }

    let mut raw = Vec::new();
    stream
        .read_to_end(&mut raw)
        .map_err(|e| format!("HTTP read failed: {e}"))?;
    parse_http_response(&raw)
}

pub fn qs_ipc(args: &[&str]) -> Result<String, String> {
    let out = Command::new("qs")
        .args(["-c", "nova", "ipc", "call", "island"])
        .args(args)
        .output()
        .map_err(|e| format!("Failed running qs IPC: {e}"))?;
    if !out.status.success() {
        let err = String::from_utf8_lossy(&out.stderr).trim().to_string();
        return Err(if err.is_empty() {
            format!("qs IPC exited with {}", out.status)
        } else {
            err
        });
    }
    Ok(String::from_utf8_lossy(&out.stdout).trim().to_string())
}

pub fn resolve_repo_dir() -> Option<PathBuf> {
    if let Ok(env_dir) = std::env::var("NOVA_REPO") {
        let p = PathBuf::from(env_dir.trim());
        if p.join("Makefile").is_file() {
            return Some(p);
        }
    }
    let cfg_base = std::env::var_os("XDG_CONFIG_HOME")
        .map(PathBuf::from)
        .or_else(|| user_home_dir().map(|h| h.join(".config")));
    if let Some(base) = cfg_base {
        if let Ok(target) = std::fs::canonicalize(base.join("quickshell/nova")) {
            if let Some(parent) = target.parent() {
                if parent.join("Makefile").is_file() {
                    return Some(parent.to_path_buf());
                }
            }
        }
    }
    if let Some(home) = user_home_dir() {
        let fallback = home.join("Projects/NOVA");
        if fallback.join("Makefile").is_file() {
            return Some(fallback);
        }
    }
    None
}

/// Parses `"X,Y,WxH"` or `"X,Y WxH"` into `(x, y, width, height)`.
pub fn parse_region_str(s: &str) -> Result<(i32, i32, i32, i32), String> {
    let trimmed = s.trim();
    let (pos_part, size_part) = if let Some((a, b)) = trimmed.split_once(' ') {
        (a.trim(), b.trim())
    } else if let Some((a, b)) = trimmed.rsplit_once(',') {
        (a.trim(), b.trim())
    } else {
        return Err(format!(
            "Invalid region '{trimmed}'. Use X,Y,WxH (e.g. 0,0,1280x720)."
        ));
    };
    let (xs, ys) = pos_part
        .split_once(',')
        .ok_or_else(|| format!("Invalid region origin in '{trimmed}'."))?;
    let (ws, hs) = size_part
        .split_once('x')
        .or_else(|| size_part.split_once('X'))
        .ok_or_else(|| format!("Invalid region size in '{trimmed}'."))?;
    let x = xs
        .trim()
        .parse::<i32>()
        .map_err(|_| format!("Invalid x coordinate in '{trimmed}'."))?;
    let y = ys
        .trim()
        .parse::<i32>()
        .map_err(|_| format!("Invalid y coordinate in '{trimmed}'."))?;
    let w = ws
        .trim()
        .parse::<i32>()
        .map_err(|_| format!("Invalid width in '{trimmed}'."))?;
    let h = hs
        .trim()
        .parse::<i32>()
        .map_err(|_| format!("Invalid height in '{trimmed}'."))?;
    if w <= 0 || h <= 0 {
        return Err("Region width and height must be positive.".to_string());
    }
    Ok((x, y, w, h))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_plain_and_chunked_http_responses() {
        let plain = b"HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: 11\r\n\r\n{\"ok\":true}";
        let (code, val) = parse_http_response(plain).unwrap();
        assert_eq!(code, 200);
        assert_eq!(val["ok"], true);

        let chunked = b"HTTP/1.1 201 Created\r\nTransfer-Encoding: chunked\r\n\r\n7\r\n{\"ok\":t\r\n4\r\nrue}\r\n0\r\n\r\n";
        let (code2, val2) = parse_http_response(chunked).unwrap();
        assert_eq!(code2, 201);
        assert_eq!(val2["ok"], true);
    }

    #[test]
    fn parses_region_strings_and_rejects_bad_inputs() {
        assert_eq!(parse_region_str("0,0,1280x720").unwrap(), (0, 0, 1280, 720));
        assert_eq!(
            parse_region_str("100,200 640x360").unwrap(),
            (100, 200, 640, 360)
        );
        assert_eq!(
            parse_region_str("-1920,0,1920x1080").unwrap(),
            (-1920, 0, 1920, 1080)
        );
        assert!(parse_region_str("0,0,0x100").is_err());
        assert!(parse_region_str("bad").is_err());
    }
}
