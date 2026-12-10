//! Shared Git plumbing helpers for checkpoint/rewind and isolated worktree modes.

use crate::agents::silent_std_command;
use std::fs;
use std::path::{Path, PathBuf};

/// Deletes a temporary `GIT_INDEX_FILE` when dropped.
pub(super) struct TempIndexGuard(pub(super) PathBuf);

impl Drop for TempIndexGuard {
    fn drop(&mut self) {
        let _ = fs::remove_file(&self.0);
    }
}

/// Returns the repository top-level directory containing `dir`, if any.
pub(super) fn find_git_repo_root(dir: &Path) -> Option<PathBuf> {
    if !dir.is_dir() {
        return None;
    }
    let out = silent_std_command("git")
        .arg("-C")
        .arg(dir)
        .args(["rev-parse", "--show-toplevel"])
        .output()
        .ok()?;
    if !out.status.success() {
        return None;
    }
    let root = String::from_utf8_lossy(&out.stdout).trim().to_string();
    if root.is_empty() {
        return None;
    }
    let pb = PathBuf::from(root);
    pb.is_dir().then_some(pb)
}

/// Resolves `git rev-parse --git-path <item>` to an absolute path.
pub(super) fn resolve_git_path(dir: &Path, item: &str) -> Option<PathBuf> {
    let out = silent_std_command("git")
        .arg("-C")
        .arg(dir)
        .args(["rev-parse", "--git-path", item])
        .output()
        .ok()
        .filter(|o| o.status.success())?;
    let rel = String::from_utf8_lossy(&out.stdout).trim().to_string();
    if rel.is_empty() {
        return None;
    }
    let pb = PathBuf::from(&rel);
    Some(if pb.is_absolute() { pb } else { dir.join(pb) })
}
