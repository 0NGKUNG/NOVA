use super::*;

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

#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum AgentProvider {
    /// Antigravity's headless `agy` CLI.
    #[default]
    Agy,
}

impl AgentProvider {
    /// Parses an explicitly requested provider. Unknown values fail closed.
    pub fn parse(value: Option<&str>) -> Result<Self, String> {
        let normalized = value
            .map(str::trim)
            .filter(|value| !value.is_empty())
            .map(str::to_ascii_lowercase);
        match normalized.as_deref() {
            None | Some("agy") | Some("antigravity") => Ok(Self::Agy),
            Some(other) => Err(format!(
                "Agent provider '{other}' is not supported. Supported agents: Antigravity."
            )),
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AgentDescriptor {
    pub id: AgentProvider,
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
    pub provider: AgentProvider,
    pub windows: Vec<AgentUsageWindow>,
    pub updated_at: String,
}
