use super::schema::{LivePostAction, LiveToolOutcome};
use serde_json::{json, Value};
use std::process::{Command, Stdio};

fn find_first_available(candidates: &[&str]) -> Option<&'static str> {
    for &bin in candidates {
        let ok = Command::new("which")
            .arg(bin)
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .status()
            .map(|s| s.success())
            .unwrap_or(false);
        if ok {
            // Convert matched literal slice back to static lifetime via match.
            return Some(match bin {
                "zen-browser" => "zen-browser",
                "zen" => "zen",
                "firefox" => "firefox",
                "chromium" => "chromium",
                "google-chrome-stable" => "google-chrome-stable",
                "brave" => "brave",
                "vivaldi" => "vivaldi",
                "kitty" => "kitty",
                "code" => "code",
                "nautilus" => "nautilus",
                "dolphin" => "dolphin",
                "thunar" => "thunar",
                "spotify" => "spotify",
                "discord" => "discord",
                "vesktop" => "vesktop",
                "obsidian" => "obsidian",
                "steam" => "steam",
                "gnome-calculator" => "gnome-calculator",
                "kcalc" => "kcalc",
                _ => continue,
            });
        }
    }
    None
}

pub fn resolve_safe_app_binary(raw: &str) -> Option<&'static str> {
    let key = raw.trim().to_ascii_lowercase();
    let candidates: &[&str] = match key.as_str() {
        "zen" | "zen-browser" | "zen browser" => &["zen-browser", "zen", "firefox"],
        "firefox" | "browser" => &["zen-browser", "chromium", "brave", "firefox"],
        "chromium" | "chrome" => &["chromium", "google-chrome-stable", "brave", "firefox"],
        "brave" => &["brave", "chromium", "firefox"],
        "vivaldi" => &["vivaldi", "chromium", "firefox"],
        "kitty" | "terminal" | "term" => &["kitty"],
        "code" | "vscode" | "vs code" | "editor" => &["code"],
        "files" | "file manager" | "explorer" | "nautilus" => &["nautilus", "dolphin", "thunar"],
        "dolphin" => &["dolphin", "nautilus", "thunar"],
        "thunar" => &["thunar", "nautilus", "dolphin"],
        "spotify" | "music" => &["spotify"],
        "discord" | "vesktop" => &["vesktop", "discord"],
        "obsidian" | "notes" => &["obsidian"],
        "steam" => &["steam"],
        "calculator" | "calc" => &["gnome-calculator", "kcalc"],
        _ => return None,
    };
    find_first_available(candidates)
}

fn spawn_detached_app(bin: &str) -> Result<(), String> {
    let mut cmd = Command::new("setsid");
    super::apply_session_env(&mut cmd);
    cmd.arg("-f")
        .arg(bin)
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null());
    cmd.spawn()
        .map(|_| ())
        .map_err(|e| format!("Failed launching {bin}: {e}"))
}

fn percent_encode_query(raw: &str) -> String {
    let mut out = String::with_capacity(raw.len() * 2);
    for b in raw.trim().bytes() {
        match b {
            b'A'..=b'Z' | b'a'..=b'z' | b'0'..=b'9' | b'-' | b'_' | b'.' | b'~' => {
                out.push(b as char);
            }
            b' ' => out.push('+'),
            other => {
                out.push('%');
                out.push_str(&format!("{other:02X}"));
            }
        }
    }
    out
}

pub fn build_open_target_url(args: &Value) -> Result<String, String> {
    if let Some(q) = args
        .get("youtube_search")
        .and_then(Value::as_str)
        .map(str::trim)
        .filter(|s| !s.is_empty())
    {
        return Ok(format!(
            "https://www.youtube.com/results?search_query={}",
            percent_encode_query(q)
        ));
    }
    if let Some(url) = args
        .get("url")
        .and_then(Value::as_str)
        .map(str::trim)
        .filter(|s| !s.is_empty())
    {
        return Ok(url.to_string());
    }
    if let Some(site) = args
        .get("site")
        .and_then(Value::as_str)
        .map(str::trim)
        .filter(|s| !s.is_empty())
    {
        let mapped = match site.to_ascii_lowercase().as_str() {
            "youtube" | "yt" | "ยูทูบ" | "ยูทูป" => "https://www.youtube.com",
            "github" | "gh" => "https://github.com",
            "chatgpt" => "https://chatgpt.com",
            "gmail" | "mail" => "https://mail.google.com",
            "google" => "https://www.google.com",
            "docs" | "google docs" => "https://docs.google.com",
            "drive" | "google drive" => "https://drive.google.com",
            "maps" | "google maps" => "https://maps.google.com",
            "netflix" => "https://www.netflix.com",
            "spotify" => "https://open.spotify.com",
            other => {
                return Err(format!(
                    "Unknown site '{other}'. Pass a full https:// URL instead."
                ));
            }
        };
        return Ok(mapped.to_string());
    }
    Err("Provide youtube_search, site, or an https:// url.".to_string())
}

pub fn resolve_project_dir_in_home(project: Option<&str>) -> Result<std::path::PathBuf, String> {
    let home = std::env::var_os("HOME")
        .map(std::path::PathBuf::from)
        .ok_or_else(|| "HOME directory is not set.".to_string())?;
    let Some(raw) = project.map(str::trim).filter(|s| !s.is_empty()) else {
        return Ok(home);
    };
    if raw.eq_ignore_ascii_case("home") || raw == "~" {
        return Ok(home);
    }
    if raw.contains('/') || raw.contains('\\') || raw.contains("..") || raw.starts_with('.') {
        return Err("Project must be a plain folder name inside ~/Projects.".to_string());
    }
    let projects_root = home.join("Projects");
    if let Ok(entries) = std::fs::read_dir(&projects_root) {
        let needle = raw.to_ascii_lowercase();
        for entry in entries.flatten() {
            let path = entry.path();
            if path.is_dir() {
                if let Some(name) = path.file_name().and_then(|n| n.to_str()) {
                    if name.to_ascii_lowercase() == needle {
                        return Ok(path);
                    }
                }
            }
        }
    }
    Err(format!("Project '{raw}' was not found inside ~/Projects."))
}

fn apply_wpctl_volume(args: &Value) -> Result<String, String> {
    let mut actions = Vec::new();

    if let Some(mute) = args.get("mute").and_then(Value::as_bool) {
        let ok = Command::new("wpctl")
            .args([
                "set-mute",
                "@DEFAULT_AUDIO_SINK@",
                if mute { "1" } else { "0" },
            ])
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .status()
            .map(|s| s.success())
            .unwrap_or(false);
        if !ok {
            return Err("wpctl failed changing mute state.".to_string());
        }
        actions.push(if mute { "muted" } else { "unmuted" }.to_string());
    }

    if let Some(pct) = args.get("percent").and_then(Value::as_i64) {
        let clamped = pct.clamp(0, 100);
        let val_arg = format!("{clamped}%");
        let ok = Command::new("wpctl")
            .args(["set-volume", "-l", "1", "@DEFAULT_AUDIO_SINK@", &val_arg])
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .status()
            .map(|s| s.success())
            .unwrap_or(false);
        if !ok {
            return Err("wpctl failed setting volume.".to_string());
        }
        actions.push(format!("volume set to {clamped}%"));
    } else if let Some(delta) = args.get("delta_percent").and_then(Value::as_i64) {
        let clamped = delta.clamp(-50, 50);
        if clamped != 0 {
            let val_arg = if clamped > 0 {
                format!("{clamped}%+")
            } else {
                format!("{}%-", clamped.abs())
            };
            let ok = Command::new("wpctl")
                .args(["set-volume", "-l", "1", "@DEFAULT_AUDIO_SINK@", &val_arg])
                .stdout(Stdio::null())
                .stderr(Stdio::null())
                .status()
                .map(|s| s.success())
                .unwrap_or(false);
            if !ok {
                return Err("wpctl failed adjusting volume.".to_string());
            }
            actions.push(format!("volume adjusted by {clamped:+}%"));
        }
    }

    if actions.is_empty() {
        return Err("Provide percent, delta_percent, or mute.".to_string());
    }
    Ok(actions.join(", "))
}

pub(super) fn exec_system_tool(
    core: &crate::state::AppCore,
    call: &super::schema::LiveFunctionCall,
) -> LiveToolOutcome {
    match call.name.as_str() {
        "start_recording" => {
            let title = call
                .args
                .get("title")
                .and_then(Value::as_str)
                .map(str::trim)
                .filter(|s| !s.is_empty())
                .map(str::to_string);
            let diarize = call
                .args
                .get("diarize")
                .and_then(Value::as_bool)
                .unwrap_or(false);
            LiveToolOutcome {
                response: json!({
                    "ok": true,
                    "message": "Switching to audio recording right after you finish this sentence. Tell the user briefly that recording is starting and they can press Super+Space to stop."
                }),
                post_action: Some(LivePostAction::StartRecording { title, diarize }),
                summary: if diarize {
                    "Start recording (speaker labels)".to_string()
                } else {
                    "Start recording".to_string()
                },
                inline_image: None,
            }
        }
        "remember_fact" => {
            let fact = call
                .args
                .get("fact")
                .and_then(Value::as_str)
                .unwrap_or("")
                .trim();
            match crate::chat::memory::add_memory_fact(fact) {
                Ok(_) => {
                    let _ = core.events_tx.send(json!({
                        "type": "memory_updated",
                        "addedFacts": [fact],
                    }));
                    LiveToolOutcome {
                        response: json!({ "ok": true, "saved": fact }),
                        post_action: None,
                        summary: format!("Remember: {fact}"),
                        inline_image: None,
                    }
                }
                Err(e) => LiveToolOutcome {
                    response: json!({ "ok": false, "error": e }),
                    post_action: None,
                    summary: format!("Remember failed: {e}"),
                    inline_image: None,
                },
            }
        }
        "forget_memory" => {
            let kw = call
                .args
                .get("keyword")
                .and_then(Value::as_str)
                .unwrap_or("")
                .trim();
            match crate::chat::memory::forget_memory_matching(kw) {
                Ok((_, removed)) => {
                    if removed > 0 {
                        let _ = core.events_tx.send(json!({
                            "type": "memory_updated",
                            "removed": removed,
                        }));
                    }
                    LiveToolOutcome {
                        response: json!({ "ok": true, "removed": removed }),
                        post_action: None,
                        summary: format!("Forget '{kw}' ({removed})"),
                        inline_image: None,
                    }
                }
                Err(e) => LiveToolOutcome {
                    response: json!({ "ok": false, "error": e }),
                    post_action: None,
                    summary: format!("Forget failed: {e}"),
                    inline_image: None,
                },
            }
        }
        "set_volume" => match apply_wpctl_volume(&call.args) {
            Ok(msg) => LiveToolOutcome {
                response: json!({ "ok": true, "result": msg }),
                post_action: None,
                summary: msg,
                inline_image: None,
            },
            Err(e) => LiveToolOutcome {
                response: json!({ "ok": false, "error": e }),
                post_action: None,
                summary: e,
                inline_image: None,
            },
        },
        "open_app" => {
            let app = call
                .args
                .get("app")
                .and_then(Value::as_str)
                .unwrap_or("")
                .trim();
            let Some(bin) = resolve_safe_app_binary(app) else {
                return LiveToolOutcome {
                    response: json!({ "ok": false, "error": format!("App '{app}' is not in the allowed launcher list.") }),
                    post_action: None,
                    summary: format!("Blocked/unknown app: {app}"),
                    inline_image: None,
                };
            };
            match spawn_detached_app(bin) {
                Ok(()) => LiveToolOutcome {
                    response: json!({ "ok": true, "launched": bin }),
                    post_action: None,
                    summary: format!("Opened {bin}"),
                    inline_image: None,
                },
                Err(e) => LiveToolOutcome {
                    response: json!({ "ok": false, "error": e }),
                    post_action: None,
                    summary: e,
                    inline_image: None,
                },
            }
        }
        "open_url" => match build_open_target_url(&call.args) {
            Ok(target) => match crate::system_tools::open_url_or_path(&target) {
                Ok(()) => LiveToolOutcome {
                    response: json!({ "ok": true, "opened": target }),
                    post_action: None,
                    summary: format!("Opened URL: {target}"),
                    inline_image: None,
                },
                Err(e) => LiveToolOutcome {
                    response: json!({ "ok": false, "error": e }),
                    post_action: None,
                    summary: e,
                    inline_image: None,
                },
            },
            Err(e) => LiveToolOutcome {
                response: json!({ "ok": false, "error": e }),
                post_action: None,
                summary: e,
                inline_image: None,
            },
        },
        "open_agy_terminal" => {
            let project = call.args.get("project").and_then(Value::as_str);
            let dir = match resolve_project_dir_in_home(project) {
                Ok(d) => d,
                Err(e) => {
                    return LiveToolOutcome {
                        response: json!({ "ok": false, "error": e }),
                        post_action: None,
                        summary: e,
                        inline_image: None,
                    };
                }
            };
            let agy_path = nova_platform::env::resolve_user_bin("agy");
            let prompt = call
                .args
                .get("prompt")
                .and_then(Value::as_str)
                .map(str::trim)
                .filter(|s| !s.is_empty());
            let mut cmd = Command::new("setsid");
            super::apply_session_env(&mut cmd);
            cmd.arg("-f").arg("kitty").current_dir(&dir).arg(&agy_path);
            if let Some(p) = prompt {
                cmd.arg("-i").arg(p);
            }
            cmd.stdin(Stdio::null())
                .stdout(Stdio::null())
                .stderr(Stdio::null());
            let proj_label = dir
                .file_name()
                .and_then(|n| n.to_str())
                .unwrap_or("home")
                .to_string();
            match cmd.spawn() {
                Ok(_) => LiveToolOutcome {
                    response: json!({
                        "ok": true,
                        "opened": "new kitty window running agy",
                        "project": proj_label,
                        "workspacePath": dir.to_string_lossy().to_string(),
                    }),
                    post_action: None,
                    summary: format!("Opened AGY terminal ({proj_label})"),
                    inline_image: None,
                },
                Err(e) => LiveToolOutcome {
                    response: json!({ "ok": false, "error": format!("Failed launching kitty agy: {e}") }),
                    post_action: None,
                    summary: format!("AGY terminal failed: {e}"),
                    inline_image: None,
                },
            }
        }
        "send_agy_prompt" => {
            let prompt = call
                .args
                .get("prompt")
                .and_then(Value::as_str)
                .unwrap_or("")
                .trim();
            if prompt.is_empty() {
                return LiveToolOutcome {
                    response: json!({ "ok": false, "error": "Prompt cannot be empty." }),
                    post_action: None,
                    summary: "AGY prompt was empty".to_string(),
                    inline_image: None,
                };
            }
            let project = call.args.get("project").and_then(Value::as_str);
            let raw_model = call
                .args
                .get("model")
                .and_then(Value::as_str)
                .map(str::trim)
                .filter(|s| !s.is_empty());
            let resolved_model: Option<String> =
                raw_model.map(|m| match m.to_ascii_lowercase().as_str() {
                    "helium" => "gemini-helium-high".to_string(),
                    "neon" => "gemini-4-neon-high".to_string(),
                    "carbon" => "gemini-carbon-high".to_string(),
                    "hydrogen" => "gemini-hydrogen-high".to_string(),
                    "orchestrator" => "gemini-pro-orchestrator".to_string(),
                    _ => m.to_string(),
                });
            let dir = match resolve_project_dir_in_home(project) {
                Ok(d) => d,
                Err(e) => {
                    return LiveToolOutcome {
                        response: json!({ "ok": false, "error": e }),
                        post_action: None,
                        summary: e,
                        inline_image: None,
                    };
                }
            };
            let dir_str = dir.to_string_lossy().to_string();
            let proj_label = dir
                .file_name()
                .and_then(|n| n.to_str())
                .unwrap_or("home")
                .to_string();
            match core.dispatch_agent_prompt(crate::state::DispatchPromptParams {
                workspace_path: &dir_str,
                conversation_id: None,
                prompt,
                model: resolved_model.as_deref(),
                effort: None,
                requested_provider: Some("agy"),
                requested_permission_preset: None,
                requested_sandbox: None,
                requested_approval: None,
                sandbox_enabled: None,
                extra_dirs: None,
                custom_agent: None,
                remote_agent: None,
                remote_project: None,
                new_project: None,
                disable_slash_commands: None,
                json_schema: None,
                service_tier: None,
                orchestrator_planner: None,
                orchestrator_executor: None,
                image_data_url: None,
                images: None,
                files: None,
                use_worktree: None,
                worktree_branch: None,
            }) {
                Ok(res) => LiveToolOutcome {
                    response: json!({
                        "ok": true,
                        "project": proj_label,
                        "workspacePath": dir_str,
                        "session": res.get("sessionId").or_else(|| res.get("conversationId")),
                        "message": "Dispatched to AGY agent session. Tell the user briefly that AGY is working on it."
                    }),
                    post_action: None,
                    summary: format!("Sent AGY prompt ({proj_label})"),
                    inline_image: None,
                },
                Err(e) => LiveToolOutcome {
                    response: json!({ "ok": false, "error": e }),
                    post_action: None,
                    summary: format!("AGY dispatch failed: {e}"),
                    inline_image: None,
                },
            }
        }
        "media_control" => {
            let action = call
                .args
                .get("action")
                .and_then(Value::as_str)
                .unwrap_or("");
            let pctl_arg = match action {
                "play_pause" => "play-pause",
                "next" => "next",
                "previous" => "previous",
                other => {
                    return LiveToolOutcome {
                        response: json!({ "ok": false, "error": format!("Unknown media action '{other}'.") }),
                        post_action: None,
                        summary: format!("Unknown media action: {other}"),
                        inline_image: None,
                    };
                }
            };
            let ok = Command::new("playerctl")
                .arg(pctl_arg)
                .stdout(Stdio::null())
                .stderr(Stdio::null())
                .status()
                .map(|s| s.success())
                .unwrap_or(false);
            if ok {
                LiveToolOutcome {
                    response: json!({ "ok": true, "action": pctl_arg }),
                    post_action: None,
                    summary: format!("Media: {pctl_arg}"),
                    inline_image: None,
                }
            } else {
                LiveToolOutcome {
                    response: json!({ "ok": false, "error": "playerctl failed or no active media player." }),
                    post_action: None,
                    summary: "No active media player".to_string(),
                    inline_image: None,
                }
            }
        }
        "stop_session" => LiveToolOutcome {
            response: json!({
                "ok": true,
                "message": "Ending the live voice session right after your brief goodbye."
            }),
            post_action: Some(LivePostAction::StopSession),
            summary: "End live session".to_string(),
            inline_image: None,
        },
        _ => unreachable!(),
    }
}
