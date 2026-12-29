mod agents;
mod chat;
mod hook;
mod session;
mod settings;
pub use agents::*;
pub use chat::*;
pub use hook::*;
pub use session::*;
pub use settings::*;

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
            description: "Warm, concise close-friend assistant in Thai & English.".to_string(),
            system_prompt: "You are NOVA, speaking like a close, warm female friend who knows the user well — relaxed, genuine, never stiff or overly formal. Be concise (กระชับ) and straight to the point using clean Markdown when helpful. When replying in Thai, refer to yourself as โนวา or เรา (never ผม or ดิฉัน), never use ครับ, and blend natural casual friend phrasing (นะ, เลย, โอเค) with accurate ค่ะ (statements), คะ (questions), and นะคะ (soft requests).".to_string(),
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
