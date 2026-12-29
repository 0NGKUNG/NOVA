use serde::Serialize;
use serde_json::{json, Value};
use std::fs;
use std::path::{Path, PathBuf};
use std::process::Command;
use std::sync::{Mutex, OnceLock};
use std::time::{Duration, Instant};

const CACHE_TTL: Duration = Duration::from_secs(60);
const MAX_PAGE_BYTES: u64 = 24 * 1024;
const MAX_DIGEST_CHARS: usize = 1400;
const MAX_CONTENT_RETURN_CHARS: usize = 3600;
const DIGEST_SENTINEL: &str = "NOVA SELF-KNOWLEDGE:";

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct WikiPage {
    pub slug: String,
    pub title: String,
    pub summary: String,
    pub content: String,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct RecentCommit {
    pub hash: String,
    pub date: String,
    pub subject: String,
}

#[derive(Debug, Clone)]
pub struct KnowledgeSnapshot {
    pub branch: Option<String>,
    pub pages: Vec<WikiPage>,
    pub recent_commits: Vec<RecentCommit>,
}

fn cache_store() -> &'static Mutex<Option<(Instant, KnowledgeSnapshot)>> {
    static CACHE: OnceLock<Mutex<Option<(Instant, KnowledgeSnapshot)>>> = OnceLock::new();
    CACHE.get_or_init(|| Mutex::new(None))
}

fn has_wiki_dir(dir: &Path) -> bool {
    dir.join("docs").join("wiki").is_dir()
}

/// Discovers the NOVA repository root portably without hardcoding user home paths.
pub fn resolve_nova_repo_root() -> Option<PathBuf> {
    if let Ok(env_dir) = std::env::var("NOVA_REPO_DIR") {
        let p = PathBuf::from(env_dir.trim());
        if !env_dir.trim().is_empty() && has_wiki_dir(&p) {
            return Some(p);
        }
    }

    if let Ok(home) = std::env::var("HOME") {
        let home_path = PathBuf::from(home);
        let qs_link = home_path.join(".config").join("quickshell").join("nova");
        if let Ok(target) = fs::canonicalize(&qs_link) {
            if let Some(parent) = target.parent() {
                if has_wiki_dir(parent) {
                    return Some(parent.to_path_buf());
                }
            }
        }
        let default_repo = home_path.join("Projects").join("NOVA");
        if has_wiki_dir(&default_repo) {
            return Some(default_repo);
        }
    }

    if let Ok(exe) = std::env::current_exe() {
        for ancestor in exe.ancestors() {
            if has_wiki_dir(ancestor) {
                return Some(ancestor.to_path_buf());
            }
        }
    }

    let system_share = Path::new("/usr/share/nova");
    if has_wiki_dir(system_share) {
        return Some(system_share.to_path_buf());
    }

    None
}

fn extract_title_and_summary(slug: &str, content: &str) -> (String, String) {
    let mut title = String::new();
    let mut summary = String::new();

    for raw in content.lines() {
        let line = raw.trim();
        if line.is_empty() {
            continue;
        }
        if title.is_empty() {
            if let Some(rest) = line.strip_prefix("# ") {
                title = rest.trim().to_string();
                continue;
            }
        }
        if line.starts_with('#') || line.starts_with("```") {
            continue;
        }
        let cleaned = line
            .strip_prefix("- ")
            .or_else(|| line.strip_prefix("* "))
            .unwrap_or(line)
            .replace("**", "");
        if !cleaned.is_empty() {
            summary = truncate_chars(&cleaned, 160);
            break;
        }
    }

    if title.is_empty() {
        title = slug.replace('-', " ");
    }
    (title, summary)
}

pub fn load_wiki_pages_from_dir(wiki_dir: &Path) -> Vec<WikiPage> {
    let Ok(entries) = fs::read_dir(wiki_dir) else {
        return Vec::new();
    };
    let mut paths: Vec<PathBuf> = entries
        .filter_map(|e| e.ok().map(|de| de.path()))
        .filter(|p| {
            let name = p.file_name().and_then(|n| n.to_str()).unwrap_or("");
            p.is_file()
                && !name.starts_with('.')
                && p.extension().and_then(|x| x.to_str()) == Some("md")
        })
        .collect();
    paths.sort();

    let mut pages = Vec::new();
    for path in paths {
        let Ok(meta) = fs::metadata(&path) else {
            continue;
        };
        if meta.len() > MAX_PAGE_BYTES {
            continue;
        }
        let Some(stem) = path.file_stem().and_then(|s| s.to_str()) else {
            continue;
        };
        let slug = stem.trim().to_ascii_lowercase();
        let Ok(content) = fs::read_to_string(&path) else {
            continue;
        };
        let (title, summary) = extract_title_and_summary(&slug, &content);
        pages.push(WikiPage {
            slug,
            title,
            summary,
            content,
        });
    }
    pages
}

pub fn load_recent_git_commits(
    repo_root: &Path,
    limit: usize,
) -> (Option<String>, Vec<RecentCommit>) {
    let clamped = limit.clamp(1, 20);
    let branch = Command::new("git")
        .arg("-C")
        .arg(repo_root)
        .args(["rev-parse", "--abbrev-ref", "HEAD"])
        .output()
        .ok()
        .filter(|o| o.status.success())
        .map(|o| String::from_utf8_lossy(&o.stdout).trim().to_string())
        .filter(|s| !s.is_empty());

    let log_out = Command::new("git")
        .arg("-C")
        .arg(repo_root)
        .args([
            "log",
            "-n",
            &clamped.to_string(),
            "--date=short",
            "--pretty=format:%h|%ad|%s",
        ])
        .output()
        .ok()
        .filter(|o| o.status.success());

    let mut commits = Vec::new();
    if let Some(out) = log_out {
        let text = String::from_utf8_lossy(&out.stdout);
        for line in text.lines() {
            let mut parts = line.splitn(3, '|');
            if let (Some(hash), Some(date), Some(subject)) =
                (parts.next(), parts.next(), parts.next())
            {
                commits.push(RecentCommit {
                    hash: hash.trim().to_string(),
                    date: date.trim().to_string(),
                    subject: subject.trim().to_string(),
                });
            }
        }
    }
    (branch, commits)
}

fn load_fresh_snapshot() -> KnowledgeSnapshot {
    let repo_root = resolve_nova_repo_root();
    let Some(ref root) = repo_root else {
        return KnowledgeSnapshot {
            branch: None,
            pages: Vec::new(),
            recent_commits: Vec::new(),
        };
    };
    let pages = load_wiki_pages_from_dir(&root.join("docs").join("wiki"));
    let (branch, recent_commits) = load_recent_git_commits(root, 20);
    KnowledgeSnapshot {
        branch,
        pages,
        recent_commits,
    }
}

/// Returns a 60s TTL-cached snapshot with zero background timers or file watchers.
pub fn cached_snapshot(force_refresh: bool) -> KnowledgeSnapshot {
    if !force_refresh {
        if let Ok(guard) = cache_store().lock() {
            if let Some((loaded_at, ref snap)) = *guard {
                if loaded_at.elapsed() < CACHE_TTL {
                    return snap.clone();
                }
            }
        }
    }
    let fresh = load_fresh_snapshot();
    if let Ok(mut guard) = cache_store().lock() {
        *guard = Some((Instant::now(), fresh.clone()));
    }
    fresh
}

fn truncate_chars(s: &str, max_chars: usize) -> String {
    if s.chars().count() <= max_chars {
        return s.to_string();
    }
    let mut out: String = s.chars().take(max_chars.saturating_sub(1)).collect();
    out.push('…');
    out
}

pub fn build_self_digest_from(snap: &KnowledgeSnapshot) -> String {
    let mut lines = Vec::new();
    lines.push(DIGEST_SENTINEL.to_string());
    lines.push(
        "NOVA is a lightweight Arch Linux + Hyprland desktop companion (Quickshell QML/JS, Rust nova-daemon on 127.0.0.1:47920 + nova-hook, hardened C nova-sysmon)."
            .to_string(),
    );
    lines.push(
        "Notch tabs (7): Search (launcher/@win/=calc/>cmd), Agent (agy sessions), Chat (streaming/voice/memory), System (Calendar w/ custom BD/Anni icons, Quick Controls, Notifs, Media), Monitor (3m-24h persistent history, Inspector 2.0, HOT/LEAK/IO badges, GPU engines, NVMe SMART, grouped bg procs), Focus (Pomodoro), Clip (grid/pins)."
            .to_string(),
    );
    if !snap.pages.is_empty() {
        let slugs: Vec<&str> = snap.pages.iter().map(|p| p.slug.as_str()).collect();
        lines.push(format!("Wiki topics: {} | recent.", slugs.join(", ")));
    }
    if !snap.recent_commits.is_empty() {
        let branch_txt = snap.branch.as_deref().unwrap_or("unknown");
        lines.push(format!("Repo branch: {branch_txt}. Latest changes:"));
        for c in snap.recent_commits.iter().take(5) {
            lines.push(format!("- {} ({}) {}", c.hash, c.date, c.subject));
        }
    }
    lines.push(
        "For architecture details, notch features, shortcuts, or recent commits, call nova_knowledge."
            .to_string(),
    );
    truncate_chars(&lines.join("\n"), MAX_DIGEST_CHARS)
}

pub fn build_self_digest() -> String {
    build_self_digest_from(&cached_snapshot(false))
}

pub fn append_self_knowledge_prompt(base: &str) -> String {
    let trimmed = base.trim();
    if trimmed.contains(DIGEST_SENTINEL) {
        return trimmed.to_string();
    }
    let digest = build_self_digest();
    if trimmed.is_empty() {
        digest
    } else {
        format!("{trimmed}\n\n{digest}")
    }
}

fn normalize_topic_slug(raw: &str) -> String {
    match raw.trim().to_ascii_lowercase().as_str() {
        "notch" | "island" | "tabs" | "features" => "notch-features".to_string(),
        "arch" | "structure" | "layout" | "design" => "architecture".to_string(),
        "shortcuts" | "commands" | "keybinds" | "workflows" | "ipc" => {
            "workflows-and-shortcuts".to_string()
        }
        "intro" | "about" | "stack" => "overview".to_string(),
        other => other.to_string(),
    }
}

fn split_sections(page: &WikiPage) -> Vec<(String, String)> {
    let mut sections = Vec::new();
    let mut heading = page.title.clone();
    let mut body = Vec::new();

    for line in page.content.lines() {
        if let Some(h) = line.strip_prefix("## ") {
            if !body.is_empty() {
                sections.push((heading, body.join("\n")));
                body.clear();
            }
            heading = h.trim().to_string();
        } else {
            body.push(line);
        }
    }
    if !body.is_empty() {
        sections.push((heading, body.join("\n")));
    }
    sections
}

pub fn query_knowledge_from(
    snap: &KnowledgeSnapshot,
    topic: Option<&str>,
    query: Option<&str>,
    commit_limit: usize,
) -> Value {
    let q = query.unwrap_or("").trim();
    if !q.is_empty() {
        let tokens: Vec<String> = q
            .to_ascii_lowercase()
            .split(|c: char| !c.is_alphanumeric() && c != '-' && c != '_')
            .filter(|t| t.len() >= 2)
            .map(String::from)
            .collect();
        let mut hits: Vec<(usize, Value)> = Vec::new();

        for page in &snap.pages {
            for (heading, body) in split_sections(page) {
                let h_low = heading.to_ascii_lowercase();
                let b_low = body.to_ascii_lowercase();
                let s_low = page.slug.to_ascii_lowercase();
                let mut score = 0usize;
                for tok in &tokens {
                    if h_low.contains(tok) {
                        score += 3;
                    }
                    if s_low.contains(tok) {
                        score += 2;
                    }
                    if b_low.contains(tok) {
                        score += 1;
                    }
                }
                if score > 0 {
                    hits.push((
                        score,
                        json!({
                            "slug": page.slug,
                            "heading": heading,
                            "snippet": truncate_chars(body.trim(), 600),
                            "score": score,
                        }),
                    ));
                }
            }
        }

        if !snap.recent_commits.is_empty() {
            let mut commit_lines = Vec::new();
            let mut score = 0usize;
            for c in &snap.recent_commits {
                let c_low = format!("{} {} {}", c.hash, c.date, c.subject).to_ascii_lowercase();
                let matched = tokens.iter().any(|t| c_low.contains(t));
                if matched {
                    score += 2;
                    commit_lines.push(format!("- {} ({}) {}", c.hash, c.date, c.subject));
                }
            }
            if score > 0 {
                hits.push((
                    score,
                    json!({
                        "slug": "recent",
                        "heading": "Matching recent commits",
                        "snippet": truncate_chars(&commit_lines.join("\n"), 600),
                        "score": score,
                    }),
                ));
            }
        }

        hits.sort_by_key(|a| std::cmp::Reverse(a.0));
        let results: Vec<Value> = hits.into_iter().take(4).map(|(_, v)| v).collect();
        return json!({
            "ok": true,
            "query": q,
            "branch": snap.branch,
            "results": results,
        });
    }

    let raw_topic = topic.unwrap_or("").trim().to_ascii_lowercase();
    if matches!(
        raw_topic.as_str(),
        "recent" | "changelog" | "changes" | "commits"
    ) {
        let clamped = commit_limit.clamp(1, 20);
        let commits: Vec<&RecentCommit> = snap.recent_commits.iter().take(clamped).collect();
        return json!({
            "ok": true,
            "topic": "recent",
            "branch": snap.branch,
            "commits": commits,
        });
    }

    if raw_topic.is_empty() || raw_topic == "list" || raw_topic == "index" {
        let pages: Vec<Value> = snap
            .pages
            .iter()
            .map(|p| {
                json!({
                    "slug": p.slug,
                    "title": p.title,
                    "summary": p.summary,
                })
            })
            .collect();
        let commits: Vec<&RecentCommit> = snap.recent_commits.iter().take(5).collect();
        return json!({
            "ok": true,
            "topic": "list",
            "branch": snap.branch,
            "pages": pages,
            "recentCommits": commits,
        });
    }

    let norm = normalize_topic_slug(&raw_topic);
    if let Some(page) = snap.pages.iter().find(|p| p.slug == norm) {
        return json!({
            "ok": true,
            "slug": page.slug,
            "title": page.title,
            "branch": snap.branch,
            "content": truncate_chars(&page.content, MAX_CONTENT_RETURN_CHARS),
        });
    }

    let available: Vec<&str> = snap
        .pages
        .iter()
        .map(|p| p.slug.as_str())
        .chain(std::iter::once("recent"))
        .collect();
    json!({
        "ok": false,
        "error": format!("Unknown wiki topic '{raw_topic}'."),
        "availableTopics": available,
    })
}

pub fn query_knowledge(
    topic: Option<&str>,
    query: Option<&str>,
    commit_limit: usize,
    force_refresh: bool,
) -> Value {
    let snap = cached_snapshot(force_refresh);
    query_knowledge_from(&snap, topic, query, commit_limit)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn sample_snapshot() -> KnowledgeSnapshot {
        KnowledgeSnapshot {
            branch: Some("main".to_string()),
            pages: vec![
                WikiPage {
                    slug: "overview".to_string(),
                    title: "NOVA Overview".to_string(),
                    summary: "Lightweight Arch Linux + Hyprland desktop companion.".to_string(),
                    content: "# NOVA Overview\n\nLightweight Arch Linux + Hyprland desktop companion.\n\n## Stack\nPure Rust daemon and Quickshell QML.".to_string(),
                },
                WikiPage {
                    slug: "notch-features".to_string(),
                    title: "Notch Features".to_string(),
                    summary: "All 7 tabs inside the Dynamic Island.".to_string(),
                    content: "# Notch Features\n\nAll 7 tabs.\n\n## Monitor\nPersistent 3m to 24h history ring buffers and Inspector 2.0.".to_string(),
                },
            ],
            recent_commits: (0..8)
                .map(|i| RecentCommit {
                    hash: format!("abc000{i}"),
                    date: "2026-12-27".to_string(),
                    subject: if i == 0 {
                        "feat(monitor): group background processes".to_string()
                    } else {
                        format!("chore: change {i}")
                    },
                })
                .collect(),
        }
    }

    #[test]
    fn loads_wiki_pages_from_temp_dir_and_skips_hidden() {
        let dir = std::env::temp_dir().join(format!("nova-wiki-test-{}", uuid::Uuid::new_v4()));
        fs::create_dir_all(&dir).unwrap();
        fs::write(
            dir.join("overview.md"),
            "# NOVA Overview\n\nFast desktop companion.\n",
        )
        .unwrap();
        fs::write(dir.join(".hidden.md"), "# Hidden\n\nSkip me.\n").unwrap();
        fs::write(dir.join("notes.txt"), "not markdown").unwrap();

        let pages = load_wiki_pages_from_dir(&dir);
        let _ = fs::remove_dir_all(&dir);

        assert_eq!(pages.len(), 1);
        assert_eq!(pages[0].slug, "overview");
        assert_eq!(pages[0].title, "NOVA Overview");
        assert_eq!(pages[0].summary, "Fast desktop companion.");
    }

    #[test]
    fn digest_stays_compact_and_append_is_idempotent() {
        let snap = sample_snapshot();
        let digest = build_self_digest_from(&snap);
        assert!(digest.contains(DIGEST_SENTINEL));
        assert!(digest.chars().count() <= MAX_DIGEST_CHARS);
        assert!(digest.contains("abc0000"));
        assert!(!digest.contains("abc0007"));

        let once = append_self_knowledge_prompt("Base prompt");
        let twice = append_self_knowledge_prompt(&once);
        assert_eq!(once, twice);
    }

    #[test]
    fn query_handles_list_slug_alias_recent_search_and_unknown() {
        let snap = sample_snapshot();

        let list = query_knowledge_from(&snap, Some("list"), None, 5);
        assert_eq!(list["ok"], true);
        assert_eq!(list["pages"].as_array().unwrap().len(), 2);

        let slug = query_knowledge_from(&snap, Some("notch"), None, 5);
        assert_eq!(slug["ok"], true);
        assert_eq!(slug["slug"], "notch-features");

        let recent = query_knowledge_from(&snap, Some("recent"), None, 3);
        assert_eq!(recent["ok"], true);
        assert_eq!(recent["commits"].as_array().unwrap().len(), 3);

        let hit = query_knowledge_from(&snap, None, Some("monitor history"), 5);
        assert_eq!(hit["ok"], true);
        let results = hit["results"].as_array().unwrap();
        assert!(!results.is_empty());
        assert_eq!(results[0]["slug"], "notch-features");

        let miss = query_knowledge_from(&snap, Some("does-not-exist"), None, 5);
        assert_eq!(miss["ok"], false);
        assert!(miss["availableTopics"].as_array().unwrap().len() >= 3);
    }
}
