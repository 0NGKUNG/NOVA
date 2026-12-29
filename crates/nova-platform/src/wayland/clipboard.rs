//! Native Wayland clipboard manager and persistent history/pin store via
//! `zwlr_data_control_manager_v1`.

use super::connect_wayland;
use chrono::Utc;
use nova_core::fs_utils::atomic_write_secret_text;
use rustix::event::{poll, PollFd, PollFlags};
use rustix::pipe::{pipe_with, PipeFlags};
use serde::{Deserialize, Serialize};
use std::collections::HashMap;
use std::fs::{self, OpenOptions};
use std::io::{Read, Write};
use std::os::fd::{AsFd, OwnedFd};
use std::os::unix::fs::{OpenOptionsExt, PermissionsExt};
use std::path::{Path, PathBuf};
use std::sync::{mpsc, Arc, Mutex};
use std::thread::JoinHandle;
use std::time::{Duration, Instant};
use wayland_client::backend::ObjectId;
use wayland_client::protocol::{wl_registry, wl_seat};
use wayland_client::{delegate_noop, Connection, Dispatch, Proxy, QueueHandle};
use wayland_protocols_wlr::data_control::v1::client::{
    zwlr_data_control_device_v1, zwlr_data_control_manager_v1, zwlr_data_control_offer_v1,
    zwlr_data_control_source_v1,
};

pub const MAX_HISTORY_ITEMS: usize = 100;
pub const MAX_PAYLOAD_BYTES: usize = 20 * 1024 * 1024;
const INLINE_TEXT_MAX_BYTES: usize = 64 * 1024;
const PREVIEW_MAX_CHARS: usize = 400;
const SELF_MARKER_MIME: &str = "application/x-nova-clipboard-self";
const PASSWORD_HINT_MIME: &str = "x-kde-passwordManagerHint";

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct ClipboardItemView {
    pub id: String,
    pub is_image: bool,
    pub mime_type: String,
    pub preview: String,
    pub thumb_path: String,
    pub pinned: bool,
    pub size_bytes: usize,
    pub created_at: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
struct ClipboardEntry {
    id: String,
    is_image: bool,
    mime_type: String,
    preview: String,
    hash: String,
    size_bytes: usize,
    pinned: bool,
    created_at: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    text: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    blob_file: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
struct LegacyClipPin {
    #[serde(default)]
    is_image: bool,
    #[serde(default)]
    preview: String,
    #[serde(default)]
    text: String,
    #[serde(default)]
    image_path: String,
    #[serde(default)]
    created_at: String,
}

fn content_hash(mime_type: &str, bytes: &[u8]) -> String {
    let mut h1: u64 = 0xcbf29ce484222325;
    let mut h2: u64 = 0x84222325cbf29ce4;
    for &b in mime_type.as_bytes() {
        h1 = (h1 ^ b as u64).wrapping_mul(0x100000001b3);
        h2 = (h2 ^ b as u64).wrapping_mul(0x0100019300010007);
    }
    h1 = h1.rotate_left(13) ^ 0xff;
    h2 = h2.rotate_right(7) ^ 0x55;
    for &b in bytes {
        h1 = (h1 ^ b as u64).wrapping_mul(0x100000001b3);
        h2 = (h2 ^ b as u64).wrapping_mul(0x0100019300010007);
    }
    format!("{h1:016x}{h2:016x}-{:x}", bytes.len())
}

fn make_preview(text: &str) -> String {
    let trimmed = text.trim();
    let mut out = String::with_capacity(trimmed.len().min(PREVIEW_MAX_CHARS));
    for (idx, ch) in trimmed.chars().enumerate() {
        if idx >= PREVIEW_MAX_CHARS {
            out.push('…');
            break;
        }
        out.push(ch);
    }
    out
}

fn ensure_private_dir(path: &Path) -> Result<(), String> {
    fs::create_dir_all(path).map_err(|e| format!("Failed creating dir {}: {e}", path.display()))?;
    let _ = fs::set_permissions(path, fs::Permissions::from_mode(0o700));
    Ok(())
}

fn write_private_blob(path: &Path, bytes: &[u8]) -> Result<(), String> {
    if let Some(parent) = path.parent() {
        ensure_private_dir(parent)?;
    }
    let tmp = path.with_file_name(format!(
        ".{}.tmp.{}",
        path.file_name().unwrap_or_default().to_string_lossy(),
        uuid::Uuid::new_v4().simple()
    ));
    let mut file = OpenOptions::new()
        .write(true)
        .create_new(true)
        .mode(0o600)
        .open(&tmp)
        .map_err(|e| format!("Failed creating blob temp file: {e}"))?;
    if let Err(e) = file.write_all(bytes) {
        drop(file);
        let _ = fs::remove_file(&tmp);
        return Err(format!("Failed writing blob: {e}"));
    }
    let _ = file.sync_all();
    drop(file);
    let _ = fs::set_permissions(&tmp, fs::Permissions::from_mode(0o600));
    fs::rename(&tmp, path).map_err(|e| {
        let _ = fs::remove_file(&tmp);
        format!("Failed committing blob: {e}")
    })
}

fn ext_for_mime(mime: &str) -> &'static str {
    match mime {
        "image/png" => "png",
        "image/jpeg" => "jpg",
        "image/webp" => "webp",
        _ => "txt",
    }
}

fn is_image_mime(mime: &str) -> bool {
    matches!(mime, "image/png" | "image/jpeg" | "image/webp")
}

/// Picks the preferred MIME type to ingest from a Wayland offer, returning `None` for
/// self-owned offers or password-manager secrets.
pub fn select_offer_mime(mimes: &[String]) -> Option<String> {
    if mimes
        .iter()
        .any(|m| m == SELF_MARKER_MIME || m == PASSWORD_HINT_MIME)
    {
        return None;
    }
    let has = |target: &str| mimes.iter().any(|m| m == target);

    // Prefer image if offered alongside no plain text (e.g. screenshots / image copies).
    let has_text = has("text/plain;charset=utf-8") || has("text/plain");
    if !has_text {
        for img in ["image/png", "image/jpeg", "image/webp"] {
            if has(img) {
                return Some(img.to_string());
            }
        }
    }
    for txt in [
        "text/plain;charset=utf-8",
        "text/plain",
        "UTF8_STRING",
        "STRING",
    ] {
        if has(txt) {
            return Some(txt.to_string());
        }
    }
    for img in ["image/png", "image/jpeg", "image/webp"] {
        if has(img) {
            return Some(img.to_string());
        }
    }
    None
}

fn select_image_mime(mimes: &[String]) -> Option<String> {
    for img in ["image/png", "image/jpeg", "image/webp"] {
        if mimes.iter().any(|m| m == img) {
            return Some(img.to_string());
        }
    }
    None
}

fn select_text_mime(mimes: &[String]) -> Option<String> {
    for txt in [
        "text/plain;charset=utf-8",
        "text/plain",
        "UTF8_STRING",
        "STRING",
    ] {
        if mimes.iter().any(|m| m == txt) {
            return Some(txt.to_string());
        }
    }
    None
}

fn normalize_mime_for_store(mime: &str) -> String {
    if is_image_mime(mime) {
        mime.to_string()
    } else {
        "text/plain".to_string()
    }
}

struct ClipboardStore {
    root_dir: PathBuf,
    blobs_dir: PathBuf,
    index_path: PathBuf,
    entries: Vec<ClipboardEntry>,
}

impl ClipboardStore {
    fn open(root_dir: PathBuf) -> Self {
        let blobs_dir = root_dir.join("blobs");
        let index_path = root_dir.join("index.json");
        let _ = ensure_private_dir(&blobs_dir);

        let mut store = Self {
            root_dir,
            blobs_dir,
            index_path,
            entries: Vec::new(),
        };

        if store.index_path.is_file() {
            if let Ok(raw) = fs::read_to_string(&store.index_path) {
                if let Ok(parsed) = serde_json::from_str::<Vec<ClipboardEntry>>(&raw) {
                    store.entries = parsed;
                }
            }
        } else {
            store.migrate_legacy_pins();
        }
        store
    }

    fn migrate_legacy_pins(&mut self) {
        let Some(parent) = self.root_dir.parent() else {
            return;
        };
        let legacy_path = parent.join("clip-pins.json");
        if !legacy_path.is_file() {
            return;
        }
        let Ok(raw) = fs::read_to_string(&legacy_path) else {
            return;
        };
        let Ok(pins) = serde_json::from_str::<Vec<LegacyClipPin>>(&raw) else {
            return;
        };
        if pins.is_empty() {
            return;
        }
        for p in pins.into_iter().rev() {
            if p.is_image && !p.image_path.is_empty() {
                let src = Path::new(&p.image_path);
                if let Ok(bytes) = fs::read(src) {
                    if !bytes.is_empty() && bytes.len() <= MAX_PAYLOAD_BYTES {
                        let mime = match src
                            .extension()
                            .and_then(|e| e.to_str())
                            .map(|s| s.to_ascii_lowercase())
                            .as_deref()
                        {
                            Some("jpg") | Some("jpeg") => "image/jpeg",
                            Some("webp") => "image/webp",
                            _ => "image/png",
                        };
                        let id = self.record_internal(mime, &bytes, true);
                        if !p.created_at.is_empty() {
                            if let Some(e) = self.entries.iter_mut().find(|e| e.id == id) {
                                e.created_at = p.created_at;
                            }
                        }
                    }
                }
            } else if !p.is_image {
                let txt = if !p.text.is_empty() {
                    p.text
                } else {
                    p.preview
                };
                if !txt.is_empty() {
                    let id = self.record_internal("text/plain", txt.as_bytes(), true);
                    if !p.created_at.is_empty() {
                        if let Some(e) = self.entries.iter_mut().find(|e| e.id == id) {
                            e.created_at = p.created_at;
                        }
                    }
                }
            }
        }
        self.save();
    }

    fn save(&self) {
        if let Ok(json) = serde_json::to_string_pretty(&self.entries) {
            let _ = atomic_write_secret_text(&self.index_path, &json);
        }
    }

    fn remove_blob(&self, blob_file: &Option<String>) {
        if let Some(name) = blob_file {
            if !name.contains('/') && !name.contains("..") {
                let _ = fs::remove_file(self.blobs_dir.join(name));
            }
        }
    }

    fn record(&mut self, mime: &str, bytes: &[u8]) -> Option<String> {
        if bytes.is_empty() || bytes.len() > MAX_PAYLOAD_BYTES {
            return None;
        }
        let norm_mime = normalize_mime_for_store(mime);
        if !is_image_mime(&norm_mime) {
            let s = String::from_utf8_lossy(bytes);
            if s.trim().is_empty() {
                return None;
            }
        }
        let id = self.record_internal(&norm_mime, bytes, false);
        self.save();
        Some(id)
    }

    fn record_internal(&mut self, norm_mime: &str, bytes: &[u8], force_pin: bool) -> String {
        let hash = content_hash(norm_mime, bytes);
        let now = Utc::now().to_rfc3339();

        // Dedup: promote existing item while keeping its id and pinned state.
        if let Some(pos) = self.entries.iter().position(|e| e.hash == hash) {
            let mut existing = self.entries.remove(pos);
            existing.created_at = now;
            if force_pin {
                existing.pinned = true;
            }
            let id = existing.id.clone();
            self.entries.insert(0, existing);
            return id;
        }

        let id = format!("clip-{}", uuid::Uuid::new_v4().simple());
        let is_image = is_image_mime(norm_mime);
        let (preview, text, blob_file) = if is_image {
            let fname = format!("{id}.{}", ext_for_mime(norm_mime));
            let _ = write_private_blob(&self.blobs_dir.join(&fname), bytes);
            let label = format!(
                "Image ({})",
                norm_mime.trim_start_matches("image/").to_uppercase()
            );
            (label, None, Some(fname))
        } else {
            let s = String::from_utf8_lossy(bytes).to_string();
            let prev = make_preview(&s);
            if bytes.len() > INLINE_TEXT_MAX_BYTES {
                let fname = format!("{id}.txt");
                let _ = write_private_blob(&self.blobs_dir.join(&fname), bytes);
                (prev, None, Some(fname))
            } else {
                (prev, Some(s), None)
            }
        };

        self.entries.insert(
            0,
            ClipboardEntry {
                id: id.clone(),
                is_image,
                mime_type: norm_mime.to_string(),
                preview,
                hash,
                size_bytes: bytes.len(),
                pinned: force_pin,
                created_at: now,
                text,
                blob_file,
            },
        );

        // Enforce unpinned retention cap while never evicting pinned items.
        let mut unpinned_seen = 0usize;
        let mut removed_blobs = Vec::new();
        self.entries.retain(|e| {
            if e.pinned {
                return true;
            }
            unpinned_seen += 1;
            if unpinned_seen <= MAX_HISTORY_ITEMS {
                true
            } else {
                removed_blobs.push(e.blob_file.clone());
                false
            }
        });
        for b in removed_blobs {
            self.remove_blob(&b);
        }
        id
    }

    fn load_payload(&self, entry: &ClipboardEntry) -> Option<(String, Vec<u8>)> {
        if let Some(ref txt) = entry.text {
            return Some((entry.mime_type.clone(), txt.as_bytes().to_vec()));
        }
        if let Some(ref fname) = entry.blob_file {
            if !fname.contains('/') && !fname.contains("..") {
                if let Ok(bytes) = fs::read(self.blobs_dir.join(fname)) {
                    return Some((entry.mime_type.clone(), bytes));
                }
            }
        }
        None
    }

    fn view(&self, entry: &ClipboardEntry) -> ClipboardItemView {
        let thumb_path = if entry.is_image {
            entry
                .blob_file
                .as_ref()
                .map(|f| format!("file://{}", self.blobs_dir.join(f).display()))
                .unwrap_or_default()
        } else {
            String::new()
        };
        ClipboardItemView {
            id: entry.id.clone(),
            is_image: entry.is_image,
            mime_type: entry.mime_type.clone(),
            preview: entry.preview.clone(),
            thumb_path,
            pinned: entry.pinned,
            size_bytes: entry.size_bytes,
            created_at: entry.created_at.clone(),
        }
    }

    fn list(&self, limit: usize) -> Vec<ClipboardItemView> {
        let mut pinned = Vec::new();
        let mut unpinned = Vec::new();
        for e in &self.entries {
            if e.pinned {
                pinned.push(self.view(e));
            } else {
                unpinned.push(self.view(e));
            }
        }
        pinned.extend(unpinned);
        pinned.truncate(limit.clamp(1, MAX_HISTORY_ITEMS + 100));
        pinned
    }

    fn toggle_pin(&mut self, id: &str, force: Option<bool>) -> Result<ClipboardItemView, String> {
        let cloned = {
            let Some(entry) = self.entries.iter_mut().find(|e| e.id == id) else {
                return Err("Clipboard item not found.".to_string());
            };
            entry.pinned = force.unwrap_or(!entry.pinned);
            entry.clone()
        };
        let view = self.view(&cloned);
        self.save();
        Ok(view)
    }

    fn delete(&mut self, id: &str) -> bool {
        if let Some(pos) = self.entries.iter().position(|e| e.id == id) {
            let removed = self.entries.remove(pos);
            self.remove_blob(&removed.blob_file);
            self.save();
            true
        } else {
            false
        }
    }

    fn clear_unpinned(&mut self) -> usize {
        let before = self.entries.len();
        let mut removed_blobs = Vec::new();
        self.entries.retain(|e| {
            if e.pinned {
                true
            } else {
                removed_blobs.push(e.blob_file.clone());
                false
            }
        });
        for b in removed_blobs {
            self.remove_blob(&b);
        }
        self.save();
        before.saturating_sub(self.entries.len())
    }

    fn newest_matching(&self, want_image: bool) -> Option<(String, Vec<u8>)> {
        let entry = self.entries.iter().find(|e| e.is_image == want_image)?;
        self.load_payload(entry)
    }
}

#[derive(Clone)]
struct OwnedPayload {
    mime_type: String,
    is_image: bool,
    bytes: Arc<Vec<u8>>,
}

enum ManagerCmd {
    SetSelection(OwnedPayload),
    ReadCurrent {
        want_image: bool,
        reply: mpsc::Sender<Option<(String, Vec<u8>)>>,
    },
    Shutdown,
}

struct ActiveWorker {
    tx: mpsc::Sender<ManagerCmd>,
    wake_tx: OwnedFd,
    join: JoinHandle<()>,
}

impl ActiveWorker {
    fn poke(&self) {
        let _ = rustix::io::write(self.wake_tx.as_fd(), &[1u8]);
    }
}

pub struct ClipboardManager {
    store: Arc<Mutex<ClipboardStore>>,
    owned: Arc<Mutex<Option<OwnedPayload>>>,
    worker: Mutex<Option<ActiveWorker>>,
}

impl ClipboardManager {
    pub fn new(root_dir: PathBuf) -> Self {
        Self {
            store: Arc::new(Mutex::new(ClipboardStore::open(root_dir))),
            owned: Arc::new(Mutex::new(None)),
            worker: Mutex::new(None),
        }
    }

    pub fn is_supported() -> bool {
        super::probe_wayland_capabilities().data_control
    }

    pub fn start(&self, on_change: Option<Arc<dyn Fn() + Send + Sync>>) {
        let mut wg = self.worker.lock().unwrap_or_else(|e| e.into_inner());
        if let Some(ref w) = *wg {
            if !w.join.is_finished() {
                return;
            }
        }
        let (tx, rx) = mpsc::channel::<ManagerCmd>();
        let Ok((wake_rx, wake_tx)) = pipe_with(PipeFlags::CLOEXEC | PipeFlags::NONBLOCK) else {
            return;
        };
        let store = Arc::clone(&self.store);
        let owned = Arc::clone(&self.owned);
        if let Ok(join) = std::thread::Builder::new()
            .name("nova-clipboard".to_string())
            .spawn(move || {
                run_clipboard_supervisor(store, owned, rx, wake_rx, on_change);
            })
        {
            *wg = Some(ActiveWorker { tx, wake_tx, join });
        }
    }

    pub fn shutdown(&self) {
        let old = {
            let mut wg = self.worker.lock().unwrap_or_else(|e| e.into_inner());
            wg.take()
        };
        if let Some(w) = old {
            let _ = w.tx.send(ManagerCmd::Shutdown);
            w.poke();
            let _ = w.join.join();
        }
    }

    pub fn list(&self, limit: usize) -> Vec<ClipboardItemView> {
        self.store
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .list(limit)
    }

    pub fn toggle_pin(&self, id: &str, force: Option<bool>) -> Result<ClipboardItemView, String> {
        self.store
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .toggle_pin(id, force)
    }

    pub fn delete(&self, id: &str) -> bool {
        self.store
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .delete(id)
    }

    pub fn clear_history(&self) -> usize {
        self.store
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .clear_unpinned()
    }

    pub fn copy_text(&self, text: &str, record_history: bool) -> Result<(), String> {
        self.copy_bytes("text/plain", text.as_bytes().to_vec(), record_history)
    }

    pub fn copy_bytes(
        &self,
        mime_type: &str,
        bytes: Vec<u8>,
        record_history: bool,
    ) -> Result<(), String> {
        if bytes.len() > MAX_PAYLOAD_BYTES {
            return Err("Clipboard payload exceeds 20 MB limit.".to_string());
        }
        let norm = normalize_mime_for_store(mime_type);
        let is_image = is_image_mime(&norm);
        if record_history {
            let _ = self
                .store
                .lock()
                .unwrap_or_else(|e| e.into_inner())
                .record(&norm, &bytes);
        }
        let payload = OwnedPayload {
            mime_type: norm,
            is_image,
            bytes: Arc::new(bytes),
        };
        *self.owned.lock().unwrap_or_else(|e| e.into_inner()) = Some(payload.clone());

        let wg = self.worker.lock().unwrap_or_else(|e| e.into_inner());
        if let Some(ref w) = *wg {
            let _ = w.tx.send(ManagerCmd::SetSelection(payload));
            w.poke();
        }
        Ok(())
    }

    pub fn copy_item(&self, id: &str) -> Result<(), String> {
        let payload = {
            let mut st = self.store.lock().unwrap_or_else(|e| e.into_inner());
            let Some(entry) = st.entries.iter().find(|e| e.id == id).cloned() else {
                return Err("Clipboard item not found.".to_string());
            };
            let Some((mime, bytes)) = st.load_payload(&entry) else {
                return Err("Clipboard item data is unavailable.".to_string());
            };
            let _ = st.record(&mime, &bytes);
            (mime, bytes)
        };
        self.copy_bytes(&payload.0, payload.1, false)
    }

    pub fn read_current_text(&self) -> Result<Option<String>, String> {
        if let Some(own) = self.owned.lock().unwrap_or_else(|e| e.into_inner()).clone() {
            if !own.is_image {
                let s = String::from_utf8_lossy(&own.bytes).to_string();
                return Ok((!s.is_empty()).then_some(s));
            }
            return Ok(None);
        }
        let raw = self.request_current_offer(false);
        if let Some((_mime, bytes)) = raw {
            let s = String::from_utf8_lossy(&bytes).to_string();
            return Ok((!s.is_empty()).then_some(s));
        }
        let fallback = self
            .store
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .newest_matching(false);
        Ok(fallback.and_then(|(_, b)| {
            let s = String::from_utf8_lossy(&b).to_string();
            (!s.is_empty()).then_some(s)
        }))
    }

    pub fn read_current_image(&self) -> Result<Option<(String, Vec<u8>)>, String> {
        if let Some(own) = self.owned.lock().unwrap_or_else(|e| e.into_inner()).clone() {
            if own.is_image {
                return Ok(Some((own.mime_type, (*own.bytes).clone())));
            }
            return Ok(None);
        }
        if let Some(res) = self.request_current_offer(true) {
            return Ok(Some(res));
        }
        Ok(None)
    }

    fn request_current_offer(&self, want_image: bool) -> Option<(String, Vec<u8>)> {
        let (reply_tx, reply_rx) = mpsc::channel();
        {
            let wg = self.worker.lock().unwrap_or_else(|e| e.into_inner());
            let w = wg.as_ref()?;
            w.tx.send(ManagerCmd::ReadCurrent {
                want_image,
                reply: reply_tx,
            })
            .ok()?;
            w.poke();
        }
        reply_rx.recv_timeout(Duration::from_secs(2)).ok().flatten()
    }
}

impl Drop for ClipboardManager {
    fn drop(&mut self) {
        self.shutdown();
    }
}

fn read_fd_with_timeout(read_fd: OwnedFd, timeout: Duration) -> Option<Vec<u8>> {
    let deadline = Instant::now() + timeout;
    let mut out = Vec::new();
    let mut buf = [0u8; 8192];
    let mut file = std::fs::File::from(read_fd);
    loop {
        let rem = deadline.saturating_duration_since(Instant::now());
        if rem.is_zero() {
            return None;
        }
        let Ok(ts) = rustix::event::Timespec::try_from(rem) else {
            return None;
        };
        let mut fds = [PollFd::new(&file, PollFlags::IN)];
        match poll(&mut fds, Some(&ts)) {
            Ok(0) => return None,
            Ok(_) => {}
            Err(_) => return None,
        }
        match file.read(&mut buf) {
            Ok(0) => return Some(out),
            Ok(n) => {
                if out.len().saturating_add(n) > MAX_PAYLOAD_BYTES {
                    return None;
                }
                out.extend_from_slice(&buf[..n]);
            }
            Err(e) if e.kind() == std::io::ErrorKind::WouldBlock => continue,
            Err(_) => return None,
        }
    }
}

fn drain_pipe(fd: &OwnedFd) {
    let Ok(cloned) = fd.try_clone() else {
        return;
    };
    let mut f = std::fs::File::from(cloned);
    let mut buf = [0u8; 64];
    loop {
        match f.read(&mut buf) {
            Ok(0) | Err(_) => break,
            Ok(_) => {}
        }
    }
}

struct ClipWlState {
    manager: Option<zwlr_data_control_manager_v1::ZwlrDataControlManagerV1>,
    seat: Option<wl_seat::WlSeat>,
    device: Option<zwlr_data_control_device_v1::ZwlrDataControlDeviceV1>,
    pending_offers: HashMap<ObjectId, Vec<String>>,
    current_offer: Option<(
        zwlr_data_control_offer_v1::ZwlrDataControlOfferV1,
        Vec<String>,
    )>,
    active_sources: HashMap<
        ObjectId,
        (
            zwlr_data_control_source_v1::ZwlrDataControlSourceV1,
            Arc<Vec<u8>>,
        ),
    >,
    store: Arc<Mutex<ClipboardStore>>,
    owned: Arc<Mutex<Option<OwnedPayload>>>,
    on_change: Option<Arc<dyn Fn() + Send + Sync>>,
    finished: bool,
}

impl ClipWlState {
    fn new(
        store: Arc<Mutex<ClipboardStore>>,
        owned: Arc<Mutex<Option<OwnedPayload>>>,
        on_change: Option<Arc<dyn Fn() + Send + Sync>>,
    ) -> Self {
        Self {
            manager: None,
            seat: None,
            device: None,
            pending_offers: HashMap::new(),
            current_offer: None,
            active_sources: HashMap::new(),
            store,
            owned,
            on_change,
            finished: false,
        }
    }

    fn ensure_device(&mut self, qh: &QueueHandle<Self>) {
        if self.device.is_none() {
            if let (Some(mgr), Some(seat)) = (self.manager.as_ref(), self.seat.as_ref()) {
                self.device = Some(mgr.get_data_device(seat, qh, ()));
            }
        }
    }

    fn set_selection(&mut self, payload: OwnedPayload, conn: &Connection, qh: &QueueHandle<Self>) {
        let Some(mgr) = self.manager.as_ref() else {
            return;
        };
        let Some(dev) = self.device.as_ref() else {
            return;
        };
        let source = mgr.create_data_source(qh, ());
        if payload.is_image {
            source.offer(payload.mime_type.clone());
        } else {
            for mime in [
                "text/plain;charset=utf-8",
                "text/plain",
                "UTF8_STRING",
                "STRING",
                "TEXT",
            ] {
                source.offer(mime.to_string());
            }
        }
        source.offer(SELF_MARKER_MIME.to_string());
        dev.set_selection(Some(&source));
        let sid = source.id();
        self.active_sources
            .insert(sid, (source, Arc::clone(&payload.bytes)));
        *self.owned.lock().unwrap_or_else(|e| e.into_inner()) = Some(payload);
        let _ = conn.flush();
    }

    fn read_offer_async(
        offer: &zwlr_data_control_offer_v1::ZwlrDataControlOfferV1,
        mime: String,
        conn: &Connection,
        on_done: impl FnOnce(Option<Vec<u8>>) + Send + 'static,
    ) {
        let Ok((read_fd, write_fd)) = pipe_with(PipeFlags::CLOEXEC | PipeFlags::NONBLOCK) else {
            on_done(None);
            return;
        };
        offer.receive(mime, write_fd.as_fd());
        let _ = conn.flush();
        // Drop write end immediately so EOF arrives once the source client finishes writing.
        drop(write_fd);
        std::thread::spawn(move || {
            let data = read_fd_with_timeout(read_fd, Duration::from_secs(2));
            on_done(data);
        });
    }
}

delegate_noop!(ClipWlState: ignore wl_seat::WlSeat);
delegate_noop!(ClipWlState: ignore zwlr_data_control_manager_v1::ZwlrDataControlManagerV1);

impl Dispatch<wl_registry::WlRegistry, ()> for ClipWlState {
    fn event(
        state: &mut Self,
        registry: &wl_registry::WlRegistry,
        event: wl_registry::Event,
        _data: &(),
        _conn: &Connection,
        qh: &QueueHandle<Self>,
    ) {
        if let wl_registry::Event::Global {
            name,
            interface,
            version,
        } = event
        {
            if interface == "zwlr_data_control_manager_v1" && state.manager.is_none() {
                state.manager = Some(registry.bind(name, version.min(2), qh, ()));
                state.ensure_device(qh);
            } else if interface == "wl_seat" && state.seat.is_none() {
                state.seat = Some(registry.bind(name, version.min(7), qh, ()));
                state.ensure_device(qh);
            }
        }
    }
}

impl Dispatch<zwlr_data_control_offer_v1::ZwlrDataControlOfferV1, ()> for ClipWlState {
    fn event(
        state: &mut Self,
        offer: &zwlr_data_control_offer_v1::ZwlrDataControlOfferV1,
        event: zwlr_data_control_offer_v1::Event,
        _data: &(),
        _conn: &Connection,
        _qh: &QueueHandle<Self>,
    ) {
        if let zwlr_data_control_offer_v1::Event::Offer { mime_type } = event {
            state
                .pending_offers
                .entry(offer.id())
                .or_default()
                .push(mime_type);
        }
    }
}

impl Dispatch<zwlr_data_control_source_v1::ZwlrDataControlSourceV1, ()> for ClipWlState {
    fn event(
        state: &mut Self,
        source: &zwlr_data_control_source_v1::ZwlrDataControlSourceV1,
        event: zwlr_data_control_source_v1::Event,
        _data: &(),
        _conn: &Connection,
        _qh: &QueueHandle<Self>,
    ) {
        match event {
            zwlr_data_control_source_v1::Event::Send { mime_type, fd } => {
                if mime_type == SELF_MARKER_MIME {
                    drop(fd);
                    return;
                }
                if let Some((_, bytes)) = state.active_sources.get(&source.id()) {
                    let payload = Arc::clone(bytes);
                    std::thread::spawn(move || {
                        let mut file = std::fs::File::from(fd);
                        let _ = file.write_all(&payload);
                    });
                } else {
                    drop(fd);
                }
            }
            zwlr_data_control_source_v1::Event::Cancelled => {
                if let Some((src, _)) = state.active_sources.remove(&source.id()) {
                    src.destroy();
                }
            }
            _ => {}
        }
    }
}

impl Dispatch<zwlr_data_control_device_v1::ZwlrDataControlDeviceV1, ()> for ClipWlState {
    wayland_client::event_created_child!(ClipWlState, zwlr_data_control_device_v1::ZwlrDataControlDeviceV1, [
        zwlr_data_control_device_v1::EVT_DATA_OFFER_OPCODE => (zwlr_data_control_offer_v1::ZwlrDataControlOfferV1, ()),
    ]);

    fn event(
        state: &mut Self,
        _device: &zwlr_data_control_device_v1::ZwlrDataControlDeviceV1,
        event: zwlr_data_control_device_v1::Event,
        _data: &(),
        conn: &Connection,
        _qh: &QueueHandle<Self>,
    ) {
        match event {
            zwlr_data_control_device_v1::Event::DataOffer { id } => {
                state.pending_offers.insert(id.id(), Vec::new());
            }
            zwlr_data_control_device_v1::Event::PrimarySelection { id: Some(offer) } => {
                state.pending_offers.remove(&offer.id());
                offer.destroy();
            }
            zwlr_data_control_device_v1::Event::PrimarySelection { id: None } => {}
            zwlr_data_control_device_v1::Event::Selection { id } => {
                if let Some((old, _)) = state.current_offer.take() {
                    old.destroy();
                }
                let Some(offer) = id else {
                    return;
                };
                let mimes = state.pending_offers.remove(&offer.id()).unwrap_or_default();
                if mimes.iter().any(|m| m == SELF_MARKER_MIME) {
                    offer.destroy();
                    return;
                }
                // External app now owns the clipboard.
                *state.owned.lock().unwrap_or_else(|e| e.into_inner()) = None;
                let chosen = select_offer_mime(&mimes);
                state.current_offer = Some((offer.clone(), mimes));
                if let Some(mime) = chosen {
                    let store = Arc::clone(&state.store);
                    let cb = state.on_change.clone();
                    let mime_clone = mime.clone();
                    Self::read_offer_async(&offer, mime, conn, move |opt| {
                        if let Some(bytes) = opt {
                            let stored = store
                                .lock()
                                .unwrap_or_else(|e| e.into_inner())
                                .record(&mime_clone, &bytes);
                            if stored.is_some() {
                                if let Some(f) = cb {
                                    f();
                                }
                            }
                        }
                    });
                }
            }
            zwlr_data_control_device_v1::Event::Finished => {
                state.finished = true;
            }
            _ => {}
        }
    }
}

fn run_clipboard_supervisor(
    store: Arc<Mutex<ClipboardStore>>,
    owned: Arc<Mutex<Option<OwnedPayload>>>,
    rx: mpsc::Receiver<ManagerCmd>,
    wake_rx: OwnedFd,
    on_change: Option<Arc<dyn Fn() + Send + Sync>>,
) {
    loop {
        let should_exit = run_clipboard_session(&store, &owned, &rx, &wake_rx, &on_change);
        if should_exit {
            break;
        }
        // Brief backoff before reconnecting if the compositor restarted.
        let mut wait_left = Duration::from_secs(2);
        let start = Instant::now();
        while wait_left > Duration::ZERO {
            if let Ok(cmd) = rx.recv_timeout(wait_left) {
                match cmd {
                    ManagerCmd::Shutdown => return,
                    ManagerCmd::ReadCurrent { reply, .. } => {
                        let _ = reply.send(None);
                    }
                    ManagerCmd::SetSelection(_) => {}
                }
            }
            wait_left = Duration::from_secs(2).saturating_sub(start.elapsed());
        }
    }
}

fn run_clipboard_session(
    store: &Arc<Mutex<ClipboardStore>>,
    owned: &Arc<Mutex<Option<OwnedPayload>>>,
    rx: &mpsc::Receiver<ManagerCmd>,
    wake_rx: &OwnedFd,
    on_change: &Option<Arc<dyn Fn() + Send + Sync>>,
) -> bool {
    let Ok(conn) = connect_wayland() else {
        return false;
    };
    let mut queue = conn.new_event_queue::<ClipWlState>();
    let qh = queue.handle();
    let display = conn.display();
    let _registry = display.get_registry(&qh, ());

    let mut state = ClipWlState::new(Arc::clone(store), Arc::clone(owned), on_change.clone());
    if queue.roundtrip(&mut state).is_err() {
        return false;
    }
    if state.manager.is_none() || state.seat.is_none() {
        return false;
    }
    state.ensure_device(&qh);
    if queue.roundtrip(&mut state).is_err() {
        return false;
    }

    // If caller copied content before Wayland connected, advertise it now.
    if let Some(pending) = owned.lock().unwrap_or_else(|e| e.into_inner()).clone() {
        state.set_selection(pending, &conn, &qh);
    }

    while !state.finished {
        let _ = queue.dispatch_pending(&mut state);
        let _ = conn.flush();

        while let Ok(cmd) = rx.try_recv() {
            match cmd {
                ManagerCmd::SetSelection(payload) => {
                    state.set_selection(payload, &conn, &qh);
                }
                ManagerCmd::ReadCurrent { want_image, reply } => {
                    if let Some((ref offer, ref mimes)) = state.current_offer {
                        let chosen = if want_image {
                            select_image_mime(mimes)
                        } else {
                            select_text_mime(mimes)
                        };
                        if let Some(mime) = chosen {
                            let m_ret = mime.clone();
                            ClipWlState::read_offer_async(offer, mime, &conn, move |opt| {
                                let _ = reply.send(opt.map(|b| (m_ret, b)));
                            });
                            continue;
                        }
                    }
                    let _ = reply.send(None);
                }
                ManagerCmd::Shutdown => return true,
            }
        }

        let Some(guard) = queue.prepare_read() else {
            continue;
        };
        let wl_fd = guard.connection_fd();
        let mut fds = [
            PollFd::new(&wl_fd, PollFlags::IN),
            PollFd::new(wake_rx, PollFlags::IN),
        ];
        if poll(&mut fds, None).is_err() {
            drop(guard);
            continue;
        }
        let wl_ready = fds[0].revents().intersects(PollFlags::IN);
        let wl_err = fds[0]
            .revents()
            .intersects(PollFlags::ERR | PollFlags::HUP | PollFlags::NVAL);
        let wake_ready = fds[1].revents().intersects(PollFlags::IN);
        if wl_ready {
            if guard.read().is_err() {
                return false;
            }
            if queue.dispatch_pending(&mut state).is_err() {
                return false;
            }
        } else {
            drop(guard);
            if wl_err {
                return false;
            }
        }
        if wake_ready {
            drain_pipe(wake_rx);
        }
    }
    false
}

#[cfg(test)]
mod tests {
    use super::*;

    fn temp_dir(tag: &str) -> PathBuf {
        let dir = std::env::temp_dir().join(format!("nova-clip-{tag}-{}", uuid::Uuid::new_v4()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        dir
    }

    #[test]
    fn mime_selection_skips_self_and_password_hints_and_prioritizes_cleanly() {
        let self_mimes = vec!["text/plain".to_string(), SELF_MARKER_MIME.to_string()];
        assert_eq!(select_offer_mime(&self_mimes), None);

        let secret_mimes = vec!["text/plain".to_string(), PASSWORD_HINT_MIME.to_string()];
        assert_eq!(select_offer_mime(&secret_mimes), None);

        let img_only = vec!["image/jpeg".to_string(), "image/png".to_string()];
        assert_eq!(select_offer_mime(&img_only).as_deref(), Some("image/png"));

        let text_and_img = vec![
            "image/png".to_string(),
            "text/plain;charset=utf-8".to_string(),
        ];
        assert_eq!(
            select_offer_mime(&text_and_img).as_deref(),
            Some("text/plain;charset=utf-8")
        );
    }

    #[test]
    fn store_persists_dedups_pins_clears_and_cleans_blobs() {
        let dir = temp_dir("store");
        let mut store = ClipboardStore::open(dir.clone());

        let id_a = store.record("text/plain", b"hello world").unwrap();
        let id_img = store.record("image/png", b"\x89PNGfakepng").unwrap();
        assert_eq!(store.list(10).len(), 2);

        // Pin text and confirm dedup preserves id + pinned state
        let pinned = store.toggle_pin(&id_a, Some(true)).unwrap();
        assert!(pinned.pinned);
        let id_a_again = store.record("text/plain", b"hello world").unwrap();
        assert_eq!(id_a_again, id_a);
        assert!(store.list(10).iter().find(|i| i.id == id_a).unwrap().pinned);

        // Confirm blob exists for image
        let img_blob = store
            .entries
            .iter()
            .find(|e| e.id == id_img)
            .unwrap()
            .blob_file
            .clone()
            .unwrap();
        assert!(dir.join("blobs").join(&img_blob).is_file());

        // Clear removes unpinned image + its blob while preserving pinned text
        let removed = store.clear_unpinned();
        assert_eq!(removed, 1);
        assert!(!dir.join("blobs").join(&img_blob).exists());
        assert_eq!(store.list(10).len(), 1);
        assert_eq!(store.list(10)[0].id, id_a);

        // Reopen from disk and verify persistence
        let mut reopened = ClipboardStore::open(dir.clone());
        assert_eq!(reopened.list(10).len(), 1);
        assert_eq!(reopened.list(10)[0].id, id_a);
        assert!(reopened.delete(&id_a));
        assert!(reopened.list(10).is_empty());

        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn store_enforces_unpinned_eviction_cap_without_dropping_pins() {
        let dir = temp_dir("cap");
        let mut store = ClipboardStore::open(dir.clone());

        let pin_id = store.record("text/plain", b"important pin").unwrap();
        store.toggle_pin(&pin_id, Some(true)).unwrap();

        for i in 0..(MAX_HISTORY_ITEMS + 15) {
            store
                .record("text/plain", format!("entry-{i}").as_bytes())
                .unwrap();
        }
        let all = store.list(MAX_HISTORY_ITEMS + 20);
        assert_eq!(all.len(), MAX_HISTORY_ITEMS + 1);
        assert!(all.iter().any(|it| it.id == pin_id && it.pinned));

        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn migrates_legacy_clip_pins_json_once() {
        let root = temp_dir("migrate");
        let clip_dir = root.join("clipboard");
        let legacy_img = root.join("legacy.png");
        fs::write(&legacy_img, b"\x89PNGtest").unwrap();
        let legacy_json = serde_json::json!([
            {
                "isImage": false,
                "preview": "saved note",
                "text": "full saved note",
                "createdAt": "2026-12-01T00:00:00Z"
            },
            {
                "isImage": true,
                "imagePath": legacy_img.to_string_lossy(),
                "createdAt": "2026-12-01T00:01:00Z"
            }
        ]);
        fs::write(
            root.join("clip-pins.json"),
            serde_json::to_string(&legacy_json).unwrap(),
        )
        .unwrap();

        let store = ClipboardStore::open(clip_dir);
        let items = store.list(10);
        assert_eq!(items.len(), 2);
        assert!(items.iter().all(|i| i.pinned));
        assert!(items
            .iter()
            .any(|i| !i.is_image && i.preview == "full saved note"));
        assert!(items
            .iter()
            .any(|i| i.is_image && i.thumb_path.starts_with("file://")));
        assert!(root.join("clip-pins.json").is_file());

        let _ = fs::remove_dir_all(&root);
    }
}
