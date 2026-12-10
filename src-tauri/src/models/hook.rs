use super::*;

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
