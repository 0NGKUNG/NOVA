use super::storage::{get_chat_secrets_status, load_secrets_map, mask_api_key};
use crate::fs_utils::{
    atomic_write_secret_text, atomic_write_text, migrate_legacy_file, nova_config_dir,
    nova_data_dir,
};
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::collections::HashMap;
use std::path::PathBuf;
use std::sync::{Mutex, OnceLock};
use std::time::{Duration, Instant};

pub const GEMINI_COOLDOWN_SECS: u64 = 15 * 60;

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct GeminiKeyEntry {
    pub id: String,
    pub label: String,
    pub key: String,
    pub tier: String, // "free" | "paid"
    pub enabled: bool,
}

#[derive(Debug, Clone, Default)]
struct KeyCooldownState {
    cooldown_until: Option<Instant>,
    last_error: Option<String>,
    last_used_epoch_ms: Option<i64>,
}

fn cooldown_store() -> &'static Mutex<HashMap<String, KeyCooldownState>> {
    static STORE: OnceLock<Mutex<HashMap<String, KeyCooldownState>>> = OnceLock::new();
    STORE.get_or_init(|| Mutex::new(HashMap::new()))
}

#[derive(Debug, Clone, Default, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase", default)]
pub struct UsageCounters {
    pub requests: u64,
    pub input_tokens: u64,
    pub cached_tokens: u64,
    pub output_tokens: u64,
    pub quota_hits: u64,
    pub est_cost_usd: f64,
}

impl UsageCounters {
    fn add_assign(&mut self, other: &UsageCounters) {
        self.requests = self.requests.saturating_add(other.requests);
        self.input_tokens = self.input_tokens.saturating_add(other.input_tokens);
        self.cached_tokens = self.cached_tokens.saturating_add(other.cached_tokens);
        self.output_tokens = self.output_tokens.saturating_add(other.output_tokens);
        self.quota_hits = self.quota_hits.saturating_add(other.quota_hits);
        self.est_cost_usd += other.est_cost_usd;
    }
}

#[derive(Debug, Clone, Default, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase", default)]
pub struct KeyUsageRecord {
    pub day_key: String,
    pub today: UsageCounters,
    pub month_key: String,
    pub month: UsageCounters,
    pub total: UsageCounters,
    pub last_used_ms: Option<i64>,
    pub last_model: Option<String>,
    pub last_feature: Option<String>,
}

fn gemini_usage_path() -> PathBuf {
    nova_data_dir().join("gemini_usage.json")
}

fn usage_store() -> &'static Mutex<HashMap<String, KeyUsageRecord>> {
    static STORE: OnceLock<Mutex<HashMap<String, KeyUsageRecord>>> = OnceLock::new();
    STORE.get_or_init(|| {
        let loaded = std::fs::read_to_string(gemini_usage_path())
            .ok()
            .and_then(|raw| serde_json::from_str::<HashMap<String, KeyUsageRecord>>(&raw).ok())
            .unwrap_or_default();
        Mutex::new(loaded)
    })
}

fn save_usage_map(map: &HashMap<String, KeyUsageRecord>) {
    if let Ok(serialized) = serde_json::to_string_pretty(map) {
        let _ = atomic_write_text(&gemini_usage_path(), &serialized);
    }
}

fn current_local_keys() -> (String, String) {
    let now = chrono::Local::now();
    (
        now.format("%Y-%m-%d").to_string(),
        now.format("%Y-%m").to_string(),
    )
}

fn rollover_record(rec: &mut KeyUsageRecord, day_key: &str, month_key: &str) {
    if rec.day_key != day_key {
        rec.day_key = day_key.to_string();
        rec.today = UsageCounters::default();
    }
    if rec.month_key != month_key {
        rec.month_key = month_key.to_string();
        rec.month = UsageCounters::default();
    }
}

/// Estimates USD cost for Gemini API calls using per-1M-token rates `[input, cached, output]`.
pub fn estimate_gemini_cost_usd(
    model: &str,
    input_tokens: u64,
    cached_tokens: u64,
    output_tokens: u64,
) -> f64 {
    let m = model.to_ascii_lowercase();
    let (in_r, cache_r, out_r) = if m.contains("flash-lite") {
        (0.10, 0.025, 0.40)
    } else if m.contains("live") || m.contains("native-audio") {
        (0.50, 0.125, 2.00)
    } else if m.contains("pro") || m.contains("neon") {
        (1.25, 0.31, 10.00)
    } else {
        (0.30, 0.075, 2.50)
    };
    let non_cached = input_tokens.saturating_sub(cached_tokens);
    (non_cached as f64 * in_r + cached_tokens as f64 * cache_r + output_tokens as f64 * out_r)
        / 1_000_000.0
}

/// Extracts `(input_tokens, cached_tokens, output_tokens)` from either Interactions API `usage`
/// payloads or classic/Live `usageMetadata` payloads.
pub fn extract_gemini_usage_tokens(val: &Value) -> (u64, u64, u64) {
    let read_u64 = |obj: &Value, keys: &[&str]| -> u64 {
        for k in keys {
            if let Some(n) = obj.get(*k).and_then(Value::as_u64) {
                return n;
            }
        }
        0
    };
    if let Some(usage) = val
        .get("usage")
        .or_else(|| val.get("interaction").and_then(|i| i.get("usage")))
    {
        return (
            read_u64(
                usage,
                &["total_input_tokens", "input_tokens", "prompt_tokens"],
            ),
            read_u64(
                usage,
                &[
                    "total_cached_tokens",
                    "cached_tokens",
                    "cached_input_tokens",
                ],
            ),
            read_u64(
                usage,
                &["total_output_tokens", "output_tokens", "candidates_tokens"],
            ),
        );
    }
    if let Some(meta) = val.get("usageMetadata") {
        return (
            read_u64(meta, &["promptTokenCount"]),
            read_u64(meta, &["cachedContentTokenCount"]),
            read_u64(meta, &["candidatesTokenCount", "responseTokenCount"]),
        );
    }
    (0, 0, 0)
}

pub fn record_gemini_usage(
    api_key: &str,
    feature: &str,
    model: &str,
    input_tokens: u64,
    cached_tokens: u64,
    output_tokens: u64,
) {
    let trimmed = api_key.trim();
    if trimmed.is_empty() {
        return;
    }
    let entries = load_gemini_pool();
    let Some(entry) = entries.iter().find(|e| e.key.trim() == trimmed) else {
        return;
    };
    let now = Instant::now();
    let epoch_ms = chrono::Utc::now().timestamp_millis();
    if let Ok(mut g) = cooldown_store().lock() {
        let st = g.entry(entry.id.clone()).or_default();
        if st.cooldown_until.is_some_and(|u| u <= now) {
            st.cooldown_until = None;
            st.last_error = None;
        }
        st.last_used_epoch_ms = Some(epoch_ms);
    }
    let cost = if normalize_tier(&entry.tier) == "paid" {
        estimate_gemini_cost_usd(model, input_tokens, cached_tokens, output_tokens)
    } else {
        0.0
    };
    let (day_key, month_key) = current_local_keys();
    if let Ok(mut u) = usage_store().lock() {
        let rec = u.entry(entry.id.clone()).or_default();
        rollover_record(rec, &day_key, &month_key);
        for bucket in [&mut rec.today, &mut rec.month, &mut rec.total] {
            bucket.requests = bucket.requests.saturating_add(1);
            bucket.input_tokens = bucket.input_tokens.saturating_add(input_tokens);
            bucket.cached_tokens = bucket.cached_tokens.saturating_add(cached_tokens);
            bucket.output_tokens = bucket.output_tokens.saturating_add(output_tokens);
            bucket.est_cost_usd += cost;
        }
        rec.last_used_ms = Some(epoch_ms);
        rec.last_model = Some(model.trim().to_string());
        rec.last_feature = Some(feature.trim().to_string());
        save_usage_map(&u);
    }
}

pub fn reset_gemini_usage(id: Option<&str>) -> Value {
    if let Ok(mut u) = usage_store().lock() {
        if let Some(target) = id.map(str::trim).filter(|s| !s.is_empty()) {
            u.remove(target);
        } else {
            u.clear();
        }
        save_usage_map(&u);
    }
    get_gemini_pool_status_json()
}

fn gemini_pool_path() -> PathBuf {
    let target = nova_config_dir().join("gemini_pool.json");
    let legacy = nova_data_dir().join("gemini_pool.json");
    migrate_legacy_file(&legacy, &target, true);
    target
}

fn voice_config_path() -> PathBuf {
    let target = nova_config_dir().join("voice.json");
    let legacy = nova_data_dir().join("voice_config.json");
    migrate_legacy_file(&legacy, &target, false);
    target
}

fn normalize_tier(raw: &str) -> String {
    if raw.trim().eq_ignore_ascii_case("paid") {
        "paid".to_string()
    } else {
        "free".to_string()
    }
}

pub fn load_gemini_pool() -> Vec<GeminiKeyEntry> {
    let path = gemini_pool_path();
    if let Ok(raw) = std::fs::read_to_string(&path) {
        if let Ok(entries) = serde_json::from_str::<Vec<GeminiKeyEntry>>(&raw) {
            if !entries.is_empty() {
                return entries;
            }
        }
    }
    // Auto-migrate legacy keys from chat_secrets.json when pool file is absent/empty
    let secrets = load_secrets_map();
    let mut migrated = Vec::new();
    if let Some(k) = secrets
        .get("gemini_free")
        .map(|s| s.trim())
        .filter(|s| !s.is_empty())
    {
        migrated.push(GeminiKeyEntry {
            id: "legacy-free".to_string(),
            label: "Gemini Free".to_string(),
            key: k.to_string(),
            tier: "free".to_string(),
            enabled: true,
        });
    }
    if let Some(k) = secrets
        .get("gemini")
        .map(|s| s.trim())
        .filter(|s| !s.is_empty())
    {
        migrated.push(GeminiKeyEntry {
            id: "legacy-paid".to_string(),
            label: "Gemini Paid".to_string(),
            key: k.to_string(),
            tier: "paid".to_string(),
            enabled: true,
        });
    }
    migrated
}

pub fn save_gemini_pool(entries: &[GeminiKeyEntry]) -> Result<(), String> {
    let serialized = serde_json::to_string_pretty(entries)
        .map_err(|e| format!("Failed serializing Gemini key pool: {e}"))?;
    atomic_write_secret_text(&gemini_pool_path(), &serialized)
}

fn gemini_pool_candidates_from(
    entries: &[GeminiKeyEntry],
    cooldowns: &HashMap<String, KeyCooldownState>,
    now: Instant,
) -> Result<Vec<(String, String)>, String> {
    let mut ready = Vec::new();
    let mut cooled = Vec::new();
    for entry in entries {
        if !entry.enabled {
            continue;
        }
        let key = entry.key.trim();
        if key.is_empty() {
            continue;
        }
        let label = format!("{}:{}", normalize_tier(&entry.tier), entry.label);
        let in_cooldown = cooldowns
            .get(&entry.id)
            .and_then(|s| s.cooldown_until)
            .is_some_and(|until| until > now);
        if in_cooldown {
            cooled.push((label, key.to_string()));
        } else {
            ready.push((label, key.to_string()));
        }
    }
    ready.extend(cooled);
    if ready.is_empty() {
        return Err(
            "No enabled Gemini API key configured. Add a key in NOVA Settings → API & Providers."
                .to_string(),
        );
    }
    Ok(ready)
}

pub fn gemini_pool_candidates() -> Result<Vec<(String, String)>, String> {
    let entries = load_gemini_pool();
    let now = Instant::now();
    let map = cooldown_store()
        .lock()
        .map(|g| g.clone())
        .unwrap_or_default();
    gemini_pool_candidates_from(&entries, &map, now)
}

fn gemini_pool_ready_candidates_from(
    entries: &[GeminiKeyEntry],
    cooldowns: &HashMap<String, KeyCooldownState>,
    now: Instant,
) -> Result<Vec<(String, String)>, String> {
    let mut ready = Vec::new();
    let mut cooled = Vec::new();
    for entry in entries {
        if !entry.enabled {
            continue;
        }
        let key = entry.key.trim();
        if key.is_empty() {
            continue;
        }
        let label = format!("{}:{}", normalize_tier(&entry.tier), entry.label);
        let in_cooldown = cooldowns
            .get(&entry.id)
            .and_then(|s| s.cooldown_until)
            .is_some_and(|until| until > now);
        if in_cooldown {
            cooled.push((label, key.to_string()));
        } else {
            ready.push((label, key.to_string()));
        }
    }
    if !ready.is_empty() {
        return Ok(ready);
    }
    if !cooled.is_empty() {
        return Ok(cooled);
    }
    Err(
        "No enabled Gemini API key configured. Add a key in NOVA Settings → API & Providers."
            .to_string(),
    )
}

/// Returns only non-cooled enabled Gemini keys when at least one is ready (falling back to cooled
/// keys only if every enabled key is currently in cooldown).
pub fn gemini_pool_ready_candidates() -> Result<Vec<(String, String)>, String> {
    let entries = load_gemini_pool();
    let now = Instant::now();
    let map = cooldown_store()
        .lock()
        .map(|g| g.clone())
        .unwrap_or_default();
    gemini_pool_ready_candidates_from(&entries, &map, now)
}

pub fn shared_gemini_http_client() -> Result<&'static reqwest::Client, String> {
    static CLIENT: OnceLock<Result<reqwest::Client, String>> = OnceLock::new();
    CLIENT
        .get_or_init(|| {
            reqwest::Client::builder()
                .timeout(Duration::from_secs(300))
                .build()
                .map_err(|e| format!("HTTP client error: {e}"))
        })
        .as_ref()
        .map_err(Clone::clone)
}

/// Runs an async Gemini request across ordered `(tier, api_key)` candidates, automatically
/// marking keys used on success and cooling down + failing over on quota errors.
pub async fn with_gemini_pool_retry<T, F, Fut>(
    feature: &str,
    candidates: &[(String, String)],
    mut op: F,
) -> Result<T, String>
where
    F: FnMut(String) -> Fut,
    Fut: std::future::Future<Output = Result<T, String>>,
{
    let mut last_err = "No usable Gemini API key.".to_string();
    for (ci, (tier, api_key)) in candidates.iter().enumerate() {
        let has_fb = ci + 1 < candidates.len();
        match op(api_key.clone()).await {
            Ok(val) => {
                mark_gemini_key_used(api_key);
                eprintln!("[{feature}] tier={tier}");
                return Ok(val);
            }
            Err(e) if crate::chat::voice::is_gemini_quota_error(&e) => {
                mark_gemini_key_quota_hit(api_key, &e);
                last_err = e;
                if !has_fb {
                    break;
                }
                eprintln!("[{feature}] {tier} key quota hit, failing over");
            }
            Err(e) => return Err(e),
        }
    }
    Err(last_err)
}

pub fn mark_gemini_key_quota_hit(api_key: &str, err: &str) {
    let trimmed = api_key.trim();
    if trimmed.is_empty() {
        return;
    }
    let entries = load_gemini_pool();
    let Some(entry) = entries.iter().find(|e| e.key.trim() == trimmed) else {
        return;
    };
    let short_err: String = err.trim().chars().take(160).collect();
    if let Ok(mut g) = cooldown_store().lock() {
        let st = g.entry(entry.id.clone()).or_default();
        st.cooldown_until = Some(Instant::now() + Duration::from_secs(GEMINI_COOLDOWN_SECS));
        st.last_error = Some(short_err);
    }
    let (day_key, month_key) = current_local_keys();
    if let Ok(mut u) = usage_store().lock() {
        let rec = u.entry(entry.id.clone()).or_default();
        rollover_record(rec, &day_key, &month_key);
        for bucket in [&mut rec.today, &mut rec.month, &mut rec.total] {
            bucket.quota_hits = bucket.quota_hits.saturating_add(1);
        }
        save_usage_map(&u);
    }
}

pub fn mark_gemini_key_error(api_key: &str, err: &str) {
    let trimmed = api_key.trim();
    if trimmed.is_empty() {
        return;
    }
    let entries = load_gemini_pool();
    let Some(entry) = entries.iter().find(|e| e.key.trim() == trimmed) else {
        return;
    };
    let short_err: String = err.trim().chars().take(160).collect();
    if let Ok(mut g) = cooldown_store().lock() {
        let st = g.entry(entry.id.clone()).or_default();
        st.cooldown_until = None;
        st.last_error = Some(short_err);
    }
}

pub fn clear_gemini_key_state(api_key: &str) {
    let trimmed = api_key.trim();
    if trimmed.is_empty() {
        return;
    }
    let entries = load_gemini_pool();
    let Some(entry) = entries.iter().find(|e| e.key.trim() == trimmed) else {
        return;
    };
    let epoch_ms = chrono::Utc::now().timestamp_millis();
    if let Ok(mut g) = cooldown_store().lock() {
        let st = g.entry(entry.id.clone()).or_default();
        st.cooldown_until = None;
        st.last_error = None;
        st.last_used_epoch_ms = Some(epoch_ms);
    }
}

pub fn mark_gemini_key_used(api_key: &str) {
    let trimmed = api_key.trim();
    if trimmed.is_empty() {
        return;
    }
    let entries = load_gemini_pool();
    let Some(entry) = entries.iter().find(|e| e.key.trim() == trimmed) else {
        return;
    };
    let now = Instant::now();
    let epoch_ms = chrono::Utc::now().timestamp_millis();
    if let Ok(mut g) = cooldown_store().lock() {
        let st = g.entry(entry.id.clone()).or_default();
        if st.cooldown_until.is_some_and(|u| u <= now) {
            st.cooldown_until = None;
            st.last_error = None;
        }
        st.last_used_epoch_ms = Some(epoch_ms);
    }
}

pub fn reset_all_gemini_cooldowns() {
    if let Ok(mut g) = cooldown_store().lock() {
        for st in g.values_mut() {
            st.cooldown_until = None;
            st.last_error = None;
        }
    }
}

pub fn get_gemini_pool_status_json() -> Value {
    let entries = load_gemini_pool();
    let now = Instant::now();
    let cooldowns = cooldown_store()
        .lock()
        .map(|g| g.clone())
        .unwrap_or_default();
    let usage_snapshot = usage_store().lock().map(|u| u.clone()).unwrap_or_default();
    let (day_key, month_key) = current_local_keys();
    let mut sum_today = UsageCounters::default();
    let mut sum_month = UsageCounters::default();
    let mut sum_total = UsageCounters::default();
    let keys: Vec<Value> = entries
        .iter()
        .map(|e| {
            let st = cooldowns.get(&e.id);
            let mut rec = usage_snapshot.get(&e.id).cloned().unwrap_or_default();
            rollover_record(&mut rec, &day_key, &month_key);
            sum_today.add_assign(&rec.today);
            sum_month.add_assign(&rec.month);
            sum_total.add_assign(&rec.total);
            let rem_sec = st
                .and_then(|s| s.cooldown_until)
                .filter(|u| *u > now)
                .map(|u| u.duration_since(now).as_secs())
                .unwrap_or(0);
            let last_err = st.and_then(|s| s.last_error.clone());
            let quota_status = if !e.enabled {
                "disabled"
            } else if rem_sec > 0 {
                "cooldown"
            } else if last_err.is_some() {
                "error"
            } else {
                "ready"
            };
            let last_used_ms = st.and_then(|s| s.last_used_epoch_ms).or(rec.last_used_ms);
            json!({
                "id": e.id,
                "label": e.label,
                "tier": normalize_tier(&e.tier),
                "enabled": e.enabled,
                "masked": mask_api_key(&e.key),
                "cooldownRemainingSec": rem_sec,
                "quotaStatus": quota_status,
                "lastError": last_err,
                "lastUsedMs": last_used_ms,
                "usage": {
                    "today": rec.today,
                    "month": rec.month,
                    "total": rec.total,
                    "lastUsedMs": last_used_ms,
                    "lastModel": rec.last_model,
                    "lastFeature": rec.last_feature,
                },
            })
        })
        .collect();
    json!({
        "ok": true,
        "keys": keys,
        "summary": {
            "today": sum_today,
            "month": sum_month,
            "total": sum_total,
        },
        "providers": get_chat_secrets_status(),
    })
}

pub fn add_gemini_pool_key(label: &str, tier: &str, key: &str) -> Result<Value, String> {
    let clean_key = key.trim();
    if clean_key.len() < 8 {
        return Err("API key is too short.".to_string());
    }
    let mut entries = load_gemini_pool();
    if entries.iter().any(|e| e.key.trim() == clean_key) {
        return Err("This API key is already in the pool.".to_string());
    }
    let clean_tier = normalize_tier(tier);
    let clean_label = if label.trim().is_empty() {
        format!(
            "Gemini {} #{}",
            if clean_tier == "paid" { "Paid" } else { "Free" },
            entries.len() + 1
        )
    } else {
        label.trim().chars().take(40).collect()
    };
    entries.push(GeminiKeyEntry {
        id: format!("gk-{}", uuid::Uuid::new_v4().simple()),
        label: clean_label,
        key: clean_key.to_string(),
        tier: clean_tier,
        enabled: true,
    });
    save_gemini_pool(&entries)?;
    Ok(get_gemini_pool_status_json())
}

pub fn update_gemini_pool_key(
    id: &str,
    label: Option<&str>,
    tier: Option<&str>,
    enabled: Option<bool>,
) -> Result<Value, String> {
    let mut entries = load_gemini_pool();
    let Some(entry) = entries.iter_mut().find(|e| e.id == id) else {
        return Err(format!("Gemini key '{id}' not found."));
    };
    if let Some(l) = label.map(str::trim).filter(|s| !s.is_empty()) {
        entry.label = l.chars().take(40).collect();
    }
    if let Some(t) = tier {
        entry.tier = normalize_tier(t);
    }
    if let Some(en) = enabled {
        entry.enabled = en;
    }
    save_gemini_pool(&entries)?;
    Ok(get_gemini_pool_status_json())
}

pub fn delete_gemini_pool_key(id: &str) -> Result<Value, String> {
    let mut entries = load_gemini_pool();
    let before = entries.len();
    entries.retain(|e| e.id != id);
    if entries.len() == before {
        return Err(format!("Gemini key '{id}' not found."));
    }
    save_gemini_pool(&entries)?;
    if let Ok(mut g) = cooldown_store().lock() {
        g.remove(id);
    }
    if let Ok(mut u) = usage_store().lock() {
        if u.remove(id).is_some() {
            save_usage_map(&u);
        }
    }
    Ok(get_gemini_pool_status_json())
}

pub fn move_gemini_pool_key(id: &str, delta: i32) -> Result<Value, String> {
    let mut entries = load_gemini_pool();
    let Some(idx) = entries.iter().position(|e| e.id == id) else {
        return Err(format!("Gemini key '{id}' not found."));
    };
    let target = (idx as isize + delta.signum() as isize).clamp(0, entries.len() as isize - 1);
    let target_idx = target as usize;
    if target_idx != idx {
        entries.swap(idx, target_idx);
        save_gemini_pool(&entries)?;
    }
    Ok(get_gemini_pool_status_json())
}

pub async fn test_gemini_pool_key(id: &str) -> Result<Value, String> {
    let entries = load_gemini_pool();
    let Some(entry) = entries.iter().find(|e| e.id == id) else {
        return Err(format!("Gemini key '{id}' not found."));
    };
    const PROBE_MODEL: &str = "gemini-3.5-flash-lite";
    let client = reqwest::Client::builder()
        .timeout(Duration::from_secs(12))
        .build()
        .map_err(|e| format!("HTTP client error: {e}"))?;
    let started = Instant::now();
    let body = json!({
        "model": PROBE_MODEL,
        "store": false,
        "input": "ping",
        "generation_config": {
            "max_output_tokens": 1
        }
    });
    let resp = client
        .post("https://generativelanguage.googleapis.com/v1beta/interactions")
        .header("x-goog-api-key", entry.key.trim())
        .json(&body)
        .send()
        .await;
    let latency_ms = started.elapsed().as_millis() as u64;
    match resp {
        Ok(r) => {
            let status = r.status().as_u16();
            if r.status().is_success() {
                clear_gemini_key_state(&entry.key);
                Ok(json!({
                    "ok": true,
                    "id": id,
                    "status": status,
                    "latencyMs": latency_ms,
                    "quotaStatus": "ready",
                    "model": PROBE_MODEL,
                }))
            } else {
                let err_body = r.text().await.unwrap_or_default();
                let msg = super::sse::extract_api_error_message("Gemini", status, &err_body);
                let low = msg.to_ascii_lowercase();
                let is_quota_or_cap = status == 429
                    || crate::chat::voice::gemini_audio::is_gemini_quota_error(&msg)
                    || ["spending", "billing", "cap", "exhausted", "limit"]
                        .iter()
                        .any(|kw| low.contains(kw));
                if is_quota_or_cap {
                    mark_gemini_key_quota_hit(&entry.key, &msg);
                } else {
                    mark_gemini_key_error(&entry.key, &msg);
                }
                Ok(json!({
                    "ok": false,
                    "id": id,
                    "status": status,
                    "latencyMs": latency_ms,
                    "quotaStatus": if is_quota_or_cap { "cooldown" } else { "error" },
                    "error": msg,
                }))
            }
        }
        Err(e) => {
            let msg = format!("Request failed: {e}");
            mark_gemini_key_error(&entry.key, &msg);
            Ok(json!({
                "ok": false,
                "id": id,
                "status": 0,
                "latencyMs": latency_ms,
                "quotaStatus": "error",
                "error": msg,
            }))
        }
    }
}

// ---- Voice & Vision Runtime Config ----

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase", default)]
pub struct VoiceRuntimeConfig {
    pub barge_in_rms: f64,
    pub barge_in_frames: u8,
    pub wake_word_threshold: f64,
    pub wake_word_cooldown_sec: f64,
    pub wake_word_model: String,
    pub prefer_atspi_marks: bool,
    pub require_click_confirm: bool,
    pub transcription_languages: Vec<String>,
}

impl Default for VoiceRuntimeConfig {
    fn default() -> Self {
        Self {
            barge_in_rms: 0.042,
            barge_in_frames: 4,
            wake_word_threshold: 0.40,
            wake_word_cooldown_sec: 2.5,
            wake_word_model: String::new(),
            prefer_atspi_marks: false,
            require_click_confirm: false,
            transcription_languages: Vec::new(),
        }
    }
}

impl VoiceRuntimeConfig {
    pub fn clamped(mut self) -> Self {
        self.barge_in_rms = (self.barge_in_rms.clamp(0.012, 0.120) * 1000.0).round() / 1000.0;
        self.barge_in_frames = self.barge_in_frames.clamp(1, 10);
        self.wake_word_threshold =
            (self.wake_word_threshold.clamp(0.15, 0.90) * 100.0).round() / 100.0;
        self.wake_word_cooldown_sec =
            (self.wake_word_cooldown_sec.clamp(0.5, 10.0) * 10.0).round() / 10.0;
        self.wake_word_model = self.wake_word_model.trim().chars().take(256).collect();
        self.transcription_languages = self
            .transcription_languages
            .into_iter()
            .map(|s| s.trim().to_string())
            .filter(|s| !s.is_empty())
            .take(4)
            .collect();
        self
    }
}

pub fn load_voice_runtime_config() -> VoiceRuntimeConfig {
    std::fs::read_to_string(voice_config_path())
        .ok()
        .and_then(|raw| serde_json::from_str::<VoiceRuntimeConfig>(&raw).ok())
        .map(VoiceRuntimeConfig::clamped)
        .unwrap_or_default()
}

pub fn save_voice_runtime_config(cfg: &VoiceRuntimeConfig) -> Result<VoiceRuntimeConfig, String> {
    let clean = cfg.clone().clamped();
    let serialized = serde_json::to_string_pretty(&clean)
        .map_err(|e| format!("Failed serializing voice config: {e}"))?;
    atomic_write_text(&voice_config_path(), &serialized)?;
    Ok(clean)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn gemini_pool_orders_ready_first_and_falls_back_to_cooled() {
        let now = Instant::now();
        let entries = vec![
            GeminiKeyEntry {
                id: "k1".into(),
                label: "Free1".into(),
                key: "AIza-first-key-0001".into(),
                tier: "free".into(),
                enabled: true,
            },
            GeminiKeyEntry {
                id: "k2".into(),
                label: "Disabled".into(),
                key: "AIza-disabled-0002".into(),
                tier: "free".into(),
                enabled: false,
            },
            GeminiKeyEntry {
                id: "k3".into(),
                label: "Free2".into(),
                key: "AIza-second-key-0003".into(),
                tier: "free".into(),
                enabled: true,
            },
            GeminiKeyEntry {
                id: "k4".into(),
                label: "Paid".into(),
                key: "AIza-paid-key-0004".into(),
                tier: "paid".into(),
                enabled: true,
            },
        ];

        // No cooldowns: enabled keys in exact priority order
        let empty = HashMap::new();
        let list = gemini_pool_candidates_from(&entries, &empty, now).unwrap();
        let keys: Vec<&str> = list.iter().map(|(_, k)| k.as_str()).collect();
        assert_eq!(
            keys,
            vec![
                "AIza-first-key-0001",
                "AIza-second-key-0003",
                "AIza-paid-key-0004"
            ]
        );

        // k1 on cooldown: k3 and k4 move ahead, k1 remains last-resort fallback
        let mut cd = HashMap::new();
        cd.insert(
            "k1".to_string(),
            KeyCooldownState {
                cooldown_until: Some(now + Duration::from_secs(600)),
                last_error: Some("429 quota".into()),
                last_used_epoch_ms: None,
            },
        );
        let list2 = gemini_pool_candidates_from(&entries, &cd, now).unwrap();
        let keys2: Vec<&str> = list2.iter().map(|(_, k)| k.as_str()).collect();
        assert_eq!(
            keys2,
            vec![
                "AIza-second-key-0003",
                "AIza-paid-key-0004",
                "AIza-first-key-0001"
            ]
        );

        // Expired cooldown restores normal priority
        let later = now + Duration::from_secs(601);
        let list3 = gemini_pool_candidates_from(&entries, &cd, later).unwrap();
        assert_eq!(list3[0].1, "AIza-first-key-0001");

        // All disabled -> error
        let none_enabled = vec![entries[1].clone()];
        assert!(gemini_pool_candidates_from(&none_enabled, &empty, now).is_err());

        // Ready-only helper skips cooled keys when at least one ready key exists
        let ready_only = gemini_pool_ready_candidates_from(&entries, &cd, now).unwrap();
        let ready_keys: Vec<&str> = ready_only.iter().map(|(_, k)| k.as_str()).collect();
        assert_eq!(
            ready_keys,
            vec!["AIza-second-key-0003", "AIza-paid-key-0004"]
        );

        // When every enabled key is cooled, ready-only helper falls back to cooled keys
        let only_k1 = vec![entries[0].clone()];
        let fallback = gemini_pool_ready_candidates_from(&only_k1, &cd, now).unwrap();
        assert_eq!(fallback.len(), 1);
        assert_eq!(fallback[0].1, "AIza-first-key-0001");
    }

    #[test]
    fn voice_runtime_config_clamps_bounds() {
        let cfg = VoiceRuntimeConfig {
            barge_in_rms: 9.0,
            barge_in_frames: 0,
            wake_word_threshold: -1.0,
            wake_word_cooldown_sec: 50.0,
            wake_word_model: "  /tmp/hey_nova.onnx  ".into(),
            prefer_atspi_marks: true,
            require_click_confirm: true,
            transcription_languages: vec![" th-TH ".into(), "".into(), "en-US".into()],
        }
        .clamped();
        assert_eq!(cfg.barge_in_rms, 0.120);
        assert_eq!(cfg.barge_in_frames, 1);
        assert_eq!(cfg.wake_word_threshold, 0.15);
        assert_eq!(cfg.wake_word_cooldown_sec, 10.0);
        assert_eq!(cfg.wake_word_model, "/tmp/hey_nova.onnx");
        assert!(cfg.prefer_atspi_marks);
        assert!(cfg.require_click_confirm);
    }

    #[test]
    fn extracts_interactions_and_live_usage_tokens() {
        let interactions = json!({
            "event_type": "interaction.completed",
            "usage": {
                "total_input_tokens": 1200,
                "total_cached_tokens": 400,
                "total_output_tokens": 85
            }
        });
        assert_eq!(extract_gemini_usage_tokens(&interactions), (1200, 400, 85));

        let nested = json!({
            "interaction": {
                "usage": {
                    "input_tokens": 300,
                    "cached_input_tokens": 100,
                    "output_tokens": 50
                }
            }
        });
        assert_eq!(extract_gemini_usage_tokens(&nested), (300, 100, 50));

        let live = json!({
            "usageMetadata": {
                "promptTokenCount": 8000,
                "cachedContentTokenCount": 6000,
                "responseTokenCount": 120
            }
        });
        assert_eq!(extract_gemini_usage_tokens(&live), (8000, 6000, 120));
    }

    #[test]
    fn estimates_gemini_cost_and_rolls_over_buckets() {
        let lite = estimate_gemini_cost_usd("gemini-3.5-flash-lite", 1_000_000, 0, 1_000_000);
        assert!((lite - 0.50).abs() < 1e-9);

        let live = estimate_gemini_cost_usd("gemini-live-1", 1_000_000, 500_000, 0);
        assert!((live - 0.3125).abs() < 1e-9);

        let pro = estimate_gemini_cost_usd("gemini-4-pro", 1_000_000, 0, 0);
        assert!((pro - 1.25).abs() < 1e-9);

        let mut rec = KeyUsageRecord {
            day_key: "2026-12-28".into(),
            today: UsageCounters {
                requests: 5,
                input_tokens: 1000,
                ..UsageCounters::default()
            },
            month_key: "2026-12".into(),
            month: UsageCounters {
                requests: 20,
                input_tokens: 4000,
                ..UsageCounters::default()
            },
            total: UsageCounters {
                requests: 50,
                input_tokens: 9000,
                ..UsageCounters::default()
            },
            ..KeyUsageRecord::default()
        };

        rollover_record(&mut rec, "2026-12-29", "2026-12");
        assert_eq!(rec.today.requests, 0);
        assert_eq!(rec.month.requests, 20);
        assert_eq!(rec.total.requests, 50);

        rollover_record(&mut rec, "2027-01-01", "2027-01");
        assert_eq!(rec.today.requests, 0);
        assert_eq!(rec.month.requests, 0);
        assert_eq!(rec.total.requests, 50);
    }

    #[test]
    fn with_gemini_pool_retry_fails_over_on_quota_and_stops_on_fatal_error() {
        let rt = tokio::runtime::Builder::new_current_thread()
            .enable_all()
            .build()
            .unwrap();
        let candidates = vec![
            ("free".to_string(), "test-key-1".to_string()),
            ("paid".to_string(), "test-key-2".to_string()),
        ];

        // Fails over from quota-hit key 1 to key 2
        let mut seen = Vec::new();
        let res = rt.block_on(with_gemini_pool_retry("test-op", &candidates, |k| {
            seen.push(k.clone());
            async move {
                if k == "test-key-1" {
                    Err("HTTP 429 RESOURCE_EXHAUSTED quota exceeded".to_string())
                } else {
                    Ok("ok-from-2")
                }
            }
        }));
        assert_eq!(res.unwrap(), "ok-from-2");
        assert_eq!(seen, vec!["test-key-1", "test-key-2"]);

        // Stops immediately on non-quota error
        let mut seen_fatal = Vec::new();
        let fatal: Result<&str, String> =
            rt.block_on(with_gemini_pool_retry("test-op", &candidates, |k| {
                seen_fatal.push(k);
                async move { Err("invalid argument".to_string()) }
            }));
        assert_eq!(fatal.unwrap_err(), "invalid argument");
        assert_eq!(seen_fatal, vec!["test-key-1"]);
    }
}
