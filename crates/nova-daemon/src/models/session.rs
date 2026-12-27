use super::*;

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
    pub command_line: Option<String>,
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
    #[serde(default)]
    pub exit_code: Option<i32>,
    #[serde(default)]
    pub started_at: Option<String>,
    #[serde(default)]
    pub completed_at: Option<String>,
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
    #[serde(default)]
    pub thinking: Option<String>,
    #[serde(default)]
    pub thinking_duration_ms: Option<u64>,
    #[serde(default)]
    pub thinking_tokens: Option<u64>,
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
    /// `true` when this chat was created or explicitly opened inside NOVA;
    /// `false` for external AGY CLI / App sessions passively observed via hooks.
    #[serde(default)]
    pub created_by_nova: bool,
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
}
