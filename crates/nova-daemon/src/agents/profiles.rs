//! Binary discovery helper shared by the AGY adapter on Linux.

use crate::fs_utils::user_home_dir;
use std::path::PathBuf;

/// Finds an executable in PATH or standard Antigravity / user bin directories.
pub fn resolve_where_binary(name: &str) -> Option<PathBuf> {
    let stem = name.strip_suffix(".exe").unwrap_or(name);
    let mut dirs: Vec<PathBuf> = std::env::var_os("PATH")
        .map(|raw| std::env::split_paths(&raw).collect())
        .unwrap_or_default();

    if let Some(home) = user_home_dir() {
        dirs.push(home.join(".local").join("bin"));
        dirs.push(home.join(".gemini").join("antigravity-cli").join("bin"));
    }
    dirs.push(PathBuf::from("/usr/local/bin"));
    dirs.push(PathBuf::from("/usr/bin"));

    for dir in dirs {
        for candidate in [stem, name] {
            let p = dir.join(candidate);
            if p.is_file() {
                return Some(p);
            }
        }
    }
    None
}
