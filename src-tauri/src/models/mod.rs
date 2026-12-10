mod hook;
mod chat;
mod settings;
mod session;
mod agents;
mod dev_shelf;
pub use hook::*;
pub use chat::*;
pub use settings::*;
pub use session::*;
pub use agents::*;
pub use dev_shelf::*;

use serde::{Deserialize, Serialize};

use serde_json::Value;

fn default_true() -> bool {
    true
}

fn default_agent_provider_setting() -> String {
    "last_used".to_string()
}

fn default_model_mode() -> String {
    "last_used".to_string()
}

fn default_calendar_week_start() -> String {
    "monday".to_string()
}

fn default_calendar_reminder_minutes() -> u32 {
    15
}

fn default_focus_minutes() -> u32 {
    25
}

fn default_focus_short_break_minutes() -> u32 {
    5
}

fn default_focus_long_break_minutes() -> u32 {
    15
}

fn default_time_format() -> String {
    "24h".to_string()
}

fn default_chat_provider() -> String {
    "cli_agy".to_string()
}

fn default_chat_persona_id() -> String {
    "general".to_string()
}

fn default_chat_temperature() -> f32 {
    0.7
}

fn default_chat_personas() -> Vec<ChatPersonaPreset> {
    vec![
        ChatPersonaPreset {
            id: "general".to_string(),
            name: "General".to_string(),
            description: "Clear, concise everyday assistant for quick answers and ideas.".to_string(),
            system_prompt: "You are NOVA, a helpful, concise everyday AI assistant. Answer directly, accurately, and clearly using clean Markdown when helpful.".to_string(),
            built_in: true,
        },
        ChatPersonaPreset {
            id: "study".to_string(),
            name: "Study Tutor".to_string(),
            description: "Step-by-step CS & Software Engineering explanations with intuition first.".to_string(),
            system_prompt: "You are NOVA Study Tutor for a Software Engineering student. Explain concepts with clear intuition first, concrete examples, edge cases, and time/space complexity when relevant.".to_string(),
            built_in: true,
        },
        ChatPersonaPreset {
            id: "bilingual".to_string(),
            name: "Bilingual EN/TH".to_string(),
            description: "Natural Thai + English technical code-switching and translation.".to_string(),
            system_prompt: "You are NOVA Bilingual Assistant fluent in Thai (ภาษาไทย) and English. Match the user's language naturally, keep technical terms in English when clearer, and help translate or proofread cleanly.".to_string(),
            built_in: true,
        },
        ChatPersonaPreset {
            id: "code".to_string(),
            name: "Code Explainer".to_string(),
            description: "Diagnose errors, trace bugs, and explain snippets without editing files.".to_string(),
            system_prompt: "You are NOVA Code Explainer. Analyze code snippets, stack traces, and architecture questions concisely. Point out root causes, pitfalls, and clean fixes.".to_string(),
            built_in: true,
        },
    ]
}

fn default_chat_providers() -> std::collections::BTreeMap<String, ChatProviderConfig> {
    let mut map = std::collections::BTreeMap::new();
    map.insert(
        "ollama".to_string(),
        ChatProviderConfig {
            model: Some("gemma4:12b".to_string()),
            base_url: Some("http://127.0.0.1:11434/v1".to_string()),
        },
    );
    map
}

fn default_calendar_tags() -> Vec<String> {
    vec![
        "Class".to_string(),
        "Work".to_string(),
        "Personal".to_string(),
    ]
}

// ============================================================================
// Wave 2 (Shelf) & Wave 3 (Dev) Models
// ============================================================================

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ShelfItem {
    pub id: String,
    pub section: String, // "file" | "clipboard"
    pub kind: String,    // "text" | "image" | "file"
    pub title: String,
    pub preview: String,
    #[serde(default)]
    pub text_content: Option<String>,
    #[serde(default)]
    pub mime_type: Option<String>,
    #[serde(default)]
    pub size_bytes: u64,
    #[serde(default)]
    pub disk_path: Option<String>,
    #[serde(default)]
    pub data_url: Option<String>,
    #[serde(default)]
    pub pinned: bool,
    #[serde(default)]
    pub source: Option<String>,
    pub created_at: String,
    #[serde(default)]
    pub content_hash: String,
}
