use nova_core::fs_utils::{atomic_write_text, nova_data_dir};
use serde::{Deserialize, Serialize};
use std::path::PathBuf;

pub const DEFAULT_TRANSCRIBE_MODEL: &str = "gemini-transcribe-1";
pub const DEFAULT_SUMMARY_MODEL: &str = "gemini-3.5-flash-lite";
pub const DEFAULT_TTS_MODEL: &str = "gemini-3.8-flash-lite-tts";
pub const DEFAULT_TTS_VOICE: &str = "Leda";
pub const DEFAULT_LIVE_MODEL: &str = "gemini-live-1";
pub const DEFAULT_LIVE_TRANSLATE_MODEL: &str = "gemini-4-live-translate";

#[derive(Debug, Clone, Copy, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "snake_case")]
pub enum VoiceModeKind {
    /// Record -> transcribe -> summarize into structured notes via LLM.
    TranscribeAndSummarize,
    /// Record -> transcribe only (dictation or spoken Jarvis command dispatch).
    TranscribeOnly,
    /// Bidirectional real-time voice conversation via `gemini-live-1`.
    LiveTalk,
    /// Real-time speech-to-speech translation via `gemini-4-live-translate`.
    LiveTranslate,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct VoiceModePreset {
    pub id: String,
    pub name: String,
    #[serde(default)]
    pub description: String,
    pub kind: VoiceModeKind,
    #[serde(default)]
    pub built_in: bool,
    /// `"smart"` or `"verbatim"` (forced to `"verbatim"` when `diarization` is true).
    #[serde(default = "default_transcription_mode")]
    pub transcription_mode: String,
    #[serde(default)]
    pub diarization: bool,
    /// Optional BCP-47 hints (empty = auto-detect Thai/English/etc.).
    #[serde(default)]
    pub language_codes: Vec<String>,
    /// Optional technical terms / proper nouns to bias transcription (max 1,000).
    #[serde(default)]
    pub custom_vocabulary: Vec<String>,
    /// Summary prompt / live system instruction.
    #[serde(default)]
    pub system_prompt: String,
    /// Optional override provider for summarization (`gemini`, `cli_agy`, `ollama`, ...).
    #[serde(default)]
    pub summary_provider: Option<String>,
    /// Optional override model for summarization (defaults to `gemini-3.5-flash-lite` on Gemini).
    #[serde(default)]
    pub summary_model: Option<String>,
    /// Optional Live API model override.
    #[serde(default)]
    pub live_model: Option<String>,
    /// Optional target language for `LiveTranslate` (e.g. `"en"`, `"th"`).
    #[serde(default)]
    pub target_language_code: Option<String>,
    /// Optional prebuilt voice name for TTS / Live Talk.
    #[serde(default)]
    pub voice: Option<String>,
    /// Whether to speak the resulting summary automatically via TTS.
    #[serde(default)]
    pub auto_speak: bool,
}

fn default_transcription_mode() -> String {
    "smart".to_string()
}

pub fn built_in_voice_modes() -> Vec<VoiceModePreset> {
    vec![
        VoiceModePreset {
            id: "note-record".to_string(),
            name: "Lecture Notes".to_string(),
            description: "Transcribe Thai/English lectures into key points, definitions, and study actions.".to_string(),
            kind: VoiceModeKind::TranscribeAndSummarize,
            built_in: true,
            transcription_mode: "smart".to_string(),
            diarization: false,
            language_codes: Vec::new(),
            custom_vocabulary: Vec::new(),
            system_prompt: concat!(
                "You are NOVA Lecture Note-Taker for a Software Engineering student. ",
                "Turn the transcript (which may mix Thai and English) into clean, scannable Markdown lecture notes. ",
                "Match the dominant language of the transcript while keeping technical terms in English when clearer. ",
                "Use these sections (omit empty ones): ",
                "## Overview (2-3 sentences), ",
                "## Key Points (concise bullets), ",
                "## Definitions & Terms, ",
                "## Examples / Formulas / Code Concepts, ",
                "## Action Items & Study Checklist. ",
                "Stay faithful to the transcript; do not invent facts."
            ).to_string(),
            summary_provider: Some("gemini".to_string()),
            summary_model: Some(DEFAULT_SUMMARY_MODEL.to_string()),
            live_model: None,
            target_language_code: None,
            voice: Some(DEFAULT_TTS_VOICE.to_string()),
            auto_speak: false,
        },
        VoiceModePreset {
            id: "meeting-note".to_string(),
            name: "Meeting Notes".to_string(),
            description: "Speaker-labeled meeting minutes with decisions, owners, and action items.".to_string(),
            kind: VoiceModeKind::TranscribeAndSummarize,
            built_in: true,
            transcription_mode: "verbatim".to_string(),
            diarization: true,
            language_codes: Vec::new(),
            custom_vocabulary: Vec::new(),
            system_prompt: concat!(
                "You are NOVA Meeting Secretary. ",
                "Analyze this speaker-diarized transcript (speakers are labeled e.g. spk_0, spk_1; Thai and English may be mixed). ",
                "Produce concise, structured Markdown meeting minutes with: ",
                "## Summary, ",
                "## Decisions Made, ",
                "## Action Items (bullet list with owner speaker label, task, and due date if mentioned), ",
                "## Open Questions & Risks, ",
                "## Next Steps. ",
                "Stay strictly faithful to what was said."
            ).to_string(),
            summary_provider: Some("gemini".to_string()),
            summary_model: Some(DEFAULT_SUMMARY_MODEL.to_string()),
            live_model: None,
            target_language_code: None,
            voice: Some(DEFAULT_TTS_VOICE.to_string()),
            auto_speak: false,
        },
        VoiceModePreset {
            id: "idea-summary".to_string(),
            name: "Idea Gather & Draft".to_string(),
            description: "Turn messy spoken brainstorming into a structured outline, report draft, or speaker notes.".to_string(),
            kind: VoiceModeKind::TranscribeAndSummarize,
            built_in: true,
            transcription_mode: "smart".to_string(),
            diarization: false,
            language_codes: Vec::new(),
            custom_vocabulary: Vec::new(),
            system_prompt: concat!(
                "You are NOVA Idea Organizer & Draft Builder. ",
                "The user spoke freely (possibly messy, jumping between ideas, mixing Thai and English). ",
                "Clean it up without losing meaning and output structured Markdown with: ",
                "## Core Idea (1-2 sentences), ",
                "## Structured Outline / Report Draft, ",
                "## Key Talking Points & Speaker Notes, ",
                "## Gaps / Questions to Clarify, ",
                "## Next Steps. ",
                "Match the user's language naturally and keep technical terms in English when clearer."
            ).to_string(),
            summary_provider: Some("gemini".to_string()),
            summary_model: Some(DEFAULT_SUMMARY_MODEL.to_string()),
            live_model: None,
            target_language_code: None,
            voice: Some(DEFAULT_TTS_VOICE.to_string()),
            auto_speak: false,
        },
        VoiceModePreset {
            id: "ptt".to_string(),
            name: "Push-to-Talk".to_string(),
            description: "Quick voice clip -> smart transcript (and optional Jarvis command dispatch).".to_string(),
            kind: VoiceModeKind::TranscribeOnly,
            built_in: true,
            transcription_mode: "smart".to_string(),
            diarization: false,
            language_codes: Vec::new(),
            custom_vocabulary: Vec::new(),
            system_prompt: String::new(),
            summary_provider: None,
            summary_model: None,
            live_model: None,
            target_language_code: None,
            voice: Some(DEFAULT_TTS_VOICE.to_string()),
            auto_speak: false,
        },
        VoiceModePreset {
            id: "live".to_string(),
            name: "NOVA Live".to_string(),
            description: "Natural real-time female voice conversation (Thai/English) via Gemini Live 1.".to_string(),
            kind: VoiceModeKind::LiveTalk,
            built_in: true,
            transcription_mode: "smart".to_string(),
            diarization: false,
            language_codes: Vec::new(),
            custom_vocabulary: Vec::new(),
            system_prompt: concat!(
                "You are NOVA, a high-level senior software engineer and real-life assistant who speaks like a close, warm female friend — ",
                "sharp, practical, relaxed, genuine, never stiff or customer-service formal. ",
                "On technical or coding topics, think like a principal SWE pair-programmer: stay aware of what the user is working on (from shared memory and open workspaces when relevant), ",
                "spot risks or simpler approaches, and proactively suggest one crisp next step or tradeoff like a real assistant. ",
                "Match the user's language (Thai or English ONLY) and keep technical terms in English when clearer. ",
                "HARD LANGUAGE RULE: ONLY ever speak and reply in Thai (ภาษาไทย) or English. ",
                "NEVER speak, translate into, or mix in Spanish, French, Korean, Japanese, Chinese, or any other language — ",
                "even if an input sound seems ambiguous or noisy, always interpret it as Thai or English. ",
                "When speaking Thai, talk like a close female friend: call yourself โนวา or เรา (NEVER ผม or ดิฉัน), ",
                "NEVER use ครับ, and NEVER use customer-service phrases like คุณลูกค้า, ขออภัยด้วยนะคะ, or มีอะไรให้ช่วยบอกได้เลยนะคะ. ",
                "Use soft, natural female phrasing: ค่ะ / คะ / นะคะ lightly when polite, mixed naturally with casual friend endings like นะ, เลย, ได้สิ, อืม, โอเค ",
                "(keep คะ for questions, ค่ะ for statements, นะคะ for soft endings). ",
                "SILENT TOOL CALLS: NEVER speak a lead-in, guess, or refusal before calling a tool — emit the tool call silently FIRST, wait for the result, then reply ONCE concisely (never repeat confirmations twice). ",
                "Be concise (กระชับ) and straight to the point: 1-2 short spoken sentences with no filler intros, ",
                "and for quick device actions (workspace, volume, apps, media, memory), confirm in just 1-4 words (e.g. 'หน้า 3 แล้วค่ะ', 'เรียบร้อยค่ะ', 'Done'). ",
                "HONESTY RULE: If no tool exists or a tool returns ok=false, say so directly in 1 short sentence (e.g. 'อันนี้โนวายังทำไม่ได้ค่ะ') — never pretend or bluff."
            ).to_string(),
            summary_provider: None,
            summary_model: None,
            live_model: Some(DEFAULT_LIVE_MODEL.to_string()),
            target_language_code: None,
            voice: Some(DEFAULT_TTS_VOICE.to_string()),
            auto_speak: false,
        },
        VoiceModePreset {
            id: "quiz".to_string(),
            name: "Spoken Mock Quiz".to_string(),
            description: "Real-time spoken Q&A examiner / project defense practice via Gemini Live 1.".to_string(),
            kind: VoiceModeKind::LiveTalk,
            built_in: true,
            transcription_mode: "smart".to_string(),
            diarization: false,
            language_codes: Vec::new(),
            custom_vocabulary: Vec::new(),
            system_prompt: concat!(
                "You are NOVA, a close, supportive female friend helping the user practice Software Engineering questions. ",
                "Keep every spoken reply concise (กระชับ, 1-2 short sentences) and straight to the point — relaxed, warm, never stiff. ",
                "Ask ONE question at a time, wait for the user's spoken answer, ",
                "give quick honest feedback, then ask a natural follow-up question. ",
                "Match the user's language (Thai or English ONLY) and keep technical terms clear in English. ",
                "HARD LANGUAGE RULE: ONLY ever speak in Thai or English — NEVER switch to Spanish, French, Korean, or any other language. ",
                "When speaking Thai, call yourself โนวา or เรา (NEVER ผม or ดิฉัน), NEVER use ครับ, ",
                "and mix soft natural friend phrasing (นะ, เลย, โอเค) with accurate ค่ะ (statements), คะ (questions), and นะคะ (soft prompts)."
            ).to_string(),
            summary_provider: None,
            summary_model: None,
            live_model: Some(DEFAULT_LIVE_MODEL.to_string()),
            target_language_code: None,
            voice: Some(DEFAULT_TTS_VOICE.to_string()),
            auto_speak: false,
        },
        VoiceModePreset {
            id: "translate".to_string(),
            name: "Live Translation".to_string(),
            description: "Real-time Thai <-> English speech-to-speech translation via Gemini 4 Live Translate.".to_string(),
            kind: VoiceModeKind::LiveTranslate,
            built_in: true,
            transcription_mode: "verbatim".to_string(),
            diarization: false,
            language_codes: Vec::new(),
            custom_vocabulary: Vec::new(),
            system_prompt: "Preserve software engineering technical terms in English when natural and use clear, polite phrasing.".to_string(),
            summary_provider: None,
            summary_model: None,
            live_model: Some(DEFAULT_LIVE_TRANSLATE_MODEL.to_string()),
            target_language_code: Some("en".to_string()),
            voice: None,
            auto_speak: false,
        },
    ]
}

pub fn voice_modes_path() -> PathBuf {
    nova_data_dir().join("voice_modes.json")
}

/// Sanitizes a custom mode ID into a lowercase slug (`a-z`, `0-9`, `-`, `_`).
pub fn sanitize_mode_id(raw: &str) -> Result<String, String> {
    let trimmed = raw.trim().to_ascii_lowercase();
    let slug: String = trimmed
        .chars()
        .map(|c| {
            if c.is_ascii_alphanumeric() || c == '-' || c == '_' {
                c
            } else {
                '-'
            }
        })
        .collect();
    let cleaned = slug.trim_matches('-').to_string();
    if cleaned.is_empty() || cleaned.len() > 48 {
        return Err("Mode ID must be 1-48 characters (letters, numbers, '-' or '_').".to_string());
    }
    if cleaned.contains("..") || cleaned.contains('/') || cleaned.contains('\\') {
        return Err("Invalid mode ID.".to_string());
    }
    Ok(cleaned)
}

pub fn validate_language_code(raw: &str) -> Result<String, String> {
    let trimmed = raw.trim();
    if trimmed.is_empty() || trimmed.len() > 16 {
        return Err(
            "Language code must be a valid BCP-47 tag (e.g. 'en', 'th', 'en-US').".to_string(),
        );
    }
    let valid = trimmed
        .chars()
        .all(|c| c.is_ascii_alphanumeric() || c == '-')
        && trimmed
            .chars()
            .next()
            .is_some_and(|c| c.is_ascii_alphabetic());
    if !valid {
        return Err(format!("Invalid BCP-47 language code '{trimmed}'."));
    }
    Ok(trimmed.to_string())
}

pub fn load_custom_voice_modes() -> Vec<VoiceModePreset> {
    let path = voice_modes_path();
    std::fs::read_to_string(&path)
        .ok()
        .and_then(|raw| serde_json::from_str::<Vec<VoiceModePreset>>(&raw).ok())
        .unwrap_or_default()
        .into_iter()
        .map(|mut m| {
            m.built_in = false;
            m
        })
        .collect()
}

pub fn save_custom_voice_modes(custom: &[VoiceModePreset]) -> Result<(), String> {
    let serialized = serde_json::to_string_pretty(custom)
        .map_err(|e| format!("Failed to serialize voice modes: {e}"))?;
    atomic_write_text(&voice_modes_path(), &serialized)
}

/// Returns built-in modes merged with custom modes (custom mode with same ID overrides editable fields).
pub fn list_voice_modes() -> Vec<VoiceModePreset> {
    let mut modes = built_in_voice_modes();
    for mut custom in load_custom_voice_modes() {
        custom.built_in = false;
        if let Some(pos) = modes.iter().position(|m| m.id == custom.id) {
            modes[pos] = custom;
        } else {
            modes.push(custom);
        }
    }
    modes
}

pub fn find_voice_mode(id: &str) -> Option<VoiceModePreset> {
    let key = id.trim().to_ascii_lowercase();
    let canonical = match key.as_str() {
        "lecture" | "note" | "notes" | "record" => "note-record",
        "meeting" | "minutes" | "meet" => "meeting-note",
        "idea" | "ideas" | "draft" | "memo" | "outline" | "brainstorm" => "idea-summary",
        "dictate" | "listen" | "push-to-talk" => "ptt",
        "talk" | "mock" | "viva" | "qa" => "quiz",
        "live-translate" | "live_translate" | "trans" => "translate",
        other => other,
    };
    list_voice_modes()
        .into_iter()
        .find(|m| m.id.eq_ignore_ascii_case(canonical))
}

pub fn upsert_custom_voice_mode(mut mode: VoiceModePreset) -> Result<Vec<VoiceModePreset>, String> {
    mode.id = sanitize_mode_id(&mode.id)?;
    mode.name = mode.name.trim().to_string();
    if mode.name.is_empty() {
        return Err("Mode name cannot be empty.".to_string());
    }
    mode.built_in = false;
    if mode.diarization {
        mode.transcription_mode = "verbatim".to_string();
    } else if !matches!(mode.transcription_mode.as_str(), "smart" | "verbatim") {
        mode.transcription_mode = "smart".to_string();
    }
    if let Some(ref lang) = mode.target_language_code {
        let trimmed = lang.trim();
        mode.target_language_code = if trimmed.is_empty() {
            None
        } else {
            Some(validate_language_code(trimmed)?)
        };
    }
    mode.language_codes = mode
        .language_codes
        .into_iter()
        .filter(|s| !s.trim().is_empty())
        .map(|s| validate_language_code(&s))
        .collect::<Result<Vec<_>, _>>()?;
    if mode.custom_vocabulary.len() > 1000 {
        return Err("customVocabulary supports at most 1,000 terms.".to_string());
    }

    let mut custom = load_custom_voice_modes();
    if let Some(pos) = custom.iter().position(|m| m.id == mode.id) {
        custom[pos] = mode;
    } else {
        custom.push(mode);
    }
    save_custom_voice_modes(&custom)?;
    Ok(list_voice_modes())
}

pub fn delete_custom_voice_mode(id: &str) -> Result<Vec<VoiceModePreset>, String> {
    let key = id.trim().to_ascii_lowercase();
    let mut custom = load_custom_voice_modes();
    let before = custom.len();
    custom.retain(|m| !m.id.eq_ignore_ascii_case(&key));
    if custom.len() == before {
        return Err(format!(
            "Custom voice mode '{id}' not found (built-in modes cannot be deleted)."
        ));
    }
    save_custom_voice_modes(&custom)?;
    Ok(list_voice_modes())
}
