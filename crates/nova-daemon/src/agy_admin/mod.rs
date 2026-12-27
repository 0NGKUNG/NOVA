//! Antigravity CLI (`agy.exe`) Workspace Admin & Customization Bridge.
//!
//! Owns:
//! - Boot-time skill preloading (`SKILL.md` frontmatter from builtin, user, and enabled plugins)
//!   so `/` autocomplete exposes all ~124 real commands & skills immediately before Turn 1
//! - Custom agent discovery (`agy agents`) & CLI version / update (`agy --version`, `agy update`)
//! - Native `~/.gemini/antigravity-cli/settings.json` `permissions.{allow,ask,deny}` editor
//! - Plugin list & enable/disable (`agy plugin list --json`, `agy plugin enable|disable`)
//! - MCP server inspection & management (`~/.gemini/config/mcp_config.json`, plugin MCPs, `agy mcp`)

use crate::agents::acp::{AcpClient, AcpLaunchConfig};

mod customizations;
mod login;
mod ops;
mod plugins_mcp;
mod settings;
pub use customizations::*;
pub use login::*;
pub use ops::*;
pub use plugins_mcp::*;
pub use settings::*;

use crate::agents::{agy, silent_tokio_command};

use crate::agy_hooks::{
    decode_file_uri_raw, extract_project_folder_uris, normalize_antigravity_app_preset,
};

use crate::models::{
    AgyAdminOverview, AgyCliPermissionsConfig, AgyConversationStorageItem,
    AgyConversationStorageOverview, AgyCustomAgentEntry, AgyCustomModelEntry,
    AgyDesktopAppPolicies, AgyDesktopProjectPolicy, AgyHookGroupEntry, AgyMcpServerEntry,
    AgyMicServeStatus, AgyPluginAuthProvider, AgyPluginEntry, AgyRemoteControlStatus,
    AgyRuleFileEntry, AgySidecarEntry, AgySkillEntry, SlashCommandItem,
};

use crate::system_tools::{kill_owned_child_tree, open_url_or_path};

use serde::Deserialize;

use serde_json::{json, Map, Value};

use std::collections::{HashMap, HashSet};

use std::env;

use std::fs;

use std::path::{Component, Path, PathBuf};

use std::process::{Child, Stdio};

use std::sync::{Mutex, OnceLock, RwLock};

use std::time::Duration;

use tokio::io::{AsyncReadExt, AsyncWriteExt};

use tokio::sync::{mpsc, Mutex as AsyncMutex};

fn gemini_root_dir() -> PathBuf {
    let home = env::var_os("USERPROFILE")
        .or_else(|| env::var_os("HOME"))
        .map(PathBuf::from)
        .unwrap_or_else(|| PathBuf::from("."));
    home.join(".gemini")
}

pub fn agy_cli_settings_path() -> PathBuf {
    gemini_root_dir()
        .join("antigravity-cli")
        .join("settings.json")
}

pub fn agy_shared_config_path() -> PathBuf {
    gemini_root_dir().join("config").join("config.json")
}

fn mcp_config_path() -> PathBuf {
    gemini_root_dir().join("config").join("mcp_config.json")
}

pub fn agy_mcp_config_path() -> PathBuf {
    mcp_config_path()
}

fn core_agy_json_config_paths() -> [PathBuf; 4] {
    [
        canonicalize_preserving_tail(&agy_cli_settings_path()),
        canonicalize_preserving_tail(&agy_shared_config_path()),
        canonicalize_preserving_tail(&crate::agy_hooks::antigravity_hooks_json_path()),
        canonicalize_preserving_tail(&mcp_config_path()),
    ]
}

fn write_dated_json_backup(path: &Path, keep_max: usize) {
    if !path.is_file() {
        return;
    }
    let Some(parent) = path.parent() else {
        return;
    };
    let Some(fname) = path.file_name().and_then(|s| s.to_str()) else {
        return;
    };
    let stamp = chrono::Local::now().format("%Y%m%d-%H%M%S");
    let prefix = format!("{fname}.nova-bak-");
    let bak = parent.join(format!("{prefix}{stamp}"));
    if fs::copy(path, &bak).is_ok() {
        if let Ok(entries) = fs::read_dir(parent) {
            let mut baks: Vec<PathBuf> = entries
                .flatten()
                .map(|e| e.path())
                .filter(|p| {
                    p.file_name()
                        .and_then(|n| n.to_str())
                        .is_some_and(|n| n.starts_with(&prefix))
                })
                .collect();
            baks.sort();
            while baks.len() > keep_max {
                let oldest = baks.remove(0);
                let _ = fs::remove_file(oldest);
            }
        }
    }
}

fn cached_cli_version_store() -> &'static RwLock<Option<String>> {
    static STORE: OnceLock<RwLock<Option<String>>> = OnceLock::new();
    STORE.get_or_init(|| RwLock::new(None))
}

fn cached_custom_agents_store() -> &'static RwLock<Vec<String>> {
    static STORE: OnceLock<RwLock<Vec<String>>> = OnceLock::new();
    STORE.get_or_init(|| RwLock::new(Vec::new()))
}

fn cached_account_tier_store() -> &'static RwLock<Option<String>> {
    static STORE: OnceLock<RwLock<Option<String>>> = OnceLock::new();
    STORE.get_or_init(|| RwLock::new(None))
}

pub fn cached_cli_version() -> Option<String> {
    cached_cli_version_store()
        .read()
        .ok()
        .and_then(|g| g.clone())
}

pub fn cached_custom_agents() -> Vec<String> {
    cached_custom_agents_store()
        .read()
        .map(|g| g.clone())
        .unwrap_or_default()
}

pub fn cached_account_tier() -> Option<String> {
    cached_account_tier_store()
        .read()
        .ok()
        .and_then(|g| g.clone())
}

pub fn set_cached_account_tier(tier: Option<String>) {
    if let Some(clean) = tier.map(|s| s.trim().to_string()).filter(|s| !s.is_empty()) {
        if let Ok(mut g) = cached_account_tier_store().write() {
            *g = Some(clean);
        }
    }
}

pub fn clear_cached_account_tier() {
    if let Ok(mut g) = cached_account_tier_store().write() {
        *g = None;
    }
}

/// Refreshes boot-time AGY CLI metadata (version, custom agents, and preloaded skills).
pub async fn warm_agy_cli_metadata_async() -> bool {
    let mut changed = false;

    // Preload skills on a blocking thread so boot stays instant
    if let Ok(preloaded) = tokio::task::spawn_blocking(preload_installed_agy_skills).await {
        if agy::seed_preloaded_commands_if_empty(preloaded) {
            changed = true;
        }
    }

    let Some(cli) = agy::resolve_cli_path() else {
        return changed;
    };

    // Fetch `agy --version`
    if let Ok(out) = run_agy_subcommand(&cli, &["--version"], 8).await {
        let ver = out.lines().next().unwrap_or("").trim().to_string();
        if !ver.is_empty() {
            if let Ok(mut g) = cached_cli_version_store().write() {
                if g.as_deref() != Some(ver.as_str()) {
                    *g = Some(ver);
                    changed = true;
                }
            }
        }
    }

    // Fetch `agy agents`
    if let Ok(out) = run_agy_subcommand(&cli, &["agents"], 10).await {
        let agents: Vec<String> = out
            .lines()
            .map(str::trim)
            .filter(|l| !l.is_empty() && !l.starts_with("No ") && !l.contains(' '))
            .map(str::to_string)
            .collect();
        if let Ok(mut g) = cached_custom_agents_store().write() {
            if *g != agents {
                *g = agents;
                changed = true;
            }
        }
    }

    // Probe live account tier (e.g. "Google AI Pro") via fast ephemeral ACP auth (~300ms)
    if cached_account_tier().is_none() && probe_agy_account_tier().await.is_some() {
        changed = true;
    }

    changed
}

/// Probes the active Antigravity CLI account tier (e.g. `"Google AI Pro"`) using a fast
/// ephemeral `agy acp --stdio` `initialize` + `authenticate` handshake, then cleans up.
pub async fn probe_agy_account_tier() -> Option<String> {
    if !agy::has_agy_auth_credential() || agy::is_agy_auth_paused() {
        return None;
    }
    let cli = agy::resolve_cli_path()?;
    let cwd_dir = env::current_dir().unwrap_or_else(|_| PathBuf::from("."));
    let launch = AcpLaunchConfig {
        program: cli,
        args: vec!["acp".into(), "--stdio".into()],
        workspace_dir: cwd_dir,
        auth_method_id: Some("oauth-personal".into()),
        resume_session_id: None,
    };
    let (client, _rx) = AcpClient::spawn(&launch).ok()?;
    let pid = client.pid();

    let _ = client
        .call(
            "initialize",
            json!({
                "protocolVersion": 1,
                "clientCapabilities": {
                    "fs": { "readTextFile": false, "writeTextFile": false },
                    "terminal": false
                },
                "clientInfo": { "name": "NOVA", "version": env!("CARGO_PKG_VERSION") }
            }),
            Duration::from_secs(12),
        )
        .await;

    let tier = match client
        .call(
            "authenticate",
            json!({ "methodId": "oauth-personal" }),
            Duration::from_secs(12),
        )
        .await
    {
        Ok(auth_res) => auth_res
            .pointer("/_meta/antigravity/tier/name")
            .and_then(|v| v.as_str())
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .map(str::to_string),
        Err(err) => {
            if agy::looks_like_agy_auth_prompt(&err)
                || err.to_ascii_lowercase().contains("timed out")
            {
                agy::mark_agy_auth_required();
            }
            None
        }
    };

    let _ = kill_owned_child_tree(pid);
    if tier.is_some() {
        agy::clear_agy_auth_required();
        set_cached_account_tier(tier.clone());
    }
    tier
}

async fn run_agy_subcommand(
    cli: &Path,
    args: &[&str],
    timeout_secs: u64,
) -> Result<String, String> {
    let mut cmd = silent_tokio_command(cli);
    agy::apply_no_browser_tokio_env(&mut cmd);
    cmd.args(args)
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .kill_on_drop(true);

    let output = tokio::time::timeout(Duration::from_secs(timeout_secs), cmd.output())
        .await
        .map_err(|_| format!("Timed out running `agy {}`", args.join(" ")))?
        .map_err(|e| format!("Failed running `agy {}`: {e}", args.join(" ")))?;

    let stdout = String::from_utf8_lossy(&output.stdout).trim().to_string();
    let stderr = String::from_utf8_lossy(&output.stderr).trim().to_string();
    if output.status.success() {
        Ok(if stdout.is_empty() { stderr } else { stdout })
    } else {
        Err(if !stderr.is_empty() {
            stderr
        } else if !stdout.is_empty() {
            stdout
        } else {
            format!("`agy {}` exited with error", args.join(" "))
        })
    }
}

/// Builds the full Antigravity CLI Admin Overview for Hub Settings -> Agents.
pub async fn inspect_agy_admin_overview(workspace_path: Option<&str>) -> AgyAdminOverview {
    let cli = agy::resolve_cli_path();
    let mut version = cached_cli_version();
    let mut custom_agents = cached_custom_agents();
    let mut plugins = Vec::new();
    let mut conversations = AgyConversationStorageOverview::default();
    let mut remote_control = AgyRemoteControlStatus::default();

    if let Some(ref cli_path) = cli {
        let ver_fut = async {
            if version.is_some() {
                return None;
            }
            run_agy_subcommand(cli_path, &["--version"], 8).await.ok()
        };
        let agents_fut = run_agy_subcommand(cli_path, &["agents"], 10);
        let plugins_fut = run_agy_subcommand(cli_path, &["plugin", "list", "--json"], 12);
        let conv_fut = run_agy_subcommand(
            cli_path,
            &["conversations", "list", "--limit", "10", "--sort", "size"],
            10,
        );
        let rc_fut = run_agy_subcommand(cli_path, &["remote-control", "status"], 8);

        let (ver_out, agents_out, plugins_out, conv_out, rc_out) =
            tokio::join!(ver_fut, agents_fut, plugins_fut, conv_fut, rc_fut);

        if let Some(out) = ver_out {
            let v = out.lines().next().unwrap_or("").trim().to_string();
            if !v.is_empty() {
                if let Ok(mut g) = cached_cli_version_store().write() {
                    *g = Some(v.clone());
                }
                version = Some(v);
            }
        }
        if let Ok(out) = agents_out {
            let list: Vec<String> = out
                .lines()
                .map(str::trim)
                .filter(|l| !l.is_empty() && !l.starts_with("No ") && !l.contains(' '))
                .map(str::to_string)
                .collect();
            if let Ok(mut g) = cached_custom_agents_store().write() {
                *g = list.clone();
            }
            custom_agents = list;
        }
        if let Ok(out) = plugins_out {
            plugins = parse_agy_plugins_json(&out);
        }
        if let Ok(out) = conv_out {
            conversations = parse_agy_conversations_list(&out);
        }
        if let Ok(out) = rc_out {
            remote_control = parse_agy_remote_control_status(&out);
        }
    }

    let mut mcp_servers = read_user_mcp_servers();
    let mut seen_mcp: HashMap<String, usize> = mcp_servers
        .iter()
        .enumerate()
        .map(|(i, m)| (m.name.to_ascii_lowercase(), i))
        .collect();
    for p in &plugins {
        for srv in &p.mcp_servers {
            let key = srv.to_ascii_lowercase();
            if let std::collections::hash_map::Entry::Vacant(e) = seen_mcp.entry(key) {
                e.insert(mcp_servers.len());
                mcp_servers.push(AgyMcpServerEntry {
                    name: srv.clone(),
                    source: format!("plugin:{}", p.name),
                    enabled: p.enabled,
                    command: None,
                    url: None,
                    args: Vec::new(),
                    env_keys: Vec::new(),
                    header_keys: Vec::new(),
                    managed_by_plugin: true,
                });
            }
        }
    }

    if cli.is_some() && cached_account_tier().is_none() {
        let _ = probe_agy_account_tier().await;
    }

    let ws_path_clean = workspace_path
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(PathBuf::from);
    let ws_ref = ws_path_clean.as_deref();

    let permissions = read_agy_cli_permissions();
    let skills = list_agy_skills(ws_ref);
    let custom_agent_entries = list_agy_custom_agents(ws_ref, &custom_agents);
    let rules = list_agy_rule_files(ws_ref);
    let desktop_policies = read_agy_desktop_app_policies();
    let sidecars = read_agy_sidecars();
    let hook_groups = read_agy_hook_groups();
    let mic_serve = get_agy_mic_serve_status();
    let mcp_cfg = agy_mcp_config_path().to_string_lossy().to_string();
    let hooks_cfg = crate::agy_hooks::antigravity_hooks_json_path()
        .to_string_lossy()
        .to_string();

    AgyAdminOverview {
        cli_available: cli.is_some(),
        cli_version: version,
        account_tier: cached_account_tier(),
        workspace_path: ws_path_clean.map(|p| p.to_string_lossy().to_string()),
        custom_agents,
        custom_agent_entries,
        plugins,
        skills,
        rules,
        mcp_servers,
        permissions,
        conversations,
        remote_control,
        desktop_policies,
        sidecars,
        hook_groups,
        mic_serve,
        mcp_config_path: mcp_cfg,
        hooks_json_path: hooks_cfg,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_skill_md_frontmatter_cleanly() {
        let sample = "---\nname: supabase\ndescription: Use when doing ANY task involving Supabase.\n---\n# Body";
        let (name, desc) = parse_skill_md_frontmatter(sample).unwrap();
        assert_eq!(name, "supabase");
        assert_eq!(desc, "Use when doing ANY task involving Supabase.");

        let multiline = "---\nname: agy-custom\ndescription: >-\n  Multi-line description\n  with details.\n---\n# Body";
        let (m_name, m_desc) = parse_skill_md_frontmatter(multiline).unwrap();
        assert_eq!(m_name, "agy-custom");
        assert_eq!(m_desc, "Multi-line description with details.");
    }

    #[test]
    fn builds_agy_mcp_add_args_correctly_for_http_and_stdio() {
        let http_args = build_agy_mcp_add_args(
            "linear",
            "https://mcp.linear.app/mcp",
            &[],
            &[],
            &["Authorization: Bearer secret".to_string()],
        )
        .unwrap();
        assert_eq!(
            http_args,
            vec![
                "mcp",
                "add",
                "--type",
                "http",
                "--header",
                "Authorization: Bearer secret",
                "linear",
                "https://mcp.linear.app/mcp"
            ]
        );
        assert!(!http_args.contains(&"--transport".to_string()));

        let stdio_args = build_agy_mcp_add_args(
            "github",
            "npx",
            &[
                "-y".to_string(),
                "@modelcontextprotocol/server-github".to_string(),
            ],
            &["GITHUB_TOKEN=ghp_123".to_string()],
            &[],
        )
        .unwrap();
        assert_eq!(
            stdio_args,
            vec![
                "mcp",
                "add",
                "--type",
                "stdio",
                "--env",
                "GITHUB_TOKEN=ghp_123",
                "github",
                "--",
                "npx",
                "-y",
                "@modelcontextprotocol/server-github"
            ]
        );
    }

    #[test]
    fn collects_workspace_skills_and_enforces_path_containment() {
        let tmp = env::temp_dir().join(format!("nova-ws-skill-{}", uuid::Uuid::new_v4()));
        let skill_dir = tmp.join(".agents").join("skills").join("deploy-check");
        fs::create_dir_all(&skill_dir).unwrap();
        let skill_file = skill_dir.join("SKILL.md");
        fs::write(
            &skill_file,
            "---\nname: deploy-check\ndescription: Run preflight checks\n---\n# Steps\n",
        )
        .unwrap();

        let skills = collect_workspace_skill_entries(&tmp);
        assert_eq!(skills.len(), 1);
        assert_eq!(skills[0].name, "deploy-check");
        assert_eq!(skills[0].scope, "workspace");

        let ws_str = tmp.to_string_lossy().to_string();
        assert!(
            validate_customization_path(&skill_file.to_string_lossy(), Some(&ws_str), false)
                .is_ok()
        );

        let traversal = format!("{}\\.agents\\..\\outside.txt", tmp.display());
        assert!(validate_customization_path(&traversal, Some(&ws_str), false).is_err());
        let posix_traversal = format!("{}/.agents/../outside.txt", tmp.display());
        assert!(validate_customization_path(&posix_traversal, Some(&ws_str), false).is_err());

        let outside = env::temp_dir().join("outside-secret.txt");
        assert!(
            validate_customization_path(&outside.to_string_lossy(), Some(&ws_str), false).is_err()
        );

        let _ = fs::remove_dir_all(&tmp);
    }

    #[test]
    fn parses_conversations_list_and_remote_control_status() {
        let conv_raw = "Saved conversations: 93 (total 75.4 MB)\n\nID                                    SIZE     MODIFIED          STATUS  TITLE\n7a40568a-9360-471a-9c15-1592b917046e  11.5 MB  2026-11-25 14:13  idle    Nova Account Switcher\nShowing 1 of 93 conversations (use --limit 0 to show all).\n";
        let conv = parse_agy_conversations_list(conv_raw);
        assert_eq!(conv.count, 93);
        assert_eq!(conv.total_size, "75.4 MB");
        assert_eq!(conv.items.len(), 1);
        assert_eq!(conv.items[0].id, "7a40568a-9360-471a-9c15-1592b917046e");
        assert_eq!(conv.items[0].size, "11.5 MB");
        assert_eq!(conv.items[0].title, "Nova Account Switcher");

        let rc_stopped = parse_agy_remote_control_status(
            "Daemon status: not registered\nInstance name: not assigned yet; the daemon generates one on its first start.\n",
        );
        assert!(!rc_stopped.registered);
        assert!(!rc_stopped.running);
        assert_eq!(rc_stopped.instance_name, None);

        let rc_running = parse_agy_remote_control_status(
            "Daemon status: running (pid 1234)\nInstance name: ONGKUNG-LAPTOP\n",
        );
        assert!(rc_running.registered);
        assert!(rc_running.running);
        assert_eq!(rc_running.instance_name.as_deref(), Some("ONGKUNG-LAPTOP"));
    }

    #[test]
    fn parses_agy_plugin_list_json() {
        let sample = r#"[
            {
                "name": "canva",
                "enabled": true,
                "version": "1.0.0",
                "source": "antigravity-plugins-partners",
                "skills": ["canva-edit-design"],
                "mcpServers": ["canva"]
            }
        ]"#;
        let plugins = parse_agy_plugins_json(sample);
        assert_eq!(plugins.len(), 1);
        assert_eq!(plugins[0].name, "canva");
        assert!(plugins[0].enabled);
        assert_eq!(plugins[0].skills, vec!["canva-edit-design"]);
        assert_eq!(plugins[0].mcp_servers, vec!["canva"]);
    }

    #[test]
    fn extracts_google_oauth_url_and_cleans_login_errors() {
        let raw = "Open this link in a browser to log in with Google: https://accounts.google.com/o/oauth2/auth?client_id=123&scope=email\nThen paste the authorization code, or the full URL of the page you land on, and press Enter: login cancelled: no authorization code was entered";
        let url = extract_google_auth_url(raw).expect("must extract google url");
        assert_eq!(
            url,
            "https://accounts.google.com/o/oauth2/auth?client_id=123&scope=email"
        );
        let err = sanitize_login_error(raw);
        assert_eq!(err, "login cancelled: no authorization code was entered");
        assert!(!err.contains("https://accounts.google.com/"));
    }

    #[test]
    fn extracts_optional_email_from_login_completion_output() {
        assert_eq!(
            extract_email_from_login_output("Signed in successfully as user.name+1@gmail.com.\n"),
            Some("user.name+1@gmail.com".to_string())
        );
        assert_eq!(
            extract_email_from_login_output("Open https://accounts.google.com/o/oauth2/auth"),
            None
        );
        assert_eq!(
            extract_email_from_login_output("Authentication complete."),
            None
        );
    }

    #[test]
    fn customization_crud_creates_reads_writes_deletes_nested_skills_agents_and_rules() {
        let tmp = env::temp_dir().join(format!("nova-agy-cust-{}", uuid::Uuid::new_v4()));
        fs::create_dir_all(tmp.join(".agents")).unwrap();
        let ws = tmp.to_string_lossy().to_string();

        // Slugify checks
        assert_eq!(
            slugify_kebab_name("  Deploy Check_v2 ").unwrap(),
            "deploy-check-v2"
        );
        assert!(slugify_kebab_name("---").is_err());

        // Create nested workspace skill inside already-existing `.agents` dir (Windows \\?\ bug guard)
        let skill_path = create_agy_skill(
            "workspace",
            Some(&ws),
            "Deploy Check",
            "Run \"safe\" deploy",
            "# Steps\n1. Check\n",
        )
        .unwrap();
        assert!(Path::new(&skill_path).is_file());
        let skill_body = read_customization_file(&skill_path, Some(&ws)).unwrap();
        assert!(skill_body.contains("name: deploy-check"));

        // Duplicate creation fails cleanly
        assert!(create_agy_skill("workspace", Some(&ws), "Deploy Check", "Dup", "").is_err());

        // Write update & read back
        let updated_skill = format!("{skill_body}\n2. Verify\n");
        write_customization_file(&skill_path, &updated_skill, Some(&ws)).unwrap();
        assert!(read_customization_file(&skill_path, Some(&ws))
            .unwrap()
            .contains("2. Verify"));

        // Delete skill cleans empty parent directory
        let skill_parent = Path::new(&skill_path).parent().unwrap().to_path_buf();
        delete_customization_file(&skill_path, Some(&ws)).unwrap();
        assert!(!Path::new(&skill_path).exists());
        assert!(!skill_parent.exists());

        // Custom workspace agent create -> list -> delete
        let agent_path = create_agy_custom_agent(
            "workspace",
            Some(&ws),
            "Security Reviewer",
            "",
            "Review diffs carefully.",
        )
        .unwrap();
        let listed_agents = list_agy_custom_agents(Some(&tmp), &[]);
        assert!(listed_agents
            .iter()
            .any(|a| a.name == "security-reviewer" && a.scope == "workspace" && a.editable));
        delete_customization_file(&agent_path, Some(&ws)).unwrap();

        // Workspace rules listing + create/delete
        let ws_agents_md = tmp.join("AGENTS.md");
        write_customization_file(
            &ws_agents_md.to_string_lossy(),
            "# Workspace rules\nLine 2\n",
            Some(&ws),
        )
        .unwrap();
        let rules = list_agy_rule_files(Some(&tmp));
        let ws_rule_entry = rules.iter().find(|r| r.id == "ws:AGENTS.md").unwrap();
        assert!(ws_rule_entry.exists);
        assert_eq!(ws_rule_entry.line_count, 2);

        // Path containment guards: null byte, traversal, outside path, readonly plugin write refusal
        assert!(validate_customization_path("bad\0path.md", Some(&ws), false).is_err());
        assert!(validate_customization_path(
            &format!("{}\\.agents\\..\\x.md", tmp.display()),
            Some(&ws),
            false
        )
        .is_err());
        let readonly_plugin = gemini_root_dir()
            .join("config")
            .join("plugins")
            .join("fake")
            .join("SKILL.md");
        assert!(
            validate_customization_path(&readonly_plugin.to_string_lossy(), Some(&ws), false)
                .is_err()
        );

        let _ = fs::remove_dir_all(&tmp);
    }

    #[test]
    fn settings_mutations_preserve_existing_keys_and_detect_orchestrator_changes() {
        let mut root: Map<String, Value> = serde_json::from_value(json!({
            "model": "Gemini 4 Neon (High)",
            "colorScheme": "adaptive",
            "orchestrator": { "customFlag": true }
        }))
        .unwrap();

        // Orchestrator changes return true on first write, false on identical repeat
        assert!(apply_orchestrator_to_settings_map(
            &mut root,
            Some("gemini-4-neon-xhigh"),
            Some("claude-sonnet-5-5-high")
        ));
        assert!(!apply_orchestrator_to_settings_map(
            &mut root,
            Some("gemini-4-neon-xhigh"),
            Some("claude-sonnet-5-5-high")
        ));
        assert!(!apply_orchestrator_to_settings_map(
            &mut root,
            Some("  "),
            None
        ));
        assert_eq!(root["orchestrator"]["planner"], "gemini-4-neon-xhigh");
        assert_eq!(root["orchestrator"]["executor"], "claude-sonnet-5-5-high");
        assert_eq!(root["orchestrator"]["customFlag"], true);
        assert_eq!(root["colorScheme"], "adaptive");

        // Permission rules add/dedup/remove & validation
        apply_permission_rule_to_settings_map(&mut root, "add", "allow", "command(git status)")
            .unwrap();
        apply_permission_rule_to_settings_map(&mut root, "add", "allow", "command(git status)")
            .unwrap();
        apply_permission_rule_to_settings_map(&mut root, "add", "deny", "command(rm -rf)").unwrap();
        assert_eq!(root["permissions"]["allow"], json!(["command(git status)"]));
        assert_eq!(root["permissions"]["deny"], json!(["command(rm -rf)"]));
        apply_permission_rule_to_settings_map(&mut root, "remove", "allow", "command(git status)")
            .unwrap();
        assert_eq!(root["permissions"]["allow"], json!([]));
        assert!(apply_permission_rule_to_settings_map(&mut root, "add", "invalid", "x").is_err());
        assert!(apply_permission_rule_to_settings_map(&mut root, "nope", "allow", "x").is_err());
        assert!(apply_permission_rule_to_settings_map(&mut root, "add", "allow", "   ").is_err());

        // Trusted workspace case-insensitive dedup + trailing slash trim + removal
        apply_trusted_workspace_to_settings_map(&mut root, "add", r"C:\Repo\One\").unwrap();
        apply_trusted_workspace_to_settings_map(&mut root, "add", r"c:\repo\one").unwrap();
        assert_eq!(root["trustedWorkspaces"], json!([r"C:\Repo\One"]));
        apply_trusted_workspace_to_settings_map(&mut root, "remove", r"C:\REPO\ONE/").unwrap();
        assert_eq!(root["trustedWorkspaces"], json!([]));
    }

    #[test]
    fn mcp_add_args_rejects_invalid_inputs_and_parses_desktop_app_policies() {
        assert!(build_agy_mcp_add_args("", "npx", &[], &[], &[]).is_err());
        assert!(build_agy_mcp_add_args("srv", "", &[], &[], &[]).is_err());
        assert!(build_agy_mcp_add_args("srv", "npx", &[], &["NO_EQUALS".into()], &[]).is_err());
        assert!(build_agy_mcp_add_args(
            "srv",
            "https://mcp.example.com",
            &[],
            &[],
            &["BadHeader".into()]
        )
        .is_err());

        let tmp = env::temp_dir().join(format!("nova-app-pol-{}", uuid::Uuid::new_v4()));
        let projects_dir = tmp.join("projects");
        fs::create_dir_all(&projects_dir).unwrap();
        fs::write(
            tmp.join("config.json"),
            serde_json::to_string_pretty(&json!({
                "userSettings": {
                    "permissionPreset": "AGENT_PERMISSION_PRESET_AUTO",
                    "autoExecutionPolicy": "AUTO",
                    "enableTerminalSandbox": true,
                    "nonWorkspaceFileAccessPolicy": "ASK",
                    "browserJsExecutionPolicy": "ALLOW_TRUSTED",
                    "remoteControlEnabled": true,
                    "globalPermissionGrants": {
                        "allow": ["command(git status)"],
                        "deny": ["command(sudo)"]
                    }
                }
            }))
            .unwrap(),
        )
        .unwrap();
        fs::write(
            projects_dir.join("p1.json"),
            serde_json::to_string_pretty(&json!({
                "id": "p1",
                "name": "NOVA",
                "projectResources": {
                    "resources": [
                        { "gitFolder": { "folderUri": "file:///c%3A/Users/ongch/Desktop/NOVA" } }
                    ]
                },
                "settings": {
                    "permissionPreset": "AGENT_PERMISSION_PRESET_TURBO",
                    "enableTerminalSandbox": false
                }
            }))
            .unwrap(),
        )
        .unwrap();

        let pol = read_agy_desktop_app_policies_from_dir(&tmp);
        assert_eq!(pol.permission_preset, "auto");
        assert_eq!(pol.enable_terminal_sandbox, Some(true));
        assert_eq!(pol.global_allow_grants, vec!["command(git status)"]);
        assert_eq!(pol.global_deny_grants, vec!["command(sudo)"]);
        assert_eq!(pol.projects.len(), 1);
        assert_eq!(pol.projects[0].name, "NOVA");
        assert_eq!(pol.projects[0].permission_preset.as_deref(), Some("turbo"));
        assert_eq!(pol.projects[0].sandbox_enabled, Some(false));
        assert!(pol.projects[0]
            .folder_path
            .as_deref()
            .unwrap()
            .to_ascii_lowercase()
            .ends_with("desktop\\nova"));

        let _ = fs::remove_dir_all(&tmp);
    }

    #[test]
    fn shared_permission_mutations_preserve_unrecognized_config_json_keys_and_handle_fresh_installs(
    ) {
        let mut rich = json!({
            "plugins": { "canva": { "enabled": true } },
            "sidecars": { "enabled": true },
            "customField": "keep-me",
            "userSettings": {
                "permissionPreset": "AGENT_PERMISSION_PRESET_TURBO",
                "voiceName": "Tari",
                "globalPermissionGrants": {
                    "allow": ["command(git status)"]
                }
            }
        })
        .as_object()
        .unwrap()
        .clone();

        apply_shared_permission_rule_to_config_map(&mut rich, "add", "allow", "command(npm test)")
            .unwrap();
        apply_shared_permission_rule_to_config_map(&mut rich, "add", "allow", "command(npm test)")
            .unwrap();
        apply_shared_permission_rule_to_config_map(&mut rich, "add", "ask", "write_file(src/)")
            .unwrap();
        assert_eq!(rich["plugins"]["canva"]["enabled"], true);
        assert_eq!(rich["sidecars"]["enabled"], true);
        assert_eq!(rich["customField"], "keep-me");
        assert_eq!(
            rich["userSettings"]["permissionPreset"],
            "AGENT_PERMISSION_PRESET_TURBO"
        );
        assert_eq!(rich["userSettings"]["voiceName"], "Tari");
        assert_eq!(
            rich["userSettings"]["globalPermissionGrants"]["allow"],
            json!(["command(git status)", "command(npm test)"])
        );
        assert_eq!(
            rich["userSettings"]["globalPermissionGrants"]["ask"],
            json!(["write_file(src/)"])
        );

        apply_shared_permission_rule_to_config_map(
            &mut rich,
            "remove",
            "allow",
            "command(git status)",
        )
        .unwrap();
        assert_eq!(
            rich["userSettings"]["globalPermissionGrants"]["allow"],
            json!(["command(npm test)"])
        );

        let mut fresh = Map::new();
        apply_shared_permission_rule_to_config_map(&mut fresh, "add", "deny", "command(rm -rf /)")
            .unwrap();
        assert_eq!(
            fresh["userSettings"]["globalPermissionGrants"]["deny"],
            json!(["command(rm -rf /)"])
        );
    }

    #[test]
    fn parses_rule_md_frontmatter_description_and_summary_and_skips_frontmatter_in_preview() {
        let with_desc =
            "---\ndescription: \"Workspace build & test rules\"\n---\n# Rules\nAlways run tests.";
        assert_eq!(
            parse_rule_md_frontmatter_summary(with_desc).as_deref(),
            Some("Workspace build & test rules")
        );
        assert_eq!(
            strip_leading_yaml_frontmatter(with_desc).trim(),
            "# Rules\nAlways run tests."
        );

        let with_multiline_summary =
            "---\nsummary: >-\n  Multi-line rule\n  guidance.\n---\nBody line";
        assert_eq!(
            parse_rule_md_frontmatter_summary(with_multiline_summary).as_deref(),
            Some("Multi-line rule guidance.")
        );
        assert_eq!(
            strip_leading_yaml_frontmatter(with_multiline_summary).trim(),
            "Body line"
        );

        let plain = "# Rules\nNo frontmatter here.";
        assert_eq!(parse_rule_md_frontmatter_summary(plain), None);
        assert_eq!(strip_leading_yaml_frontmatter(plain), plain);
    }

    #[test]
    fn discover_plugin_auth_providers_omits_secrets() {
        let tmp = env::temp_dir().join(format!("nova-plugin-auth-{}", uuid::Uuid::new_v4()));
        fs::create_dir_all(&tmp).unwrap();
        fs::write(
            tmp.join("auth.json"),
            serde_json::to_string_pretty(&json!({
                "providers": {
                    "google": {
                        "type": "oauth2",
                        "domains": ["gmail.googleapis.com"],
                        "clis": ["gmail"],
                        "oauth2": {
                            "clientId": "public-client-id",
                            "clientSecret": "SUPER_SECRET_DO_NOT_LEAK"
                        }
                    }
                }
            }))
            .unwrap(),
        )
        .unwrap();

        let providers = discover_plugin_auth_providers(&tmp.to_string_lossy());
        assert_eq!(providers.len(), 1);
        assert_eq!(providers[0].provider, "google");
        assert_eq!(providers[0].auth_type, "oauth2");
        assert_eq!(providers[0].clis, vec!["gmail"]);
        assert_eq!(providers[0].domains, vec!["gmail.googleapis.com"]);
        let serialized = serde_json::to_string(&providers).unwrap();
        assert!(!serialized.contains("SUPER_SECRET_DO_NOT_LEAK"));
        assert!(!serialized.contains("clientSecret"));

        let _ = fs::remove_dir_all(&tmp);
    }

    #[test]
    fn custom_models_and_tui_prefs_preserve_unknown_settings_keys() {
        let mut root: Map<String, Value> = serde_json::from_value(json!({
            "enableTelemetry": false,
            "unknownSetting": { "nested": 42 },
            "customModels": [
                {
                    "id": "gemini-api://gemini-2.5-pro",
                    "name": "Direct Pro",
                    "extraMeta": "keep"
                }
            ]
        }))
        .unwrap();

        apply_custom_model_to_settings_map(
            &mut root,
            &AgyCustomModelEntry {
                id: "gemini-api://gemini-2.5-pro".to_string(),
                name: Some("Direct Pro Updated".to_string()),
                url: Some("gemini-api://gemini-2.5-pro".to_string()),
                api_key_env: Some("GEMINI_API_KEY".to_string()),
                thinking_level: Some("xhigh".to_string()),
            },
        )
        .unwrap();
        apply_custom_model_to_settings_map(
            &mut root,
            &AgyCustomModelEntry {
                id: "local-qwen".to_string(),
                name: Some("Local Qwen".to_string()),
                url: Some("http://127.0.0.1:11434/v1".to_string()),
                api_key_env: None,
                thinking_level: Some("max".to_string()),
            },
        )
        .unwrap();

        assert_eq!(root["unknownSetting"]["nested"], 42);
        assert_eq!(root["enableTelemetry"], false);
        assert_eq!(root["customModels"].as_array().unwrap().len(), 2);
        assert_eq!(root["customModels"][0]["extraMeta"], "keep");
        assert_eq!(root["customModels"][0]["name"], "Direct Pro Updated");
        assert_eq!(root["customModels"][0]["thinkingLevel"], "xhigh");

        remove_custom_model_from_settings_map(&mut root, "local-qwen").unwrap();
        assert_eq!(root["customModels"].as_array().unwrap().len(), 1);

        apply_tui_prefs_to_settings_map(&mut root, Some("adaptive"), Some("vim")).unwrap();
        assert_eq!(root["colorScheme"], "adaptive");
        assert_eq!(root["editorMode"], "vim");
        assert!(apply_tui_prefs_to_settings_map(&mut root, Some("neon"), None).is_err());
        assert!(apply_tui_prefs_to_settings_map(&mut root, None, Some("emacs")).is_err());
    }

    #[test]
    fn desktop_policy_patch_preserves_unknown_config_keys() {
        let mut root: Map<String, Value> = serde_json::from_value(json!({
            "plugins": { "gmail": { "installedFrom": { "version": "0.0.7" } } },
            "sidecars": { "swarm/swarm_board": { "projectId": "p-1", "schemaVersion": 1 } },
            "userSettings": {
                "voiceName": "Tari",
                "customThemeSeedsDark": { "accent": "#fff" },
                "permissionPreset": "AGENT_PERMISSION_PRESET_TURBO"
            }
        }))
        .unwrap();

        let patch = AgyDesktopPolicyPatch {
            permission_preset: Some("auto".to_string()),
            auto_execution_policy: Some("EAGER".to_string()),
            enable_terminal_sandbox: Some(true),
            non_workspace_file_access_policy: Some("ASK".to_string()),
            browser_js_execution_policy: Some("DISABLED".to_string()),
            remote_control_enabled: Some(false),
        };
        apply_desktop_policy_patch_to_config_map(&mut root, &patch).unwrap();

        assert_eq!(
            root["plugins"]["gmail"]["installedFrom"]["version"],
            "0.0.7"
        );
        assert_eq!(root["sidecars"]["swarm/swarm_board"]["projectId"], "p-1");
        assert_eq!(root["userSettings"]["voiceName"], "Tari");
        assert_eq!(
            root["userSettings"]["customThemeSeedsDark"]["accent"],
            "#fff"
        );
        assert_eq!(
            root["userSettings"]["permissionPreset"],
            "AGENT_PERMISSION_PRESET_AUTO"
        );
        assert_eq!(
            root["userSettings"]["autoExecutionPolicy"],
            "CASCADE_COMMANDS_AUTO_EXECUTION_EAGER"
        );
        assert_eq!(root["userSettings"]["enableTerminalSandbox"], true);
        assert_eq!(
            root["userSettings"]["nonWorkspaceFileAccessPolicy"],
            "AGENT_SETTING_POLICY_ASK"
        );
        assert_eq!(
            root["userSettings"]["browserJsExecutionPolicy"],
            "BROWSER_JS_EXECUTION_POLICY_DISABLED"
        );
        assert_eq!(root["userSettings"]["remoteControlEnabled"], false);

        let bad = AgyDesktopPolicyPatch {
            permission_preset: Some("bogus".to_string()),
            ..Default::default()
        };
        assert!(apply_desktop_policy_patch_to_config_map(&mut root, &bad).is_err());
    }

    #[test]
    fn core_json_configs_validate_json_and_block_delete() {
        let settings = agy_cli_settings_path();
        let config = agy_shared_config_path();
        let hooks = crate::agy_hooks::antigravity_hooks_json_path();
        let mcp = agy_mcp_config_path();

        for p in [&settings, &config, &hooks, &mcp] {
            let s = p.to_string_lossy().to_string();
            assert!(validate_customization_path(&s, None, false).is_ok());
            assert!(delete_customization_file(&s, None).is_err());
        }

        // Write validation rejects malformed JSON or array root without mutating real files
        let settings_str = settings.to_string_lossy().to_string();
        assert!(write_customization_file(&settings_str, "{ bad json", None).is_err());
        assert!(write_customization_file(&settings_str, "[1, 2, 3]", None).is_err());
    }

    #[test]
    fn mic_serve_addr_requires_loopback() {
        assert_eq!(validate_mic_serve_addr("").unwrap(), "127.0.0.1:4713");
        assert_eq!(
            validate_mic_serve_addr("localhost:4999").unwrap(),
            "localhost:4999"
        );
        assert!(validate_mic_serve_addr("0.0.0.0:4713").is_err());
        assert!(validate_mic_serve_addr("192.168.1.5:4713").is_err());
        assert!(validate_mic_serve_addr("127.0.0.1:80").is_err());
        assert!(validate_mic_serve_addr("127.0.0.1").is_err());
    }

    #[test]
    fn validate_agy_conversation_id_and_delete_guard() {
        assert_eq!(
            validate_agy_conversation_id(" 7a40568a-9360-471a-9c15-1592b917046e ").unwrap(),
            "7a40568a-9360-471a-9c15-1592b917046e"
        );
        for bad in [
            "",
            "abc",
            "--yes",
            "--older-than",
            "../foo",
            "a/b",
            "id with spaces",
        ] {
            assert!(
                validate_agy_conversation_id(bad).is_err(),
                "expected invalid id rejection for {bad:?}"
            );
        }
    }
}
