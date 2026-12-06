//! Session artifact reader and sandboxed `<agent-embed>` capability ticket runtime.

use super::{normalize_path_key, AppCore};
use std::fs;
use std::path::Path;

#[derive(Debug, Clone)]
pub struct EmbedTicketEntry {
    pub file_path: String,
    pub conversation_id: Option<String>,
    pub embed_id: String,
    pub inline: bool,
    pub expires_at: std::time::Instant,
}

fn percent_decode_path(raw: &str) -> String {
    let bytes = raw.as_bytes();
    let mut out = Vec::with_capacity(bytes.len());
    let mut i = 0;
    while i < bytes.len() {
        if bytes[i] == b'%' && i + 2 < bytes.len() {
            let h1 = (bytes[i + 1] as char).to_digit(16);
            let h2 = (bytes[i + 2] as char).to_digit(16);
            if let (Some(d1), Some(d2)) = (h1, h2) {
                out.push(((d1 << 4) | d2) as u8);
                i += 3;
                continue;
            }
        }
        out.push(bytes[i]);
        i += 1;
    }
    String::from_utf8_lossy(&out).to_string()
}

pub fn normalize_embed_file_path(raw: &str) -> String {
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return String::new();
    }
    let without_scheme = if let Some(rest) = trimmed.strip_prefix("file://") {
        rest
    } else {
        trimmed
    };
    let before_frag = without_scheme
        .split('#')
        .next()
        .unwrap_or(without_scheme)
        .split('?')
        .next()
        .unwrap_or(without_scheme);
    let decoded = percent_decode_path(before_frag);
    let d_bytes = decoded.as_bytes();
    if d_bytes.len() >= 3
        && d_bytes[0] == b'/'
        && d_bytes[1].is_ascii_alphabetic()
        && d_bytes[2] == b':'
    {
        decoded[1..].to_string()
    } else if !decoded.starts_with('/')
        && !(d_bytes.len() >= 2 && d_bytes[0].is_ascii_alphabetic() && d_bytes[1] == b':')
        && trimmed.starts_with("file://")
    {
        format!("/{decoded}")
    } else {
        decoded
    }
}

fn find_ascii_ci(haystack: &str, needle_lower: &str) -> Option<usize> {
    let nlen = needle_lower.len();
    if nlen == 0 || haystack.len() < nlen {
        return None;
    }
    let hbytes = haystack.as_bytes();
    let nbytes = needle_lower.as_bytes();
    (0..=hbytes.len() - nlen).find(|&i| {
        hbytes[i..i + nlen]
            .iter()
            .zip(nbytes.iter())
            .all(|(a, b)| a.to_ascii_lowercase() == *b)
    })
}

fn rfind_ascii_ci(haystack: &str, needle_lower: &str) -> Option<usize> {
    let nlen = needle_lower.len();
    if nlen == 0 || haystack.len() < nlen {
        return None;
    }
    let hbytes = haystack.as_bytes();
    let nbytes = needle_lower.as_bytes();
    (0..=hbytes.len() - nlen).rev().find(|&i| {
        hbytes[i..i + nlen]
            .iter()
            .zip(nbytes.iter())
            .all(|(a, b)| a.to_ascii_lowercase() == *b)
    })
}

pub fn inject_nova_embed_runtime(raw_html: &str, embed_id: &str, inline: bool) -> String {
    let bg_default = if inline {
        "transparent"
    } else {
        "var(--background)"
    };
    let theme_style = format!(
        r#"<style id="nova-agent-embed-vars">
:root {{
  color-scheme: dark;
  --background: #08080b;
  --content: #0b0b0f;
  --card: #0e0e14;
  --sidebar: #09090d;
  --card-border: rgba(255, 255, 255, 0.09);
  --border: rgba(255, 255, 255, 0.11);
  --foreground: #f4f3f0;
  --muted-foreground: #8c8b9b;
  --placeholder: #6b6a7a;
  --code-foreground: #e4e4e7;
  --primary: #f4f3f0;
  --primary-foreground: #08080b;
  --secondary: rgba(255, 255, 255, 0.065);
  --secondary-foreground: #f4f3f0;
  --accent: #a78bfa;
  --link: #c4b5fd;
  --success: #34d399;
  --warning: #fbbf24;
  --error: #f87171;
  --chart-1: #a78bfa;
  --chart-2: #60a5fa;
  --chart-3: #34d399;
  --chart-4: #fbbf24;
  --chart-5: #f472b6;
  --chart-6: #38bdf8;
}}
html {{
  margin: 0;
  padding: 0;
  height: auto !important;
  min-height: 0 !important;
  background: {bg_default};
}}
body {{
  margin: 0;
  padding: 0;
  display: flow-root;
  height: auto !important;
  min-height: 0 !important;
  background: {bg_default};
  color: var(--foreground);
  font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Inter, system-ui, sans-serif;
  font-size: 14px;
  line-height: 1.5;
}}
</style>"#
    );

    let embed_id_json =
        serde_json::to_string(embed_id).unwrap_or_else(|_| "\"nova-embed\"".to_string());
    let bridge_script = format!(
        r#"<script id="nova-agent-embed-bridge">
(function() {{
  var EMBED_ID = {embed_id_json};
  var lastHeight = 0;
  var rafId = 0;

  function measureContentHeight() {{
    var body = document.body;
    if (!body) return 0;
    var bodyRect = body.getBoundingClientRect();
    var h = Math.max(bodyRect.height, body.offsetHeight);
    var kids = body.children;
    for (var i = 0; i < kids.length; i++) {{
      var el = kids[i];
      if (el.id === "nova-agent-embed-bridge") continue;
      var r = el.getBoundingClientRect();
      var span = r.bottom - bodyRect.top;
      if (span > h) h = span;
    }}
    return Math.ceil(h);
  }}

  function postSize() {{
    rafId = 0;
    var h = measureContentHeight();
    if (h > 0 && Math.abs(h - lastHeight) >= 1) {{
      lastHeight = h;
      try {{
        window.parent.postMessage({{ type: "nova-agent-embed-resize", embedId: EMBED_ID, height: h }}, "*");
      }} catch (_e) {{}}
    }}
  }}

  function scheduleMeasure() {{
    if (!rafId) {{
      rafId = window.requestAnimationFrame(postSize);
    }}
  }}

  if (typeof ResizeObserver !== "undefined") {{
    var ro = new ResizeObserver(scheduleMeasure);
    if (document.body) ro.observe(document.body);
    window.addEventListener("DOMContentLoaded", function() {{
      if (document.body) ro.observe(document.body);
      scheduleMeasure();
    }});
  }}

  if (typeof MutationObserver !== "undefined") {{
    var startMo = function() {{
      if (!document.body) return;
      var mo = new MutationObserver(scheduleMeasure);
      mo.observe(document.body, {{ childList: true, subtree: true, attributes: true }});
    }};
    if (document.body) startMo();
    else window.addEventListener("DOMContentLoaded", startMo);
  }}

  window.addEventListener("load", scheduleMeasure);
  window.addEventListener("resize", scheduleMeasure);
  document.addEventListener("click", function() {{
    scheduleMeasure();
    setTimeout(scheduleMeasure, 50);
  }}, true);
  document.addEventListener("input", scheduleMeasure, true);
  document.addEventListener("change", scheduleMeasure, true);

  [30, 100, 260, 600, 1200].forEach(function(ms) {{
    setTimeout(scheduleMeasure, ms);
  }});
  scheduleMeasure();
}})();
</script>"#
    );

    let with_style = if let Some(head_pos) = find_ascii_ci(raw_html, "<head") {
        if let Some(rel_gt) = raw_html[head_pos..].find('>') {
            let insert_at = head_pos + rel_gt + 1;
            format!(
                "{}\n{}{}",
                &raw_html[..insert_at],
                theme_style,
                &raw_html[insert_at..]
            )
        } else {
            format!("{theme_style}\n{raw_html}")
        }
    } else {
        format!("{theme_style}\n{raw_html}")
    };

    if let Some(body_close) = rfind_ascii_ci(&with_style, "</body") {
        format!(
            "{}{}\n{}",
            &with_style[..body_close],
            bridge_script,
            &with_style[body_close..]
        )
    } else {
        format!("{with_style}\n{bridge_script}")
    }
}

impl AppCore {
    /// Safely reads a Markdown or text artifact file associated with a tracked session or Antigravity brain folder.
    pub fn read_session_artifact(
        &self,
        conversation_id: Option<&str>,
        file_path: &str,
    ) -> Result<String, String> {
        let trimmed = file_path.trim();
        if trimmed.is_empty() {
            return Err("Artifact file path is empty".to_string());
        }
        let target_path = Path::new(trimmed);
        let canonical_target = fs::canonicalize(target_path)
            .map_err(|_| "Artifact file does not exist on disk".to_string())?;
        if !canonical_target.is_file() {
            return Err("Path is not a regular file".to_string());
        }

        let norm_target = normalize_path_key(&canonical_target.to_string_lossy());
        let is_brain_artifact = norm_target.contains("/.gemini/antigravity/brain/")
            || norm_target.contains("/.gemini/antigravity-cli/brain/");

        let authorized = is_brain_artifact || {
            let g = self.inner.lock().unwrap();
            g.sessions.iter().any(|s| {
                if let Some(cid) = conversation_id.filter(|c| !c.trim().is_empty()) {
                    if s.conversation_id != cid && s.cli_conversation_id.as_deref() != Some(cid) {
                        return false;
                    }
                }
                let ws_canon = fs::canonicalize(&s.workspace_path)
                    .map(|p| normalize_path_key(&p.to_string_lossy()))
                    .unwrap_or_else(|_| normalize_path_key(&s.workspace_path));
                if !ws_canon.is_empty() && norm_target.starts_with(&format!("{ws_canon}/")) {
                    return true;
                }
                s.artifacts
                    .iter()
                    .chain(s.turns.iter().flat_map(|t| t.artifacts.iter()))
                    .any(|a| {
                        fs::canonicalize(&a.path)
                            .map(|p| normalize_path_key(&p.to_string_lossy()) == norm_target)
                            .unwrap_or_else(|_| normalize_path_key(&a.path) == norm_target)
                    })
            })
        };

        if !authorized {
            return Err(
                "File is outside tracked session workspaces and Antigravity artifact directories"
                    .to_string(),
            );
        }

        let meta = fs::metadata(&canonical_target).map_err(|e| e.to_string())?;
        if meta.len() > 512_000 {
            return Err(
                "Artifact exceeds 512 KB inline preview limit; open in IDE instead".to_string(),
            );
        }

        let content = fs::read_to_string(&canonical_target)
            .map_err(|e| format!("Failed reading artifact text: {e}"))?;
        Ok(content)
    }

    /// Mints (or reuses) a short-lived capability ticket for rendering a validated `.html` artifact
    /// inside an isolated `sandbox="allow-scripts"` iframe without exposing NOVA's IPC token.
    pub fn create_embed_ticket(
        &self,
        conversation_id: Option<&str>,
        file_path: &str,
        embed_id: &str,
        inline: bool,
    ) -> Result<String, String> {
        let clean_path = normalize_embed_file_path(file_path);
        if clean_path.is_empty() {
            return Err("Embed file path is empty".to_string());
        }
        let ext = Path::new(&clean_path)
            .extension()
            .and_then(|e| e.to_str())
            .unwrap_or_default()
            .to_ascii_lowercase();
        if ext != "html" && ext != "htm" {
            return Err(
                "Only .html / .htm artifacts can be rendered in an embed frame".to_string(),
            );
        }

        let _ = self.read_session_artifact(conversation_id, &clean_path)?;

        let clean_cid = conversation_id
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .map(str::to_string);
        let safe_embed_id: String = embed_id
            .chars()
            .filter(|c| c.is_ascii_alphanumeric() || matches!(*c, '-' | '_' | ':'))
            .take(80)
            .collect();
        let final_embed_id = if safe_embed_id.is_empty() {
            "nova-embed".to_string()
        } else {
            safe_embed_id
        };

        let now = std::time::Instant::now();
        let ttl = std::time::Duration::from_secs(1800);
        let min_reuse = std::time::Duration::from_secs(120);

        let mut g = self.inner.lock().unwrap();
        g.embed_tickets.retain(|_, v| v.expires_at > now);

        let norm_req = normalize_path_key(&clean_path);
        if let Some((existing_tok, entry)) = g.embed_tickets.iter_mut().find(|(_, v)| {
            normalize_path_key(&v.file_path) == norm_req
                && v.conversation_id == clean_cid
                && v.embed_id == final_embed_id
                && v.inline == inline
                && v.expires_at.saturating_duration_since(now) > min_reuse
        }) {
            entry.expires_at = now + ttl;
            return Ok(existing_tok.clone());
        }

        if g.embed_tickets.len() >= 128 {
            if let Some(oldest_key) = g
                .embed_tickets
                .iter()
                .min_by_key(|(_, v)| v.expires_at)
                .map(|(k, _)| k.clone())
            {
                g.embed_tickets.remove(&oldest_key);
            }
        }

        let ticket = format!(
            "{}{}",
            uuid::Uuid::new_v4().simple(),
            uuid::Uuid::new_v4().simple()
        );
        g.embed_tickets.insert(
            ticket.clone(),
            EmbedTicketEntry {
                file_path: clean_path,
                conversation_id: clean_cid,
                embed_id: final_embed_id,
                inline,
                expires_at: now + ttl,
            },
        );
        Ok(ticket)
    }

    /// Resolves an embed capability ticket and returns the HTML document augmented with Antigravity
    /// semantic theme CSS variables and an auto-sizing `postMessage` bridge.
    pub fn render_embed_ticket(&self, ticket: &str) -> Result<String, String> {
        let trimmed = ticket.trim();
        if trimmed.len() < 32
            || trimmed.len() > 128
            || !trimmed.chars().all(|c| c.is_ascii_hexdigit())
        {
            return Err("Invalid embed ticket".to_string());
        }

        let entry = {
            let mut g = self.inner.lock().unwrap();
            let now = std::time::Instant::now();
            g.embed_tickets.retain(|_, v| v.expires_at > now);
            g.embed_tickets
                .get(trimmed)
                .cloned()
                .ok_or_else(|| "Embed ticket expired or not found".to_string())?
        };

        let raw_html =
            self.read_session_artifact(entry.conversation_id.as_deref(), &entry.file_path)?;
        Ok(inject_nova_embed_runtime(
            &raw_html,
            &entry.embed_id,
            entry.inline,
        ))
    }
}
