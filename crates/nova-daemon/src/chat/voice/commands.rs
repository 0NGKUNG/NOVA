use super::modes::{find_voice_mode, list_voice_modes, validate_language_code};
use super::{
    cancel_active, get_voice_status, set_active_voice_mode, set_auto_speak, speak_text,
    start_live_session, start_recording, stop_and_process_recording, stop_live_session, stop_tts,
    toggle_recording, LiveStartRequest, TtsRequest, VoiceRecordStartRequest,
    VoiceRecordStopRequest, VoiceStateKind,
};
use crate::chat::{start_chat_turn, ChatSendRequest};
use crate::state::AppCore;
use serde::Serialize;
use serde_json::{json, Value};

#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
#[serde(tag = "action", rename_all = "snake_case")]
pub enum JarvisCommand {
    StartRecord {
        mode_id: String,
        title: Option<String>,
        dispatch_command: bool,
    },
    Toggle {
        mode_id: Option<String>,
    },
    Stop,
    Cancel,
    Speak {
        text: Option<String>,
    },
    StartLive {
        mode_id: String,
        topic: Option<String>,
        target_language_code: Option<String>,
    },
    SetMode {
        mode_id: String,
    },
    SetAutoSpeak {
        enabled: bool,
    },
    ListModes,
    Memory,
    Remember {
        fact: String,
    },
    Forget {
        keyword: String,
    },
    Status,
    Help,
    Chat {
        prompt: String,
    },
}

fn normalize_spoken_command(raw: &str) -> String {
    raw.trim()
        .trim_start_matches('/')
        .trim_end_matches(['.', '!', '?', ',', '。'])
        .trim()
        .to_string()
}

fn parse_target_lang_alias(token: &str) -> Option<String> {
    let lower = token.trim().to_ascii_lowercase();
    let lower = lower
        .strip_prefix("เป็นภาษา")
        .or_else(|| lower.strip_prefix("เป็น"))
        .or_else(|| lower.strip_prefix("ภาษา"))
        .unwrap_or(&lower)
        .trim();
    match lower {
        "" | "to" | "into" | "in" => None,
        "en" | "eng" | "english" | "อังกฤษ" => Some("en".to_string()),
        "th" | "tha" | "thai" | "ไทย" => Some("th".to_string()),
        "ja" | "jp" | "japanese" | "ญี่ปุ่น" => Some("ja".to_string()),
        "zh" | "cn" | "chinese" | "จีน" => Some("zh".to_string()),
        "ko" | "kr" | "korean" | "เกาหลี" => Some("ko".to_string()),
        "es" | "spanish" | "สเปน" => Some("es".to_string()),
        "fr" | "french" | "ฝรั่งเศส" => Some("fr".to_string()),
        "de" | "german" | "เยอรมัน" => Some("de".to_string()),
        other => validate_language_code(other).ok(),
    }
}

fn non_empty(s: &str) -> Option<String> {
    let t = s.trim();
    (!t.is_empty()).then(|| t.to_string())
}

/// Strips polite conversational wrappers (EN/TH) for matching without touching raw text passed to Chat.
fn strip_polite_wrappers(raw: &str) -> String {
    let mut s = raw.trim().to_string();
    const LEADING_EN: &[&str] = &[
        "hey nova ",
        "ok nova ",
        "okay nova ",
        "hi nova ",
        "nova ",
        "hey ",
        "hi ",
        "please ",
        "can you ",
        "could you ",
        "would you ",
        "will you ",
        "let's ",
        "lets ",
        "i want to ",
        "i'd like to ",
        "id like to ",
        "i wanna ",
        "help me ",
        "go ahead and ",
    ];
    const LEADING_TH: &[&str] = &["โนวา ", "ช่วย", "ขอ", "อยาก", "ลอง"];
    const TRAILING_EN: &[&str] = &[
        " please",
        " for me",
        " right now",
        " now",
        " thank you",
        " thanks",
        " thx",
    ];
    const TRAILING_TH: &[&str] = &[
        "หน่อยนะคะ",
        "หน่อยนะครับ",
        "หน่อยนะ",
        "หน่อยค่ะ",
        "หน่อยครับ",
        "หน่อยคะ",
        "หน่อย",
        "ได้ไหม",
        "ได้มั้ย",
        "ได้เปล่า",
        "ด้วยนะ",
        "ด้วยค่ะ",
        "ด้วยครับ",
        "ด้วย",
        "ทีนะ",
        "ทีค่ะ",
        "ทีครับ",
        "นะคะ",
        "นะครับ",
        "ค่ะ",
        "ครับ",
        "คะ",
        "จ้า",
        "จ้ะ",
        "เลย",
        "นะ",
        "สิ",
    ];

    for _ in 0..4 {
        let mut next_s: Option<String> = None;
        {
            let trimmed = s.trim().trim_end_matches(['.', '!', '?', ',', '。']);
            let lower = trimmed.to_ascii_lowercase();

            for p in LEADING_EN {
                if let Some(after) = lower.strip_prefix(p) {
                    let start = trimmed.len() - after.len();
                    next_s = Some(trimmed[start..].trim().to_string());
                    break;
                }
            }
            if next_s.is_none() {
                for p in LEADING_TH {
                    if let Some(after) = trimmed.strip_prefix(p) {
                        // Only strip Thai leading words when something remains after them.
                        if !after.trim().is_empty() {
                            next_s = Some(after.trim().to_string());
                            break;
                        }
                    }
                }
            }
            if next_s.is_none() {
                for suf in TRAILING_EN {
                    if let Some(before_suf) = lower.strip_suffix(suf) {
                        next_s = Some(trimmed[..before_suf.len()].trim().to_string());
                        break;
                    }
                }
            }
            if next_s.is_none() {
                for suf in TRAILING_TH {
                    if let Some(before_suf) = trimmed.strip_suffix(suf) {
                        if !before_suf.trim().is_empty() {
                            next_s = Some(before_suf.trim().to_string());
                            break;
                        }
                    }
                }
            }
            if next_s.is_none() && trimmed.len() != s.len() {
                next_s = Some(trimmed.to_string());
            }
        }
        match next_s {
            Some(ns) if ns != s => s = ns,
            _ => break,
        }
    }
    s
}

/// Extracts an optional topic after English/Thai prepositions like "on", "about", or "เรื่อง".
fn extract_optional_topic(raw: &str) -> Option<String> {
    let mut s = raw.trim();
    let lower = s.to_ascii_lowercase();
    for p in ["on ", "about ", "for ", "of ", "เรื่อง"] {
        if let Some(after) = lower.strip_prefix(p) {
            s = s[s.len() - after.len()..].trim();
            break;
        }
    }
    non_empty(s)
}

/// Extracts a clean record mode + optional title from natural Thai/English phrases.
fn parse_natural_record_phrase(text: &str) -> Option<JarvisCommand> {
    let lower = text.to_ascii_lowercase();
    let stripped_en = [
        "start a recording",
        "start recording",
        "start record",
        "begin recording",
        "start taking notes",
        "take lecture notes",
        "take meeting notes",
        "take notes",
        "record this",
        "record my",
        "record the",
        "record a",
        "record",
        "capture this",
        "voice memo",
        "brainstorm",
    ]
    .iter()
    .find_map(|p| {
        if lower == *p {
            Some((*p, ""))
        } else {
            lower
                .strip_prefix(p)
                .filter(|after| after.starts_with(char::is_whitespace))
                .map(|after| (*p, text[text.len() - after.len()..].trim()))
        }
    });

    if let Some((matched, tail)) = stripped_en {
        let m_low = matched.to_ascii_lowercase();
        let t_low = tail.to_ascii_lowercase();
        let mode_id = if m_low.contains("meeting")
            || t_low.starts_with("meeting")
            || t_low.starts_with("minutes")
            || t_low.contains("ประชุม")
        {
            "meeting-note"
        } else if m_low.contains("memo")
            || m_low.contains("brainstorm")
            || t_low.starts_with("idea")
            || t_low.starts_with("draft")
            || t_low.starts_with("memo")
            || t_low.starts_with("outline")
            || t_low.contains("ไอเดีย")
        {
            "idea-summary"
        } else {
            "note-record"
        };
        let mut title_tail = tail;
        for lead in [
            "meeting", "minutes", "lecture", "note", "notes", "idea", "ideas", "draft", "memo",
            "outline", "this", "my", "the", "a", "for", "of", "about",
        ] {
            let cur_low = title_tail.to_ascii_lowercase();
            if cur_low == lead {
                title_tail = "";
                break;
            }
            if let Some(after) = cur_low
                .strip_prefix(lead)
                .filter(|a| a.starts_with(char::is_whitespace))
            {
                title_tail = title_tail[title_tail.len() - after.len()..].trim();
            }
        }
        return Some(JarvisCommand::StartRecord {
            mode_id: mode_id.to_string(),
            title: non_empty(title_tail),
            dispatch_command: false,
        });
    }

    // Thai natural record phrases (no spaces required between verb and noun).
    const TH_PREFIXES: &[(&str, Option<&str>)] = &[
        ("เริ่มอัดเสียง", None),
        ("เริ่มบันทึกเสียง", None),
        ("เริ่มอัด", None),
        ("เริ่มบันทึก", None),
        ("อัดเสียง", None),
        ("บันทึกเสียง", None),
        ("อัดประชุม", Some("meeting-note")),
        ("บันทึกการประชุม", Some("meeting-note")),
        ("จดประชุม", Some("meeting-note")),
        ("อัดเลคเชอร์", Some("note-record")),
        ("อัดคาบเรียน", Some("note-record")),
        ("จดเลคเชอร์", Some("note-record")),
        ("จดโน้ต", Some("note-record")),
        ("จดบันทึก", Some("note-record")),
        ("อัดไอเดีย", Some("idea-summary")),
        ("จดไอเดีย", Some("idea-summary")),
        ("ร่างไอเดีย", Some("idea-summary")),
        ("เก็บไอเดีย", Some("idea-summary")),
        ("อัด", None),
    ];
    for &(prefix, forced_mode) in TH_PREFIXES {
        if let Some(mut tail) = text.strip_prefix(prefix) {
            tail = tail.trim();
            // Avoid hijacking generic words starting with "อัด" like "อัดแน่น" or "อัดอั้น".
            if prefix == "อัด"
                && !tail.is_empty()
                && !tail.starts_with("ประชุม")
                && !tail.starts_with("เลคเชอร์")
                && !tail.starts_with("คาบ")
                && !tail.starts_with("ไอเดีย")
                && !tail.starts_with("โน้ต")
            {
                continue;
            }
            let mode_id = forced_mode.unwrap_or_else(|| {
                if tail.contains("ประชุม") || tail.to_ascii_lowercase().contains("meeting")
                {
                    "meeting-note"
                } else if tail.contains("ไอเดีย")
                    || tail.contains("ร่าง")
                    || tail.to_ascii_lowercase().contains("idea")
                    || tail.to_ascii_lowercase().contains("draft")
                {
                    "idea-summary"
                } else {
                    "note-record"
                }
            });
            for kw in [
                "การประชุม",
                "ประชุม",
                "เลคเชอร์",
                "คาบเรียน",
                "คาบ",
                "ไอเดีย",
                "เรื่อง",
                "ของ",
                "นี้",
                "ไว้",
            ] {
                if let Some(after) = tail.strip_prefix(kw) {
                    tail = after.trim();
                }
            }
            return Some(JarvisCommand::StartRecord {
                mode_id: mode_id.to_string(),
                title: non_empty(tail),
                dispatch_command: false,
            });
        }
    }
    None
}

/// Deterministic zero-token parser for typed or spoken Jarvis commands.
pub fn parse_jarvis_command(raw: &str) -> JarvisCommand {
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return JarvisCommand::Status;
    }
    let clean = normalize_spoken_command(trimmed);
    let lower = clean.to_ascii_lowercase();
    let natural = strip_polite_wrappers(&clean);
    let natural_lower = natural.to_ascii_lowercase();

    // Stop / Cancel (exact or common natural spoken phrases in EN/TH)
    if matches!(
        lower.as_str(),
        "stop"
            | "done"
            | "finish"
            | "end"
            | "stop recording"
            | "stop talking"
            | "stop session"
            | "stop speaking"
            | "หยุด"
            | "เสร็จแล้ว"
    ) || matches!(
        natural_lower.as_str(),
        "stop"
            | "done"
            | "i'm done"
            | "im done"
            | "finish"
            | "finish recording"
            | "done recording"
            | "end"
            | "end session"
            | "end the session"
            | "end call"
            | "end the call"
            | "end live"
            | "hang up"
            | "wrap up"
            | "wrap it up"
            | "that's all"
            | "thats all"
            | "that's it"
            | "thats it"
            | "stop recording"
            | "stop the recording"
            | "stop listening"
            | "stop talking"
            | "stop session"
            | "stop speaking"
            | "stop it"
            | "turn it off"
            | "bye"
            | "bye bye"
            | "goodbye"
            | "good bye"
            | "หยุด"
            | "หยุดอัด"
            | "หยุดอัดเสียง"
            | "หยุดบันทึก"
            | "หยุดบันทึกเสียง"
            | "หยุดพูด"
            | "เสร็จแล้ว"
            | "พอแล้ว"
            | "ปิดสาย"
            | "ปิดสายได้"
            | "วางสาย"
            | "จบการสนทนา"
            | "จบแล้ว"
            | "แค่นี้แหละ"
            | "แค่นี้ก่อน"
            | "บาย"
            | "บ๊ายบาย"
    ) {
        return JarvisCommand::Stop;
    }
    if matches!(
        lower.as_str(),
        "cancel" | "abort" | "nevermind" | "cancel recording" | "ยกเลิก"
    ) || matches!(
        natural_lower.as_str(),
        "cancel"
            | "abort"
            | "abort recording"
            | "discard"
            | "discard recording"
            | "nevermind"
            | "never mind"
            | "forget it"
            | "cancel recording"
            | "stop and cancel"
            | "ยกเลิก"
            | "ยกเลิกการอัด"
            | "ยกเลิกอัดเสียง"
            | "ยกเลิกบันทึก"
            | "ลบทิ้ง"
            | "ไม่เอาแล้ว"
    ) {
        return JarvisCommand::Cancel;
    }
    if matches!(lower.as_str(), "status" | "state") {
        return JarvisCommand::Status;
    }
    if matches!(lower.as_str(), "modes" | "list modes") {
        return JarvisCommand::ListModes;
    }
    if lower == "help" {
        return JarvisCommand::Help;
    }
    if matches!(lower.as_str(), "memory" | "memories" | "mem") {
        return JarvisCommand::Memory;
    }

    // Split first word + rest preserving original casing for titles/text
    let (head_raw, rest_raw) = match clean.split_once(char::is_whitespace) {
        Some((h, r)) => (h, r.trim()),
        None => (clean.as_str(), ""),
    };
    let head = head_raw.to_ascii_lowercase();

    if head == "remember" {
        if let Some(fact) = non_empty(rest_raw) {
            return JarvisCommand::Remember { fact };
        }
        return JarvisCommand::Memory;
    }
    if head == "forget" {
        if let Some(keyword) = non_empty(rest_raw) {
            return JarvisCommand::Forget { keyword };
        }
        return JarvisCommand::Memory;
    }

    if head == "toggle" {
        let mode_id = non_empty(rest_raw).and_then(|r| find_voice_mode(&r).map(|m| m.id));
        return JarvisCommand::Toggle { mode_id };
    }

    if head == "autospeak" || head == "auto-speak" {
        match rest_raw.to_ascii_lowercase().as_str() {
            "on" | "true" | "1" | "enable" => return JarvisCommand::SetAutoSpeak { enabled: true },
            "off" | "false" | "0" | "disable" => {
                return JarvisCommand::SetAutoSpeak { enabled: false }
            }
            _ => return JarvisCommand::Status,
        }
    }

    if matches!(head.as_str(), "mode" | "switch") {
        if let Some(m) = non_empty(rest_raw) {
            return JarvisCommand::SetMode { mode_id: m };
        }
        return JarvisCommand::ListModes;
    }

    // Push-to-talk / voice command capture
    if matches!(head.as_str(), "ptt" | "dictate" | "listen") {
        return JarvisCommand::StartRecord {
            mode_id: "ptt".to_string(),
            title: None,
            dispatch_command: true,
        };
    }

    // Natural phrasing: "start recording ...", "record meeting ...", "record lecture ..."
    if let Some(after) = lower
        .strip_prefix("start recording")
        .or_else(|| lower.strip_prefix("start record"))
    {
        let tail_start = clean.len() - after.len();
        let tail = clean[tail_start..].trim();
        return parse_record_target(tail);
    }
    if head == "record" {
        return parse_record_target(rest_raw);
    }
    if matches!(head.as_str(), "note-record" | "lecture" | "notes") {
        return JarvisCommand::StartRecord {
            mode_id: "note-record".to_string(),
            title: non_empty(rest_raw),
            dispatch_command: false,
        };
    }
    if matches!(head.as_str(), "meeting" | "meeting-note" | "minutes") {
        return JarvisCommand::StartRecord {
            mode_id: "meeting-note".to_string(),
            title: non_empty(rest_raw),
            dispatch_command: false,
        };
    }
    if matches!(
        head.as_str(),
        "draft" | "idea" | "idea-summary" | "memo" | "outline"
    ) {
        return JarvisCommand::StartRecord {
            mode_id: "idea-summary".to_string(),
            title: non_empty(rest_raw),
            dispatch_command: false,
        };
    }

    // TTS read aloud
    if matches!(head.as_str(), "read" | "speak" | "say") {
        return JarvisCommand::Speak {
            text: non_empty(rest_raw),
        };
    }

    // Live talk session
    if matches!(head.as_str(), "quiz" | "mock" | "viva") {
        let mut rest = strip_polite_wrappers(rest_raw);
        let r_low = rest.to_ascii_lowercase();
        if head == "quiz" {
            if r_low == "me" {
                rest.clear();
            } else if let Some(after) = r_low.strip_prefix("me ") {
                let start = rest.len() - after.len();
                rest = rest[start..].trim().to_string();
            }
        }
        return JarvisCommand::StartLive {
            mode_id: "quiz".to_string(),
            topic: extract_optional_topic(&rest),
            target_language_code: None,
        };
    }
    if head == "talk" || lower.starts_with("start talk") {
        let rest = if head == "talk" {
            rest_raw
        } else {
            let after = lower.strip_prefix("start talk").unwrap_or("");
            let tail = clean[clean.len() - after.len()..].trim();
            tail.strip_prefix("session").map(str::trim).unwrap_or(tail)
        };
        return JarvisCommand::StartLive {
            mode_id: "quiz".to_string(),
            topic: non_empty(rest),
            target_language_code: None,
        };
    }

    // Live translation session
    if head == "translate" || lower.starts_with("live translate") {
        let rest = if head == "translate" {
            rest_raw
        } else {
            let after = lower.strip_prefix("live translate").unwrap_or("");
            clean[clean.len() - after.len()..].trim()
        };
        let target = rest.split_whitespace().find_map(parse_target_lang_alias);
        return JarvisCommand::StartLive {
            mode_id: "translate".to_string(),
            topic: None,
            target_language_code: target,
        };
    }

    // Custom user-defined mode ID invoked directly (e.g. "/standup" or "standup")
    if !rest_raw.contains('\n')
        && find_voice_mode(&head).is_some()
        && !matches!(head.as_str(), "note" | "ideas")
    {
        if let Some(m) = find_voice_mode(&head) {
            if !m.built_in {
                return match m.kind {
                    super::modes::VoiceModeKind::LiveTalk => JarvisCommand::StartLive {
                        mode_id: m.id,
                        topic: non_empty(rest_raw),
                        target_language_code: None,
                    },
                    super::modes::VoiceModeKind::LiveTranslate => JarvisCommand::StartLive {
                        mode_id: m.id,
                        topic: None,
                        target_language_code: rest_raw
                            .split_whitespace()
                            .find_map(parse_target_lang_alias),
                    },
                    _ => JarvisCommand::StartRecord {
                        mode_id: m.id,
                        title: non_empty(rest_raw),
                        dispatch_command: false,
                    },
                };
            }
        }
    }

    // Natural EN/TH start phrases (evaluated after exact commands so existing shortcuts stay intact)
    if let Some(cmd) = parse_natural_record_phrase(&natural) {
        return cmd;
    }

    // Natural Live Talk (EN/TH)
    if matches!(
        natural_lower.as_str(),
        "start live"
            | "start live voice"
            | "start live call"
            | "start voice chat"
            | "live voice"
            | "live call"
            | "voice chat"
            | "call nova"
            | "go live"
            | "open live"
            | "talk to me"
            | "chat with me"
            | "let's chat"
            | "lets chat"
            | "คุยสด"
            | "คุยสดกัน"
            | "คุยกัน"
            | "คุยด้วยเสียง"
            | "เริ่มคุย"
            | "เริ่มคุยสด"
            | "เปิดไมค์คุย"
            | "โทรหา"
            | "มาคุยกัน"
    ) {
        return JarvisCommand::StartLive {
            mode_id: "live".to_string(),
            topic: None,
            target_language_code: None,
        };
    }

    // Natural Mock Quiz / Defense practice (EN/TH)
    for prefix in [
        "start a mock quiz",
        "start mock quiz",
        "start a quiz",
        "start quiz",
        "mock interview",
        "mock quiz",
        "quiz me",
        "test me",
        "practice questions",
        "practice defense",
        "ask me questions",
        "สอบปากเปล่า",
        "ติวสอบ",
        "ซ้อมสอบ",
        "ซ้อมพรีเซนต์",
        "ช่วยถามคำถาม",
        "ถามตอบ",
        "ทดสอบ",
        "ควิซ",
    ] {
        let rest_opt = if natural_lower == prefix {
            Some("")
        } else {
            natural_lower.strip_prefix(prefix).and_then(|after| {
                if prefix.is_ascii() && !after.starts_with(char::is_whitespace) {
                    None
                } else {
                    Some(natural[natural.len() - after.len()..].trim())
                }
            })
        };
        if let Some(rest) = rest_opt {
            return JarvisCommand::StartLive {
                mode_id: "quiz".to_string(),
                topic: extract_optional_topic(rest),
                target_language_code: None,
            };
        }
    }

    // Natural Live Translation (EN/TH)
    for prefix in [
        "start translating",
        "start translation",
        "start translate",
        "turn on translation",
        "live translation",
        "live translate",
        "translate this",
        "translate for me",
        "translate",
        "แปลสด",
        "แปลภาษา",
        "แปลให้",
        "เริ่มแปล",
        "โหมดแปล",
        "แปล",
    ] {
        let rest_opt = if natural_lower == prefix {
            Some("")
        } else {
            natural_lower.strip_prefix(prefix).and_then(|after| {
                if prefix.is_ascii() && !after.starts_with(char::is_whitespace) {
                    None
                } else {
                    Some(natural[natural.len() - after.len()..].trim())
                }
            })
        };
        if let Some(rest) = rest_opt {
            // For bare Thai "แปล", require a target language token like "เป็นอังกฤษ" to avoid catching normal words.
            let target = rest.split_whitespace().find_map(parse_target_lang_alias);
            if prefix == "แปล" && target.is_none() {
                continue;
            }
            return JarvisCommand::StartLive {
                mode_id: "translate".to_string(),
                topic: None,
                target_language_code: target,
            };
        }
    }

    JarvisCommand::Chat {
        prompt: trimmed.to_string(),
    }
}

fn parse_record_target(tail: &str) -> JarvisCommand {
    if tail.is_empty() {
        return JarvisCommand::StartRecord {
            mode_id: "note-record".to_string(),
            title: None,
            dispatch_command: false,
        };
    }
    let (first, rest) = match tail.split_once(char::is_whitespace) {
        Some((f, r)) => (f, r.trim()),
        None => (tail, ""),
    };
    let lower_first = first.to_ascii_lowercase();
    if matches!(lower_first.as_str(), "meeting" | "meeting-note" | "minutes") {
        JarvisCommand::StartRecord {
            mode_id: "meeting-note".to_string(),
            title: non_empty(rest),
            dispatch_command: false,
        }
    } else if matches!(
        lower_first.as_str(),
        "idea" | "ideas" | "draft" | "memo" | "idea-summary"
    ) {
        JarvisCommand::StartRecord {
            mode_id: "idea-summary".to_string(),
            title: non_empty(rest),
            dispatch_command: false,
        }
    } else if matches!(
        lower_first.as_str(),
        "lecture" | "note" | "notes" | "note-record"
    ) {
        JarvisCommand::StartRecord {
            mode_id: "note-record".to_string(),
            title: non_empty(rest),
            dispatch_command: false,
        }
    } else if let Some(custom) = find_voice_mode(&lower_first) {
        JarvisCommand::StartRecord {
            mode_id: custom.id,
            title: non_empty(rest),
            dispatch_command: false,
        }
    } else {
        JarvisCommand::StartRecord {
            mode_id: "note-record".to_string(),
            title: non_empty(tail),
            dispatch_command: false,
        }
    }
}

pub fn jarvis_help_text() -> &'static str {
    concat!(
        "NOVA Jarvis Commands (typed or spoken):\n",
        "- record [title]           Start Lecture Notes recording (note-record)\n",
        "- meeting [title]          Start Meeting Notes with speaker labels (meeting-note)\n",
        "- draft [title]            Start Idea Gather & Draft memo (idea-summary)\n",
        "- ptt / dictate            Push-to-Talk voice command / quick dictation\n",
        "- toggle [mode]            Start if idle, stop & process if recording\n",
        "- stop                     Stop recording (transcribe & summarize), live session, or TTS\n",
        "- cancel                   Abort active session without calling Gemini\n",
        "- read [text]              Speak text (or last summary/transcript) via TTS\n",
        "- autospeak on|off         Toggle auto-reading generated notes aloud\n",
        "- quiz [topic]             Start spoken mock quiz / Q&A (Gemini Live 1)\n",
        "- translate [en|th|...]    Start live speech-to-speech translation\n",
        "- mode <id>                Switch active toggle mode\n",
        "- modes                    List built-in and custom modes\n",
        "- memory                   Show shared memory (facts + recent recaps)\n",
        "- remember <fact>          Save a lasting fact into shared memory\n",
        "- forget <keyword>         Remove matching facts/recaps from memory\n",
        "- status                   Show current voice state and audio tools\n",
        "- <anything else>          Send directly to Chat using the active mode prompt"
    )
}

pub fn execute_jarvis_command<'a>(
    core: AppCore,
    input: &'a str,
    thread_id: Option<String>,
) -> std::pin::Pin<Box<dyn std::future::Future<Output = Result<Value, String>> + Send + 'a>> {
    Box::pin(async move { execute_jarvis_command_inner(core, input, thread_id).await })
}

async fn execute_jarvis_command_inner(
    core: AppCore,
    input: &str,
    thread_id: Option<String>,
) -> Result<Value, String> {
    let cmd = parse_jarvis_command(input);
    match cmd {
        JarvisCommand::StartRecord {
            mode_id,
            title,
            dispatch_command,
        } => {
            let res = start_recording(
                &core,
                VoiceRecordStartRequest {
                    mode_id: Some(mode_id),
                    title,
                    dispatch_command,
                    diarize: None,
                },
            )?;
            Ok(json!({ "ok": true, "command": "start_record", "result": res }))
        }
        JarvisCommand::Toggle { mode_id } => {
            let res = toggle_recording(core, mode_id, None, false).await?;
            Ok(json!({ "ok": true, "command": "toggle", "result": res }))
        }
        JarvisCommand::Stop => {
            let status = get_voice_status();
            let state: VoiceStateKind =
                serde_json::from_value(status["state"].clone()).unwrap_or(VoiceStateKind::Idle);
            match state {
                VoiceStateKind::Recording => {
                    let res =
                        stop_and_process_recording(core, VoiceRecordStopRequest::default()).await?;
                    Ok(
                        json!({ "ok": true, "command": "stop", "stopped": "recording", "result": res }),
                    )
                }
                VoiceStateKind::LiveTalk | VoiceStateKind::LiveTranslate => {
                    let stopped = stop_live_session(&core);
                    Ok(
                        json!({ "ok": true, "command": "stop", "stopped": "live", "didStop": stopped }),
                    )
                }
                VoiceStateKind::Speaking => {
                    let stopped = stop_tts(&core);
                    Ok(
                        json!({ "ok": true, "command": "stop", "stopped": "tts", "didStop": stopped }),
                    )
                }
                _ => Ok(
                    json!({ "ok": true, "command": "stop", "stopped": Value::Null, "message": "Nothing is currently active." }),
                ),
            }
        }
        JarvisCommand::Cancel => {
            let res = cancel_active(&core);
            Ok(json!({ "ok": true, "command": "cancel", "result": res }))
        }
        JarvisCommand::Speak { text } => {
            let res = speak_text(
                &core,
                TtsRequest {
                    text,
                    play: true,
                    ..Default::default()
                },
            )
            .await?;
            Ok(json!({ "ok": true, "command": "speak", "result": res }))
        }
        JarvisCommand::StartLive {
            mode_id,
            topic,
            target_language_code,
        } => {
            let res = start_live_session(
                &core,
                LiveStartRequest {
                    mode_id: Some(mode_id),
                    topic,
                    target_language_code,
                    voice: None,
                },
            )?;
            Ok(json!({ "ok": true, "command": "start_live", "result": res }))
        }
        JarvisCommand::SetMode { mode_id } => {
            let mode = set_active_voice_mode(&core, &mode_id)?;
            Ok(json!({ "ok": true, "command": "set_mode", "mode": mode }))
        }
        JarvisCommand::SetAutoSpeak { enabled } => {
            let status = set_auto_speak(&core, enabled);
            Ok(json!({ "ok": true, "command": "set_auto_speak", "status": status }))
        }
        JarvisCommand::ListModes => Ok(json!({
            "ok": true,
            "command": "list_modes",
            "modes": list_voice_modes(),
        })),
        JarvisCommand::Memory => Ok(json!({
            "ok": true,
            "command": "memory",
            "memory": crate::chat::memory::memory_snapshot_json(),
        })),
        JarvisCommand::Remember { fact } => {
            let mem = crate::chat::memory::add_memory_fact(&fact)?;
            let _ = core.events_tx.send(json!({
                "type": "memory_updated",
                "addedFacts": [fact],
            }));
            Ok(json!({
                "ok": true,
                "command": "remember",
                "memory": mem,
            }))
        }
        JarvisCommand::Forget { keyword } => {
            let (mem, removed) = crate::chat::memory::forget_memory_matching(&keyword)?;
            if removed > 0 {
                let _ = core.events_tx.send(json!({
                    "type": "memory_updated",
                    "removed": removed,
                }));
            }
            Ok(json!({
                "ok": true,
                "command": "forget",
                "removed": removed,
                "memory": mem,
            }))
        }
        JarvisCommand::Status => Ok(json!({
            "ok": true,
            "command": "status",
            "status": get_voice_status(),
        })),
        JarvisCommand::Help => Ok(json!({
            "ok": true,
            "command": "help",
            "help": jarvis_help_text(),
        })),
        JarvisCommand::Chat { prompt } => {
            let status = get_voice_status();
            let active_mode = status["activeModeId"].as_str().map(str::to_string);
            let tid = thread_id
                .filter(|s| !s.trim().is_empty())
                .unwrap_or_else(|| "jarvis".to_string());
            let started = start_chat_turn(
                core,
                ChatSendRequest {
                    thread_id: tid,
                    provider: "gemini".to_string(),
                    model: Some("gemini-3.5-flash-lite".to_string()),
                    effort: None,
                    persona_id: active_mode,
                    cli_conversation_id: None,
                    cli_provider: None,
                    messages: Vec::new(),
                    prompt,
                    attachments: Vec::new(),
                },
            )?;
            Ok(json!({
                "ok": true,
                "command": "chat",
                "started": started,
            }))
        }
    }
}
