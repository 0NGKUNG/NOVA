use serde::{Deserialize, Serialize};
use serde_json::Value;

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ProcessAncestor {
    pub pid: u32,
    pub name: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct NormalizedHookEnvelope {
    pub agent: String,
    pub event: String,
    pub conversation_id: String,
    pub workspace_path: String,
    #[serde(default)]
    pub transcript_path: Option<String>,
    pub git_branch: Option<String>,
    pub model_name: Option<String>,
    pub last_user_input: Option<String>,
    pub tool_call_id: Option<String>,
    pub tool_name: Option<String>,
    pub tool_args: Value,
    pub command_line: Option<String>,
    pub target_file: Option<String>,
    pub step_idx: Option<u64>,
    pub error: Option<String>,
    pub termination_reason: Option<String>,
    pub subagent_role: Option<String>,
    pub process_chain: Vec<ProcessAncestor>,
    #[serde(default)]
    pub raw_payload: Value,
}

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
#[serde(rename_all = "camelCase")]
pub struct HookRelayResponse {
    pub decision: Option<String>,
    pub reason: Option<String>,
    pub permission_overrides: Option<Vec<String>>,
    #[serde(default)]
    pub overwrite: Option<Value>,
    pub inject_system_message: Option<String>,
    #[serde(default)]
    pub inject_user_message: Option<String>,
    #[serde(default)]
    pub inject_error_message: Option<String>,
    #[serde(default)]
    pub termination_behavior: Option<String>,
}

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

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ChatPersonaPreset {
    pub id: String,
    pub name: String,
    #[serde(default)]
    pub description: String,
    #[serde(default)]
    pub system_prompt: String,
    #[serde(default)]
    pub built_in: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
#[serde(rename_all = "camelCase")]
pub struct ChatProviderConfig {
    #[serde(default)]
    pub model: Option<String>,
    #[serde(default)]
    pub base_url: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ChatSettings {
    #[serde(default = "default_chat_provider")]
    pub default_provider: String,
    #[serde(default)]
    pub default_model: Option<String>,
    #[serde(default = "default_chat_persona_id")]
    pub active_persona_id: String,
    #[serde(default)]
    pub system_prompt: String,
    #[serde(default = "default_chat_personas")]
    pub personas: Vec<ChatPersonaPreset>,
    #[serde(default = "default_chat_temperature")]
    pub temperature: f32,
    #[serde(default)]
    pub default_temporary_mode: bool,
    #[serde(default = "default_true")]
    pub enter_to_send: bool,
    #[serde(default = "default_chat_providers")]
    pub providers: std::collections::BTreeMap<String, ChatProviderConfig>,
}

impl Default for ChatSettings {
    fn default() -> Self {
        Self {
            default_provider: default_chat_provider(),
            default_model: None,
            active_persona_id: default_chat_persona_id(),
            system_prompt: String::new(),
            personas: default_chat_personas(),
            temperature: default_chat_temperature(),
            default_temporary_mode: false,
            enter_to_send: true,
            providers: default_chat_providers(),
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ChatAttachment {
    pub id: String,
    pub name: String,
    #[serde(default)]
    pub data_url: String,
    #[serde(default)]
    pub kind: Option<String>,
    #[serde(default)]
    pub mime_type: Option<String>,
    #[serde(default)]
    pub size: Option<u64>,
    #[serde(default)]
    pub text_content: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct FileAttachmentInput {
    pub name: String,
    #[serde(default)]
    pub kind: String,
    #[serde(default)]
    pub mime_type: Option<String>,
    #[serde(default)]
    pub size: Option<u64>,
    #[serde(default)]
    pub data_url: Option<String>,
    #[serde(default)]
    pub text_content: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ChatMessage {
    pub id: String,
    pub role: String,
    #[serde(default)]
    pub content: String,
    #[serde(default)]
    pub reasoning: Option<String>,
    #[serde(default)]
    pub attachments: Vec<ChatAttachment>,
    #[serde(default)]
    pub provider: Option<String>,
    #[serde(default)]
    pub model: Option<String>,
    #[serde(default)]
    pub created_at: String,
    #[serde(default)]
    pub error: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ChatThread {
    pub id: String,
    pub title: String,
    #[serde(default)]
    pub created_at: String,
    #[serde(default)]
    pub updated_at: String,
    #[serde(default)]
    pub pinned: bool,
    #[serde(default)]
    pub ephemeral: bool,
    #[serde(default = "default_chat_provider")]
    pub provider: String,
    #[serde(default)]
    pub model: Option<String>,
    #[serde(default)]
    pub effort: Option<String>,
    #[serde(default = "default_chat_persona_id")]
    pub persona_id: String,
    #[serde(default)]
    pub cli_conversation_id: Option<String>,
    #[serde(default)]
    pub cli_provider: Option<String>,
    #[serde(default)]
    pub messages: Vec<ChatMessage>,
}

fn default_calendar_tags() -> Vec<String> {
    vec![
        "Class".to_string(),
        "Work".to_string(),
        "Personal".to_string(),
    ]
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct CalendarRepeatSlot {
    #[serde(default)]
    pub days: Vec<u8>,
    #[serde(default)]
    pub start: String,
    #[serde(default)]
    pub end: String,
    #[serde(default)]
    pub note: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct CalendarItem {
    pub id: String,
    pub title: String,
    #[serde(default)]
    pub color: String,
    #[serde(default)]
    pub gcal: bool,
    #[serde(default)]
    pub date: Option<String>,
    #[serde(default)]
    pub start: String,
    #[serde(default)]
    pub end: String,
    #[serde(default)]
    pub note: String,
    #[serde(default)]
    pub tag: Option<String>,
    #[serde(default)]
    pub slots: Vec<CalendarRepeatSlot>,
    #[serde(default)]
    pub done_dates: std::collections::BTreeMap<String, bool>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AgentAccountProfile {
    pub id: String,
    pub label: String,
    #[serde(default)]
    pub codex_home: Option<String>,
    #[serde(default)]
    pub claude_config_dir: Option<String>,
    #[serde(default)]
    pub email: Option<String>,
    #[serde(default)]
    pub plan_type: Option<String>,
    #[serde(default)]
    pub workspace_name: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AgentDefaultConfig {
    #[serde(default = "default_true")]
    pub enabled: bool,
    /// "cli_default" | "last_used" | "pinned"
    #[serde(default = "default_model_mode")]
    pub default_model_mode: String,
    #[serde(default)]
    pub default_model: Option<String>,
    #[serde(default)]
    pub default_effort: Option<String>,
    #[serde(default)]
    pub default_permission: Option<String>,
    #[serde(default)]
    pub default_service_tier: Option<String>,
    #[serde(default)]
    pub orchestrator_planner: Option<String>,
    #[serde(default)]
    pub orchestrator_executor: Option<String>,
    #[serde(default)]
    pub last_used_model: Option<String>,
    #[serde(default)]
    pub last_used_effort: Option<String>,
    #[serde(default)]
    pub last_used_permission: Option<String>,
    #[serde(default)]
    pub last_used_service_tier: Option<String>,
    #[serde(default)]
    pub last_used_orchestrator_planner: Option<String>,
    #[serde(default)]
    pub last_used_orchestrator_executor: Option<String>,
    #[serde(default)]
    pub sandbox_enabled: bool,
    #[serde(default)]
    pub custom_agent: Option<String>,
    #[serde(default)]
    pub active_account_id: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub default_account_label: Option<String>,
    #[serde(default)]
    pub accounts: Vec<AgentAccountProfile>,
}

impl Default for AgentDefaultConfig {
    fn default() -> Self {
        Self {
            enabled: true,
            default_model_mode: default_model_mode(),
            default_model: None,
            default_effort: None,
            default_permission: None,
            default_service_tier: None,
            orchestrator_planner: None,
            orchestrator_executor: None,
            last_used_model: None,
            last_used_effort: None,
            last_used_permission: None,
            last_used_service_tier: None,
            last_used_orchestrator_planner: None,
            last_used_orchestrator_executor: None,
            sandbox_enabled: false,
            custom_agent: None,
            active_account_id: None,
            default_account_label: None,
            accounts: Vec::new(),
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct NovaSettings {
    #[serde(default)]
    pub island_collapse_delay_ms: u64,
    #[serde(default = "default_true")]
    pub suppress_fullscreen: bool,
    #[serde(default = "default_true")]
    pub sound_enabled: bool,
    /// Optional opt-in chime when Antigravity Desktop App finishes a turn (off by default).
    #[serde(default)]
    pub app_completion_sound_enabled: bool,
    /// Optional read-only Antigravity Desktop App activity indicator in the folded Island pill (off by default).
    #[serde(default)]
    pub show_app_activity_in_pill: bool,
    #[serde(default = "default_true")]
    pub auto_approve_safe_reads: bool,
    /// Controls whether Antigravity Desktop App tool approvals are intercepted in NOVA Alert UI
    /// (independent of NOVA CLI sessions, which use their own per-agent / per-session presets).
    #[serde(default = "default_true")]
    pub agy_approve_in_island: bool,
    /// Default CLI coding agent for new Workspace chats: "last_used" | "agy" | "codex_cli" | ...
    #[serde(default = "default_agent_provider_setting")]
    pub default_agent_provider: String,
    #[serde(default)]
    pub last_used_agent_provider: Option<String>,
    #[serde(default)]
    pub agent_configs: std::collections::BTreeMap<String, AgentDefaultConfig>,
    /// Calendar week start day: "monday" (default) | "sunday"
    #[serde(default = "default_calendar_week_start")]
    pub calendar_week_start: String,
    /// Custom Calendar repeat tags (editable in Settings)
    #[serde(default = "default_calendar_tags")]
    pub calendar_tags: Vec<String>,
    /// Repeat tags whose occurrences count as dots on the Calendar month grid
    #[serde(default)]
    pub calendar_dot_tags: Vec<String>,
    /// Minutes before a scheduled Calendar event to show a reminder (0 = off)
    #[serde(default = "default_calendar_reminder_minutes")]
    pub calendar_reminder_minutes: u32,
    /// Novadoro focus block duration in minutes
    #[serde(default = "default_focus_minutes")]
    pub focus_minutes: u32,
    /// Novadoro short break duration in minutes
    #[serde(default = "default_focus_short_break_minutes")]
    pub focus_short_break_minutes: u32,
    /// Novadoro long break duration in minutes
    #[serde(default = "default_focus_long_break_minutes")]
    pub focus_long_break_minutes: u32,
    /// Clock & Calendar time display format: "24h" (default) | "12h"
    #[serde(default = "default_time_format")]
    pub time_format: String,
    /// Exclude NOVA Island from screen sharing and desktop captures (WDA_EXCLUDEFROMCAPTURE).
    #[serde(default)]
    pub hide_in_screen_shares: bool,
    /// Prevent Windows sleep while an Agent or Dev script is running.
    #[serde(default)]
    pub auto_keep_awake: bool,
    /// Automatically capture copied text and images into the Shelf tab.
    #[serde(default = "default_true")]
    pub shelf_clipboard_monitor: bool,
    /// Everyday Chat tab configuration (never stores API keys)
    #[serde(default)]
    pub chat: ChatSettings,
}

impl Default for NovaSettings {
    fn default() -> Self {
        Self {
            island_collapse_delay_ms: 0,
            suppress_fullscreen: true,
            sound_enabled: true,
            app_completion_sound_enabled: false,
            show_app_activity_in_pill: false,
            auto_approve_safe_reads: true,
            agy_approve_in_island: true,
            default_agent_provider: default_agent_provider_setting(),
            last_used_agent_provider: None,
            agent_configs: std::collections::BTreeMap::new(),
            calendar_week_start: default_calendar_week_start(),
            calendar_tags: default_calendar_tags(),
            calendar_dot_tags: Vec::new(),
            calendar_reminder_minutes: default_calendar_reminder_minutes(),
            focus_minutes: default_focus_minutes(),
            focus_short_break_minutes: default_focus_short_break_minutes(),
            focus_long_break_minutes: default_focus_long_break_minutes(),
            time_format: default_time_format(),
            hide_in_screen_shares: false,
            auto_keep_awake: false,
            shelf_clipboard_monitor: true,
            chat: ChatSettings::default(),
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct RiskAssessment {
    pub level: String, // "safe" | "low" | "medium" | "high" | "critical"
    pub score: u8,
    pub reasons: Vec<String>,
    pub tags: Vec<String>,
    pub suggested_rule_pattern: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct FileDiffPreview {
    pub file_path: String,
    pub added_lines: usize,
    pub removed_lines: usize,
    pub unified_diff: String,
    pub timestamp: String,
    #[serde(default)]
    pub start_line: Option<u32>,
    #[serde(default)]
    pub undo_target: Option<String>,
    #[serde(default)]
    pub undo_replacement: Option<String>,
    #[serde(default)]
    pub reverted: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct SessionStep {
    pub id: String,
    #[serde(default)]
    pub call_id: Option<String>,
    pub step_idx: Option<u64>,
    pub event: String,
    pub tool_name: Option<String>,
    pub summary: String,
    #[serde(default)]
    pub detail: Option<String>,
    #[serde(default)]
    pub verb: String,
    #[serde(default)]
    pub file_path: Option<String>,
    #[serde(default)]
    pub line_range: Option<String>,
    #[serde(default)]
    pub start_line: Option<u32>,
    #[serde(default)]
    pub added_lines: Option<usize>,
    #[serde(default)]
    pub removed_lines: Option<usize>,
    #[serde(default)]
    pub unified_diff: Option<String>,
    pub status: String, // "running" | "done" | "error" | "waiting"
    pub timestamp: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PlanStepItem {
    pub title: String,
    pub status: String, // "pending" | "in_progress" | "done" | "skipped" | "failed"
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct FocusGroup {
    pub id: String,
    pub title: String,
    #[serde(default)]
    pub explicit_focus: bool,
    #[serde(default)]
    pub pre_text: Option<String>,
    pub started_at: String,
    #[serde(default)]
    pub ended_at: Option<String>,
    #[serde(default)]
    pub steps: Vec<SessionStep>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct SubagentNode {
    pub id: String,
    pub role: String,
    pub status: String,
    pub started_at: String,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct QuestionItem {
    pub question: String,
    #[serde(default)]
    pub options: Vec<String>,
    #[serde(default)]
    pub is_multi_select: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct QuestionExchange {
    pub id: String,
    pub questions: Vec<QuestionItem>,
    #[serde(default)]
    pub answers: Vec<String>,
    #[serde(default)]
    pub skipped: bool,
    pub timestamp: String,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct SessionArtifact {
    pub path: String,
    pub file_name: String,
    pub summary: String,
    #[serde(default)]
    pub user_facing: bool,
    #[serde(default)]
    pub request_feedback: bool,
    pub updated_at: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PendingQuestion {
    pub id: String,
    pub conversation_id: String,
    pub agent: String,
    pub workspace_path: String,
    pub workspace_name: String,
    pub git_branch: Option<String>,
    pub questions: Vec<QuestionItem>,
    pub created_at: String,
    pub expires_in_sec: u64,
    #[serde(default)]
    pub is_headless_cli: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
#[serde(rename_all = "camelCase")]
pub struct TurnCheckpoint {
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub git_tree: Option<String>,
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub pre_dirty_paths: Vec<String>,
    pub captured_at: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct SessionRewindPreview {
    pub turn_index: usize,
    pub turn_id: String,
    pub user_prompt: String,
    pub dropped_turns_count: usize,
    pub can_revert_code: bool,
    pub code_revert_method: String,
    #[serde(default)]
    pub files_to_revert: Vec<String>,
    #[serde(default)]
    pub files_to_delete: Vec<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub warning: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct SessionRewindResult {
    pub conversation_id: String,
    pub restored_prompt: String,
    pub remaining_turns: usize,
    #[serde(default)]
    pub reverted_files: Vec<String>,
    #[serde(default)]
    pub deleted_files: Vec<String>,
    #[serde(default)]
    pub skipped_files: Vec<String>,
    pub message: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct SessionTurn {
    pub id: String,
    pub user_prompt: String,
    #[serde(default)]
    pub assistant_output: Option<String>,
    #[serde(default)]
    pub thinking: Option<String>,
    #[serde(default)]
    pub model_name: Option<String>,
    #[serde(default)]
    pub tool_calls_count: usize,
    #[serde(default)]
    pub files_touched_count: usize,
    #[serde(default)]
    pub focus_groups: Vec<FocusGroup>,
    #[serde(default)]
    pub diffs: Vec<FileDiffPreview>,
    #[serde(default)]
    pub question_exchanges: Vec<QuestionExchange>,
    #[serde(default)]
    pub artifacts: Vec<SessionArtifact>,
    #[serde(default)]
    pub started_at: Option<String>,
    #[serde(default)]
    pub completed_at: Option<String>,
    #[serde(default)]
    pub is_active: bool,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub checkpoint: Option<TurnCheckpoint>,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct SlashCommandItem {
    pub name: String,
    #[serde(default)]
    pub description: String,
}

#[derive(Debug, Clone, Serialize, Deserialize, Default, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct ChatHistoryMeta {
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub custom_title: Option<String>,
    #[serde(default)]
    pub pinned: bool,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub pinned_at: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PastCliSession {
    pub session_id: String,
    pub cwd: String,
    #[serde(default)]
    pub workspace_name: String,
    pub title: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub original_title: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub custom_title: Option<String>,
    pub updated_at: String,
    #[serde(default)]
    pub already_open: bool,
    #[serde(default)]
    pub pinned: bool,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub pinned_at: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AgentSession {
    pub conversation_id: String,
    pub agent: String,
    /// CLI runtime used to create/control this session. `None` means this is
    /// observed app activity rather than a NOVA-managed CLI session.
    #[serde(default)]
    pub runtime_provider: Option<crate::agents::AgentProvider>,
    /// Codex's sandbox mode, persisted when its CLI thread is created.
    #[serde(default)]
    pub runtime_sandbox: Option<String>,
    /// Codex's approval policy, persisted alongside its sandbox for this chat.
    #[serde(default)]
    pub runtime_approval: Option<String>,
    /// Last model override for this session; `None` uses the CLI's default.
    #[serde(default)]
    pub runtime_model: Option<String>,
    /// Last reasoning effort override for this session.
    #[serde(default)]
    pub runtime_effort: Option<String>,
    /// Provider-specific permission preset (e.g. AGY "smart"|"accept_edits"|"review"|"full_access",
    /// Codex "ask"|"smart"|"review"|"full_access").
    #[serde(default)]
    pub runtime_permission_preset: Option<String>,
    pub workspace_path: String,
    pub workspace_name: String,
    pub git_branch: Option<String>,
    pub model_name: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub custom_title: Option<String>,
    pub last_user_input: Option<String>,
    pub status: String, // "active" | "waiting_approval" | "idle" | "completed" | "error"
    #[serde(default)]
    pub phase: String, // "thinking" | "working" | "waiting_approval" | "done" | "error" | "idle"
    #[serde(default)]
    pub current_focus: Option<String>,
    #[serde(default)]
    pub mid_process_note: Option<String>,
    #[serde(default)]
    pub latest_thinking: Option<String>,
    #[serde(default)]
    pub latest_output: Option<String>,
    #[serde(default)]
    pub plan_steps: Vec<PlanStepItem>,
    #[serde(default)]
    pub focus_groups: Vec<FocusGroup>,
    #[serde(default)]
    pub question_exchanges: Vec<QuestionExchange>,
    #[serde(default)]
    pub artifacts: Vec<SessionArtifact>,
    #[serde(default)]
    pub turns: Vec<SessionTurn>,
    #[serde(default)]
    pub transcript_path: Option<String>,
    #[serde(default)]
    pub queued_messages: Vec<String>,
    #[serde(default)]
    pub stop_requested: bool,
    #[serde(default)]
    pub bg_running: bool,
    #[serde(default)]
    pub cli_conversation_id: Option<String>,
    #[serde(default)]
    pub last_error: Option<String>,
    pub active_tool: Option<String>,
    pub steps: Vec<SessionStep>,
    pub diffs: Vec<FileDiffPreview>,
    pub subagents: Vec<SubagentNode>,
    pub process_chain: Vec<ProcessAncestor>,
    pub started_at: String,
    pub updated_at: String,
    pub commands_count: usize,
    pub files_touched_count: usize,
    #[serde(default)]
    pub context_used_tokens: Option<u64>,
    #[serde(default)]
    pub context_window_tokens: Option<u64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub session_cost_usd: Option<f64>,
    #[serde(default)]
    pub available_commands: Vec<SlashCommandItem>,
    #[serde(default)]
    pub runtime_sandbox_enabled: bool,
    #[serde(default)]
    pub runtime_extra_dirs: Vec<String>,
    #[serde(default)]
    pub runtime_custom_agent: Option<String>,
    #[serde(default)]
    pub runtime_service_tier: Option<String>,
    #[serde(default)]
    pub runtime_orchestrator_planner: Option<String>,
    #[serde(default)]
    pub runtime_orchestrator_executor: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub rewind_context_prompt: Option<String>,
    #[serde(default)]
    pub fork_on_next_turn: bool,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub worktree: Option<SessionWorktreeInfo>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct SessionWorktreeInfo {
    pub source_workspace_path: String,
    pub repo_root: String,
    pub worktree_path: String,
    pub branch: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub base_branch: Option<String>,
    pub base_commit: String,
    pub status: String,
    pub created_at: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct WorktreeChangedFile {
    pub path: String,
    pub status: String,
    pub added_lines: usize,
    pub removed_lines: usize,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct WorktreeDiffSummary {
    pub conversation_id: String,
    pub branch: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub base_branch: Option<String>,
    pub source_workspace_path: String,
    pub worktree_path: String,
    pub status: String,
    pub commits_ahead: usize,
    pub dirty_files: usize,
    pub files: Vec<WorktreeChangedFile>,
    pub unified_diff: String,
    pub truncated: bool,
    pub main_workspace_dirty: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PendingApproval {
    pub id: String,
    pub conversation_id: String,
    pub agent: String,
    pub workspace_path: String,
    pub workspace_name: String,
    pub git_branch: Option<String>,
    pub tool_name: String,
    pub command_line: Option<String>,
    pub target_file: Option<String>,
    pub tool_args: Value,
    pub risk: RiskAssessment,
    pub diff_preview: Option<FileDiffPreview>,
    pub created_at: String,
    pub expires_in_sec: u64,
    #[serde(default)]
    pub is_headless_cli: bool,
    #[serde(default = "default_true")]
    pub supports_command_edit: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ApprovalRule {
    pub id: String,
    pub action: String, // "allow" | "deny"
    pub scope: String,  // "session" | "workspace" | "global"
    pub scope_target: Option<String>,
    pub tool_matcher: String, // "run_command" | "edit_file" | "*"
    pub pattern: String,      // prefix or substring match
    pub label: String,
    pub created_at: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AgyHookStatus {
    pub hooks_json_path: String,
    pub hook_binary_path: String,
    pub hook_binary_exists: bool,
    pub nova_installed: bool,
    pub nova_enabled: bool,
    #[serde(default)]
    pub detected_app_preset: String,
    pub diff_preview: String,
    pub proposed_json: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct WorkspaceEntry {
    pub name: String,
    pub path: String,
}

#[derive(Debug, Clone, Copy, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AgentCapabilities {
    pub persistent_stream: bool,
    pub resume: bool,
    pub model_selection: bool,
    pub effort_selection: bool,
    pub ide_hook_observation: bool,
    pub image_attachments: bool,
    pub usage_tracking: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AgentServiceTierOption {
    pub id: String,
    pub name: String,
    #[serde(default)]
    pub description: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AgentOrchestratorRoleOption {
    pub id: String,
    pub name: String,
    #[serde(default)]
    pub supported_efforts: Vec<String>,
    #[serde(default)]
    pub default_effort: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
#[serde(rename_all = "camelCase")]
pub struct AgentOrchestratorConfig {
    #[serde(default)]
    pub planners: Vec<AgentOrchestratorRoleOption>,
    #[serde(default)]
    pub executors: Vec<AgentOrchestratorRoleOption>,
    #[serde(default)]
    pub default_planner: Option<String>,
    #[serde(default)]
    pub default_executor: Option<String>,
    #[serde(default)]
    pub cli_planner: Option<String>,
    #[serde(default)]
    pub cli_executor: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AgentModelOption {
    pub id: String,
    pub name: String,
    #[serde(default)]
    pub hint: Option<String>,
    #[serde(default)]
    pub supported_efforts: Vec<String>,
    #[serde(default)]
    pub default_effort: Option<String>,
    /// When true, the CLI model slug encodes effort as `<id>-<effort>` (e.g. AGY).
    /// When false, effort is passed via a separate effort flag/config (e.g. Codex).
    #[serde(default)]
    pub effort_in_slug: bool,
    #[serde(default)]
    pub service_tiers: Vec<AgentServiceTierOption>,
    #[serde(default)]
    pub default_service_tier: Option<String>,
    #[serde(default)]
    pub orchestrator: Option<AgentOrchestratorConfig>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AgentPermissionOption {
    pub id: String,
    pub label: String,
    pub hint: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AgentDescriptor {
    pub id: crate::agents::AgentProvider,
    pub display_name: String,
    pub short_name: String,
    pub icon_path: String,
    pub available: bool,
    #[serde(default)]
    pub cli_path: Option<String>,
    pub capabilities: AgentCapabilities,
    #[serde(default)]
    pub models: Vec<AgentModelOption>,
    #[serde(default)]
    pub permission_presets: Vec<AgentPermissionOption>,
    #[serde(default)]
    pub default_permission_preset: String,
    #[serde(default)]
    pub available_commands: Vec<SlashCommandItem>,
    #[serde(default)]
    pub custom_agents: Vec<String>,
    #[serde(default)]
    pub account_tier: Option<String>,
    #[serde(default)]
    pub cli_version: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AgyPluginAuthProvider {
    pub provider: String,
    pub auth_type: String,
    #[serde(default)]
    pub clis: Vec<String>,
    #[serde(default)]
    pub domains: Vec<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AgyPluginEntry {
    pub name: String,
    pub enabled: bool,
    #[serde(default)]
    pub version: String,
    #[serde(default)]
    pub source: String,
    #[serde(default)]
    pub path: String,
    #[serde(default)]
    pub is_builtin: bool,
    #[serde(default)]
    pub skills: Vec<String>,
    #[serde(default)]
    pub mcp_servers: Vec<String>,
    #[serde(default)]
    pub agents: Vec<String>,
    #[serde(default)]
    pub rules: Vec<String>,
    #[serde(default)]
    pub auth_providers: Vec<AgyPluginAuthProvider>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AgyCustomModelEntry {
    pub id: String,
    #[serde(default)]
    pub name: Option<String>,
    #[serde(default)]
    pub url: Option<String>,
    #[serde(default)]
    pub api_key_env: Option<String>,
    #[serde(default)]
    pub thinking_level: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AgyMcpServerEntry {
    pub name: String,
    pub source: String,
    pub enabled: bool,
    #[serde(default)]
    pub command: Option<String>,
    #[serde(default)]
    pub url: Option<String>,
    #[serde(default)]
    pub args: Vec<String>,
    #[serde(default)]
    pub env_keys: Vec<String>,
    #[serde(default)]
    pub header_keys: Vec<String>,
    #[serde(default)]
    pub managed_by_plugin: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
#[serde(rename_all = "camelCase")]
pub struct AgyCliPermissionsConfig {
    pub settings_path: String,
    #[serde(default)]
    pub allow: Vec<String>,
    #[serde(default)]
    pub ask: Vec<String>,
    #[serde(default)]
    pub deny: Vec<String>,
    #[serde(default)]
    pub trusted_workspaces: Vec<String>,
    #[serde(default)]
    pub cli_model: Option<String>,
    #[serde(default)]
    pub enable_telemetry: Option<bool>,
    #[serde(default)]
    pub orchestrator_planner: Option<String>,
    #[serde(default)]
    pub orchestrator_executor: Option<String>,
    #[serde(default)]
    pub shared_config_path: String,
    #[serde(default)]
    pub shared_allow: Vec<String>,
    #[serde(default)]
    pub shared_ask: Vec<String>,
    #[serde(default)]
    pub shared_deny: Vec<String>,
    #[serde(default)]
    pub custom_models: Vec<AgyCustomModelEntry>,
    #[serde(default)]
    pub color_scheme: Option<String>,
    #[serde(default)]
    pub editor_mode: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AgySkillEntry {
    pub name: String,
    #[serde(default)]
    pub description: String,
    pub scope: String,
    pub source_label: String,
    pub file_path: String,
    #[serde(default)]
    pub editable: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AgyCustomAgentEntry {
    pub name: String,
    #[serde(default)]
    pub description: String,
    pub scope: String,
    #[serde(default)]
    pub file_path: String,
    #[serde(default)]
    pub editable: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AgyRuleFileEntry {
    pub id: String,
    pub label: String,
    pub scope: String,
    pub file_path: String,
    pub exists: bool,
    #[serde(default)]
    pub line_count: usize,
    #[serde(default)]
    pub preview: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub description: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AgyConversationStorageItem {
    pub id: String,
    pub size: String,
    pub modified: String,
    pub status: String,
    pub title: String,
}

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
#[serde(rename_all = "camelCase")]
pub struct AgyConversationStorageOverview {
    pub count: usize,
    #[serde(default)]
    pub total_size: String,
    #[serde(default)]
    pub items: Vec<AgyConversationStorageItem>,
}

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
#[serde(rename_all = "camelCase")]
pub struct AgyRemoteControlStatus {
    pub registered: bool,
    pub running: bool,
    #[serde(default)]
    pub status_text: String,
    #[serde(default)]
    pub instance_name: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AgyDesktopProjectPolicy {
    pub id: String,
    pub name: String,
    #[serde(default)]
    pub folder_path: Option<String>,
    #[serde(default)]
    pub permission_preset: Option<String>,
    #[serde(default)]
    pub sandbox_enabled: Option<bool>,
    #[serde(default)]
    pub file_access_policy: Option<String>,
    #[serde(default)]
    pub internet_access_policy: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
#[serde(rename_all = "camelCase")]
pub struct AgyDesktopAppPolicies {
    pub config_path: String,
    #[serde(default)]
    pub permission_preset: String,
    #[serde(default)]
    pub auto_execution_policy: Option<String>,
    #[serde(default)]
    pub enable_terminal_sandbox: Option<bool>,
    #[serde(default)]
    pub non_workspace_file_access_policy: Option<String>,
    #[serde(default)]
    pub browser_js_execution_policy: Option<String>,
    #[serde(default)]
    pub remote_control_enabled: Option<bool>,
    #[serde(default)]
    pub global_allow_grants: Vec<String>,
    #[serde(default)]
    pub global_deny_grants: Vec<String>,
    #[serde(default)]
    pub projects: Vec<AgyDesktopProjectPolicy>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AgySidecarEntry {
    pub id: String,
    pub plugin: String,
    #[serde(default)]
    pub project_id: Option<String>,
    #[serde(default)]
    pub schema_version: Option<u64>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AgyHookGroupEntry {
    pub name: String,
    pub enabled: bool,
    #[serde(default)]
    pub events: Vec<String>,
    #[serde(default)]
    pub is_nova: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
#[serde(rename_all = "camelCase")]
pub struct AgyMicServeStatus {
    pub running: bool,
    #[serde(default)]
    pub addr: String,
    #[serde(default)]
    pub pid: Option<u32>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AgyAdminOverview {
    pub cli_available: bool,
    #[serde(default)]
    pub cli_version: Option<String>,
    #[serde(default)]
    pub account_tier: Option<String>,
    #[serde(default)]
    pub workspace_path: Option<String>,
    #[serde(default)]
    pub custom_agents: Vec<String>,
    #[serde(default)]
    pub custom_agent_entries: Vec<AgyCustomAgentEntry>,
    #[serde(default)]
    pub plugins: Vec<AgyPluginEntry>,
    #[serde(default)]
    pub skills: Vec<AgySkillEntry>,
    #[serde(default)]
    pub rules: Vec<AgyRuleFileEntry>,
    #[serde(default)]
    pub mcp_servers: Vec<AgyMcpServerEntry>,
    pub permissions: AgyCliPermissionsConfig,
    #[serde(default)]
    pub conversations: AgyConversationStorageOverview,
    #[serde(default)]
    pub remote_control: AgyRemoteControlStatus,
    #[serde(default)]
    pub desktop_policies: AgyDesktopAppPolicies,
    #[serde(default)]
    pub sidecars: Vec<AgySidecarEntry>,
    #[serde(default)]
    pub hook_groups: Vec<AgyHookGroupEntry>,
    #[serde(default)]
    pub mic_serve: AgyMicServeStatus,
    #[serde(default)]
    pub mcp_config_path: String,
    #[serde(default)]
    pub hooks_json_path: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct CodexModelOption {
    pub id: String,
    pub name: String,
    pub supported_efforts: Vec<String>,
    pub default_effort: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AgentUsageWindow {
    pub id: String,
    pub name: String,
    #[serde(default)]
    pub group: Option<String>,
    #[serde(default)]
    pub window: Option<String>,
    pub remaining_percent: u8,
    #[serde(default)]
    pub resets_at: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AgentUsageSnapshot {
    pub provider: crate::agents::AgentProvider,
    pub windows: Vec<AgentUsageWindow>,
    pub updated_at: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AgentAccountUsageEntry {
    pub id: String,
    pub label: String,
    pub is_default: bool,
    pub is_active: bool,
    pub signed_in: bool,
    pub email: Option<String>,
    pub plan_type: Option<String>,
    pub workspace_name: Option<String>,
    pub usage: Option<AgentUsageSnapshot>,
    pub error: Option<String>,
    pub updated_at: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct NovaSnapshot {
    pub version: String,
    pub settings: NovaSettings,
    pub sessions: Vec<AgentSession>,
    pub pending_approvals: Vec<PendingApproval>,
    #[serde(default)]
    pub pending_questions: Vec<PendingQuestion>,
    pub approval_rules: Vec<ApprovalRule>,
    pub agy_hooks: AgyHookStatus,
    #[serde(default)]
    pub recent_workspaces: Vec<WorkspaceEntry>,
    /// Unified registry of all supported CLI coding agents, their availability, models, and capabilities.
    #[serde(default)]
    pub agents: Vec<AgentDescriptor>,
    #[serde(default)]
    pub agy_cli_available: bool,
    #[serde(default)]
    pub codex_cli_available: bool,
    #[serde(default)]
    pub codex_models: Vec<CodexModelOption>,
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

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct DevProcessMetric {
    pub pid: u32,
    pub name: String,
    pub cpu_percent: f32,
    pub memory_bytes: u64,
    pub killable: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
#[serde(rename_all = "camelCase")]
pub struct DevHardwareSnapshot {
    pub cpu_percent: f32,
    pub memory_used_bytes: u64,
    pub memory_total_bytes: u64,
    #[serde(default)]
    pub gpu_percent: Option<f32>,
    #[serde(default)]
    pub top_processes: Vec<DevProcessMetric>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct DevPortEntry {
    pub port: u16,
    pub pid: u32,
    pub process_name: String,
    pub bind_addr: String,
    #[serde(default)]
    pub workspace_path: Option<String>,
    #[serde(default)]
    pub workspace_name: Option<String>,
    #[serde(default)]
    pub memory_bytes: u64,
    #[serde(default)]
    pub url: String,
    #[serde(default)]
    pub protected: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct DevProjectScript {
    pub id: String,
    pub label: String,
    pub command: String,
    pub source: String, // "package.json" | "Cargo.toml" | "Makefile" | "justfile" | "pyproject.toml"
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct DevManagedTask {
    pub id: String,
    pub workspace_path: String,
    pub label: String,
    pub command: String,
    pub status: String, // "running" | "exited_ok" | "exited_err"
    #[serde(default)]
    pub pid: Option<u32>,
    #[serde(default)]
    pub exit_code: Option<i32>,
    pub started_at: String,
    #[serde(default)]
    pub finished_at: Option<String>,
    #[serde(default)]
    pub error_detected: bool,
    #[serde(default)]
    pub log_count: usize,
    #[serde(default)]
    pub tail_lines: Vec<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct DevDockerContainer {
    pub id: String,
    pub name: String,
    pub image: String,
    pub state: String,
    pub status: String,
    #[serde(default)]
    pub ports: String,
}

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
#[serde(rename_all = "camelCase")]
pub struct DevDockerOverview {
    pub available: bool,
    #[serde(default)]
    pub containers: Vec<DevDockerContainer>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct DevRuntimeOverview {
    pub ports: Vec<DevPortEntry>,
    pub scripts: Vec<DevProjectScript>,
    pub tasks: Vec<DevManagedTask>,
    pub docker: DevDockerOverview,
    pub hardware: DevHardwareSnapshot,
    pub captured_at: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct DevGitWorktree {
    pub path: String,
    #[serde(default)]
    pub branch: Option<String>,
    #[serde(default)]
    pub head: Option<String>,
    pub is_main: bool,
    pub is_nova: bool,
    pub prunable: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct DevGitChangedFile {
    pub path: String,
    pub status: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct DevGitRepoStatus {
    pub workspace_path: String,
    pub workspace_name: String,
    pub is_git_repo: bool,
    #[serde(default)]
    pub branch: Option<String>,
    pub ahead: u32,
    pub behind: u32,
    pub staged: u32,
    pub unstaged: u32,
    pub untracked: u32,
    #[serde(default)]
    pub files: Vec<DevGitChangedFile>,
    #[serde(default)]
    pub worktrees: Vec<DevGitWorktree>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct DevGhPr {
    pub number: u64,
    pub title: String,
    pub url: String,
    pub state: String,
    pub is_draft: bool,
    pub head_ref: String,
    #[serde(default)]
    pub review_decision: Option<String>,
    #[serde(default)]
    pub checks_state: String, // "pass" | "fail" | "pending" | "none"
    #[serde(default)]
    pub updated_at: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct DevGhRun {
    pub id: u64,
    pub name: String,
    #[serde(default)]
    pub display_title: String,
    pub status: String,
    #[serde(default)]
    pub conclusion: Option<String>,
    pub branch: String,
    pub url: String,
    #[serde(default)]
    pub created_at: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct DevGhIssue {
    pub number: u64,
    pub title: String,
    pub url: String,
    #[serde(default)]
    pub labels: Vec<String>,
    #[serde(default)]
    pub assignees: Vec<String>,
    #[serde(default)]
    pub updated_at: Option<String>,
    #[serde(default)]
    pub body: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
#[serde(rename_all = "camelCase")]
pub struct DevGhOverview {
    pub gh_installed: bool,
    pub gh_authenticated: bool,
    #[serde(default)]
    pub repo_name: Option<String>,
    #[serde(default)]
    pub repo_url: Option<String>,
    #[serde(default)]
    pub error: Option<String>,
    #[serde(default)]
    pub prs: Vec<DevGhPr>,
    #[serde(default)]
    pub runs: Vec<DevGhRun>,
    #[serde(default)]
    pub issues: Vec<DevGhIssue>,
}
