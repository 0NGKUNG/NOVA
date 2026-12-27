use super::*;

pub(super) const EFFORT_ORDER: [&str; 5] = ["low", "medium", "high", "xhigh", "max"];

pub const ORCHESTRATOR_MODEL_ID: &str = "gemini-pro-orchestrator";

pub(super) const ORCHESTRATOR_PLANNER_ORDER: [&str; 4] = [
    "gemini-4-neon",
    "gemini-4-carbon",
    "gemini-4-argon",
    "claude-opus-5-5",
];

pub(super) const ORCHESTRATOR_EXECUTOR_ORDER: [&str; 4] = [
    "gemini-helium",
    "gemini-4-hydrogen",
    "gemini-4-neon",
    "claude-sonnet-5-5",
];

pub fn is_orchestrator_model_id(id: &str) -> bool {
    matches!(
        id.trim().to_ascii_lowercase().as_str(),
        "gemini-pro-orchestrator"
            | "gemini-pro-orchestrator-neon"
            | "gemini-pro-orchestrator-argon"
            | "orchestrator"
    )
}

pub(super) fn build_orchestrator_roles(
    order: &[&str],
    base_models: &[AgentModelOption],
) -> Vec<AgentOrchestratorRoleOption> {
    let mut roles = Vec::new();
    for base_id in order {
        if let Some(m) = base_models.iter().find(|m| m.id == *base_id) {
            let preferred_default = if m.supported_efforts.iter().any(|e| e == "high") {
                Some("high".to_string())
            } else {
                m.default_effort
                    .clone()
                    .or_else(|| m.supported_efforts.first().cloned())
            };
            roles.push(AgentOrchestratorRoleOption {
                id: m.id.clone(),
                name: m.name.clone(),
                supported_efforts: m.supported_efforts.clone(),
                default_effort: preferred_default,
            });
        }
    }
    roles
}

pub fn build_orchestrator_config(
    base_models: &[AgentModelOption],
    cli_planner: Option<String>,
    cli_executor: Option<String>,
) -> AgentOrchestratorConfig {
    let planners = build_orchestrator_roles(&ORCHESTRATOR_PLANNER_ORDER, base_models);
    let executors = build_orchestrator_roles(&ORCHESTRATOR_EXECUTOR_ORDER, base_models);
    let default_planner = planners.first().map(|r| {
        if let Some(ref eff) = r.default_effort {
            format!("{}-{eff}", r.id)
        } else {
            r.id.clone()
        }
    });
    let default_executor = executors.first().map(|r| {
        if let Some(ref eff) = r.default_effort {
            format!("{}-{eff}", r.id)
        } else {
            r.id.clone()
        }
    });
    AgentOrchestratorConfig {
        planners,
        executors,
        default_planner,
        default_executor,
        cli_planner,
        cli_executor,
    }
}

/// Maps a selected Orchestrator Planner slug onto the corresponding concrete `agy` ACP/CLI wire model ID.
pub fn resolve_orchestrator_wire_model(
    planner_slug: Option<&str>,
    allowed_models: &[String],
) -> String {
    let has_allowed = |candidate: &str| -> bool {
        allowed_models.is_empty()
            || allowed_models
                .iter()
                .any(|m| m.eq_ignore_ascii_case(candidate))
    };

    if let Some(raw) = planner_slug.map(str::trim).filter(|s| !s.is_empty()) {
        let lower = raw.to_ascii_lowercase();
        if lower.starts_with("gemini-4-neon") && has_allowed("gemini-pro-orchestrator-neon") {
            return "gemini-pro-orchestrator-neon".to_string();
        }
        if lower.starts_with("gemini-4-carbon") && has_allowed("gemini-pro-orchestrator") {
            return "gemini-pro-orchestrator".to_string();
        }
        if lower.starts_with("gemini-4-argon") && has_allowed("gemini-pro-orchestrator-argon") {
            return "gemini-pro-orchestrator-argon".to_string();
        }
    }

    for fallback in [
        "gemini-pro-orchestrator-neon",
        "gemini-pro-orchestrator",
        "gemini-pro-orchestrator-argon",
    ] {
        if has_allowed(fallback) {
            return fallback.to_string();
        }
    }
    "gemini-pro-orchestrator-neon".to_string()
}

/// Returns true if an `agy` model slug already carries an explicit reasoning-effort suffix.
pub fn model_slug_has_effort_suffix(model: &str) -> bool {
    let lower = model.trim().to_ascii_lowercase();
    lower.ends_with("-low")
        || lower.ends_with("-medium")
        || lower.ends_with("-high")
        || lower.ends_with("-xhigh")
        || lower.ends_with("-max")
}

/// Test helper: resolves a `(model, effort)` pair without an orchestrator planner.
#[cfg(test)]
pub fn resolve_acp_model_and_effort(
    raw_model: Option<&str>,
    raw_effort: Option<&str>,
    config_options: &Value,
) -> (Option<String>, Option<String>) {
    resolve_acp_model_and_effort_with_orchestrator(raw_model, raw_effort, None, config_options)
}

/// Resolves a NOVA `(model, effort, orchestrator_planner)` into `(model_id, thought_level)`
/// validated against `agy.exe acp`'s live `configOptions`.
pub fn resolve_acp_model_and_effort_with_orchestrator(
    raw_model: Option<&str>,
    raw_effort: Option<&str>,
    planner_slug: Option<&str>,
    config_options: &Value,
) -> (Option<String>, Option<String>) {
    let clean_model = raw_model
        .map(str::trim)
        .filter(|m| !m.is_empty() && !m.eq_ignore_ascii_case("auto"));
    let clean_effort = raw_effort
        .map(str::trim)
        .filter(|e| !e.is_empty())
        .map(|e| e.to_ascii_lowercase());

    let Some(model_str) = clean_model else {
        return (None, clean_effort);
    };

    let allowed_models = crate::agents::acp::extract_config_allowed_values(config_options, "model");
    if is_orchestrator_model_id(model_str) {
        return (
            Some(resolve_orchestrator_wire_model(
                planner_slug,
                &allowed_models,
            )),
            None,
        );
    }

    if allowed_models
        .iter()
        .any(|m| m.eq_ignore_ascii_case(model_str))
    {
        let exact = allowed_models
            .into_iter()
            .find(|m| m.eq_ignore_ascii_case(model_str))
            .unwrap_or_else(|| model_str.to_string());
        return (Some(exact), clean_effort);
    }

    // Split legacy suffixed slug (e.g. `gemini-4-neon-high` -> `gemini-4-neon` + `high`)
    let lower = model_str.to_ascii_lowercase();
    for suffix in EFFORT_ORDER {
        let needle = format!("-{suffix}");
        if lower.ends_with(&needle) && model_str.len() > needle.len() {
            let base = &model_str[..model_str.len() - needle.len()];
            return (
                Some(base.to_string()),
                clean_effort.or_else(|| Some(suffix.to_string())),
            );
        }
    }

    (Some(model_str.to_string()), clean_effort)
}

pub(super) fn live_models_store() -> &'static RwLock<Option<Vec<AgentModelOption>>> {
    static LIVE_MODELS: OnceLock<RwLock<Option<Vec<AgentModelOption>>>> = OnceLock::new();
    LIVE_MODELS.get_or_init(|| RwLock::new(None))
}

pub(super) fn model_family_hint(base_id: &str) -> Option<&'static str> {
    match base_id {
        "gemini-4-carbon" => Some("Frontier coding default"),
        "gemini-4-neon" => Some("General reasoning"),
        "gemini-4-argon" => Some("Alternative reasoning tier"),
        "gemini-4-hydrogen" => Some("Architecture & deep debug"),
        "gemini-pro-orchestrator"
        | "gemini-pro-orchestrator-neon"
        | "gemini-pro-orchestrator-argon" => Some("Plan and route work"),
        "gemini-3.8-flash" => Some("Lowest latency"),
        "claude-opus-5-5" => Some("Anthropic Opus"),
        "claude-sonnet-5-5" => Some("Anthropic Sonnet"),
        "gpt-oss-120b" | "gpt-oss-120b-medium" => Some("Open-weights coding & chat"),
        _ => None,
    }
}

pub(super) fn split_slug_effort(slug: &str) -> Option<(&str, &'static str)> {
    let lower = slug.to_ascii_lowercase();
    for eff in EFFORT_ORDER {
        let suffix = format!("-{eff}");
        if lower.ends_with(&suffix) && slug.len() > suffix.len() {
            return Some((&slug[..slug.len() - suffix.len()], eff));
        }
    }
    None
}

pub(super) fn strip_display_effort_suffix(display_name: &str) -> String {
    let trimmed = display_name.trim();
    for suffix in ["(Low)", "(Medium)", "(High)", "(XHigh)", "(Max)"] {
        if let Some(stripped) = trimmed.strip_suffix(suffix) {
            let clean = stripped.trim();
            if !clean.is_empty() {
                return clean.to_string();
            }
        }
    }
    trimmed.to_string()
}

/// Parses tab-separated output from `agy.exe models` into grouped `AgentModelOption` entries.
pub fn parse_agy_models_output(raw: &str) -> Vec<AgentModelOption> {
    struct RawRow {
        slug: String,
        display_name: String,
    }

    let mut rows: Vec<RawRow> = Vec::new();
    for line in raw.lines() {
        let trimmed = line.trim();
        let Some((slug, name)) = trimmed.split_once('\t') else {
            continue;
        };
        let slug = slug.trim();
        let name = name.trim();
        if slug.is_empty() || name.is_empty() || slug.contains(' ') {
            continue;
        }
        rows.push(RawRow {
            slug: slug.to_string(),
            display_name: name.to_string(),
        });
    }

    // Count how many effort variants share each base slug so single-variant slugs
    // like `gpt-oss-120b-medium` stay selectable in one click without a 1-item submenu.
    let mut base_counts: HashMap<String, usize> = HashMap::new();
    for row in &rows {
        if let Some((base, _)) = split_slug_effort(&row.slug) {
            *base_counts.entry(base.to_string()).or_insert(0) += 1;
        }
    }

    let mut order: Vec<String> = Vec::new();
    let mut grouped: HashMap<String, AgentModelOption> = HashMap::new();
    let mut saw_orchestrator = false;
    let mut orchestrator_insert_idx: Option<usize> = None;

    for row in rows {
        if is_orchestrator_model_id(&row.slug) {
            if !saw_orchestrator {
                saw_orchestrator = true;
                orchestrator_insert_idx = Some(order.len());
            }
            continue;
        }

        if let Some((base, eff)) = split_slug_effort(&row.slug) {
            if base_counts.get(base).copied().unwrap_or(0) > 1 {
                let entry = grouped.entry(base.to_string()).or_insert_with(|| {
                    order.push(base.to_string());
                    AgentModelOption {
                        id: base.to_string(),
                        name: strip_display_effort_suffix(&row.display_name),
                        hint: model_family_hint(base).map(str::to_string),
                        supported_efforts: Vec::new(),
                        default_effort: None,
                        effort_in_slug: true,
                        service_tiers: Vec::new(),
                        default_service_tier: None,
                        orchestrator: None,
                    }
                });
                if !entry.supported_efforts.iter().any(|e| e == eff) {
                    entry.supported_efforts.push(eff.to_string());
                }
                continue;
            }
        }

        if !grouped.contains_key(&row.slug) {
            order.push(row.slug.clone());
            grouped.insert(
                row.slug.clone(),
                AgentModelOption {
                    id: row.slug.clone(),
                    name: row.display_name,
                    hint: model_family_hint(&row.slug).map(str::to_string),
                    supported_efforts: Vec::new(),
                    default_effort: None,
                    effort_in_slug: false,
                    service_tiers: Vec::new(),
                    default_service_tier: None,
                    orchestrator: None,
                },
            );
        }
    }

    let mut out = Vec::with_capacity(order.len() + usize::from(saw_orchestrator));
    for key in order {
        if let Some(mut opt) = grouped.remove(&key) {
            if !opt.supported_efforts.is_empty() {
                opt.supported_efforts.sort_by_key(|e| {
                    EFFORT_ORDER
                        .iter()
                        .position(|ord| *ord == e.as_str())
                        .unwrap_or(EFFORT_ORDER.len())
                });
                let preferred = if opt.supported_efforts.iter().any(|e| e == "medium") {
                    Some("medium".to_string())
                } else if opt.supported_efforts.iter().any(|e| e == "high") {
                    Some("high".to_string())
                } else {
                    opt.supported_efforts.first().cloned()
                };
                opt.default_effort = preferred;
            }
            out.push(opt);
        }
    }

    if saw_orchestrator {
        let orch_cfg = build_orchestrator_config(&out, None, None);
        let orch_opt = AgentModelOption {
            id: ORCHESTRATOR_MODEL_ID.to_string(),
            name: "Orchestrator".to_string(),
            hint: Some("Plan with one model, execute with another".to_string()),
            supported_efforts: Vec::new(),
            default_effort: None,
            effort_in_slug: false,
            service_tiers: Vec::new(),
            default_service_tier: None,
            orchestrator: Some(orch_cfg),
        };
        let insert_at = orchestrator_insert_idx.unwrap_or(out.len()).min(out.len());
        out.insert(insert_at, orch_opt);
    }

    out
}

/// Refreshes the cached AGY model catalog asynchronously by running `agy.exe models`.
/// Returns `true` if a non-empty live model list was parsed and stored.
pub async fn refresh_live_models_async() -> bool {
    if !has_agy_auth_credential() || is_agy_auth_paused() {
        return false;
    }
    let Some(cli) = resolve_cli_path() else {
        return false;
    };
    let mut cmd = silent_tokio_command(cli);
    apply_no_browser_tokio_env(&mut cmd);
    cmd.arg("models")
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .kill_on_drop(true);

    let output = match tokio::time::timeout(std::time::Duration::from_secs(10), cmd.output()).await
    {
        Ok(Ok(out)) => out,
        _ => return false,
    };
    let stdout = String::from_utf8_lossy(&output.stdout);
    let stderr = String::from_utf8_lossy(&output.stderr);
    if looks_like_agy_auth_prompt(&stdout) || looks_like_agy_auth_prompt(&stderr) {
        mark_agy_auth_required();
        return false;
    }
    if !output.status.success() {
        return false;
    }
    let parsed = parse_agy_models_output(&stdout);
    if parsed.is_empty() {
        return false;
    }
    clear_agy_auth_required();
    if let Ok(mut guard) = live_models_store().write() {
        *guard = Some(parsed);
        return true;
    }
    false
}

/// Updates the given model slot directly from `agy.exe acp`'s `models.availableModels`.
/// Avoids downgrading an existing effort-rich catalog (from `agy models`) with effort-less ACP base slugs.
pub fn update_live_models_in_slot(
    slot: &RwLock<Option<Vec<AgentModelOption>>>,
    available_models: &Value,
) -> bool {
    let Some(arr) = available_models.as_array() else {
        return false;
    };
    let mut lines = Vec::with_capacity(arr.len());
    for item in arr {
        let Some(slug) = item.get("modelId").and_then(|v| v.as_str()).map(str::trim) else {
            continue;
        };
        let name = item
            .get("name")
            .and_then(|v| v.as_str())
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .unwrap_or(slug);
        if !slug.is_empty() {
            lines.push(format!("{slug}\t{name}"));
        }
    }
    if lines.is_empty() {
        return false;
    }
    let parsed = parse_agy_models_output(&lines.join("\n"));
    if parsed.is_empty() {
        return false;
    }
    let incoming_has_efforts = parsed.iter().any(|m| !m.supported_efforts.is_empty());
    if let Ok(mut guard) = slot.write() {
        if let Some(ref existing) = *guard {
            let existing_has_efforts = existing.iter().any(|m| !m.supported_efforts.is_empty());
            if existing_has_efforts && !incoming_has_efforts {
                return false;
            }
        }
        *guard = Some(parsed);
        return true;
    }
    false
}

/// Updates the cached AGY model catalog directly from `agy.exe acp`'s `models.availableModels`.
pub fn update_live_models_from_acp(available_models: &Value) -> bool {
    update_live_models_in_slot(live_models_store(), available_models)
}

pub(super) fn live_commands_store() -> &'static RwLock<Option<Vec<SlashCommandItem>>> {
    static LIVE_COMMANDS: OnceLock<RwLock<Option<Vec<SlashCommandItem>>>> = OnceLock::new();
    LIVE_COMMANDS.get_or_init(|| RwLock::new(None))
}

pub fn default_agy_slash_commands() -> Vec<SlashCommandItem> {
    let mk = |name: &str, description: &str| SlashCommandItem {
        name: name.to_string(),
        description: description.to_string(),
    };
    vec![
        mk(
            "compact",
            "Compact conversation history to free up context window.",
        ),
        mk("plan", "Plan carefully before executing a task."),
        mk(
            "goal",
            "Run until the specified goal is completely finished.",
        ),
        mk(
            "grill-me",
            "Interview me to align on a plan and resolve design decisions.",
        ),
        mk(
            "learn",
            "Capture recent successes or corrections as reusable skills or rules.",
        ),
        mk(
            "boost",
            "Invoke deep multi-agent reasoning for complex coding or research tasks.",
        ),
        mk("browser", "Invoke a browser agent for live web tasks."),
        mk(
            "schedule",
            "Run an instruction on a recurring schedule or one-time timer.",
        ),
        mk(
            "teamwork",
            "Invoke a team of agents to tackle a large project.",
        ),
    ]
}

pub fn seed_commands_in_slot(
    slot: &RwLock<Option<Vec<SlashCommandItem>>>,
    items: Vec<SlashCommandItem>,
) -> bool {
    if items.is_empty() {
        return false;
    }
    if let Ok(mut guard) = slot.write() {
        if guard.is_none() {
            *guard = Some(items);
            return true;
        }
    }
    false
}

/// Seeds the slash command & skill cache on boot if live ACP commands haven't arrived yet.
pub fn seed_preloaded_commands_if_empty(items: Vec<SlashCommandItem>) -> bool {
    seed_commands_in_slot(live_commands_store(), items)
}

/// Replaces the slash command & skill cache (e.g. after enabling/disabling a plugin).
pub fn replace_live_commands(items: Vec<SlashCommandItem>) {
    if !items.is_empty() {
        if let Ok(mut guard) = live_commands_store().write() {
            *guard = Some(items);
        }
    }
}

pub fn update_live_commands_in_slot(
    slot: &RwLock<Option<Vec<SlashCommandItem>>>,
    raw: &[(String, String)],
) -> bool {
    if raw.is_empty() {
        return false;
    }
    let items: Vec<SlashCommandItem> = raw
        .iter()
        .filter_map(|(name, desc)| {
            let n = name.trim().trim_start_matches('/');
            if n.is_empty() {
                return None;
            }
            Some(SlashCommandItem {
                name: n.to_string(),
                description: desc.trim().to_string(),
            })
        })
        .collect();
    if items.is_empty() {
        return false;
    }
    if let Ok(mut guard) = slot.write() {
        *guard = Some(items);
        return true;
    }
    false
}

/// Updates the cached live slash command & skill catalog received from `agy.exe acp`.
pub fn update_live_commands_from_acp(raw: &[(String, String)]) -> bool {
    update_live_commands_in_slot(live_commands_store(), raw)
}

pub fn agy_slash_commands() -> Vec<SlashCommandItem> {
    if let Ok(guard) = live_commands_store().read() {
        if let Some(ref live) = *guard {
            if !live.is_empty() {
                return live.clone();
            }
        }
    }
    default_agy_slash_commands()
}

pub(super) fn fallback_model_catalog() -> Vec<AgentModelOption> {
    let mk = |id: &str, name: &str, hint: &str, efforts: &[&str], def_eff: Option<&str>| {
        AgentModelOption {
            id: id.to_string(),
            name: name.to_string(),
            hint: Some(hint.to_string()),
            supported_efforts: efforts.iter().map(|e| (*e).to_string()).collect(),
            default_effort: def_eff.map(str::to_string),
            effort_in_slug: !efforts.is_empty(),
            service_tiers: Vec::new(),
            default_service_tier: None,
            orchestrator: None,
        }
    };

    let base = vec![
        mk(
            "gemini-4-neon",
            "Gemini 4 Neon",
            "General reasoning",
            &["low", "medium", "high", "xhigh"],
            Some("medium"),
        ),
        mk(
            "gemini-4-carbon",
            "Gemini 4 Carbon",
            "Frontier coding default",
            &["low", "medium", "high"],
            Some("medium"),
        ),
        mk(
            "gemini-4-argon",
            "Gemini 4 Argon",
            "Alternative reasoning tier",
            &["low", "medium", "high"],
            Some("medium"),
        ),
        mk(
            "gemini-4-hydrogen",
            "Gemini 4 Hydrogen",
            "Architecture & deep debug",
            &["low", "medium", "high", "xhigh"],
            Some("medium"),
        ),
        mk(
            "gemini-3.8-flash",
            "Gemini 3.8 Flash",
            "Lowest latency",
            &["low", "medium", "high"],
            Some("medium"),
        ),
        mk(
            "claude-opus-5-5",
            "Claude Opus 5.5",
            "Anthropic Opus",
            &["low", "medium", "high"],
            Some("medium"),
        ),
        mk(
            "claude-sonnet-5-5",
            "Claude Sonnet 5.5",
            "Anthropic Sonnet",
            &["low", "medium", "high"],
            Some("medium"),
        ),
        mk(
            "gpt-oss-120b-medium",
            "GPT-OSS 120B (Medium)",
            "Open-weights coding & chat",
            &[],
            None,
        ),
    ];

    let orch_cfg = build_orchestrator_config(&base, None, None);
    let mut out = Vec::with_capacity(base.len() + 1);
    for (idx, item) in base.into_iter().enumerate() {
        out.push(item);
        if idx == 3 {
            out.push(AgentModelOption {
                id: ORCHESTRATOR_MODEL_ID.to_string(),
                name: "Orchestrator".to_string(),
                hint: Some("Plan with one model, execute with another".to_string()),
                supported_efforts: Vec::new(),
                default_effort: None,
                effort_in_slug: false,
                service_tiers: Vec::new(),
                default_service_tier: None,
                orchestrator: Some(orch_cfg.clone()),
            });
        }
    }
    out
}

pub(super) fn agy_model_catalog() -> Vec<AgentModelOption> {
    let mut catalog = if let Ok(guard) = live_models_store().read() {
        if let Some(ref live) = *guard {
            if !live.is_empty() {
                live.clone()
            } else {
                fallback_model_catalog()
            }
        } else {
            fallback_model_catalog()
        }
    } else {
        fallback_model_catalog()
    };

    let (cli_planner, cli_executor) = crate::agy_admin::read_agy_cli_orchestrator();
    for opt in &mut catalog {
        if let Some(ref mut orch) = opt.orchestrator {
            orch.cli_planner = cli_planner.clone();
            orch.cli_executor = cli_executor.clone();
        }
    }
    catalog
}
