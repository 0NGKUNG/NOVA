use super::*;

mod approval;
mod session_update;

pub(super) struct HookContext {
    pub env: NormalizedHookEnvelope,
    pub now: String,
    pub workspace_name: String,
    pub tool_name: String,
    pub formatted_step: Option<FormattedStepMeta>,
    pub focus_override: Option<String>,
    pub steps_override: Option<Vec<PlanStepItem>>,
    pub resolved_transcript: Option<String>,
    pub cli_hook_event: bool,
    pub transcript_insights: Option<TranscriptInsights>,
    pub cleaned_prompt: Option<String>,
    pub cleaned_model: Option<String>,
    pub diff_preview: Option<FileDiffPreview>,
    pub is_pre_tool: bool,
    pub is_post_tool: bool,
    pub is_pre_inv: bool,
    pub is_post_inv: bool,
    pub is_stop: bool,
    pub has_error: bool,
}

pub(super) struct SessionUpdateOutcome {
    pub early_reply: Option<HookRelayResponse>,
    pub matched_rule_action: Option<String>,
    pub auto_safe_pass: bool,
    pub cli_permission_preset: String,
    pub agy_approve_enabled: bool,
    pub is_nova_owned_cli: bool,
    pub risk: crate::models::RiskAssessment,
}

impl AppCore {
    /// Processes a normalized hook event from `nova-hook.exe`.
    pub async fn handle_hook_event(&self, env: NormalizedHookEnvelope) -> HookRelayResponse {
        if crate::chat::is_chat_sandbox_path(&env.workspace_path) {
            if env.event.eq_ignore_ascii_case("PreToolUse")
                || env.event.eq_ignore_ascii_case("BeforeTool")
            {
                return HookRelayResponse {
                    decision: Some("allow".to_string()),
                    ..Default::default()
                };
            }
            return HookRelayResponse::default();
        }
        let now = chrono::Utc::now().to_rfc3339();
        let workspace_name = Path::new(&env.workspace_path)
            .file_name()
            .map(|s| s.to_string_lossy().to_string())
            .filter(|s| !s.is_empty())
            .unwrap_or_else(|| env.workspace_path.clone());

        let tool_name = env.tool_name.clone().unwrap_or_default();
        let formatted_step = format_tool_step(
            &tool_name,
            &env.tool_args,
            env.command_line.as_deref(),
            env.target_file.as_deref(),
        );
        let focus_override = if tool_name == "update_focus" {
            extract_focus_phrase(&env.tool_args)
        } else {
            None
        };
        let steps_override = if tool_name == "update_steps" {
            extract_plan_steps(&env.tool_args)
        } else {
            None
        };

        let resolved_transcript = discover_transcript_path(
            &env.conversation_id,
            env.transcript_path.as_deref(),
            &env.raw_payload,
        );
        let cli_hook_event = is_cli_hook_event(&env, resolved_transcript.as_deref());
        let transcript_insights = if let Some(tp) = resolved_transcript.clone() {
            tokio::task::spawn_blocking(move || read_transcript_insights(&tp))
                .await
                .ok()
                .flatten()
        } else {
            None
        };

        let cleaned_prompt = env.last_user_input.as_deref().and_then(clean_user_prompt);
        let cleaned_model = env.model_name.as_deref().and_then(humanize_model_name);

        let diff_preview =
            build_file_diff_preview(&tool_name, env.target_file.as_deref(), &env.tool_args);

        let ev_lower = env.event.to_ascii_lowercase();
        let is_pre_tool = ev_lower == "pretooluse" || ev_lower == "beforetool";
        let is_post_tool = ev_lower == "posttooluse" || ev_lower == "aftertool";
        let is_pre_inv = ev_lower == "preinvocation";
        let is_post_inv = ev_lower == "postinvocation";
        let is_stop = ev_lower == "stop";
        let has_error = env.error.as_deref().is_some_and(|e| !e.trim().is_empty());

        // NOVA-owned ACP sessions stream live telemetry and native `session/request_permission`
        // directly over JSON-RPC stdio. Pass hooks through cleanly to prevent duplicate steps
        // or double-prompting, while still honoring explicit custom NOVA Deny rules and
        // `ask_question` prompts if the ACP runtime delegates them through hooks.
        let (is_nova_acp_session, acp_deny_rule) = {
            let g = crate::lock_unpoisoned(&self.inner);
            let owned = g.acp_workers.contains_key(&env.conversation_id)
                || g.acp_workers.values().any(|w| {
                    w.acp_session_id == env.conversation_id
                        || env
                            .process_chain
                            .iter()
                            .any(|proc_node| proc_node.pid == w.client.pid())
                });
            let deny_hit = if owned && is_pre_tool {
                let cand = env
                    .command_line
                    .as_deref()
                    .or(env.target_file.as_deref())
                    .unwrap_or(&tool_name);
                g.approval_rules.iter().any(|rule| {
                    rule.action == "deny"
                        && (rule.tool_matcher == "*" || rule.tool_matcher == tool_name)
                        && match rule.scope.as_str() {
                            "session" => rule.scope_target.as_deref() == Some(&env.conversation_id),
                            "workspace" => {
                                rule.scope_target.as_deref() == Some(&env.workspace_path)
                            }
                            _ => true,
                        }
                        && cand
                            .to_ascii_lowercase()
                            .contains(&rule.pattern.to_ascii_lowercase())
                })
            } else {
                false
            };
            (owned, deny_hit)
        };

        if is_nova_acp_session {
            if !is_pre_tool {
                return HookRelayResponse::default();
            }
            if acp_deny_rule {
                self.broadcast_snapshot(Some("denied"));
                return HookRelayResponse {
                    decision: Some("deny".into()),
                    reason: Some("Blocked by NOVA deny rule".into()),
                    ..Default::default()
                };
            }
            if !matches!(tool_name.as_str(), "ask_question" | "AskUserQuestion") {
                return HookRelayResponse {
                    decision: Some("allow".into()),
                    ..Default::default()
                };
            }
        }

        let mut ctx = HookContext {
            env,
            now,
            workspace_name,
            tool_name,
            formatted_step,
            focus_override,
            steps_override,
            resolved_transcript,
            cli_hook_event,
            transcript_insights,
            cleaned_prompt,
            cleaned_model,
            diff_preview,
            is_pre_tool,
            is_post_tool,
            is_pre_inv,
            is_post_inv,
            is_stop,
            has_error,
        };

        let outcome = self.apply_hook_session_update(&mut ctx);
        if let Some(reply) = outcome.early_reply {
            return reply;
        }

        if !ctx.is_pre_tool {
            return HookRelayResponse::default();
        }

        self.handle_pre_tool_interception(ctx, outcome).await
    }
}
