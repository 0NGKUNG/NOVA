use crate::models::{FileDiffPreview, RiskAssessment};
use serde_json::Value;
use std::fs;
use std::path::Path;

/// Splits a shell script on top-level command separators (`\n`, `\r`, `;`, `|`, `||`, `&&`)
/// while respecting single and double quotes so patterns like `grep "a | b"` stay intact.
fn split_top_level_segments(input: &str) -> Vec<&str> {
    let mut parts = Vec::new();
    let bytes = input.as_bytes();
    let mut start = 0usize;
    let mut i = 0usize;
    let mut quote: Option<u8> = None;

    while i < bytes.len() {
        let b = bytes[i];
        if let Some(q) = quote {
            if b == b'\\' && q == b'"' && i + 1 < bytes.len() {
                i += 2;
                continue;
            }
            if b == q {
                quote = None;
            }
            i += 1;
            continue;
        }
        match b {
            b'\'' | b'"' => {
                quote = Some(b);
                i += 1;
            }
            b'\n' | b'\r' | b';' | b'|' => {
                let seg = input[start..i].trim();
                if !seg.is_empty() {
                    parts.push(seg);
                }
                i += 1;
                if b == b'|' && i < bytes.len() && bytes[i] == b'|' {
                    i += 1;
                }
                start = i;
            }
            b'&' if i + 1 < bytes.len() && bytes[i + 1] == b'&' => {
                let seg = input[start..i].trim();
                if !seg.is_empty() {
                    parts.push(seg);
                }
                i += 2;
                start = i;
            }
            _ => i += 1,
        }
    }
    if start < input.len() {
        let seg = input[start..].trim();
        if !seg.is_empty() {
            parts.push(seg);
        }
    }
    parts
}

fn normalize_executable_head(raw: &str) -> String {
    let clean =
        raw.trim_matches(|c: char| matches!(c, '(' | ')' | '{' | '}' | '&' | '@' | '\'' | '"'));
    let base = clean.rsplit(['/', '\\']).next().unwrap_or(clean);
    base.strip_suffix(".exe").unwrap_or(base).to_string()
}

fn strip_matching_quotes(s: &str) -> &str {
    let t = s.trim();
    if t.len() >= 2
        && ((t.starts_with('"') && t.ends_with('"')) || (t.starts_with('\'') && t.ends_with('\'')))
    {
        &t[1..t.len() - 1]
    } else {
        t
    }
}

fn push_command_segments(lower: &str, out: &mut Vec<(String, String)>, depth: u8) {
    if depth > 4 {
        return;
    }
    for sub in split_top_level_segments(lower) {
        let mut tokens = sub.split_whitespace().peekable();
        while let Some(&tok) = tokens.peek() {
            let clean = tok.trim_matches(|c: char| {
                matches!(c, '(' | ')' | '{' | '}' | '&' | '@' | '\'' | '"')
            });
            if clean.is_empty() || clean == "&" || (clean.contains('=') && !clean.starts_with('-'))
            {
                tokens.next();
                continue;
            }
            let norm = normalize_executable_head(clean);
            if matches!(
                norm.as_str(),
                "env" | "command" | "builtin" | "time" | "nohup" | "nice" | "exec"
            ) {
                tokens.next();
                continue;
            }
            if norm == "cmd" {
                tokens.next();
                if tokens.peek().is_some_and(|t| *t == "/c" || *t == "/k") {
                    tokens.next();
                }
                continue;
            }

            let rest_tokens: Vec<&str> = tokens.skip(1).collect();
            let rest = rest_tokens.join(" ");
            out.push((norm.clone(), rest.clone()));

            // Unwrap `sudo [flags...] <cmd> ...` so nested risky commands are also inspected.
            if norm == "sudo" {
                let mut idx = 0usize;
                while idx < rest_tokens.len() {
                    let rt = rest_tokens[idx];
                    if rt == "--" {
                        idx += 1;
                        break;
                    }
                    if matches!(rt, "-u" | "-g" | "-c" | "-p" | "-h" | "-r" | "-t" | "-d") {
                        idx += 2;
                        continue;
                    }
                    if rt.starts_with('-') {
                        idx += 1;
                        continue;
                    }
                    break;
                }
                if idx < rest_tokens.len() {
                    let inner = rest_tokens[idx..].join(" ");
                    push_command_segments(&inner, out, depth + 1);
                }
            } else if matches!(norm.as_str(), "sh" | "bash" | "zsh" | "fish" | "dash") {
                // Unwrap `sh -c "..."` / `bash -lc "..."` inner scripts.
                let mut idx = 0usize;
                while idx < rest_tokens.len() {
                    let rt = rest_tokens[idx];
                    if rt == "-c"
                        || rt == "-lc"
                        || (rt.starts_with('-') && !rt.starts_with("--") && rt.ends_with('c'))
                    {
                        if idx + 1 < rest_tokens.len() {
                            let inner_raw = rest_tokens[idx + 1..].join(" ");
                            let inner = strip_matching_quotes(&inner_raw);
                            if !inner.is_empty() {
                                push_command_segments(inner, out, depth + 1);
                            }
                        }
                        break;
                    }
                    if !rt.starts_with('-') {
                        break;
                    }
                    idx += 1;
                }
            }
            break;
        }
    }
}

/// Splits a shell script into logical command segments and returns the normalized executable token
/// of each segment (skipping leading `&`, `cmd /c`, transparent wrappers, env assignments, and punctuation).
fn command_segment_heads(lower: &str) -> Vec<(String, String)> {
    let mut out = Vec::new();
    push_command_segments(lower, &mut out, 0);
    out
}

fn is_rm_recursive_force(rest: &str) -> bool {
    let mut has_recursive = false;
    let mut has_force = false;
    for tok in rest.split_whitespace() {
        if tok == "--" {
            break;
        }
        if tok == "--recursive" {
            has_recursive = true;
        } else if tok == "--force" {
            has_force = true;
        } else if tok.starts_with('-') && !tok.starts_with("--") && tok.len() >= 2 {
            for ch in tok[1..].chars() {
                if ch == 'r' || ch == 'R' {
                    has_recursive = true;
                } else if ch == 'f' {
                    has_force = true;
                }
            }
        }
    }
    has_recursive && has_force
}

fn systemctl_subcommand(rest: &str) -> Option<&str> {
    let tokens: Vec<&str> = rest.split_whitespace().collect();
    let mut i = 0usize;
    while i < tokens.len() {
        let t = tokens[i];
        if t == "--version" || t == "--help" {
            return Some(t);
        }
        if matches!(
            t,
            "-h" | "--host"
                | "-m"
                | "--machine"
                | "-t"
                | "--type"
                | "-p"
                | "--property"
                | "-n"
                | "--lines"
                | "-s"
                | "--signal"
        ) {
            i += 2;
            continue;
        }
        if t.starts_with('-') {
            i += 1;
            continue;
        }
        return Some(t);
    }
    None
}

fn is_systemctl_readonly(rest: &str) -> bool {
    matches!(
        systemctl_subcommand(rest),
        Some(
            "status"
                | "is-active"
                | "is-enabled"
                | "is-failed"
                | "show"
                | "cat"
                | "list-units"
                | "list-unit-files"
                | "list-timers"
                | "list-sockets"
                | "help"
                | "--version"
                | "--help"
        )
    )
}

fn has_file_redirection(lower: &str) -> bool {
    let cleaned = lower
        .replace("2>/dev/null", "")
        .replace("1>/dev/null", "")
        .replace("&>/dev/null", "")
        .replace(">/dev/null", "")
        .replace("2>&1", "");
    cleaned.contains('>')
}

fn is_safe_segment(head: &str, rest: &str) -> bool {
    let first = rest.split_whitespace().next().unwrap_or("");
    let second = rest.split_whitespace().nth(1).unwrap_or("");
    match head {
        "ls" | "dir" | "pwd" | "cat" | "head" | "tail" | "grep" | "egrep" | "fgrep" | "rg"
        | "ag" | "fd" | "which" | "where" | "where.exe" | "type" | "stat" | "file" | "wc"
        | "uname" | "echo" | "printf" | "write-output" | "sort" | "uniq" | "cut" | "tr" | "awk"
        | "column" | "nl" | "rev" | "tac" | "basename" | "dirname" | "realpath" | "readlink"
        | "date" | "id" | "whoami" | "hostname" | "uptime" | "df" | "du" | "free" | "ps"
        | "pgrep" | "lscpu" | "lsblk" | "lsusb" | "lspci" | "ss" | "ip" | "true" | "false"
        | "test" | "[" | "xdg-settings" | "xdg-mime" | "journalctl" | "jq" | "yq" | "bat"
        | "tree" | "less" | "more" | "strings" | "hexdump" | "xxd" | "sha256sum" | "md5sum"
        | "b2sum" | "cmp" | "diff" | "get-childitem" | "get-content" | "get-item"
        | "get-command" | "select-string" | "test-path" => true,
        "find" => !rest
            .split_whitespace()
            .any(|t| matches!(t, "-delete" | "-exec" | "-execdir" | "-ok" | "-okdir")),
        "sed" => !rest.split_whitespace().any(|t| {
            t == "-i" || t == "--in-place" || t.starts_with("-i") || t.starts_with("--in-place=")
        }),
        "systemctl" => is_systemctl_readonly(rest),
        "git" => match first {
            "status" | "diff" | "log" | "show" | "rev-parse" | "ls-files" | "describe" => true,
            "branch" => !rest
                .split_whitespace()
                .skip(1)
                .any(|t| matches!(t, "-d" | "-m" | "-c" | "--delete" | "--move" | "--copy")),
            _ => false,
        },
        "cargo" => matches!(
            first,
            "check" | "test" | "clippy" | "metadata" | "tree" | "-v" | "--version"
        ),
        "npm" | "pnpm" | "yarn" => {
            matches!(first, "test" | "-v" | "--version")
                || (first == "run" && matches!(second, "test" | "build"))
        }
        "node" | "rustc" | "python" | "python3" => matches!(first, "-v" | "--version"),
        "tsc" => rest.split_whitespace().any(|t| t == "--noemit"),
        "luac" => rest.split_whitespace().any(|t| t == "-p"),
        _ => false,
    }
}

/// Evaluates the operational risk of a tool invocation (`run_command`, `write_file`, `edit_file`, etc.)
/// and proposes a clean reusable 1-click allow rule pattern when appropriate.
pub fn assess_tool_risk(
    tool_name: &str,
    command_line: Option<&str>,
    target_file: Option<&str>,
) -> RiskAssessment {
    let mut score: u8 = 10;
    let mut reasons = Vec::new();
    let mut tags = Vec::new();
    let mut suggested_rule_pattern = None;

    let push_tag = |tags: &mut Vec<String>, tag: &str| {
        if !tags.iter().any(|t| t == tag) {
            tags.push(tag.to_string());
        }
    };

    if let Some(cmd) = command_line {
        let trimmed = cmd.trim();
        let lower = trimmed.to_ascii_lowercase();
        let segments = command_segment_heads(&lower);

        // Extract leading executable / subcommand for 1-click rule suggestion
        let parts: Vec<&str> = trimmed.split_whitespace().collect();
        if !parts.is_empty() {
            let prefix = if parts.len() >= 2
                && matches!(
                    parts[0].to_ascii_lowercase().as_str(),
                    "npm" | "npx" | "pnpm" | "yarn" | "cargo" | "git" | "dotnet" | "python" | "uv"
                ) {
                format!("{} {}", parts[0], parts[1])
            } else {
                parts[0].to_string()
            };
            suggested_rule_pattern = Some(prefix);
        }

        // Critical / destructive multi-word patterns
        let critical_markers = [
            (
                "remove-item -recurse -force",
                "Recursive force deletion in PowerShell",
            ),
            ("del /f /s /q", "Recursive silent file deletion"),
            ("format-volume", "Disk volume format command detected"),
            ("clear-disk", "Disk wipe command (`Clear-Disk`) detected"),
            ("git push --force", "Force-push rewrites remote Git history"),
            ("git push -f", "Force-push rewrites remote Git history"),
            ("git reset --hard", "Hard reset discards uncommitted work"),
            (
                "git clean -fd",
                "Deletes untracked workspace files permanently",
            ),
            ("drop database", "Destructive database drop statement"),
            ("drop table", "Destructive table drop statement"),
            (
                "invoke-expression",
                "Dynamic script execution (`Invoke-Expression`)",
            ),
            ("reg delete", "Windows Registry deletion"),
        ];

        for (pat, msg) in critical_markers {
            if lower.contains(pat) {
                score = score.max(92);
                reasons.push(msg.to_string());
                push_tag(&mut tags, "destructive");
            }
        }

        // Segment-head checks (prevents substring false positives like `git add` matching `dd ` or `grep "sudo "` matching `sudo `)
        let is_local_only_http = (lower.contains("127.0.0.1") || lower.contains("localhost"))
            && !lower.contains("https://");

        for (head, rest) in &segments {
            let bin = head.as_str();
            let first = rest.split_whitespace().next().unwrap_or("");

            // Critical disk / dynamic execution / recursive force rm
            if matches!(bin, "format" | "format.com")
                && rest.split_whitespace().any(|arg| {
                    let a = arg.trim_matches(|c: char| c == '"' || c == '\'');
                    a.len() == 2
                        && a.ends_with(':')
                        && a.chars().next().is_some_and(|c| c.is_ascii_alphabetic())
                })
            {
                score = score.max(95);
                reasons.push("Disk format command detected".to_string());
                push_tag(&mut tags, "destructive");
            }
            if bin == "iex" {
                score = score.max(92);
                reasons.push("Dynamic remote/string script execution (`iex`)".to_string());
                push_tag(&mut tags, "destructive");
            }
            if bin == "rm" {
                if is_rm_recursive_force(rest) {
                    score = score.max(92);
                    reasons.push("Recursive force deletion (`rm -rf`)".to_string());
                    push_tag(&mut tags, "destructive");
                } else {
                    score = score.max(45);
                    reasons.push("Deletes files from disk (`rm`)".to_string());
                    push_tag(&mut tags, "fs-delete");
                }
                continue;
            }

            // High-risk privilege / package / service / process / permission / network / remote / disk
            match bin {
                "sudo" => {
                    score = score.max(68);
                    reasons.push("Runs command with elevated privileges (`sudo`)".to_string());
                    push_tag(&mut tags, "privilege");
                }
                "pacman" => {
                    score = score.max(68);
                    reasons.push("Arch system package operation (`pacman`)".to_string());
                    push_tag(&mut tags, "system-pkg");
                }
                "yay" => {
                    score = score.max(68);
                    reasons.push("AUR package operation (`yay`)".to_string());
                    push_tag(&mut tags, "system-pkg");
                }
                "paru" => {
                    score = score.max(68);
                    reasons.push("AUR package operation (`paru`)".to_string());
                    push_tag(&mut tags, "system-pkg");
                }
                "systemctl" => {
                    if !is_systemctl_readonly(rest) {
                        score = score.max(68);
                        reasons.push("Modifies systemd service state".to_string());
                        push_tag(&mut tags, "service");
                    }
                }
                "pkill" => {
                    score = score.max(68);
                    reasons.push("Terminates running processes (`pkill`)".to_string());
                    push_tag(&mut tags, "process-kill");
                }
                "killall" => {
                    score = score.max(68);
                    reasons.push("Terminates running processes (`killall`)".to_string());
                    push_tag(&mut tags, "process-kill");
                }
                "chmod" => {
                    score = score.max(68);
                    reasons.push("Changes filesystem permissions".to_string());
                    push_tag(&mut tags, "fs-perm");
                }
                "chown" => {
                    score = score.max(68);
                    reasons.push("Changes filesystem ownership".to_string());
                    push_tag(&mut tags, "fs-perm");
                }
                "curl" | "wget" => {
                    if !is_local_only_http {
                        score = score.max(68);
                        reasons.push(format!("External network transfer (`{bin}`)"));
                        push_tag(&mut tags, "network");
                    }
                }
                "invoke-webrequest" => {
                    if !is_local_only_http {
                        score = score.max(68);
                        reasons.push("External HTTP request".to_string());
                        push_tag(&mut tags, "network");
                    }
                }
                "invoke-restmethod" => {
                    if !is_local_only_http {
                        score = score.max(68);
                        reasons.push("External REST API call".to_string());
                        push_tag(&mut tags, "network");
                    }
                }
                "dd" => {
                    score = score.max(68);
                    reasons.push("Low-level disk/block write (`dd`)".to_string());
                    push_tag(&mut tags, "destructive");
                }
                b if b == "mkfs" || b.starts_with("mkfs.") => {
                    score = score.max(68);
                    reasons.push("Filesystem format command (`mkfs`)".to_string());
                    push_tag(&mut tags, "destructive");
                }
                "winget" => {
                    score = score.max(68);
                    reasons.push("System package installation/modification".to_string());
                    push_tag(&mut tags, "system-pkg");
                }
                "choco" => {
                    score = score.max(68);
                    reasons.push("Chocolatey system package operation".to_string());
                    push_tag(&mut tags, "system-pkg");
                }
                "stop-process" | "taskkill" => {
                    score = score.max(68);
                    reasons.push("Terminates OS processes".to_string());
                    push_tag(&mut tags, "process-kill");
                }
                "ssh" => {
                    score = score.max(68);
                    reasons.push("Remote shell connection".to_string());
                    push_tag(&mut tags, "remote");
                }
                "scp" => {
                    score = score.max(68);
                    reasons.push("Remote file transfer".to_string());
                    push_tag(&mut tags, "remote");
                }
                "mv" => {
                    score = score.max(45);
                    reasons.push("Moves or overwrites files (`mv`)".to_string());
                    push_tag(&mut tags, "fs-write");
                }
                "move-item" => {
                    score = score.max(45);
                    reasons.push("Moves or renames filesystem entries".to_string());
                    push_tag(&mut tags, "fs-write");
                }
                "new-item" => {
                    score = score.max(45);
                    reasons.push("Creates filesystem entries".to_string());
                    push_tag(&mut tags, "fs-write");
                }
                "git" => match first {
                    "push" => {
                        score = score.max(65);
                        reasons.push("Pushes commits to remote repository".to_string());
                        push_tag(&mut tags, "git-remote");
                    }
                    "commit" => {
                        score = score.max(45);
                        reasons.push("Creates a Git commit".to_string());
                        push_tag(&mut tags, "git-write");
                    }
                    "checkout" => {
                        score = score.max(45);
                        reasons.push("Switches branches or overwrites working files".to_string());
                        push_tag(&mut tags, "git-write");
                    }
                    _ => {}
                },
                "npm" | "npm.cmd" => match first {
                    "publish" => {
                        score = score.max(68);
                        reasons.push("Publishes package to registry".to_string());
                        push_tag(&mut tags, "publish");
                    }
                    "install" => {
                        score = score.max(45);
                        reasons.push("Installs or modifies Node dependencies".to_string());
                        push_tag(&mut tags, "deps");
                    }
                    _ => {}
                },
                "pnpm" if first == "install" => {
                    score = score.max(45);
                    reasons.push("Installs or modifies pnpm dependencies".to_string());
                    push_tag(&mut tags, "deps");
                }
                "cargo" => match first {
                    "publish" => {
                        score = score.max(68);
                        reasons.push("Publishes crate to registry".to_string());
                        push_tag(&mut tags, "publish");
                    }
                    "add" => {
                        score = score.max(45);
                        reasons.push("Modifies Rust Cargo dependencies".to_string());
                        push_tag(&mut tags, "deps");
                    }
                    _ => {}
                },
                "pip" | "pip3" if first == "install" => {
                    score = score.max(45);
                    reasons.push("Installs Python packages".to_string());
                    push_tag(&mut tags, "deps");
                }
                _ => {}
            }
        }

        // Known safe single- or multi-segment read-only / filter / test / check commands
        if score <= 15
            && !segments.is_empty()
            && !has_file_redirection(&lower)
            && segments.iter().all(|(h, r)| is_safe_segment(h, r))
        {
            score = 5;
            reasons.push("Verified read-only inspection or local test/check command".to_string());
            push_tag(&mut tags, "read-or-test");
        } else if reasons.is_empty() {
            score = 35;
            reasons.push("Shell command execution in workspace".to_string());
            push_tag(&mut tags, "shell");
        }
    } else if matches!(
        tool_name,
        "read_file" | "view_file" | "grep_search" | "find_by_name" | "list_dir"
    ) {
        score = 3;
        reasons.push("Read-only workspace inspection".to_string());
        tags.push("read-only".to_string());
    } else if matches!(
        tool_name,
        "write_file" | "edit_file" | "Write" | "Edit" | "MultiEdit"
    ) {
        score = 30;
        if let Some(fp) = target_file {
            let lower_fp = fp.to_ascii_lowercase();
            if lower_fp.contains(".env")
                || lower_fp.contains("credentials")
                || lower_fp.contains(".gemini\\config")
                || lower_fp.contains(".gemini/config")
                || lower_fp.contains("id_rsa")
            {
                score = 82;
                reasons.push(format!(
                    "Modifies sensitive config or credential file: {fp}"
                ));
                tags.push("sensitive-file".to_string());
            } else {
                reasons.push(format!("Edits workspace file: {fp}"));
                tags.push("file-edit".to_string());
            }
            suggested_rule_pattern = Path::new(fp)
                .parent()
                .map(|p| p.to_string_lossy().to_string());
        } else {
            reasons.push("Modifies file on disk".to_string());
            tags.push("file-edit".to_string());
        }
    } else {
        score = 20;
        reasons.push(format!("Agent tool invocation: {tool_name}"));
        tags.push("tool".to_string());
        suggested_rule_pattern = Some(tool_name.to_string());
    }

    let level = match score {
        0..=10 => "safe",
        11..=29 => "low",
        30..=59 => "medium",
        60..=84 => "high",
        _ => "critical",
    }
    .to_string();

    RiskAssessment {
        level,
        score,
        reasons,
        tags,
        suggested_rule_pattern,
    }
}

fn unwrap_str_arg(tool_args: &Value, keys: &[&str]) -> Option<String> {
    for k in keys {
        if let Some(v) = tool_args.get(*k) {
            if let Some(s) = v.as_str() {
                let trimmed = s.trim();
                if trimmed.starts_with('"') && trimmed.ends_with('"') {
                    if let Ok(unwrapped) = serde_json::from_str::<String>(trimmed) {
                        return Some(unwrapped);
                    }
                }
                return Some(s.to_string());
            }
        }
    }
    None
}

fn unwrap_bool_arg(tool_args: &Value, key: &str) -> bool {
    if let Some(v) = tool_args.get(key) {
        if let Some(b) = v.as_bool() {
            return b;
        }
        if let Some(s) = v.as_str() {
            return s.trim().trim_matches('"').eq_ignore_ascii_case("true");
        }
    }
    false
}

/// Computes a bounded unified diff preview for `write_file` / `edit_file` / `Edit` / `Write` calls,
/// working both BEFORE execution (`PreToolUse`), AFTER execution (`PostToolUse`), and from `transcript.jsonl`.
pub fn build_file_diff_preview(
    tool_name: &str,
    target_file: Option<&str>,
    tool_args: &Value,
) -> Option<FileDiffPreview> {
    let resolved_path = target_file.map(|s| s.to_string()).or_else(|| {
        unwrap_str_arg(
            tool_args,
            &["Path", "TargetFile", "file_path", "AbsolutePath"],
        )
    })?;
    let path_str = resolved_path.trim();
    if path_str.is_empty() {
        return None;
    }

    let existing = fs::read_to_string(path_str).unwrap_or_default();
    let mut undo_pair: Option<(String, String)> = None;

    let mut dp = match tool_name {
        "edit_file" | "Edit" | "replace_file_content" => {
            let target = unwrap_str_arg(tool_args, &["Target", "TargetContent", "old_string"])?;
            let replacement = unwrap_str_arg(
                tool_args,
                &["Replacement", "ReplacementContent", "new_string"],
            )
            .unwrap_or_default();
            if target.len() <= 64_000 && replacement.len() <= 64_000 {
                undo_pair = Some((target.clone(), replacement.clone()));
            }
            if !existing.is_empty() && existing.contains(&target) {
                // PreToolUse: file still contains `target`
                let proposed = existing.replacen(&target, &replacement, 1);
                render_line_diff(path_str, &existing, &proposed)
            } else if !existing.is_empty()
                && !replacement.is_empty()
                && existing.contains(&replacement)
            {
                // PostToolUse / Transcript hydration: file already contains `replacement` -> recover exact line numbers & context!
                let prior = existing.replacen(&replacement, &target, 1);
                render_line_diff(path_str, &prior, &existing)
            } else {
                render_line_diff(path_str, &target, &replacement)
            }
        }
        "write_file" | "Write" | "write_to_file" => {
            let content = unwrap_str_arg(tool_args, &["Content", "CodeContent", "content"])?;
            let is_append = unwrap_bool_arg(tool_args, "Append");
            let next = if is_append {
                format!("{existing}{content}")
            } else {
                content
            };
            if !is_append && existing == next {
                // PostToolUse / Transcript hydration where file already matches written content
                if next.len() <= 64_000 {
                    undo_pair = Some((String::new(), next.clone()));
                }
                render_line_diff(path_str, "", &next)
            } else {
                if existing.len() <= 64_000 && next.len() <= 64_000 {
                    undo_pair = Some((existing.clone(), next.clone()));
                }
                render_line_diff(path_str, &existing, &next)
            }
        }
        _ => return None,
    };

    if let Some((ut, ur)) = undo_pair {
        dp.undo_target = Some(ut);
        dp.undo_replacement = Some(ur);
    }
    Some(dp)
}

pub fn render_line_diff(file_path: &str, old_text: &str, new_text: &str) -> FileDiffPreview {
    let old_lines: Vec<&str> = old_text.lines().collect();
    let new_lines: Vec<&str> = new_text.lines().collect();

    // Cap diff computation to keep UI snappy even on huge files
    if old_lines.len() > 2500 || new_lines.len() > 2500 {
        let added = new_lines.len().saturating_sub(old_lines.len());
        let removed = old_lines.len().saturating_sub(new_lines.len());
        return FileDiffPreview {
            file_path: file_path.to_string(),
            added_lines: added.max(1),
            removed_lines: removed,
            unified_diff: format!(
                "--- a/{file_path}\n+++ b/{file_path}\n@@ Large file ({} -> {} lines) @@",
                old_lines.len(),
                new_lines.len()
            ),
            timestamp: chrono::Utc::now().to_rfc3339(),
            start_line: Some(1),
            undo_target: None,
            undo_replacement: None,
            reverted: false,
        };
    }

    // Prefix + Suffix trimming for clean focused unified hunks
    let mut prefix = 0;
    while prefix < old_lines.len()
        && prefix < new_lines.len()
        && old_lines[prefix] == new_lines[prefix]
    {
        prefix += 1;
    }

    let mut old_end = old_lines.len();
    let mut new_end = new_lines.len();
    while old_end > prefix && new_end > prefix && old_lines[old_end - 1] == new_lines[new_end - 1] {
        old_end -= 1;
        new_end -= 1;
    }

    let ctx_start = prefix.saturating_sub(3);
    let old_ctx_end = (old_end + 3).min(old_lines.len());
    let new_ctx_end = (new_end + 3).min(new_lines.len());

    let removed_lines = old_end.saturating_sub(prefix);
    let added_lines = new_end.saturating_sub(prefix);

    let mut out = Vec::new();
    out.push(format!("--- a/{file_path}"));
    out.push(format!("+++ b/{file_path}"));
    out.push(format!(
        "@@ -{},{} +{},{} @@",
        ctx_start + 1,
        old_ctx_end.saturating_sub(ctx_start),
        ctx_start + 1,
        new_ctx_end.saturating_sub(ctx_start)
    ));

    for line in &old_lines[ctx_start..prefix] {
        out.push(format!(" {line}"));
    }
    for line in &old_lines[prefix..old_end] {
        if out.len() < 160 {
            out.push(format!("-{line}"));
        }
    }
    for line in &new_lines[prefix..new_end] {
        if out.len() < 260 {
            out.push(format!("+{line}"));
        }
    }
    let suffix_count = old_ctx_end.saturating_sub(old_end);
    for i in 0..suffix_count {
        if let Some(line) = old_lines.get(old_end + i) {
            if out.len() < 280 {
                out.push(format!(" {line}"));
            }
        }
    }

    FileDiffPreview {
        file_path: file_path.to_string(),
        added_lines,
        removed_lines,
        unified_diff: out.join("\n"),
        timestamp: chrono::Utc::now().to_rfc3339(),
        start_line: Some((prefix + 1) as u32),
        undo_target: None,
        undo_replacement: None,
        reverted: false,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn risk_analyzer_flags_destructive_and_safe_commands() {
        let safe = assess_tool_risk("run_command", Some("git status"), None);
        assert_eq!(safe.level, "safe");

        let crit = assess_tool_risk("run_command", Some("git push --force origin main"), None);
        assert_eq!(crit.level, "critical");
        assert!(crit.score >= 90);

        // Regression: `--output-format stream-json` MUST NOT trigger "Disk format command detected"
        let flag_cmd = assess_tool_risk(
            "run_command",
            Some("agy.exe --dangerously-skip-permissions --output-format stream-json -p \"hi\""),
            None,
        );
        assert!(
            flag_cmd.score < 50,
            "unexpected high score: {}",
            flag_cmd.score
        );
        assert!(!flag_cmd.reasons.iter().any(|r| r.contains("Disk format")));

        // Real disk format command MUST still trigger critical
        let real_fmt = assess_tool_risk("run_command", Some("format D: /q"), None);
        assert_eq!(real_fmt.level, "critical");
        assert!(real_fmt.score >= 90);

        // Piped & chained read-only commands MUST classify as safe
        let piped = assess_tool_risk(
            "run_command",
            Some(r#"grep -n -C 8 "window.urgent" /usr/share/hypr/stubs/hl.meta.lua | head -n 40"#),
            None,
        );
        assert_eq!(piped.level, "safe", "piped grep score={}", piped.score);
        assert!(piped.score <= 10);

        let chained = assess_tool_risk(
            "run_command",
            Some("ls -la ~/.config/hypr/ && xdg-settings get default-web-browser"),
            None,
        );
        assert_eq!(chained.level, "safe", "chained ls score={}", chained.score);

        // Substring false positives MUST NOT trigger high/medium risk
        let git_add = assess_tool_risk("run_command", Some("git add src/risk.rs"), None);
        assert!(
            git_add.score < 60,
            "git add hit false positive: {}",
            git_add.score
        );

        let grep_sudo = assess_tool_risk("run_command", Some(r#"grep -n "sudo " README.md"#), None);
        assert_eq!(
            grep_sudo.level, "safe",
            "grep sudo score={}",
            grep_sudo.score
        );

        let grep_rm = assess_tool_risk("run_command", Some(r#"grep -n "rm " src/risk.rs"#), None);
        assert_eq!(grep_rm.level, "safe", "grep rm score={}", grep_rm.score);

        // Read-only vs mutating systemctl
        let sc_status = assess_tool_risk(
            "run_command",
            Some("systemctl --user status nova-daemon.service"),
            None,
        );
        assert_eq!(
            sc_status.level, "safe",
            "systemctl status score={}",
            sc_status.score
        );

        let sc_restart = assess_tool_risk(
            "run_command",
            Some("systemctl --user restart nova-daemon.service"),
            None,
        );
        assert_eq!(
            sc_restart.level, "high",
            "systemctl restart score={}",
            sc_restart.score
        );
        assert!(sc_restart.score >= 60);

        // git push, rm -rf, wrapped sudo via sh -c, and file redirection
        let push = assess_tool_risk("run_command", Some("git push origin main"), None);
        assert_eq!(push.level, "high", "git push score={}", push.score);
        assert!(push.score >= 60);

        let rm_rf = assess_tool_risk("run_command", Some("rm -rf /tmp/foo"), None);
        assert_eq!(rm_rf.level, "critical");
        assert!(rm_rf.score >= 90);

        let wrapped = assess_tool_risk("run_command", Some(r#"sh -c "sudo pacman -Syu""#), None);
        assert_eq!(
            wrapped.level, "high",
            "wrapped sudo score={}",
            wrapped.score
        );
        assert!(wrapped.score >= 60);

        let redir = assess_tool_risk("run_command", Some("echo hi > out.txt"), None);
        assert_ne!(redir.level, "safe", "redirection should not be safe");
        assert_eq!(redir.score, 35);
    }

    #[test]
    fn unified_diff_renders_clean_hunk() {
        let diff = render_line_diff(
            "src/main.ts",
            "const a = 1;\nconst b = 2;\n",
            "const a = 1;\nconst b = 42;\n",
        );
        assert_eq!(diff.added_lines, 1);
        assert_eq!(diff.removed_lines, 1);
        assert!(diff.unified_diff.contains("-const b = 2;"));
        assert!(diff.unified_diff.contains("+const b = 42;"));
    }

    #[test]
    fn edit_file_preview_works_without_existing_file() {
        let args = json!({
            "Target": "oldCall()",
            "Replacement": "newNovaCall()"
        });
        let preview = build_file_diff_preview("edit_file", Some("demo.ts"), &args).unwrap();
        assert_eq!(preview.added_lines, 1);
        assert_eq!(preview.removed_lines, 1);
    }
}
