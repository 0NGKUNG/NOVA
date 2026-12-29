//! Direct Hyprland Unix domain socket client (`.socket.sock` requests & `.socket2.sock` events).
//! Replaces `hyprctl` subprocess spawning across `nova-platform`, `nova-daemon`, and Quickshell.

use crate::compositor::{hyprctl_dispatch_args, HyprConfigMode};
use serde_json::Value;
use std::io::{Read, Write};
use std::os::unix::net::UnixStream;
use std::path::{Path, PathBuf};
use std::time::{Duration, SystemTime, UNIX_EPOCH};
use tokio::io::{AsyncBufReadExt, BufReader};

const IO_TIMEOUT: Duration = Duration::from_secs(3);

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct HyprEvent {
    pub name: String,
    pub data: String,
}

pub fn current_uid() -> Option<String> {
    let status = std::fs::read_to_string("/proc/self/status").ok()?;
    for line in status.lines() {
        if let Some(rest) = line.strip_prefix("Uid:") {
            return rest.split_whitespace().next().map(str::to_string);
        }
    }
    None
}

pub fn runtime_dir() -> Option<PathBuf> {
    std::env::var_os("XDG_RUNTIME_DIR")
        .filter(|v| !v.is_empty())
        .map(PathBuf::from)
        .or_else(|| current_uid().map(|u| PathBuf::from(format!("/run/user/{u}"))))
}

/// Discovers the newest live Hyprland instance signature directory containing `.socket.sock`.
pub fn discover_hyprland_signature(rt_dir: &Path) -> Option<String> {
    let hypr_dir = rt_dir.join("hypr");
    let entries = std::fs::read_dir(hypr_dir).ok()?;
    let mut best: Option<(String, SystemTime)> = None;
    for entry in entries.flatten() {
        let path = entry.path();
        if !path.is_dir() {
            continue;
        }
        let sock = path.join(".socket.sock");
        if !sock.exists() {
            continue;
        }
        let name = entry.file_name().to_string_lossy().to_string();
        let mtime = std::fs::metadata(&sock)
            .and_then(|m| m.modified())
            .unwrap_or(UNIX_EPOCH);
        let replace = match &best {
            None => true,
            Some((_, bm)) => mtime >= *bm,
        };
        if replace {
            best = Some((name, mtime));
        }
    }
    best.map(|(n, _)| n)
}

/// Prefers a valid `$HYPRLAND_INSTANCE_SIGNATURE`, else auto-discovers the newest live instance.
pub fn resolve_signature() -> Option<String> {
    let rt = runtime_dir()?;
    if let Ok(sig) = std::env::var("HYPRLAND_INSTANCE_SIGNATURE") {
        let clean = sig.trim();
        if !clean.is_empty() && rt.join("hypr").join(clean).join(".socket.sock").exists() {
            return Some(clean.to_string());
        }
    }
    discover_hyprland_signature(&rt)
}

pub fn socket_path() -> Option<PathBuf> {
    let rt = runtime_dir()?;
    let sig = resolve_signature()?;
    let p = rt.join("hypr").join(sig).join(".socket.sock");
    p.exists().then_some(p)
}

pub fn socket2_path() -> Option<PathBuf> {
    let rt = runtime_dir()?;
    let sig = resolve_signature()?;
    let p = rt.join("hypr").join(sig).join(".socket2.sock");
    p.exists().then_some(p)
}

pub fn is_safe_hypr_address(raw: &str) -> bool {
    let clean = raw.trim();
    clean
        .strip_prefix("0x")
        .is_some_and(|hex| !hex.is_empty() && hex.chars().all(|c| c.is_ascii_hexdigit()))
}

fn response_is_error(resp: &str) -> bool {
    let t = resp.trim();
    t.starts_with("Invalid")
        || t.starts_with("Unknown")
        || t.starts_with("err")
        || t.starts_with("Err")
        || t.starts_with("Config error")
        || t.starts_with("Failed")
        || t.starts_with("Window not found")
        || t.starts_with("Couldn't")
}

/// Sends a single raw request command to a Hyprland `.socket.sock` path (testable seam).
pub fn request_at(sock_path: &Path, cmd: &str) -> Result<String, String> {
    let mut stream = UnixStream::connect(sock_path).map_err(|e| {
        format!(
            "Failed connecting to Hyprland socket {}: {e}",
            sock_path.display()
        )
    })?;
    let _ = stream.set_read_timeout(Some(IO_TIMEOUT));
    let _ = stream.set_write_timeout(Some(IO_TIMEOUT));
    stream
        .write_all(cmd.as_bytes())
        .map_err(|e| format!("Failed writing to Hyprland socket: {e}"))?;
    let _ = stream.flush();
    let mut buf = Vec::with_capacity(4096);
    stream
        .read_to_end(&mut buf)
        .map_err(|e| format!("Failed reading from Hyprland socket: {e}"))?;
    Ok(String::from_utf8_lossy(&buf).to_string())
}

pub fn hypr_request(cmd: &str) -> Result<String, String> {
    let path =
        socket_path().ok_or_else(|| "Hyprland socket (.socket.sock) not found.".to_string())?;
    request_at(&path, cmd)
}

pub fn hypr_json(endpoint: &str) -> Result<Value, String> {
    let wire = format!("j/{}", endpoint.trim());
    let resp = hypr_request(&wire)?;
    serde_json::from_str(&resp)
        .map_err(|e| format!("Failed parsing Hyprland JSON for '{endpoint}': {e}"))
}

pub fn hypr_dispatch(lua_expr: &str, mode: HyprConfigMode) -> Result<String, String> {
    let argv = hyprctl_dispatch_args(lua_expr, mode);
    let wire = argv.join(" ");
    let resp = hypr_request(&wire)?;
    if response_is_error(&resp) {
        return Err(resp.trim().to_string());
    }
    Ok(resp.trim().to_string())
}

pub fn hypr_dispatch_raw(raw_dispatch: &str) -> Result<String, String> {
    let wire = format!("dispatch {}", raw_dispatch.trim());
    let resp = hypr_request(&wire)?;
    if response_is_error(&resp) {
        return Err(resp.trim().to_string());
    }
    Ok(resp.trim().to_string())
}

pub fn hypr_batch(cmds: &[&str]) -> Result<String, String> {
    let wire = format!("[[BATCH]]{}", cmds.join(";"));
    let resp = hypr_request(&wire)?;
    if response_is_error(&resp) {
        return Err(resp.trim().to_string());
    }
    Ok(resp.trim().to_string())
}

pub fn hypr_eval(lua: &str) -> Result<String, String> {
    let wire = format!("eval {lua}");
    let resp = hypr_request(&wire)?;
    if response_is_error(&resp) {
        return Err(resp.trim().to_string());
    }
    Ok(resp.trim().to_string())
}

pub fn hypr_keyword(key: &str, value: &str) -> Result<String, String> {
    let wire = format!("keyword {} {}", key.trim(), value.trim());
    let resp = hypr_request(&wire)?;
    if response_is_error(&resp) {
        return Err(resp.trim().to_string());
    }
    Ok(resp.trim().to_string())
}

pub fn hypr_switch_xkb_layout(device: &str, action: &str) -> Result<String, String> {
    let dev = device.trim();
    let act = action.trim();
    if dev.is_empty() || act.is_empty() {
        return Err("Device and action are required for switchxkblayout.".to_string());
    }
    if !dev
        .chars()
        .all(|c| c.is_ascii_alphanumeric() || matches!(c, '-' | '_' | '.' | ':' | '+'))
    {
        return Err("Invalid keyboard device name.".to_string());
    }
    if !matches!(act, "next" | "prev") && !act.chars().all(|c| c.is_ascii_digit()) {
        return Err("Invalid switchxkblayout action.".to_string());
    }
    let resp = hypr_request(&format!("switchxkblayout {dev} {act}"))?;
    if response_is_error(&resp) {
        return Err(resp.trim().to_string());
    }
    Ok(resp.trim().to_string())
}

pub fn hypr_reload() -> Result<String, String> {
    let resp = hypr_request("reload")?;
    if response_is_error(&resp) {
        return Err(resp.trim().to_string());
    }
    Ok(resp.trim().to_string())
}

pub fn hypr_cursor_pos() -> Result<(i64, i64), String> {
    let v = hypr_json("cursorpos")?;
    let x = v
        .get("x")
        .and_then(Value::as_i64)
        .or_else(|| v.get("x").and_then(Value::as_f64).map(|f| f.round() as i64))
        .ok_or_else(|| "Missing cursor x".to_string())?;
    let y = v
        .get("y")
        .and_then(Value::as_i64)
        .or_else(|| v.get("y").and_then(Value::as_f64).map(|f| f.round() as i64))
        .ok_or_else(|| "Missing cursor y".to_string())?;
    Ok((x, y))
}

/// Moves or closes a Hyprland window while preserving the current cursor position
/// without spawning `sh` or `hyprctl`.
pub fn hypr_move_or_close_preserving_cursor(
    action: &str,
    addr: &str,
    ws_id: Option<i64>,
    silent: bool,
    mode: HyprConfigMode,
) -> Result<String, String> {
    let clean_addr = addr.trim();
    if !is_safe_hypr_address(clean_addr) {
        return Err(format!("Invalid Hyprland window address: '{clean_addr}'"));
    }

    match action {
        "move_window" => {
            let id = ws_id.ok_or_else(|| "Missing workspace id for move_window".to_string())?;
            if !(1..=100).contains(&id) {
                return Err("Workspace id out of range".to_string());
            }
            if mode == HyprConfigMode::Lua {
                let silent_bool = if silent { "true" } else { "false" };
                let lua = format!(
                    "local p = hl.get_cursor_pos(); \
                     hl.dispatch(hl.dsp.window.move({{ workspace = {id}, silent = {silent_bool}, window = \"address:{clean_addr}\" }})); \
                     if p then local x, y = p.x or p[1], p.y or p[2]; \
                     if x and y then hl.dispatch(hl.dsp.cursor.move({{ x = math.floor(x), y = math.floor(y) }})) end end"
                );
                hypr_eval(&lua)
            } else {
                let disp = if silent {
                    "movetoworkspacesilent"
                } else {
                    "movetoworkspace"
                };
                let move_cmd = format!("dispatch {disp} {id},address:{clean_addr}");
                if let Ok((x, y)) = hypr_cursor_pos() {
                    let cur_cmd = format!("dispatch movecursor {x} {y}");
                    hypr_batch(&[&move_cmd, &cur_cmd])
                } else {
                    hypr_dispatch_raw(&format!("{disp} {id},address:{clean_addr}"))
                }
            }
        }
        "close_window" => {
            if mode == HyprConfigMode::Lua {
                let lua = format!(
                    "local p = hl.get_cursor_pos(); \
                     hl.dispatch(hl.dsp.window.close({{ window = \"address:{clean_addr}\" }})); \
                     if p then local x, y = p.x or p[1], p.y or p[2]; \
                     if x and y then hl.dispatch(hl.dsp.cursor.move({{ x = math.floor(x), y = math.floor(y) }})) end end"
                );
                hypr_eval(&lua)
            } else {
                let close_cmd = format!("dispatch closewindow address:{clean_addr}");
                if let Ok((x, y)) = hypr_cursor_pos() {
                    let cur_cmd = format!("dispatch movecursor {x} {y}");
                    hypr_batch(&[&close_cmd, &cur_cmd])
                } else {
                    hypr_dispatch_raw(&format!("closewindow address:{clean_addr}"))
                }
            }
        }
        other => Err(format!("Unsupported cursor-preserving action: '{other}'")),
    }
}

/// Parses a single `.socket2.sock` line formatted as `<event_name>>><data>`.
pub fn parse_socket2_line(line: &str) -> Option<HyprEvent> {
    let trimmed = line.trim_end_matches(['\r', '\n']);
    let (name, data) = trimmed.split_once(">>")?;
    let name_clean = name.trim();
    if name_clean.is_empty() {
        return None;
    }
    Some(HyprEvent {
        name: name_clean.to_string(),
        data: data.to_string(),
    })
}

/// Long-running listener for Hyprland `.socket2.sock` events with automatic reconnect.
pub async fn spawn_socket2_listener(tx: tokio::sync::broadcast::Sender<HyprEvent>) {
    loop {
        let Some(path) = socket2_path() else {
            tokio::time::sleep(Duration::from_secs(2)).await;
            continue;
        };
        let Ok(stream) = tokio::net::UnixStream::connect(&path).await else {
            tokio::time::sleep(Duration::from_secs(2)).await;
            continue;
        };
        let mut lines = BufReader::new(stream).lines();
        while let Ok(Some(line)) = lines.next_line().await {
            if let Some(ev) = parse_socket2_line(&line) {
                let _ = tx.send(ev);
            }
        }
        tokio::time::sleep(Duration::from_secs(2)).await;
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::os::unix::net::UnixListener;

    fn temp_sock_path(label: &str) -> PathBuf {
        let dir =
            std::env::temp_dir().join(format!("nova-hypr-sock-{}-{}", label, uuid::Uuid::new_v4()));
        std::fs::create_dir_all(&dir).unwrap();
        dir.join(".socket.sock")
    }

    #[test]
    fn request_at_sends_command_and_reads_json() {
        let path = temp_sock_path("json");
        let listener = UnixListener::bind(&path).unwrap();
        let handle = std::thread::spawn(move || {
            let (mut conn, _) = listener.accept().unwrap();
            conn.set_read_timeout(Some(Duration::from_secs(1))).unwrap();
            let mut buf = [0u8; 64];
            let n = conn.read(&mut buf).unwrap();
            assert_eq!(&buf[..n], b"j/monitors");
            conn.write_all(br#"[{"name":"eDP-1"}]"#).unwrap();
        });

        let resp = request_at(&path, "j/monitors").unwrap();
        handle.join().unwrap();
        let parsed: Value = serde_json::from_str(&resp).unwrap();
        assert_eq!(parsed[0]["name"], "eDP-1");
        let _ = std::fs::remove_dir_all(path.parent().unwrap());
    }

    #[test]
    fn batch_and_dispatch_wire_format_work_over_unix_socket() {
        let path = temp_sock_path("batch");
        let listener = UnixListener::bind(&path).unwrap();
        let handle = std::thread::spawn(move || {
            let (mut conn, _) = listener.accept().unwrap();
            let mut buf = [0u8; 128];
            let n = conn.read(&mut buf).unwrap();
            assert_eq!(&buf[..n], b"[[BATCH]]dispatch a;dispatch b");
            conn.write_all(b"ok").unwrap();
        });

        let resp = request_at(&path, "[[BATCH]]dispatch a;dispatch b").unwrap();
        handle.join().unwrap();
        assert_eq!(resp, "ok");
        assert!(!response_is_error(&resp));
        assert!(response_is_error("Invalid dispatcher"));
        let _ = std::fs::remove_dir_all(path.parent().unwrap());
    }

    #[test]
    fn parses_socket2_event_lines() {
        assert_eq!(
            parse_socket2_line("monitoradded>>HDMI-A-1\n"),
            Some(HyprEvent {
                name: "monitoradded".to_string(),
                data: "HDMI-A-1".to_string(),
            })
        );
        assert_eq!(
            parse_socket2_line("activelayout>>at-translated-set-2-keyboard,Thai\r\n"),
            Some(HyprEvent {
                name: "activelayout".to_string(),
                data: "at-translated-set-2-keyboard,Thai".to_string(),
            })
        );
        assert_eq!(parse_socket2_line("malformed-line"), None);
        assert_eq!(parse_socket2_line(">>missing-name"), None);
    }

    #[test]
    fn validates_hypr_addresses() {
        assert!(is_safe_hypr_address("0x55a1bc"));
        assert!(!is_safe_hypr_address("55a1bc"));
        assert!(!is_safe_hypr_address("0x"));
        assert!(!is_safe_hypr_address("0x123;rm -rf"));
    }
}
