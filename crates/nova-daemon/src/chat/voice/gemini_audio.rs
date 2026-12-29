use super::modes::{
    validate_language_code, VoiceModePreset, DEFAULT_LIVE_MODEL, DEFAULT_LIVE_TRANSLATE_MODEL,
    DEFAULT_TRANSCRIBE_MODEL, DEFAULT_TTS_MODEL, DEFAULT_TTS_VOICE,
};
use crate::chat::sse::extract_api_error_message;
use base64::Engine;
use serde_json::{json, Value};
use std::path::Path;
use std::time::Duration;

pub(crate) const GEMINI_API_BASE: &str = "https://generativelanguage.googleapis.com";
/// Keep inline base64 payloads comfortably under the 20 MB request cap (~16 MB base64).
pub const INLINE_AUDIO_MAX_BYTES: u64 = 12 * 1024 * 1024;
/// `gemini-transcribe-1` caps speaker diarization at 15 min; split safely at 14 min.
pub const DIARIZATION_CHUNK_SECS: u64 = 14 * 60;
/// Use background execution + polling for recordings longer than 45 min.
pub const BACKGROUND_TRANSCRIBE_SECS: f64 = 45.0 * 60.0;

/// Returns configured enabled Gemini API keys in pool priority order (ready keys first,
/// cooled-down keys last-resort fallback). Never logs key material.
pub fn gemini_api_key_candidates() -> Result<Vec<(String, String)>, String> {
    crate::chat::pool::gemini_pool_candidates()
}

/// True when an error string indicates a quota / rate-limit / Free-Tier rejection worth retrying on Paid.
pub fn is_gemini_quota_error(err: &str) -> bool {
    let low = err.to_ascii_lowercase();
    [
        "429",
        "resource_exhausted",
        "quota",
        "rate limit",
        "rate_limit",
        "too many requests",
        "too_many_requests",
        "ws 1008",
        "ws 1011",
        "free tier",
    ]
    .iter()
    .any(|needle| low.contains(needle))
}

pub fn require_gemini_api_key() -> Result<String, String> {
    Ok(gemini_api_key_candidates()?.remove(0).1)
}

#[derive(Debug, Clone)]
pub struct UploadedGeminiFile {
    pub name: String,
    pub uri: String,
    pub mime_type: String,
}

/// Uploads a local audio file via the Gemini Files API resumable upload protocol and waits until ACTIVE.
pub async fn upload_gemini_file(
    client: &reqwest::Client,
    api_key: &str,
    path: &Path,
    mime_type: &str,
) -> Result<UploadedGeminiFile, String> {
    let bytes = tokio::fs::read(path)
        .await
        .map_err(|e| format!("Failed reading audio file {}: {e}", path.display()))?;
    let total_len = bytes.len();
    let display_name = path
        .file_name()
        .and_then(|n| n.to_str())
        .unwrap_or("nova-audio");

    let start_resp = client
        .post(format!("{GEMINI_API_BASE}/upload/v1beta/files"))
        .header("x-goog-api-key", api_key)
        .header("X-Goog-Upload-Protocol", "resumable")
        .header("X-Goog-Upload-Command", "start")
        .header("X-Goog-Upload-Header-Content-Length", total_len.to_string())
        .header("X-Goog-Upload-Header-Content-Type", mime_type)
        .json(&json!({ "file": { "display_name": display_name } }))
        .send()
        .await
        .map_err(|e| format!("Gemini Files upload start failed: {e}"))?;

    if !start_resp.status().is_success() {
        let st = start_resp.status().as_u16();
        let txt = start_resp.text().await.unwrap_or_default();
        return Err(extract_api_error_message("Gemini Files", st, &txt));
    }

    let upload_url = start_resp
        .headers()
        .get("x-goog-upload-url")
        .and_then(|v| v.to_str().ok())
        .map(|s| s.trim().to_string())
        .filter(|s| !s.is_empty())
        .ok_or_else(|| "Gemini Files API did not return x-goog-upload-url.".to_string())?;

    let upload_resp = client
        .post(&upload_url)
        .header("Content-Length", total_len.to_string())
        .header("X-Goog-Upload-Offset", "0")
        .header("X-Goog-Upload-Command", "upload, finalize")
        .body(bytes)
        .send()
        .await
        .map_err(|e| format!("Gemini Files upload data failed: {e}"))?;

    if !upload_resp.status().is_success() {
        let st = upload_resp.status().as_u16();
        let txt = upload_resp.text().await.unwrap_or_default();
        return Err(extract_api_error_message("Gemini Files", st, &txt));
    }

    let info: Value = upload_resp
        .json()
        .await
        .map_err(|e| format!("Invalid Gemini Files upload JSON: {e}"))?;
    let file_obj = info.get("file").unwrap_or(&info);
    let name = file_obj
        .get("name")
        .and_then(Value::as_str)
        .map(str::to_string)
        .ok_or_else(|| "Gemini Files response missing file.name.".to_string())?;
    let uri = file_obj
        .get("uri")
        .and_then(Value::as_str)
        .map(str::to_string)
        .ok_or_else(|| "Gemini Files response missing file.uri.".to_string())?;
    let resolved_mime = file_obj
        .get("mimeType")
        .or_else(|| file_obj.get("mime_type"))
        .and_then(Value::as_str)
        .unwrap_or(mime_type)
        .to_string();
    let mut state = file_obj
        .get("state")
        .and_then(Value::as_str)
        .unwrap_or("ACTIVE")
        .to_string();

    let mut attempts = 0u32;
    while state == "PROCESSING" && attempts < 120 {
        tokio::time::sleep(Duration::from_secs(2)).await;
        attempts += 1;
        let poll_resp = client
            .get(format!("{GEMINI_API_BASE}/v1beta/{name}"))
            .header("x-goog-api-key", api_key)
            .send()
            .await
            .map_err(|e| format!("Gemini Files status poll failed: {e}"))?;
        if !poll_resp.status().is_success() {
            let st = poll_resp.status().as_u16();
            let txt = poll_resp.text().await.unwrap_or_default();
            return Err(extract_api_error_message("Gemini Files", st, &txt));
        }
        let status_json: Value = poll_resp.json().await.unwrap_or_default();
        let obj = status_json.get("file").unwrap_or(&status_json);
        state = obj
            .get("state")
            .and_then(Value::as_str)
            .unwrap_or("ACTIVE")
            .to_string();
    }

    if state == "FAILED" {
        let _ = delete_gemini_file(client, api_key, &name).await;
        return Err("Gemini Files processing failed for uploaded audio.".to_string());
    }
    if state != "ACTIVE" {
        let _ = delete_gemini_file(client, api_key, &name).await;
        return Err(format!("Gemini Files timed out in state '{state}'."));
    }

    Ok(UploadedGeminiFile {
        name,
        uri,
        mime_type: resolved_mime,
    })
}

pub async fn delete_gemini_file(client: &reqwest::Client, api_key: &str, name: &str) {
    let clean = name.trim().trim_start_matches('/');
    if clean.is_empty() {
        return;
    }
    let _ = client
        .delete(format!("{GEMINI_API_BASE}/v1beta/{clean}"))
        .header("x-goog-api-key", api_key)
        .send()
        .await;
}

/// Builds the Interactions API `v1beta` body for `gemini-transcribe-1`.
pub fn build_transcribe_body(
    audio_input: Value,
    mode: &str,
    diarization: bool,
    language_codes: &[String],
    custom_vocabulary: &[String],
    source_text: Option<&str>,
    background: bool,
) -> Value {
    let mode_val = if diarization {
        json!({
            "type": "verbatim",
            "diarization_mode": "speaker"
        })
    } else if mode.eq_ignore_ascii_case("verbatim") {
        json!({ "type": "verbatim" })
    } else if let Some(src) = source_text.map(str::trim).filter(|s| !s.is_empty()) {
        json!({
            "type": "smart",
            "source_text": src
        })
    } else {
        json!("smart")
    };

    let mut transcription_config = json!({ "mode": mode_val });
    if !language_codes.is_empty() {
        transcription_config["language_codes"] = json!(language_codes);
    }
    if !custom_vocabulary.is_empty() {
        let capped: Vec<&str> = custom_vocabulary
            .iter()
            .map(|s| s.trim())
            .filter(|s| !s.is_empty())
            .take(1000)
            .collect();
        if !capped.is_empty() {
            transcription_config["custom_vocabulary"] = json!(capped);
        }
    }

    let mut body = json!({
        "model": DEFAULT_TRANSCRIBE_MODEL,
        "input": [audio_input],
        "generation_config": {
            "transcription_config": transcription_config
        }
    });
    if background {
        body["background"] = json!(true);
    }
    body
}

/// Extracts combined model text from an Interactions API unary response JSON.
pub fn extract_interaction_output_text(resp: &Value) -> String {
    let mut parts = Vec::new();
    if let Some(steps) = resp.get("steps").and_then(Value::as_array) {
        for step in steps {
            if step.get("type").and_then(Value::as_str) != Some("model_output") {
                continue;
            }
            if let Some(contents) = step.get("content").and_then(Value::as_array) {
                for item in contents {
                    if item.get("type").and_then(Value::as_str) == Some("text") {
                        if let Some(t) = item.get("text").and_then(Value::as_str) {
                            let trimmed = t.trim();
                            if !trimmed.is_empty() {
                                parts.push(trimmed.to_string());
                            }
                        }
                    }
                }
            }
        }
    }
    if !parts.is_empty() {
        return parts.join("\n");
    }
    if let Some(direct) = resp
        .get("output_text")
        .and_then(Value::as_str)
        .map(str::trim)
        .filter(|s| !s.is_empty())
    {
        return direct.to_string();
    }
    String::new()
}

/// Transcribes a single audio file (must be ≤15 min when `diarization` is true).
#[allow(clippy::too_many_arguments)]
pub async fn transcribe_audio_file(
    client: &reqwest::Client,
    api_key: &str,
    path: &Path,
    mime_type: &str,
    mode: &str,
    diarization: bool,
    language_codes: &[String],
    custom_vocabulary: &[String],
    source_text: Option<&str>,
    duration_secs: Option<f64>,
) -> Result<String, String> {
    let meta = tokio::fs::metadata(path)
        .await
        .map_err(|e| format!("Failed inspecting audio file {}: {e}", path.display()))?;
    let mut uploaded: Option<UploadedGeminiFile> = None;

    let audio_input = if meta.len() <= INLINE_AUDIO_MAX_BYTES {
        let bytes = tokio::fs::read(path)
            .await
            .map_err(|e| format!("Failed reading audio file: {e}"))?;
        let b64 = base64::engine::general_purpose::STANDARD.encode(bytes);
        json!({
            "type": "audio",
            "mime_type": mime_type,
            "data": b64,
        })
    } else {
        let file = upload_gemini_file(client, api_key, path, mime_type).await?;
        let input = json!({
            "type": "audio",
            "uri": file.uri,
            "mime_type": file.mime_type,
        });
        uploaded = Some(file);
        input
    };

    let use_background = uploaded.is_some()
        && duration_secs
            .map(|d| d >= BACKGROUND_TRANSCRIBE_SECS)
            .unwrap_or(false);
    let body = build_transcribe_body(
        audio_input,
        mode,
        diarization,
        language_codes,
        custom_vocabulary,
        source_text,
        use_background,
    );

    let result = async {
        let resp = client
            .post(format!("{GEMINI_API_BASE}/v1beta/interactions"))
            .header("x-goog-api-key", api_key)
            .json(&body)
            .send()
            .await
            .map_err(|e| format!("Gemini Transcribe request failed: {e}"))?;

        if !resp.status().is_success() {
            let st = resp.status().as_u16();
            let txt = resp.text().await.unwrap_or_default();
            return Err(extract_api_error_message("Gemini Transcribe", st, &txt));
        }

        let mut payload: Value = resp
            .json()
            .await
            .map_err(|e| format!("Invalid Gemini Transcribe JSON: {e}"))?;

        if use_background {
            let id = payload
                .get("id")
                .and_then(Value::as_str)
                .map(str::to_string)
                .ok_or_else(|| "Background transcription missing interaction id.".to_string())?;
            let mut status = payload
                .get("status")
                .and_then(Value::as_str)
                .unwrap_or("in_progress")
                .to_string();
            let mut polls = 0u32;
            while matches!(status.as_str(), "queued" | "in_progress") && polls < 360 {
                tokio::time::sleep(Duration::from_secs(5)).await;
                polls += 1;
                let poll = client
                    .get(format!("{GEMINI_API_BASE}/v1beta/interactions/{id}"))
                    .header("x-goog-api-key", api_key)
                    .send()
                    .await
                    .map_err(|e| format!("Transcription poll failed: {e}"))?;
                if !poll.status().is_success() {
                    let st = poll.status().as_u16();
                    let txt = poll.text().await.unwrap_or_default();
                    return Err(extract_api_error_message("Gemini Transcribe", st, &txt));
                }
                payload = poll
                    .json()
                    .await
                    .map_err(|e| format!("Invalid poll JSON: {e}"))?;
                status = payload
                    .get("status")
                    .and_then(Value::as_str)
                    .unwrap_or("completed")
                    .to_string();
            }
            if status == "failed" {
                let err = payload
                    .get("error")
                    .and_then(|e| e.get("message").or(Some(e)))
                    .and_then(Value::as_str)
                    .unwrap_or("Unknown failure");
                return Err(format!("Transcription failed: {err}"));
            }
            if status != "completed" {
                return Err(format!(
                    "Transcription did not complete (status: {status})."
                ));
            }
        }

        let (in_t, cache_t, out_t) = crate::chat::pool::extract_gemini_usage_tokens(&payload);
        crate::chat::pool::record_gemini_usage(
            api_key,
            "transcribe",
            DEFAULT_TRANSCRIBE_MODEL,
            in_t,
            cache_t,
            out_t,
        );
        Ok(extract_interaction_output_text(&payload))
    }
    .await;

    if let Some(file) = uploaded {
        delete_gemini_file(client, api_key, &file.name).await;
    }

    result
}

/// Builds the Interactions API `v1beta` body for Gemini 3.8 TTS (unary WAV output).
pub fn build_tts_body(model: &str, text: &str, voice: &str, style: Option<&str>) -> Value {
    let mut text_item = json!({
        "type": "text",
        "text": text,
    });
    if let Some(st) = style.map(str::trim).filter(|s| !s.is_empty()) {
        text_item["annotations"] = json!([{
            "type": "speech_metadata",
            "style": st,
        }]);
    }
    json!({
        "model": model,
        "input": [{
            "type": "user_input",
            "content": [text_item],
        }],
        "response_format": {
            "type": "audio"
        },
        "generation_config": {
            "speech_config": [
                { "voice": voice }
            ]
        }
    })
}

/// Extracts the last base64 audio block `(mime_type, data_b64)` from an Interactions API response.
pub fn extract_interaction_output_audio(resp: &Value) -> Option<(String, String)> {
    let mut found: Option<(String, String)> = None;
    if let Some(steps) = resp.get("steps").and_then(Value::as_array) {
        for step in steps {
            if step.get("type").and_then(Value::as_str) != Some("model_output") {
                continue;
            }
            if let Some(contents) = step.get("content").and_then(Value::as_array) {
                for item in contents {
                    if item.get("type").and_then(Value::as_str) == Some("audio") {
                        if let Some(data) = item.get("data").and_then(Value::as_str) {
                            if !data.is_empty() {
                                let mime = item
                                    .get("mime_type")
                                    .or_else(|| item.get("mimeType"))
                                    .and_then(Value::as_str)
                                    .unwrap_or("audio/wav")
                                    .to_string();
                                found = Some((mime, data.to_string()));
                            }
                        }
                    }
                }
            }
        }
    }
    found
}

/// Synthesizes text into WAV bytes via `gemini-3.8-flash-lite-tts` (default) or `gemini-3.8-flash-tts`.
pub async fn synthesize_speech_wav(
    client: &reqwest::Client,
    api_key: &str,
    text: &str,
    model: Option<&str>,
    voice: Option<&str>,
    style: Option<&str>,
) -> Result<(String, Vec<u8>), String> {
    let trimmed = text.trim();
    if trimmed.is_empty() {
        return Err("Text for TTS cannot be empty.".to_string());
    }
    if trimmed.chars().count() > 24_000 {
        return Err("TTS text is too long (max 24,000 characters per call).".to_string());
    }
    let model_id = model
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .unwrap_or(DEFAULT_TTS_MODEL);
    let voice_name = voice
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .unwrap_or(DEFAULT_TTS_VOICE);
    let body = build_tts_body(model_id, trimmed, voice_name, style);

    let resp = client
        .post(format!("{GEMINI_API_BASE}/v1beta/interactions"))
        .header("x-goog-api-key", api_key)
        .json(&body)
        .send()
        .await
        .map_err(|e| format!("Gemini TTS request failed: {e}"))?;

    if !resp.status().is_success() {
        let st = resp.status().as_u16();
        let txt = resp.text().await.unwrap_or_default();
        return Err(extract_api_error_message("Gemini TTS", st, &txt));
    }

    let payload: Value = resp
        .json()
        .await
        .map_err(|e| format!("Invalid Gemini TTS JSON: {e}"))?;
    let (in_t, cache_t, out_t) = crate::chat::pool::extract_gemini_usage_tokens(&payload);
    crate::chat::pool::record_gemini_usage(api_key, "tts", model_id, in_t, cache_t, out_t);
    let (mime, b64) = extract_interaction_output_audio(&payload)
        .ok_or_else(|| "Gemini TTS returned no audio data.".to_string())?;
    let bytes = base64::engine::general_purpose::STANDARD
        .decode(b64)
        .map_err(|e| format!("Failed decoding TTS audio base64: {e}"))?;
    Ok((mime, bytes))
}

/// Builds the `POST /v1beta/auth_tokens` request body for browser/GUI Live API clients.
pub fn build_ephemeral_token_body(
    mode: &VoiceModePreset,
    topic: Option<&str>,
    target_language_code: Option<&str>,
    voice: Option<&str>,
    expire_minutes: i64,
) -> Result<Value, String> {
    let now = chrono::Utc::now();
    let clamped_mins = expire_minutes.clamp(1, 60);
    let expire_time = (now + chrono::Duration::minutes(clamped_mins)).to_rfc3339();
    let new_session_expire = (now + chrono::Duration::seconds(90)).to_rfc3339();

    let setup = build_live_setup_object(mode, topic, target_language_code, voice)?;
    Ok(json!({
        "uses": 1,
        "expireTime": expire_time,
        "newSessionExpireTime": new_session_expire,
        "bidiGenerateContentSetup": setup,
    }))
}

/// Builds the shared `BidiGenerateContentSetup` JSON object (without the outer `{"setup": ...}` wrapper).
pub fn build_live_setup_object(
    mode: &VoiceModePreset,
    topic: Option<&str>,
    target_language_code: Option<&str>,
    voice: Option<&str>,
) -> Result<Value, String> {
    let mut instruction = mode.system_prompt.trim().to_string();
    if let Some(t) = topic.map(str::trim).filter(|s| !s.is_empty()) {
        if instruction.is_empty() {
            instruction = format!("Focus topic: {t}");
        } else {
            instruction = format!("{instruction}\n\nFocus topic: {t}");
        }
    }

    match mode.kind {
        super::modes::VoiceModeKind::LiveTranslate => {
            let model = mode
                .live_model
                .as_deref()
                .filter(|s| !s.trim().is_empty())
                .unwrap_or(DEFAULT_LIVE_TRANSLATE_MODEL);
            let target_raw = target_language_code
                .or(mode.target_language_code.as_deref())
                .unwrap_or("en");
            let target = validate_language_code(target_raw)?;
            let mut gen_cfg = json!({
                "responseModalities": ["AUDIO"],
                "translationConfig": {
                    "targetLanguageCode": target,
                    "echoTargetLanguage": false,
                }
            });
            // Sibling of translationConfig; omit by default to enable instant voice replication.
            if let Some(v) = voice
                .or(mode.voice.as_deref())
                .map(str::trim)
                .filter(|s| !s.is_empty())
            {
                gen_cfg["speechConfig"] = json!({
                    "voiceConfig": {
                        "prebuiltVoiceConfig": { "voiceName": v }
                    }
                });
            }
            let mut setup = json!({
                "model": format!("models/{}", model.trim_start_matches("models/")),
                "generationConfig": gen_cfg,
                "inputAudioTranscription": {},
                "outputAudioTranscription": {},
            });
            if !instruction.is_empty() {
                setup["systemInstruction"] = json!({
                    "parts": [{ "text": instruction }]
                });
            }
            Ok(setup)
        }
        _ => {
            let model = mode
                .live_model
                .as_deref()
                .filter(|s| !s.trim().is_empty())
                .unwrap_or(DEFAULT_LIVE_MODEL);
            let mut gen_cfg = json!({
                "responseModalities": ["AUDIO"],
                "thinkingConfig": {
                    "thinkingLevel": "MINIMAL"
                },
            });
            if let Some(v) = voice
                .or(mode.voice.as_deref())
                .map(str::trim)
                .filter(|s| !s.is_empty())
            {
                gen_cfg["speechConfig"] = json!({
                    "voiceConfig": {
                        "prebuiltVoiceConfig": { "voiceName": v }
                    }
                });
            }
            let transcription_langs = {
                let cfg_langs =
                    crate::chat::pool::load_voice_runtime_config().transcription_languages;
                if cfg_langs.is_empty() {
                    let env_lang = std::env::var("LC_ALL")
                        .or_else(|_| std::env::var("LANG"))
                        .ok();
                    nova_platform::capabilities::detect_language_codes_from_env(env_lang.as_deref())
                } else {
                    cfg_langs
                }
            };
            let mut setup = json!({
                "model": format!("models/{}", model.trim_start_matches("models/")),
                "generationConfig": gen_cfg,
                "realtimeInputConfig": {
                    "automaticActivityDetection": {
                        "endOfSpeechSensitivity": "END_SENSITIVITY_HIGH",
                        "silenceDurationMs": 450
                    }
                },
                "inputAudioTranscription": {
                    "languageCodes": transcription_langs.clone()
                },
                "outputAudioTranscription": {
                    "languageCodes": transcription_langs
                },
                "contextWindowCompression": {
                    "triggerTokens": 36000,
                    "slidingWindow": {
                        "targetTokens": 16000
                    }
                },
                "sessionResumption": {},
            });
            // Inject shared memory + lean voice tool routing hint into LiveTalk / Quiz (skip LiveTranslate).
            // Self-knowledge wiki is fetched on demand via `nova_knowledge` to keep Turn-1 context light.
            let with_mem = crate::chat::memory::append_memory_prompt(&instruction);
            let tool_hint = super::live_tools::live_tool_system_hint();
            let live_instruction = if with_mem.trim().is_empty() {
                tool_hint.to_string()
            } else {
                format!("{with_mem}\n\n{tool_hint}")
            };
            setup["systemInstruction"] = json!({
                "parts": [{ "text": live_instruction }]
            });
            setup["tools"] = json!([{
                "functionDeclarations": super::live_tools::live_function_declarations()
            }]);
            Ok(setup)
        }
    }
}

pub async fn create_live_ephemeral_token(
    client: &reqwest::Client,
    api_key: &str,
    mode: &VoiceModePreset,
    topic: Option<&str>,
    target_language_code: Option<&str>,
    voice: Option<&str>,
    expire_minutes: i64,
) -> Result<Value, String> {
    let body =
        build_ephemeral_token_body(mode, topic, target_language_code, voice, expire_minutes)?;
    let resp = client
        .post(format!("{GEMINI_API_BASE}/v1beta/auth_tokens"))
        .header("x-goog-api-key", api_key)
        .json(&body)
        .send()
        .await
        .map_err(|e| format!("Failed creating Live ephemeral token: {e}"))?;

    if !resp.status().is_success() {
        let st = resp.status().as_u16();
        let txt = resp.text().await.unwrap_or_default();
        return Err(extract_api_error_message("Gemini Auth Tokens", st, &txt));
    }

    let payload: Value = resp
        .json()
        .await
        .map_err(|e| format!("Invalid auth_tokens JSON: {e}"))?;
    let token_name = payload
        .get("name")
        .and_then(Value::as_str)
        .ok_or_else(|| "auth_tokens response missing token name.".to_string())?;
    let model_name = body["bidiGenerateContentSetup"]["model"]
        .as_str()
        .unwrap_or("models/gemini-live-1");
    Ok(json!({
        "token": token_name,
        "model": model_name,
        "expireTime": payload.get("expireTime").or_else(|| body.get("expireTime")),
        "newSessionExpireTime": payload.get("newSessionExpireTime").or_else(|| body.get("newSessionExpireTime")),
        "wsEndpoint": "wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContentConstrained",
    }))
}

/// One-shot unary summary via Gemini Interactions API (`gemini-3.5-flash-lite` by default to preserve quota).
pub async fn summarize_transcript_gemini(
    client: &reqwest::Client,
    api_key: &str,
    model: &str,
    system_prompt: &str,
    transcript: &str,
    extra_instructions: Option<&str>,
) -> Result<String, String> {
    let mut user_text = format!(
        "Process the following audio transcript according to your instructions:\n\n<transcript>\n{transcript}\n</transcript>"
    );
    if let Some(extra) = extra_instructions.map(str::trim).filter(|s| !s.is_empty()) {
        user_text = format!("Additional context from user: {extra}\n\n{user_text}");
    }
    let mut body = json!({
        "model": model,
        "store": false,
        "input": [{
            "type": "user_input",
            "content": [{ "type": "text", "text": user_text }]
        }]
    });
    if !system_prompt.trim().is_empty() {
        body["system_instruction"] = json!(system_prompt.trim());
    }

    let resp = client
        .post(format!("{GEMINI_API_BASE}/v1beta/interactions"))
        .header("x-goog-api-key", api_key)
        .json(&body)
        .send()
        .await
        .map_err(|e| format!("Gemini summary request failed: {e}"))?;

    if !resp.status().is_success() {
        let st = resp.status().as_u16();
        let txt = resp.text().await.unwrap_or_default();
        return Err(extract_api_error_message("Gemini Summary", st, &txt));
    }
    let payload: Value = resp
        .json()
        .await
        .map_err(|e| format!("Invalid Gemini summary JSON: {e}"))?;
    let (in_t, cache_t, out_t) = crate::chat::pool::extract_gemini_usage_tokens(&payload);
    crate::chat::pool::record_gemini_usage(api_key, "summarize", model, in_t, cache_t, out_t);
    let text = extract_interaction_output_text(&payload);
    if text.trim().is_empty() {
        return Err("Gemini returned an empty summary.".to_string());
    }
    Ok(text)
}
