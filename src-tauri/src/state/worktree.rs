//! Isolated Git Worktree Mode for parallel agent sessions on the same repository.
//!
//! Creates per-session worktrees under `<nova_data_dir>/worktrees/<repo>/<short-id>`,
//! diffs all committed + uncommitted + untracked edits against the worktree's base commit,
//! and supports applying patches, squash-committing, or discarding safely.

use super::{detect_git_branch_for_dir, AppCore};
use crate::agents::silent_std_command;
use crate::agy_hooks::nova_data_dir;
use crate::models::{SessionWorktreeInfo, WorktreeChangedFile, WorktreeDiffSummary};
use crate::system_tools::kill_owned_child_tree;
use serde_json::{json, Value};
use std::collections::HashMap;
use std::fs;
use std::io::Write;
use std::path::{Path, PathBuf};
use std::process::Stdio;

const MAX_WORKTREE_DIFF_BYTES: usize = 120_000;

struct TempIndexGuard(PathBuf);

impl Drop for TempIndexGuard {
    fn drop(&mut self) {
        let _ = fs::remove_file(&self.0);
    }
}

pub fn nova_worktrees_root() -> PathBuf {
    nova_data_dir().join("worktrees")
}

fn normalize_path_str(raw: &str) -> String {
    let trimmed = raw.trim();
    let stripped = trimmed
        .strip_prefix(r"\\?\")
        .or_else(|| trimmed.strip_prefix("//?/"))
        .unwrap_or(trimmed);
    let unified = stripped.replace('\\', "/").trim_end_matches('/').to_string();
    if cfg!(windows) {
        unified.to_lowercase()
    } else {
        unified
    }
}

fn canonical_or_raw_norm(p: &Path) -> String {
    let resolved = fs::canonicalize(p).unwrap_or_else(|_| p.to_path_buf());
    normalize_path_str(&resolved.to_string_lossy())
}

fn is_strictly_inside(candidate: &Path, root: &Path) -> bool {
    let cand = canonical_or_raw_norm(candidate);
    let base = canonical_or_raw_norm(root);
    if base.is_empty() || cand.is_empty() || cand == base {
        return false;
    }
    cand.starts_with(&format!("{base}/"))
}

pub fn is_nova_worktree_path(path: &str) -> bool {
    if path.trim().is_empty() {
        return false;
    }
    let root = nova_worktrees_root();
    let cand = normalize_path_str(path);
    let root_norm = normalize_path_str(&root.to_string_lossy());
    if !root_norm.is_empty() && (cand == root_norm || cand.starts_with(&format!("{root_norm}/")))
    {
        return true;
    }
    cand.contains("/nova/worktrees/")
}

pub fn sanitize_worktree_branch_name(raw: Option<&str>) -> String {
    if let Some(input) = raw.map(str::trim).filter(|s| !s.is_empty()) {
        let mut sanitized = String::with_capacity(input.len());
        let mut prev_sep = false;
        for ch in input.chars() {
            let valid = ch.is_ascii_alphanumeric() || matches!(ch, '.' | '_' | '-' | '/');
            if valid {
                if ch == '/' && prev_sep {
                    continue;
                }
                sanitized.push(ch);
                prev_sep = ch == '/';
            } else if !prev_sep {
                sanitized.push('-');
                prev_sep = true;
            }
        }
        let cleaned = sanitized
            .trim_matches(|c| c == '/' || c == '.' || c == '-')
            .to_string();
        if !cleaned.is_empty()
            && !cleaned.contains("..")
            && !cleaned.contains("@{")
            && !cleaned.ends_with(".lock")
        {
            return cleaned;
        }
    }
    let short_id = &uuid::Uuid::new_v4().simple().to_string()[..8];
    format!("nova/wt-{short_id}")
}

fn sanitize_repo_slug(repo_root: &Path) -> String {
    let raw = repo_root
        .file_name()
        .map(|n| n.to_string_lossy().to_string())
        .unwrap_or_else(|| "repo".to_string());
    let slug: String = raw
        .chars()
        .map(|c| {
            if c.is_ascii_alphanumeric() || matches!(c, '-' | '_') {
                c
            } else {
                '-'
            }
        })
        .collect();
    let trimmed = slug.trim_matches('-');
    if trimmed.is_empty() {
        "repo".to_string()
    } else {
        trimmed.chars().take(48).collect()
    }
}

fn find_git_repo_root(dir: &Path) -> Option<PathBuf> {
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
    let raw = String::from_utf8_lossy(&out.stdout).trim().to_string();
    if raw.is_empty() {
        return None;
    }
    let pb = PathBuf::from(raw);
    pb.is_dir().then_some(pb)
}

fn resolve_git_path(dir: &Path, item: &str) -> Option<PathBuf> {
    let out = silent_std_command("git")
        .arg("-C")
        .arg(dir)
        .args(["rev-parse", "--git-path", item])
        .output()
        .ok()?;
    if !out.status.success() {
        return None;
    }
    let rel = String::from_utf8_lossy(&out.stdout).trim().to_string();
    if rel.is_empty() {
        return None;
    }
    let pb = PathBuf::from(&rel);
    Some(if pb.is_absolute() { pb } else { dir.join(pb) })
}

fn truncate_utf8_bytes(s: &str, max_bytes: usize) -> (String, bool) {
    if s.len() <= max_bytes {
        return (s.to_string(), false);
    }
    let mut end = max_bytes;
    while end > 0 && !s.is_char_boundary(end) {
        end -= 1;
    }
    (s[..end].to_string(), true)
}

/// Captures a shadow Git tree of `wt_root` including tracked, staged, and untracked files
/// without mutating the worktree's real index.
pub(crate) fn write_worktree_shadow_tree(wt_root: &Path) -> Result<String, String> {
    let tmp_idx = std::env::temp_dir().join(format!("nova-wt-idx-{}", uuid::Uuid::new_v4()));
    let _guard = TempIndexGuard(tmp_idx.clone());

    let real_index = resolve_git_path(wt_root, "index");
    if let Some(idx_path) = real_index.filter(|p| p.is_file()) {
        let _ = fs::copy(idx_path, &tmp_idx);
    } else {
        let _ = silent_std_command("git")
            .arg("-C")
            .arg(wt_root)
            .env("GIT_INDEX_FILE", &tmp_idx)
            .args(["read-tree", "HEAD"])
            .output();
    }

    let add_out = silent_std_command("git")
        .arg("-C")
        .arg(wt_root)
        .env("GIT_INDEX_FILE", &tmp_idx)
        .args(["add", "-A"])
        .output()
        .map_err(|e| format!("Failed staging shadow worktree index: {e}"))?;
    if !add_out.status.success() {
        return Err(String::from_utf8_lossy(&add_out.stderr).trim().to_string());
    }

    let tree_out = silent_std_command("git")
        .arg("-C")
        .arg(wt_root)
        .env("GIT_INDEX_FILE", &tmp_idx)
        .args(["write-tree"])
        .output()
        .map_err(|e| format!("Failed writing shadow worktree tree: {e}"))?;
    if !tree_out.status.success() {
        return Err(String::from_utf8_lossy(&tree_out.stderr).trim().to_string());
    }

    let sha = String::from_utf8_lossy(&tree_out.stdout).trim().to_string();
    if sha.len() < 40 || !sha.chars().all(|c| c.is_ascii_hexdigit()) {
        return Err("Unexpected Git tree SHA output".into());
    }
    Ok(sha)
}

/// Creates a new isolated Git worktree inside `<base_root>/<repo>/<short-id>` on a fresh branch.
pub fn create_session_worktree_in(
    workspace_dir: &Path,
    branch_hint: Option<&str>,
    base_root: &Path,
) -> Result<SessionWorktreeInfo, String> {
    let repo_root = find_git_repo_root(workspace_dir)
        .ok_or_else(|| "Isolated Worktree Mode requires a Git repository.".to_string())?;

    let head_out = silent_std_command("git")
        .arg("-C")
        .arg(&repo_root)
        .args(["rev-parse", "HEAD"])
        .output()
        .map_err(|e| format!("Failed checking Git HEAD: {e}"))?;
    if !head_out.status.success() {
        return Err("Create an initial Git commit before using Worktree Mode.".to_string());
    }
    let base_commit = String::from_utf8_lossy(&head_out.stdout).trim().to_string();
    if base_commit.is_empty() {
        return Err("Create an initial Git commit before using Worktree Mode.".to_string());
    }

    let base_branch = silent_std_command("git")
        .arg("-C")
        .arg(&repo_root)
        .args(["rev-parse", "--abbrev-ref", "HEAD"])
        .output()
        .ok()
        .filter(|o| o.status.success())
        .map(|o| String::from_utf8_lossy(&o.stdout).trim().to_string())
        .filter(|b| !b.is_empty() && b != "HEAD");

    let rel_subdir = match (fs::canonicalize(workspace_dir), fs::canonicalize(&repo_root)) {
        (Ok(ws_canon), Ok(repo_canon)) => ws_canon
            .strip_prefix(&repo_canon)
            .ok()
            .filter(|rel| !rel.as_os_str().is_empty())
            .map(|rel| rel.to_path_buf()),
        _ => None,
    };

    let mut branch = sanitize_worktree_branch_name(branch_hint);
    let ref_check = silent_std_command("git")
        .arg("-C")
        .arg(&repo_root)
        .args(["show-ref", "--verify", "--quiet", &format!("refs/heads/{branch}")])
        .output();
    if ref_check.is_ok_and(|o| o.status.success()) {
        let suffix = &uuid::Uuid::new_v4().simple().to_string()[..4];
        branch = format!("{branch}-{suffix}");
    }

    let repo_slug = sanitize_repo_slug(&repo_root);
    let folder_id = &uuid::Uuid::new_v4().simple().to_string()[..8];
    let wt_root = base_root.join(repo_slug).join(folder_id);
    if let Some(parent) = wt_root.parent() {
        fs::create_dir_all(parent)
            .map_err(|e| format!("Failed preparing worktree directory: {e}"))?;
    }

    let add_out = silent_std_command("git")
        .arg("-C")
        .arg(&repo_root)
        .arg("worktree")
        .arg("add")
        .arg("-b")
        .arg(&branch)
        .arg(&wt_root)
        .arg("HEAD")
        .output()
        .map_err(|e| format!("Failed creating Git worktree: {e}"))?;
    if !add_out.status.success() {
        let stderr = String::from_utf8_lossy(&add_out.stderr).trim().to_string();
        return Err(if stderr.is_empty() {
            "Failed creating isolated Git worktree.".to_string()
        } else {
            format!("Failed creating isolated Git worktree: {stderr}")
        });
    }

    let effective_ws_path = match rel_subdir {
        Some(rel) => {
            let joined = wt_root.join(rel);
            if joined.is_dir() {
                joined
            } else {
                wt_root.clone()
            }
        }
        None => wt_root.clone(),
    };

    Ok(SessionWorktreeInfo {
        source_workspace_path: workspace_dir.to_string_lossy().to_string(),
        repo_root: repo_root.to_string_lossy().to_string(),
        worktree_path: effective_ws_path.to_string_lossy().to_string(),
        branch,
        base_branch,
        base_commit,
        status: "active".to_string(),
        created_at: chrono::Utc::now().to_rfc3339(),
    })
}

pub fn create_session_worktree(
    workspace_dir: &Path,
    branch_hint: Option<&str>,
) -> Result<SessionWorktreeInfo, String> {
    create_session_worktree_in(workspace_dir, branch_hint, &nova_worktrees_root())
}

fn count_non_empty_lines(out: &[u8]) -> usize {
    String::from_utf8_lossy(out)
        .lines()
        .filter(|l| !l.trim().is_empty())
        .count()
}

pub(crate) fn inspect_worktree_diff_for_info(
    conversation_id: &str,
    info: &SessionWorktreeInfo,
) -> Result<WorktreeDiffSummary, String> {
    let wt_dir = Path::new(&info.worktree_path);
    let wt_root = find_git_repo_root(wt_dir)
        .ok_or_else(|| "Worktree directory no longer exists on disk.".to_string())?;
    let shadow_tree = write_worktree_shadow_tree(&wt_root)?;

    let status_out = silent_std_command("git")
        .arg("-C")
        .arg(&wt_root)
        .args([
            "-c",
            "core.quotepath=false",
            "diff",
            "--name-status",
            &info.base_commit,
            &shadow_tree,
        ])
        .output()
        .map_err(|e| format!("Failed inspecting worktree status: {e}"))?;

    let numstat_out = silent_std_command("git")
        .arg("-C")
        .arg(&wt_root)
        .args([
            "-c",
            "core.quotepath=false",
            "diff",
            "--numstat",
            &info.base_commit,
            &shadow_tree,
        ])
        .output()
        .map_err(|e| format!("Failed inspecting worktree line stats: {e}"))?;

    let mut stats_by_path: HashMap<String, (usize, usize)> = HashMap::new();
    for line in String::from_utf8_lossy(&numstat_out.stdout).lines() {
        let mut parts = line.splitn(3, '\t');
        let (Some(a), Some(r), Some(p)) = (parts.next(), parts.next(), parts.next()) else {
            continue;
        };
        let added = a.trim().parse::<usize>().unwrap_or(0);
        let removed = r.trim().parse::<usize>().unwrap_or(0);
        stats_by_path.insert(p.trim().to_string(), (added, removed));
    }

    let mut files: Vec<WorktreeChangedFile> = Vec::new();
    for line in String::from_utf8_lossy(&status_out.stdout).lines() {
        let trimmed = line.trim();
        if trimmed.is_empty() {
            continue;
        }
        let cols: Vec<&str> = trimmed.split('\t').collect();
        if cols.len() < 2 {
            continue;
        }
        let code = cols[0].trim();
        let file_path = cols.last().copied().unwrap_or("").trim().to_string();
        if file_path.is_empty() {
            continue;
        }
        let status = if code.starts_with('A') {
            "added"
        } else if code.starts_with('D') {
            "deleted"
        } else if code.starts_with('R') {
            "renamed"
        } else {
            "modified"
        }
        .to_string();
        let (added_lines, removed_lines) = stats_by_path.get(&file_path).copied().unwrap_or((0, 0));
        files.push(WorktreeChangedFile {
            path: file_path,
            status,
            added_lines,
            removed_lines,
        });
    }

    let diff_out = silent_std_command("git")
        .arg("-C")
        .arg(&wt_root)
        .args([
            "-c",
            "core.quotepath=false",
            "diff",
            &info.base_commit,
            &shadow_tree,
        ])
        .output()
        .map_err(|e| format!("Failed generating worktree diff: {e}"))?;
    let raw_diff = String::from_utf8_lossy(&diff_out.stdout);
    let (unified_diff, truncated) = truncate_utf8_bytes(&raw_diff, MAX_WORKTREE_DIFF_BYTES);

    let commits_ahead = silent_std_command("git")
        .arg("-C")
        .arg(&wt_root)
        .args(["rev-list", "--count", &format!("{}..HEAD", info.base_commit)])
        .output()
        .ok()
        .filter(|o| o.status.success())
        .and_then(|o| String::from_utf8_lossy(&o.stdout).trim().parse::<usize>().ok())
        .unwrap_or(0);

    let dirty_files = silent_std_command("git")
        .arg("-C")
        .arg(&wt_root)
        .args(["-c", "core.quotepath=false", "status", "--porcelain"])
        .output()
        .ok()
        .filter(|o| o.status.success())
        .map(|o| count_non_empty_lines(&o.stdout))
        .unwrap_or(0);

    let main_workspace_dirty = silent_std_command("git")
        .arg("-C")
        .arg(&info.repo_root)
        .args(["-c", "core.quotepath=false", "status", "--porcelain"])
        .output()
        .ok()
        .filter(|o| o.status.success())
        .is_some_and(|o| count_non_empty_lines(&o.stdout) > 0);

    Ok(WorktreeDiffSummary {
        conversation_id: conversation_id.to_string(),
        branch: info.branch.clone(),
        base_branch: info.base_branch.clone(),
        source_workspace_path: info.source_workspace_path.clone(),
        worktree_path: info.worktree_path.clone(),
        status: info.status.clone(),
        commits_ahead,
        dirty_files,
        files,
        unified_diff,
        truncated,
        main_workspace_dirty,
    })
}

pub(crate) fn cleanup_worktree_dir(
    info: &SessionWorktreeInfo,
    allowed_root: &Path,
) -> Result<(), String> {
    let wt_path = Path::new(&info.worktree_path);
    let wt_root = find_git_repo_root(wt_path).unwrap_or_else(|| wt_path.to_path_buf());
    if !is_strictly_inside(&wt_root, allowed_root) {
        return Err("Refusing to delete worktree outside NOVA worktrees directory".to_string());
    }

    let repo_root = Path::new(&info.repo_root);
    if wt_root.exists() && repo_root.is_dir() {
        let rm_out = silent_std_command("git")
            .arg("-C")
            .arg(repo_root)
            .args(["worktree", "remove", "--force"])
            .arg(&wt_root)
            .output();
        if rm_out.is_err() || rm_out.as_ref().is_ok_and(|o| !o.status.success()) {
            let _ = fs::remove_dir_all(&wt_root);
        }
    } else if wt_root.exists() {
        fs::remove_dir_all(&wt_root)
            .map_err(|e| format!("Failed removing worktree directory: {e}"))?;
    }

    if repo_root.is_dir() {
        let _ = silent_std_command("git")
            .arg("-C")
            .arg(repo_root)
            .args(["worktree", "prune"])
            .output();
        if !info.branch.trim().is_empty() {
            let _ = silent_std_command("git")
                .arg("-C")
                .arg(repo_root)
                .args(["branch", "-D", &info.branch])
                .output();
        }
    }

    if let Some(repo_parent) = wt_root.parent() {
        if is_strictly_inside(repo_parent, allowed_root)
            && fs::read_dir(repo_parent).is_ok_and(|mut d| d.next().is_none())
        {
            let _ = fs::remove_dir(repo_parent);
        }
    }
    Ok(())
}

fn git_has_identity(dir: &Path) -> bool {
    let name_ok = silent_std_command("git")
        .arg("-C")
        .arg(dir)
        .args(["config", "user.name"])
        .output()
        .ok()
        .is_some_and(|o| o.status.success() && !String::from_utf8_lossy(&o.stdout).trim().is_empty());
    let email_ok = silent_std_command("git")
        .arg("-C")
        .arg(dir)
        .args(["config", "user.email"])
        .output()
        .ok()
        .is_some_and(|o| o.status.success() && !String::from_utf8_lossy(&o.stdout).trim().is_empty());
    name_ok && email_ok
}

fn git_commit_with_fallback(dir: &Path, message: &str) -> Result<(), String> {
    let mut cmd = silent_std_command("git");
    cmd.arg("-C").arg(dir);
    if !git_has_identity(dir) {
        cmd.args(["-c", "user.name=NOVA Worktree", "-c", "user.email=nova@local"]);
    }
    let out = cmd
        .args(["commit", "-m", message])
        .output()
        .map_err(|e| format!("Failed running git commit: {e}"))?;
    if !out.status.success() {
        let err = String::from_utf8_lossy(&out.stderr).trim().to_string();
        let stdout = String::from_utf8_lossy(&out.stdout).trim().to_string();
        return Err(if err.is_empty() { stdout } else { err });
    }
    Ok(())
}

pub(crate) fn merge_worktree_core(
    info: &SessionWorktreeInfo,
    mode: &str,
    commit_message: Option<&str>,
    cleanup: bool,
    allowed_root: &Path,
) -> Result<String, String> {
    if !matches!(mode, "apply" | "squash_commit") {
        return Err("Invalid merge mode (expected 'apply' or 'squash_commit')".into());
    }
    if info.status != "active" {
        return Err(format!("Worktree is already {}", info.status));
    }

    let wt_dir = Path::new(&info.worktree_path);
    let wt_root = find_git_repo_root(wt_dir)
        .ok_or_else(|| "Worktree directory no longer exists on disk.".to_string())?;
    let repo_root = Path::new(&info.repo_root);
    if !repo_root.is_dir() {
        return Err("Source repository directory no longer exists on disk.".to_string());
    }

    let summary_msg: String;
    if mode == "apply" {
        let shadow_tree = write_worktree_shadow_tree(&wt_root)?;
        let patch_out = silent_std_command("git")
            .arg("-C")
            .arg(&wt_root)
            .args(["diff", "--binary", &info.base_commit, &shadow_tree])
            .output()
            .map_err(|e| format!("Failed building worktree patch: {e}"))?;
        if !patch_out.status.success() {
            return Err(String::from_utf8_lossy(&patch_out.stderr).trim().to_string());
        }
        if patch_out.stdout.is_empty() {
            summary_msg = format!("No file changes in worktree {}.", info.branch);
        } else {
            let mut apply_child = silent_std_command("git")
                .arg("-C")
                .arg(repo_root)
                .args(["apply", "--3way", "--whitespace=nowarn", "-"])
                .stdin(Stdio::piped())
                .stdout(Stdio::piped())
                .stderr(Stdio::piped())
                .spawn()
                .map_err(|e| format!("Failed launching git apply: {e}"))?;
            if let Some(mut stdin) = apply_child.stdin.take() {
                stdin
                    .write_all(&patch_out.stdout)
                    .map_err(|e| format!("Failed writing patch to git apply: {e}"))?;
            }
            let apply_out = apply_child
                .wait_with_output()
                .map_err(|e| format!("Failed waiting for git apply: {e}"))?;
            if !apply_out.status.success() {
                let err = String::from_utf8_lossy(&apply_out.stderr).trim().to_string();
                return Err(format!(
                    "Could not cleanly apply worktree patch (worktree preserved): {err}"
                ));
            }
            summary_msg = format!("Applied changes from {} to main workspace.", info.branch);
        }
    } else {
        let main_dirty = silent_std_command("git")
            .arg("-C")
            .arg(repo_root)
            .args(["-c", "core.quotepath=false", "status", "--porcelain"])
            .output()
            .map_err(|e| format!("Failed checking main workspace status: {e}"))?;
        if count_non_empty_lines(&main_dirty.stdout) > 0 {
            return Err(
                "Main workspace has uncommitted changes. Use Apply to Working Tree or commit/stash main changes first."
                    .into(),
            );
        }

        let wt_dirty = silent_std_command("git")
            .arg("-C")
            .arg(&wt_root)
            .args(["-c", "core.quotepath=false", "status", "--porcelain"])
            .output()
            .map_err(|e| format!("Failed checking worktree status: {e}"))?;
        if count_non_empty_lines(&wt_dirty.stdout) > 0 {
            let add_wt = silent_std_command("git")
                .arg("-C")
                .arg(&wt_root)
                .args(["add", "-A"])
                .output()
                .map_err(|e| format!("Failed staging worktree changes: {e}"))?;
            if !add_wt.status.success() {
                return Err(String::from_utf8_lossy(&add_wt.stderr).trim().to_string());
            }
            git_commit_with_fallback(
                &wt_root,
                &format!("WIP snapshot before merge ({})", info.branch),
            )?;
        }

        let merge_out = silent_std_command("git")
            .arg("-C")
            .arg(repo_root)
            .args(["merge", "--squash", &info.branch])
            .output()
            .map_err(|e| format!("Failed running git merge --squash: {e}"))?;
        if !merge_out.status.success() {
            let _ = silent_std_command("git")
                .arg("-C")
                .arg(repo_root)
                .args(["reset", "--merge"])
                .output();
            let err = String::from_utf8_lossy(&merge_out.stderr).trim().to_string();
            let out_s = String::from_utf8_lossy(&merge_out.stdout).trim().to_string();
            let detail = if err.is_empty() { out_s } else { err };
            return Err(format!(
                "Squash merge hit conflicts (worktree preserved): {detail}"
            ));
        }

        let has_staged = silent_std_command("git")
            .arg("-C")
            .arg(repo_root)
            .args(["diff", "--cached", "--quiet"])
            .output()
            .is_ok_and(|o| !o.status.success());
        if has_staged {
            let msg = commit_message
                .map(str::trim)
                .filter(|s| !s.is_empty())
                .map(str::to_string)
                .unwrap_or_else(|| format!("nova: squash worktree {}", info.branch));
            git_commit_with_fallback(repo_root, &msg)?;
            summary_msg = format!("Squash-committed {} onto main workspace.", info.branch);
        } else {
            summary_msg = format!("No file changes in worktree {}.", info.branch);
        }
    }

    if cleanup {
        cleanup_worktree_dir(info, allowed_root)?;
    }

    Ok(summary_msg)
}

impl AppCore {
    pub fn inspect_session_worktree_diff(
        &self,
        conversation_id: &str,
    ) -> Result<WorktreeDiffSummary, String> {
        let cid = conversation_id.trim();
        let (canonical_cid, info) = {
            let g = self.inner.lock().unwrap();
            let sess = g
                .sessions
                .iter()
                .find(|s| s.conversation_id == cid || s.cli_conversation_id.as_deref() == Some(cid))
                .ok_or_else(|| "Session not found".to_string())?;
            let wt = sess
                .worktree
                .clone()
                .ok_or_else(|| "Session does not have an isolated worktree".to_string())?;
            (sess.conversation_id.clone(), wt)
        };
        inspect_worktree_diff_for_info(&canonical_cid, &info)
    }

    pub fn merge_session_worktree(
        &self,
        conversation_id: &str,
        mode: &str,
        commit_message: Option<&str>,
        cleanup: bool,
    ) -> Result<Value, String> {
        let cid = conversation_id.trim();
        let (canonical_cid, info, worker_pid) = {
            let mut g = self.inner.lock().unwrap();
            let pos = g
                .sessions
                .iter()
                .position(|s| {
                    s.conversation_id == cid || s.cli_conversation_id.as_deref() == Some(cid)
                })
                .ok_or_else(|| "Session not found".to_string())?;
            let sess = &g.sessions[pos];
            if sess.bg_running || sess.status == "active" || sess.status == "waiting_approval" {
                return Err("Stop the running agent turn before merging its worktree.".into());
            }
            let wt = sess
                .worktree
                .clone()
                .ok_or_else(|| "Session does not have an isolated worktree".to_string())?;
            let canonical = sess.conversation_id.clone();
            let mut pid = None;
            if cleanup {
                pid = g
                    .warm_workers
                    .remove(&canonical)
                    .map(|w| w.pid)
                    .or_else(|| g.acp_workers.remove(&canonical).map(|w| w.client.pid()));
                g.bg_pids.remove(&canonical);
            }
            (canonical, wt, pid)
        };

        if let Some(p) = worker_pid {
            let _ = kill_owned_child_tree(p);
        }

        let message = merge_worktree_core(
            &info,
            mode,
            commit_message,
            cleanup,
            &nova_worktrees_root(),
        )?;

        {
            let mut g = self.inner.lock().unwrap();
            if let Some(sess) = g
                .sessions
                .iter_mut()
                .find(|s| s.conversation_id == canonical_cid)
            {
                if let Some(ref mut wt) = sess.worktree {
                    wt.status = "merged".to_string();
                }
                if cleanup {
                    sess.workspace_path = info.source_workspace_path.clone();
                    sess.git_branch = detect_git_branch_for_dir(&info.source_workspace_path);
                }
                sess.updated_at = chrono::Utc::now().to_rfc3339();
            }
        }

        self.persist();
        self.broadcast_snapshot(Some("approved"));

        Ok(json!({
            "ok": true,
            "mode": mode,
            "branch": info.branch,
            "cleanedUp": cleanup,
            "message": message
        }))
    }

    pub fn discard_session_worktree(&self, conversation_id: &str) -> Result<Value, String> {
        let cid = conversation_id.trim();
        let _ = self.stop_agent_session(cid);

        let (canonical_cid, info, worker_pid) = {
            let mut g = self.inner.lock().unwrap();
            let sess = g
                .sessions
                .iter()
                .find(|s| s.conversation_id == cid || s.cli_conversation_id.as_deref() == Some(cid))
                .ok_or_else(|| "Session not found".to_string())?;
            let canonical = sess.conversation_id.clone();
            let wt = sess
                .worktree
                .clone()
                .ok_or_else(|| "Session does not have an isolated worktree".to_string())?;
            let pid = g
                .warm_workers
                .remove(&canonical)
                .map(|w| w.pid)
                .or_else(|| g.acp_workers.remove(&canonical).map(|w| w.client.pid()))
                .or_else(|| g.bg_pids.remove(&canonical));
            (canonical, wt, pid)
        };

        if let Some(p) = worker_pid {
            let _ = kill_owned_child_tree(p);
        }

        cleanup_worktree_dir(&info, &nova_worktrees_root())?;

        {
            let mut g = self.inner.lock().unwrap();
            if let Some(sess) = g
                .sessions
                .iter_mut()
                .find(|s| s.conversation_id == canonical_cid)
            {
                if let Some(ref mut wt) = sess.worktree {
                    wt.status = "discarded".to_string();
                }
                sess.workspace_path = info.source_workspace_path.clone();
                sess.git_branch = detect_git_branch_for_dir(&info.source_workspace_path);
                sess.updated_at = chrono::Utc::now().to_rfc3339();
            }
        }

        self.persist();
        self.broadcast_snapshot(Some("step"));

        Ok(json!({
            "ok": true,
            "branch": info.branch,
            "message": format!("Discarded worktree {}", info.branch)
        }))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn run_git(dir: &Path, args: &[&str]) -> String {
        let out = silent_std_command("git")
            .arg("-C")
            .arg(dir)
            .args(args)
            .output()
            .expect("git command");
        assert!(
            out.status.success(),
            "git {:?} failed: {}",
            args,
            String::from_utf8_lossy(&out.stderr)
        );
        String::from_utf8_lossy(&out.stdout).trim().to_string()
    }

    fn init_temp_git_repo(name: &str) -> PathBuf {
        let root = std::env::temp_dir().join(format!(
            "nova-wt-test-{name}-{}",
            uuid::Uuid::new_v4().simple()
        ));
        fs::create_dir_all(&root).unwrap();
        run_git(&root, &["init", "-b", "main"]);
        run_git(&root, &["config", "user.name", "Test User"]);
        run_git(&root, &["config", "user.email", "test@example.com"]);
        fs::write(root.join("README.md"), "hello\n").unwrap();
        run_git(&root, &["add", "README.md"]);
        run_git(&root, &["commit", "-m", "initial commit"]);
        root
    }

    #[test]
    fn create_and_diff_session_worktree_isolates_edits_from_main_repo() {
        let repo = init_temp_git_repo("isolate");
        let wt_base = repo.parent().unwrap().join(format!(
            "nova-wt-base-{}",
            uuid::Uuid::new_v4().simple()
        ));
        fs::create_dir_all(&wt_base).unwrap();

        let wt1 = create_session_worktree_in(&repo, Some("feat/agent one"), &wt_base).unwrap();
        let wt2 = create_session_worktree_in(&repo, Some("feat/agent one"), &wt_base).unwrap();
        assert_ne!(wt1.worktree_path, wt2.worktree_path);
        assert_ne!(wt1.branch, wt2.branch);
        assert!(wt1.branch.starts_with("feat/agent-one"));

        assert_eq!(
            detect_git_branch_for_dir(&wt1.worktree_path).as_deref(),
            Some(wt1.branch.as_str())
        );

        let wt1_path = Path::new(&wt1.worktree_path);
        fs::write(wt1_path.join("README.md"), "hello\nfrom wt1\n").unwrap();
        fs::write(wt1_path.join("new_file.txt"), "brand new\n").unwrap();

        assert_eq!(fs::read_to_string(repo.join("README.md")).unwrap(), "hello\n");
        assert!(!repo.join("new_file.txt").exists());

        let diff = inspect_worktree_diff_for_info("conv-1", &wt1).unwrap();
        assert_eq!(diff.files.len(), 2);
        assert!(diff.files.iter().any(|f| f.path == "README.md" && f.status == "modified"));
        assert!(diff.files.iter().any(|f| f.path == "new_file.txt" && f.status == "added"));
        assert!(diff.unified_diff.contains("from wt1"));
        assert!(diff.unified_diff.contains("brand new"));

        cleanup_worktree_dir(&wt1, &wt_base).unwrap();
        cleanup_worktree_dir(&wt2, &wt_base).unwrap();
        let _ = fs::remove_dir_all(&wt_base);
        let _ = fs::remove_dir_all(&repo);
    }

    #[test]
    fn merge_apply_squash_and_discard_worktree_lifecycle() {
        let repo = init_temp_git_repo("lifecycle");
        let wt_base = repo.parent().unwrap().join(format!(
            "nova-wt-life-{}",
            uuid::Uuid::new_v4().simple()
        ));
        fs::create_dir_all(&wt_base).unwrap();

        // 1. Apply mode brings edits back into main working tree and cleans worktree
        let wt_apply = create_session_worktree_in(&repo, Some("wt-apply"), &wt_base).unwrap();
        fs::write(Path::new(&wt_apply.worktree_path).join("applied.txt"), "applied line\n").unwrap();
        merge_worktree_core(&wt_apply, "apply", None, true, &wt_base).unwrap();
        assert_eq!(
            fs::read_to_string(repo.join("applied.txt"))
                .unwrap()
                .replace("\r\n", "\n"),
            "applied line\n"
        );
        assert!(!Path::new(&wt_apply.worktree_path).exists());

        // Reset applied.txt (and index entry created by --3way) so main working tree is clean for squash_commit test
        run_git(&repo, &["reset", "--hard", "HEAD"]);
        run_git(&repo, &["clean", "-fd"]);

        // 2. Squash commit mode creates a clean commit on main and cleans worktree
        let wt_squash = create_session_worktree_in(&repo, Some("wt-squash"), &wt_base).unwrap();
        fs::write(
            Path::new(&wt_squash.worktree_path).join("squashed.txt"),
            "squashed line\n",
        )
        .unwrap();
        merge_worktree_core(
            &wt_squash,
            "squash_commit",
            Some("feat: squash test"),
            true,
            &wt_base,
        )
        .unwrap();
        assert_eq!(
            fs::read_to_string(repo.join("squashed.txt"))
                .unwrap()
                .replace("\r\n", "\n"),
            "squashed line\n"
        );
        let log_msg = run_git(&repo, &["log", "-1", "--pretty=%s"]);
        assert_eq!(log_msg, "feat: squash test");
        assert!(!Path::new(&wt_squash.worktree_path).exists());

        // 3. Discard leaves main untouched and prunes worktree & branch
        let wt_discard = create_session_worktree_in(&repo, Some("wt-discard"), &wt_base).unwrap();
        fs::write(
            Path::new(&wt_discard.worktree_path).join("discarded.txt"),
            "never merged\n",
        )
        .unwrap();
        cleanup_worktree_dir(&wt_discard, &wt_base).unwrap();
        assert!(!repo.join("discarded.txt").exists());
        assert!(!Path::new(&wt_discard.worktree_path).exists());

        let _ = fs::remove_dir_all(&wt_base);
        let _ = fs::remove_dir_all(&repo);
    }

    #[test]
    fn cleanup_worktree_enforces_containment_inside_nova_root() {
        let repo = init_temp_git_repo("contain");
        let wt_base = repo.parent().unwrap().join(format!(
            "nova-wt-safe-{}",
            uuid::Uuid::new_v4().simple()
        ));
        fs::create_dir_all(&wt_base).unwrap();

        let outside_info = SessionWorktreeInfo {
            source_workspace_path: repo.to_string_lossy().to_string(),
            repo_root: repo.to_string_lossy().to_string(),
            worktree_path: repo.to_string_lossy().to_string(),
            branch: "main".into(),
            base_branch: Some("main".into()),
            base_commit: "0".repeat(40),
            status: "active".into(),
            created_at: String::new(),
        };
        let err = cleanup_worktree_dir(&outside_info, &wt_base).unwrap_err();
        assert!(err.contains("outside NOVA worktrees directory"));
        assert!(repo.exists());

        let _ = fs::remove_dir_all(&wt_base);
        let _ = fs::remove_dir_all(&repo);
    }
}
