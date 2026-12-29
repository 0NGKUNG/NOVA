//! Pure-Rust Wayland client helpers for capture, virtual input, clipboard, and gamma control.

pub mod capture;
pub mod clipboard;
pub mod gamma;
pub mod input;

use serde::{Deserialize, Serialize};
use std::fs;
use std::os::unix::net::UnixStream;
use std::path::{Path, PathBuf};
use wayland_client::globals::{registry_queue_init, GlobalListContents};
use wayland_client::protocol::wl_registry;
use wayland_client::{Connection, Dispatch, QueueHandle};

#[derive(Debug, Clone, Default, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct WaylandCapabilities {
    pub screencopy: bool,
    pub virtual_pointer: bool,
    pub virtual_keyboard: bool,
    pub data_control: bool,
    pub gamma_control: bool,
}

fn current_uid_from_proc() -> Option<String> {
    let status = fs::read_to_string("/proc/self/status").ok()?;
    for line in status.lines() {
        if let Some(rest) = line.strip_prefix("Uid:") {
            return rest.split_whitespace().next().map(str::to_string);
        }
    }
    None
}

/// Scans `runtime_dir` for the newest live `wayland-*` socket (ignoring `*.lock`).
pub fn discover_wayland_socket(runtime_dir: &Path) -> Option<String> {
    let entries = fs::read_dir(runtime_dir).ok()?;
    let mut best: Option<(String, std::time::SystemTime)> = None;
    for entry in entries.flatten() {
        let name = entry.file_name().to_string_lossy().to_string();
        if !name.starts_with("wayland-") || name.ends_with(".lock") {
            continue;
        }
        let mtime = entry
            .metadata()
            .and_then(|m| m.modified())
            .unwrap_or(std::time::UNIX_EPOCH);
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

/// Resolves the active Wayland socket path, self-healing when `WAYLAND_DISPLAY` is missing.
pub fn resolve_wayland_socket_path() -> Result<PathBuf, String> {
    let runtime_dir = std::env::var_os("XDG_RUNTIME_DIR")
        .filter(|v| !v.is_empty())
        .map(PathBuf::from)
        .or_else(|| current_uid_from_proc().map(|u| PathBuf::from(format!("/run/user/{u}"))))
        .ok_or_else(|| "Could not determine XDG_RUNTIME_DIR for Wayland.".to_string())?;

    if let Some(disp) = std::env::var("WAYLAND_DISPLAY")
        .ok()
        .map(|s| s.trim().to_string())
        .filter(|s| !s.is_empty())
    {
        let p = Path::new(&disp);
        let candidate = if p.is_absolute() {
            p.to_path_buf()
        } else {
            runtime_dir.join(p)
        };
        if candidate.exists() {
            return Ok(candidate);
        }
    }

    let sock = discover_wayland_socket(&runtime_dir)
        .ok_or_else(|| format!("No Wayland socket found in {}.", runtime_dir.display()))?;
    Ok(runtime_dir.join(sock))
}

/// Connects to the active Wayland compositor via pure-Rust `wayland-backend`.
pub fn connect_wayland() -> Result<Connection, String> {
    let sock_path = resolve_wayland_socket_path()?;
    let stream = UnixStream::connect(&sock_path).map_err(|e| {
        format!(
            "Failed connecting to Wayland socket {}: {e}",
            sock_path.display()
        )
    })?;
    Connection::from_socket(stream)
        .map_err(|e| format!("Failed initializing Wayland connection: {e}"))
}

struct ProbeState;

impl Dispatch<wl_registry::WlRegistry, GlobalListContents> for ProbeState {
    fn event(
        _state: &mut Self,
        _proxy: &wl_registry::WlRegistry,
        _event: wl_registry::Event,
        _data: &GlobalListContents,
        _conn: &Connection,
        _qh: &QueueHandle<Self>,
    ) {
    }
}

/// Probes live Wayland globals without erroring or panicking on headless hosts.
pub fn probe_wayland_capabilities() -> WaylandCapabilities {
    let Ok(conn) = connect_wayland() else {
        return WaylandCapabilities::default();
    };
    let Ok((globals, _queue)) = registry_queue_init::<ProbeState>(&conn) else {
        return WaylandCapabilities::default();
    };
    let mut caps = WaylandCapabilities::default();
    globals.contents().with_list(|list| {
        for g in list {
            match g.interface.as_str() {
                "zwlr_screencopy_manager_v1" => caps.screencopy = true,
                "zwlr_virtual_pointer_manager_v1" => caps.virtual_pointer = true,
                "zwp_virtual_keyboard_manager_v1" => caps.virtual_keyboard = true,
                "zwlr_data_control_manager_v1" => caps.data_control = true,
                "zwlr_gamma_control_manager_v1" => caps.gamma_control = true,
                _ => {}
            }
        }
    });
    caps
}

pub(crate) fn create_shm_file(name: &str, size: usize) -> Result<fs::File, String> {
    let fd = match rustix::fs::memfd_create(name, rustix::fs::MemfdFlags::CLOEXEC) {
        Ok(fd) => fd,
        Err(_) => {
            // Fallback to an unlinked temp file in XDG_RUNTIME_DIR or /tmp
            let dir = std::env::var_os("XDG_RUNTIME_DIR")
                .filter(|v| !v.is_empty())
                .map(PathBuf::from)
                .unwrap_or_else(std::env::temp_dir);
            let path = dir.join(format!(
                ".{name}-{}-{}",
                std::process::id(),
                std::time::SystemTime::now()
                    .duration_since(std::time::UNIX_EPOCH)
                    .map(|d| d.as_nanos())
                    .unwrap_or(0)
            ));
            let file = fs::OpenOptions::new()
                .read(true)
                .write(true)
                .create_new(true)
                .open(&path)
                .map_err(|e| format!("Failed creating Wayland SHM fallback file: {e}"))?;
            let _ = fs::remove_file(&path);
            file.set_len(size as u64)
                .map_err(|e| format!("Failed sizing Wayland SHM file: {e}"))?;
            return Ok(file);
        }
    };
    let file = fs::File::from(fd);
    file.set_len(size as u64)
        .map_err(|e| format!("Failed sizing Wayland memfd: {e}"))?;
    Ok(file)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn discovers_wayland_socket_skipping_lock_files() {
        let dir = std::env::temp_dir().join(format!("nova-wl-test-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        fs::write(dir.join("wayland-1.lock"), b"").unwrap();
        fs::write(dir.join("wayland-2"), b"").unwrap();
        assert_eq!(discover_wayland_socket(&dir).as_deref(), Some("wayland-2"));
        let _ = fs::remove_dir_all(&dir);
    }
}
