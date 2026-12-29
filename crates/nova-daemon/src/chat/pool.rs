use super::storage::{get_chat_secrets_status, load_secrets_map, mask_api_key};
use crate::fs_utils::{atomic_write_text, nova_data_dir};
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

fn gemini_pool_path() -> PathBuf {
    nova_data_dir().join("gemini_pool.json")
}

fn voice_config_path() -> PathBuf {
    nova_data_dir().join("voice_config.json")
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
    atomic_write_text(&gemini_pool_path(), &serialized)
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
    let keys: Vec<Value> = entries
        .iter()
        .map(|e| {
            let st = cooldowns.get(&e.id);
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
            json!({
                "id": e.id,
                "label": e.label,
                "tier": normalize_tier(&e.tier),
                "enabled": e.enabled,
                "masked": mask_api_key(&e.key),
                "cooldownRemainingSec": rem_sec,
                "quotaStatus": quota_status,
                "lastError": last_err,
                "lastUsedMs": st.and_then(|s| s.last_used_epoch_ms),
            })
        })
        .collect();
    json!({
        "ok": true,
        "keys": keys,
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
}

impl Default for VoiceRuntimeConfig {
    fn default() -> Self {
        Self {
            barge_in_rms: 0.056,
            barge_in_frames: 5,
            wake_word_threshold: 0.40,
            wake_word_cooldown_sec: 2.5,
            wake_word_model: String::new(),
            prefer_atspi_marks: false,
            require_click_confirm: false,
        }
    }
}

impl VoiceRuntimeConfig {
    pub fn clamped(mut self) -> Self {
        self.barge_in_rms = (self.barge_in_rms.clamp(0.015, 0.120) * 1000.0).round() / 1000.0;
        self.barge_in_frames = self.barge_in_frames.clamp(1, 10);
        self.wake_word_threshold =
            (self.wake_word_threshold.clamp(0.15, 0.90) * 100.0).round() / 100.0;
        self.wake_word_cooldown_sec =
            (self.wake_word_cooldown_sec.clamp(0.5, 10.0) * 10.0).round() / 10.0;
        self.wake_word_model = self.wake_word_model.trim().chars().take(256).collect();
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
}
