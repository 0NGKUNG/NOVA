use super::*;

/// Parses `name:` and `description:` from YAML frontmatter of a `SKILL.md` or agent `.md` file.
pub fn parse_skill_md_frontmatter(raw: &str) -> Option<(String, String)> {
    let trimmed = raw.trim_start_matches('\u{feff}').trim_start();
    if !trimmed.starts_with("---") {
        return None;
    }
    let after_first = &trimmed[3..];
    let end_idx = after_first
        .find("\n---")
        .or_else(|| after_first.find("\r\n---"))?;
    let fm = &after_first[..end_idx];

    let mut name: Option<String> = None;
    let mut desc: Option<String> = None;
    let mut collecting_desc = false;
    let mut desc_lines: Vec<String> = Vec::new();

    for raw_line in fm.lines() {
        let is_indented = raw_line.starts_with(' ') || raw_line.starts_with('\t');
        let line = raw_line.trim();
        if collecting_desc {
            if !is_indented && line.contains(':') {
                collecting_desc = false;
                if !desc_lines.is_empty() {
                    desc = Some(desc_lines.join(" "));
                }
            } else {
                if !line.is_empty() {
                    desc_lines.push(line.to_string());
                }
                continue;
            }
        }
        if let Some(rest) = line.strip_prefix("name:") {
            let v = rest.trim().trim_matches(|c| c == '"' || c == '\'').trim();
            if !v.is_empty() {
                name = Some(v.to_string());
            }
        } else if let Some(rest) = line.strip_prefix("description:") {
            let v = rest.trim().trim_matches(|c| c == '"' || c == '\'').trim();
            if matches!(v, ">" | ">-" | "|" | "|-") {
                collecting_desc = true;
                desc_lines.clear();
            } else if !v.is_empty() {
                desc = Some(v.to_string());
            }
        }
    }
    if collecting_desc && !desc_lines.is_empty() && desc.is_none() {
        desc = Some(desc_lines.join(" "));
    }
    Some((name?, desc.unwrap_or_default()))
}

pub(super) fn collect_skills_in_dir_with_paths(
    dir: &Path,
    depth: usize,
    out: &mut Vec<(SlashCommandItem, PathBuf)>,
) {
    if depth > 4 || !dir.is_dir() {
        return;
    }
    let skill_md = dir.join("SKILL.md");
    if skill_md.is_file() {
        if let Ok(raw) = fs::read_to_string(&skill_md) {
            if let Some((name, description)) = parse_skill_md_frontmatter(&raw) {
                out.push((SlashCommandItem { name, description }, skill_md));
            }
        }
    }
    let Ok(entries) = fs::read_dir(dir) else {
        return;
    };
    for entry in entries.flatten() {
        if entry.file_type().is_ok_and(|ft| ft.is_dir()) {
            collect_skills_in_dir_with_paths(&entry.path(), depth + 1, out);
        }
    }
}

pub(super) fn collect_skills_in_dir(dir: &Path, depth: usize, out: &mut Vec<SlashCommandItem>) {
    let mut pairs = Vec::new();
    collect_skills_in_dir_with_paths(dir, depth, &mut pairs);
    out.extend(pairs.into_iter().map(|(item, _)| item));
}

/// Walks from `workspace_path` up to the `.git` repository root (if any) and collects
/// `.agents/skills/*/SKILL.md` and `.agent/skills/*/SKILL.md`.
pub fn collect_workspace_skill_entries(workspace_path: &Path) -> Vec<AgySkillEntry> {
    if !workspace_path.is_dir() {
        return Vec::new();
    }
    let mut ancestor_dirs: Vec<PathBuf> = Vec::new();
    let mut cur = Some(workspace_path.to_path_buf());
    while let Some(dir) = cur {
        ancestor_dirs.push(dir.clone());
        if dir.join(".git").exists() {
            break;
        }
        cur = dir.parent().map(Path::to_path_buf);
    }

    let mut out = Vec::new();
    let mut seen_names: HashSet<String> = HashSet::new();
    for base in ancestor_dirs {
        for folder in [".agents", ".agent", "_agents", "_agent"] {
            let skills_dir = base.join(folder).join("skills");
            if !skills_dir.is_dir() {
                continue;
            }
            let mut pairs = Vec::new();
            collect_skills_in_dir_with_paths(&skills_dir, 0, &mut pairs);
            for (item, path) in pairs {
                let key = item.name.to_ascii_lowercase();
                if seen_names.insert(key) {
                    out.push(AgySkillEntry {
                        name: item.name,
                        description: item.description,
                        scope: "workspace".to_string(),
                        source_label: format!("Workspace ({folder})"),
                        file_path: path.to_string_lossy().to_string(),
                        editable: true,
                    });
                }
            }
        }
    }
    out.sort_by_key(|a| a.name.to_ascii_lowercase());
    out
}

/// Returns merged `/` slash commands for a workspace (workspace skills first, then cached/preloaded global skills).
pub fn collect_workspace_agy_skills(workspace_path: &Path) -> Vec<SlashCommandItem> {
    let mut merged: Vec<SlashCommandItem> = Vec::new();
    let mut seen: HashSet<String> = HashSet::new();
    for entry in collect_workspace_skill_entries(workspace_path) {
        let key = entry.name.to_ascii_lowercase();
        if seen.insert(key) {
            merged.push(SlashCommandItem {
                name: entry.name,
                description: entry.description,
            });
        }
    }
    for item in preload_installed_agy_skills() {
        let key = item.name.to_ascii_lowercase();
        if seen.insert(key) {
            merged.push(item);
        }
    }
    merged
}

/// Lists all discoverable skills across global, workspace, enabled plugins, and builtin directories.
pub fn list_agy_skills(workspace_path: Option<&Path>) -> Vec<AgySkillEntry> {
    let root = gemini_root_dir();
    let disabled = disabled_plugin_names();
    let mut entries: Vec<AgySkillEntry> = Vec::new();

    if let Some(ws) = workspace_path {
        entries.extend(collect_workspace_skill_entries(ws));
    }

    // Global user skills (~/.gemini/config/skills)
    let mut global_pairs = Vec::new();
    collect_skills_in_dir_with_paths(&root.join("config").join("skills"), 0, &mut global_pairs);
    for (item, path) in global_pairs {
        entries.push(AgySkillEntry {
            name: item.name,
            description: item.description,
            scope: "global".to_string(),
            source_label: "Global (~/.gemini/config/skills)".to_string(),
            file_path: path.to_string_lossy().to_string(),
            editable: true,
        });
    }

    // Enabled plugin skills (~/.gemini/config/plugins/<plugin>/skills)
    let plugins_dir = root.join("config").join("plugins");
    if let Ok(dir_entries) = fs::read_dir(&plugins_dir) {
        for entry in dir_entries.flatten() {
            if !entry.file_type().is_ok_and(|ft| ft.is_dir()) {
                continue;
            }
            let plugin_name = entry.file_name().to_string_lossy().to_string();
            if disabled.contains(&plugin_name.to_ascii_lowercase()) {
                continue;
            }
            let skills_dir = entry.path().join("skills");
            if skills_dir.is_dir() {
                let mut plugin_pairs = Vec::new();
                collect_skills_in_dir_with_paths(&skills_dir, 0, &mut plugin_pairs);
                for (item, path) in plugin_pairs {
                    entries.push(AgySkillEntry {
                        name: item.name,
                        description: item.description,
                        scope: "plugin".to_string(),
                        source_label: format!("Plugin: {plugin_name}"),
                        file_path: path.to_string_lossy().to_string(),
                        editable: false,
                    });
                }
            }
        }
    }

    // Built-in skills (~/.gemini/antigravity/builtin/skills)
    let mut builtin_pairs = Vec::new();
    collect_skills_in_dir_with_paths(
        &root.join("antigravity").join("builtin").join("skills"),
        0,
        &mut builtin_pairs,
    );
    for (item, path) in builtin_pairs {
        entries.push(AgySkillEntry {
            name: item.name,
            description: item.description,
            scope: "builtin".to_string(),
            source_label: "Built-in".to_string(),
            file_path: path.to_string_lossy().to_string(),
            editable: false,
        });
    }

    entries
}

pub(super) fn collect_agents_in_dir(
    dir: &Path,
    scope: &str,
    editable: bool,
    out: &mut Vec<AgyCustomAgentEntry>,
) {
    let Ok(entries) = fs::read_dir(dir) else {
        return;
    };
    for entry in entries.flatten() {
        let p = entry.path();
        if !p.is_file() || p.extension().and_then(|e| e.to_str()) != Some("md") {
            continue;
        }
        let fallback_name = p
            .file_stem()
            .and_then(|s| s.to_str())
            .unwrap_or("")
            .to_string();
        let (name, description) = fs::read_to_string(&p)
            .ok()
            .and_then(|raw| parse_skill_md_frontmatter(&raw))
            .unwrap_or((fallback_name, String::new()));
        if !name.is_empty() {
            out.push(AgyCustomAgentEntry {
                name,
                description,
                scope: scope.to_string(),
                file_path: p.to_string_lossy().to_string(),
                editable,
            });
        }
    }
}

/// Lists custom agents from workspace `.agents/agents`, global `~/.gemini/config/agents`, enabled plugins,
/// and merges any names returned by `agy agents`.
pub fn list_agy_custom_agents(
    workspace_path: Option<&Path>,
    cli_agent_names: &[String],
) -> Vec<AgyCustomAgentEntry> {
    let root = gemini_root_dir();
    let disabled = disabled_plugin_names();
    let mut out = Vec::new();
    let mut seen: HashSet<String> = HashSet::new();

    if let Some(ws) = workspace_path {
        for folder in [".agents", ".agent"] {
            collect_agents_in_dir(&ws.join(folder).join("agents"), "workspace", true, &mut out);
        }
    }
    collect_agents_in_dir(
        &root.join("config").join("agents"),
        "global",
        true,
        &mut out,
    );

    let plugins_dir = root.join("config").join("plugins");
    if let Ok(entries) = fs::read_dir(&plugins_dir) {
        for entry in entries.flatten() {
            if !entry.file_type().is_ok_and(|ft| ft.is_dir()) {
                continue;
            }
            let plugin_name = entry.file_name().to_string_lossy().to_string();
            if disabled.contains(&plugin_name.to_ascii_lowercase()) {
                continue;
            }
            collect_agents_in_dir(&entry.path().join("agents"), "plugin", false, &mut out);
        }
    }

    for item in &out {
        seen.insert(item.name.to_ascii_lowercase());
    }
    for name in cli_agent_names {
        let key = name.to_ascii_lowercase();
        if seen.insert(key) {
            out.push(AgyCustomAgentEntry {
                name: name.clone(),
                description: String::new(),
                scope: "plugin".to_string(),
                file_path: String::new(),
                editable: false,
            });
        }
    }
    out.sort_by_key(|a| a.name.to_ascii_lowercase());
    out
}

pub(super) fn find_leading_yaml_frontmatter_bounds(raw: &str) -> Option<(&str, &str)> {
    let trimmed = raw.trim_start_matches('\u{feff}').trim_start();
    let after_open = if let Some(rest) = trimmed.strip_prefix("---\r\n") {
        rest
    } else {
        trimmed.strip_prefix("---\n")?
    };

    let mut offset = 0usize;
    for line in after_open.split_inclusive('\n') {
        let line_trimmed = line.trim_end_matches(['\r', '\n']).trim();
        if line_trimmed == "---" {
            let fm = &after_open[..offset];
            let body = &after_open[offset + line.len()..];
            return Some((fm, body));
        }
        offset += line.len();
    }
    None
}

/// Strips an optional leading YAML frontmatter block (`--- ... ---`) from a Markdown file.
pub fn strip_leading_yaml_frontmatter(raw: &str) -> &str {
    find_leading_yaml_frontmatter_bounds(raw)
        .map(|(_, body)| body)
        .unwrap_or(raw)
}

/// Extracts optional `description:` or `summary:` from a rule Markdown file's YAML frontmatter.
pub fn parse_rule_md_frontmatter_summary(raw: &str) -> Option<String> {
    let (fm, _) = find_leading_yaml_frontmatter_bounds(raw)?;
    let mut description: Option<String> = None;
    let mut summary: Option<String> = None;
    let mut active_key: Option<&str> = None;
    let mut block_lines: Vec<String> = Vec::new();

    let flush_block = |key: Option<&str>,
                       lines: &mut Vec<String>,
                       desc_out: &mut Option<String>,
                       sum_out: &mut Option<String>| {
        if lines.is_empty() {
            return;
        }
        let joined = lines.join(" ");
        lines.clear();
        if joined.trim().is_empty() {
            return;
        }
        match key {
            Some("description") => *desc_out = Some(joined),
            Some("summary") => *sum_out = Some(joined),
            _ => {}
        }
    };

    for raw_line in fm.lines() {
        let is_indented = raw_line.starts_with(' ') || raw_line.starts_with('\t');
        let line = raw_line.trim();
        if active_key.is_some() {
            if !is_indented && line.contains(':') {
                flush_block(active_key, &mut block_lines, &mut description, &mut summary);
                active_key = None;
            } else {
                if !line.is_empty() {
                    block_lines.push(line.to_string());
                }
                continue;
            }
        }
        for (key, prefix) in [("description", "description:"), ("summary", "summary:")] {
            if let Some(rest) = line.strip_prefix(prefix) {
                let v = rest.trim().trim_matches(|c| c == '"' || c == '\'').trim();
                if matches!(v, ">" | ">-" | "|" | "|-") {
                    active_key = Some(key);
                    block_lines.clear();
                } else if !v.is_empty() {
                    if key == "description" {
                        description = Some(v.to_string());
                    } else {
                        summary = Some(v.to_string());
                    }
                }
                break;
            }
        }
    }
    if active_key.is_some() {
        flush_block(active_key, &mut block_lines, &mut description, &mut summary);
    }

    description.or(summary)
}

pub(super) fn build_rule_entry(
    id: &str,
    label: &str,
    scope: &str,
    path: PathBuf,
) -> AgyRuleFileEntry {
    let raw = fs::read_to_string(&path).ok();
    let exists = path.is_file() && raw.is_some();
    let content = raw.unwrap_or_default();
    let description = parse_rule_md_frontmatter_summary(&content);
    let body = strip_leading_yaml_frontmatter(&content);
    let line_count = if exists {
        content.lines().count().max(1)
    } else {
        0
    };
    let preview: String = body
        .lines()
        .map(str::trim)
        .filter(|l| !l.is_empty())
        .take(2)
        .collect::<Vec<_>>()
        .join(" ");
    let preview = preview.chars().take(140).collect();
    AgyRuleFileEntry {
        id: id.to_string(),
        label: label.to_string(),
        scope: scope.to_string(),
        file_path: path.to_string_lossy().to_string(),
        exists,
        line_count,
        preview,
        description,
    }
}

/// Lists global and workspace rule files (`AGENTS.md`, `GEMINI.md`, `.agents/rules/*.md`).
pub fn list_agy_rule_files(workspace_path: Option<&Path>) -> Vec<AgyRuleFileEntry> {
    let cfg = gemini_root_dir().join("config");
    let mut out = vec![
        build_rule_entry(
            "global:AGENTS.md",
            "Global AGENTS.md",
            "global",
            cfg.join("AGENTS.md"),
        ),
        build_rule_entry(
            "global:GEMINI.md",
            "Global GEMINI.md",
            "global",
            cfg.join("GEMINI.md"),
        ),
    ];

    let global_rules_dir = cfg.join("rules");
    if let Ok(entries) = fs::read_dir(&global_rules_dir) {
        let mut extra: Vec<PathBuf> = entries
            .flatten()
            .map(|e| e.path())
            .filter(|p| p.is_file() && p.extension().and_then(|e| e.to_str()) == Some("md"))
            .collect();
        extra.sort();
        for p in extra {
            let fname = p.file_name().and_then(|s| s.to_str()).unwrap_or("rule.md");
            out.push(build_rule_entry(
                &format!("global:rules/{fname}"),
                &format!("Global rule · {fname}"),
                "global",
                p,
            ));
        }
    }

    if let Some(ws) = workspace_path.filter(|p| p.is_dir()) {
        out.push(build_rule_entry(
            "ws:AGENTS.md",
            "Workspace AGENTS.md",
            "workspace",
            ws.join("AGENTS.md"),
        ));
        out.push(build_rule_entry(
            "ws:GEMINI.md",
            "Workspace GEMINI.md",
            "workspace",
            ws.join("GEMINI.md"),
        ));

        for folder in [".agents", ".agent"] {
            let ws_rules = ws.join(folder).join("rules");
            if let Ok(entries) = fs::read_dir(&ws_rules) {
                let mut extra: Vec<PathBuf> = entries
                    .flatten()
                    .map(|e| e.path())
                    .filter(|p| p.is_file() && p.extension().and_then(|e| e.to_str()) == Some("md"))
                    .collect();
                extra.sort();
                for p in extra {
                    let fname = p.file_name().and_then(|s| s.to_str()).unwrap_or("rule.md");
                    out.push(build_rule_entry(
                        &format!("ws:{folder}/rules/{fname}"),
                        &format!("{folder}/rules/{fname}"),
                        "workspace",
                        p,
                    ));
                }
            }
        }
    }

    out
}

pub(super) fn normalize_path_lexical(path: &Path) -> Result<PathBuf, String> {
    if path.as_os_str().to_string_lossy().contains('\0') {
        return Err("Path contains invalid null byte".into());
    }
    let mut out = PathBuf::new();
    for comp in path.components() {
        match comp {
            Component::ParentDir => {
                return Err("Parent directory traversal (`..`) is not permitted".into());
            }
            Component::CurDir => {}
            other => out.push(other),
        }
    }
    Ok(out)
}

pub(super) fn normalize_path_compare_str(path: &Path) -> String {
    let s = path.to_string_lossy().replace('/', "\\");
    let stripped = s.strip_prefix(r"\\?\").unwrap_or(&s);
    stripped.trim_end_matches('\\').to_ascii_lowercase()
}

pub(super) fn path_starts_with_ci(candidate: &Path, root: &Path) -> bool {
    let c = normalize_path_compare_str(candidate);
    let r = normalize_path_compare_str(root);
    if c == r {
        return true;
    }
    let prefix = format!("{r}\\");
    c.starts_with(&prefix)
}

pub(super) fn path_equals_ci(a: &Path, b: &Path) -> bool {
    normalize_path_compare_str(a) == normalize_path_compare_str(b)
}

/// Canonicalizes the nearest existing ancestor of `candidate` and re-attaches the non-existent tail
/// so nested new customization paths resolve cleanly against canonical `\\?\` roots on Windows.
pub(super) fn canonicalize_preserving_tail(candidate: &Path) -> PathBuf {
    if candidate.exists() {
        return fs::canonicalize(candidate).unwrap_or_else(|_| candidate.to_path_buf());
    }
    let mut missing_tail: Vec<std::ffi::OsString> = Vec::new();
    let mut cursor = Some(candidate);
    while let Some(cur) = cursor {
        if cur.exists() {
            let mut base = fs::canonicalize(cur).unwrap_or_else(|_| cur.to_path_buf());
            for comp in missing_tail.iter().rev() {
                base.push(comp);
            }
            return base;
        }
        if let Some(name) = cur.file_name() {
            missing_tail.push(name.to_os_string());
        } else {
            break;
        }
        cursor = cur.parent();
    }
    candidate.to_path_buf()
}

/// Validates that `file_path` is strictly inside an allowed AGY customization root.
/// When `allow_readonly_sources` is true, also permits reading plugin/builtin files.
pub fn validate_customization_path(
    file_path: &str,
    workspace_path: Option<&str>,
    allow_readonly_sources: bool,
) -> Result<PathBuf, String> {
    let raw = file_path.trim();
    if raw.is_empty() {
        return Err("File path cannot be empty".into());
    }
    #[cfg(not(windows))]
    if raw.contains('\\') {
        return Err("Backslashes are not permitted in customization paths.".into());
    }
    let candidate = normalize_path_lexical(Path::new(raw))?;
    let resolved = canonicalize_preserving_tail(&candidate);

    let root = gemini_root_dir();
    let cfg = root.join("config");
    let canon_or_self = |p: PathBuf| -> PathBuf { canonicalize_preserving_tail(&p) };

    let mut allowed_dirs = vec![
        canon_or_self(cfg.join("skills")),
        canon_or_self(cfg.join("agents")),
        canon_or_self(cfg.join("rules")),
    ];
    let mut allowed_files = vec![
        canon_or_self(cfg.join("AGENTS.md")),
        canon_or_self(cfg.join("GEMINI.md")),
    ];
    allowed_files.extend(core_agy_json_config_paths());

    if allow_readonly_sources {
        allowed_dirs.push(canon_or_self(cfg.join("plugins")));
        allowed_dirs.push(canon_or_self(root.join("antigravity").join("builtin")));
    }

    if let Some(ws_raw) = workspace_path.map(str::trim).filter(|s| !s.is_empty()) {
        let ws = canon_or_self(normalize_path_lexical(Path::new(ws_raw))?);
        if ws.is_dir() {
            for folder in [".agents", ".agent", "_agents", "_agent"] {
                allowed_dirs.push(canon_or_self(ws.join(folder)));
            }
            allowed_files.push(canon_or_self(ws.join("AGENTS.md")));
            allowed_files.push(canon_or_self(ws.join("GEMINI.md")));
        }
    }

    let ok_dir = allowed_dirs
        .iter()
        .any(|dir| path_starts_with_ci(&resolved, dir));
    let ok_file = allowed_files
        .iter()
        .any(|file| path_equals_ci(&resolved, file));
    if !ok_dir && !ok_file {
        return Err("Refusing access outside allowed AGY customization directories.".into());
    }
    Ok(resolved)
}

pub fn read_customization_file(
    file_path: &str,
    workspace_path: Option<&str>,
) -> Result<String, String> {
    let path = validate_customization_path(file_path, workspace_path, true)?;
    if !path.is_file() {
        return Ok(String::new());
    }
    fs::read_to_string(&path).map_err(|e| format!("Failed reading customization file: {e}"))
}

pub fn write_customization_file(
    file_path: &str,
    content: &str,
    workspace_path: Option<&str>,
) -> Result<(), String> {
    let path = validate_customization_path(file_path, workspace_path, false)?;
    if path
        .extension()
        .and_then(|e| e.to_str())
        .is_some_and(|e| e.eq_ignore_ascii_case("json"))
    {
        let parsed: Value =
            serde_json::from_str(content).map_err(|e| format!("Invalid JSON: {e}"))?;
        if !parsed.is_object() {
            return Err("JSON configuration root must be a JSON object ({ ... })".into());
        }
        let shared_cfg = canonicalize_preserving_tail(&agy_shared_config_path());
        let hooks_cfg =
            canonicalize_preserving_tail(&crate::agy_hooks::antigravity_hooks_json_path());
        if path_equals_ci(&path, &shared_cfg) || path_equals_ci(&path, &hooks_cfg) {
            write_dated_json_backup(&path, 5);
        }
    }
    crate::fs_utils::atomic_write_text(&path, content)?;
    if let Ok(preloaded) = std::thread::spawn(preload_installed_agy_skills).join() {
        agy::replace_live_commands(preloaded);
    }
    Ok(())
}

pub fn delete_customization_file(
    file_path: &str,
    workspace_path: Option<&str>,
) -> Result<(), String> {
    let path = validate_customization_path(file_path, workspace_path, false)?;
    if core_agy_json_config_paths()
        .iter()
        .any(|core| path_equals_ci(&path, core))
    {
        return Err("Core AGY configuration JSON files cannot be deleted from NOVA.".into());
    }
    if path.is_file() {
        fs::remove_file(&path).map_err(|e| format!("Failed deleting customization file: {e}"))?;
        if path.file_name().and_then(|n| n.to_str()) == Some("SKILL.md") {
            if let Some(parent) = path.parent() {
                if fs::read_dir(parent)
                    .map(|mut d| d.next().is_none())
                    .unwrap_or(false)
                {
                    let _ = fs::remove_dir(parent);
                }
            }
        }
    }
    let preloaded = preload_installed_agy_skills();
    agy::replace_live_commands(preloaded);
    Ok(())
}

pub(super) fn slugify_kebab_name(raw: &str) -> Result<String, String> {
    let mut slug = String::new();
    let mut prev_dash = false;
    for ch in raw.trim().to_ascii_lowercase().chars() {
        if ch.is_ascii_alphanumeric() {
            slug.push(ch);
            prev_dash = false;
        } else if matches!(ch, '-' | '_' | ' ') && !slug.is_empty() && !prev_dash {
            slug.push('-');
            prev_dash = true;
        }
    }
    let clean = slug.trim_matches('-').to_string();
    if clean.is_empty() {
        return Err("Name must contain at least one letter or digit".into());
    }
    Ok(clean)
}

pub fn create_agy_skill(
    scope: &str,
    workspace_path: Option<&str>,
    name: &str,
    description: &str,
    body: &str,
) -> Result<String, String> {
    let slug = slugify_kebab_name(name)?;
    let desc = description.trim();
    if desc.is_empty() {
        return Err("Skill description is required".into());
    }
    let base_dir = match scope {
        "workspace" => {
            let ws = workspace_path
                .map(str::trim)
                .filter(|s| !s.is_empty())
                .ok_or_else(|| "Select a workspace folder for workspace skills".to_string())?;
            PathBuf::from(ws).join(".agents").join("skills").join(&slug)
        }
        "global" => gemini_root_dir().join("config").join("skills").join(&slug),
        _ => return Err("Scope must be `global` or `workspace`".into()),
    };
    let target = base_dir.join("SKILL.md");
    if target.exists() {
        return Err(format!(
            "Skill `{slug}` already exists at {}",
            target.display()
        ));
    }
    let safe_desc = desc.replace('"', "\\\"");
    let body_text = if body.trim().is_empty() {
        format!("# {slug}\n\nDescribe the steps for this workflow.\n")
    } else {
        format!("{}\n", body.trim_end())
    };
    let content = format!("---\nname: {slug}\ndescription: \"{safe_desc}\"\n---\n\n{body_text}");
    write_customization_file(&target.to_string_lossy(), &content, workspace_path)?;
    Ok(target.to_string_lossy().to_string())
}

pub fn create_agy_custom_agent(
    scope: &str,
    workspace_path: Option<&str>,
    name: &str,
    description: &str,
    body: &str,
) -> Result<String, String> {
    let slug = slugify_kebab_name(name)?;
    let desc = description.trim();
    let base_dir = match scope {
        "workspace" => {
            let ws = workspace_path
                .map(str::trim)
                .filter(|s| !s.is_empty())
                .ok_or_else(|| "Select a workspace folder for workspace agents".to_string())?;
            PathBuf::from(ws).join(".agents").join("agents")
        }
        "global" => gemini_root_dir().join("config").join("agents"),
        _ => return Err("Scope must be `global` or `workspace`".into()),
    };
    let target = base_dir.join(format!("{slug}.md"));
    if target.exists() {
        return Err(format!(
            "Agent `{slug}` already exists at {}",
            target.display()
        ));
    }
    let safe_desc = if desc.is_empty() {
        format!("Custom {slug} agent")
    } else {
        desc.replace('"', "\\\"")
    };
    let body_text = if body.trim().is_empty() {
        format!("# {slug}\n\nYou are {slug}. Follow your domain instructions carefully.\n")
    } else {
        format!("{}\n", body.trim_end())
    };
    let content = format!("---\nname: {slug}\ndescription: \"{safe_desc}\"\n---\n\n{body_text}");
    write_customization_file(&target.to_string_lossy(), &content, workspace_path)?;
    Ok(target.to_string_lossy().to_string())
}
