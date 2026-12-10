//! Helpers shared by CLI agent adapters: isolated NOVA profile directories and binary discovery.

use super::silent_std_command;
use crate::fs_utils::user_home_dir;
use std::path::PathBuf;

/// `~/.nova/profiles/<provider_dir>`.
pub fn profiles_root(provider_dir: &str) -> Result<PathBuf, String> {
    let home =
        user_home_dir().ok_or_else(|| "Could not determine user home directory.".to_string())?;
    Ok(home.join(".nova").join("profiles").join(provider_dir))
}

/// Profile ids are short lowercase slugs; `default` and the reserved NOVA default id are not user ids.
pub fn is_valid_profile_id(id: &str, reserved_default: &str) -> bool {
    !id.is_empty()
        && id != "default"
        && id != reserved_default
        && id.len() <= 40
        && id
            .bytes()
            .all(|b| b.is_ascii_lowercase() || b.is_ascii_digit() || b == b'-')
}

/// First existing file reported by `where.exe <name>`.
pub fn resolve_where_binary(name: &str) -> Option<PathBuf> {
    let out = silent_std_command("where.exe").arg(name).output().ok()?;
    if !out.status.success() {
        return None;
    }
    String::from_utf8_lossy(&out.stdout)
        .lines()
        .map(str::trim)
        .filter(|line| !line.is_empty())
        .map(PathBuf::from)
        .find(|p| p.is_file())
}
