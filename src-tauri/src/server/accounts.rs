use super::*;

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct AgentUsageReq {
    pub(super) provider: AgentProvider,
    #[serde(default)]
    pub(super) force: bool,
    #[serde(default)]
    pub(super) background: bool,
}

pub(super) async fn api_refresh_agent_usage(
    State(core): State<AppCore>,
    Json(req): Json<AgentUsageReq>,
) -> impl IntoResponse {
    if req.provider == AgentProvider::Agy {
        if req.background && crate::agents::agy::is_agy_auth_paused() {
            return err_response(StatusCode::BAD_GATEWAY, "Antigravity sign-in required — sign in under Settings → Agents → Antigravity.");
        }
        if !req.background && req.force {
            crate::agents::agy::clear_agy_auth_required();
        }
    } else if req.provider == AgentProvider::ClaudeCli {
        if req.background && crate::agents::claude_cli::is_auth_paused() {
            return err_response(StatusCode::BAD_GATEWAY, "Claude Code sign-in required — sign in under Settings → Agents → Claude Code.");
        }
        if !req.background && req.force {
            crate::agents::claude_cli::clear_auth_pause();
        }
    }
    let account_home = if matches!(req.provider, AgentProvider::CodexCli | AgentProvider::ClaudeCli) {
        let settings = core.inner.lock().unwrap().settings.clone();
        crate::agents::resolve_active_account_home(req.provider, &settings)
    } else {
        None
    };
    match crate::agents::read_usage_for_home_cached(req.provider, account_home, req.force).await {
        Ok(usage) => {
            let updated_at = usage.updated_at.clone();
            (
                StatusCode::OK,
                Json(json!({ "ok": true, "usage": usage, "updatedAt": updated_at })),
            )
        }
        Err(error) => err_response(StatusCode::BAD_GATEWAY, error),
    }
}

pub(super) async fn api_agent_accounts_usage(
    State(core): State<AppCore>,
    Json(req): Json<AgentUsageReq>,
) -> impl IntoResponse {
    let settings = core.inner.lock().unwrap().settings.clone();
    match req.provider {
        AgentProvider::CodexCli => {
            let entries =
                crate::agents::codex_cli::read_all_codex_accounts_usage(&settings, req.force).await;
            let mut changed = false;
            {
                let mut guard = core.inner.lock().unwrap();
                if let Some(cfg) = guard.settings.agent_configs.get_mut("codex_cli") {
                    for entry in &entries {
                        if entry.is_default {
                            continue;
                        }
                        if let Some(prof) = cfg.accounts.iter_mut().find(|p| p.id == entry.id) {
                            if entry.email.is_some() && prof.email != entry.email {
                                prof.email = entry.email.clone();
                                changed = true;
                            }
                            if entry.plan_type.is_some() && prof.plan_type != entry.plan_type {
                                prof.plan_type = entry.plan_type.clone();
                                changed = true;
                            }
                            if entry.workspace_name.is_some()
                                && prof.workspace_name != entry.workspace_name
                            {
                                prof.workspace_name = entry.workspace_name.clone();
                                changed = true;
                            }
                        }
                    }
                }
            }
            if let Some(active) = entries.iter().find(|e| e.is_active) {
                crate::agents::codex_cli::set_cached_account_tier(active.plan_type.clone());
            }
            if changed {
                core.persist();
                core.broadcast_snapshot(None);
            }
            (
                StatusCode::OK,
                Json(json!({
                    "ok": true,
                    "supportsMultiAccount": true,
                    "usageAvailable": true,
                    "accounts": entries,
                })),
            )
        }
        AgentProvider::ClaudeCli => {
            let entries = crate::agents::claude_cli::read_all_claude_accounts_status(&settings).await;
            let mut changed = false;
            {
                let mut guard = core.inner.lock().unwrap();
                if let Some(cfg) = guard.settings.agent_configs.get_mut("claude_cli") {
                    for entry in &entries {
                        if entry.is_default {
                            continue;
                        }
                        if let Some(prof) = cfg.accounts.iter_mut().find(|p| p.id == entry.id) {
                            if entry.email.is_some() && prof.email != entry.email {
                                prof.email = entry.email.clone();
                                changed = true;
                            }
                            if entry.plan_type.is_some() && prof.plan_type != entry.plan_type {
                                prof.plan_type = entry.plan_type.clone();
                                changed = true;
                            }
                            if entry.workspace_name.is_some()
                                && prof.workspace_name != entry.workspace_name
                            {
                                prof.workspace_name = entry.workspace_name.clone();
                                changed = true;
                            }
                        }
                    }
                }
            }
            if changed {
                core.persist();
                core.broadcast_snapshot(None);
            }
            (
                StatusCode::OK,
                Json(json!({
                    "ok": true,
                    "supportsMultiAccount": true,
                    "usageAvailable": false,
                    "accounts": entries,
                })),
            )
        }
        AgentProvider::Agy => {
            if req.force {
                crate::agents::clear_usage_cache(AgentProvider::Agy);
                crate::agy_admin::clear_cached_account_tier();
            }
            let usage_res = crate::agents::read_usage_cached(AgentProvider::Agy, req.force).await;
            let (usage, error, updated_at) = match usage_res {
                Ok(snap) => {
                    let ts = snap.updated_at.clone();
                    (Some(snap), None, ts)
                }
                Err(error) => (None, Some(error), chrono::Utc::now().to_rfc3339()),
            };
            let entry = AgentAccountUsageEntry {
                id: "default".to_string(),
                label: "Antigravity account".to_string(),
                is_default: true,
                is_active: true,
                signed_in: usage.is_some() || crate::agy_admin::cached_account_tier().is_some(),
                email: None,
                plan_type: crate::agy_admin::cached_account_tier(),
                workspace_name: None,
                usage,
                error,
                updated_at,
            };
            (
                StatusCode::OK,
                Json(json!({
                    "ok": true,
                    "supportsMultiAccount": false,
                    "usageAvailable": true,
                    "accounts": [entry],
                })),
            )
        }
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct AgentAccountAddReq {
    pub(super) provider: AgentProvider,
    pub(super) label: String,
}

pub(super) async fn api_agent_account_add(
    State(core): State<AppCore>,
    Json(req): Json<AgentAccountAddReq>,
) -> impl IntoResponse {
    if !matches!(
        req.provider,
        AgentProvider::CodexCli | AgentProvider::ClaudeCli
    ) {
        return err_response(StatusCode::BAD_REQUEST, "Multiple isolated profiles are supported for Codex CLI and Claude Code.");
    }
    let clean_label = req.label.trim().to_string();
    if clean_label.is_empty() || clean_label.len() > 60 {
        return err_response(StatusCode::BAD_REQUEST, "Account label must be between 1 and 60 characters.");
    }
    let key = req.provider.id();
    let existing = {
        let g = core.inner.lock().unwrap();
        g.settings
            .agent_configs
            .get(key)
            .map(|c| c.accounts.clone())
            .unwrap_or_default()
    };
    let id = crate::agents::codex_cli::slugify_profile_id(&clean_label, &existing);
    let profile = match req.provider {
        AgentProvider::CodexCli => match crate::agents::codex_cli::ensure_codex_profile_dir(&id) {
            Ok(dir) => AgentAccountProfile {
                id: id.clone(),
                label: clean_label,
                codex_home: Some(dir.to_string_lossy().to_string()),
                claude_config_dir: None,
                email: None,
                plan_type: None,
                workspace_name: None,
            },
            Err(error) => {
                return err_response(StatusCode::BAD_REQUEST, error);
            }
        },
        AgentProvider::ClaudeCli => match crate::agents::claude_cli::ensure_claude_profile_dir(&id) {
            Ok(dir) => AgentAccountProfile {
                id: id.clone(),
                label: clean_label,
                codex_home: None,
                claude_config_dir: Some(dir.to_string_lossy().to_string()),
                email: None,
                plan_type: None,
                workspace_name: None,
            },
            Err(error) => {
                return err_response(StatusCode::BAD_REQUEST, error);
            }
        },
        AgentProvider::Agy => unreachable!(),
    };

    {
        let mut guard = core.inner.lock().unwrap();
        let cfg = guard.settings.agent_configs.entry(key.to_string()).or_default();
        cfg.accounts.push(profile.clone());
        cfg.active_account_id = Some(id);
    }
    match req.provider {
        AgentProvider::CodexCli => {
            crate::agents::codex_cli::clear_accounts_usage_cache();
            crate::agents::clear_usage_cache(AgentProvider::CodexCli);
        }
        AgentProvider::ClaudeCli => {
            crate::agents::claude_cli::clear_auth_pause();
            crate::agents::clear_usage_cache(AgentProvider::ClaudeCli);
        }
        AgentProvider::Agy => {}
    }
    core.persist();
    core.broadcast_snapshot(None);
    (
        StatusCode::OK,
        Json(json!({ "ok": true, "profile": profile })),
    )
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct AgentAccountSelectReq {
    pub(super) provider: AgentProvider,
    pub(super) account_id: String,
}

pub(super) async fn api_agent_account_select(
    State(core): State<AppCore>,
    Json(req): Json<AgentAccountSelectReq>,
) -> impl IntoResponse {
    if !matches!(
        req.provider,
        AgentProvider::CodexCli | AgentProvider::ClaudeCli
    ) {
        return err_response(StatusCode::BAD_REQUEST, "Account switching is supported for Codex CLI and Claude Code.");
    }
    let clean_id = req.account_id.trim();
    let key = req.provider.id();
    {
        let mut guard = core.inner.lock().unwrap();
        let cfg = guard.settings.agent_configs.entry(key.to_string()).or_default();
        if clean_id.is_empty() || clean_id == "default" {
            cfg.active_account_id = None;
        } else if cfg.accounts.iter().any(|p| p.id == clean_id) {
            cfg.active_account_id = Some(clean_id.to_string());
        } else {
            return err_response(StatusCode::NOT_FOUND, "Account profile not found.");
        }
    }
    match req.provider {
        AgentProvider::CodexCli => {
            crate::agents::codex_cli::clear_accounts_usage_cache();
            crate::agents::clear_usage_cache(AgentProvider::CodexCli);
        }
        AgentProvider::ClaudeCli => {
            crate::agents::claude_cli::clear_auth_pause();
            crate::agents::clear_usage_cache(AgentProvider::ClaudeCli);
        }
        AgentProvider::Agy => {}
    }
    core.persist();
    core.broadcast_snapshot(None);
    (StatusCode::OK, Json(json!({ "ok": true })))
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct AgentAccountRenameReq {
    pub(super) provider: AgentProvider,
    pub(super) account_id: String,
    pub(super) label: String,
}

pub(super) async fn api_agent_account_rename(
    State(core): State<AppCore>,
    Json(req): Json<AgentAccountRenameReq>,
) -> impl IntoResponse {
    if !matches!(
        req.provider,
        AgentProvider::CodexCli | AgentProvider::ClaudeCli
    ) {
        return err_response(StatusCode::BAD_REQUEST, "Profile renaming is supported for Codex CLI and Claude Code.");
    }
    let clean_label = req
        .label
        .split_whitespace()
        .collect::<Vec<_>>()
        .join(" ");
    if clean_label.is_empty() || clean_label.chars().count() > 60 {
        return err_response(StatusCode::BAD_REQUEST, "Enter a profile label between 1 and 60 characters.");
    }
    let clean_id = req.account_id.trim();
    let resolved_id = if clean_id.is_empty() || clean_id == "default" {
        "default".to_string()
    } else {
        clean_id.to_string()
    };
    let key = req.provider.id();
    {
        let mut guard = core.inner.lock().unwrap();
        let cfg = guard
            .settings
            .agent_configs
            .entry(key.to_string())
            .or_default();
        if resolved_id == "default" {
            cfg.default_account_label = if clean_label == "Default" {
                None
            } else {
                Some(clean_label.clone())
            };
        } else if let Some(profile) = cfg.accounts.iter_mut().find(|p| p.id == resolved_id) {
            profile.label = clean_label.clone();
        } else {
            return err_response(StatusCode::NOT_FOUND, "Account profile not found.");
        }
    }
    if req.provider == AgentProvider::CodexCli {
        crate::agents::codex_cli::clear_accounts_usage_cache();
    }
    core.persist();
    core.broadcast_snapshot(None);
    (
        StatusCode::OK,
        Json(json!({
            "ok": true,
            "accountId": resolved_id,
            "label": clean_label,
        })),
    )
}

pub(super) async fn api_agent_account_remove(
    State(core): State<AppCore>,
    Json(req): Json<AgentAccountSelectReq>,
) -> impl IntoResponse {
    if !matches!(
        req.provider,
        AgentProvider::CodexCli | AgentProvider::ClaudeCli
    ) {
        return err_response(StatusCode::BAD_REQUEST, "Profile removal is supported for Codex CLI and Claude Code.");
    }
    let clean_id = req.account_id.trim();
    if clean_id.is_empty() || clean_id == "default" {
        return err_response(StatusCode::BAD_REQUEST, "Cannot remove the Default NOVA profile.");
    }
    let key = req.provider.id();
    let existed = {
        let mut guard = core.inner.lock().unwrap();
        let cfg = guard.settings.agent_configs.entry(key.to_string()).or_default();
        let before = cfg.accounts.len();
        cfg.accounts.retain(|p| p.id != clean_id);
        if cfg.active_account_id.as_deref() == Some(clean_id) {
            cfg.active_account_id = None;
        }
        cfg.accounts.len() < before
    };
    if !existed {
        return err_response(StatusCode::NOT_FOUND, "Account profile not found.");
    }
    let dir_res = match req.provider {
        AgentProvider::CodexCli => crate::agents::codex_cli::remove_codex_profile_dir(clean_id),
        AgentProvider::ClaudeCli => crate::agents::claude_cli::remove_claude_profile_dir(clean_id),
        AgentProvider::Agy => Ok(()),
    };
    if let Err(error) = dir_res {
        return err_response(StatusCode::BAD_REQUEST, error);
    }
    match req.provider {
        AgentProvider::CodexCli => {
            crate::agents::codex_cli::clear_accounts_usage_cache();
            crate::agents::clear_usage_cache(AgentProvider::CodexCli);
        }
        AgentProvider::ClaudeCli => {
            crate::agents::claude_cli::clear_auth_pause();
            crate::agents::clear_usage_cache(AgentProvider::ClaudeCli);
        }
        AgentProvider::Agy => {}
    }
    core.persist();
    core.broadcast_snapshot(None);
    (StatusCode::OK, Json(json!({ "ok": true })))
}

pub(super) async fn api_agent_account_status(
    State(core): State<AppCore>,
    Json(req): Json<AgentUsageReq>,
) -> impl IntoResponse {
    let settings = core.inner.lock().unwrap().settings.clone();
    let (entry, usage_available) = match req.provider {
        AgentProvider::CodexCli => {
            let probe = match crate::agents::resolve_active_account_home(AgentProvider::CodexCli, &settings) {
                Some(home) => crate::agents::codex_cli::probe_codex_account_and_usage(Some(home)).await,
                None => crate::agents::codex_cli::CodexAccountProbe {
                    signed_in: false,
                    email: None,
                    plan_type: None,
                    workspace_name: None,
                    usage: None,
                    error: Some("Could not create NOVA's Codex account directory.".to_string()),
                    updated_at: chrono::Utc::now().to_rfc3339(),
                },
            };
            crate::agents::codex_cli::set_cached_account_tier(probe.plan_type.clone());
            let entry = AgentAccountUsageEntry {
                id: "default".to_string(), label: "Codex account".to_string(),
                is_default: true, is_active: true, signed_in: probe.signed_in,
                email: probe.email, plan_type: probe.plan_type,
                workspace_name: probe.workspace_name, usage: probe.usage,
                error: probe.error, updated_at: probe.updated_at,
            };
            (entry, true)
        }
        AgentProvider::ClaudeCli => {
            let signed_in = crate::agents::claude_cli::resolve_cli_path()
                .zip(crate::agents::resolve_active_account_home(AgentProvider::ClaudeCli, &settings))
                .is_some_and(|(cli, home)| crate::agents::claude_cli::probe_signed_in_at(&cli, Some(&home)));
            let entry = AgentAccountUsageEntry {
                id: "default".to_string(), label: "Claude Code account".to_string(),
                is_default: true, is_active: true, signed_in, email: None,
                plan_type: None, workspace_name: None, usage: None, error: None,
                updated_at: chrono::Utc::now().to_rfc3339(),
            };
            (entry, false)
        }
        AgentProvider::Agy => {
            if req.force {
                crate::agents::clear_usage_cache(AgentProvider::Agy);
                crate::agy_admin::clear_cached_account_tier();
            }
            let usage_res = crate::agents::read_usage_cached(AgentProvider::Agy, req.force).await;
            let (usage, error, updated_at) = match usage_res {
                Ok(snap) => { let ts = snap.updated_at.clone(); (Some(snap), None, ts) }
                Err(error) => (None, Some(error), chrono::Utc::now().to_rfc3339()),
            };
            let entry = AgentAccountUsageEntry {
                id: "default".to_string(), label: "Antigravity account".to_string(),
                is_default: true, is_active: true,
                signed_in: usage.is_some() || crate::agy_admin::cached_account_tier().is_some(),
                email: None, plan_type: crate::agy_admin::cached_account_tier(),
                workspace_name: None, usage, error, updated_at,
            };
            (entry, true)
        }
    };
    (
        StatusCode::OK,
        Json(json!({ "ok": true, "usageAvailable": usage_available, "account": entry })),
    )
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct AgentAccountLoginReq {
    pub(super) provider: AgentProvider,
    #[serde(default)]
    pub(super) account_id: Option<String>,
}

pub(super) async fn api_agent_account_logout(
    State(core): State<AppCore>,
    Json(req): Json<AgentAccountLoginReq>,
) -> impl IntoResponse {
    let settings = core.inner.lock().unwrap().settings.clone();
    let requested_id = req
        .account_id
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty());
    let res = match req.provider {
        AgentProvider::CodexCli => {
            let home = match requested_id {
                Some(id) => crate::agents::codex_cli::resolve_codex_profile_home(&settings, Some(id)),
                None => crate::agents::resolve_active_account_home(AgentProvider::CodexCli, &settings),
            };
            let Some(home) = home else {
                return err_response(StatusCode::BAD_REQUEST, "Could not find the Codex account profile directory.");
            };
            tokio::task::spawn_blocking(move || {
                crate::agents::codex_cli::logout_codex_profile(Some(&home))
            })
            .await
        }
        AgentProvider::ClaudeCli => {
            let config_dir = match requested_id {
                Some(id) => {
                    crate::agents::claude_cli::resolve_claude_profile_config_dir(&settings, Some(id))
                }
                None => crate::agents::resolve_active_account_home(AgentProvider::ClaudeCli, &settings),
            };
            let Some(config_dir) = config_dir else {
                return err_response(StatusCode::BAD_REQUEST, "Could not find the Claude account profile directory.");
            };
            tokio::task::spawn_blocking(move || {
                crate::agents::claude_cli::logout_claude_profile(Some(&config_dir))
            })
            .await
        }
        AgentProvider::Agy => {
            return err_response(StatusCode::BAD_REQUEST, "Sign out from Antigravity CLI using /logout, then sign in again.");
        }
    };
    match res {
        Ok(Ok(())) => (StatusCode::OK, Json(json!({ "ok": true }))),
        Ok(Err(error)) => err_response(StatusCode::BAD_REQUEST, error),
        Err(error) => err_response(StatusCode::INTERNAL_SERVER_ERROR, format!("Sign-out task failed: {error}")),
    }
}

pub(super) async fn api_agent_account_login_start(
    State(core): State<AppCore>,
    Json(req): Json<AgentAccountLoginReq>,
) -> impl IntoResponse {
    let settings = core.inner.lock().unwrap().settings.clone();
    let requested_id = req
        .account_id
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty());
    match req.provider {
        AgentProvider::ClaudeCli => {
            let account_id = requested_id
                .or_else(|| {
                    settings
                        .agent_configs
                        .get("claude_cli")
                        .and_then(|config| config.active_account_id.as_deref())
                        .filter(|id| !id.trim().is_empty())
                })
                .unwrap_or("default")
                .to_string();
            let config_dir = if let Some(id) = requested_id {
                crate::agents::claude_cli::resolve_claude_profile_config_dir(&settings, Some(id))
            } else {
                crate::agents::resolve_active_account_home(AgentProvider::ClaudeCli, &settings)
                    .or_else(crate::agents::claude_cli::default_claude_config_dir)
            };
            let Some(config_dir) = config_dir else {
                return err_response(StatusCode::BAD_REQUEST, "Could not resolve the target Claude account profile directory.");
            };
            match crate::agents::claude_cli::start_claude_profile_login(account_id, config_dir)
                .await
            {
                Ok(status) => (StatusCode::OK, Json(json!({ "ok": true, "status": status }))),
                Err(error) => err_response(StatusCode::BAD_REQUEST, error),
            }
        }
        AgentProvider::CodexCli => {
            let account_id = requested_id
                .or_else(|| {
                    settings
                        .agent_configs
                        .get("codex_cli")
                        .and_then(|config| config.active_account_id.as_deref())
                        .filter(|id| !id.trim().is_empty())
                })
                .unwrap_or("default")
                .to_string();
            let codex_home = if let Some(id) = requested_id {
                crate::agents::codex_cli::resolve_codex_profile_home(&settings, Some(id))
            } else {
                crate::agents::resolve_active_account_home(AgentProvider::CodexCli, &settings)
                    .or_else(crate::agents::codex_cli::default_codex_home)
            };
            if codex_home.is_none() {
                return err_response(StatusCode::BAD_REQUEST, "Could not resolve the target Codex account profile directory.");
            }
            match crate::agents::codex_cli::start_codex_profile_login(account_id, codex_home).await {
                Ok(status) => (StatusCode::OK, Json(json!({ "ok": true, "status": status }))),
                Err(error) => err_response(StatusCode::BAD_REQUEST, error),
            }
        }
        AgentProvider::Agy => err_response(StatusCode::BAD_REQUEST, "Antigravity sign-in is managed by the Antigravity CLI."),
    }
}

#[derive(Deserialize, Default)]
#[serde(rename_all = "camelCase")]
pub(super) struct AgentAccountLoginStatusQuery {
    pub(super) provider: Option<AgentProvider>,
}

pub(super) async fn api_agent_account_login_status(
    Query(query): Query<AgentAccountLoginStatusQuery>,
) -> impl IntoResponse {
    let status = match query.provider.unwrap_or(AgentProvider::CodexCli) {
        AgentProvider::ClaudeCli => crate::agents::claude_cli::get_claude_login_status(),
        _ => crate::agents::codex_cli::get_codex_login_status(),
    };
    (
        StatusCode::OK,
        Json(json!({ "ok": true, "status": status })),
    )
}

#[derive(Deserialize, Default)]
#[serde(rename_all = "camelCase")]
pub(super) struct AgentAccountLoginCancelReq {
    pub(super) provider: Option<AgentProvider>,
}

pub(super) async fn api_agent_account_login_cancel(
    Json(req): Json<AgentAccountLoginCancelReq>,
) -> impl IntoResponse {
    let cancelled = match req.provider.unwrap_or(AgentProvider::CodexCli) {
        AgentProvider::ClaudeCli => crate::agents::claude_cli::cancel_claude_profile_login(),
        _ => crate::agents::codex_cli::cancel_codex_profile_login(),
    };
    (
        StatusCode::OK,
        Json(json!({ "ok": true, "cancelled": cancelled })),
    )
}
