use super::*;

/// Parses an ACP `session/fork` JSON-RPC response into `AcpForkedSession`.
pub fn parse_fork_session_response(res: &Value) -> Result<AcpForkedSession, String> {
    let session_id = res
        .get("sessionId")
        .and_then(|v| v.as_str())
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .ok_or_else(|| "ACP session/fork response did not include sessionId".to_string())?
        .to_string();
    let config_options = res.get("configOptions").cloned().unwrap_or(Value::Null);
    let current_mode_id = res
        .pointer("/modes/currentModeId")
        .and_then(|v| v.as_str())
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(str::to_string)
        .or_else(|| extract_config_current_value(&config_options, "mode"));
    let current_model_id = res
        .pointer("/models/currentModelId")
        .and_then(|v| v.as_str())
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(str::to_string)
        .or_else(|| extract_config_current_value(&config_options, "model"));
    Ok(AcpForkedSession {
        session_id,
        config_options,
        current_mode_id,
        current_model_id,
    })
}

/// Normalizes an ACP `cwd` string (e.g. `"/C:/Users/ongch/Desktop/NOVA"` -> `"C:\\Users\\ongch\\Desktop\\NOVA"`).
pub fn normalize_acp_cwd(raw: &str) -> String {
    let trimmed = raw.trim();
    let stripped = if trimmed.len() >= 3
        && trimmed.starts_with('/')
        && trimmed.as_bytes()[1].is_ascii_alphabetic()
        && trimmed.as_bytes()[2] == b':'
    {
        &trimmed[1..]
    } else {
        trimmed
    };
    #[cfg(windows)]
    {
        stripped.replace('/', "\\")
    }
    #[cfg(not(windows))]
    {
        stripped.to_string()
    }
}

/// Extracts the `currentValue` of a config option by `id` or `category`.
pub fn extract_config_current_value(config_options: &Value, id_or_cat: &str) -> Option<String> {
    let arr = config_options.as_array()?;
    for item in arr {
        let matches = item.get("id").and_then(|v| v.as_str()) == Some(id_or_cat)
            || item.get("category").and_then(|v| v.as_str()) == Some(id_or_cat);
        if matches {
            if let Some(val) = item.get("currentValue").and_then(|v| v.as_str()) {
                if !val.trim().is_empty() {
                    return Some(val.trim().to_string());
                }
            }
        }
    }
    None
}

/// Extracts valid option `value` strings for a given config option (`model`, `thought_level`, `mode`).
pub fn extract_config_allowed_values(config_options: &Value, id_or_cat: &str) -> Vec<String> {
    let Some(arr) = config_options.as_array() else {
        return Vec::new();
    };
    for item in arr {
        let matches = item.get("id").and_then(|v| v.as_str()) == Some(id_or_cat)
            || item.get("category").and_then(|v| v.as_str()) == Some(id_or_cat);
        if matches {
            if let Some(opts) = item.get("options").and_then(|v| v.as_array()) {
                return opts
                    .iter()
                    .filter_map(|o| o.get("value").and_then(|v| v.as_str()).map(str::to_string))
                    .collect();
            }
        }
    }
    Vec::new()
}

/// Picks the best matching ACP permission `optionId` for NOVA's decision (`allow` / `deny`).
pub fn pick_permission_option_id(
    options: &[AcpPermissionOption],
    decision: &str,
    prefer_always: bool,
) -> Option<String> {
    let find_kind = |k: &str| {
        options
            .iter()
            .find(|o| o.kind.eq_ignore_ascii_case(k))
            .map(|o| o.option_id.clone())
    };
    let find_id = |id: &str| {
        options
            .iter()
            .find(|o| o.option_id.eq_ignore_ascii_case(id))
            .map(|o| o.option_id.clone())
    };

    if decision == "deny" {
        return find_kind("reject_once")
            .or_else(|| find_kind("reject_always"))
            .or_else(|| find_id("deny"))
            .or_else(|| find_id("reject"))
            .or_else(|| options.last().map(|o| o.option_id.clone()));
    }

    if prefer_always {
        if let Some(always) = find_kind("allow_always") {
            return Some(always);
        }
    }
    find_kind("allow_once")
        .or_else(|| find_kind("allow_always"))
        .or_else(|| find_id("allow"))
        .or_else(|| options.first().map(|o| o.option_id.clone()))
}

pub(super) fn extract_tool_command_line(
    args: &Value,
    title: Option<&str>,
    kind: Option<&str>,
) -> Option<String> {
    for key in ["CommandLine", "command_line", "command", "cmd"] {
        if let Some(s) = args
            .get(key)
            .and_then(|v| v.as_str())
            .map(str::trim)
            .filter(|s| !s.is_empty())
        {
            return Some(s.to_string());
        }
    }
    if kind == Some("execute") {
        if let Some(t) = title.map(str::trim).filter(|s| !s.is_empty()) {
            return Some(t.to_string());
        }
    }
    None
}

pub(super) fn extract_tool_target_file(args: &Value) -> Option<String> {
    for key in [
        "Path",
        "path",
        "TargetFile",
        "target_file",
        "AbsolutePath",
        "file_path",
        "filePath",
    ] {
        if let Some(s) = args
            .get(key)
            .and_then(|v| v.as_str())
            .map(str::trim)
            .filter(|s| !s.is_empty())
        {
            return Some(s.to_string());
        }
    }
    None
}

pub(super) fn parse_permission_request(
    rpc_id: Value,
    params: &Value,
) -> Option<AcpPermissionRequest> {
    let session_id = params
        .get("sessionId")
        .and_then(|v| v.as_str())
        .unwrap_or_default()
        .to_string();
    let tc = params.get("toolCall").unwrap_or(&Value::Null);
    let tool_call_id = tc
        .get("toolCallId")
        .and_then(|v| v.as_str())
        .map(str::to_string);
    let title = tc.get("title").and_then(|v| v.as_str()).map(str::to_string);
    let kind = tc.get("kind").and_then(|v| v.as_str()).map(str::to_string);
    let tool_name = tc
        .get("name")
        .and_then(|v| v.as_str())
        .or(title.as_deref())
        .or(kind.as_deref())
        .unwrap_or("tool")
        .to_string();
    let args = tc
        .get("args")
        .filter(|v| !v.is_null())
        .or_else(|| tc.get("rawInput").filter(|v| !v.is_null()))
        .cloned()
        .unwrap_or_else(|| json!({}));
    let command_line = extract_tool_command_line(&args, title.as_deref(), kind.as_deref());
    let target_file = extract_tool_target_file(&args);

    let options: Vec<AcpPermissionOption> = params
        .get("options")
        .and_then(|v| v.as_array())
        .map(|arr| {
            arr.iter()
                .filter_map(|item| {
                    let option_id = item.get("optionId").and_then(|v| v.as_str())?.to_string();
                    let name = item
                        .get("name")
                        .and_then(|v| v.as_str())
                        .unwrap_or(&option_id)
                        .to_string();
                    let kind = item
                        .get("kind")
                        .and_then(|v| v.as_str())
                        .unwrap_or("allow_once")
                        .to_string();
                    Some(AcpPermissionOption {
                        option_id,
                        name,
                        kind,
                    })
                })
                .collect()
        })
        .unwrap_or_default();

    Some(AcpPermissionRequest {
        rpc_id,
        session_id,
        tool_call_id,
        tool_name,
        title,
        kind,
        args,
        command_line,
        target_file,
        options,
    })
}

pub(super) fn parse_tool_content(update: &Value) -> (Option<String>, Vec<AcpDiffEntry>) {
    let mut text_parts: Vec<String> = Vec::new();
    let mut diffs: Vec<AcpDiffEntry> = Vec::new();

    if let Some(arr) = update.get("content").and_then(|v| v.as_array()) {
        for item in arr {
            let item_type = item
                .get("type")
                .and_then(|v| v.as_str())
                .unwrap_or_default();
            if item_type == "diff" {
                if let (Some(path), Some(new_text)) = (
                    item.get("path").and_then(|v| v.as_str()),
                    item.get("newText").and_then(|v| v.as_str()),
                ) {
                    let old_text = item
                        .get("oldText")
                        .and_then(|v| v.as_str())
                        .map(str::to_string);
                    diffs.push(AcpDiffEntry {
                        path: path.to_string(),
                        old_text,
                        new_text: new_text.to_string(),
                    });
                }
            } else if let Some(txt) = item
                .pointer("/content/text")
                .and_then(|v| v.as_str())
                .or_else(|| item.get("text").and_then(|v| v.as_str()))
            {
                if !txt.trim().is_empty() {
                    text_parts.push(txt.to_string());
                }
            }
        }
    }

    if text_parts.is_empty() {
        if let Some(out) = update
            .pointer("/rawOutput/output")
            .and_then(|v| v.as_str())
            .or_else(|| update.pointer("/rawOutput/error").and_then(|v| v.as_str()))
            .or_else(|| update.get("rawOutput").and_then(|v| v.as_str()))
        {
            if !out.trim().is_empty() {
                text_parts.push(out.to_string());
            }
        }
    }

    let output = if text_parts.is_empty() {
        None
    } else {
        Some(text_parts.join("\n"))
    };
    (output, diffs)
}

pub fn parse_session_update(params: &Value) -> Option<AcpNotification> {
    let upd = params.get("update")?;
    let kind = upd.get("sessionUpdate").and_then(|v| v.as_str())?;

    match kind {
        "agent_message_chunk" => {
            let text = upd
                .pointer("/content/text")
                .and_then(|v| v.as_str())
                .or_else(|| upd.get("text").and_then(|v| v.as_str()))?;
            if text.is_empty() {
                return None;
            }
            Some(AcpNotification::AgentMessageChunk {
                text: text.to_string(),
            })
        }
        "agent_thought_chunk" => {
            let text = upd
                .pointer("/content/text")
                .and_then(|v| v.as_str())
                .or_else(|| upd.get("text").and_then(|v| v.as_str()))?;
            if text.is_empty() {
                return None;
            }
            Some(AcpNotification::AgentThoughtChunk {
                text: text.to_string(),
            })
        }
        "session_info_update" => {
            let title = upd
                .get("title")
                .and_then(|v| v.as_str())
                .map(str::trim)
                .filter(|s| !s.is_empty())
                .map(str::to_string);
            Some(AcpNotification::SessionInfoUpdate { title })
        }
        "plan" => {
            let entries = upd
                .get("entries")
                .and_then(|v| v.as_array())
                .map(|arr| {
                    arr.iter()
                        .filter_map(|e| {
                            let content = e
                                .get("content")
                                .and_then(|v| v.as_str())
                                .map(str::trim)
                                .filter(|s| !s.is_empty())?
                                .to_string();
                            let status = match e
                                .get("status")
                                .and_then(|v| v.as_str())
                                .unwrap_or("pending")
                                .to_ascii_lowercase()
                                .as_str()
                            {
                                "completed" | "done" => "done",
                                "in_progress" | "running" => "in_progress",
                                "failed" | "error" => "failed",
                                "skipped" | "cancelled" => "skipped",
                                _ => "pending",
                            }
                            .to_string();
                            Some((content, status))
                        })
                        .collect::<Vec<_>>()
                })
                .unwrap_or_default();
            Some(AcpNotification::PlanUpdate { entries })
        }
        "tool_call" | "tool_call_update" => {
            let call_id = upd
                .get("toolCallId")
                .and_then(|v| v.as_str())
                .map(str::to_string);
            let title = upd
                .get("title")
                .and_then(|v| v.as_str())
                .map(str::to_string);
            let tool_kind = upd.get("kind").and_then(|v| v.as_str()).map(str::to_string);
            let tool_name = upd
                .get("name")
                .and_then(|v| v.as_str())
                .or(title.as_deref())
                .or(tool_kind.as_deref())
                .unwrap_or("tool")
                .to_string();
            let status = upd
                .get("status")
                .and_then(|v| v.as_str())
                .unwrap_or(if kind == "tool_call" {
                    "in_progress"
                } else {
                    "completed"
                })
                .to_string();
            let args = upd
                .get("args")
                .filter(|v| !v.is_null())
                .or_else(|| upd.get("rawInput").filter(|v| !v.is_null()))
                .cloned()
                .unwrap_or_else(|| json!({}));
            let command_line =
                extract_tool_command_line(&args, title.as_deref(), tool_kind.as_deref());
            let target_file = extract_tool_target_file(&args);
            let (output, diffs) = parse_tool_content(upd);

            Some(AcpNotification::ToolCall {
                call_id,
                tool_name,
                title,
                kind: tool_kind,
                status,
                args,
                command_line,
                target_file,
                output,
                diffs,
            })
        }
        "config_option_update" => {
            let config_options = upd.get("configOptions").cloned().unwrap_or(Value::Null);
            Some(AcpNotification::ConfigOptionsUpdated { config_options })
        }
        "current_mode_update" => {
            let mode_id = upd
                .get("currentModeId")
                .or_else(|| upd.get("modeId"))
                .and_then(|v| v.as_str())?
                .to_string();
            Some(AcpNotification::CurrentModeUpdated { mode_id })
        }
        "usage_update" => {
            let used = upd.get("used").and_then(|v| v.as_u64()).unwrap_or(0);
            let size = upd.get("size").and_then(|v| v.as_u64()).unwrap_or(0);
            Some(AcpNotification::UsageUpdate { used, size })
        }
        "available_commands_update" => {
            let commands = upd
                .get("availableCommands")
                .and_then(|v| v.as_array())
                .map(|arr| {
                    arr.iter()
                        .filter_map(|item| {
                            let name = item
                                .get("name")
                                .and_then(|v| v.as_str())
                                .map(str::trim)
                                .filter(|s| !s.is_empty())?
                                .to_string();
                            let desc = item
                                .get("description")
                                .and_then(|v| v.as_str())
                                .unwrap_or_default()
                                .trim()
                                .to_string();
                            Some((name, desc))
                        })
                        .collect::<Vec<_>>()
                })
                .unwrap_or_default();
            Some(AcpNotification::AvailableCommandsUpdated { commands })
        }
        _ => None,
    }
}
