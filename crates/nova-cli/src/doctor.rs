//! `nova doctor` (10-point health check) and `nova status` (live desktop summary).

use crate::client::{daemon_request, data_dir, qs_ipc, token_path};
use serde::Serialize;
use serde_json::{json, Value};
use std::io::IsTerminal;
use std::os::unix::fs::PermissionsExt;
use std::process::Command;

#[derive(Debug, Clone, Copy, Serialize, PartialEq, Eq)]
#[serde(rename_all = "UPPERCASE")]
enum Level {
    Pass,
    Warn,
    Fail,
}

#[derive(Debug, Clone, Serialize)]
struct CheckResult {
    name: &'static str,
    status: Level,
    detail: String,
}

fn use_color() -> bool {
    std::io::stdout().is_terminal() && std::env::var_os("NO_COLOR").is_none()
}

fn fmt_badge(status: Level, color: bool) -> &'static str {
    match (status, color) {
        (Level::Pass, true) => "\x1b[32mPASS\x1b[0m",
        (Level::Warn, true) => "\x1b[33mWARN\x1b[0m",
        (Level::Fail, true) => "\x1b[31mFAIL\x1b[0m",
        (Level::Pass, false) => "PASS",
        (Level::Warn, false) => "WARN",
        (Level::Fail, false) => "FAIL",
    }
}

fn cmd_stdout(prog: &str, args: &[&str]) -> Option<String> {
    let out = Command::new(prog).args(args).output().ok()?;
    Some(String::from_utf8_lossy(&out.stdout).to_string())
}

fn read_rss_mb(pid: u32) -> Option<f64> {
    let txt = std::fs::read_to_string(format!("/proc/{pid}/status")).ok()?;
    for line in txt.lines() {
        if let Some(rest) = line.strip_prefix("VmRSS:") {
            let kb = rest.split_whitespace().next()?.parse::<f64>().ok()?;
            return Some(kb / 1024.0);
        }
    }
    None
}

fn check_daemon() -> CheckResult {
    let health = daemon_request("GET", "/api/health", None, 3);
    let pid = cmd_stdout(
        "systemctl",
        &[
            "--user",
            "show",
            "-p",
            "MainPID",
            "--value",
            "nova-daemon.service",
        ],
    )
    .and_then(|s| s.trim().parse::<u32>().ok())
    .unwrap_or(0);
    match health {
        Ok((200, _)) => {
            let rss = if pid > 0 {
                read_rss_mb(pid)
                    .map(|m| format!(", {m:.1} MB RSS"))
                    .unwrap_or_default()
            } else {
                String::new()
            };
            let pid_s = if pid > 0 {
                format!("pid={pid}{rss}")
            } else {
                "reachable".to_string()
            };
            CheckResult {
                name: "daemon",
                status: Level::Pass,
                detail: format!("nova-daemon healthy ({pid_s})"),
            }
        }
        Ok((code, _)) => CheckResult {
            name: "daemon",
            status: Level::Fail,
            detail: format!("nova-daemon returned HTTP {code}"),
        },
        Err(e) => CheckResult {
            name: "daemon",
            status: Level::Fail,
            detail: e,
        },
    }
}

fn check_quickshell() -> CheckResult {
    match qs_ipc(&["debug_health"]) {
        Ok(raw) => {
            if let Ok(v) = serde_json::from_str::<Value>(&raw) {
                let healthy = v.get("healthy").and_then(Value::as_bool).unwrap_or(false);
                let faults = v.get("faultCount").and_then(Value::as_u64).unwrap_or(0);
                if healthy && faults == 0 {
                    CheckResult {
                        name: "quickshell",
                        status: Level::Pass,
                        detail: "qs -c nova running (healthy, 0 faults)".to_string(),
                    }
                } else {
                    CheckResult {
                        name: "quickshell",
                        status: Level::Warn,
                        detail: format!("healthy={healthy}, faultCount={faults}"),
                    }
                }
            } else {
                CheckResult {
                    name: "quickshell",
                    status: Level::Warn,
                    detail: format!("unexpected debug_health: {raw}"),
                }
            }
        }
        Err(e) => CheckResult {
            name: "quickshell",
            status: Level::Fail,
            detail: e,
        },
    }
}

fn check_ipc_token() -> CheckResult {
    let Some(path) = token_path() else {
        return CheckResult {
            name: "ipc_token",
            status: Level::Fail,
            detail: "could not determine XDG data dir".to_string(),
        };
    };
    match std::fs::metadata(&path) {
        Ok(meta) => {
            let mode = meta.permissions().mode() & 0o777;
            if mode == 0o600 {
                CheckResult {
                    name: "ipc_token",
                    status: Level::Pass,
                    detail: format!("{} (mode 0600)", path.display()),
                }
            } else {
                CheckResult {
                    name: "ipc_token",
                    status: Level::Warn,
                    detail: format!("{} has mode {:04o} (expected 0600)", path.display(), mode),
                }
            }
        }
        Err(e) => CheckResult {
            name: "ipc_token",
            status: Level::Fail,
            detail: format!("missing {}: {e}", path.display()),
        },
    }
}

fn check_qt_abi() -> CheckResult {
    let out = Command::new("qs").args(["--version"]).output();
    let ver_line = out
        .ok()
        .map(|o| {
            format!(
                "{}{}",
                String::from_utf8_lossy(&o.stdout),
                String::from_utf8_lossy(&o.stderr)
            )
        })
        .unwrap_or_default();
    let log_out = Command::new("qs")
        .args(["log", "-c", "nova", "--no-color", "-t", "20"])
        .output()
        .ok()
        .map(|o| String::from_utf8_lossy(&o.stdout).to_string())
        .unwrap_or_default();
    let mismatch =
        ver_line.contains("without rebuilding") || log_out.contains("without rebuilding");
    if mismatch {
        CheckResult {
            name: "qt_abi",
            status: Level::Fail,
            detail: "Quickshell Qt ABI mismatch detected — rebuild quickshell".to_string(),
        }
    } else {
        let first = ver_line.lines().next().unwrap_or("Quickshell OK").trim();
        CheckResult {
            name: "qt_abi",
            status: Level::Pass,
            detail: first.to_string(),
        }
    }
}

fn check_lock_safety() -> CheckResult {
    let standby = cmd_stdout("pgrep", &["-f", "lock_entry\\.qml"])
        .map(|s| s.lines().any(|l| !l.trim().is_empty()))
        .unwrap_or(false);
    let fail_entries = cmd_stdout("faillock", &[])
        .map(|s| s.lines().filter(|l| l.trim_end().ends_with(" V")).count())
        .unwrap_or(0);
    if fail_entries > 0 {
        CheckResult {
            name: "lock_safety",
            status: Level::Warn,
            detail: format!(
                "faillock has {fail_entries} active failed attempt(s), standby={standby}"
            ),
        }
    } else if standby {
        CheckResult {
            name: "lock_safety",
            status: Level::Pass,
            detail: "warm standby ready, faillock clean (0)".to_string(),
        }
    } else {
        CheckResult {
            name: "lock_safety",
            status: Level::Warn,
            detail: "warm standby not running (cold lock still works), faillock clean (0)"
                .to_string(),
        }
    }
}

fn check_pipewire() -> CheckResult {
    match daemon_request("GET", "/api/system/audio/devices", None, 4) {
        Ok((200, v)) => {
            let sinks = v["sinks"].as_array().map_or(0, Vec::len);
            let sources = v["sources"].as_array().map_or(0, Vec::len);
            let ds = v["defaultSink"].as_str().unwrap_or("?");
            CheckResult {
                name: "pipewire",
                status: Level::Pass,
                detail: format!("native libpipewire ({sinks} out, {sources} in, default={ds})"),
            }
        }
        Ok((code, _)) => CheckResult {
            name: "pipewire",
            status: Level::Fail,
            detail: format!("/api/system/audio/devices returned HTTP {code}"),
        },
        Err(e) => CheckResult {
            name: "pipewire",
            status: Level::Fail,
            detail: e,
        },
    }
}

fn check_vaapi() -> CheckResult {
    match daemon_request("GET", "/api/system/capabilities", None, 4) {
        Ok((200, v)) => {
            let caps = &v["capabilities"];
            let has_vaapi = caps["hasVaapi"].as_bool().unwrap_or(false);
            let rec = caps["screenRecorder"].as_str().unwrap_or("?");
            if has_vaapi {
                CheckResult {
                    name: "vaapi",
                    status: Level::Pass,
                    detail: format!("hardware VA-API ready (recorder={rec})"),
                }
            } else {
                CheckResult {
                    name: "vaapi",
                    status: Level::Warn,
                    detail: format!("no VA-API node accessible; using fallback ({rec})"),
                }
            }
        }
        Ok((code, _)) => CheckResult {
            name: "vaapi",
            status: Level::Warn,
            detail: format!("/api/system/capabilities returned HTTP {code}"),
        },
        Err(e) => CheckResult {
            name: "vaapi",
            status: Level::Fail,
            detail: e,
        },
    }
}

fn check_wakeword() -> CheckResult {
    let dir_ok = data_dir()
        .map(|d| {
            d.join("wakeword/hey_nova.onnx").is_file()
                && d.join("wakeword/melspectrogram.onnx").is_file()
        })
        .unwrap_or(false);
    match daemon_request("GET", "/api/chat/wakeword", None, 4) {
        Ok((200, v)) => {
            let active = v["active"].as_bool().unwrap_or(false);
            let ready = v["ready"].as_bool().unwrap_or(false);
            let verifier = v["verifier"].as_bool().unwrap_or(false);
            let last_err = v["lastError"].as_str().unwrap_or("");
            if !last_err.is_empty() {
                CheckResult {
                    name: "wakeword",
                    status: Level::Fail,
                    detail: format!("lastError: {last_err}"),
                }
            } else if dir_ok {
                let state = if ready {
                    "listening"
                } else if active {
                    "starting"
                } else {
                    "standby (off)"
                };
                CheckResult {
                    name: "wakeword",
                    status: Level::Pass,
                    detail: format!("in-process ONNX {state}, models OK, verifier={verifier}"),
                }
            } else {
                CheckResult {
                    name: "wakeword",
                    status: Level::Warn,
                    detail: "ONNX models missing in ~/.local/share/nova/wakeword/".to_string(),
                }
            }
        }
        Ok((code, _)) => CheckResult {
            name: "wakeword",
            status: Level::Warn,
            detail: format!("/api/chat/wakeword returned HTTP {code}"),
        },
        Err(e) => CheckResult {
            name: "wakeword",
            status: Level::Fail,
            detail: e,
        },
    }
}

fn check_fault_log() -> CheckResult {
    let Some(path) = data_dir().map(|d| d.join("logs/errors.jsonl")) else {
        return CheckResult {
            name: "fault_log",
            status: Level::Pass,
            detail: "no fault log path".to_string(),
        };
    };
    if !path.is_file() {
        return CheckResult {
            name: "fault_log",
            status: Level::Pass,
            detail: "0 logged faults (clean)".to_string(),
        };
    }
    let count = std::fs::read_to_string(&path)
        .map(|s| s.lines().filter(|l| !l.trim().is_empty()).count())
        .unwrap_or(0);
    CheckResult {
        name: "fault_log",
        status: Level::Pass,
        detail: format!("{count} historical entries in errors.jsonl"),
    }
}

fn check_coredumps() -> CheckResult {
    let out = Command::new("coredumpctl")
        .args(["list", "--since=today", "--no-legend", "--no-pager"])
        .output();
    match out {
        Ok(o) => {
            let txt = String::from_utf8_lossy(&o.stdout);
            let hits: Vec<&str> = txt
                .lines()
                .filter(|l| {
                    l.contains("nova-daemon") || l.contains("quickshell") || l.contains("qs")
                })
                .collect();
            if hits.is_empty() {
                CheckResult {
                    name: "coredumps",
                    status: Level::Pass,
                    detail: "0 NOVA/Quickshell coredumps today".to_string(),
                }
            } else {
                CheckResult {
                    name: "coredumps",
                    status: Level::Warn,
                    detail: format!("{} NOVA/Quickshell coredump(s) today", hits.len()),
                }
            }
        }
        Err(_) => CheckResult {
            name: "coredumps",
            status: Level::Pass,
            detail: "coredumpctl not available (skipped)".to_string(),
        },
    }
}

pub fn cmd_doctor(json_out: bool) -> i32 {
    let checks = vec![
        check_daemon(),
        check_quickshell(),
        check_ipc_token(),
        check_qt_abi(),
        check_lock_safety(),
        check_pipewire(),
        check_vaapi(),
        check_wakeword(),
        check_fault_log(),
        check_coredumps(),
    ];

    let passed = checks.iter().filter(|c| c.status == Level::Pass).count();
    let warned = checks.iter().filter(|c| c.status == Level::Warn).count();
    let failed = checks.iter().filter(|c| c.status == Level::Fail).count();

    if json_out {
        let out = json!({
            "ok": failed == 0,
            "passed": passed,
            "warn": warned,
            "fail": failed,
            "checks": checks,
        });
        println!("{}", serde_json::to_string_pretty(&out).unwrap_or_default());
    } else {
        let color = use_color();
        println!("NOVA v{} Doctor", env!("CARGO_PKG_VERSION"));
        println!("────────────────────────────────────────────────────────────");
        for c in &checks {
            println!(
                "  [{}] {:<12} {}",
                fmt_badge(c.status, color),
                c.name,
                c.detail
            );
        }
        println!("────────────────────────────────────────────────────────────");
        println!("Summary: {passed} passed, {warned} warn, {failed} fail");
    }

    if failed == 0 {
        0
    } else {
        1
    }
}

pub fn cmd_status(json_out: bool) -> i32 {
    let health = daemon_request("GET", "/api/health", None, 3)
        .ok()
        .map(|(_, v)| v);
    let caps = daemon_request("GET", "/api/system/capabilities", None, 3)
        .ok()
        .map(|(_, v)| v);
    let audio = daemon_request("GET", "/api/system/audio/devices", None, 3)
        .ok()
        .map(|(_, v)| v);
    let wp = daemon_request("GET", "/api/system/wallpaper", None, 3)
        .ok()
        .map(|(_, v)| v);
    let ww = daemon_request("GET", "/api/chat/wakeword", None, 3)
        .ok()
        .map(|(_, v)| v);
    let rec = daemon_request("GET", "/api/capture/record/status", None, 3)
        .ok()
        .map(|(_, v)| v);
    let qs_health = qs_ipc(&["debug_health"])
        .ok()
        .and_then(|s| serde_json::from_str::<Value>(&s).ok());

    if json_out {
        let out = json!({
            "version": env!("CARGO_PKG_VERSION"),
            "daemon": health,
            "quickshell": qs_health,
            "capabilities": caps.as_ref().map(|c| &c["capabilities"]),
            "audio": audio,
            "wallpaper": wp.as_ref().map(|w| &w["state"]),
            "wakeword": ww,
            "recording": rec,
        });
        println!("{}", serde_json::to_string_pretty(&out).unwrap_or_default());
        return 0;
    }

    println!("NOVA v{}", env!("CARGO_PKG_VERSION"));
    let d_ok = health
        .as_ref()
        .and_then(|v| v["ok"].as_bool())
        .unwrap_or(false);
    let q_ok = qs_health
        .as_ref()
        .and_then(|v| v["healthy"].as_bool())
        .unwrap_or(false);
    println!(
        "  Daemon     : {}",
        if d_ok {
            "online (127.0.0.1:47920)"
        } else {
            "offline"
        }
    );
    println!(
        "  Quickshell : {}",
        if q_ok {
            "healthy"
        } else {
            "unreachable/degraded"
        }
    );
    if let Some(c) = caps.as_ref().map(|v| &v["capabilities"]) {
        println!(
            "  Recorder   : {} (VA-API: {})",
            c["screenRecorder"].as_str().unwrap_or("?"),
            if c["hasVaapi"].as_bool().unwrap_or(false) {
                "yes"
            } else {
                "no"
            }
        );
    }
    if let Some(a) = audio.as_ref() {
        println!(
            "  Audio      : out={} · in={}",
            a["defaultSink"].as_str().unwrap_or("?"),
            a["defaultSource"].as_str().unwrap_or("?")
        );
    }
    if let Some(w) = wp.as_ref().map(|v| &v["state"]) {
        println!(
            "  Theme      : {} ({})",
            w["accentMode"].as_str().unwrap_or("?"),
            if w["accentMode"].as_str() == Some("auto") {
                w["dynamicAccent"].as_str().unwrap_or("auto")
            } else {
                w["accentPreset"].as_str().unwrap_or("?")
            }
        );
        println!(
            "  Wallpaper  : {}",
            if w["solidBlack"].as_bool().unwrap_or(false) {
                "solid black"
            } else {
                w["path"].as_str().unwrap_or("(none)")
            }
        );
    }
    if let Some(w) = ww.as_ref() {
        let st = if w["ready"].as_bool().unwrap_or(false) {
            "listening"
        } else if w["active"].as_bool().unwrap_or(false) {
            "starting"
        } else {
            "off"
        };
        println!("  Wake Word  : {st}");
    }
    if let Some(r) = rec.as_ref() {
        if r["recording"].as_bool().unwrap_or(false) {
            println!(
                "  Recording  : ACTIVE ({}s, {} frames)",
                r["elapsedSecs"].as_u64().unwrap_or(0),
                r["frames"].as_u64().unwrap_or(0)
            );
        } else {
            println!("  Recording  : idle");
        }
    }
    0
}
