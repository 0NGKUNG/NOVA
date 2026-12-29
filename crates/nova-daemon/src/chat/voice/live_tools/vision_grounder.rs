use super::screen::{
    build_grim_geometry, compute_zoom_region, run_grim_jpeg, CaptureRegion, GrimTarget,
};
use crate::chat::pool::{gemini_pool_ready_candidates, mark_gemini_key_quota_hit};
use crate::chat::sse::extract_api_error_message;
use crate::chat::voice::gemini_audio::{
    extract_interaction_output_text, is_gemini_quota_error, GEMINI_API_BASE,
};
use base64::Engine;
use serde_json::{json, Value};
use std::collections::HashMap;
use std::future::Future;
use std::sync::{Mutex, OnceLock};
use std::time::{Duration, Instant};

const PRIMARY_VISION_MODEL: &str = "gemini-3.5-flash-lite";
const SECONDARY_VISION_MODEL: &str = "gemini-3.1-flash-lite";
const FALLBACK_VISION_MODEL: &str = "gemini-helium";
const VISION_MODELS: [&str; 3] = [
    PRIMARY_VISION_MODEL,
    SECONDARY_VISION_MODEL,
    FALLBACK_VISION_MODEL,
];
const VISION_TIMEOUT_SECS: u64 = 7;
const VISION_MODEL_COOLDOWN_SECS: u64 = 180;

fn vision_model_cooldowns() -> &'static Mutex<HashMap<String, Instant>> {
    static STORE: OnceLock<Mutex<HashMap<String, Instant>>> = OnceLock::new();
    STORE.get_or_init(|| Mutex::new(HashMap::new()))
}

fn ordered_vision_models_from(
    cooldowns: &HashMap<String, Instant>,
    now: Instant,
) -> Vec<&'static str> {
    let mut ready = Vec::with_capacity(VISION_MODELS.len());
    let mut cooled = Vec::new();
    for m in VISION_MODELS {
        if cooldowns.get(m).is_some_and(|until| *until > now) {
            cooled.push(m);
        } else {
            ready.push(m);
        }
    }
    ready.extend(cooled);
    ready
}

fn ordered_vision_models() -> Vec<&'static str> {
    let now = Instant::now();
    let map = vision_model_cooldowns()
        .lock()
        .map(|g| g.clone())
        .unwrap_or_default();
    ordered_vision_models_from(&map, now)
}

fn is_model_overload_error(status: u16, msg: &str) -> bool {
    if status == 503 || status == 500 {
        return true;
    }
    let low = msg.to_ascii_lowercase();
    low.contains("high demand") || low.contains("overloaded") || low.contains("unavailable")
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct GroundedTarget {
    pub found: bool,
    pub box_2d: Option<[i64; 4]>, // [ymin, xmin, ymax, xmax] in 0..1000
    pub norm_cx: i64,
    pub norm_cy: i64,
    pub logical_x: i64,
    pub logical_y: i64,
    pub label: String,
    pub element_type: String,
    pub confidence: String,
    pub destructive: bool,
    pub reason: String,
    pub zoomed: bool,
    pub model: String,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ScreenItem {
    pub index: u32,
    pub label: String,
    pub kind: String,
    pub position: String,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ScreenAnalysis {
    pub summary: String,
    pub answer: String,
    pub items: Vec<ScreenItem>,
    pub model: String,
}

impl ScreenAnalysis {
    pub fn to_json(&self) -> Value {
        let items_json: Vec<Value> = self
            .items
            .iter()
            .map(|it| {
                json!({
                    "index": it.index,
                    "label": it.label,
                    "kind": it.kind,
                    "position": it.position,
                })
            })
            .collect();
        json!({
            "summary": self.summary,
            "answer": self.answer,
            "items": items_json,
            "model": self.model,
        })
    }
}

fn vision_http_client() -> Result<&'static reqwest::Client, String> {
    static CLIENT: OnceLock<Result<reqwest::Client, String>> = OnceLock::new();
    CLIENT
        .get_or_init(|| {
            reqwest::Client::builder()
                .timeout(Duration::from_secs(VISION_TIMEOUT_SECS))
                .build()
                .map_err(|e| format!("Failed building vision HTTP client: {e}"))
        })
        .as_ref()
        .map_err(Clone::clone)
}

fn run_async<F: Future + Send>(fut: F) -> F::Output
where
    F::Output: Send,
{
    match tokio::runtime::Handle::try_current() {
        Ok(handle) if handle.runtime_flavor() == tokio::runtime::RuntimeFlavor::MultiThread => {
            tokio::task::block_in_place(|| handle.block_on(fut))
        }
        Ok(_) => std::thread::scope(|s| {
            s.spawn(move || {
                let rt = tokio::runtime::Builder::new_current_thread()
                    .enable_all()
                    .build()
                    .expect("failed to create temporary tokio runtime for vision grounding");
                rt.block_on(fut)
            })
            .join()
            .expect("vision grounding thread panicked")
        }),
        Err(_) => {
            let rt = tokio::runtime::Builder::new_current_thread()
                .enable_all()
                .build()
                .expect("failed to create temporary tokio runtime for vision grounding");
            rt.block_on(fut)
        }
    }
}

/// Strips optional Markdown code fences and parses the first JSON object cleanly.
pub fn parse_json_object_tolerant(raw: &str) -> Result<Value, String> {
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return Err("Vision model returned empty output.".to_string());
    }
    let stripped = if let Some(rest) = trimmed.strip_prefix("```") {
        let after_lang = rest.split_once('\n').map(|(_, body)| body).unwrap_or(rest);
        after_lang
            .trim()
            .strip_suffix("```")
            .unwrap_or(after_lang)
            .trim()
    } else {
        trimmed
    };
    if let Ok(v) = serde_json::from_str::<Value>(stripped) {
        if v.is_object() {
            return Ok(v);
        }
    }
    if let (Some(start), Some(end)) = (stripped.find('{'), stripped.rfind('}')) {
        if start < end {
            if let Ok(v) = serde_json::from_str::<Value>(&stripped[start..=end]) {
                if v.is_object() {
                    return Ok(v);
                }
            }
        }
    }
    Err("Vision model did not return valid JSON object.".to_string())
}

pub fn parse_grounded_box_json(
    val: &Value,
    region: CaptureRegion,
    model: &str,
) -> Result<GroundedTarget, String> {
    if region.width <= 0 || region.height <= 0 {
        return Err("Capture region has invalid dimensions.".to_string());
    }
    let found = val.get("found").and_then(Value::as_bool).unwrap_or(false);
    let label = val
        .get("label")
        .and_then(Value::as_str)
        .unwrap_or("")
        .trim()
        .to_string();
    let element_type = val
        .get("element_type")
        .and_then(Value::as_str)
        .unwrap_or("")
        .trim()
        .to_string();
    let confidence = val
        .get("confidence")
        .and_then(Value::as_str)
        .unwrap_or("low")
        .trim()
        .to_ascii_lowercase();
    let destructive = val
        .get("destructive")
        .and_then(Value::as_bool)
        .unwrap_or(false);
    let reason = val
        .get("reason")
        .and_then(Value::as_str)
        .unwrap_or("")
        .trim()
        .to_string();

    if !found {
        return Ok(GroundedTarget {
            found: false,
            box_2d: None,
            norm_cx: 0,
            norm_cy: 0,
            logical_x: 0,
            logical_y: 0,
            label,
            element_type,
            confidence,
            destructive,
            reason: if reason.is_empty() {
                "Target not visible on screen.".to_string()
            } else {
                reason
            },
            zoomed: false,
            model: model.to_string(),
        });
    }

    let arr = val
        .get("box_2d")
        .and_then(Value::as_array)
        .filter(|a| a.len() == 4)
        .ok_or_else(|| "Vision response missing valid 4-element box_2d.".to_string())?;
    let ymin = arr[0]
        .as_f64()
        .map(|n| n.round() as i64)
        .ok_or_else(|| "box_2d[0] (ymin) is not a number.".to_string())?;
    let xmin = arr[1]
        .as_f64()
        .map(|n| n.round() as i64)
        .ok_or_else(|| "box_2d[1] (xmin) is not a number.".to_string())?;
    let ymax = arr[2]
        .as_f64()
        .map(|n| n.round() as i64)
        .ok_or_else(|| "box_2d[2] (ymax) is not a number.".to_string())?;
    let xmax = arr[3]
        .as_f64()
        .map(|n| n.round() as i64)
        .ok_or_else(|| "box_2d[3] (xmax) is not a number.".to_string())?;

    if !(0..=1000).contains(&ymin)
        || !(0..=1000).contains(&xmin)
        || !(0..=1000).contains(&ymax)
        || !(0..=1000).contains(&xmax)
    {
        return Err(format!(
            "box_2d coordinates out of 0..1000 bounds: [{ymin}, {xmin}, {ymax}, {xmax}]"
        ));
    }
    if ymin >= ymax || xmin >= xmax {
        return Err(format!(
            "box_2d has empty or inverted area: [{ymin}, {xmin}, {ymax}, {xmax}]"
        ));
    }

    let norm_cx = ((xmin + xmax) as f64 / 2.0).round() as i64;
    let norm_cy = ((ymin + ymax) as f64 / 2.0).round() as i64;
    let logical_x = (region.origin_x
        + ((norm_cx as f64 / 1000.0) * region.width as f64).round() as i64)
        .clamp(region.origin_x, region.origin_x + region.width - 1);
    let logical_y = (region.origin_y
        + ((norm_cy as f64 / 1000.0) * region.height as f64).round() as i64)
        .clamp(region.origin_y, region.origin_y + region.height - 1);

    Ok(GroundedTarget {
        found: true,
        box_2d: Some([ymin, xmin, ymax, xmax]),
        norm_cx,
        norm_cy,
        logical_x,
        logical_y,
        label,
        element_type,
        confidence,
        destructive,
        reason,
        zoomed: false,
        model: model.to_string(),
    })
}

fn should_retry_with_fallback(status: u16, err: &str) -> bool {
    let low = err.to_ascii_lowercase();
    status == 429
        || status == 404
        || status >= 500
        || is_gemini_quota_error(err)
        || low.contains("model") && (low.contains("not found") || low.contains("unsupported"))
}

async fn call_vision_json_async(
    jpeg: &[u8],
    prompt: &str,
    schema: Value,
) -> Result<(Value, String), String> {
    let candidates = gemini_pool_ready_candidates()?;
    let client = vision_http_client()?;
    let b64 = base64::engine::general_purpose::STANDARD.encode(jpeg);
    let models = ordered_vision_models();

    let mut last_err = String::from("No vision attempt succeeded.");
    for (tier_label, api_key) in &candidates {
        for &model in &models {
            let gen_cfg = if model == "gemini-helium" {
                json!({
                    "temperature": 0.0,
                    "thinking_level": "minimal"
                })
            } else {
                json!({
                    "temperature": 0.0
                })
            };
            let body = json!({
                "model": model,
                "store": false,
                "generation_config": gen_cfg,
                "input": [
                    { "type": "text", "text": prompt },
                    {
                        "type": "image",
                        "data": b64,
                        "mime_type": "image/jpeg"
                    }
                ],
                "response_format": {
                    "type": "text",
                    "mime_type": "application/json",
                    "schema": schema
                }
            });

            let resp = match client
                .post(format!("{GEMINI_API_BASE}/v1beta/interactions"))
                .header("x-goog-api-key", api_key)
                .json(&body)
                .send()
                .await
            {
                Ok(r) => r,
                Err(e) => {
                    last_err = format!("Vision request error ({model}, {tier_label}): {e}");
                    eprintln!("[nova-vision] {last_err}");
                    continue;
                }
            };

            let status = resp.status().as_u16();
            if !resp.status().is_success() {
                let txt = resp.text().await.unwrap_or_default();
                let msg = extract_api_error_message("Gemini Vision", status, &txt);
                if status == 429 || is_gemini_quota_error(&msg) {
                    mark_gemini_key_quota_hit(api_key, &msg);
                    last_err = format!("{model} ({tier_label}): {msg}");
                    eprintln!("[nova-vision] failed {last_err}");
                    // Key itself hit quota/cap — skip remaining models on this key immediately.
                    break;
                }
                last_err = format!("{model} ({tier_label}): {msg}");
                eprintln!("[nova-vision] failed {last_err}");
                if is_model_overload_error(status, &msg) {
                    if let Ok(mut cd) = vision_model_cooldowns().lock() {
                        cd.insert(
                            model.to_string(),
                            Instant::now() + Duration::from_secs(VISION_MODEL_COOLDOWN_SECS),
                        );
                    }
                }
                if should_retry_with_fallback(status, &msg) {
                    continue;
                }
                return Err(last_err);
            }

            let payload: Value = match resp.json().await {
                Ok(v) => v,
                Err(e) => {
                    last_err = format!("Invalid Gemini Vision JSON ({model}): {e}");
                    continue;
                }
            };
            if let Ok(mut cd) = vision_model_cooldowns().lock() {
                cd.remove(model);
            }
            let (in_t, cache_t, out_t) = crate::chat::pool::extract_gemini_usage_tokens(&payload);
            crate::chat::pool::record_gemini_usage(api_key, "vision", model, in_t, cache_t, out_t);
            let out_text = extract_interaction_output_text(&payload);
            let parsed = parse_json_object_tolerant(&out_text)?;
            return Ok((parsed, model.to_string()));
        }
    }

    Err(last_err)
}

fn grounding_schema() -> Value {
    json!({
        "type": "object",
        "properties": {
            "found": { "type": "boolean" },
            "box_2d": {
                "type": "array",
                "items": { "type": "integer" },
                "minItems": 4,
                "maxItems": 4
            },
            "label": { "type": "string" },
            "element_type": { "type": "string" },
            "confidence": { "type": "string", "enum": ["high", "medium", "low"] },
            "destructive": { "type": "boolean" },
            "reason": { "type": "string" }
        },
        "required": ["found", "box_2d", "label", "element_type", "confidence", "destructive", "reason"]
    })
}

fn analysis_schema() -> Value {
    json!({
        "type": "object",
        "properties": {
            "summary": { "type": "string" },
            "answer": { "type": "string" },
            "items": {
                "type": "array",
                "items": {
                    "type": "object",
                    "properties": {
                        "index": { "type": "integer" },
                        "label": { "type": "string" },
                        "kind": { "type": "string" },
                        "position": { "type": "string" }
                    },
                    "required": ["index", "label", "kind", "position"]
                }
            }
        },
        "required": ["summary", "answer", "items"]
    })
}

fn build_grounding_prompt(
    target_desc: &str,
    app_class: &str,
    active_title: &str,
    zoom_hint: Option<&str>,
) -> String {
    let stage_note = if let Some(prev_label) = zoom_hint {
        format!(
            "STAGE 2 ZOOMED CROP: This image is a ~3.3x zoom around '{prev_label}'. Return the tightest bounding box around the EXACT clickable target inside this zoomed crop."
        )
    } else {
        "STAGE 1 FULL CAPTURE: Locate the requested UI element on the screen.".to_string()
    };
    format!(
        "You are a precise desktop UI vision grounder.\n\
         {stage_note}\n\
         Active window: class='{app_class}', title='{active_title}'.\n\
         Requested target (may be Thai or English): \"{target_desc}\"\n\n\
         Rules:\n\
         1. Return box_2d as [ymin, xmin, ymax, xmax] normalized integers in 0..1000 relative to THIS image.\n\
         2. Counting rule: for grids/feeds (YouTube, video rows, cards, search results), count STRICTLY left-to-right, top-to-bottom among the MAIN content items ONLY — ignore left navigation sidebars, top search bars, browser tab bars, and category filter chips unless explicitly requested.\n\
         3. Clickability rule: for video/media cards, box the CLICKABLE thumbnail image or title link (NOT empty gutters/margins between cards).\n\
         4. Safety rule: set destructive=true ONLY if clicking triggers an irreversible or sensitive action (delete, remove, send, submit, post, pay, buy, purchase, checkout, logout, sign out, uninstall, close/quit, format, reset, shutdown, restart, end task).\n\
         5. If the target does NOT exist on screen, set found=false, box_2d=[0,0,0,0], and explain briefly in 'reason' what IS actually visible.\n\
         6. Keep label concise (max 80 chars) and confidence honest ('high', 'medium', or 'low')."
    )
}

pub fn ground_ui_target(
    full_jpeg: &[u8],
    full_region: CaptureRegion,
    target_desc: &str,
    app_class: &str,
    active_title: &str,
) -> Result<GroundedTarget, String> {
    let prompt1 = build_grounding_prompt(target_desc, app_class, active_title, None);
    let (val1, model1) = run_async(call_vision_json_async(
        full_jpeg,
        &prompt1,
        grounding_schema(),
    ))?;
    let stage1 = parse_grounded_box_json(&val1, full_region, &model1)?;
    if !stage1.found {
        return Ok(stage1);
    }

    let Some([ymin, xmin, ymax, xmax]) = stage1.box_2d else {
        return Ok(stage1);
    };
    let bw = xmax - xmin;
    let bh = ymax - ymin;
    let needs_zoom = (bw < 45 && bh < 45) || stage1.confidence == "low";
    if !needs_zoom {
        return Ok(stage1);
    }

    let Ok(zoom_reg) = compute_zoom_region(full_region, stage1.norm_cx, stage1.norm_cy, 300) else {
        return Ok(stage1);
    };
    let Ok(geom) = build_grim_geometry(
        zoom_reg.origin_x,
        zoom_reg.origin_y,
        zoom_reg.width,
        zoom_reg.height,
    ) else {
        return Ok(stage1);
    };
    let Ok(zoom_jpeg) = run_grim_jpeg(&GrimTarget::Geometry(geom), "2.0", "85") else {
        return Ok(stage1);
    };

    let hint_label = if stage1.label.is_empty() {
        target_desc
    } else {
        stage1.label.as_str()
    };
    let prompt2 = build_grounding_prompt(target_desc, app_class, active_title, Some(hint_label));
    if let Ok((val2, model2)) = run_async(call_vision_json_async(
        &zoom_jpeg,
        &prompt2,
        grounding_schema(),
    )) {
        if let Ok(mut stage2) = parse_grounded_box_json(&val2, zoom_reg, &model2) {
            if stage2.found {
                stage2.zoomed = true;
                stage2.destructive = stage1.destructive || stage2.destructive;
                if stage2.label.is_empty() {
                    stage2.label = stage1.label;
                }
                if stage2.element_type.is_empty() {
                    stage2.element_type = stage1.element_type;
                }
                return Ok(stage2);
            }
        }
    }

    Ok(stage1)
}

pub fn analyze_screen(
    jpeg: &[u8],
    question: Option<&str>,
    app_class: &str,
    active_title: &str,
) -> Result<ScreenAnalysis, String> {
    let q_block = match question.map(str::trim).filter(|s| !s.is_empty()) {
        Some(q) => format!("User question to answer directly: \"{q}\""),
        None => {
            "No specific question — summarize the screen and list key visible items.".to_string()
        }
    };
    let prompt = format!(
        "You are NOVA's desktop screen analyzer.\n\
         Active window: class='{app_class}', title='{active_title}'.\n\
         {q_block}\n\n\
         Return JSON with:\n\
         - summary: 1-3 concise sentences describing active app, page/content, and state.\n\
         - answer: direct concise answer to the user's question (empty string if no question).\n\
         - items: up to 12 key visible interactive items/videos/cards/buttons/tabs in STRICT left-to-right, top-to-bottom order inside the MAIN content area (ignore sidebars/headers unless relevant). Each item has index (1..N), concise label, kind (e.g. 'video', 'button', 'link', 'tab', 'input'), and short position (e.g. 'row 1 col 2', 'top-right')."
    );
    let (val, model) = run_async(call_vision_json_async(jpeg, &prompt, analysis_schema()))?;
    let summary = val
        .get("summary")
        .and_then(Value::as_str)
        .unwrap_or("")
        .trim()
        .to_string();
    let answer = val
        .get("answer")
        .and_then(Value::as_str)
        .unwrap_or("")
        .trim()
        .to_string();
    let mut items = Vec::new();
    if let Some(arr) = val.get("items").and_then(Value::as_array) {
        for (i, it) in arr.iter().take(12).enumerate() {
            let label = it
                .get("label")
                .and_then(Value::as_str)
                .unwrap_or("")
                .trim()
                .to_string();
            if label.is_empty() {
                continue;
            }
            let index = it
                .get("index")
                .and_then(Value::as_u64)
                .unwrap_or((i + 1) as u64) as u32;
            let kind = it
                .get("kind")
                .and_then(Value::as_str)
                .unwrap_or("")
                .trim()
                .to_string();
            let position = it
                .get("position")
                .and_then(Value::as_str)
                .unwrap_or("")
                .trim()
                .to_string();
            items.push(ScreenItem {
                index,
                label,
                kind,
                position,
            });
        }
    }
    Ok(ScreenAnalysis {
        summary,
        answer,
        items,
        model,
    })
}

fn parse_p6_ppm(data: &[u8]) -> Option<(usize, usize, &[u8])> {
    if !data.starts_with(b"P6") {
        return None;
    }
    let mut idx = 2usize;
    let mut tokens: Vec<usize> = Vec::with_capacity(3);
    while tokens.len() < 3 {
        while idx < data.len() {
            let b = data[idx];
            if b.is_ascii_whitespace() {
                idx += 1;
            } else if b == b'#' {
                while idx < data.len() && data[idx] != b'\n' {
                    idx += 1;
                }
            } else {
                break;
            }
        }
        let start = idx;
        while idx < data.len() && data[idx].is_ascii_digit() {
            idx += 1;
        }
        if start == idx {
            return None;
        }
        let s = std::str::from_utf8(&data[start..idx]).ok()?;
        tokens.push(s.parse::<usize>().ok()?);
    }
    // Single whitespace byte separates header maxval from binary RGB pixels
    if idx >= data.len() || !data[idx].is_ascii_whitespace() {
        return None;
    }
    idx += 1;
    let (w, h, maxval) = (tokens[0], tokens[1], tokens[2]);
    if w == 0 || h == 0 || maxval == 0 || maxval > 255 {
        return None;
    }
    let expected = w.checked_mul(h)?.checked_mul(3)?;
    let pixels = data.get(idx..)?;
    if pixels.len() < expected {
        return None;
    }
    Some((w, h, &pixels[..expected]))
}

/// Computes mean absolute RGB channel difference percentage (`0.0..=100.0`) between two P6 PPM frames.
pub fn compute_ppm_diff_pct(before: &[u8], after: &[u8]) -> Option<f64> {
    let (bw, bh, bp) = parse_p6_ppm(before)?;
    let (aw, ah, ap) = parse_p6_ppm(after)?;
    if bw != aw || bh != ah || bp.len() != ap.len() || bp.is_empty() {
        return None;
    }
    let mut diff_sum: u64 = 0;
    for (&b, &a) in bp.iter().zip(ap.iter()) {
        diff_sum += (a as i16 - b as i16).unsigned_abs() as u64;
    }
    let denom = (bp.len() as f64) * 255.0;
    Some((diff_sum as f64 / denom) * 100.0)
}

#[cfg(test)]
mod cooldown_tests {
    use super::*;

    #[test]
    fn deprioritizes_overloaded_vision_model_until_expiry() {
        let now = Instant::now();
        let mut cd = HashMap::new();
        assert_eq!(
            ordered_vision_models_from(&cd, now)[0],
            PRIMARY_VISION_MODEL
        );

        cd.insert(
            PRIMARY_VISION_MODEL.to_string(),
            now + Duration::from_secs(VISION_MODEL_COOLDOWN_SECS),
        );
        let ordered = ordered_vision_models_from(&cd, now);
        assert_eq!(ordered[0], SECONDARY_VISION_MODEL);
        assert_eq!(ordered[2], PRIMARY_VISION_MODEL);

        let later = now + Duration::from_secs(VISION_MODEL_COOLDOWN_SECS + 1);
        assert_eq!(
            ordered_vision_models_from(&cd, later)[0],
            PRIMARY_VISION_MODEL
        );
    }

    #[test]
    fn run_async_works_on_plain_thread() {
        assert_eq!(run_async(async { 42 }), 42);
    }

    #[test]
    fn run_async_works_on_multithread_spawn_blocking() {
        let rt = tokio::runtime::Builder::new_multi_thread()
            .worker_threads(2)
            .enable_all()
            .build()
            .unwrap();
        let val =
            rt.block_on(async { tokio::task::spawn_blocking(|| run_async(async { 7 })).await });
        assert_eq!(val.unwrap(), 7);
    }

    #[test]
    fn run_async_works_on_current_thread_runtime() {
        let rt = tokio::runtime::Builder::new_current_thread()
            .enable_all()
            .build()
            .unwrap();
        let val = rt.block_on(async { run_async(async { 99 }) });
        assert_eq!(val, 99);
    }
}
