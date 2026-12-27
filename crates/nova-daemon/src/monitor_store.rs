use serde::{Deserialize, Serialize};
use serde_json::Value;
use std::collections::VecDeque;
use std::fs;
use std::path::PathBuf;
use std::time::{Duration, Instant};

const CAP_3M: usize = 60;
const CAP_15M: usize = 90;
const CAP_1H: usize = 120;
const CAP_24H: usize = 144;

const BUCKET_15M_MS: i64 = 10_000;
const BUCKET_1H_MS: i64 = 30_000;
const BUCKET_24H_MS: i64 = 600_000;

const FLUSH_INTERVAL: Duration = Duration::from_secs(45);

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
#[serde(rename_all = "camelCase")]
pub struct MonitorSample {
    pub ts_ms: i64,
    #[serde(default)]
    pub time_label: String,
    #[serde(default)]
    pub cpu: f64,
    #[serde(default)]
    pub ram: f64,
    #[serde(default)]
    pub ram_gb: f64,
    #[serde(default)]
    pub disk_mb: f64,
    #[serde(default)]
    pub disk_read_mb: f64,
    #[serde(default)]
    pub disk_write_mb: f64,
    #[serde(default)]
    pub net_kb: f64,
    #[serde(default)]
    pub net_rx_kb: f64,
    #[serde(default)]
    pub net_tx_kb: f64,
    #[serde(default)]
    pub gpu: f64,
    #[serde(default)]
    pub gpu_mhz: i64,
    #[serde(default)]
    pub has_top: bool,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub top: Option<Value>,
}

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
#[serde(rename_all = "camelCase")]
struct PersistedMonitorHistory {
    #[serde(default)]
    tier_3m: Vec<MonitorSample>,
    #[serde(default)]
    tier_15m: Vec<MonitorSample>,
    #[serde(default)]
    tier_1h: Vec<MonitorSample>,
    #[serde(default)]
    tier_24h: Vec<MonitorSample>,
}

pub struct MonitorStore {
    path: Option<PathBuf>,
    tier_3m: VecDeque<MonitorSample>,
    tier_15m: VecDeque<MonitorSample>,
    tier_1h: VecDeque<MonitorSample>,
    tier_24h: VecDeque<MonitorSample>,
    dirty: bool,
    last_flush: Instant,
}

fn peak_score(s: &MonitorSample) -> f64 {
    s.cpu.max(s.gpu)
}

fn trim_front(ring: &mut VecDeque<MonitorSample>, cap: usize) {
    while ring.len() > cap {
        ring.pop_front();
    }
}

fn upsert_bucket(
    ring: &mut VecDeque<MonitorSample>,
    cap: usize,
    bucket_ms: i64,
    sample: &MonitorSample,
) {
    if bucket_ms > 0 {
        if let Some(last) = ring.back_mut() {
            if last.ts_ms / bucket_ms == sample.ts_ms / bucket_ms {
                let prev_peak = peak_score(last);
                let next_peak = peak_score(sample);

                last.cpu = last.cpu.max(sample.cpu);
                last.ram = last.ram.max(sample.ram);
                last.ram_gb = last.ram_gb.max(sample.ram_gb);
                last.disk_mb = last.disk_mb.max(sample.disk_mb);
                last.disk_read_mb = last.disk_read_mb.max(sample.disk_read_mb);
                last.disk_write_mb = last.disk_write_mb.max(sample.disk_write_mb);
                last.net_kb = last.net_kb.max(sample.net_kb);
                last.net_rx_kb = last.net_rx_kb.max(sample.net_rx_kb);
                last.net_tx_kb = last.net_tx_kb.max(sample.net_tx_kb);
                last.gpu = last.gpu.max(sample.gpu);
                last.gpu_mhz = last.gpu_mhz.max(sample.gpu_mhz);

                if sample.has_top
                    && sample.top.is_some()
                    && (!last.has_top || next_peak >= prev_peak)
                {
                    last.top = sample.top.clone();
                    last.has_top = true;
                    if !sample.time_label.is_empty() {
                        last.time_label = sample.time_label.clone();
                    }
                }
                return;
            }
        }
    }
    ring.push_back(sample.clone());
    trim_front(ring, cap);
}

impl MonitorStore {
    pub fn load(path: PathBuf) -> Self {
        let persisted: PersistedMonitorHistory = fs::read_to_string(&path)
            .ok()
            .and_then(|raw| serde_json::from_str(&raw).ok())
            .unwrap_or_default();

        let mut tier_3m: VecDeque<MonitorSample> = persisted.tier_3m.into();
        let mut tier_15m: VecDeque<MonitorSample> = persisted.tier_15m.into();
        let mut tier_1h: VecDeque<MonitorSample> = persisted.tier_1h.into();
        let mut tier_24h: VecDeque<MonitorSample> = persisted.tier_24h.into();
        trim_front(&mut tier_3m, CAP_3M);
        trim_front(&mut tier_15m, CAP_15M);
        trim_front(&mut tier_1h, CAP_1H);
        trim_front(&mut tier_24h, CAP_24H);

        Self {
            path: Some(path),
            tier_3m,
            tier_15m,
            tier_1h,
            tier_24h,
            dirty: false,
            last_flush: Instant::now(),
        }
    }

    #[cfg(test)]
    pub fn new_in_memory() -> Self {
        Self {
            path: None,
            tier_3m: VecDeque::new(),
            tier_15m: VecDeque::new(),
            tier_1h: VecDeque::new(),
            tier_24h: VecDeque::new(),
            dirty: false,
            last_flush: Instant::now(),
        }
    }

    pub fn ingest(&mut self, sample: MonitorSample) {
        if let Some(last) = self.tier_3m.back_mut() {
            if last.ts_ms == sample.ts_ms {
                if sample.has_top && sample.top.is_some() {
                    last.top = sample.top.clone();
                    last.has_top = true;
                }
                self.dirty = true;
                self.maybe_flush(false);
                return;
            }
        }
        self.tier_3m.push_back(sample.clone());
        trim_front(&mut self.tier_3m, CAP_3M);
        upsert_bucket(&mut self.tier_15m, CAP_15M, BUCKET_15M_MS, &sample);
        upsert_bucket(&mut self.tier_1h, CAP_1H, BUCKET_1H_MS, &sample);
        upsert_bucket(&mut self.tier_24h, CAP_24H, BUCKET_24H_MS, &sample);
        self.dirty = true;
        self.maybe_flush(false);
    }

    pub fn query_range(&self, range: &str) -> (usize, Vec<MonitorSample>) {
        match range {
            "15m" => (CAP_15M, self.tier_15m.iter().cloned().collect()),
            "1h" => (CAP_1H, self.tier_1h.iter().cloned().collect()),
            "24h" => (CAP_24H, self.tier_24h.iter().cloned().collect()),
            _ => (CAP_3M, self.tier_3m.iter().cloned().collect()),
        }
    }

    pub fn maybe_flush(&mut self, force: bool) {
        if !self.dirty {
            return;
        }
        let Some(ref path) = self.path else {
            return;
        };
        if !force && self.last_flush.elapsed() < FLUSH_INTERVAL {
            return;
        }
        let snapshot = PersistedMonitorHistory {
            tier_3m: self.tier_3m.iter().cloned().collect(),
            tier_15m: self.tier_15m.iter().cloned().collect(),
            tier_1h: self.tier_1h.iter().cloned().collect(),
            tier_24h: self.tier_24h.iter().cloned().collect(),
        };
        if let Ok(json) = serde_json::to_vec(&snapshot) {
            if let Some(parent) = path.parent() {
                let _ = fs::create_dir_all(parent);
            }
            let tmp = path.with_extension("json.tmp");
            if fs::write(&tmp, json).is_ok() && fs::rename(&tmp, path).is_ok() {
                self.dirty = false;
                self.last_flush = Instant::now();
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    fn sample(ts_ms: i64, cpu: f64, gpu: f64, label: &str, top: Option<Value>) -> MonitorSample {
        MonitorSample {
            ts_ms,
            time_label: label.to_string(),
            cpu,
            ram: 30.0,
            ram_gb: 9.0,
            disk_mb: 1.5,
            disk_read_mb: 1.0,
            disk_write_mb: 0.5,
            net_kb: 120.0,
            net_rx_kb: 100.0,
            net_tx_kb: 20.0,
            gpu,
            gpu_mhz: 800,
            has_top: top.is_some(),
            top,
        }
    }

    #[test]
    fn tiered_bucketing_keeps_peak_and_snapshot() {
        let mut store = MonitorStore::new_in_memory();
        let low_top = json!({ "cpu": [{ "pid": 1, "comm": "idle" }] });
        let high_top = json!({ "cpu": [{ "pid": 42, "comm": "cargo" }] });

        store.ingest(sample(10_000, 12.0, 5.0, "10:00:00", Some(low_top)));
        store.ingest(sample(
            15_000,
            74.0,
            10.0,
            "10:00:05",
            Some(high_top.clone()),
        ));
        store.ingest(sample(18_000, 22.0, 8.0, "10:00:08", None));

        let (max_3m, s3m) = store.query_range("3m");
        assert_eq!(max_3m, 60);
        assert_eq!(s3m.len(), 3);

        let (max_15m, s15m) = store.query_range("15m");
        assert_eq!(max_15m, 90);
        assert_eq!(s15m.len(), 1);
        assert_eq!(s15m[0].cpu, 74.0);
        assert_eq!(s15m[0].gpu, 10.0);
        assert_eq!(s15m[0].top, Some(high_top));
        assert_eq!(s15m[0].time_label, "10:00:05");
    }

    #[test]
    fn caps_evict_oldest_and_round_trip_disk() {
        let tmp_dir = std::env::temp_dir().join(format!("nova-mon-test-{}", uuid::Uuid::new_v4()));
        let path = tmp_dir.join("monitor_history.json");
        let mut store = MonitorStore::load(path.clone());

        for i in 0..80 {
            store.ingest(sample(i * 3_000, (i % 50) as f64, 5.0, "12:00:00", None));
        }
        assert_eq!(store.query_range("3m").1.len(), 60);
        store.maybe_flush(true);

        let reloaded = MonitorStore::load(path.clone());
        assert_eq!(reloaded.query_range("3m").1.len(), 60);
        assert_eq!(reloaded.query_range("3m").1[0].ts_ms, 20 * 3_000);

        let _ = fs::remove_dir_all(&tmp_dir);
    }
}
