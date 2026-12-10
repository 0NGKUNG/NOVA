//! Claude Code hook inspection, preview diff, and `settings.json` hook installation.

use crate::claude_admin::{config_path, hook_binary};
use crate::fs_utils::backup_and_prune;
use serde_json::{json, Value};
use std::fs;
use std::path::Path;

const CLAUDE_HOOK_EVENTS: [&str; 5] = [
    "PreToolUse",
    "PostToolUse",
    "Notification",
    "Stop",
    "SubagentStop",
];

fn apply_claude_hooks_mutation(path: &Path, install: bool) -> Result<Value, String> {
    let mut root = if path.exists() {
        serde_json::from_slice::<Value>(&fs::read(path).map_err(|e| e.to_string())?)
            .map_err(|e| format!("Invalid Claude settings JSON: {e}"))?
    } else {
        json!({})
    };
    if !root.is_object() {
        return Err("Claude settings root must be a JSON object".into());
    }
    let binary = hook_binary().ok_or("NOVA hook binary is missing; build and sync it first")?;
    let cmd = format!(
        "\"{}\" --source claude",
        binary.display().to_string().replace('\\', "/")
    );
    if install {
        let hooks = root
            .as_object_mut()
            .unwrap()
            .entry("hooks")
            .or_insert_with(|| json!({}));
        if !hooks.is_object() {
            return Err("Claude hooks must be an object".into());
        }
        for event in CLAUDE_HOOK_EVENTS {
            let list = hooks
                .as_object_mut()
                .unwrap()
                .entry(event)
                .or_insert_with(|| json!([]));
            if !list.is_array() {
                return Err(format!("Claude hooks.{event} must be an array"));
            }
            let arr = list.as_array_mut().unwrap();
            if !arr.iter().any(|x| x.to_string().contains("--source claude")) {
                arr.push(json!({"matcher":"*","hooks":[{"type":"command","command":cmd}]}));
            }
        }
    } else if let Some(hooks) = root.get_mut("hooks").and_then(Value::as_object_mut) {
        for event in CLAUDE_HOOK_EVENTS {
            if let Some(arr) = hooks.get_mut(event).and_then(Value::as_array_mut) {
                arr.retain(|x| !x.to_string().contains("--source claude"));
            }
        }
    }
    Ok(root)
}

/// Fast non-blocking check for whether NOVA's Claude hooks are configured in `config_dir/settings.json`.
pub fn are_hooks_installed(config_dir: Option<&Path>) -> bool {
    let Ok(p) = config_path(config_dir) else {
        return false;
    };
    let Ok(bytes) = fs::read(&p) else {
        return false;
    };
    let Ok(settings) = serde_json::from_slice::<Value>(&bytes) else {
        return false;
    };
    settings
        .pointer("/hooks")
        .and_then(Value::as_object)
        .map(|o| o.values().any(|x| x.to_string().contains("--source claude")))
        .unwrap_or(false)
}

pub fn preview_hooks(install: bool, config_dir: Option<&Path>) -> Result<String, String> {
    let p = config_path(config_dir)?;
    let root = apply_claude_hooks_mutation(&p, install)?;
    let before = fs::read_to_string(&p).unwrap_or_else(|_| "{}".into());
    let after = serde_json::to_string_pretty(&root).map_err(|e| e.to_string())?;
    let a = before.lines().collect::<Vec<_>>();
    let b = after.lines().collect::<Vec<_>>();
    let mut out = format!(
        "--- a/settings.json\n+++ b/settings.json\n@@ -1,{} +1,{} @@\n",
        a.len(),
        b.len()
    );
    for l in a {
        out.push('-');
        out.push_str(l);
        out.push('\n');
    }
    for l in b {
        out.push('+');
        out.push_str(l);
        out.push('\n');
    }
    Ok(out)
}

pub fn set_hooks(install: bool, config_dir: Option<&Path>) -> Result<Value, String> {
    let p = config_path(config_dir)?;
    let root = apply_claude_hooks_mutation(&p, install)?;
    let parent = p.parent().unwrap();
    fs::create_dir_all(parent).map_err(|e| e.to_string())?;
    backup_and_prune(&p, 12)?;
    fs::write(
        &p,
        serde_json::to_vec_pretty(&root).map_err(|e| e.to_string())?,
    )
    .map_err(|e| format!("Could not replace Claude settings: {e}"))?;
    Ok(json!({
        "ok": true,
        "installed": install,
        "path": p,
        "preview": "NOVA Claude Code hook entries updated; existing settings and unrelated hooks preserved."
    }))
}
