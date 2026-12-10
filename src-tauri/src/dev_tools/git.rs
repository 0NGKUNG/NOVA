use super::*;

#[derive(Debug, Default, PartialEq, Eq)]
pub struct GitParsedStatus {
    pub branch: Option<String>,
    pub ahead: u32,
    pub behind: u32,
    pub staged: u32,
    pub unstaged: u32,
    pub untracked: u32,
    pub files: Vec<(String, String)>,
}

pub fn parse_git_porcelain_v2(output: &str) -> GitParsedStatus {
    let mut res = GitParsedStatus::default();
    for line in output.lines() {
        if let Some(rest) = line.strip_prefix("# branch.head ") {
            let b = rest.trim();
            if b != "(detached)" && !b.is_empty() {
                res.branch = Some(b.to_string());
            } else if b == "(detached)" {
                res.branch = Some("HEAD (detached)".to_string());
            }
        } else if let Some(rest) = line.strip_prefix("# branch.ab ") {
            for tok in rest.split_whitespace() {
                if let Some(a) = tok.strip_prefix('+') {
                    res.ahead = a.parse().unwrap_or(0);
                } else if let Some(b) = tok.strip_prefix('-') {
                    res.behind = b.parse().unwrap_or(0);
                }
            }
        } else if let Some(rest) = line.strip_prefix("? ") {
            res.untracked += 1;
            if res.files.len() < 40 {
                res.files.push((rest.trim().to_string(), "??".to_string()));
            }
        } else if line.starts_with("1 ") || line.starts_with("2 ") {
            let cols: Vec<&str> = line.splitn(9, ' ').collect();
            if cols.len() >= 9 {
                let xy = cols[1];
                let mut chars = xy.chars();
                let x = chars.next().unwrap_or('.');
                let y = chars.next().unwrap_or('.');
                if x != '.' {
                    res.staged += 1;
                }
                if y != '.' {
                    res.unstaged += 1;
                }
                if res.files.len() < 40 {
                    let path = cols.last().unwrap_or(&"").trim().to_string();
                    res.files.push((path, xy.to_string()));
                }
            }
        } else if line.starts_with("u ") {
            res.unstaged += 1;
            if let Some(path) = line.split_whitespace().last() {
                if res.files.len() < 40 {
                    res.files.push((path.to_string(), "UU".to_string()));
                }
            }
        }
    }
    res
}

pub fn parse_git_worktree_list(output: &str, main_root: &str) -> Vec<DevGitWorktree> {
    let mut out = Vec::new();
    let norm = |s: &str| {
        s.trim()
            .replace('\\', "/")
            .trim_end_matches('/')
            .to_ascii_lowercase()
    };
    let main_norm = norm(main_root);

    for block in output.split("\n\n") {
        let trimmed = block.trim();
        if trimmed.is_empty() {
            continue;
        }
        let mut wt_path = String::new();
        let mut head: Option<String> = None;
        let mut branch: Option<String> = None;
        let mut prunable = false;

        for line in trimmed.lines() {
            if let Some(p) = line.strip_prefix("worktree ") {
                wt_path = p.trim().to_string();
            } else if let Some(h) = line.strip_prefix("HEAD ") {
                head = Some(h.trim().chars().take(8).collect());
            } else if let Some(b) = line.strip_prefix("branch ") {
                let raw_b = b.trim();
                branch = Some(
                    raw_b
                        .strip_prefix("refs/heads/")
                        .unwrap_or(raw_b)
                        .to_string(),
                );
            } else if line.starts_with("prunable") {
                prunable = true;
            }
        }

        if wt_path.is_empty() {
            continue;
        }
        let is_main = out.is_empty() || norm(&wt_path) == main_norm;
        let is_nova = is_nova_worktree_path(&wt_path);
        out.push(DevGitWorktree {
            path: wt_path,
            branch,
            head,
            is_main,
            is_nova,
            prunable,
        });
    }

    out
}

pub fn inspect_git_workspaces(paths: &[String]) -> Vec<DevGitRepoStatus> {
    let mut seen: HashSet<String> = HashSet::new();
    let mut out = Vec::new();

    for raw in paths {
        let trimmed = raw.trim();
        if trimmed.is_empty() {
            continue;
        }
        let key = trimmed.replace('\\', "/").to_ascii_lowercase();
        if !seen.insert(key) {
            continue;
        }
        let dir = Path::new(trimmed);
        if !dir.is_dir() {
            continue;
        }
        let name = dir
            .file_name()
            .map(|n| n.to_string_lossy().to_string())
            .unwrap_or_else(|| trimmed.to_string());

        let status_out = silent_std_command("git")
            .current_dir(dir)
            .args(["status", "--porcelain=v2", "--branch"])
            .output();

        let Ok(st) = status_out else {
            out.push(DevGitRepoStatus {
                workspace_path: trimmed.to_string(),
                workspace_name: name,
                is_git_repo: false,
                branch: None,
                ahead: 0,
                behind: 0,
                staged: 0,
                unstaged: 0,
                untracked: 0,
                files: Vec::new(),
                worktrees: Vec::new(),
            });
            continue;
        };

        if !st.status.success() {
            out.push(DevGitRepoStatus {
                workspace_path: trimmed.to_string(),
                workspace_name: name,
                is_git_repo: false,
                branch: None,
                ahead: 0,
                behind: 0,
                staged: 0,
                unstaged: 0,
                untracked: 0,
                files: Vec::new(),
                worktrees: Vec::new(),
            });
            continue;
        }

        let parsed = parse_git_porcelain_v2(&String::from_utf8_lossy(&st.stdout));
        let wt_out = silent_std_command("git")
            .current_dir(dir)
            .args(["worktree", "list", "--porcelain"])
            .output()
            .ok()
            .filter(|o| o.status.success())
            .map(|o| parse_git_worktree_list(&String::from_utf8_lossy(&o.stdout), trimmed))
            .unwrap_or_default();

        out.push(DevGitRepoStatus {
            workspace_path: trimmed.to_string(),
            workspace_name: name,
            is_git_repo: true,
            branch: parsed.branch,
            ahead: parsed.ahead,
            behind: parsed.behind,
            staged: parsed.staged,
            unstaged: parsed.unstaged,
            untracked: parsed.untracked,
            files: parsed
                .files
                .into_iter()
                .map(|(path, status)| DevGitChangedFile { path, status })
                .collect(),
            worktrees: wt_out,
        });
    }

    out
}

pub fn read_git_workspace_diff(
    workspace_path: &str,
    file_path: Option<&str>,
) -> Result<String, String> {
    let dir = Path::new(workspace_path.trim());
    if !dir.is_dir() {
        return Err("Workspace directory does not exist".to_string());
    }
    let mut args = vec!["diff", "HEAD"];
    if let Some(fp) = file_path.map(str::trim).filter(|s| !s.is_empty()) {
        args.push("--");
        args.push(fp);
    }
    let out = silent_std_command("git")
        .current_dir(dir)
        .args(&args)
        .output()
        .map_err(|e| format!("git diff failed: {e}"))?;
    let mut text = String::from_utf8_lossy(&out.stdout).to_string();
    if text.trim().is_empty() {
        // Fallback when HEAD doesn't exist yet
        let unstaged = silent_std_command("git")
            .current_dir(dir)
            .args(["diff"])
            .output()
            .ok()
            .map(|o| String::from_utf8_lossy(&o.stdout).to_string())
            .unwrap_or_default();
        text = unstaged;
    }
    const MAX_DIFF_CHARS: usize = 60_000;
    if text.chars().count() > MAX_DIFF_CHARS {
        text = text.chars().take(MAX_DIFF_CHARS).collect();
        text.push_str("\n… (diff truncated)");
    }
    Ok(text)
}

pub fn fetch_git_workspace(workspace_path: &str) -> Result<String, String> {
    let dir = Path::new(workspace_path.trim());
    if !dir.is_dir() {
        return Err("Workspace directory does not exist".to_string());
    }
    let out = silent_std_command("git")
        .current_dir(dir)
        .args(["fetch", "--prune"])
        .output()
        .map_err(|e| format!("git fetch failed: {e}"))?;
    if !out.status.success() {
        return Err(String::from_utf8_lossy(&out.stderr).trim().to_string());
    }
    Ok("Fetched origin cleanly".to_string())
}

pub fn prune_git_worktree(
    workspace_path: &str,
    worktree_path: Option<&str>,
) -> Result<String, String> {
    let dir = Path::new(workspace_path.trim());
    if !dir.is_dir() {
        return Err("Workspace directory does not exist".to_string());
    }
    if let Some(wt_raw) = worktree_path.map(str::trim).filter(|s| !s.is_empty()) {
        let main_canon = fs::canonicalize(dir).unwrap_or_else(|_| PathBuf::from(dir));
        let wt_buf = PathBuf::from(wt_raw);
        let wt_canon = fs::canonicalize(&wt_buf).unwrap_or_else(|_| wt_buf.clone());
        if wt_canon == main_canon {
            return Err("Refusing to remove the main repository worktree".to_string());
        }
        let out = silent_std_command("git")
            .current_dir(dir)
            .args(["worktree", "remove", "--force", wt_raw])
            .output()
            .map_err(|e| format!("git worktree remove failed: {e}"))?;
        if !out.status.success() {
            // If directory already gone, prune metadata cleanly.
            let _ = silent_std_command("git")
                .current_dir(dir)
                .args(["worktree", "prune"])
                .output();
            if wt_buf.exists() {
                return Err(String::from_utf8_lossy(&out.stderr).trim().to_string());
            }
        }
        return Ok("Removed worktree".to_string());
    }

    let out = silent_std_command("git")
        .current_dir(dir)
        .args(["worktree", "prune"])
        .output()
        .map_err(|e| format!("git worktree prune failed: {e}"))?;
    if !out.status.success() {
        return Err(String::from_utf8_lossy(&out.stderr).trim().to_string());
    }
    Ok("Pruned stale worktree metadata".to_string())
}
