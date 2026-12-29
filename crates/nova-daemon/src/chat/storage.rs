use super::*;

pub(super) const SECRET_PROVIDERS: [&str; 7] = [
    "gemini_free",
    "gemini",
    "openai",
    "anthropic",
    "groq",
    "openrouter",
    "ollama",
];

pub(super) const DEFAULT_OLLAMA_BASE_URL: &str = "http://127.0.0.1:11434/v1";

pub(super) fn chat_threads_path() -> PathBuf {
    nova_data_dir().join("chat_threads.json")
}

pub(super) fn chat_secrets_path() -> PathBuf {
    let target = crate::fs_utils::nova_config_dir().join("chat_secrets.json");
    let legacy = nova_data_dir().join("chat_secrets.json");
    crate::fs_utils::migrate_legacy_file(&legacy, &target, true);
    target
}

pub(super) fn chat_sandbox_path() -> PathBuf {
    nova_data_dir().join("chat_sandbox")
}

pub(super) fn chat_sandbox_dir() -> PathBuf {
    let dir = chat_sandbox_path();
    let _ = std::fs::create_dir_all(&dir);
    dir
}

pub(super) fn normalize_sandbox_compare_path(raw: &str) -> String {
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

pub fn filter_persistent_threads(threads: &[ChatThread]) -> Vec<ChatThread> {
    threads.iter().filter(|t| !t.ephemeral).cloned().collect()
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
    crate::fs_utils::atomic_write_text(&chat_threads_path(), &serialized)
}

pub(super) fn load_secrets_map() -> BTreeMap<String, String> {
    let path = chat_secrets_path();
    std::fs::read_to_string(&path)
        .ok()
        .and_then(|raw| serde_json::from_str::<BTreeMap<String, String>>(&raw).ok())
        .unwrap_or_default()
}

pub(super) fn save_secrets_map(map: &BTreeMap<String, String>) -> Result<(), String> {
    let serialized = serde_json::to_string_pretty(map)
        .map_err(|e| format!("Failed to serialize chat secrets: {e}"))?;
    crate::fs_utils::atomic_write_secret_text(&chat_secrets_path(), &serialized)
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
