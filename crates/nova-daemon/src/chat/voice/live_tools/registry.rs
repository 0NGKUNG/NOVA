//! Declarative `VoiceTool` trait and single-source-of-truth `VoiceToolRegistry`.

use super::schema::{raw_live_function_declarations, LiveFunctionCall, LiveToolOutcome};
use super::{apps, computer_use, files, hypr, notch, notch_actions, screen, system};
use crate::state::AppCore;
use serde_json::Value;
use std::collections::HashMap;
use std::sync::OnceLock;

/// A single Live Voice / Chat tool pairing its schema declaration with its executor.
pub trait VoiceTool: Send + Sync {
    #[allow(dead_code)] // Used by registry inspection and tests
    fn name(&self) -> &'static str;
    #[allow(dead_code)] // Used by registry parity verification and future dynamic tools
    fn declaration(&self) -> Value;
    fn execute(&self, core: &AppCore, call: &LiveFunctionCall) -> LiveToolOutcome;
}

type ToolExecFn = fn(&AppCore, &LiveFunctionCall) -> LiveToolOutcome;
type ToolSpec = (&'static str, ToolExecFn);

struct RegisteredTool {
    #[allow(dead_code)]
    name: &'static str,
    exec_fn: ToolExecFn,
}

impl VoiceTool for RegisteredTool {
    fn name(&self) -> &'static str {
        self.name
    }

    fn declaration(&self) -> Value {
        raw_live_function_declarations()
            .into_iter()
            .find(|d| d.get("name").and_then(Value::as_str) == Some(self.name))
            .unwrap_or_else(|| panic!("missing declaration for registered tool '{}'", self.name))
    }

    fn execute(&self, core: &AppCore, call: &LiveFunctionCall) -> LiveToolOutcome {
        (self.exec_fn)(core, call)
    }
}

/// Ordered registry mapping every Live Voice / Chat tool name to its schema and handler.
pub struct VoiceToolRegistry {
    tools: Vec<Box<dyn VoiceTool>>,
    index: HashMap<&'static str, usize>,
    declarations: Vec<Value>,
}

impl VoiceToolRegistry {
    pub fn global() -> &'static Self {
        static REGISTRY: OnceLock<VoiceToolRegistry> = OnceLock::new();
        REGISTRY.get_or_init(Self::build_default)
    }

    fn build_default() -> Self {
        let mut raw_decls: HashMap<String, Value> = raw_live_function_declarations()
            .into_iter()
            .filter_map(|d| {
                let n = d.get("name").and_then(Value::as_str)?.to_string();
                Some((n, d))
            })
            .collect();

        let specs: [ToolSpec; 26] = [
            ("start_recording", system::exec_system_tool),
            ("remember_fact", system::exec_system_tool),
            ("forget_memory", system::exec_system_tool),
            ("open_app", system::exec_system_tool),
            ("open_agy_terminal", system::exec_system_tool),
            ("send_agy_prompt", system::exec_system_tool),
            ("list_workspaces", hypr::exec_hypr_tool),
            ("switch_workspace", hypr::exec_hypr_tool),
            ("close_window", hypr::exec_hypr_tool),
            ("control_notch", |_, call| notch::exec_control_notch(call)),
            ("get_notch_state", |_, call| {
                notch::exec_get_notch_state(call)
            }),
            ("notch_system", |_, call| {
                notch_actions::exec_notch_action_tool(call)
            }),
            ("notch_focus", |_, call| {
                notch_actions::exec_notch_action_tool(call)
            }),
            ("notch_calendar", |_, call| {
                notch_actions::exec_notch_action_tool(call)
            }),
            ("notch_monitor", |_, call| {
                notch_actions::exec_notch_action_tool(call)
            }),
            ("notch_utility", |_, call| {
                notch_actions::exec_notch_action_tool(call)
            }),
            ("nova_knowledge", exec_nova_knowledge),
            ("hypr_window", hypr::exec_hypr_tool),
            ("hypr_monitor", hypr::exec_hypr_tool),
            ("see_screen", |_, call| screen::exec_see_screen(call)),
            ("zen_browser", |_, call| apps::exec_apps_tool(call)),
            ("desktop_files", |_, call| files::exec_files_tool(call)),
            ("voice_notes", |_, call| files::exec_files_tool(call)),
            ("dev_apps", |_, call| apps::exec_apps_tool(call)),
            ("computer_use", computer_use::exec_computer_use),
            ("stop_session", system::exec_system_tool),
        ];

        let mut tools: Vec<Box<dyn VoiceTool>> = Vec::with_capacity(specs.len());
        let mut index = HashMap::with_capacity(specs.len());
        let mut declarations = Vec::with_capacity(specs.len());

        for (name, exec_fn) in specs {
            if let Some(decl) = raw_decls.remove(name) {
                declarations.push(decl);
            }
            let pos = tools.len();
            index.insert(name, pos);
            tools.push(Box::new(RegisteredTool { name, exec_fn }));
        }

        Self {
            tools,
            index,
            declarations,
        }
    }

    #[cfg(test)]
    pub fn names(&self) -> Vec<&'static str> {
        self.tools.iter().map(|t| t.name()).collect()
    }

    pub fn declarations(&self) -> Vec<Value> {
        self.declarations.clone()
    }

    pub fn get(&self, name: &str) -> Option<&dyn VoiceTool> {
        self.index.get(name).map(|&i| self.tools[i].as_ref())
    }

    pub fn execute(&self, core: &AppCore, call: &LiveFunctionCall) -> LiveToolOutcome {
        match self.get(call.name.as_str()) {
            Some(tool) => tool.execute(core, call),
            None => LiveToolOutcome::err(
                format!("Unknown tool '{}'.", call.name),
                format!("Unknown tool {}", call.name),
            ),
        }
    }
}

fn exec_nova_knowledge(_core: &AppCore, call: &LiveFunctionCall) -> LiveToolOutcome {
    let topic = call.args.get("topic").and_then(|v| v.as_str());
    let query = call.args.get("query").and_then(|v| v.as_str());
    let response = crate::knowledge::query_knowledge(topic, query, 10, false);
    let ok = response
        .get("ok")
        .and_then(|v| v.as_bool())
        .unwrap_or(false);
    let summary = if ok {
        if let Some(q) = query.filter(|s| !s.trim().is_empty()) {
            format!("Looked up NOVA wiki for '{q}'")
        } else {
            format!(
                "Loaded NOVA wiki topic '{}'",
                topic.unwrap_or("list").trim()
            )
        }
    } else {
        response
            .get("error")
            .and_then(|v| v.as_str())
            .unwrap_or("Knowledge lookup failed")
            .to_string()
    };
    LiveToolOutcome::ok(response, summary)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::chat::tools::chat_tools_gemini;
    use serde_json::json;
    use std::collections::BTreeSet;

    #[test]
    fn registry_has_unique_names_and_exact_schema_parity() {
        let reg = VoiceToolRegistry::global();
        let names = reg.names();
        let unique: BTreeSet<&str> = names.iter().copied().collect();
        assert_eq!(
            names.len(),
            unique.len(),
            "duplicate tool names in registry"
        );

        let raw_decls = raw_live_function_declarations();
        let raw_names: BTreeSet<&str> = raw_decls
            .iter()
            .filter_map(|d| d.get("name").and_then(Value::as_str))
            .collect();
        assert_eq!(
            unique, raw_names,
            "VoiceToolRegistry and schema declarations drifted"
        );

        let reg_decls = reg.declarations();
        assert_eq!(reg_decls.len(), raw_decls.len());
        for decl in &reg_decls {
            let name = decl.get("name").and_then(Value::as_str).unwrap();
            assert!(
                reg.get(name).is_some(),
                "declaration '{name}' missing handler in registry"
            );
            assert_eq!(
                reg.get(name).unwrap().declaration()["name"],
                json!(name),
                "tool declaration name mismatch for '{name}'"
            );
        }
    }

    #[test]
    fn registry_rejects_unknown_tool_cleanly() {
        let core = AppCore::new();
        let call = LiveFunctionCall {
            id: "test-1".to_string(),
            name: "does_not_exist_tool".to_string(),
            args: json!({}),
        };
        let out = VoiceToolRegistry::global().execute(&core, &call);
        assert_eq!(out.response["ok"], json!(false));
        assert!(out.summary.contains("does_not_exist_tool"));
    }

    #[test]
    fn registry_matches_chat_tool_declarations_minus_voice_only() {
        let expected: BTreeSet<&str> = VoiceToolRegistry::global()
            .names()
            .into_iter()
            .filter(|n| !matches!(*n, "start_recording" | "stop_session"))
            .collect();
        let chat_decls = chat_tools_gemini();
        let actual: BTreeSet<&str> = chat_decls
            .iter()
            .filter_map(|d| d.get("name").and_then(Value::as_str))
            .collect();
        assert_eq!(actual, expected);
    }
}
