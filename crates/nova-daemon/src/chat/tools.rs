use crate::chat::voice::live_tools::{
    execute_live_tool, live_function_declarations, LiveFunctionCall, LiveToolOutcome,
};
use crate::state::AppCore;
use serde_json::{json, Map, Value};

pub const MAX_CHAT_TOOL_ROUNDS: usize = 5;

const VOICE_ONLY_TOOLS: &[&str] = &["start_recording", "stop_session"];

fn lowercase_schema_types(val: &Value) -> Value {
    match val {
        Value::Object(map) => {
            let mut out = Map::new();
            for (k, v) in map {
                if k == "type" {
                    if let Some(s) = v.as_str() {
                        let mapped = match s {
                            "OBJECT" | "STRING" | "BOOLEAN" | "NUMBER" | "INTEGER" | "ARRAY" => {
                                s.to_ascii_lowercase()
                            }
                            other => other.to_string(),
                        };
                        out.insert(k.clone(), json!(mapped));
                        continue;
                    }
                }
                out.insert(k.clone(), lowercase_schema_types(v));
            }
            Value::Object(out)
        }
        Value::Array(arr) => Value::Array(arr.iter().map(lowercase_schema_types).collect()),
        other => other.clone(),
    }
}

fn shared_chat_declarations() -> Vec<Value> {
    live_function_declarations()
        .into_iter()
        .filter(|decl| {
            let name = decl.get("name").and_then(Value::as_str).unwrap_or("");
            !name.is_empty() && !VOICE_ONLY_TOOLS.contains(&name)
        })
        .map(|decl| {
            let name = decl.get("name").cloned().unwrap_or(json!(""));
            let description = decl.get("description").cloned().unwrap_or(json!(""));
            let params = decl
                .get("parameters")
                .map(lowercase_schema_types)
                .unwrap_or_else(|| json!({ "type": "object", "properties": {} }));
            json!({
                "name": name,
                "description": description,
                "parameters": params,
            })
        })
        .collect()
}

/// Gemini Interactions API (`2026-05-20`) tool declarations.
pub fn chat_tools_gemini() -> Vec<Value> {
    shared_chat_declarations()
        .into_iter()
        .map(|d| {
            json!({
                "type": "function",
                "name": d["name"],
                "description": d["description"],
                "parameters": d["parameters"],
            })
        })
        .collect()
}

/// OpenAI / Groq / OpenRouter / Ollama tool declarations.
pub fn chat_tools_openai() -> Vec<Value> {
    shared_chat_declarations()
        .into_iter()
        .map(|d| {
            json!({
                "type": "function",
                "function": {
                    "name": d["name"],
                    "description": d["description"],
                    "parameters": d["parameters"],
                }
            })
        })
        .collect()
}

/// Anthropic Messages API tool declarations.
pub fn chat_tools_anthropic() -> Vec<Value> {
    shared_chat_declarations()
        .into_iter()
        .map(|d| {
            json!({
                "name": d["name"],
                "description": d["description"],
                "input_schema": d["parameters"],
            })
        })
        .collect()
}

pub fn chat_tool_system_hint() -> &'static str {
    concat!(
        "LOCAL NOVA TOOLS: You share the same local tool belt as Live Voice. Call tools directly when asked to inspect or control NOVA:\n",
        "- Notch/UI: control_notch, get_notch_state, notch_system, notch_focus, notch_calendar, notch_monitor, notch_utility.\n",
        "- Self-Knowledge: nova_knowledge (wiki pages, architecture, notch features, shortcuts, recent git commits).\n",
        "- Desktop & Memory: list_workspaces, switch_workspace, hypr_window, hypr_monitor, close_window, close_tab, see_screen (ONLY when the user asks you to look at/read/check their screen or window — never unprompted), zen_browser, desktop_files, voice_notes, dev_apps, computer_use (guarded GUI input; sensitive actions wait for Notch approval Super+Return/Super+BackSpace), set_volume, open_app, open_url, open_agy_terminal, send_agy_prompt, media_control, remember_fact, forget_memory.\n",
        "SAFETY & HONESTY: Ask the user for explicit confirmation before calling clip_clear (confirm=true) or signaling/killing a process. Never claim you ran an action unless a tool returned ok=true."
    )
}

/// Runs a shared NOVA tool on Tokio's blocking pool so IPC/subprocesses never stall async tasks.
pub async fn execute_chat_tool(core: AppCore, call: LiveFunctionCall) -> LiveToolOutcome {
    tokio::task::spawn_blocking(move || execute_live_tool(&core, &call))
        .await
        .unwrap_or_else(|e| LiveToolOutcome {
            response: json!({ "ok": false, "error": format!("Tool task panicked: {e}") }),
            post_action: None,
            summary: format!("Tool execution failed: {e}"),
            inline_image: None,
        })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn has_uppercase_schema_type(val: &Value) -> bool {
        match val {
            Value::Object(map) => {
                for (k, v) in map {
                    if k == "type" {
                        if let Some(s) = v.as_str() {
                            if matches!(
                                s,
                                "OBJECT" | "STRING" | "BOOLEAN" | "NUMBER" | "INTEGER" | "ARRAY"
                            ) {
                                return true;
                            }
                        }
                    }
                    if has_uppercase_schema_type(v) {
                        return true;
                    }
                }
                false
            }
            Value::Array(arr) => arr.iter().any(has_uppercase_schema_type),
            _ => false,
        }
    }

    #[test]
    fn excludes_voice_only_tools_and_lowercases_all_provider_schemas() {
        let gem = chat_tools_gemini();
        let oai = chat_tools_openai();
        let ant = chat_tools_anthropic();

        assert_eq!(gem.len(), oai.len());
        assert_eq!(gem.len(), ant.len());
        assert!(!gem.iter().any(|t| t["name"] == "start_recording"));
        assert!(!gem.iter().any(|t| t["name"] == "stop_session"));

        for required in [
            "nova_knowledge",
            "notch_system",
            "notch_focus",
            "notch_calendar",
            "notch_monitor",
            "notch_utility",
            "hypr_window",
            "hypr_monitor",
            "see_screen",
            "zen_browser",
            "desktop_files",
            "voice_notes",
            "dev_apps",
            "computer_use",
        ] {
            assert!(
                gem.iter().any(|t| t["name"] == required),
                "missing {required} in gemini tools"
            );
            assert!(
                oai.iter().any(|t| t["function"]["name"] == required),
                "missing {required} in openai tools"
            );
            assert!(
                ant.iter().any(|t| t["name"] == required),
                "missing {required} in anthropic tools"
            );
        }

        assert!(!has_uppercase_schema_type(&Value::Array(gem)));
        assert!(!has_uppercase_schema_type(&Value::Array(oai)));
        assert!(!has_uppercase_schema_type(&Value::Array(ant)));
    }

    #[tokio::test]
    async fn executes_nova_knowledge_tool_on_blocking_pool() {
        let core = AppCore::new_for_test("chat-tool-test");
        let call = LiveFunctionCall {
            id: "fc-1".into(),
            name: "nova_knowledge".into(),
            args: json!({ "topic": "list" }),
        };
        let out = execute_chat_tool(core, call).await;
        assert_eq!(out.response["ok"], true);
        assert_eq!(out.response["topic"], "list");
    }
}
