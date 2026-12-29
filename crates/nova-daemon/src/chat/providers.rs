use super::*;

pub fn parse_image_data_url(data_url: &str) -> Option<(String, String)> {
    let (mime, b64) = parse_data_url_with_mime(data_url)?;
    if !mime.starts_with("image/") {
        return None;
    }
    Some((mime, b64))
}

pub(super) fn parse_pdf_data_url(data_url: &str) -> Option<String> {
    let (mime, b64) = parse_data_url_with_mime(data_url)?;
    if mime == "application/pdf" {
        Some(b64)
    } else {
        None
    }
}

pub(super) fn attachment_is_image(att: &ChatAttachment) -> bool {
    att.kind.as_deref().unwrap_or("image") == "image"
        && parse_image_data_url(&att.data_url).is_some()
}

pub(super) fn format_text_file_attachment(att: &ChatAttachment) -> Option<String> {
    let txt = att.text_content.as_deref()?;
    if txt.is_empty() {
        return None;
    }
    let capped: String = if txt.chars().count() > 48_000 {
        format!(
            "{}\n… (truncated)",
            txt.chars().take(48_000).collect::<String>()
        )
    } else {
        txt.to_string()
    };
    let name = sanitize_attachment_filename(&att.name);
    Some(format!(
        "<attached_file name=\"{name}\">\n{capped}\n</attached_file>"
    ))
}

pub(super) fn default_model_for_provider(provider: &str) -> &'static str {
    match provider {
        "gemini" => "gemini-3.8-flash",
        "openai" => "gpt-6.2-sol",
        "anthropic" => "claude-sonnet-5-5",
        "groq" => "openai/gpt-oss-120b",
        "openrouter" => "google/gemini-3.8-flash",
        "ollama" => "gemma4:12b",
        _ => "",
    }
}

pub fn normalize_legacy_model_id(provider: &str, model: &str) -> String {
    let trimmed = model.trim();
    if trimmed.is_empty() {
        return String::new();
    }
    let normalized_provider = provider.trim().to_ascii_lowercase();
    let stripped = if normalized_provider == "gemini" {
        trimmed.trim_start_matches("models/").trim()
    } else {
        trimmed
    };
    let lower = stripped.to_ascii_lowercase();

    let mapped = match normalized_provider.as_str() {
        "gemini" => match lower.as_str() {
            "gemini-2.5-flash" | "gemini-2.0-flash" | "gemini-1.5-flash" => {
                Some("gemini-3.8-flash")
            }
            "gemini-2.5-flash-lite" | "gemini-2.0-flash-lite" => Some("gemini-3.5-flash-lite"),
            "gemini-2.5-pro" | "gemini-1.5-pro" => Some("gemini-4-neon"),
            _ => None,
        },
        "openai" => match lower.as_str() {
            "gpt-4o-mini" => Some("gpt-6-luna"),
            "gpt-4o" => Some("gpt-6.2-sol"),
            "o3-mini" => Some("gpt-6.1-terra"),
            _ => None,
        },
        "anthropic" => match lower.as_str() {
            "claude-3-7-sonnet-latest" | "claude-3-5-sonnet-latest" => Some("claude-sonnet-5-5"),
            "claude-3-5-haiku-latest" => Some("claude-haiku-5-5"),
            _ => None,
        },
        "groq" => match lower.as_str() {
            "deepseek-r1-distill-llama-70b" => Some("openai/gpt-oss-120b"),
            _ => None,
        },
        "openrouter" => match lower.as_str() {
            "google/gemini-2.5-flash" => Some("google/gemini-3.8-flash"),
            "anthropic/claude-3.7-sonnet" => Some("anthropic/claude-sonnet-5.5"),
            "openai/gpt-4o-mini" => Some("openai/gpt-6-luna"),
            _ => None,
        },
        _ => None,
    };

    mapped.unwrap_or(stripped).to_string()
}

pub(super) fn resolve_provider_model(
    provider: &str,
    requested_model: Option<&str>,
    settings: &NovaSettings,
) -> Option<String> {
    if let Some(m) = requested_model
        .map(str::trim)
        .filter(|s| !s.is_empty() && !s.eq_ignore_ascii_case("auto"))
    {
        let normalized = normalize_legacy_model_id(provider, m);
        if !normalized.is_empty() {
            return Some(normalized);
        }
    }
    if let Some(m) = settings
        .chat
        .providers
        .get(provider)
        .and_then(|c| c.model.as_deref())
        .map(str::trim)
        .filter(|s| !s.is_empty())
    {
        let normalized = normalize_legacy_model_id(provider, m);
        if !normalized.is_empty() {
            return Some(normalized);
        }
    }
    if settings.chat.default_provider == provider {
        if let Some(m) = settings
            .chat
            .default_model
            .as_deref()
            .map(str::trim)
            .filter(|s| !s.is_empty())
        {
            let normalized = normalize_legacy_model_id(provider, m);
            if !normalized.is_empty() {
                return Some(normalized);
            }
        }
    }
    let fallback = default_model_for_provider(provider);
    if fallback.is_empty() {
        None
    } else {
        Some(fallback.to_string())
    }
}

pub(super) fn resolve_ollama_base_url(
    requested_base_url: Option<&str>,
    settings: &NovaSettings,
) -> Result<String, String> {
    let raw = requested_base_url
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .or_else(|| {
            settings
                .chat
                .providers
                .get("ollama")
                .and_then(|c| c.base_url.as_deref())
                .map(str::trim)
                .filter(|s| !s.is_empty())
        })
        .unwrap_or(DEFAULT_OLLAMA_BASE_URL);
    validate_http_base_url(raw)
}

pub(super) fn resolve_effective_system_prompt(
    settings: &NovaSettings,
    persona_id: Option<&str>,
) -> String {
    let pid = persona_id
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .unwrap_or(settings.chat.active_persona_id.as_str());
    let persona_prompt = settings
        .chat
        .personas
        .iter()
        .find(|p| p.id == pid)
        .map(|p| p.system_prompt.trim().to_string())
        .or_else(|| super::voice::resolve_voice_mode_prompt(pid))
        .or_else(|| {
            settings
                .chat
                .personas
                .first()
                .map(|p| p.system_prompt.trim().to_string())
        })
        .unwrap_or_default();
    let custom_prompt = settings.chat.system_prompt.trim();

    let base = match (persona_prompt.is_empty(), custom_prompt.is_empty()) {
        (true, true) => String::new(),
        (false, true) => persona_prompt,
        (true, false) => custom_prompt.to_string(),
        (false, false) => {
            format!("{persona_prompt}\n\nAdditional user instructions:\n{custom_prompt}")
        }
    };
    let with_mem = super::memory::append_memory_prompt(&base);
    let with_self = crate::knowledge::append_self_knowledge_prompt(&with_mem);
    let tool_hint = super::tools::chat_tool_system_hint();
    if with_self.trim().is_empty() {
        tool_hint.to_string()
    } else {
        format!("{with_self}\n\n{tool_hint}")
    }
}

pub(super) struct ProviderTurnParams<'a> {
    pub(super) core: &'a AppCore,
    pub(super) settings: &'a NovaSettings,
    pub(super) req: &'a ChatSendRequest,
    pub(super) provider: &'a str,
    pub(super) model: Option<&'a str>,
    pub(super) system_prompt: &'a str,
    pub(super) temperature: f32,
    pub(super) run_id: &'a str,
    pub(super) thread_id: &'a str,
    pub(super) message_id: &'a str,
    pub(super) child_pid: Arc<Mutex<Option<u32>>>,
}

pub(super) async fn run_chat_provider_turn(params: &ProviderTurnParams<'_>) -> CliRelayOutcome {
    if params.provider == "cli_agy" {
        return run_cli_relay_turn(params).await;
    }

    let secrets = load_secrets_map();
    let api_key = secrets.get(params.provider).cloned().unwrap_or_default();
    let client = reqwest::Client::builder()
        .timeout(Duration::from_secs(180))
        .build()
        .map_err(|e| format!("Failed to initialize HTTP client: {e}"))?;

    match params.provider {
        "gemini" => {
            let model_id = params
                .model
                .unwrap_or_else(|| default_model_for_provider("gemini"));
            let candidates = super::voice::gemini_api_key_candidates()?;
            let mut last_err = String::new();
            for (ci, (tier, key)) in candidates.iter().enumerate() {
                let has_fb = ci + 1 < candidates.len();
                match run_gemini_sse(&client, params, key, model_id).await {
                    Ok((c, r)) => {
                        super::pool::mark_gemini_key_used(key);
                        return Ok((c, r, Some(model_id.to_string()), None));
                    }
                    Err(e) if super::voice::is_gemini_quota_error(&e) => {
                        super::pool::mark_gemini_key_quota_hit(key, &e);
                        last_err = e;
                        if has_fb {
                            eprintln!(
                                "[nova-chat] {tier} key quota hit on gemini chat, failing over"
                            );
                            continue;
                        }
                        return Err(last_err);
                    }
                    Err(e) => return Err(e),
                }
            }
            Err(if last_err.is_empty() {
                "No usable Gemini API key.".to_string()
            } else {
                last_err
            })
        }
        "anthropic" => {
            let model_id = params
                .model
                .unwrap_or_else(|| default_model_for_provider("anthropic"));
            run_anthropic_sse(&client, params, &api_key, model_id)
                .await
                .map(|(c, r)| (c, r, Some(model_id.to_string()), None))
        }
        "openai" | "groq" | "openrouter" | "ollama" => {
            let model_id = params
                .model
                .unwrap_or_else(|| default_model_for_provider(params.provider));
            let endpoint = match params.provider {
                "openai" => "https://api.openai.com/v1/chat/completions".to_string(),
                "groq" => "https://api.groq.com/openai/v1/chat/completions".to_string(),
                "openrouter" => "https://openrouter.ai/api/v1/chat/completions".to_string(),
                _ => {
                    let base = resolve_ollama_base_url(None, params.settings)?;
                    format!("{base}/chat/completions")
                }
            };
            run_openai_compat_sse(&client, params, &endpoint, &api_key, model_id)
                .await
                .map(|(c, r)| (c, r, Some(model_id.to_string()), None))
        }
        _ => Err(format!("Unsupported provider '{}'.", params.provider)),
    }
}

pub(super) fn build_gemini_interaction_content(
    text: &str,
    attachments: &[ChatAttachment],
) -> Vec<Value> {
    let mut content = Vec::new();
    if !text.trim().is_empty() {
        content.push(json!({ "type": "text", "text": text }));
    }
    for att in attachments {
        if attachment_is_image(att) {
            if let Some((mime, b64)) = parse_image_data_url(&att.data_url) {
                content.push(json!({
                    "type": "image",
                    "mime_type": mime,
                    "data": b64,
                }));
            }
        } else if let Some(pdf_b64) = parse_pdf_data_url(&att.data_url) {
            content.push(json!({
                "type": "document",
                "mime_type": "application/pdf",
                "data": pdf_b64,
            }));
        } else if let Some(txt_block) = format_text_file_attachment(att) {
            content.push(json!({
                "type": "text",
                "text": txt_block,
            }));
        } else {
            let name = sanitize_attachment_filename(&att.name);
            content.push(json!({
                "type": "text",
                "text": format!("[Attached file: {name}]"),
            }));
        }
    }
    content
}

pub fn build_gemini_interactions_body(
    model: &str,
    system_prompt: &str,
    req: &ChatSendRequest,
) -> Value {
    let clean_model = normalize_legacy_model_id("gemini", model);
    let mut steps = Vec::new();
    for msg in &req.messages {
        let content = build_gemini_interaction_content(&msg.content, &msg.attachments);
        if !content.is_empty() {
            let step_type = if msg.role == "assistant" {
                "model_output"
            } else {
                "user_input"
            };
            steps.push(json!({
                "type": step_type,
                "content": content,
            }));
        }
    }

    let current_content = build_gemini_interaction_content(&req.prompt, &req.attachments);
    steps.push(json!({
        "type": "user_input",
        "content": current_content,
    }));

    let mut body = json!({
        "model": clean_model,
        "store": false,
        "stream": true,
        "input": steps,
    });
    if !system_prompt.trim().is_empty() {
        body["system_instruction"] = json!(system_prompt.trim());
    }
    body
}

fn emit_tool_reasoning(
    core: &AppCore,
    run_id: &str,
    thread_id: &str,
    message_id: &str,
    acc_reasoning: &mut String,
    line: &str,
) {
    acc_reasoning.push_str(line);
    emit_chat_stream(
        core,
        json!({
            "type": "chat_stream",
            "event": "reasoning",
            "runId": run_id,
            "threadId": thread_id,
            "messageId": message_id,
            "text": line,
        }),
    );
}

pub(super) async fn run_gemini_sse(
    client: &reqwest::Client,
    params: &ProviderTurnParams<'_>,
    api_key: &str,
    model: &str,
) -> Result<(String, Option<String>), String> {
    let mut base_body = build_gemini_interactions_body(model, params.system_prompt, params.req);
    let mut steps = base_body["input"].as_array().cloned().unwrap_or_default();
    let tools = super::tools::chat_tools_gemini();
    let mut acc_content = String::new();
    let mut acc_reasoning = String::new();

    for _round in 0..super::tools::MAX_CHAT_TOOL_ROUNDS {
        base_body["input"] = Value::Array(steps.clone());
        base_body["tools"] = Value::Array(tools.clone());

        let resp = client
            .post("https://generativelanguage.googleapis.com/v1beta/interactions")
            .header("x-goog-api-key", api_key.trim())
            .header("Api-Revision", "2026-05-20")
            .json(&base_body)
            .send()
            .await
            .map_err(|e| format!("Gemini request failed: {e}"))?;

        if !resp.status().is_success() {
            let status = resp.status();
            let text = resp.text().await.unwrap_or_default();
            return Err(extract_api_error_message("Gemini", status.as_u16(), &text));
        }

        let turn = stream_sse_turn(
            resp,
            params.core,
            params.run_id,
            params.thread_id,
            params.message_id,
            parse_gemini_sse_data,
        )
        .await?;
        super::pool::record_gemini_usage(
            api_key,
            "chat",
            model,
            turn.input_tokens,
            turn.cached_tokens,
            turn.output_tokens,
        );
        acc_content.push_str(&turn.content);
        acc_reasoning.push_str(&turn.reasoning);

        if turn.tool_calls.is_empty() {
            break;
        }

        for sig in turn.thought_signatures {
            steps.push(json!({ "type": "thought", "signature": sig }));
        }
        if !turn.content.is_empty() {
            steps.push(json!({
                "type": "model_output",
                "content": [{ "type": "text", "text": turn.content }],
            }));
        }
        for call in turn.tool_calls {
            let label = call
                .args
                .get("action")
                .and_then(Value::as_str)
                .map(|a| format!("{} ({a})", call.name))
                .unwrap_or_else(|| call.name.clone());
            emit_tool_reasoning(
                params.core,
                params.run_id,
                params.thread_id,
                params.message_id,
                &mut acc_reasoning,
                &format!("→ {label}\n"),
            );
            steps.push(json!({
                "type": "function_call",
                "id": call.id,
                "name": call.name,
                "arguments": call.args,
            }));
            let outcome = super::tools::execute_chat_tool(params.core.clone(), call.clone()).await;
            let ok = outcome
                .response
                .get("ok")
                .and_then(Value::as_bool)
                .unwrap_or(false);
            let mark = if ok { "✓" } else { "!" };
            emit_tool_reasoning(
                params.core,
                params.run_id,
                params.thread_id,
                params.message_id,
                &mut acc_reasoning,
                &format!("{mark} {}\n", outcome.summary),
            );
            let result_val = if let Some(img) = outcome.inline_image {
                json!([
                    { "type": "text", "text": outcome.response.to_string() },
                    { "type": "image", "mime_type": img.mime_type, "data": img.base64_data }
                ])
            } else {
                json!({
                    "content": [{
                        "type": "text",
                        "text": outcome.response.to_string(),
                    }]
                })
            };
            steps.push(json!({
                "type": "function_result",
                "name": call.name,
                "call_id": call.id,
                "result": result_val,
            }));
        }
    }

    Ok((
        acc_content,
        (!acc_reasoning.trim().is_empty()).then_some(acc_reasoning),
    ))
}

pub(super) async fn run_anthropic_sse(
    client: &reqwest::Client,
    params: &ProviderTurnParams<'_>,
    api_key: &str,
    model: &str,
) -> Result<(String, Option<String>), String> {
    let mut messages = Vec::new();
    for msg in &params.req.messages {
        let blocks = build_anthropic_content_blocks(&msg.content, &msg.attachments);
        if !blocks.is_empty() {
            let role = if msg.role == "assistant" {
                "assistant"
            } else {
                "user"
            };
            messages.push(json!({ "role": role, "content": blocks }));
        }
    }
    let current_blocks =
        build_anthropic_content_blocks(&params.req.prompt, &params.req.attachments);
    messages.push(json!({ "role": "user", "content": current_blocks }));

    let tools = super::tools::chat_tools_anthropic();
    let mut acc_content = String::new();
    let mut acc_reasoning = String::new();

    for _round in 0..super::tools::MAX_CHAT_TOOL_ROUNDS {
        let mut body = json!({
            "model": model,
            "max_tokens": 4096,
            "stream": true,
            "temperature": params.temperature,
            "messages": messages,
            "tools": tools,
        });
        if !params.system_prompt.trim().is_empty() {
            body["system"] = json!(params.system_prompt);
        }

        let resp = client
            .post("https://api.anthropic.com/v1/messages")
            .header("x-api-key", api_key.trim())
            .header("anthropic-version", "2023-06-01")
            .json(&body)
            .send()
            .await
            .map_err(|e| format!("Anthropic request failed: {e}"))?;

        if !resp.status().is_success() {
            let status = resp.status();
            let text = resp.text().await.unwrap_or_default();
            return Err(extract_api_error_message(
                "Anthropic",
                status.as_u16(),
                &text,
            ));
        }

        let turn = stream_sse_turn(
            resp,
            params.core,
            params.run_id,
            params.thread_id,
            params.message_id,
            parse_anthropic_sse_data,
        )
        .await?;
        acc_content.push_str(&turn.content);
        acc_reasoning.push_str(&turn.reasoning);

        if turn.tool_calls.is_empty() {
            break;
        }

        let mut assistant_blocks = Vec::new();
        if !turn.content.is_empty() {
            assistant_blocks.push(json!({ "type": "text", "text": turn.content }));
        }
        let mut user_result_blocks = Vec::new();
        for call in turn.tool_calls {
            let label = call
                .args
                .get("action")
                .and_then(Value::as_str)
                .map(|a| format!("{} ({a})", call.name))
                .unwrap_or_else(|| call.name.clone());
            emit_tool_reasoning(
                params.core,
                params.run_id,
                params.thread_id,
                params.message_id,
                &mut acc_reasoning,
                &format!("→ {label}\n"),
            );
            assistant_blocks.push(json!({
                "type": "tool_use",
                "id": call.id,
                "name": call.name,
                "input": call.args,
            }));
            let outcome = super::tools::execute_chat_tool(params.core.clone(), call.clone()).await;
            let ok = outcome
                .response
                .get("ok")
                .and_then(Value::as_bool)
                .unwrap_or(false);
            let mark = if ok { "✓" } else { "!" };
            emit_tool_reasoning(
                params.core,
                params.run_id,
                params.thread_id,
                params.message_id,
                &mut acc_reasoning,
                &format!("{mark} {}\n", outcome.summary),
            );
            let content_val = if let Some(img) = outcome.inline_image {
                json!([
                    { "type": "text", "text": outcome.response.to_string() },
                    {
                        "type": "image",
                        "source": {
                            "type": "base64",
                            "media_type": img.mime_type,
                            "data": img.base64_data,
                        }
                    }
                ])
            } else {
                json!(outcome.response.to_string())
            };
            user_result_blocks.push(json!({
                "type": "tool_result",
                "tool_use_id": call.id,
                "content": content_val,
                "is_error": !ok,
            }));
        }
        messages.push(json!({ "role": "assistant", "content": assistant_blocks }));
        messages.push(json!({ "role": "user", "content": user_result_blocks }));
    }

    Ok((
        acc_content,
        (!acc_reasoning.trim().is_empty()).then_some(acc_reasoning),
    ))
}

pub(super) fn build_anthropic_content_blocks(
    text: &str,
    attachments: &[ChatAttachment],
) -> Vec<Value> {
    let mut blocks = Vec::new();
    for att in attachments {
        if attachment_is_image(att) {
            if let Some((mime, b64)) = parse_image_data_url(&att.data_url) {
                blocks.push(json!({
                    "type": "image",
                    "source": {
                        "type": "base64",
                        "media_type": mime,
                        "data": b64,
                    }
                }));
            }
        } else if let Some(pdf_b64) = parse_pdf_data_url(&att.data_url) {
            blocks.push(json!({
                "type": "document",
                "source": {
                    "type": "base64",
                    "media_type": "application/pdf",
                    "data": pdf_b64,
                }
            }));
        } else if let Some(txt_block) = format_text_file_attachment(att) {
            blocks.push(json!({ "type": "text", "text": txt_block }));
        } else {
            let name = sanitize_attachment_filename(&att.name);
            blocks.push(json!({
                "type": "text",
                "text": format!("[Attached file: {name}]"),
            }));
        }
    }
    if !text.trim().is_empty() {
        blocks.push(json!({ "type": "text", "text": text }));
    }
    blocks
}

pub fn supports_openai_temperature(provider: &str, model: &str) -> bool {
    if provider.trim().eq_ignore_ascii_case("openai") {
        let lower = model.trim().to_ascii_lowercase();
        if lower.starts_with("gpt-6")
            || lower.starts_with("gpt-5")
            || lower.starts_with("o1")
            || lower.starts_with("o3")
            || lower.starts_with("o4")
        {
            return false;
        }
    }
    true
}

pub(super) async fn run_openai_compat_sse(
    client: &reqwest::Client,
    params: &ProviderTurnParams<'_>,
    endpoint: &str,
    api_key: &str,
    model: &str,
) -> Result<(String, Option<String>), String> {
    let mut messages = Vec::new();
    if !params.system_prompt.trim().is_empty() {
        messages.push(json!({ "role": "system", "content": params.system_prompt }));
    }
    for msg in &params.req.messages {
        let role = if msg.role == "assistant" {
            "assistant"
        } else {
            "user"
        };
        let content = build_openai_message_content(&msg.content, &msg.attachments);
        messages.push(json!({ "role": role, "content": content }));
    }
    let current_content = build_openai_message_content(&params.req.prompt, &params.req.attachments);
    messages.push(json!({ "role": "user", "content": current_content }));

    let use_tools = true;
    let tools = super::tools::chat_tools_openai();
    let mut acc_content = String::new();
    let mut acc_reasoning = String::new();

    for round in 0..super::tools::MAX_CHAT_TOOL_ROUNDS {
        let mut body = json!({
            "model": model,
            "stream": true,
            "messages": messages,
        });
        if supports_openai_temperature(params.provider, model) {
            body["temperature"] = json!(params.temperature);
        }
        if use_tools {
            body["tools"] = Value::Array(tools.clone());
        }

        let mut builder = client.post(endpoint).json(&body);
        if !api_key.trim().is_empty() {
            builder = builder.bearer_auth(api_key.trim());
        }
        if params.provider == "openrouter" {
            builder = builder
                .header("HTTP-Referer", "https://nova.local")
                .header("X-Title", "NOVA");
        }

        let resp = builder
            .send()
            .await
            .map_err(|e| format!("{} request failed: {e}", params.provider))?;

        if !resp.status().is_success() {
            let status = resp.status();
            let text = resp.text().await.unwrap_or_default();
            let lower = text.to_ascii_lowercase();
            // Gracefully fall back if a local/older model rejects `tools`
            if round == 0
                && use_tools
                && matches!(status.as_u16(), 400 | 422)
                && (params.provider == "ollama"
                    || lower.contains("does not support tools")
                    || lower.contains("tool"))
            {
                let mut fallback_body = body.clone();
                if let Some(m) = fallback_body.as_object_mut() {
                    m.remove("tools");
                }
                let mut fb = client.post(endpoint).json(&fallback_body);
                if !api_key.trim().is_empty() {
                    fb = fb.bearer_auth(api_key.trim());
                }
                if params.provider == "openrouter" {
                    fb = fb
                        .header("HTTP-Referer", "https://nova.local")
                        .header("X-Title", "NOVA");
                }
                let fb_resp = fb
                    .send()
                    .await
                    .map_err(|e| format!("{} request failed: {e}", params.provider))?;
                if !fb_resp.status().is_success() {
                    let st = fb_resp.status();
                    let tx = fb_resp.text().await.unwrap_or_default();
                    return Err(extract_api_error_message(params.provider, st.as_u16(), &tx));
                }
                let turn = stream_sse_turn(
                    fb_resp,
                    params.core,
                    params.run_id,
                    params.thread_id,
                    params.message_id,
                    |_, data| parse_openai_sse_data(data),
                )
                .await?;
                acc_content.push_str(&turn.content);
                acc_reasoning.push_str(&turn.reasoning);
                break;
            }
            return Err(extract_api_error_message(
                params.provider,
                status.as_u16(),
                &text,
            ));
        }

        let turn = stream_sse_turn(
            resp,
            params.core,
            params.run_id,
            params.thread_id,
            params.message_id,
            |_, data| parse_openai_sse_data(data),
        )
        .await?;
        acc_content.push_str(&turn.content);
        acc_reasoning.push_str(&turn.reasoning);

        if turn.tool_calls.is_empty() {
            break;
        }

        let tc_json: Vec<Value> = turn
            .tool_calls
            .iter()
            .map(|c| {
                json!({
                    "id": c.id,
                    "type": "function",
                    "function": {
                        "name": c.name,
                        "arguments": c.args.to_string(),
                    }
                })
            })
            .collect();
        messages.push(json!({
            "role": "assistant",
            "content": if turn.content.is_empty() { Value::Null } else { json!(turn.content) },
            "tool_calls": tc_json,
        }));

        let mut pending_images = Vec::new();
        for call in turn.tool_calls {
            let label = call
                .args
                .get("action")
                .and_then(Value::as_str)
                .map(|a| format!("{} ({a})", call.name))
                .unwrap_or_else(|| call.name.clone());
            emit_tool_reasoning(
                params.core,
                params.run_id,
                params.thread_id,
                params.message_id,
                &mut acc_reasoning,
                &format!("→ {label}\n"),
            );
            let outcome = super::tools::execute_chat_tool(params.core.clone(), call.clone()).await;
            let ok = outcome
                .response
                .get("ok")
                .and_then(Value::as_bool)
                .unwrap_or(false);
            let mark = if ok { "✓" } else { "!" };
            emit_tool_reasoning(
                params.core,
                params.run_id,
                params.thread_id,
                params.message_id,
                &mut acc_reasoning,
                &format!("{mark} {}\n", outcome.summary),
            );
            if let Some(img) = outcome.inline_image {
                pending_images.push(img);
            }
            messages.push(json!({
                "role": "tool",
                "tool_call_id": call.id,
                "content": outcome.response.to_string(),
            }));
        }
        if !pending_images.is_empty() {
            let labels = pending_images
                .iter()
                .map(|i| i.label.as_str())
                .collect::<Vec<_>>()
                .join(", ");
            let mut parts = vec![json!({
                "type": "text",
                "text": format!("[Attached screen capture from see_screen: {labels}]"),
            })];
            for img in pending_images {
                parts.push(json!({
                    "type": "image_url",
                    "image_url": {
                        "url": format!("data:{};base64,{}", img.mime_type, img.base64_data),
                    }
                }));
            }
            messages.push(json!({
                "role": "user",
                "content": parts,
            }));
        }
    }

    Ok((
        acc_content,
        (!acc_reasoning.trim().is_empty()).then_some(acc_reasoning),
    ))
}

pub(super) fn build_openai_message_content(text: &str, attachments: &[ChatAttachment]) -> Value {
    if attachments.is_empty() {
        return json!(text);
    }
    let has_images = attachments.iter().any(attachment_is_image);
    if !has_images {
        let mut combined = String::new();
        if !text.trim().is_empty() {
            combined.push_str(text);
        }
        for att in attachments {
            if let Some(txt_block) = format_text_file_attachment(att) {
                if !combined.is_empty() {
                    combined.push_str("\n\n");
                }
                combined.push_str(&txt_block);
            } else {
                let name = sanitize_attachment_filename(&att.name);
                if !combined.is_empty() {
                    combined.push_str("\n\n");
                }
                combined.push_str(&format!("[Attached file: {name}]"));
            }
        }
        return json!(combined);
    }
    let mut parts = Vec::new();
    if !text.trim().is_empty() {
        parts.push(json!({ "type": "text", "text": text }));
    }
    for att in attachments {
        if attachment_is_image(att) {
            parts.push(json!({
                "type": "image_url",
                "image_url": { "url": att.data_url }
            }));
        } else if let Some(txt_block) = format_text_file_attachment(att) {
            parts.push(json!({
                "type": "text",
                "text": txt_block
            }));
        } else {
            let name = sanitize_attachment_filename(&att.name);
            parts.push(json!({
                "type": "text",
                "text": format!("[Attached file: {name}]")
            }));
        }
    }
    if parts.is_empty() {
        json!(text)
    } else {
        json!(parts)
    }
}

pub async fn test_chat_provider(
    provider: &str,
    _model: Option<&str>,
    base_url: Option<&str>,
    settings: &NovaSettings,
) -> Result<(u128, String), String> {
    let normalized = provider.trim().to_ascii_lowercase();
    let started = Instant::now();

    if normalized == "cli_agy" {
        let p = adapter_for(AgentProvider::Agy)
            .resolve_cli_path()
            .ok_or_else(|| "Antigravity CLI (agy) not found.".to_string())?;
        return Ok((
            started.elapsed().as_millis(),
            format!("Antigravity CLI ready ({})", p.display()),
        ));
    }

    let secrets = load_secrets_map();
    let api_key = secrets.get(&normalized).cloned().unwrap_or_default();
    if normalized != "ollama" && api_key.trim().is_empty() {
        return Err("API key is not saved yet.".to_string());
    }

    let client = reqwest::Client::builder()
        .timeout(Duration::from_secs(15))
        .build()
        .map_err(|e| format!("HTTP client error: {e}"))?;

    match normalized.as_str() {
        "gemini" => {
            let resp = client
                .get("https://generativelanguage.googleapis.com/v1beta/models?pageSize=50")
                .header("x-goog-api-key", api_key.trim())
                .send()
                .await
                .map_err(|e| format!("Connection failed: {e}"))?;
            if !resp.status().is_success() {
                let st = resp.status().as_u16();
                let txt = resp.text().await.unwrap_or_default();
                return Err(extract_api_error_message("Gemini", st, &txt));
            }
            let count = resp
                .json::<Value>()
                .await
                .ok()
                .and_then(|v| v.get("models").and_then(Value::as_array).map(|a| a.len()));
            let msg = match count {
                Some(n) => format!("Connected to Gemini ({n} models available)."),
                None => "Connected to Gemini.".to_string(),
            };
            Ok((started.elapsed().as_millis(), msg))
        }
        "anthropic" => {
            let resp = client
                .get("https://api.anthropic.com/v1/models?limit=20")
                .header("x-api-key", api_key.trim())
                .header("anthropic-version", "2023-06-01")
                .send()
                .await
                .map_err(|e| format!("Connection failed: {e}"))?;
            if !resp.status().is_success() {
                let st = resp.status().as_u16();
                let txt = resp.text().await.unwrap_or_default();
                return Err(extract_api_error_message("Anthropic", st, &txt));
            }
            let count = resp
                .json::<Value>()
                .await
                .ok()
                .and_then(|v| v.get("data").and_then(Value::as_array).map(|a| a.len()));
            let msg = match count {
                Some(n) => format!("Connected to Anthropic ({n} models available)."),
                None => "Connected to Anthropic.".to_string(),
            };
            Ok((started.elapsed().as_millis(), msg))
        }
        "openai" | "groq" | "openrouter" | "ollama" => {
            let models_url = match normalized.as_str() {
                "openai" => "https://api.openai.com/v1/models".to_string(),
                "groq" => "https://api.groq.com/openai/v1/models".to_string(),
                "openrouter" => "https://openrouter.ai/api/v1/auth/key".to_string(),
                _ => {
                    let base = resolve_ollama_base_url(base_url, settings)?;
                    format!("{base}/models")
                }
            };
            let mut req = client.get(&models_url);
            if !api_key.trim().is_empty() {
                req = req.bearer_auth(api_key.trim());
            }
            let resp = req
                .send()
                .await
                .map_err(|e| format!("Connection failed: {e}"))?;
            if !resp.status().is_success() {
                let st = resp.status().as_u16();
                let txt = resp.text().await.unwrap_or_default();
                return Err(extract_api_error_message(&normalized, st, &txt));
            }
            Ok((
                started.elapsed().as_millis(),
                format!("Connected to {normalized}."),
            ))
        }
        _ => Err(format!("Unsupported provider '{provider}'.")),
    }
}

pub async fn list_local_models(
    base_url: Option<&str>,
    settings: &NovaSettings,
) -> Result<Vec<String>, String> {
    let base = resolve_ollama_base_url(base_url, settings)?;
    let secrets = load_secrets_map();
    let api_key = secrets.get("ollama").cloned().unwrap_or_default();

    let client = reqwest::Client::builder()
        .timeout(Duration::from_secs(6))
        .build()
        .map_err(|e| format!("HTTP client error: {e}"))?;

    let mut models = Vec::new();

    // 1. OpenAI-compatible /models (works for Ollama /v1, LM Studio, vLLM, llama.cpp)
    let mut req = client.get(format!("{base}/models"));
    if !api_key.trim().is_empty() {
        req = req.bearer_auth(api_key.trim());
    }
    if let Ok(resp) = req.send().await {
        if resp.status().is_success() {
            if let Ok(v) = resp.json::<Value>().await {
                if let Some(arr) = v.get("data").and_then(Value::as_array) {
                    for item in arr {
                        if let Some(id) = item.get("id").and_then(Value::as_str) {
                            let clean = id.trim();
                            if !clean.is_empty() && !models.iter().any(|m| m == clean) {
                                models.push(clean.to_string());
                            }
                        }
                    }
                }
            }
        }
    }

    // 2. Fallback to native Ollama /api/tags
    if models.is_empty() {
        let root = base.strip_suffix("/v1").unwrap_or(&base);
        if let Ok(resp) = client.get(format!("{root}/api/tags")).send().await {
            if resp.status().is_success() {
                if let Ok(v) = resp.json::<Value>().await {
                    if let Some(arr) = v.get("models").and_then(Value::as_array) {
                        for item in arr {
                            if let Some(name) = item.get("name").and_then(Value::as_str) {
                                let clean = name.trim();
                                if !clean.is_empty() && !models.iter().any(|m| m == clean) {
                                    models.push(clean.to_string());
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    if models.is_empty() {
        return Err(format!(
            "No models found at {base}. Make sure Ollama or LM Studio is running."
        ));
    }

    Ok(models)
}
