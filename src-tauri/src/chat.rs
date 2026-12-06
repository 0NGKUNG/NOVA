use crate::agents::{adapter_for, AgentProvider, AgentStreamEvent, AgentTurnRequest};
use crate::agy_hooks::nova_data_dir;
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

const SECRET_PROVIDERS: [&str; 6] = [
    "gemini",
    "openai",
    "anthropic",
    "groq",
    "openrouter",
    "ollama",
];

const DEFAULT_OLLAMA_BASE_URL: &str = "http://127.0.0.1:11434/v1";

#[derive(Debug, Clone)]
pub struct ChatRunHandle {
    pub abort_handle: AbortHandle,
    pub child_pid: Arc<Mutex<Option<u32>>>,
}

fn active_chat_runs() -> &'static Mutex<HashMap<String, ChatRunHandle>> {
    static RUNS: OnceLock<Mutex<HashMap<String, ChatRunHandle>>> = OnceLock::new();
    RUNS.get_or_init(|| Mutex::new(HashMap::new()))
}

fn chat_threads_path() -> PathBuf {
    nova_data_dir().join("chat_threads.json")
}

fn chat_secrets_path() -> PathBuf {
    nova_data_dir().join("chat_secrets.json")
}

fn chat_sandbox_path() -> PathBuf {
    nova_data_dir().join("chat_sandbox")
}

fn chat_sandbox_dir() -> PathBuf {
    let dir = chat_sandbox_path();
    let _ = std::fs::create_dir_all(&dir);
    dir
}

fn normalize_sandbox_compare_path(raw: &str) -> String {
    let mut s = raw.trim().to_string();
    if let Some(rest) = s.strip_prefix(r"\\?\") {
        s = rest.to_string();
    } else if let Some(rest) = s.strip_prefix("//?/") {
        s = rest.to_string();
    }
    s.replace('\\', "/")
        .trim_end_matches('/')
        .to_ascii_lowercase()
}

pub fn is_chat_sandbox_path(raw: &str) -> bool {
    let norm = normalize_sandbox_compare_path(raw);
    if norm.is_empty() {
        return false;
    }
    let sandbox_norm = normalize_sandbox_compare_path(&chat_sandbox_path().to_string_lossy());
    if !sandbox_norm.is_empty()
        && (norm == sandbox_norm || norm.starts_with(&format!("{sandbox_norm}/")))
    {
        return true;
    }
    norm == "chat_sandbox"
        || norm.ends_with("/nova/chat_sandbox")
        || norm.contains("/nova/chat_sandbox/")
}

fn atomic_write_json(path: &PathBuf, serialized: &str) -> Result<(), String> {
    if let Some(parent) = path.parent() {
        std::fs::create_dir_all(parent).map_err(|e| format!("Failed to create dir: {e}"))?;
    }
    let tmp = path.with_extension("json.tmp");
    std::fs::write(&tmp, serialized).map_err(|e| format!("Failed to write temp file: {e}"))?;
    let _ = std::fs::remove_file(path);
    std::fs::rename(&tmp, path).map_err(|e| format!("Failed to commit file: {e}"))?;
    Ok(())
}

pub fn filter_persistent_threads(threads: &[ChatThread]) -> Vec<ChatThread> {
    threads
        .iter()
        .filter(|t| !t.ephemeral)
        .cloned()
        .collect()
}

pub fn load_chat_threads() -> Vec<ChatThread> {
    let path = chat_threads_path();
    let mut threads: Vec<ChatThread> = std::fs::read_to_string(&path)
        .ok()
        .and_then(|raw| serde_json::from_str::<Vec<ChatThread>>(&raw).ok())
        .unwrap_or_default();
    for thread in &mut threads {
        if let Some(m) = thread.model.as_deref() {
            let normalized = normalize_legacy_model_id(&thread.provider, m);
            thread.model = if normalized.is_empty() {
                None
            } else {
                Some(normalized)
            };
        }
    }
    filter_persistent_threads(&threads)
}

pub fn save_chat_threads(threads: &[ChatThread]) -> Result<(), String> {
    let persistent = filter_persistent_threads(threads);
    let serialized = serde_json::to_string_pretty(&persistent)
        .map_err(|e| format!("Failed to serialize chat threads: {e}"))?;
    atomic_write_json(&chat_threads_path(), &serialized)
}

fn load_secrets_map() -> BTreeMap<String, String> {
    let path = chat_secrets_path();
    std::fs::read_to_string(&path)
        .ok()
        .and_then(|raw| serde_json::from_str::<BTreeMap<String, String>>(&raw).ok())
        .unwrap_or_default()
}

fn save_secrets_map(map: &BTreeMap<String, String>) -> Result<(), String> {
    let serialized = serde_json::to_string_pretty(map)
        .map_err(|e| format!("Failed to serialize chat secrets: {e}"))?;
    atomic_write_json(&chat_secrets_path(), &serialized)
}

pub fn is_valid_secret_provider(provider: &str) -> bool {
    SECRET_PROVIDERS.contains(&provider.trim())
}

pub fn mask_api_key(raw: &str) -> String {
    let trimmed = raw.trim();
    let chars: Vec<char> = trimmed.chars().collect();
    if chars.is_empty() {
        return String::new();
    }
    if chars.len() <= 8 {
        return "•".repeat(chars.len());
    }
    let head: String = chars.iter().take(4).collect();
    let tail: String = chars.iter().skip(chars.len() - 4).collect();
    format!("{head}…{tail}")
}

pub fn get_chat_secrets_status() -> Value {
    let map = load_secrets_map();
    let mut configured = BTreeMap::new();
    let mut masked = BTreeMap::new();
    for p in SECRET_PROVIDERS {
        let key = map.get(p).map(|s| s.trim()).filter(|s| !s.is_empty());
        configured.insert(p, key.is_some());
        masked.insert(p, key.map(mask_api_key));
    }
    json!({
        "configured": configured,
        "masked": masked,
    })
}

pub fn set_chat_secret(provider: &str, api_key: &str) -> Result<Value, String> {
    let normalized = provider.trim().to_ascii_lowercase();
    if !is_valid_secret_provider(&normalized) {
        return Err(format!("Unsupported secret provider '{provider}'."));
    }
    let mut map = load_secrets_map();
    let trimmed = api_key.trim();
    if trimmed.is_empty() {
        map.remove(&normalized);
    } else {
        map.insert(normalized, trimmed.to_string());
    }
    save_secrets_map(&map)?;
    Ok(get_chat_secrets_status())
}

pub fn validate_http_base_url(raw: &str) -> Result<String, String> {
    if raw.chars().any(|c| c.is_control()) {
        return Err("Base URL contains invalid control characters".to_string());
    }
    let trimmed = raw.trim();
    let lower = trimmed.to_ascii_lowercase();
    if !(lower.starts_with("http://") || lower.starts_with("https://")) {
        return Err("Base URL must start with http:// or https://".to_string());
    }
    if trimmed.len() > 512 || trimmed.chars().any(|c| c.is_whitespace()) {
        return Err("Base URL contains invalid whitespace".to_string());
    }
    let parsed = reqwest::Url::parse(trimmed).map_err(|e| format!("Invalid Base URL: {e}"))?;
    if parsed.host_str().is_none() {
        return Err("Base URL must include a hostname".to_string());
    }
    Ok(trimmed.trim_end_matches('/').to_string())
}

pub fn parse_image_data_url(data_url: &str) -> Option<(String, String)> {
    let (mime, b64) = parse_data_url_with_mime(data_url)?;
    if !mime.starts_with("image/") {
        return None;
    }
    Some((mime, b64))
}

fn parse_pdf_data_url(data_url: &str) -> Option<String> {
    let (mime, b64) = parse_data_url_with_mime(data_url)?;
    if mime == "application/pdf" {
        Some(b64)
    } else {
        None
    }
}

fn attachment_is_image(att: &ChatAttachment) -> bool {
    att.kind.as_deref().unwrap_or("image") == "image" && parse_image_data_url(&att.data_url).is_some()
}

fn format_text_file_attachment(att: &ChatAttachment) -> Option<String> {
    let txt = att.text_content.as_deref()?;
    if txt.is_empty() {
        return None;
    }
    let capped: String = if txt.chars().count() > 48_000 {
        format!(
            "{}\n… (truncated)",
            txt.chars().take(48_000).collect::<String>()
        )
    } else {
        txt.to_string()
    };
    let name = sanitize_attachment_filename(&att.name);
    Some(format!(
        "<attached_file name=\"{name}\">\n{capped}\n</attached_file>"
    ))
}

fn default_model_for_provider(provider: &str) -> &'static str {
    match provider {
        "gemini" => "gemini-3.8-flash",
        "openai" => "gpt-6.2-sol",
        "anthropic" => "claude-sonnet-5-5",
        "groq" => "openai/gpt-oss-120b",
        "openrouter" => "google/gemini-3.8-flash",
        "ollama" => "gemma4:12b",
        _ => "",
    }
}

pub fn normalize_legacy_model_id(provider: &str, model: &str) -> String {
    let trimmed = model.trim();
    if trimmed.is_empty() {
        return String::new();
    }
    let normalized_provider = provider.trim().to_ascii_lowercase();
    let stripped = if normalized_provider == "gemini" {
        trimmed.trim_start_matches("models/").trim()
    } else {
        trimmed
    };
    let lower = stripped.to_ascii_lowercase();

    let mapped = match normalized_provider.as_str() {
        "gemini" => match lower.as_str() {
            "gemini-2.5-flash" | "gemini-2.0-flash" | "gemini-1.5-flash" => Some("gemini-3.8-flash"),
            "gemini-2.5-flash-lite" | "gemini-2.0-flash-lite" => Some("gemini-3.5-flash-lite"),
            "gemini-2.5-pro" | "gemini-1.5-pro" => Some("gemini-4-neon"),
            _ => None,
        },
        "openai" => match lower.as_str() {
            "gpt-4o-mini" => Some("gpt-6-luna"),
            "gpt-4o" => Some("gpt-6.2-sol"),
            "o3-mini" => Some("gpt-6.1-terra"),
            _ => None,
        },
        "anthropic" => match lower.as_str() {
            "claude-3-7-sonnet-latest" | "claude-3-5-sonnet-latest" => Some("claude-sonnet-5-5"),
            "claude-3-5-haiku-latest" => Some("claude-haiku-5-5"),
            _ => None,
        },
        "groq" => match lower.as_str() {
            "deepseek-r1-distill-llama-70b" => Some("openai/gpt-oss-120b"),
            _ => None,
        },
        "openrouter" => match lower.as_str() {
            "google/gemini-2.5-flash" => Some("google/gemini-3.8-flash"),
            "anthropic/claude-3.7-sonnet" => Some("anthropic/claude-sonnet-5.5"),
            "openai/gpt-4o-mini" => Some("openai/gpt-6-luna"),
            _ => None,
        },
        _ => None,
    };

    mapped.unwrap_or(stripped).to_string()
}

fn resolve_provider_model(
    provider: &str,
    requested_model: Option<&str>,
    settings: &NovaSettings,
) -> Option<String> {
    if let Some(m) = requested_model
        .map(str::trim)
        .filter(|s| !s.is_empty() && !s.eq_ignore_ascii_case("auto"))
    {
        let normalized = normalize_legacy_model_id(provider, m);
        if !normalized.is_empty() {
            return Some(normalized);
        }
    }
    if let Some(m) = settings
        .chat
        .providers
        .get(provider)
        .and_then(|c| c.model.as_deref())
        .map(str::trim)
        .filter(|s| !s.is_empty())
    {
        let normalized = normalize_legacy_model_id(provider, m);
        if !normalized.is_empty() {
            return Some(normalized);
        }
    }
    if settings.chat.default_provider == provider {
        if let Some(m) = settings
            .chat
            .default_model
            .as_deref()
            .map(str::trim)
            .filter(|s| !s.is_empty())
        {
            let normalized = normalize_legacy_model_id(provider, m);
            if !normalized.is_empty() {
                return Some(normalized);
            }
        }
    }
    let fallback = default_model_for_provider(provider);
    if fallback.is_empty() {
        None
    } else {
        Some(fallback.to_string())
    }
}

fn resolve_ollama_base_url(requested_base_url: Option<&str>, settings: &NovaSettings) -> Result<String, String> {
    let raw = requested_base_url
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .or_else(|| {
            settings
                .chat
                .providers
                .get("ollama")
                .and_then(|c| c.base_url.as_deref())
                .map(str::trim)
                .filter(|s| !s.is_empty())
        })
        .unwrap_or(DEFAULT_OLLAMA_BASE_URL);
    validate_http_base_url(raw)
}

fn resolve_effective_system_prompt(settings: &NovaSettings, persona_id: Option<&str>) -> String {
    let pid = persona_id
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .unwrap_or(settings.chat.active_persona_id.as_str());
    let persona_prompt = settings
        .chat
        .personas
        .iter()
        .find(|p| p.id == pid)
        .or_else(|| settings.chat.personas.first())
        .map(|p| p.system_prompt.trim())
        .unwrap_or("");
    let custom_prompt = settings.chat.system_prompt.trim();

    match (persona_prompt.is_empty(), custom_prompt.is_empty()) {
        (true, true) => String::new(),
        (false, true) => persona_prompt.to_string(),
        (true, false) => custom_prompt.to_string(),
        (false, false) => format!("{persona_prompt}\n\nAdditional user instructions:\n{custom_prompt}"),
    }
}

/// UTF-8 safe byte buffer that splits incoming HTTP byte chunks on `\n` before decoding UTF-8.
#[derive(Default)]
pub struct SseLineBuffer {
    buf: Vec<u8>,
}

impl SseLineBuffer {
    pub fn push_bytes(&mut self, chunk: &[u8]) -> Vec<String> {
        self.buf.extend_from_slice(chunk);
        let mut lines = Vec::new();
        while let Some(pos) = self.buf.iter().position(|&b| b == b'\n') {
            let mut raw_line: Vec<u8> = self.buf.drain(..=pos).collect();
            while matches!(raw_line.last(), Some(b'\n' | b'\r')) {
                raw_line.pop();
            }
            lines.push(String::from_utf8_lossy(&raw_line).to_string());
        }
        lines
    }

    pub fn flush_remaining(&mut self) -> Option<String> {
        if self.buf.is_empty() {
            return None;
        }
        while matches!(self.buf.last(), Some(b'\n' | b'\r')) {
            self.buf.pop();
        }
        let raw = std::mem::take(&mut self.buf);
        let s = String::from_utf8_lossy(&raw).to_string();
        if s.is_empty() {
            None
        } else {
            Some(s)
        }
    }
}

#[derive(Debug, PartialEq, Eq)]
pub enum SseParsedEvent {
    Delta(String),
    Reasoning(String),
    Done,
    Error(String),
}

pub fn parse_openai_sse_data(data: &str) -> Vec<SseParsedEvent> {
    let trimmed = data.trim();
    if trimmed.is_empty() {
        return Vec::new();
    }
    if trimmed == "[DONE]" {
        return vec![SseParsedEvent::Done];
    }
    let Ok(val) = serde_json::from_str::<Value>(trimmed) else {
        return Vec::new();
    };
    if let Some(err_msg) = val
        .get("error")
        .and_then(|e| e.get("message").or(Some(e)))
        .and_then(Value::as_str)
        .filter(|s| !s.trim().is_empty())
    {
        return vec![SseParsedEvent::Error(err_msg.trim().to_string())];
    }
    let mut out = Vec::new();
    if let Some(choices) = val.get("choices").and_then(Value::as_array) {
        for ch in choices {
            if let Some(delta) = ch.get("delta") {
                if let Some(r) = delta
                    .get("reasoning_content")
                    .or_else(|| delta.get("reasoning"))
                    .and_then(Value::as_str)
                {
                    if !r.is_empty() {
                        out.push(SseParsedEvent::Reasoning(r.to_string()));
                    }
                }
                if let Some(c) = delta.get("content").and_then(Value::as_str) {
                    if !c.is_empty() {
                        out.push(SseParsedEvent::Delta(c.to_string()));
                    }
                }
            }
        }
    }
    out
}

pub fn parse_gemini_sse_data(event_name: &str, data: &str) -> Vec<SseParsedEvent> {
    let trimmed = data.trim();
    if trimmed.is_empty() {
        return Vec::new();
    }
    if trimmed == "[DONE]" {
        return vec![SseParsedEvent::Done];
    }
    let Ok(val) = serde_json::from_str::<Value>(trimmed) else {
        return Vec::new();
    };
    let kind = val
        .get("event_type")
        .and_then(Value::as_str)
        .unwrap_or(event_name);

    if kind == "error" || val.get("error").is_some() {
        let msg = val
            .get("error")
            .and_then(|e| e.get("message").or(Some(e)))
            .and_then(Value::as_str)
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .unwrap_or("Gemini streaming error");
        return vec![SseParsedEvent::Error(msg.to_string())];
    }

    if kind == "interaction.completed" {
        return vec![SseParsedEvent::Done];
    }

    if kind == "step.delta" || kind == "content.delta" {
        if let Some(delta) = val.get("delta") {
            let delta_type = delta.get("type").and_then(Value::as_str).unwrap_or("");
            if delta_type == "text" {
                if let Some(t) = delta.get("text").and_then(Value::as_str) {
                    if !t.is_empty() {
                        return vec![SseParsedEvent::Delta(t.to_string())];
                    }
                }
            } else if delta_type == "thought_summary" {
                if let Some(t) = delta
                    .get("content")
                    .and_then(|c| c.get("text"))
                    .or_else(|| delta.get("text"))
                    .or_else(|| delta.get("thought_summary"))
                    .and_then(Value::as_str)
                {
                    if !t.is_empty() {
                        return vec![SseParsedEvent::Reasoning(t.to_string())];
                    }
                }
            }
        }
        return Vec::new();
    }

    let mut out = Vec::new();
    if let Some(parts) = val
        .get("candidates")
        .and_then(Value::as_array)
        .and_then(|arr| arr.first())
        .and_then(|c| c.get("content"))
        .and_then(|c| c.get("parts"))
        .and_then(Value::as_array)
    {
        for part in parts {
            let is_thought = part.get("thought").and_then(Value::as_bool).unwrap_or(false);
            if let Some(text) = part.get("text").and_then(Value::as_str) {
                if !text.is_empty() {
                    if is_thought {
                        out.push(SseParsedEvent::Reasoning(text.to_string()));
                    } else {
                        out.push(SseParsedEvent::Delta(text.to_string()));
                    }
                }
            }
        }
    }
    out
}

pub fn parse_anthropic_sse_data(event_name: &str, data: &str) -> Vec<SseParsedEvent> {
    let trimmed = data.trim();
    if trimmed.is_empty() {
        return Vec::new();
    }
    let Ok(val) = serde_json::from_str::<Value>(trimmed) else {
        return Vec::new();
    };
    let kind = if !event_name.is_empty() {
        event_name
    } else {
        val.get("type").and_then(Value::as_str).unwrap_or("")
    };
    match kind {
        "content_block_delta" => {
            let delta = val.get("delta");
            let delta_type = delta
                .and_then(|d| d.get("type"))
                .and_then(Value::as_str)
                .unwrap_or("");
            if delta_type == "thinking_delta" {
                if let Some(t) = delta.and_then(|d| d.get("thinking")).and_then(Value::as_str) {
                    if !t.is_empty() {
                        return vec![SseParsedEvent::Reasoning(t.to_string())];
                    }
                }
            } else if let Some(t) = delta.and_then(|d| d.get("text")).and_then(Value::as_str) {
                if !t.is_empty() {
                    return vec![SseParsedEvent::Delta(t.to_string())];
                }
            }
            Vec::new()
        }
        "message_stop" => vec![SseParsedEvent::Done],
        "error" => {
            let msg = val
                .get("error")
                .and_then(|e| e.get("message"))
                .and_then(Value::as_str)
                .unwrap_or("Anthropic streaming error");
            vec![SseParsedEvent::Error(msg.to_string())]
        }
        _ => Vec::new(),
    }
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

        let result = run_chat_provider_turn(
            &core_task,
            &settings,
            &req,
            &provider_task,
            model_task.as_deref(),
            &system_prompt,
            temperature,
            &run_id_task,
            &thread_id_task,
            &message_id_task,
            child_pid_task.clone(),
        )
        .await;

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

#[allow(clippy::too_many_arguments)]
async fn run_chat_provider_turn(
    core: &AppCore,
    settings: &NovaSettings,
    req: &ChatSendRequest,
    provider: &str,
    model: Option<&str>,
    system_prompt: &str,
    temperature: f32,
    run_id: &str,
    thread_id: &str,
    message_id: &str,
    child_pid: Arc<Mutex<Option<u32>>>,
) -> Result<(String, Option<String>, Option<String>, Option<String>), String> {
    if provider == "cli_agy" || provider == "cli_codex" || provider == "cli_claude" {
        return run_cli_relay_turn(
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
        )
        .await;
    }

    let secrets = load_secrets_map();
    let api_key = secrets.get(provider).cloned().unwrap_or_default();
    let client = reqwest::Client::builder()
        .timeout(Duration::from_secs(180))
        .build()
        .map_err(|e| format!("Failed to initialize HTTP client: {e}"))?;

    match provider {
        "gemini" => {
            let model_id = model.unwrap_or_else(|| default_model_for_provider("gemini"));
            run_gemini_sse(
                &client,
                core,
                &api_key,
                model_id,
                system_prompt,
                temperature,
                req,
                run_id,
                thread_id,
                message_id,
            )
            .await
            .map(|(c, r)| (c, r, Some(model_id.to_string()), None))
        }
        "anthropic" => {
            let model_id = model.unwrap_or_else(|| default_model_for_provider("anthropic"));
            run_anthropic_sse(
                &client,
                core,
                &api_key,
                model_id,
                system_prompt,
                temperature,
                req,
                run_id,
                thread_id,
                message_id,
            )
            .await
            .map(|(c, r)| (c, r, Some(model_id.to_string()), None))
        }
        "openai" | "groq" | "openrouter" | "ollama" => {
            let model_id = model.unwrap_or_else(|| default_model_for_provider(provider));
            let endpoint = match provider {
                "openai" => "https://api.openai.com/v1/chat/completions".to_string(),
                "groq" => "https://api.groq.com/openai/v1/chat/completions".to_string(),
                "openrouter" => "https://openrouter.ai/api/v1/chat/completions".to_string(),
                _ => {
                    let base = resolve_ollama_base_url(None, settings)?;
                    format!("{base}/chat/completions")
                }
            };
            run_openai_compat_sse(
                &client,
                core,
                provider,
                &endpoint,
                &api_key,
                model_id,
                system_prompt,
                temperature,
                req,
                run_id,
                thread_id,
                message_id,
            )
            .await
            .map(|(c, r)| (c, r, Some(model_id.to_string()), None))
        }
        _ => Err(format!("Unsupported provider '{provider}'.")),
    }
}

#[allow(clippy::too_many_arguments)]
async fn run_cli_relay_turn(
    core: &AppCore,
    settings: &NovaSettings,
    req: &ChatSendRequest,
    provider: &str,
    model: Option<&str>,
    system_prompt: &str,
    run_id: &str,
    thread_id: &str,
    message_id: &str,
    child_pid: Arc<Mutex<Option<u32>>>,
) -> Result<(String, Option<String>, Option<String>, Option<String>), String> {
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

    let outcome = tokio::task::spawn_blocking(move || -> Result<(String, Option<String>, Option<String>, Option<String>), String> {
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

fn build_gemini_interaction_content(text: &str, attachments: &[ChatAttachment]) -> Vec<Value> {
    let mut content = Vec::new();
    if !text.trim().is_empty() {
        content.push(json!({ "type": "text", "text": text }));
    }
    for att in attachments {
        if attachment_is_image(att) {
            if let Some((mime, b64)) = parse_image_data_url(&att.data_url) {
                content.push(json!({
                    "type": "image",
                    "mime_type": mime,
                    "data": b64,
                }));
            }
        } else if let Some(pdf_b64) = parse_pdf_data_url(&att.data_url) {
            content.push(json!({
                "type": "document",
                "mime_type": "application/pdf",
                "data": pdf_b64,
            }));
        } else if let Some(txt_block) = format_text_file_attachment(att) {
            content.push(json!({
                "type": "text",
                "text": txt_block,
            }));
        } else {
            let name = sanitize_attachment_filename(&att.name);
            content.push(json!({
                "type": "text",
                "text": format!("[Attached file: {name}]"),
            }));
        }
    }
    content
}

pub fn build_gemini_interactions_body(
    model: &str,
    system_prompt: &str,
    req: &ChatSendRequest,
) -> Value {
    let clean_model = normalize_legacy_model_id("gemini", model);
    let mut steps = Vec::new();
    for msg in &req.messages {
        let content = build_gemini_interaction_content(&msg.content, &msg.attachments);
        if !content.is_empty() {
            let step_type = if msg.role == "assistant" {
                "model_output"
            } else {
                "user_input"
            };
            steps.push(json!({
                "type": step_type,
                "content": content,
            }));
        }
    }

    let current_content = build_gemini_interaction_content(&req.prompt, &req.attachments);
    steps.push(json!({
        "type": "user_input",
        "content": current_content,
    }));

    let mut body = json!({
        "model": clean_model,
        "store": false,
        "stream": true,
        "input": steps,
    });
    if !system_prompt.trim().is_empty() {
        body["system_instruction"] = json!(system_prompt.trim());
    }
    body
}

#[allow(clippy::too_many_arguments)]
async fn run_gemini_sse(
    client: &reqwest::Client,
    core: &AppCore,
    api_key: &str,
    model: &str,
    system_prompt: &str,
    _temperature: f32,
    req: &ChatSendRequest,
    run_id: &str,
    thread_id: &str,
    message_id: &str,
) -> Result<(String, Option<String>), String> {
    let body = build_gemini_interactions_body(model, system_prompt, req);
    let resp = client
        .post("https://generativelanguage.googleapis.com/v1beta/interactions")
        .header("x-goog-api-key", api_key.trim())
        .header("Api-Revision", "2026-05-20")
        .json(&body)
        .send()
        .await
        .map_err(|e| format!("Gemini request failed: {e}"))?;

    if !resp.status().is_success() {
        let status = resp.status();
        let text = resp.text().await.unwrap_or_default();
        return Err(extract_api_error_message("Gemini", status.as_u16(), &text));
    }

    stream_sse_response(resp, core, run_id, thread_id, message_id, |ev_name, data| {
        parse_gemini_sse_data(ev_name, data)
    })
    .await
}

#[allow(clippy::too_many_arguments)]
async fn run_anthropic_sse(
    client: &reqwest::Client,
    core: &AppCore,
    api_key: &str,
    model: &str,
    system_prompt: &str,
    temperature: f32,
    req: &ChatSendRequest,
    run_id: &str,
    thread_id: &str,
    message_id: &str,
) -> Result<(String, Option<String>), String> {
    let mut messages = Vec::new();
    for msg in &req.messages {
        let blocks = build_anthropic_content_blocks(&msg.content, &msg.attachments);
        if !blocks.is_empty() {
            let role = if msg.role == "assistant" { "assistant" } else { "user" };
            messages.push(json!({ "role": role, "content": blocks }));
        }
    }
    let current_blocks = build_anthropic_content_blocks(&req.prompt, &req.attachments);
    messages.push(json!({ "role": "user", "content": current_blocks }));

    let mut body = json!({
        "model": model,
        "max_tokens": 4096,
        "stream": true,
        "temperature": temperature,
        "messages": messages,
    });
    if !system_prompt.trim().is_empty() {
        body["system"] = json!(system_prompt);
    }

    let resp = client
        .post("https://api.anthropic.com/v1/messages")
        .header("x-api-key", api_key.trim())
        .header("anthropic-version", "2023-06-01")
        .json(&body)
        .send()
        .await
        .map_err(|e| format!("Anthropic request failed: {e}"))?;

    if !resp.status().is_success() {
        let status = resp.status();
        let text = resp.text().await.unwrap_or_default();
        return Err(extract_api_error_message("Anthropic", status.as_u16(), &text));
    }

    stream_sse_response(resp, core, run_id, thread_id, message_id, |ev_name, data| {
        parse_anthropic_sse_data(ev_name, data)
    })
    .await
}

fn build_anthropic_content_blocks(text: &str, attachments: &[ChatAttachment]) -> Vec<Value> {
    let mut blocks = Vec::new();
    for att in attachments {
        if attachment_is_image(att) {
            if let Some((mime, b64)) = parse_image_data_url(&att.data_url) {
                blocks.push(json!({
                    "type": "image",
                    "source": {
                        "type": "base64",
                        "media_type": mime,
                        "data": b64,
                    }
                }));
            }
        } else if let Some(pdf_b64) = parse_pdf_data_url(&att.data_url) {
            blocks.push(json!({
                "type": "document",
                "source": {
                    "type": "base64",
                    "media_type": "application/pdf",
                    "data": pdf_b64,
                }
            }));
        } else if let Some(txt_block) = format_text_file_attachment(att) {
            blocks.push(json!({ "type": "text", "text": txt_block }));
        } else {
            let name = sanitize_attachment_filename(&att.name);
            blocks.push(json!({
                "type": "text",
                "text": format!("[Attached file: {name}]"),
            }));
        }
    }
    if !text.trim().is_empty() {
        blocks.push(json!({ "type": "text", "text": text }));
    }
    blocks
}

pub fn supports_openai_temperature(provider: &str, model: &str) -> bool {
    if provider.trim().eq_ignore_ascii_case("openai") {
        let lower = model.trim().to_ascii_lowercase();
        if lower.starts_with("gpt-6")
            || lower.starts_with("gpt-5")
            || lower.starts_with("o1")
            || lower.starts_with("o3")
            || lower.starts_with("o4")
        {
            return false;
        }
    }
    true
}

#[allow(clippy::too_many_arguments)]
async fn run_openai_compat_sse(
    client: &reqwest::Client,
    core: &AppCore,
    provider: &str,
    endpoint: &str,
    api_key: &str,
    model: &str,
    system_prompt: &str,
    temperature: f32,
    req: &ChatSendRequest,
    run_id: &str,
    thread_id: &str,
    message_id: &str,
) -> Result<(String, Option<String>), String> {
    let mut messages = Vec::new();
    if !system_prompt.trim().is_empty() {
        messages.push(json!({ "role": "system", "content": system_prompt }));
    }
    for msg in &req.messages {
        let role = if msg.role == "assistant" { "assistant" } else { "user" };
        let content = build_openai_message_content(&msg.content, &msg.attachments);
        messages.push(json!({ "role": role, "content": content }));
    }
    let current_content = build_openai_message_content(&req.prompt, &req.attachments);
    messages.push(json!({ "role": "user", "content": current_content }));

    let mut body = json!({
        "model": model,
        "stream": true,
        "messages": messages,
    });
    if supports_openai_temperature(provider, model) {
        body["temperature"] = json!(temperature);
    }

    let mut builder = client.post(endpoint).json(&body);
    if !api_key.trim().is_empty() {
        builder = builder.bearer_auth(api_key.trim());
    }
    if provider == "openrouter" {
        builder = builder
            .header("HTTP-Referer", "https://nova.local")
            .header("X-Title", "NOVA");
    }

    let resp = builder
        .send()
        .await
        .map_err(|e| format!("{provider} request failed: {e}"))?;

    if !resp.status().is_success() {
        let status = resp.status();
        let text = resp.text().await.unwrap_or_default();
        return Err(extract_api_error_message(provider, status.as_u16(), &text));
    }

    stream_sse_response(resp, core, run_id, thread_id, message_id, |_, data| {
        parse_openai_sse_data(data)
    })
    .await
}

fn build_openai_message_content(text: &str, attachments: &[ChatAttachment]) -> Value {
    if attachments.is_empty() {
        return json!(text);
    }
    let has_images = attachments.iter().any(attachment_is_image);
    if !has_images {
        let mut combined = String::new();
        if !text.trim().is_empty() {
            combined.push_str(text);
        }
        for att in attachments {
            if let Some(txt_block) = format_text_file_attachment(att) {
                if !combined.is_empty() {
                    combined.push_str("\n\n");
                }
                combined.push_str(&txt_block);
            } else {
                let name = sanitize_attachment_filename(&att.name);
                if !combined.is_empty() {
                    combined.push_str("\n\n");
                }
                combined.push_str(&format!("[Attached file: {name}]"));
            }
        }
        return json!(combined);
    }
    let mut parts = Vec::new();
    if !text.trim().is_empty() {
        parts.push(json!({ "type": "text", "text": text }));
    }
    for att in attachments {
        if attachment_is_image(att) {
            parts.push(json!({
                "type": "image_url",
                "image_url": { "url": att.data_url }
            }));
        } else if let Some(txt_block) = format_text_file_attachment(att) {
            parts.push(json!({
                "type": "text",
                "text": txt_block
            }));
        } else {
            let name = sanitize_attachment_filename(&att.name);
            parts.push(json!({
                "type": "text",
                "text": format!("[Attached file: {name}]")
            }));
        }
    }
    if parts.is_empty() {
        json!(text)
    } else {
        json!(parts)
    }
}

async fn stream_sse_response<F>(
    resp: reqwest::Response,
    core: &AppCore,
    run_id: &str,
    thread_id: &str,
    message_id: &str,
    parser: F,
) -> Result<(String, Option<String>), String>
where
    F: Fn(&str, &str) -> Vec<SseParsedEvent>,
{
    let mut byte_stream = resp.bytes_stream();
    let mut line_buf = SseLineBuffer::default();
    let mut current_event = String::new();
    let mut data_lines: Vec<String> = Vec::new();
    let mut acc_content = String::new();
    let mut acc_reasoning = String::new();

    let flush_event = |ev_name: &mut String,
                       d_lines: &mut Vec<String>,
                       acc_c: &mut String,
                       acc_r: &mut String|
     -> Result<bool, String> {
        if d_lines.is_empty() {
            ev_name.clear();
            return Ok(false);
        }
        let joined = d_lines.join("\n");
        d_lines.clear();
        let parsed = parser(ev_name, &joined);
        ev_name.clear();

        for item in parsed {
            match item {
                SseParsedEvent::Delta(delta) => {
                    acc_c.push_str(&delta);
                    emit_chat_stream(
                        core,
                        json!({
                            "type": "chat_stream",
                            "event": "delta",
                            "runId": run_id,
                            "threadId": thread_id,
                            "messageId": message_id,
                            "delta": delta,
                        }),
                    );
                }
                SseParsedEvent::Reasoning(text) => {
                    acc_r.push_str(&text);
                    emit_chat_stream(
                        core,
                        json!({
                            "type": "chat_stream",
                            "event": "reasoning",
                            "runId": run_id,
                            "threadId": thread_id,
                            "messageId": message_id,
                            "text": text,
                        }),
                    );
                }
                SseParsedEvent::Done => return Ok(true),
                SseParsedEvent::Error(err) => return Err(err),
            }
        }
        Ok(false)
    };

    while let Some(chunk_res) = byte_stream.next().await {
        let chunk = chunk_res.map_err(|e| format!("Stream read error: {e}"))?;
        for line in line_buf.push_bytes(&chunk) {
            if line.is_empty() {
                if flush_event(
                    &mut current_event,
                    &mut data_lines,
                    &mut acc_content,
                    &mut acc_reasoning,
                )? {
                    return Ok((
                        acc_content,
                        (!acc_reasoning.trim().is_empty()).then_some(acc_reasoning),
                    ));
                }
            } else if let Some(ev) = line.strip_prefix("event:") {
                current_event = ev.trim().to_string();
            } else if let Some(data) = line.strip_prefix("data:") {
                data_lines.push(data.trim_start().to_string());
            }
        }
    }

    if let Some(tail) = line_buf.flush_remaining() {
        if let Some(data) = tail.strip_prefix("data:") {
            data_lines.push(data.trim_start().to_string());
        }
    }
    let _ = flush_event(
        &mut current_event,
        &mut data_lines,
        &mut acc_content,
        &mut acc_reasoning,
    )?;

    Ok((
        acc_content,
        (!acc_reasoning.trim().is_empty()).then_some(acc_reasoning),
    ))
}

fn extract_api_error_message(provider: &str, status: u16, body: &str) -> String {
    if let Ok(v) = serde_json::from_str::<Value>(body) {
        if let Some(msg) = v
            .get("error")
            .and_then(|e| e.get("message").or(Some(e)))
            .or_else(|| v.get("message"))
            .and_then(Value::as_str)
            .map(str::trim)
            .filter(|s| !s.is_empty())
        {
            return format!("{provider} ({status}): {msg}");
        }
    }
    let snippet: String = body.trim().chars().take(220).collect();
    if snippet.is_empty() {
        format!("{provider} returned HTTP {status}")
    } else {
        format!("{provider} ({status}): {snippet}")
    }
}

pub async fn test_chat_provider(
    provider: &str,
    _model: Option<&str>,
    base_url: Option<&str>,
    settings: &NovaSettings,
) -> Result<(u128, String), String> {
    let normalized = provider.trim().to_ascii_lowercase();
    let started = Instant::now();

    if normalized == "cli_agy" {
        let p = adapter_for(AgentProvider::Agy)
            .resolve_cli_path()
            .ok_or_else(|| "Antigravity CLI (agy.exe) not found.".to_string())?;
        return Ok((
            started.elapsed().as_millis(),
            format!("Antigravity CLI ready ({})", p.display()),
        ));
    }
    if normalized == "cli_codex" {
        let p = adapter_for(AgentProvider::CodexCli)
            .resolve_cli_path()
            .ok_or_else(|| "Codex CLI (codex.exe) not found on PATH.".to_string())?;
        return Ok((
            started.elapsed().as_millis(),
            format!("Codex CLI ready ({})", p.display()),
        ));
    }
    if normalized == "cli_claude" {
        let p = adapter_for(AgentProvider::ClaudeCli).resolve_cli_path().ok_or_else(|| "Claude Code CLI (claude.exe) not found.".to_string())?;
        return Ok((started.elapsed().as_millis(), format!("Claude Code CLI ready ({})", p.display())));
    }

    let secrets = load_secrets_map();
    let api_key = secrets.get(&normalized).cloned().unwrap_or_default();
    if normalized != "ollama" && api_key.trim().is_empty() {
        return Err("API key is not saved yet.".to_string());
    }

    let client = reqwest::Client::builder()
        .timeout(Duration::from_secs(15))
        .build()
        .map_err(|e| format!("HTTP client error: {e}"))?;

    match normalized.as_str() {
        "gemini" => {
            let resp = client
                .get("https://generativelanguage.googleapis.com/v1beta/models?pageSize=50")
                .header("x-goog-api-key", api_key.trim())
                .send()
                .await
                .map_err(|e| format!("Connection failed: {e}"))?;
            if !resp.status().is_success() {
                let st = resp.status().as_u16();
                let txt = resp.text().await.unwrap_or_default();
                return Err(extract_api_error_message("Gemini", st, &txt));
            }
            let count = resp
                .json::<Value>()
                .await
                .ok()
                .and_then(|v| v.get("models").and_then(Value::as_array).map(|a| a.len()));
            let msg = match count {
                Some(n) => format!("Connected to Gemini ({n} models available)."),
                None => "Connected to Gemini.".to_string(),
            };
            Ok((started.elapsed().as_millis(), msg))
        }
        "anthropic" => {
            let resp = client
                .get("https://api.anthropic.com/v1/models?limit=20")
                .header("x-api-key", api_key.trim())
                .header("anthropic-version", "2023-06-01")
                .send()
                .await
                .map_err(|e| format!("Connection failed: {e}"))?;
            if !resp.status().is_success() {
                let st = resp.status().as_u16();
                let txt = resp.text().await.unwrap_or_default();
                return Err(extract_api_error_message("Anthropic", st, &txt));
            }
            let count = resp
                .json::<Value>()
                .await
                .ok()
                .and_then(|v| v.get("data").and_then(Value::as_array).map(|a| a.len()));
            let msg = match count {
                Some(n) => format!("Connected to Anthropic ({n} models available)."),
                None => "Connected to Anthropic.".to_string(),
            };
            Ok((started.elapsed().as_millis(), msg))
        }
        "openai" | "groq" | "openrouter" | "ollama" => {
            let models_url = match normalized.as_str() {
                "openai" => "https://api.openai.com/v1/models".to_string(),
                "groq" => "https://api.groq.com/openai/v1/models".to_string(),
                "openrouter" => "https://openrouter.ai/api/v1/auth/key".to_string(),
                _ => {
                    let base = resolve_ollama_base_url(base_url, settings)?;
                    format!("{base}/models")
                }
            };
            let mut req = client.get(&models_url);
            if !api_key.trim().is_empty() {
                req = req.bearer_auth(api_key.trim());
            }
            let resp = req.send().await.map_err(|e| format!("Connection failed: {e}"))?;
            if !resp.status().is_success() {
                let st = resp.status().as_u16();
                let txt = resp.text().await.unwrap_or_default();
                return Err(extract_api_error_message(&normalized, st, &txt));
            }
            Ok((
                started.elapsed().as_millis(),
                format!("Connected to {normalized}."),
            ))
        }
        _ => Err(format!("Unsupported provider '{provider}'.")),
    }
}

pub async fn list_local_models(
    base_url: Option<&str>,
    settings: &NovaSettings,
) -> Result<Vec<String>, String> {
    let base = resolve_ollama_base_url(base_url, settings)?;
    let secrets = load_secrets_map();
    let api_key = secrets.get("ollama").cloned().unwrap_or_default();

    let client = reqwest::Client::builder()
        .timeout(Duration::from_secs(6))
        .build()
        .map_err(|e| format!("HTTP client error: {e}"))?;

    let mut models = Vec::new();

    // 1. OpenAI-compatible /models (works for Ollama /v1, LM Studio, vLLM, llama.cpp)
    let mut req = client.get(format!("{base}/models"));
    if !api_key.trim().is_empty() {
        req = req.bearer_auth(api_key.trim());
    }
    if let Ok(resp) = req.send().await {
        if resp.status().is_success() {
            if let Ok(v) = resp.json::<Value>().await {
                if let Some(arr) = v.get("data").and_then(Value::as_array) {
                    for item in arr {
                        if let Some(id) = item.get("id").and_then(Value::as_str) {
                            let clean = id.trim();
                            if !clean.is_empty() && !models.iter().any(|m| m == clean) {
                                models.push(clean.to_string());
                            }
                        }
                    }
                }
            }
        }
    }

    // 2. Fallback to native Ollama /api/tags
    if models.is_empty() {
        let root = base.strip_suffix("/v1").unwrap_or(&base);
        if let Ok(resp) = client.get(format!("{root}/api/tags")).send().await {
            if resp.status().is_success() {
                if let Ok(v) = resp.json::<Value>().await {
                    if let Some(arr) = v.get("models").and_then(Value::as_array) {
                        for item in arr {
                            if let Some(name) = item.get("name").and_then(Value::as_str) {
                                let clean = name.trim();
                                if !clean.is_empty() && !models.iter().any(|m| m == clean) {
                                    models.push(clean.to_string());
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    if models.is_empty() {
        return Err(format!(
            "No models found at {base}. Make sure Ollama or LM Studio is running."
        ));
    }

    Ok(models)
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

        let oai_text_only = build_openai_message_content("Explain", &[txt_att.clone()]);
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
