//! Modular CLI Coding Agent Registry & Adapter Contract.
//!
//! Every CLI coding agent (AGY, Codex CLI, and any future runtime such as Claude Code,
//! Gemini CLI, or OpenCode) implements `AgentAdapter` in its own submodule and registers
//! once in `all_adapters()`. The rest of NOVA (snapshot descriptors, Settings -> Agents,
//! Island composer, usage popover, and prompt dispatcher) interacts exclusively through
//! this provider-agnostic boundary.

pub mod acp;
pub mod agy;
pub mod codex_cli;
pub mod claude_cli;

use crate::models::{
    AgentCapabilities, AgentDescriptor, AgentModelOption, AgentPermissionOption,
    AgentUsageSnapshot, NovaSettings, SlashCommandItem,
};
use serde::{Deserialize, Serialize};
use std::collections::HashMap;
use std::ffi::OsStr;
use std::future::Future;
use std::path::{Path, PathBuf};
use std::pin::Pin;
use std::process::Child;
use std::sync::{Mutex, OnceLock};
use std::time::{Duration, Instant};

#[cfg(windows)]
pub const CREATE_NO_WINDOW: u32 = 0x0800_0000;

/// Creates a `std::process::Command` configured to never flash a console window on Windows.
pub fn silent_std_command(program: impl AsRef<OsStr>) -> std::process::Command {
    let mut cmd = std::process::Command::new(program);
    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt;
        cmd.creation_flags(CREATE_NO_WINDOW);
    }
    cmd
}

/// Creates a `tokio::process::Command` configured to never flash a console window on Windows.
pub fn silent_tokio_command(program: impl AsRef<OsStr>) -> tokio::process::Command {
    let mut cmd = tokio::process::Command::new(program);
    #[cfg(windows)]
    {
        cmd.creation_flags(CREATE_NO_WINDOW);
    }
    cmd
}

#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum AgentProvider {
    /// Antigravity's headless `agy.exe` CLI.
    #[default]
    Agy,
    /// OpenAI Codex CLI (`codex.exe`).
    CodexCli,
    /// Anthropic Claude Code CLI.
    ClaudeCli,
}

impl AgentProvider {
    pub fn id(self) -> &'static str {
        adapter_for(self).id()
    }

    pub fn display_name(self) -> &'static str {
        adapter_for(self).display_name()
    }

    pub fn capabilities(self) -> AgentCapabilities {
        adapter_for(self).capabilities()
    }

    /// Parses an explicitly requested provider. Unknown values fail closed so
    /// a future provider can never silently run a different agent by mistake.
    pub fn parse(value: Option<&str>) -> Result<Self, String> {
        let normalized = value
            .map(str::trim)
            .filter(|value| !value.is_empty())
            .map(str::to_ascii_lowercase);
        match normalized.as_deref() {
            None | Some("agy") | Some("antigravity") => Ok(Self::Agy),
            Some("codex") | Some("codex_cli") => Ok(Self::CodexCli),
            Some("claude") | Some("claude_code") | Some("claude_cli") => Ok(Self::ClaudeCli),
            Some(other) => {
                let supported = all_adapters()
                    .iter()
                    .map(|a| a.display_name())
                    .collect::<Vec<_>>()
                    .join(", ");
                Err(format!(
                    "Agent provider '{other}' is not supported. Supported agents: {supported}."
                ))
            }
        }
    }

    pub async fn read_usage(self) -> Result<AgentUsageSnapshot, String> {
        read_usage_cached(self, false).await
    }
}

/// Provider-neutral turn launch parameters passed to `AgentAdapter::spawn_turn`.
pub struct AgentTurnRequest<'a> {
    pub workspace_dir: &'a Path,
    pub resume_conversation_id: Option<&'a str>,
    pub prompt: &'a str,
    pub model: Option<&'a str>,
    pub effort: Option<&'a str>,
    pub permission_preset: Option<&'a str>,
    pub sandbox_mode: Option<&'a str>,
    pub approval_policy: Option<&'a str>,
    pub images: &'a [PathBuf],
    pub persistent_stream: bool,
    /// Provider-specific account configuration home (CODEX_HOME or CLAUDE_CONFIG_DIR).
    pub account_home: Option<&'a Path>,
    pub service_tier: Option<&'a str>,
    pub orchestrator_planner: Option<&'a str>,
    pub orchestrator_executor: Option<&'a str>,
    pub remote_agent: bool,
    pub remote_project: Option<&'a str>,
    pub new_project: bool,
    pub disable_slash_commands: bool,
    pub json_schema: Option<&'a str>,
    pub sandbox_enabled: bool,
    pub extra_dirs: &'a [String],
    pub custom_agent: Option<&'a str>,
    pub fork_session: bool,
}

/// Typed, provider-neutral stream event emitted by every `AgentAdapter::parse_stream_line`.
#[derive(Debug, Clone)]
pub enum AgentStreamEvent {
    Init {
        conversation_id: Option<String>,
        model: Option<String>,
    },
    UserInputAccepted,
    Reasoning {
        text: String,
    },
    TextDelta {
        delta: String,
    },
    ResponseStarted,
    ToolStarted {
        call_id: Option<String>,
        tool_name: String,
        summary: String,
        detail: Option<String>,
        verb: String,
        file_path: Option<String>,
    },
    ToolCompleted {
        call_id: Option<String>,
        tool_name: String,
        summary: String,
        detail: Option<String>,
        status: String, // "done" | "error"
        file_path: Option<String>,
    },
    FileEdited {
        file_path: String,
        added_lines: usize,
        removed_lines: usize,
        unified_diff: String,
    },
    ErrorMessage {
        message: String,
    },
    UsageUpdate {
        used_tokens: u64,
        window_tokens: Option<u64>,
        cost_usd: Option<f64>,
    },
    TurnResult {
        ok: bool,
        response: Option<String>,
        error: Option<String>,
        used_tokens: Option<u64>,
        window_tokens: Option<u64>,
        cost_usd: Option<f64>,
    },
}

pub type BoxFuture<'a, T> = Pin<Box<dyn Future<Output = T> + Send + 'a>>;

/// Core contract implemented by every CLI coding agent backend.
pub trait AgentAdapter: Send + Sync {
    fn provider(&self) -> AgentProvider;
    fn id(&self) -> &'static str;
    fn display_name(&self) -> &'static str;
    fn short_name(&self) -> &'static str;
    fn icon_path(&self) -> &'static str;
    fn capabilities(&self) -> AgentCapabilities;
    fn resolve_cli_path(&self) -> Option<PathBuf>;
    fn missing_cli_error(&self) -> &'static str;
    fn list_models(&self, cli_path: Option<&Path>) -> Vec<AgentModelOption>;
    fn permission_presets(&self) -> Vec<AgentPermissionOption>;
    fn default_permission_preset(&self) -> &'static str;
    fn slash_commands(&self) -> Vec<SlashCommandItem> {
        Vec::new()
    }
    fn custom_agents(&self) -> Vec<String> {
        Vec::new()
    }
    fn account_tier(&self) -> Option<String> {
        None
    }
    fn cli_version(&self) -> Option<String> {
        None
    }
    fn format_prompt_with_images(&self, prompt: &str, images: &[PathBuf]) -> String;
    fn format_stream_input_line(&self, prompt: &str) -> Result<String, String> {
        serde_json::to_string(&serde_json::json!({
            "event": "user",
            "message": { "content": prompt }
        }))
        .map(|line| format!("{line}\n"))
        .map_err(|e| format!("Failed serializing stream-json prompt: {e}"))
    }
    fn spawn_turn(&self, cli_path: &Path, req: &AgentTurnRequest<'_>) -> Result<Child, String>;
    fn parse_stream_line(&self, line: &str) -> Option<AgentStreamEvent>;
    fn parse_non_json_error(&self, line: &str) -> Option<String>;
    fn read_usage<'a>(&'a self) -> BoxFuture<'a, Result<AgentUsageSnapshot, String>>;
    fn read_usage_for_home<'a>(
        &'a self,
        _account_home: Option<PathBuf>,
    ) -> BoxFuture<'a, Result<AgentUsageSnapshot, String>> {
        self.read_usage()
    }
}

static REGISTERED_ADAPTERS: [&'static dyn AgentAdapter; 3] =
    [&agy::AGY_ADAPTER, &codex_cli::CODEX_ADAPTER, &claude_cli::CLAUDE_ADAPTER];

/// Resolves the selected provider profile directory used by chat, usage, and session operations.
pub fn resolve_active_account_home(
    provider: AgentProvider,
    settings: &NovaSettings,
) -> Option<PathBuf> {
    match provider {
        AgentProvider::CodexCli => codex_cli::resolve_active_codex_home(settings),
        AgentProvider::ClaudeCli => claude_cli::resolve_active_claude_config_dir(settings),
        AgentProvider::Agy => None,
    }
}

/// Ordered registry of all supported coding agents.
pub fn all_adapters() -> &'static [&'static dyn AgentAdapter] {
    &REGISTERED_ADAPTERS
}

pub fn adapter_for(provider: AgentProvider) -> &'static dyn AgentAdapter {
    match provider {
        AgentProvider::Agy => &agy::AGY_ADAPTER,
        AgentProvider::CodexCli => &codex_cli::CODEX_ADAPTER,
        AgentProvider::ClaudeCli => &claude_cli::CLAUDE_ADAPTER,
    }
}

pub fn resolve_cli_path(provider: AgentProvider) -> Option<PathBuf> {
    adapter_for(provider).resolve_cli_path()
}

/// Builds normalized descriptors for every registered agent (cached CLI paths + model catalogs).
pub fn build_agent_descriptors() -> Vec<AgentDescriptor> {
    all_adapters()
        .iter()
        .map(|adapter| {
            let cli_path = adapter.resolve_cli_path();
            let models = adapter.list_models(cli_path.as_deref());
            AgentDescriptor {
                id: adapter.provider(),
                display_name: adapter.display_name().to_string(),
                short_name: adapter.short_name().to_string(),
                icon_path: adapter.icon_path().to_string(),
                available: cli_path.is_some(),
                cli_path: cli_path.map(|p| p.to_string_lossy().to_string()),
                capabilities: adapter.capabilities(),
                models,
                permission_presets: adapter.permission_presets(),
                default_permission_preset: adapter.default_permission_preset().to_string(),
                available_commands: adapter.slash_commands(),
                custom_agents: adapter.custom_agents(),
                account_tier: adapter.account_tier(),
                cli_version: adapter.cli_version(),
            }
        })
        .collect()
}

struct CachedUsageEntry {
    snapshot: AgentUsageSnapshot,
    fetched_at: Instant,
}

const USAGE_CACHE_TTL: Duration = Duration::from_secs(30);

fn usage_cache() -> &'static Mutex<HashMap<(AgentProvider, Option<PathBuf>), CachedUsageEntry>> {
    static CACHE: OnceLock<Mutex<HashMap<(AgentProvider, Option<PathBuf>), CachedUsageEntry>>> =
        OnceLock::new();
    CACHE.get_or_init(|| Mutex::new(HashMap::new()))
}

/// Clears any server-side cached usage snapshot for `provider` (e.g. after switching accounts).
pub fn clear_usage_cache(provider: AgentProvider) {
    if let Ok(mut guard) = usage_cache().lock() {
        guard.retain(|(p, _), _| *p != provider);
    }
    if provider == AgentProvider::CodexCli {
        codex_cli::clear_accounts_usage_cache();
    }
}

/// Reads an agent's rate-limit / usage snapshot with a 30s server-side cache unless `force` is true.
pub async fn read_usage_cached(
    provider: AgentProvider,
    force: bool,
) -> Result<AgentUsageSnapshot, String> {
    read_usage_for_home_cached(provider, None, force).await
}

/// Reads an agent's rate-limit / usage snapshot for a specific account home directory.
pub async fn read_usage_for_home_cached(
    provider: AgentProvider,
    account_home: Option<PathBuf>,
    force: bool,
) -> Result<AgentUsageSnapshot, String> {
    let key = (provider, account_home.clone());
    if !force {
        if let Ok(guard) = usage_cache().lock() {
            if let Some(entry) = guard.get(&key) {
                if entry.fetched_at.elapsed() < USAGE_CACHE_TTL {
                    return Ok(entry.snapshot.clone());
                }
            }
        }
    }

    let snapshot = adapter_for(provider)
        .read_usage_for_home(account_home)
        .await?;
    if let Ok(mut guard) = usage_cache().lock() {
        guard.insert(
            key,
            CachedUsageEntry {
                snapshot: snapshot.clone(),
                fetched_at: Instant::now(),
            },
        );
    }
    Ok(snapshot)
}
