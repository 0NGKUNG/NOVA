mod storage;
mod sse;
mod providers;
pub use storage::*;
pub use sse::*;
pub use providers::*;

use crate::agents::{adapter_for, AgentProvider, AgentStreamEvent, AgentTurnRequest};

use crate::fs_utils::nova_data_dir;

use crate::models::{ChatAttachment, ChatMessage, ChatThread, NovaSettings};

use crate::state::AppCore;

use crate::system_tools::{
    kill_owned_child_tree, parse_data_url_with_mime, sanitize_attachment_filename,
    save_file_attachment_to_disk, save_image_data_url_to_disk,
};

use futures_util::StreamExt;

use serde::{Deserialize, Serialize};

use serde_json::{json, Value};

use std::collections::{BTreeMap, HashMap};

use std::io::{BufRead, BufReader};

use std::path::PathBuf;

use std::sync::{Arc, Mutex, OnceLock};

use std::time::{Duration, Instant};

use tokio::task::AbortHandle;

#[derive(Debug, Clone)]
pub struct ChatRunHandle {
    pub abort_handle: AbortHandle,
    pub child_pid: Arc<Mutex<Option<u32>>>,
}

fn active_chat_runs() -> &'static Mutex<HashMap<String, ChatRunHandle>> {
    static RUNS: OnceLock<Mutex<HashMap<String, ChatRunHandle>>> = OnceLock::new();
    RUNS.get_or_init(|| Mutex::new(HashMap::new()))
}

fn emit_chat_stream(core: &AppCore, payload: Value) {
    let _ = core.events_tx.send(payload);
}

#[derive(Debug, Clone, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ChatSendRequest {
    pub thread_id: String,
    pub provider: String,
    #[serde(default)]
    pub model: Option<String>,
    #[serde(default)]
    pub effort: Option<String>,
    #[serde(default)]
    pub persona_id: Option<String>,
    #[serde(default)]
    pub cli_conversation_id: Option<String>,
    #[serde(default)]
    pub cli_provider: Option<String>,
    #[serde(default)]
    pub messages: Vec<ChatMessage>,
    pub prompt: String,
    #[serde(default)]
    pub attachments: Vec<ChatAttachment>,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ChatSendStarted {
    pub ok: bool,
    pub run_id: String,
    pub message_id: String,
    pub provider: String,
    pub model: Option<String>,
}

pub fn stop_chat_run(run_id: &str) -> bool {
    let handle = {
        let mut guard = active_chat_runs().lock().unwrap();
        guard.remove(run_id.trim())
    };
    let Some(h) = handle else {
        return false;
    };
    h.abort_handle.abort();
    if let Some(pid) = *h.child_pid.lock().unwrap() {
        let _ = kill_owned_child_tree(pid);
    }
    true
}

fn format_cli_history_message(msg: &ChatMessage) -> String {
    let mut parts = Vec::new();
    let trimmed = msg.content.trim();
    if !trimmed.is_empty() {
        parts.push(trimmed.to_string());
    }
    for att in &msg.attachments {
        if let Some(txt_block) = format_text_file_attachment(att) {
            parts.push(txt_block);
        } else if !attachment_is_image(att) {
            let name = sanitize_attachment_filename(&att.name);
            parts.push(format!("[Attached file: {name}]"));
        }
    }
    parts.join("\n\n")
}

fn build_cli_chat_prompt(
    system_prompt: &str,
    history: &[ChatMessage],
    prompt: &str,
    attached_files_block: Option<&str>,
    has_images: bool,
    resuming_same_cli: bool,
) -> String {
    let append_files = |base: String| -> String {
        match attached_files_block.filter(|s| !s.trim().is_empty()) {
            Some(block) => {
                if base.trim().is_empty() {
                    block.to_string()
                } else {
                    format!("{base}\n\n{block}")
                }
            }
            None => base,
        }
    };

    if resuming_same_cli {
        let trimmed = prompt.trim();
        let base = if trimmed.is_empty() {
            if attached_files_block.is_some() {
                "Please inspect the attached file(s) and help me.".to_string()
            } else {
                "Please inspect the attached image(s) and help me.".to_string()
            }
        } else {
            trimmed.to_string()
        };
        return append_files(base);
    }

    let mut sections = Vec::new();
    sections.push(
        "Mode: Everyday Conversational Chat (no workspace project attached). Answer the user directly in plain text/Markdown. Do NOT explore folders, run shell commands, or create/modify files unless the user explicitly attached an image or file path to inspect via read_file."
            .to_string(),
    );
    if !system_prompt.trim().is_empty() {
        sections.push(format!("System instructions:\n{}", system_prompt.trim()));
    }
    let recent: Vec<(&ChatMessage, String)> = history
        .iter()
        .filter(|m| m.error.is_none())
        .filter_map(|m| {
            let formatted = format_cli_history_message(m);
            (!formatted.is_empty()).then_some((m, formatted))
        })
        .collect::<Vec<_>>()
        .into_iter()
        .rev()
        .take(12)
        .collect::<Vec<_>>()
        .into_iter()
        .rev()
        .collect();
    if !recent.is_empty() {
        let mut hist_lines = Vec::new();
        for (msg, body) in recent {
            let speaker = if msg.role == "assistant" {
                "Assistant"
            } else {
                "User"
            };
            hist_lines.push(format!("{speaker}: {body}"));
        }
        sections.push(format!("Conversation history:\n{}", hist_lines.join("\n\n")));
    }
    let user_text = if prompt.trim().is_empty() {
        if attached_files_block.is_some() && !has_images {
            "Inspect the attached file(s) and help me with them."
        } else {
            "Inspect the attached content and respond to what it shows."
        }
    } else {
        prompt.trim()
    };
    sections.push(format!("User: {}", append_files(user_text.to_string())));
    sections.join("\n\n")
}

pub fn start_chat_turn(core: AppCore, req: ChatSendRequest) -> Result<ChatSendStarted, String> {
    let provider = req.provider.trim().to_ascii_lowercase();
    if req.prompt.trim().is_empty() && req.attachments.is_empty() {
        return Err("Enter a message or attach a file first.".to_string());
    }

    let settings = core.inner.lock().unwrap().settings.clone();
    let model = resolve_provider_model(&provider, req.model.as_deref(), &settings);
    let system_prompt = resolve_effective_system_prompt(&settings, req.persona_id.as_deref());
    let temperature = settings.chat.temperature.clamp(0.0, 2.0);
    let run_id = format!("chatrun-{}", uuid::Uuid::new_v4().simple());
    let message_id = format!("chatmsg-{}", uuid::Uuid::new_v4().simple());

    // Pre-validate keys / CLI availability synchronously so user gets instant feedback on bad config
    match provider.as_str() {
        "cli_agy" => {
            if adapter_for(AgentProvider::Agy).resolve_cli_path().is_none() {
                return Err("Antigravity CLI (agy.exe) was not found.".to_string());
            }
        }
        "cli_codex" => {
            if adapter_for(AgentProvider::CodexCli).resolve_cli_path().is_none() {
                return Err("Codex CLI (codex.exe) was not found.".to_string());
            }
        }
        "cli_claude" => {
            if adapter_for(AgentProvider::ClaudeCli).resolve_cli_path().is_none() {
                return Err("Claude Code CLI (claude.exe) was not found.".to_string());
            }
        }
        "gemini" | "openai" | "anthropic" | "groq" | "openrouter" => {
            let secrets = load_secrets_map();
            let has_key = secrets
                .get(&provider)
                .map(|s| !s.trim().is_empty())
                .unwrap_or(false);
            if !has_key {
                return Err(format!(
                    "No API key configured for {provider}. Add it in Settings → Chat."
                ));
            }
        }
        "ollama" => {
            let _ = resolve_ollama_base_url(None, &settings)?;
        }
        other => {
            return Err(format!("Unsupported chat provider '{other}'."));
        }
    }

    let child_pid = Arc::new(Mutex::new(None));
    let child_pid_task = child_pid.clone();
    let run_id_task = run_id.clone();
    let message_id_task = message_id.clone();
    let thread_id_task = req.thread_id.clone();
    let provider_task = provider.clone();
    let model_task = model.clone();
    let core_task = core.clone();

    let join = tokio::spawn(async move {
        emit_chat_stream(
            &core_task,
            json!({
                "type": "chat_stream",
                "event": "start",
                "runId": run_id_task,
                "threadId": thread_id_task,
                "messageId": message_id_task,
                "provider": provider_task,
                "model": model_task,
            }),
        );

        let params = ProviderTurnParams {
            core: &core_task,
            settings: &settings,
            req: &req,
            provider: &provider_task,
            model: model_task.as_deref(),
            system_prompt: &system_prompt,
            temperature,
            run_id: &run_id_task,
            thread_id: &thread_id_task,
            message_id: &message_id_task,
            child_pid: child_pid_task.clone(),
        };
        let result = run_chat_provider_turn(&params).await;

        {
            let mut guard = active_chat_runs().lock().unwrap();
            guard.remove(&run_id_task);
        }

        match result {
            Ok((content, reasoning, resolved_model, cli_conv_id)) => {
                emit_chat_stream(
                    &core_task,
                    json!({
                        "type": "chat_stream",
                        "event": "done",
                        "runId": run_id_task,
                        "threadId": thread_id_task,
                        "messageId": message_id_task,
                        "content": content,
                        "reasoning": reasoning,
                        "model": resolved_model.or(model_task),
                        "cliConversationId": cli_conv_id,
                    }),
                );
            }
            Err(err_msg) => {
                emit_chat_stream(
                    &core_task,
                    json!({
                        "type": "chat_stream",
                        "event": "error",
                        "runId": run_id_task,
                        "threadId": thread_id_task,
                        "messageId": message_id_task,
                        "error": err_msg,
                    }),
                );
            }
        }
    });

    {
        let mut guard = active_chat_runs().lock().unwrap();
        guard.insert(
            run_id.clone(),
            ChatRunHandle {
                abort_handle: join.abort_handle(),
                child_pid,
            },
        );
    }

    Ok(ChatSendStarted {
        ok: true,
        run_id,
        message_id,
        provider,
        model,
    })
}

/// `(content, reasoning, resolved_model, cli_conversation_id)` of a finished chat turn.
pub(super) type CliRelayOutcome = Result<(String, Option<String>, Option<String>, Option<String>), String>;

async fn run_cli_relay_turn(
    params: &ProviderTurnParams<'_>,
) -> CliRelayOutcome {
    let ProviderTurnParams {
        core,
        settings,
        req,
        provider,
        model,
        system_prompt,
        run_id,
        thread_id,
        message_id,
        child_pid,
        ..
    } = params;
    let core = *core;
    let settings = *settings;
    let req = *req;
    let provider = *provider;
    let model = *model;
    let system_prompt = *system_prompt;
    let run_id = *run_id;
    let thread_id = *thread_id;
    let message_id = *message_id;
    let agent_provider = if provider == "cli_codex" {
        AgentProvider::CodexCli
    } else if provider == "cli_claude" {
        AgentProvider::ClaudeCli
    } else {
        AgentProvider::Agy
    };
    let adapter = adapter_for(agent_provider);
    let cli_path = adapter
        .resolve_cli_path()
        .ok_or_else(|| adapter.missing_cli_error().to_string())?;

    let mut image_paths = Vec::new();
    let mut file_blocks = Vec::new();
    let mut remaining_inline_chars: usize = 6_000;
    for att in req.attachments.iter().take(8) {
        if attachment_is_image(att) {
            if let Some(saved) = save_image_data_url_to_disk(&att.data_url, Some(&att.name)) {
                image_paths.push(saved);
            }
            continue;
        }
        let clean_name = sanitize_attachment_filename(&att.name);
        let data_opt = (!att.data_url.trim().is_empty()).then_some(att.data_url.as_str());
        if let Some(saved) =
            save_file_attachment_to_disk(&clean_name, att.text_content.as_deref(), data_opt)
        {
            let saved_str = saved.to_string_lossy();
            let inline_opt = att.text_content.as_deref().and_then(|txt| {
                let len = txt.chars().count();
                if len > 0 && len <= remaining_inline_chars {
                    remaining_inline_chars -= len;
                    Some(txt)
                } else {
                    None
                }
            });
            if let Some(inline) = inline_opt {
                file_blocks.push(format!(
                    "<attached_file name=\"{clean_name}\" path=\"{saved_str}\">\n{inline}\n</attached_file>"
                ));
            } else {
                file_blocks.push(format!(
                    "<attached_file name=\"{clean_name}\" path=\"{saved_str}\" />"
                ));
            }
        } else if let Some(txt_block) = format_text_file_attachment(att) {
            file_blocks.push(txt_block);
        }
    }
    let attached_files_block = (!file_blocks.is_empty())
        .then(|| format!("<attached_files>\n{}\n</attached_files>", file_blocks.join("\n")));

    let resuming_same_cli = req
        .cli_conversation_id
        .as_deref()
        .map(|s| !s.trim().is_empty())
        .unwrap_or(false)
        && req.cli_provider.as_deref() == Some(provider);

    let composed_text = build_cli_chat_prompt(
        system_prompt,
        &req.messages,
        &req.prompt,
        attached_files_block.as_deref(),
        !image_paths.is_empty(),
        resuming_same_cli,
    );
    let formatted_prompt = adapter.format_prompt_with_images(&composed_text, &image_paths);
    let sandbox_dir = chat_sandbox_dir();
    let account_home = if matches!(agent_provider, AgentProvider::CodexCli | AgentProvider::ClaudeCli) {
        crate::agents::resolve_active_account_home(agent_provider, settings)
    } else {
        None
    };

    let (permission_preset, sandbox_mode, approval_policy) = match agent_provider {
        AgentProvider::Agy => (Some("auto"), None, None),
        AgentProvider::CodexCli => (Some("review"), Some("read-only"), Some("on-request")),
        AgentProvider::ClaudeCli => (Some("default"), None, None),
    };

    let mut child = adapter.spawn_turn(
        &cli_path,
        &AgentTurnRequest {
            workspace_dir: &sandbox_dir,
            resume_conversation_id: if resuming_same_cli {
                req.cli_conversation_id.as_deref()
            } else {
                None
            },
            prompt: &formatted_prompt,
            model,
            effort: req.effort.as_deref(),
            permission_preset,
            sandbox_mode,
            approval_policy,
            images: &image_paths,
            persistent_stream: false,
            account_home: account_home.as_deref(),
            service_tier: None,
            orchestrator_planner: None,
            orchestrator_executor: None,
            remote_agent: false,
            remote_project: None,
            new_project: false,
            disable_slash_commands: false,
            json_schema: None,
            sandbox_enabled: false,
            extra_dirs: &[],
            custom_agent: None,
            fork_session: false,
        },
    )?;

    let pid = child.id();
    *child_pid.lock().unwrap() = Some(pid);

    let stdout = child.stdout.take();
    let stderr = child.stderr.take();
    let core_clone = core.clone();
    let run_id_s = run_id.to_string();
    let thread_id_s = thread_id.to_string();
    let message_id_s = message_id.to_string();
    let fallback_model = model.map(str::to_string);

    let outcome = tokio::task::spawn_blocking(move || -> CliRelayOutcome {
        let stderr_handle = stderr.map(|err_pipe| {
            std::thread::spawn(move || {
                let mut lines = Vec::new();
                let reader = BufReader::new(err_pipe);
                for line in reader.lines().map_while(Result::ok) {
                    if !line.trim().is_empty() {
                        lines.push(line);
                    }
                }
                lines
            })
        });

        let mut acc_content = String::new();
        let mut acc_reasoning = String::new();
        let mut detected_conv_id: Option<String> = None;
        let mut detected_model: Option<String> = fallback_model;
        let mut stream_err: Option<String> = None;

        if let Some(out_pipe) = stdout {
            let reader = BufReader::new(out_pipe);
            for line in reader.lines().map_while(Result::ok) {
                if let Some(ev) = adapter.parse_stream_line(&line) {
                    match ev {
                        AgentStreamEvent::Init { conversation_id, model } => {
                            if conversation_id.is_some() {
                                detected_conv_id = conversation_id;
                            }
                            if model.is_some() {
                                detected_model = model;
                            }
                        }
                        AgentStreamEvent::TextDelta { delta } => {
                            acc_content.push_str(&delta);
                            emit_chat_stream(
                                &core_clone,
                                json!({
                                    "type": "chat_stream",
                                    "event": "delta",
                                    "runId": run_id_s,
                                    "threadId": thread_id_s,
                                    "messageId": message_id_s,
                                    "delta": delta,
                                }),
                            );
                        }
                        AgentStreamEvent::Reasoning { text } => {
                            if !acc_reasoning.is_empty() {
                                acc_reasoning.push('\n');
                            }
                            acc_reasoning.push_str(&text);
                            emit_chat_stream(
                                &core_clone,
                                json!({
                                    "type": "chat_stream",
                                    "event": "reasoning",
                                    "runId": run_id_s,
                                    "threadId": thread_id_s,
                                    "messageId": message_id_s,
                                    "text": text,
                                }),
                            );
                        }
                        AgentStreamEvent::ErrorMessage { message } => {
                            stream_err = Some(message);
                        }
                        AgentStreamEvent::TurnResult { ok, response, error, .. } => {
                            if let Some(resp) = response {
                                if acc_content.trim().is_empty() {
                                    acc_content = resp.clone();
                                    emit_chat_stream(
                                        &core_clone,
                                        json!({
                                            "type": "chat_stream",
                                            "event": "delta",
                                            "runId": run_id_s,
                                            "threadId": thread_id_s,
                                            "messageId": message_id_s,
                                            "delta": resp,
                                        }),
                                    );
                                }
                            }
                            if !ok {
                                if let Some(e) = error {
                                    stream_err = Some(e);
                                }
                            }
                        }
                        _ => {}
                    }
                } else if let Some(err_text) = adapter.parse_non_json_error(&line) {
                    stream_err = Some(err_text);
                }
            }
        }

        let status = child.wait().map_err(|e| format!("CLI process error: {e}"))?;
        let stderr_lines = stderr_handle
            .and_then(|h| h.join().ok())
            .unwrap_or_default();

        if let Some(err_msg) = stream_err {
            return Err(err_msg);
        }
        if !status.success() && acc_content.trim().is_empty() {
            let detail = stderr_lines
                .into_iter()
                .rev()
                .find(|l| !l.trim().is_empty())
                .unwrap_or_else(|| format!("CLI exited with status {status}"));
            return Err(detail);
        }

        let reasoning_opt = if acc_reasoning.trim().is_empty() {
            None
        } else {
            Some(acc_reasoning)
        };
        Ok((acc_content, reasoning_opt, detected_model, detected_conv_id))
    })
    .await
    .map_err(|e| format!("CLI chat task failed: {e}"))??;

    Ok(outcome)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn masks_api_keys_safely() {
        assert_eq!(mask_api_key(""), "");
        assert_eq!(mask_api_key("short"), "•••••");
        assert_eq!(mask_api_key("sk-1234567890abcdef"), "sk-1…cdef");
    }

    #[test]
    fn validates_http_base_urls_strictly() {
        assert_eq!(
            validate_http_base_url("http://127.0.0.1:11434/v1/").unwrap(),
            "http://127.0.0.1:11434/v1"
        );
        assert!(validate_http_base_url("ftp://localhost:21").is_err());
        assert!(validate_http_base_url("http://localhost:11434/v1\n").is_err());
        assert!(validate_http_base_url("javascript:alert(1)").is_err());
    }

    #[test]
    fn sse_line_buffer_preserves_split_thai_utf8() {
        let thai = "data: {\"text\":\"สวัสดีครับ NOVA\"}\n\n".as_bytes();
        let split_at = 21; // cuts right inside a 3-byte Thai sequence
        let mut buf = SseLineBuffer::default();
        let part1 = buf.push_bytes(&thai[..split_at]);
        assert!(part1.is_empty());
        let part2 = buf.push_bytes(&thai[split_at..]);
        assert_eq!(part2, vec!["data: {\"text\":\"สวัสดีครับ NOVA\"}", ""]);
    }

    #[test]
    fn parses_openai_gemini_and_anthropic_sse_chunks() {
        assert_eq!(
            parse_openai_sse_data(r#"{"choices":[{"delta":{"content":"Hello"}}]}"#),
            vec![SseParsedEvent::Delta("Hello".to_string())]
        );
        assert_eq!(
            parse_openai_sse_data("[DONE]"),
            vec![SseParsedEvent::Done]
        );
        // Gemini Interactions API step.delta (text & thought_summary) + interaction.completed + error
        assert_eq!(
            parse_gemini_sse_data(
                "step.delta",
                r#"{"event_type":"step.delta","index":0,"delta":{"type":"thought_summary","content":{"type":"text","text":"Plan"}}}"#
            ),
            vec![SseParsedEvent::Reasoning("Plan".to_string())]
        );
        assert_eq!(
            parse_gemini_sse_data(
                "step.delta",
                r#"{"event_type":"step.delta","index":0,"delta":{"type":"thought_summary","text":"Short"}}"#
            ),
            vec![SseParsedEvent::Reasoning("Short".to_string())]
        );
        assert_eq!(
            parse_gemini_sse_data(
                "step.delta",
                r#"{"event_type":"step.delta","index":1,"delta":{"type":"text","text":"World"}}"#
            ),
            vec![SseParsedEvent::Delta("World".to_string())]
        );
        assert_eq!(
            parse_gemini_sse_data(
                "interaction.completed",
                r#"{"event_type":"interaction.completed","interaction":{"id":"i1","status":"completed"}}"#
            ),
            vec![SseParsedEvent::Done]
        );
        assert_eq!(
            parse_gemini_sse_data(
                "error",
                r#"{"event_type":"error","error":{"code":"invalid_argument","message":"Bad model"}}"#
            ),
            vec![SseParsedEvent::Error("Bad model".to_string())]
        );
        // Legacy generateContent candidates fallback
        assert_eq!(
            parse_gemini_sse_data(
                "",
                r#"{"candidates":[{"content":{"parts":[{"text":"Think","thought":true},{"text":"Ans"}]}}]}"#
            ),
            vec![
                SseParsedEvent::Reasoning("Think".to_string()),
                SseParsedEvent::Delta("Ans".to_string()),
            ]
        );
        assert_eq!(
            parse_anthropic_sse_data(
                "content_block_delta",
                r#"{"type":"content_block_delta","delta":{"type":"text_delta","text":"Hi"}}"#
            ),
            vec![SseParsedEvent::Delta("Hi".to_string())]
        );
    }

    #[test]
    fn migrates_legacy_models_builds_gemini_interactions_and_guards_openai_temperature() {
        assert_eq!(
            normalize_legacy_model_id("gemini", "models/gemini-2.5-flash"),
            "gemini-3.8-flash"
        );
        assert_eq!(
            normalize_legacy_model_id("gemini", "gemini-2.5-pro"),
            "gemini-4-neon"
        );
        assert_eq!(normalize_legacy_model_id("openai", "gpt-4o-mini"), "gpt-6-luna");
        assert_eq!(
            normalize_legacy_model_id("anthropic", "claude-3-7-sonnet-latest"),
            "claude-sonnet-5-5"
        );
        assert_eq!(
            normalize_legacy_model_id("groq", "deepseek-r1-distill-llama-70b"),
            "openai/gpt-oss-120b"
        );
        assert_eq!(
            normalize_legacy_model_id("openrouter", "google/gemini-2.5-flash"),
            "google/gemini-3.8-flash"
        );

        assert!(!supports_openai_temperature("openai", "gpt-6.2-sol"));
        assert!(!supports_openai_temperature("openai", "gpt-5-mini"));
        assert!(!supports_openai_temperature("openai", "o3-mini"));
        assert!(supports_openai_temperature("groq", "openai/gpt-oss-120b"));
        assert!(supports_openai_temperature("ollama", "gemma4:12b"));

        let req = ChatSendRequest {
            thread_id: "t1".to_string(),
            provider: "gemini".to_string(),
            model: Some("gemini-2.5-flash".to_string()),
            effort: None,
            persona_id: None,
            cli_conversation_id: None,
            cli_provider: None,
            messages: vec![
                ChatMessage {
                    id: "m1".to_string(),
                    role: "user".to_string(),
                    content: "Hi".to_string(),
                    reasoning: None,
                    attachments: Vec::new(),
                    provider: None,
                    model: None,
                    created_at: String::new(),
                    error: None,
                },
                ChatMessage {
                    id: "m2".to_string(),
                    role: "assistant".to_string(),
                    content: "Hello!".to_string(),
                    reasoning: None,
                    attachments: Vec::new(),
                    provider: None,
                    model: None,
                    created_at: String::new(),
                    error: None,
                },
            ],
            prompt: "What is this?".to_string(),
            attachments: vec![ChatAttachment {
                id: "a1".to_string(),
                name: "dot.png".to_string(),
                data_url: "data:image/png;base64,iVBORw0KGgo=".to_string(),
                kind: None,
                mime_type: None,
                size: None,
                text_content: None,
            }],
        };

        let body = build_gemini_interactions_body("gemini-2.5-flash", "Be brief.", &req);
        assert_eq!(body["model"], "gemini-3.8-flash");
        assert_eq!(body["store"], false);
        assert_eq!(body["stream"], true);
        assert_eq!(body["system_instruction"], "Be brief.");
        assert!(body.get("temperature").is_none());
        let steps = body["input"].as_array().expect("input must be StepList array");
        assert_eq!(steps.len(), 3);
        assert_eq!(steps[0]["type"], "user_input");
        assert_eq!(steps[1]["type"], "model_output");
        assert_eq!(steps[2]["type"], "user_input");
        assert_eq!(steps[2]["content"][0]["type"], "text");
        assert_eq!(steps[2]["content"][1]["type"], "image");
        assert_eq!(steps[2]["content"][1]["mime_type"], "image/png");
    }

    #[test]
    fn filters_out_ephemeral_threads_when_saving() {
        let mk = |id: &str, eph: bool| ChatThread {
            id: id.to_string(),
            title: id.to_string(),
            created_at: String::new(),
            updated_at: String::new(),
            pinned: false,
            ephemeral: eph,
            provider: "cli_agy".to_string(),
            model: None,
            effort: None,
            persona_id: "general".to_string(),
            cli_conversation_id: None,
            cli_provider: None,
            messages: Vec::new(),
        };
        let kept = filter_persistent_threads(&[mk("keep", false), mk("temp", true)]);
        assert_eq!(kept.len(), 1);
        assert_eq!(kept[0].id, "keep");
    }

    #[test]
    fn encodes_text_and_pdf_attachments_across_chat_providers_and_cli() {
        let img_att = ChatAttachment {
            id: "a1".to_string(),
            name: "shot.png".to_string(),
            data_url: "data:image/png;base64,iVBORw0KGgo=".to_string(),
            kind: Some("image".to_string()),
            mime_type: Some("image/png".to_string()),
            size: Some(128),
            text_content: None,
        };
        let txt_att = ChatAttachment {
            id: "a2".to_string(),
            name: "../../src/main.rs".to_string(),
            data_url: String::new(),
            kind: Some("text".to_string()),
            mime_type: Some("text/plain".to_string()),
            size: Some(24),
            text_content: Some("fn main() { println!(\"hi\"); }".to_string()),
        };
        let pdf_att = ChatAttachment {
            id: "a3".to_string(),
            name: "spec.pdf".to_string(),
            data_url: "data:application/pdf;base64,JVBERi0xLjQ=".to_string(),
            kind: Some("file".to_string()),
            mime_type: Some("application/pdf".to_string()),
            size: Some(1024),
            text_content: None,
        };

        let req = ChatSendRequest {
            thread_id: "t2".to_string(),
            provider: "gemini".to_string(),
            model: Some("gemini-3.8-flash".to_string()),
            effort: None,
            persona_id: None,
            cli_conversation_id: None,
            cli_provider: None,
            messages: Vec::new(),
            prompt: "Review these".to_string(),
            attachments: vec![img_att.clone(), txt_att.clone(), pdf_att.clone()],
        };

        let gem_body = build_gemini_interactions_body("gemini-3.8-flash", "", &req);
        let gem_parts = gem_body["input"][0]["content"].as_array().unwrap();
        assert_eq!(gem_parts.len(), 4);
        assert_eq!(gem_parts[1]["type"], "image");
        assert_eq!(gem_parts[2]["type"], "text");
        assert!(gem_parts[2]["text"]
            .as_str()
            .unwrap()
            .contains("<attached_file name=\"main.rs\">"));
        assert_eq!(gem_parts[3]["type"], "document");
        assert_eq!(gem_parts[3]["mime_type"], "application/pdf");

        let ant_blocks = build_anthropic_content_blocks(
            "Check",
            &[img_att.clone(), pdf_att.clone(), txt_att.clone()],
        );
        assert_eq!(ant_blocks[0]["type"], "image");
        assert_eq!(ant_blocks[1]["type"], "document");
        assert_eq!(ant_blocks[1]["source"]["media_type"], "application/pdf");
        assert_eq!(ant_blocks[2]["type"], "text");
        assert!(ant_blocks[2]["text"]
            .as_str()
            .unwrap()
            .contains("fn main()"));

        let oai_text_only = build_openai_message_content("Explain", std::slice::from_ref(&txt_att));
        assert!(oai_text_only.as_str().unwrap().contains("<attached_file name=\"main.rs\">"));

        let oai_mixed = build_openai_message_content("Explain", &[img_att, txt_att]);
        let parts = oai_mixed.as_array().unwrap();
        assert_eq!(parts[1]["type"], "image_url");
        assert_eq!(parts[2]["type"], "text");
    }

    #[test]
    fn detects_internal_chat_sandbox_paths_and_allows_normal_projects() {
        let actual_sandbox = chat_sandbox_path().to_string_lossy().to_string();
        assert!(is_chat_sandbox_path(&actual_sandbox));
        assert!(is_chat_sandbox_path(&format!("{actual_sandbox}\\subdir\\")));
        assert!(is_chat_sandbox_path(&format!(r"\\?\{actual_sandbox}")));
        assert!(is_chat_sandbox_path(
            r"C:\Users\ongch\AppData\Local\NOVA\chat_sandbox"
        ));
        assert!(is_chat_sandbox_path(
            "c:/users/ongch/appdata/local/nova/chat_sandbox/nested"
        ));
        assert!(is_chat_sandbox_path("chat_sandbox"));

        assert!(!is_chat_sandbox_path(""));
        assert!(!is_chat_sandbox_path(r"C:\Users\ongch\Desktop\NOVA"));
        assert!(!is_chat_sandbox_path(r"C:\Users\ongch\Desktop\chat_sandbox_project"));
    }
}
