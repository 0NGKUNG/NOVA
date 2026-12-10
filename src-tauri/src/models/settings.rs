use super::*;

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
    /// Clear selected Shelf items automatically after copying, sending, or dragging them out.
    #[serde(default = "default_true")]
    pub shelf_auto_clear_selection: bool,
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
            shelf_auto_clear_selection: true,
            chat: ChatSettings::default(),
        }
    }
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
pub struct WorkspaceEntry {
    pub name: String,
    pub path: String,
}
