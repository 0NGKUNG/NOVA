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

#[derive(Debug, PartialEq, Eq)]
pub enum SseParsedEvent {
    Delta(String),
    Reasoning(String),
    Done,
    Error(String),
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
        return vec![SseParsedEvent::Done];
    }

    if kind == "step.delta" || kind == "content.delta" {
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
        "content_block_delta" => {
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

pub(super) async fn stream_sse_response<F>(
    resp: reqwest::Response,
    core: &AppCore,
    run_id: &str,
    thread_id: &str,
    message_id: &str,
    parser: F,
) -> Result<(String, Option<String>), String>
where
    F: Fn(&str, &str) -> Vec<SseParsedEvent>,
{
    let mut byte_stream = resp.bytes_stream();
    let mut line_buf = SseLineBuffer::default();
    let mut current_event = String::new();
    let mut data_lines: Vec<String> = Vec::new();
    let mut acc_content = String::new();
    let mut acc_reasoning = String::new();

    let flush_event = |ev_name: &mut String,
                       d_lines: &mut Vec<String>,
                       acc_c: &mut String,
                       acc_r: &mut String|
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
                )? {
                    return Ok((
                        acc_content,
                        (!acc_reasoning.trim().is_empty()).then_some(acc_reasoning),
                    ));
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
    )?;

    Ok((
        acc_content,
        (!acc_reasoning.trim().is_empty()).then_some(acc_reasoning),
    ))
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
