use super::*;

/// UTF-8 safe byte buffer that splits incoming HTTP byte chunks on `\n` before decoding UTF-8.
#[derive(Default)]
pub struct SseLineBuffer {
    pub(super) buf: Vec<u8>,
}

impl SseLineBuffer {
    pub fn push_bytes(&mut self, chunk: &[u8]) -> Vec<String> {
        self.buf.extend_from_slice(chunk);
        let mut lines = Vec::new();
        while let Some(pos) = self.buf.iter().position(|&b| b == b'\n') {
            let mut raw_line: Vec<u8> = self.buf.drain(..=pos).collect();
            while matches!(raw_line.last(), Some(b'\n' | b'\r')) {
                raw_line.pop();
            }
            lines.push(String::from_utf8_lossy(&raw_line).to_string());
        }
        lines
    }

    pub fn flush_remaining(&mut self) -> Option<String> {
        if self.buf.is_empty() {
            return None;
        }
        while matches!(self.buf.last(), Some(b'\n' | b'\r')) {
            self.buf.pop();
        }
        let raw = std::mem::take(&mut self.buf);
        let s = String::from_utf8_lossy(&raw).to_string();
        if s.is_empty() {
            None
        } else {
            Some(s)
        }
    }
}

#[derive(Debug, PartialEq)]
pub enum SseParsedEvent {
    Delta(String),
    Reasoning(String),
    ToolCallStart {
        index: usize,
        id: String,
        name: String,
        initial_args: Option<Value>,
    },
    ToolCallArgsDelta {
        index: usize,
        delta: String,
    },
    ThoughtSignature(String),
    Usage {
        input: u64,
        cached: u64,
        output: u64,
    },
    Done,
    Error(String),
}

#[derive(Debug, Default)]
pub(super) struct SseTurnResult {
    pub content: String,
    pub reasoning: String,
    pub thought_signatures: Vec<String>,
    pub tool_calls: Vec<crate::chat::voice::live_tools::LiveFunctionCall>,
    pub input_tokens: u64,
    pub cached_tokens: u64,
    pub output_tokens: u64,
}

pub fn parse_openai_sse_data(data: &str) -> Vec<SseParsedEvent> {
    let trimmed = data.trim();
    if trimmed.is_empty() {
        return Vec::new();
    }
    if trimmed == "[DONE]" {
        return vec![SseParsedEvent::Done];
    }
    let Ok(val) = serde_json::from_str::<Value>(trimmed) else {
        return Vec::new();
    };
    if let Some(err_msg) = val
        .get("error")
        .and_then(|e| e.get("message").or(Some(e)))
        .and_then(Value::as_str)
        .filter(|s| !s.trim().is_empty())
    {
        return vec![SseParsedEvent::Error(err_msg.trim().to_string())];
    }
    let mut out = Vec::new();
    if let Some(choices) = val.get("choices").and_then(Value::as_array) {
        for ch in choices {
            if let Some(delta) = ch.get("delta") {
                if let Some(r) = delta
                    .get("reasoning_content")
                    .or_else(|| delta.get("reasoning"))
                    .and_then(Value::as_str)
                {
                    if !r.is_empty() {
                        out.push(SseParsedEvent::Reasoning(r.to_string()));
                    }
                }
                if let Some(c) = delta.get("content").and_then(Value::as_str) {
                    if !c.is_empty() {
                        out.push(SseParsedEvent::Delta(c.to_string()));
                    }
                }
                if let Some(tcs) = delta.get("tool_calls").and_then(Value::as_array) {
                    for (pos, tc) in tcs.iter().enumerate() {
                        let idx = tc
                            .get("index")
                            .and_then(Value::as_u64)
                            .unwrap_or(pos as u64) as usize;
                        let id = tc
                            .get("id")
                            .and_then(Value::as_str)
                            .unwrap_or("")
                            .to_string();
                        let fn_obj = tc.get("function");
                        let name = fn_obj
                            .and_then(|f| f.get("name"))
                            .and_then(Value::as_str)
                            .unwrap_or("")
                            .to_string();
                        if !id.is_empty() || !name.is_empty() {
                            out.push(SseParsedEvent::ToolCallStart {
                                index: idx,
                                id,
                                name,
                                initial_args: None,
                            });
                        }
                        if let Some(arg_chunk) = fn_obj
                            .and_then(|f| f.get("arguments"))
                            .and_then(Value::as_str)
                        {
                            if !arg_chunk.is_empty() {
                                out.push(SseParsedEvent::ToolCallArgsDelta {
                                    index: idx,
                                    delta: arg_chunk.to_string(),
                                });
                            }
                        }
                    }
                }
            }
        }
    }
    out
}

pub fn parse_gemini_sse_data(event_name: &str, data: &str) -> Vec<SseParsedEvent> {
    let trimmed = data.trim();
    if trimmed.is_empty() {
        return Vec::new();
    }
    if trimmed == "[DONE]" {
        return vec![SseParsedEvent::Done];
    }
    let Ok(val) = serde_json::from_str::<Value>(trimmed) else {
        return Vec::new();
    };
    let kind = val
        .get("event_type")
        .and_then(Value::as_str)
        .unwrap_or(event_name);

    if kind == "error" || val.get("error").is_some() {
        let msg = val
            .get("error")
            .and_then(|e| e.get("message").or(Some(e)))
            .and_then(Value::as_str)
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .unwrap_or("Gemini streaming error");
        return vec![SseParsedEvent::Error(msg.to_string())];
    }

    if kind == "interaction.completed" {
        let mut done_events = Vec::new();
        let (input, cached, output) = super::pool::extract_gemini_usage_tokens(&val);
        if input > 0 || cached > 0 || output > 0 {
            done_events.push(SseParsedEvent::Usage {
                input,
                cached,
                output,
            });
        }
        done_events.push(SseParsedEvent::Done);
        return done_events;
    }

    if val.get("usage").is_some()
        || val
            .get("interaction")
            .and_then(|i| i.get("usage"))
            .is_some()
        || val.get("usageMetadata").is_some()
    {
        let (input, cached, output) = super::pool::extract_gemini_usage_tokens(&val);
        if input > 0 || cached > 0 || output > 0 {
            return vec![SseParsedEvent::Usage {
                input,
                cached,
                output,
            }];
        }
    }

    if kind == "step.start" {
        let idx = val.get("index").and_then(Value::as_u64).unwrap_or(0) as usize;
        if let Some(step) = val.get("step") {
            if step.get("type").and_then(Value::as_str) == Some("function_call") {
                let id = step
                    .get("id")
                    .and_then(Value::as_str)
                    .unwrap_or("")
                    .to_string();
                let name = step
                    .get("name")
                    .and_then(Value::as_str)
                    .unwrap_or("")
                    .to_string();
                let initial_args = step
                    .get("arguments")
                    .filter(|v| v.as_object().map(|m| !m.is_empty()).unwrap_or(false))
                    .cloned();
                return vec![SseParsedEvent::ToolCallStart {
                    index: idx,
                    id,
                    name,
                    initial_args,
                }];
            }
        }
        return Vec::new();
    }

    if kind == "step.delta" || kind == "content.delta" {
        let idx = val.get("index").and_then(Value::as_u64).unwrap_or(0) as usize;
        if let Some(delta) = val.get("delta") {
            let delta_type = delta.get("type").and_then(Value::as_str).unwrap_or("");
            if delta_type == "text" {
                if let Some(t) = delta.get("text").and_then(Value::as_str) {
                    if !t.is_empty() {
                        return vec![SseParsedEvent::Delta(t.to_string())];
                    }
                }
            } else if delta_type == "thought_summary" {
                if let Some(t) = delta
                    .get("content")
                    .and_then(|c| c.get("text"))
                    .or_else(|| delta.get("text"))
                    .or_else(|| delta.get("thought_summary"))
                    .and_then(Value::as_str)
                {
                    if !t.is_empty() {
                        return vec![SseParsedEvent::Reasoning(t.to_string())];
                    }
                }
            } else if delta_type == "arguments_delta" {
                if let Some(arg_s) = delta.get("arguments").and_then(Value::as_str) {
                    if !arg_s.is_empty() {
                        return vec![SseParsedEvent::ToolCallArgsDelta {
                            index: idx,
                            delta: arg_s.to_string(),
                        }];
                    }
                }
            } else if delta_type == "thought_signature" {
                if let Some(sig) = delta.get("signature").and_then(Value::as_str) {
                    if !sig.is_empty() {
                        return vec![SseParsedEvent::ThoughtSignature(sig.to_string())];
                    }
                }
            }
        }
        return Vec::new();
    }

    let mut out = Vec::new();
    if let Some(parts) = val
        .get("candidates")
        .and_then(Value::as_array)
        .and_then(|arr| arr.first())
        .and_then(|c| c.get("content"))
        .and_then(|c| c.get("parts"))
        .and_then(Value::as_array)
    {
        for part in parts {
            let is_thought = part
                .get("thought")
                .and_then(Value::as_bool)
                .unwrap_or(false);
            if let Some(text) = part.get("text").and_then(Value::as_str) {
                if !text.is_empty() {
                    if is_thought {
                        out.push(SseParsedEvent::Reasoning(text.to_string()));
                    } else {
                        out.push(SseParsedEvent::Delta(text.to_string()));
                    }
                }
            }
        }
    }
    out
}

pub fn parse_anthropic_sse_data(event_name: &str, data: &str) -> Vec<SseParsedEvent> {
    let trimmed = data.trim();
    if trimmed.is_empty() {
        return Vec::new();
    }
    let Ok(val) = serde_json::from_str::<Value>(trimmed) else {
        return Vec::new();
    };
    let kind = if !event_name.is_empty() {
        event_name
    } else {
        val.get("type").and_then(Value::as_str).unwrap_or("")
    };
    match kind {
        "content_block_start" => {
            let idx = val.get("index").and_then(Value::as_u64).unwrap_or(0) as usize;
            if let Some(cb) = val.get("content_block") {
                if cb.get("type").and_then(Value::as_str) == Some("tool_use") {
                    let id = cb
                        .get("id")
                        .and_then(Value::as_str)
                        .unwrap_or("")
                        .to_string();
                    let name = cb
                        .get("name")
                        .and_then(Value::as_str)
                        .unwrap_or("")
                        .to_string();
                    let initial_args = cb
                        .get("input")
                        .filter(|v| v.as_object().map(|m| !m.is_empty()).unwrap_or(false))
                        .cloned();
                    return vec![SseParsedEvent::ToolCallStart {
                        index: idx,
                        id,
                        name,
                        initial_args,
                    }];
                }
            }
            Vec::new()
        }
        "content_block_delta" => {
            let idx = val.get("index").and_then(Value::as_u64).unwrap_or(0) as usize;
            let delta = val.get("delta");
            let delta_type = delta
                .and_then(|d| d.get("type"))
                .and_then(Value::as_str)
                .unwrap_or("");
            if delta_type == "thinking_delta" {
                if let Some(t) = delta
                    .and_then(|d| d.get("thinking"))
                    .and_then(Value::as_str)
                {
                    if !t.is_empty() {
                        return vec![SseParsedEvent::Reasoning(t.to_string())];
                    }
                }
            } else if delta_type == "input_json_delta" {
                if let Some(pj) = delta
                    .and_then(|d| d.get("partial_json"))
                    .and_then(Value::as_str)
                {
                    if !pj.is_empty() {
                        return vec![SseParsedEvent::ToolCallArgsDelta {
                            index: idx,
                            delta: pj.to_string(),
                        }];
                    }
                }
            } else if let Some(t) = delta.and_then(|d| d.get("text")).and_then(Value::as_str) {
                if !t.is_empty() {
                    return vec![SseParsedEvent::Delta(t.to_string())];
                }
            }
            Vec::new()
        }
        "message_stop" => vec![SseParsedEvent::Done],
        "error" => {
            let msg = val
                .get("error")
                .and_then(|e| e.get("message"))
                .and_then(Value::as_str)
                .unwrap_or("Anthropic streaming error");
            vec![SseParsedEvent::Error(msg.to_string())]
        }
        _ => Vec::new(),
    }
}

#[derive(Default)]
struct ToolCallAcc {
    id: String,
    name: String,
    initial_args: Option<Value>,
    args_buf: String,
}

fn finalize_tool_calls(
    acc_map: BTreeMap<usize, ToolCallAcc>,
) -> Vec<crate::chat::voice::live_tools::LiveFunctionCall> {
    acc_map
        .into_iter()
        .filter_map(|(idx, tc)| {
            if tc.name.trim().is_empty() {
                return None;
            }
            let args = if !tc.args_buf.trim().is_empty() {
                serde_json::from_str::<Value>(&tc.args_buf)
                    .ok()
                    .or(tc.initial_args)
                    .unwrap_or_else(|| json!({}))
            } else {
                tc.initial_args.unwrap_or_else(|| json!({}))
            };
            let id = if tc.id.trim().is_empty() {
                format!("call_{idx}")
            } else {
                tc.id
            };
            Some(crate::chat::voice::live_tools::LiveFunctionCall {
                id,
                name: tc.name,
                args,
            })
        })
        .collect()
}

pub(super) async fn stream_sse_turn<F>(
    resp: reqwest::Response,
    core: &AppCore,
    run_id: &str,
    thread_id: &str,
    message_id: &str,
    parser: F,
) -> Result<SseTurnResult, String>
where
    F: Fn(&str, &str) -> Vec<SseParsedEvent>,
{
    let mut byte_stream = resp.bytes_stream();
    let mut line_buf = SseLineBuffer::default();
    let mut current_event = String::new();
    let mut data_lines: Vec<String> = Vec::new();
    let mut acc_content = String::new();
    let mut acc_reasoning = String::new();
    let mut thought_sigs: Vec<String> = Vec::new();
    let mut tool_acc: BTreeMap<usize, ToolCallAcc> = BTreeMap::new();
    let mut usage_acc = (0u64, 0u64, 0u64);

    let flush_event = |ev_name: &mut String,
                       d_lines: &mut Vec<String>,
                       acc_c: &mut String,
                       acc_r: &mut String,
                       sigs: &mut Vec<String>,
                       t_acc: &mut BTreeMap<usize, ToolCallAcc>,
                       u_acc: &mut (u64, u64, u64)|
     -> Result<bool, String> {
        if d_lines.is_empty() {
            ev_name.clear();
            return Ok(false);
        }
        let joined = d_lines.join("\n");
        d_lines.clear();
        let parsed = parser(ev_name, &joined);
        ev_name.clear();

        for item in parsed {
            match item {
                SseParsedEvent::Delta(delta) => {
                    acc_c.push_str(&delta);
                    emit_chat_stream(
                        core,
                        json!({
                            "type": "chat_stream",
                            "event": "delta",
                            "runId": run_id,
                            "threadId": thread_id,
                            "messageId": message_id,
                            "delta": delta,
                        }),
                    );
                }
                SseParsedEvent::Reasoning(text) => {
                    acc_r.push_str(&text);
                    emit_chat_stream(
                        core,
                        json!({
                            "type": "chat_stream",
                            "event": "reasoning",
                            "runId": run_id,
                            "threadId": thread_id,
                            "messageId": message_id,
                            "text": text,
                        }),
                    );
                }
                SseParsedEvent::ToolCallStart {
                    index,
                    id,
                    name,
                    initial_args,
                } => {
                    let entry = t_acc.entry(index).or_default();
                    if !id.is_empty() {
                        entry.id = id;
                    }
                    if !name.is_empty() {
                        entry.name = name;
                    }
                    if initial_args.is_some() {
                        entry.initial_args = initial_args;
                    }
                }
                SseParsedEvent::ToolCallArgsDelta { index, delta } => {
                    t_acc.entry(index).or_default().args_buf.push_str(&delta);
                }
                SseParsedEvent::ThoughtSignature(sig) => {
                    if !sig.is_empty() {
                        sigs.push(sig);
                    }
                }
                SseParsedEvent::Usage {
                    input,
                    cached,
                    output,
                } => {
                    u_acc.0 = u_acc.0.max(input);
                    u_acc.1 = u_acc.1.max(cached);
                    u_acc.2 = u_acc.2.max(output);
                }
                SseParsedEvent::Done => return Ok(true),
                SseParsedEvent::Error(err) => return Err(err),
            }
        }
        Ok(false)
    };

    while let Some(chunk_res) = byte_stream.next().await {
        let chunk = chunk_res.map_err(|e| format!("Stream read error: {e}"))?;
        for line in line_buf.push_bytes(&chunk) {
            if line.is_empty() {
                if flush_event(
                    &mut current_event,
                    &mut data_lines,
                    &mut acc_content,
                    &mut acc_reasoning,
                    &mut thought_sigs,
                    &mut tool_acc,
                    &mut usage_acc,
                )? {
                    return Ok(SseTurnResult {
                        content: acc_content,
                        reasoning: acc_reasoning,
                        thought_signatures: thought_sigs,
                        tool_calls: finalize_tool_calls(tool_acc),
                        input_tokens: usage_acc.0,
                        cached_tokens: usage_acc.1,
                        output_tokens: usage_acc.2,
                    });
                }
            } else if let Some(ev) = line.strip_prefix("event:") {
                current_event = ev.trim().to_string();
            } else if let Some(data) = line.strip_prefix("data:") {
                data_lines.push(data.trim_start().to_string());
            }
        }
    }

    if let Some(tail) = line_buf.flush_remaining() {
        if let Some(data) = tail.strip_prefix("data:") {
            data_lines.push(data.trim_start().to_string());
        }
    }
    let _ = flush_event(
        &mut current_event,
        &mut data_lines,
        &mut acc_content,
        &mut acc_reasoning,
        &mut thought_sigs,
        &mut tool_acc,
        &mut usage_acc,
    )?;

    Ok(SseTurnResult {
        content: acc_content,
        reasoning: acc_reasoning,
        thought_signatures: thought_sigs,
        tool_calls: finalize_tool_calls(tool_acc),
        input_tokens: usage_acc.0,
        cached_tokens: usage_acc.1,
        output_tokens: usage_acc.2,
    })
}

pub(super) fn extract_api_error_message(provider: &str, status: u16, body: &str) -> String {
    if let Ok(v) = serde_json::from_str::<Value>(body) {
        if let Some(msg) = v
            .get("error")
            .and_then(|e| e.get("message").or(Some(e)))
            .or_else(|| v.get("message"))
            .and_then(Value::as_str)
            .map(str::trim)
            .filter(|s| !s.is_empty())
        {
            return format!("{provider} ({status}): {msg}");
        }
    }
    let snippet: String = body.trim().chars().take(220).collect();
    if snippet.is_empty() {
        format!("{provider} returned HTTP {status}")
    } else {
        format!("{provider} ({status}): {snippet}")
    }
}

#[cfg(test)]
mod tool_sse_tests {
    use super::*;

    #[test]
    fn parses_gemini_openai_and_anthropic_tool_call_events() {
        let g_start = parse_gemini_sse_data(
            "step.start",
            r#"{"index":2,"step":{"id":"fc1","type":"function_call","name":"notch_focus","arguments":{}}}"#,
        );
        assert!(matches!(
            g_start.first(),
            Some(SseParsedEvent::ToolCallStart { index: 2, id, name, .. }) if id == "fc1" && name == "notch_focus"
        ));
        let g_delta = parse_gemini_sse_data(
            "step.delta",
            r#"{"index":2,"delta":{"type":"arguments_delta","arguments":"{\"action\":\"status\"}"}}"#,
        );
        assert!(matches!(
            g_delta.first(),
            Some(SseParsedEvent::ToolCallArgsDelta { index: 2, delta }) if delta.contains("status")
        ));

        let o_tc = parse_openai_sse_data(
            r#"{"choices":[{"delta":{"tool_calls":[{"index":0,"id":"call_9","function":{"name":"nova_knowledge","arguments":"{\"topic\":"}}]}}]}"#,
        );
        assert_eq!(o_tc.len(), 2);

        let a_start = parse_anthropic_sse_data(
            "content_block_start",
            r#"{"index":1,"content_block":{"type":"tool_use","id":"toolu_1","name":"notch_monitor","input":{}}}"#,
        );
        assert!(matches!(
            a_start.first(),
            Some(SseParsedEvent::ToolCallStart { index: 1, id, name, .. }) if id == "toolu_1" && name == "notch_monitor"
        ));
        let a_delta = parse_anthropic_sse_data(
            "content_block_delta",
            r#"{"index":1,"delta":{"type":"input_json_delta","partial_json":"{\"action\":\"summary\"}"}}"#,
        );
        assert!(matches!(
            a_delta.first(),
            Some(SseParsedEvent::ToolCallArgsDelta { index: 1, delta }) if delta.contains("summary")
        ));

        let g_done = parse_gemini_sse_data(
            "interaction.completed",
            r#"{"event_type":"interaction.completed","usage":{"total_input_tokens":512,"total_cached_tokens":128,"total_output_tokens":64}}"#,
        );
        assert_eq!(g_done.len(), 2);
        assert!(matches!(
            g_done.first(),
            Some(SseParsedEvent::Usage {
                input: 512,
                cached: 128,
                output: 64
            })
        ));
        assert!(matches!(g_done.last(), Some(SseParsedEvent::Done)));
    }
}
