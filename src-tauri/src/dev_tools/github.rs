use super::*;

pub fn fetch_gh_overview(workspace_path: &str) -> DevGhOverview {
    let dir = Path::new(workspace_path.trim());
    if !dir.is_dir() {
        return DevGhOverview {
            error: Some("Select an active project workspace first.".to_string()),
            ..Default::default()
        };
    }

    let ver = silent_std_command("gh").arg("--version").output();
    if ver.map(|o| !o.status.success()).unwrap_or(true) {
        return DevGhOverview {
            gh_installed: false,
            gh_authenticated: false,
            error: Some("GitHub CLI (`gh`) not found in PATH.".to_string()),
            ..Default::default()
        };
    }

    let auth = silent_std_command("gh")
        .args(["auth", "status"])
        .output();
    let authed = auth.map(|o| o.status.success()).unwrap_or(false);
    if !authed {
        return DevGhOverview {
            gh_installed: true,
            gh_authenticated: false,
            error: Some("Run `gh auth login` once in terminal to enable PRs, CI, and Issues.".to_string()),
            ..Default::default()
        };
    }

    let repo_out = silent_std_command("gh")
        .current_dir(dir)
        .args(["repo", "view", "--json", "nameWithOwner,url"])
        .output();
    let (repo_name, repo_url) = match repo_out {
        Ok(o) if o.status.success() => {
            let v: Value = serde_json::from_slice(&o.stdout).unwrap_or(Value::Null);
            (
                v.get("nameWithOwner").and_then(|x| x.as_str()).map(String::from),
                v.get("url").and_then(|x| x.as_str()).map(String::from),
            )
        }
        Ok(o) => {
            let msg = String::from_utf8_lossy(&o.stderr).trim().to_string();
            return DevGhOverview {
                gh_installed: true,
                gh_authenticated: true,
                error: Some(if msg.is_empty() {
                    "Current workspace is not linked to a GitHub remote.".to_string()
                } else {
                    msg
                }),
                ..Default::default()
            };
        }
        Err(e) => {
            return DevGhOverview {
                gh_installed: true,
                gh_authenticated: true,
                error: Some(e.to_string()),
                ..Default::default()
            };
        }
    };

    // Fetch PRs, Actions Runs, and Issues concurrently on lightweight OS threads.
    let dir_pr = dir.to_path_buf();
    let pr_handle = std::thread::spawn(move || {
        let out = silent_std_command("gh")
            .current_dir(&dir_pr)
            .args([
                "pr",
                "list",
                "--limit",
                "12",
                "--json",
                "number,title,url,state,isDraft,headRefName,reviewDecision,updatedAt,statusCheckRollup",
            ])
            .output()
            .ok()?;
        if !out.status.success() {
            return None;
        }
        let arr: Vec<Value> = serde_json::from_slice(&out.stdout).ok()?;
        let prs = arr
            .into_iter()
            .filter_map(|v| {
                let rollup = v.get("statusCheckRollup").and_then(|x| x.as_array());
                let checks_state = if let Some(checks) = rollup {
                    if checks.is_empty() {
                        "none".to_string()
                    } else if checks.iter().any(|c| {
                        let concl = c
                            .get("conclusion")
                            .and_then(|x| x.as_str())
                            .unwrap_or_default();
                        let state = c.get("state").and_then(|x| x.as_str()).unwrap_or_default();
                        matches!(concl, "FAILURE" | "TIMED_OUT" | "CANCELLED")
                            || matches!(state, "FAILURE" | "ERROR")
                    }) {
                        "fail".to_string()
                    } else if checks.iter().any(|c| {
                        let status = c.get("status").and_then(|x| x.as_str()).unwrap_or_default();
                        let state = c.get("state").and_then(|x| x.as_str()).unwrap_or_default();
                        matches!(status, "IN_PROGRESS" | "QUEUED" | "PENDING")
                            || state == "PENDING"
                    }) {
                        "pending".to_string()
                    } else {
                        "pass".to_string()
                    }
                } else {
                    "none".to_string()
                };

                Some(DevGhPr {
                    number: v.get("number")?.as_u64()?,
                    title: v.get("title")?.as_str()?.to_string(),
                    url: v.get("url")?.as_str()?.to_string(),
                    state: v.get("state").and_then(|x| x.as_str()).unwrap_or("OPEN").to_string(),
                    is_draft: v.get("isDraft").and_then(|x| x.as_bool()).unwrap_or(false),
                    head_ref: v
                        .get("headRefName")
                        .and_then(|x| x.as_str())
                        .unwrap_or_default()
                        .to_string(),
                    review_decision: v
                        .get("reviewDecision")
                        .and_then(|x| x.as_str())
                        .filter(|s| !s.is_empty())
                        .map(String::from),
                    checks_state,
                    updated_at: v
                        .get("updatedAt")
                        .and_then(|x| x.as_str())
                        .map(String::from),
                })
            })
            .collect::<Vec<_>>();
        Some(prs)
    });

    let dir_runs = dir.to_path_buf();
    let run_handle = std::thread::spawn(move || {
        let out = silent_std_command("gh")
            .current_dir(&dir_runs)
            .args([
                "run",
                "list",
                "--limit",
                "12",
                "--json",
                "databaseId,name,displayTitle,status,conclusion,headBranch,url,createdAt",
            ])
            .output()
            .ok()?;
        if !out.status.success() {
            return None;
        }
        let arr: Vec<Value> = serde_json::from_slice(&out.stdout).ok()?;
        let runs = arr
            .into_iter()
            .filter_map(|v| {
                Some(DevGhRun {
                    id: v.get("databaseId")?.as_u64()?,
                    name: v.get("name").and_then(|x| x.as_str()).unwrap_or("Workflow").to_string(),
                    display_title: v
                        .get("displayTitle")
                        .and_then(|x| x.as_str())
                        .unwrap_or_default()
                        .to_string(),
                    status: v.get("status").and_then(|x| x.as_str()).unwrap_or_default().to_string(),
                    conclusion: v
                        .get("conclusion")
                        .and_then(|x| x.as_str())
                        .filter(|s| !s.is_empty())
                        .map(String::from),
                    branch: v
                        .get("headBranch")
                        .and_then(|x| x.as_str())
                        .unwrap_or_default()
                        .to_string(),
                    url: v.get("url")?.as_str()?.to_string(),
                    created_at: v.get("createdAt").and_then(|x| x.as_str()).map(String::from),
                })
            })
            .collect::<Vec<_>>();
        Some(runs)
    });

    let dir_issues = dir.to_path_buf();
    let issue_handle = std::thread::spawn(move || {
        let out = silent_std_command("gh")
            .current_dir(&dir_issues)
            .args([
                "issue",
                "list",
                "--limit",
                "15",
                "--json",
                "number,title,url,labels,assignees,updatedAt,body",
            ])
            .output()
            .ok()?;
        if !out.status.success() {
            return None;
        }
        let arr: Vec<Value> = serde_json::from_slice(&out.stdout).ok()?;
        let issues = arr
            .into_iter()
            .filter_map(|v| {
                let labels = v
                    .get("labels")
                    .and_then(|x| x.as_array())
                    .map(|arr| {
                        arr.iter()
                            .filter_map(|l| l.get("name").and_then(|n| n.as_str()).map(String::from))
                            .collect()
                    })
                    .unwrap_or_default();
                let assignees = v
                    .get("assignees")
                    .and_then(|x| x.as_array())
                    .map(|arr| {
                        arr.iter()
                            .filter_map(|a| a.get("login").and_then(|n| n.as_str()).map(String::from))
                            .collect()
                    })
                    .unwrap_or_default();
                let body = v
                    .get("body")
                    .and_then(|x| x.as_str())
                    .map(|s| s.chars().take(4000).collect());

                Some(DevGhIssue {
                    number: v.get("number")?.as_u64()?,
                    title: v.get("title")?.as_str()?.to_string(),
                    url: v.get("url")?.as_str()?.to_string(),
                    labels,
                    assignees,
                    updated_at: v.get("updatedAt").and_then(|x| x.as_str()).map(String::from),
                    body,
                })
            })
            .collect::<Vec<_>>();
        Some(issues)
    });

    DevGhOverview {
        gh_installed: true,
        gh_authenticated: true,
        repo_name,
        repo_url,
        error: None,
        prs: pr_handle.join().ok().flatten().unwrap_or_default(),
        runs: run_handle.join().ok().flatten().unwrap_or_default(),
        issues: issue_handle.join().ok().flatten().unwrap_or_default(),
    }
}

pub fn fetch_gh_failed_run_log(workspace_path: &str, run_id: u64) -> Result<String, String> {
    let dir = Path::new(workspace_path.trim());
    if !dir.is_dir() {
        return Err("Workspace directory does not exist".to_string());
    }
    let out = silent_std_command("gh")
        .current_dir(dir)
        .args(["run", "view", &run_id.to_string(), "--log-failed"])
        .output()
        .map_err(|e| format!("gh run view failed: {e}"))?;
    let raw = if out.status.success() {
        String::from_utf8_lossy(&out.stdout).to_string()
    } else {
        let stderr = String::from_utf8_lossy(&out.stderr).trim().to_string();
        if stderr.is_empty() {
            return Err("Failed fetching GitHub Actions log".to_string());
        }
        stderr
    };
    const MAX_CHARS: usize = 12_000;
    let count = raw.chars().count();
    if count <= MAX_CHARS {
        Ok(raw)
    } else {
        let tail: String = raw.chars().skip(count - MAX_CHARS).collect();
        Ok(format!("… (trimmed to last {MAX_CHARS} chars)\n{tail}"))
    }
}
