//! Turn Checkpoint & Rewind Engine ("Undo to this point" + optional code revert).
//!
//! Architecture designed as a provider-neutral standard anchored on `AgentSession`,
//! `SessionTurn.checkpoint`, and `SessionTurn.diffs`:
//! - **Git workspaces**: Captures a zero-commit, zero-stash working-tree snapshot via a
//!   temporary shadow index (`GIT_INDEX_FILE`), leaving the user's real `.git/index` untouched.
//! - **Non-Git / legacy turns**: Falls back to reverse-replaying recorded `FileDiffPreview`s.
//! - **Multi-conversation safety**: If a newer session subsequently touched the same
//!   workspace, reverts are scoped strictly to files touched by the undone turns.

use super::{
    normalize_path_key, snapshot_logs_into_latest_turn, truncate_chars, AppCore,
};
use crate::agents::{silent_std_command, AgentProvider};
use crate::models::{
    AgentSession, FileDiffPreview, SessionRewindPreview, SessionRewindResult, SessionTurn,
    TurnCheckpoint,
};
use crate::system_tools::kill_owned_child_tree;
use std::collections::HashSet;
use std::fs;
use std::path::{Component, Path, PathBuf};

struct TempIndexGuard(PathBuf);

impl Drop for TempIndexGuard {
    fn drop(&mut self) {
        let _ = fs::remove_file(&self.0);
    }
}

fn canonical_path_for_prefix(p: &Path) -> String {
    let raw = fs::canonicalize(p)
        .unwrap_or_else(|_| p.to_path_buf())
        .to_string_lossy()
        .replace('\\', "/");
    raw.strip_prefix("//?/").unwrap_or(&raw).to_string()
}

fn find_git_repo_root(workspace: &Path) -> Option<PathBuf> {
    if !workspace.is_dir() {
        return None;
    }
    let out = silent_std_command("git")
        .arg("-C")
        .arg(workspace)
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

fn resolve_git_index_path(repo_root: &Path) -> Option<PathBuf> {
    let out = silent_std_command("git")
        .arg("-C")
        .arg(repo_root)
        .args(["rev-parse", "--git-path", "index"])
        .output()
        .ok()
        .filter(|o| o.status.success())?;
    let rel = String::from_utf8_lossy(&out.stdout).trim().to_string();
    if rel.is_empty() {
        return None;
    }
    let pb = PathBuf::from(&rel);
    Some(if pb.is_absolute() {
        pb
    } else {
        repo_root.join(pb)
    })
}

fn write_shadow_tree(repo_root: &Path) -> Result<String, String> {
    let tmp_idx = std::env::temp_dir().join(format!("nova-git-idx-{}", uuid::Uuid::new_v4()));
    let _guard = TempIndexGuard(tmp_idx.clone());

    let real_index = resolve_git_index_path(repo_root).unwrap_or_else(|| repo_root.join(".git").join("index"));
    if real_index.is_file() {
        let _ = fs::copy(&real_index, &tmp_idx);
    } else {
        let _ = silent_std_command("git")
            .arg("-C")
            .arg(repo_root)
            .env("GIT_INDEX_FILE", &tmp_idx)
            .args(["read-tree", "HEAD"])
            .output();
    }

    let add_out = silent_std_command("git")
        .arg("-C")
        .arg(repo_root)
        .env("GIT_INDEX_FILE", &tmp_idx)
        .args(["add", "-A"])
        .output()
        .map_err(|e| format!("Failed staging shadow Git index: {e}"))?;
    if !add_out.status.success() {
        return Err(String::from_utf8_lossy(&add_out.stderr).trim().to_string());
    }

    let tree_out = silent_std_command("git")
        .arg("-C")
        .arg(repo_root)
        .env("GIT_INDEX_FILE", &tmp_idx)
        .args(["write-tree"])
        .output()
        .map_err(|e| format!("Failed writing shadow Git tree: {e}"))?;
    if !tree_out.status.success() {
        return Err(String::from_utf8_lossy(&tree_out.stderr).trim().to_string());
    }

    let sha = String::from_utf8_lossy(&tree_out.stdout).trim().to_string();
    if sha.len() < 40 || !sha.chars().all(|c| c.is_ascii_hexdigit()) {
        return Err("Unexpected Git tree SHA output".into());
    }
    Ok(sha)
}

/// Captures a lightweight, non-destructive pre-turn Git snapshot of `workspace` using a shadow index.
pub fn capture_turn_checkpoint(workspace: &Path) -> Option<TurnCheckpoint> {
    let repo_root = find_git_repo_root(workspace)?;
    let tree_sha = write_shadow_tree(&repo_root).ok()?;
    let pre_dirty_paths = silent_std_command("git")
        .arg("-C")
        .arg(&repo_root)
        .args(["-c", "core.quotepath=false", "status", "--porcelain"])
        .output()
        .ok()
        .filter(|o| o.status.success())
        .map(|o| {
            String::from_utf8_lossy(&o.stdout)
                .lines()
                .filter_map(|line| {
                    let entry = line.get(3..)?.trim();
                    let rel = entry.rsplit_once(" -> ").map(|(_, new_p)| new_p).unwrap_or(entry);
                    (!rel.is_empty()).then(|| rel.replace('\\', "/"))
                })
                .take(500)
                .collect()
        })
        .unwrap_or_default();

    Some(TurnCheckpoint {
        git_tree: Some(tree_sha),
        pre_dirty_paths,
        captured_at: chrono::Utc::now().to_rfc3339(),
    })
}

fn validate_safe_rel_path(rel: &str) -> Result<PathBuf, String> {
    let trimmed = rel.trim().replace('\\', "/");
    if trimmed.is_empty() || trimmed.contains('\0') {
        return Err("Invalid empty relative path".into());
    }
    let p = Path::new(&trimmed);
    let mut out = PathBuf::new();
    for comp in p.components() {
        match comp {
            Component::Normal(seg) => out.push(seg),
            Component::CurDir => {}
            _ => return Err(format!("Unsafe relative path rejected: {rel}")),
        }
    }
    if out.as_os_str().is_empty() {
        return Err(format!("Unsafe relative path rejected: {rel}"));
    }
    Ok(out)
}

/// Diffs a saved checkpoint `tree_sha` against the current working tree using a shadow index.
/// Returns `(files_to_revert, files_to_delete)`.
fn diff_git_tree_against_worktree(
    repo_root: &Path,
    tree_sha: &str,
) -> Result<(Vec<String>, Vec<String>), String> {
    let current_tree = write_shadow_tree(repo_root)?;
    if current_tree == tree_sha {
        return Ok((Vec::new(), Vec::new()));
    }

    let out = silent_std_command("git")
        .arg("-C")
        .arg(repo_root)
        .args([
            "-c",
            "core.quotepath=false",
            "diff",
            "--name-status",
            "--no-renames",
            tree_sha,
            &current_tree,
        ])
        .output()
        .map_err(|e| format!("Failed diffing checkpoint tree: {e}"))?;
    if !out.status.success() {
        return Err(String::from_utf8_lossy(&out.stderr).trim().to_string());
    }

    let mut to_revert = Vec::new();
    let mut to_delete = Vec::new();
    for line in String::from_utf8_lossy(&out.stdout).lines() {
        let Some((status, raw_path)) = line.split_once('\t') else {
            continue;
        };
        let rel = raw_path.trim().replace('\\', "/");
        if rel.is_empty() {
            continue;
        }
        match status.trim().chars().next() {
            Some('A') => to_delete.push(rel),
            Some('M') | Some('D') | Some('T') => to_revert.push(rel),
            _ => {}
        }
    }
    to_revert.sort();
    to_delete.sort();
    Ok((to_revert, to_delete))
}

fn to_repo_relative_ci_key(repo_root_ci: &str, raw_file_path: &str) -> Option<String> {
    let normalized = raw_file_path.trim().replace('\\', "/");
    if normalized.is_empty() {
        return None;
    }
    let clean = normalized.strip_prefix("//?/").unwrap_or(&normalized);
    let p = Path::new(clean);
    if p.is_absolute() {
        let full = if p.exists() {
            canonical_path_for_prefix(p)
        } else {
            clean.to_string()
        };
        let full_ci = full.to_ascii_lowercase();
        let prefix = format!("{}/", repo_root_ci.trim_end_matches('/'));
        if full_ci.starts_with(&prefix) {
            return Some(full_ci[prefix.len()..].to_string());
        }
        return None;
    }
    Some(clean.trim_start_matches("./").to_ascii_lowercase())
}

fn collect_touched_rel_keys(
    repo_root: &Path,
    undone_turns: &[SessionTurn],
    live_diffs: &[FileDiffPreview],
    include_live_diffs: bool,
) -> HashSet<String> {
    let repo_root_ci = canonical_path_for_prefix(repo_root).to_ascii_lowercase();
    let mut keys = HashSet::new();
    for turn in undone_turns {
        for d in &turn.diffs {
            if !d.reverted {
                if let Some(k) = to_repo_relative_ci_key(&repo_root_ci, &d.file_path) {
                    keys.insert(k);
                }
            }
        }
    }
    if include_live_diffs {
        for d in live_diffs {
            if !d.reverted {
                if let Some(k) = to_repo_relative_ci_key(&repo_root_ci, &d.file_path) {
                    keys.insert(k);
                }
            }
        }
    }
    keys
}

fn has_newer_session_in_same_workspace(
    sessions: &[AgentSession],
    target_cid: &str,
    workspace_path: &str,
    checkpoint_time: Option<&str>,
) -> bool {
    let target_ws = normalize_path_key(workspace_path);
    if target_ws.is_empty() {
        return false;
    }
    let since_dt = checkpoint_time
        .and_then(|s| chrono::DateTime::parse_from_rfc3339(s).ok())
        .map(|dt| dt.with_timezone(&chrono::Utc));

    sessions.iter().any(|s| {
        if s.conversation_id == target_cid {
            return false;
        }
        if normalize_path_key(&s.workspace_path) != target_ws {
            return false;
        }
        let Some(ref dt) = since_dt else {
            return false;
        };
        chrono::DateTime::parse_from_rfc3339(&s.updated_at)
            .map(|other_dt| other_dt.with_timezone(&chrono::Utc) > *dt)
            .unwrap_or(false)
    })
}

fn restore_files_from_git_tree(
    repo_root: &Path,
    tree_sha: &str,
    files_to_revert: &[String],
    files_to_delete: &[String],
) -> (Vec<String>, Vec<String>, Vec<String>) {
    let mut reverted = Vec::new();
    let mut deleted = Vec::new();
    let mut skipped = Vec::new();

    for rel in files_to_revert {
        let Ok(safe_rel) = validate_safe_rel_path(rel) else {
            skipped.push(rel.clone());
            continue;
        };
        let spec = format!("{tree_sha}:{rel}");
        let out = silent_std_command("git")
            .arg("-C")
            .arg(repo_root)
            .args(["show", &spec])
            .output();
        let Ok(out) = out else {
            skipped.push(rel.clone());
            continue;
        };
        if !out.status.success() {
            skipped.push(rel.clone());
            continue;
        }
        let target = repo_root.join(safe_rel);
        if let Some(parent) = target.parent() {
            let _ = fs::create_dir_all(parent);
        }
        if fs::write(&target, &out.stdout).is_ok() {
            reverted.push(rel.clone());
        } else {
            skipped.push(rel.clone());
        }
    }

    for rel in files_to_delete {
        let Ok(safe_rel) = validate_safe_rel_path(rel) else {
            skipped.push(rel.clone());
            continue;
        };
        let target = repo_root.join(safe_rel);
        if !target.exists() {
            continue;
        }
        if target.is_file() && fs::remove_file(&target).is_ok() {
            deleted.push(rel.clone());
        } else {
            skipped.push(rel.clone());
        }
    }

    (reverted, deleted, skipped)
}

fn revert_single_diff_on_disk(diff: &FileDiffPreview) -> Result<(), String> {
    let undo_target = diff
        .undo_target
        .as_deref()
        .ok_or_else(|| "No before-snapshot".to_string())?;
    let undo_replacement = diff
        .undo_replacement
        .as_deref()
        .ok_or_else(|| "No replacement snapshot".to_string())?;
    let path = Path::new(&diff.file_path);
    if !path.is_file() {
        return Err("File missing on disk".to_string());
    }
    let current = fs::read_to_string(path).map_err(|e| format!("Read failed: {e}"))?;
    let current_lf = current.replace("\r\n", "\n");
    let rep_lf = undo_replacement.replace("\r\n", "\n");
    let restored = if !undo_replacement.is_empty() && current.contains(undo_replacement) {
        current.replacen(undo_replacement, undo_target, 1)
    } else if current == undo_replacement || (!rep_lf.is_empty() && current_lf == rep_lf) {
        undo_target.to_string()
    } else if !rep_lf.is_empty() && current_lf.contains(&rep_lf) {
        current_lf.replacen(&rep_lf, &undo_target.replace("\r\n", "\n"), 1)
    } else {
        return Err("File changed after this edit".to_string());
    };
    fs::write(path, restored).map_err(|e| format!("Write failed: {e}"))?;
    Ok(())
}

fn revert_diffs_reverse_order(
    undone_turns: &[SessionTurn],
    live_diffs: &[FileDiffPreview],
    include_live_diffs: bool,
) -> (Vec<String>, Vec<String>) {
    let mut reverted = Vec::new();
    let mut skipped = Vec::new();
    let mut apply_list = |diffs: &[FileDiffPreview]| {
        for diff in diffs.iter().rev() {
            if diff.reverted || diff.undo_target.is_none() || diff.undo_replacement.is_none() {
                continue;
            }
            if revert_single_diff_on_disk(diff).is_ok() {
                if !reverted.contains(&diff.file_path) {
                    reverted.push(diff.file_path.clone());
                }
            } else if !skipped.contains(&diff.file_path) {
                skipped.push(diff.file_path.clone());
            }
        }
    };
    if include_live_diffs {
        apply_list(live_diffs);
    }
    for turn in undone_turns.iter().rev() {
        apply_list(&turn.diffs);
    }
    (reverted, skipped)
}

/// Builds a concise `<NOVA_REWIND_CONTEXT>` seed from kept turns so the fresh CLI session
/// retains earlier context while completely forgetting undone turns.
pub fn build_rewind_context_prompt(
    workspace_name: &str,
    kept_turns: &[SessionTurn],
) -> Option<String> {
    if kept_turns.is_empty() {
        return None;
    }
    let mut body = String::new();
    for (i, turn) in kept_turns.iter().enumerate() {
        let q = truncate_chars(turn.user_prompt.trim(), 500);
        let a = turn
            .assistant_output
            .as_deref()
            .map(|s| truncate_chars(s.trim(), 800))
            .unwrap_or_default();
        if q.is_empty() && a.is_empty() {
            continue;
        }
        body.push_str(&format!("[Turn {}]\nUser: {q}\n", i + 1));
        if !a.is_empty() {
            body.push_str(&format!("Assistant: {a}\n"));
        }
        body.push('\n');
        if body.chars().count() >= 5_500 {
            break;
        }
    }
    let trimmed = body.trim();
    if trimmed.is_empty() {
        return None;
    }
    Some(format!(
        "<NOVA_REWIND_CONTEXT>\nWorkspace: `{workspace_name}`\nThe user rewound this conversation to after Turn {}. Prior kept turns:\n\n{}\n</NOVA_REWIND_CONTEXT>\n\n",
        kept_turns.len(),
        truncate_chars(trimmed, 5_600)
    ))
}

fn is_rewindable_cli_session(sess: &AgentSession) -> bool {
    matches!(
        sess.runtime_provider,
        Some(AgentProvider::Agy | AgentProvider::CodexCli | AgentProvider::ClaudeCli)
    ) || matches!(
        sess.agent.to_ascii_lowercase().as_str(),
        "agy" | "antigravity" | "codex" | "codex_cli" | "claude" | "claude_code" | "claude_cli"
    )
}

fn effective_turns_for_session(sess: &AgentSession) -> Vec<SessionTurn> {
    if !sess.turns.is_empty() {
        return sess.turns.clone();
    }
    if let Some(ref prompt) = sess.last_user_input {
        if !prompt.trim().is_empty() {
            return vec![SessionTurn {
                id: "turn-latest".into(),
                user_prompt: prompt.clone(),
                assistant_output: sess.latest_output.clone(),
                thinking: sess.latest_thinking.clone(),
                model_name: sess.model_name.clone(),
                tool_calls_count: sess.commands_count,
                files_touched_count: sess.files_touched_count,
                focus_groups: sess.focus_groups.clone(),
                diffs: sess.diffs.clone(),
                question_exchanges: sess.question_exchanges.clone(),
                artifacts: sess.artifacts.clone(),
                started_at: Some(sess.started_at.clone()),
                completed_at: Some(sess.updated_at.clone()),
                is_active: false,
                checkpoint: None,
            }];
        }
    }
    Vec::new()
}

struct ComputedRewindPlan {
    preview: SessionRewindPreview,
    repo_root: Option<PathBuf>,
    checkpoint_tree: Option<String>,
    include_live_diffs: bool,
    canonical_cid: String,
    uses_explicit_turns: bool,
}

fn compute_rewind_plan_locked(
    sessions: &[AgentSession],
    conversation_id: &str,
    turn_index: usize,
) -> Result<ComputedRewindPlan, String> {
    let sess = sessions
        .iter()
        .find(|s| {
            s.conversation_id == conversation_id
                || s.cli_conversation_id.as_deref() == Some(conversation_id)
        })
        .ok_or_else(|| "Conversation not found".to_string())?;

    if !is_rewindable_cli_session(sess) {
        return Err("Undo to this point supports Antigravity, Codex, and Claude Code CLI sessions.".into());
    }
    if sess.status == "active" || sess.status == "waiting_approval" {
        return Err("Wait for the active turn to finish (or stop it) before rewinding.".into());
    }

    let uses_explicit_turns = !sess.turns.is_empty();
    let turns = effective_turns_for_session(sess);
    if turn_index >= turns.len() {
        return Err("Requested turn is out of range".into());
    }

    let target_turn = &turns[turn_index];
    let undone_turns = &turns[turn_index..];
    let dropped_turns_count = undone_turns.len();
    let include_live_diffs = !uses_explicit_turns
        || undone_turns.iter().last().is_some_and(|t| t.diffs.is_empty());

    let mut code_revert_method = "none".to_string();
    let mut files_to_revert = Vec::new();
    let mut files_to_delete = Vec::new();
    let mut warning: Option<String> = None;
    let mut repo_root_opt: Option<PathBuf> = None;
    let mut tree_opt: Option<String> = None;

    if let Some(ref cp) = target_turn.checkpoint {
        if let Some(ref tree_sha) = cp.git_tree {
            if let Some(repo_root) = find_git_repo_root(Path::new(&sess.workspace_path)) {
                if let Ok((mut rev, mut del)) = diff_git_tree_against_worktree(&repo_root, tree_sha)
                {
                    let multi_conv = has_newer_session_in_same_workspace(
                        sessions,
                        &sess.conversation_id,
                        &sess.workspace_path,
                        Some(&cp.captured_at),
                    );
                    if multi_conv {
                        let touched = collect_touched_rel_keys(
                            &repo_root,
                            undone_turns,
                            &sess.diffs,
                            include_live_diffs,
                        );
                        rev.retain(|rel| touched.contains(&rel.to_ascii_lowercase()));
                        del.retain(|rel| touched.contains(&rel.to_ascii_lowercase()));
                        if !rev.is_empty() || !del.is_empty() {
                            warning = Some(
                                "Another conversation modified this workspace later — only files touched by these undone turns will be reverted."
                                    .to_string(),
                            );
                        }
                    }
                    code_revert_method = "git_checkpoint".to_string();
                    files_to_revert = rev;
                    files_to_delete = del;
                    repo_root_opt = Some(repo_root);
                    tree_opt = Some(tree_sha.clone());
                }
            }
        }
    }

    if code_revert_method == "none" {
        let mut seen = HashSet::new();
        for t in undone_turns {
            for d in &t.diffs {
                if !d.reverted
                    && d.undo_target.is_some()
                    && d.undo_replacement.is_some()
                    && seen.insert(d.file_path.clone())
                {
                    files_to_revert.push(d.file_path.clone());
                }
            }
        }
        if include_live_diffs {
            for d in &sess.diffs {
                if !d.reverted
                    && d.undo_target.is_some()
                    && d.undo_replacement.is_some()
                    && seen.insert(d.file_path.clone())
                {
                    files_to_revert.push(d.file_path.clone());
                }
            }
        }
        if !files_to_revert.is_empty() {
            code_revert_method = "diff_replay".to_string();
        }
    }

    let can_revert_code = !files_to_revert.is_empty() || !files_to_delete.is_empty();

    Ok(ComputedRewindPlan {
        preview: SessionRewindPreview {
            turn_index,
            turn_id: target_turn.id.clone(),
            user_prompt: target_turn.user_prompt.clone(),
            dropped_turns_count,
            can_revert_code,
            code_revert_method,
            files_to_revert,
            files_to_delete,
            warning,
        },
        repo_root: repo_root_opt,
        checkpoint_tree: tree_opt,
        include_live_diffs,
        canonical_cid: sess.conversation_id.clone(),
        uses_explicit_turns,
    })
}

impl AppCore {
    pub fn preview_session_rewind(
        &self,
        conversation_id: &str,
        turn_index: usize,
    ) -> Result<SessionRewindPreview, String> {
        let g = self.inner.lock().unwrap();
        let plan = compute_rewind_plan_locked(&g.sessions, conversation_id, turn_index)?;
        Ok(plan.preview)
    }

    pub fn rewind_session_to_turn(
        &self,
        conversation_id: &str,
        turn_index: usize,
        revert_code: bool,
    ) -> Result<SessionRewindResult, String> {
        // 1. Snapshot active logs and compute exact rewind plan under lock
        let (plan, undone_turns_snapshot, live_diffs_snapshot) = {
            let mut g = self.inner.lock().unwrap();
            if let Some(sess) = g.sessions.iter_mut().find(|s| {
                s.conversation_id == conversation_id
                    || s.cli_conversation_id.as_deref() == Some(conversation_id)
            }) {
                snapshot_logs_into_latest_turn(sess);
            }
            let plan = compute_rewind_plan_locked(&g.sessions, conversation_id, turn_index)?;
            let sess = g
                .sessions
                .iter()
                .find(|s| s.conversation_id == plan.canonical_cid)
                .ok_or_else(|| "Conversation not found".to_string())?;
            let turns = effective_turns_for_session(sess);
            let undone = turns[turn_index..].to_vec();
            let diffs = sess.diffs.clone();
            (plan, undone, diffs)
        };

        // 2. Optionally revert files on disk outside state lock
        let (reverted_files, deleted_files, skipped_files) = if revert_code {
            match (plan.preview.code_revert_method.as_str(), plan.repo_root.as_deref(), plan.checkpoint_tree.as_deref()) {
                ("git_checkpoint", Some(repo), Some(tree)) => restore_files_from_git_tree(
                    repo,
                    tree,
                    &plan.preview.files_to_revert,
                    &plan.preview.files_to_delete,
                ),
                ("diff_replay", _, _) => {
                    let (rev, sk) = revert_diffs_reverse_order(
                        &undone_turns_snapshot,
                        &live_diffs_snapshot,
                        plan.include_live_diffs,
                    );
                    (rev, Vec::new(), sk)
                }
                _ => (Vec::new(), Vec::new(), Vec::new()),
            }
        } else {
            (Vec::new(), Vec::new(), Vec::new())
        };

        // 3. Truncate session history, recycle ACP/warm CLI workers so model forgets undone turns
        let mut pids_to_kill: Vec<u32> = Vec::new();
        let remaining_turns: usize;
        {
            let mut g = self.inner.lock().unwrap();
            let mut keys_to_clean = vec![plan.canonical_cid.clone()];
            if let Some(sess) = g
                .sessions
                .iter()
                .find(|s| s.conversation_id == plan.canonical_cid)
            {
                if let Some(ref cli_cid) = sess.cli_conversation_id {
                    keys_to_clean.push(cli_cid.clone());
                }
            }
            for key in &keys_to_clean {
                if let Some(w) = g.acp_workers.remove(key) {
                    pids_to_kill.push(w.client.pid());
                }
                if let Some(w) = g.warm_workers.remove(key) {
                    pids_to_kill.push(w.pid);
                }
                if let Some(p) = g.bg_pids.remove(key) {
                    pids_to_kill.push(p);
                }
            }

            let now = chrono::Utc::now().to_rfc3339();
            let sess = g
                .sessions
                .iter_mut()
                .find(|s| s.conversation_id == plan.canonical_cid)
                .ok_or_else(|| "Conversation vanished during rewind".to_string())?;

            if plan.uses_explicit_turns {
                sess.turns.truncate(turn_index);
            } else {
                sess.turns.clear();
            }
            remaining_turns = sess.turns.len();

            if let Some(last) = sess.turns.last().cloned() {
                sess.last_user_input = Some(last.user_prompt);
                sess.latest_output = last.assistant_output;
                sess.latest_thinking = last.thinking;
                sess.focus_groups = last.focus_groups;
                sess.diffs = last.diffs;
                sess.question_exchanges = last.question_exchanges;
                sess.artifacts = last.artifacts;
            } else {
                sess.last_user_input = None;
                sess.latest_output = None;
                sess.latest_thinking = None;
                sess.focus_groups.clear();
                sess.diffs.clear();
                sess.question_exchanges.clear();
                sess.artifacts.clear();
            }

            sess.steps.clear();
            sess.plan_steps.clear();
            sess.current_focus = None;
            sess.mid_process_note = None;
            sess.active_tool = None;
            sess.last_error = None;
            sess.stop_requested = false;
            sess.bg_running = false;
            sess.queued_messages.clear();
            sess.cli_conversation_id = None;
            sess.status = "idle".to_string();
            sess.phase = "done".to_string();
            sess.updated_at = now;
            sess.rewind_context_prompt = build_rewind_context_prompt(&sess.workspace_name, &sess.turns);
        }

        for pid in pids_to_kill {
            let _ = kill_owned_child_tree(pid);
        }

        self.persist();
        self.broadcast_snapshot(None);

        let total_code_changes = reverted_files.len() + deleted_files.len();
        let message = if revert_code && total_code_changes > 0 {
            format!(
                "Rewound to Turn {} and restored {} file{}.",
                turn_index + 1,
                total_code_changes,
                if total_code_changes == 1 { "" } else { "s" }
            )
        } else {
            format!("Rewound conversation to Turn {}.", turn_index + 1)
        };

        Ok(SessionRewindResult {
            conversation_id: plan.canonical_cid,
            restored_prompt: plan.preview.user_prompt,
            remaining_turns,
            reverted_files,
            deleted_files,
            skipped_files,
            message,
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::models::FocusGroup;

    #[test]
    fn git_shadow_checkpoint_captures_and_restores_modified_and_added_files_without_touching_real_index() {
        let tmp = std::env::temp_dir().join(format!("nova-rewind-git-{}", uuid::Uuid::new_v4()));
        fs::create_dir_all(&tmp).unwrap();

        let git_ok = |args: &[&str]| {
            let out = silent_std_command("git")
                .arg("-C")
                .arg(&tmp)
                .args(["-c", "user.name=NOVA", "-c", "user.email=nova@local"])
                .args(args)
                .output()
                .expect("git must run");
            assert!(
                out.status.success(),
                "git {:?} failed: {}",
                args,
                String::from_utf8_lossy(&out.stderr)
            );
            String::from_utf8_lossy(&out.stdout).to_string()
        };

        git_ok(&["init"]);
        fs::write(tmp.join("app.txt"), "v1 original\n").unwrap();
        fs::write(tmp.join("staged_keep.txt"), "initial\n").unwrap();
        git_ok(&["add", "-A"]);
        git_ok(&["commit", "-m", "init"]);

        // Stage a user change in the REAL git index to prove shadow index never clobbers it
        fs::write(tmp.join("staged_keep.txt"), "user staged edit\n").unwrap();
        git_ok(&["add", "staged_keep.txt"]);

        let cp = capture_turn_checkpoint(&tmp).expect("checkpoint should succeed");
        let tree = cp.git_tree.expect("git_tree should exist");

        // Simulate agent edits during the turn: modify app.txt + create new_file.txt
        fs::write(tmp.join("app.txt"), "v2 agent broke this\n").unwrap();
        fs::write(tmp.join("new_file.txt"), "agent created me\n").unwrap();

        let (to_rev, to_del) = diff_git_tree_against_worktree(&tmp, &tree).unwrap();
        assert_eq!(to_rev, vec!["app.txt".to_string()]);
        assert_eq!(to_del, vec!["new_file.txt".to_string()]);

        let (reverted, deleted, skipped) = restore_files_from_git_tree(&tmp, &tree, &to_rev, &to_del);
        assert_eq!(reverted, vec!["app.txt".to_string()]);
        assert_eq!(deleted, vec!["new_file.txt".to_string()]);
        assert!(skipped.is_empty());
        assert_eq!(fs::read_to_string(tmp.join("app.txt")).unwrap(), "v1 original\n");
        assert!(!tmp.join("new_file.txt").exists());

        // Real git staged index change must still be staged cleanly
        let status = git_ok(&["status", "--porcelain"]);
        assert!(status.contains("M  staged_keep.txt"), "status was: {status}");

        let _ = fs::remove_dir_all(&tmp);
    }

    #[test]
    fn diff_replay_fallback_reverts_non_git_edits_in_reverse_order() {
        let tmp = std::env::temp_dir().join(format!("nova-rewind-nongit-{}", uuid::Uuid::new_v4()));
        fs::create_dir_all(&tmp).unwrap();
        let file = tmp.join("note.txt");
        let f_str = file.to_string_lossy().to_string();

        // Turn 2 edited "alpha" -> "beta"; Turn 3 edited "beta" -> "gamma"
        fs::write(&file, "gamma\n").unwrap();
        let turn2 = SessionTurn {
            id: "turn-2".into(),
            user_prompt: "step 2".into(),
            assistant_output: None,
            thinking: None,
            model_name: None,
            tool_calls_count: 1,
            files_touched_count: 1,
            focus_groups: Vec::new(),
            diffs: vec![FileDiffPreview {
                file_path: f_str.clone(),
                added_lines: 1,
                removed_lines: 1,
                unified_diff: String::new(),
                timestamp: String::new(),
                start_line: Some(1),
                undo_target: Some("alpha\n".into()),
                undo_replacement: Some("beta\n".into()),
                reverted: false,
            }],
            question_exchanges: Vec::new(),
            artifacts: Vec::new(),
            started_at: None,
            completed_at: None,
            is_active: false,
            checkpoint: None,
        };
        let turn3 = SessionTurn {
            id: "turn-3".into(),
            user_prompt: "step 3".into(),
            diffs: vec![FileDiffPreview {
                file_path: f_str.clone(),
                added_lines: 1,
                removed_lines: 1,
                unified_diff: String::new(),
                timestamp: String::new(),
                start_line: Some(1),
                undo_target: Some("beta\n".into()),
                undo_replacement: Some("gamma\n".into()),
                reverted: false,
            }],
            ..turn2.clone()
        };

        let (reverted, skipped) = revert_diffs_reverse_order(&[turn2, turn3], &[], false);
        assert_eq!(reverted, vec![f_str]);
        assert!(skipped.is_empty());
        assert_eq!(fs::read_to_string(&file).unwrap(), "alpha\n");

        let _ = fs::remove_dir_all(&tmp);
    }

    #[test]
    fn rewind_context_prompt_includes_kept_turns_only_and_is_none_for_turn_zero() {
        assert!(build_rewind_context_prompt("NOVA", &[]).is_none());
        let turn1 = SessionTurn {
            id: "turn-1".into(),
            user_prompt: "Inspect config".into(),
            assistant_output: Some("Checked settings.json".into()),
            thinking: None,
            model_name: None,
            tool_calls_count: 0,
            files_touched_count: 0,
            focus_groups: vec![FocusGroup {
                id: "fg1".into(),
                title: "Reading".into(),
                explicit_focus: false,
                pre_text: None,
                started_at: String::new(),
                ended_at: None,
                steps: Vec::new(),
            }],
            diffs: Vec::new(),
            question_exchanges: Vec::new(),
            artifacts: Vec::new(),
            started_at: None,
            completed_at: None,
            is_active: false,
            checkpoint: None,
        };
        let ctx = build_rewind_context_prompt("NOVA", &[turn1]).unwrap();
        assert!(ctx.contains("Inspect config"));
        assert!(ctx.contains("Checked settings.json"));
        assert!(ctx.contains("Turn 1"));
    }

    #[test]
    fn rewindable_cli_session_covers_agy_codex_and_claude() {
        let base_session = |runtime_provider: Option<AgentProvider>, agent: &str| AgentSession {
            conversation_id: "conv-1".into(),
            agent: agent.into(),
            runtime_provider,
            runtime_sandbox: None,
            runtime_approval: None,
            runtime_model: None,
            runtime_effort: None,
            runtime_permission_preset: None,
            workspace_path: ".".into(),
            workspace_name: "ws".into(),
            git_branch: None,
            model_name: None,
            custom_title: None,
            last_user_input: None,
            status: "completed".into(),
            phase: "done".into(),
            current_focus: None,
            mid_process_note: None,
            latest_thinking: None,
            latest_output: None,
            plan_steps: Vec::new(),
            focus_groups: Vec::new(),
            question_exchanges: Vec::new(),
            artifacts: Vec::new(),
            turns: Vec::new(),
            transcript_path: None,
            queued_messages: Vec::new(),
            stop_requested: false,
            bg_running: false,
            cli_conversation_id: None,
            last_error: None,
            active_tool: None,
            steps: Vec::new(),
            diffs: Vec::new(),
            subagents: Vec::new(),
            process_chain: Vec::new(),
            started_at: String::new(),
            updated_at: String::new(),
            commands_count: 0,
            files_touched_count: 0,
            context_used_tokens: None,
            context_window_tokens: None,
            session_cost_usd: None,
            available_commands: Vec::new(),
            runtime_sandbox_enabled: false,
            runtime_extra_dirs: Vec::new(),
            runtime_custom_agent: None,
            runtime_service_tier: None,
            runtime_orchestrator_planner: None,
            runtime_orchestrator_executor: None,
            rewind_context_prompt: None,
            fork_on_next_turn: false,
            worktree: None,
        };

        assert!(is_rewindable_cli_session(&base_session(Some(AgentProvider::Agy), "agy")));
        assert!(is_rewindable_cli_session(&base_session(Some(AgentProvider::CodexCli), "codex_cli")));
        assert!(is_rewindable_cli_session(&base_session(Some(AgentProvider::ClaudeCli), "claude_cli")));
        assert!(!is_rewindable_cli_session(&base_session(None, "Antigravity App")));
    }
}
