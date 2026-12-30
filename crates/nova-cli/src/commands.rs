//! Subcommand handlers for `nova` CLI.

use crate::client::{daemon_request, data_dir, parse_region_str, qs_ipc, resolve_repo_dir};
use serde_json::{json, Value};
use std::process::Command;

const VALID_PRESETS: &[&str] = &[
    "blue", "mauve", "lavender", "teal", "cyan", "green", "peach", "pink", "yellow", "red",
];

fn print_val(val: &Value, json_out: bool) {
    if json_out {
        println!("{}", serde_json::to_string_pretty(val).unwrap_or_default());
    } else if let Some(s) = val.as_str() {
        println!("{s}");
    } else {
        println!("{}", serde_json::to_string_pretty(val).unwrap_or_default());
    }
}

pub fn cmd_capture(args: &[String], json_out: bool) -> i32 {
    let direct = args.iter().any(|a| a == "--direct");
    if direct {
        let mut target = "screen".to_string();
        let mut output = String::new();
        let mut region: Option<(i32, i32, i32, i32)> = None;
        let mut copy = true;
        let mut i = 0;
        while i < args.len() {
            match args[i].as_str() {
                "--direct" => {}
                "--no-copy" => copy = false,
                "--output" | "-o" => {
                    i += 1;
                    if let Some(v) = args.get(i) {
                        output = v.clone();
                    }
                }
                "--region" | "-r" => {
                    i += 1;
                    if let Some(v) = args.get(i) {
                        match parse_region_str(v) {
                            Ok(r) => {
                                region = Some(r);
                                target = "region".to_string();
                            }
                            Err(e) => {
                                eprintln!("error: {e}");
                                return 2;
                            }
                        }
                    }
                }
                other => {
                    eprintln!("error: unknown capture flag '{other}'");
                    return 2;
                }
            }
            i += 1;
        }
        let mut payload = json!({
            "target": target,
            "copyToClipboard": copy,
        });
        if !output.is_empty() {
            payload["output"] = json!(output);
        }
        if let Some((x, y, w, h)) = region {
            payload["x"] = json!(x);
            payload["y"] = json!(y);
            payload["width"] = json!(w);
            payload["height"] = json!(h);
        }
        return match daemon_request("POST", "/api/capture/screenshot", Some(&payload), 15) {
            Ok((200, v)) => {
                if json_out {
                    print_val(&v, true);
                } else {
                    println!(
                        "Saved {} ({}x{}, {})",
                        v["path"].as_str().unwrap_or("?"),
                        v["width"].as_u64().unwrap_or(0),
                        v["height"].as_u64().unwrap_or(0),
                        v["backend"].as_str().unwrap_or("native")
                    );
                }
                0
            }
            Ok((code, v)) => {
                eprintln!(
                    "error: HTTP {code}: {}",
                    v["error"].as_str().unwrap_or("screenshot failed")
                );
                1
            }
            Err(e) => {
                eprintln!("error: {e}");
                1
            }
        };
    }

    let action = args.first().map(String::as_str).unwrap_or("region");
    let ipc_arg = match action {
        "region" | "window" | "screen" | "cancel" | "toggle" => action.to_string(),
        "annotate" => match args.get(1) {
            Some(path) => format!("annotate:{path}"),
            None => {
                eprintln!("error: usage: nova capture annotate <path>");
                return 2;
            }
        },
        other => {
            eprintln!("error: unknown capture mode '{other}' (use region|window|screen|annotate|cancel|--direct)");
            return 2;
        }
    };
    match qs_ipc(&["capture", &ipc_arg]) {
        Ok(out) => {
            if !out.is_empty() {
                println!("{out}");
            }
            0
        }
        Err(e) => {
            eprintln!("error: {e}");
            1
        }
    }
}

pub fn cmd_record(args: &[String], json_out: bool) -> i32 {
    let sub = args.first().map(String::as_str).unwrap_or("status");
    match sub {
        "status" => match daemon_request("GET", "/api/capture/record/status", None, 5) {
            Ok((200, v)) => {
                if json_out {
                    print_val(&v, true);
                } else if v["recording"].as_bool().unwrap_or(false) {
                    println!(
                        "Recording: {} ({}x{} @ {}fps, {} {}s, {} frames)",
                        v["path"].as_str().unwrap_or("?"),
                        v["width"].as_u64().unwrap_or(0),
                        v["height"].as_u64().unwrap_or(0),
                        v["fps"].as_u64().unwrap_or(0),
                        if v["usedHw"].as_bool().unwrap_or(false) {
                            "VA-API"
                        } else {
                            "SW"
                        },
                        v["elapsedSecs"].as_u64().unwrap_or(0),
                        v["frames"].as_u64().unwrap_or(0),
                    );
                } else {
                    println!("Recording: idle");
                }
                0
            }
            Ok((code, v)) => {
                eprintln!(
                    "error: HTTP {code}: {}",
                    v["error"].as_str().unwrap_or("failed")
                );
                1
            }
            Err(e) => {
                eprintln!("error: {e}");
                1
            }
        },
        "stop" => match daemon_request("POST", "/api/capture/record/stop", Some(&json!({})), 20) {
            Ok((200, v)) => {
                if json_out {
                    print_val(&v, true);
                } else if let Some(path) = v["path"].as_str() {
                    println!(
                        "Saved {} ({}x{}, {} frames, {} bytes, {})",
                        path,
                        v["width"].as_u64().unwrap_or(0),
                        v["height"].as_u64().unwrap_or(0),
                        v["frames"].as_u64().unwrap_or(0),
                        v["bytes"].as_u64().unwrap_or(0),
                        if v["usedHw"].as_bool().unwrap_or(false) {
                            "VA-API"
                        } else {
                            "SW"
                        },
                    );
                } else {
                    println!("No active recording.");
                }
                0
            }
            Ok((code, v)) => {
                eprintln!(
                    "error: HTTP {code}: {}",
                    v["error"].as_str().unwrap_or("stop failed")
                );
                1
            }
            Err(e) => {
                eprintln!("error: {e}");
                1
            }
        },
        "start" => {
            let mut payload = json!({
                "target": "screen",
                "fps": 60,
                "codec": "h264",
                "quality": 22,
                "audioOut": true,
                "audioMic": false,
            });
            let mut i = 1;
            while i < args.len() {
                match args[i].as_str() {
                    "--output" => {
                        i += 1;
                        if let Some(v) = args.get(i) {
                            payload["output"] = json!(v);
                        }
                    }
                    "--region" | "-r" => {
                        i += 1;
                        if let Some(v) = args.get(i) {
                            match parse_region_str(v) {
                                Ok((x, y, w, h)) => {
                                    payload["target"] = json!("region");
                                    payload["x"] = json!(x);
                                    payload["y"] = json!(y);
                                    payload["width"] = json!(w);
                                    payload["height"] = json!(h);
                                }
                                Err(e) => {
                                    eprintln!("error: {e}");
                                    return 2;
                                }
                            }
                        }
                    }
                    "--fps" => {
                        i += 1;
                        if let Some(v) = args.get(i).and_then(|s| s.parse::<u32>().ok()) {
                            payload["fps"] = json!(v);
                        } else {
                            eprintln!("error: --fps requires a number");
                            return 2;
                        }
                    }
                    "--codec" => {
                        i += 1;
                        if let Some(v) = args.get(i) {
                            payload["codec"] = json!(v);
                        }
                    }
                    "--quality" => {
                        i += 1;
                        if let Some(v) = args.get(i).and_then(|s| s.parse::<u32>().ok()) {
                            payload["quality"] = json!(v);
                        } else {
                            eprintln!("error: --quality requires a number");
                            return 2;
                        }
                    }
                    "--no-audio" => {
                        payload["audioOut"] = json!(false);
                    }
                    "--mic" => {
                        payload["audioMic"] = json!(true);
                    }
                    "-o" | "--out" => {
                        i += 1;
                        if let Some(v) = args.get(i) {
                            payload["outputPath"] = json!(v);
                        }
                    }
                    other => {
                        eprintln!("error: unknown record start flag '{other}'");
                        return 2;
                    }
                }
                i += 1;
            }
            match daemon_request("POST", "/api/capture/record/start", Some(&payload), 15) {
                Ok((200, v)) => {
                    if json_out {
                        print_val(&v, true);
                    } else {
                        println!(
                            "Started recording {} ({}x{} @ {}fps, {})",
                            v["path"].as_str().unwrap_or("?"),
                            v["width"].as_u64().unwrap_or(0),
                            v["height"].as_u64().unwrap_or(0),
                            v["fps"].as_u64().unwrap_or(0),
                            if v["usedHw"].as_bool().unwrap_or(false) {
                                "VA-API"
                            } else {
                                "SW"
                            },
                        );
                    }
                    0
                }
                Ok((code, v)) => {
                    eprintln!(
                        "error: HTTP {code}: {}",
                        v["error"].as_str().unwrap_or("start failed")
                    );
                    1
                }
                Err(e) => {
                    eprintln!("error: {e}");
                    1
                }
            }
        }
        other => {
            eprintln!("error: unknown record action '{other}' (use status|start|stop)");
            2
        }
    }
}

pub fn cmd_lock(args: &[String], json_out: bool) -> i32 {
    let sub = args.first().map(String::as_str).unwrap_or("now");
    match sub {
        "now" => match qs_ipc(&["lock"]) {
            Ok(out) => {
                if !out.is_empty() {
                    println!("{out}");
                }
                0
            }
            Err(e) => {
                eprintln!("error: {e}");
                1
            }
        },
        "status" => match qs_ipc(&["debug_lock_state"]) {
            Ok(out) => {
                if json_out {
                    println!("{out}");
                } else {
                    println!("Lock state: {out}");
                }
                0
            }
            Err(e) => {
                eprintln!("error: {e}");
                1
            }
        },
        "standby" => {
            let Some(repo) = resolve_repo_dir() else {
                eprintln!("error: could not locate NOVA repo for nova-lock");
                return 1;
            };
            let script = repo.join("shell/scripts/nova-lock");
            match Command::new(script).arg("--standby").spawn() {
                Ok(_) => {
                    println!("Spawned nova-lock warm standby.");
                    0
                }
                Err(e) => {
                    eprintln!("error: failed spawning nova-lock --standby: {e}");
                    1
                }
            }
        }
        other => {
            eprintln!("error: unknown lock action '{other}' (use now|status|standby)");
            2
        }
    }
}

pub fn cmd_overview(args: &[String]) -> i32 {
    let action = args.first().map(String::as_str).unwrap_or("toggle");
    if !matches!(action, "toggle" | "open" | "close") {
        eprintln!("error: unknown overview action '{action}' (use toggle|open|close)");
        return 2;
    }
    match qs_ipc(&["overview", action]) {
        Ok(out) => {
            if !out.is_empty() {
                println!("{out}");
            }
            0
        }
        Err(e) => {
            eprintln!("error: {e}");
            1
        }
    }
}

pub fn cmd_wallpaper(args: &[String], json_out: bool) -> i32 {
    let sub = args.first().map(String::as_str).unwrap_or("status");
    match sub {
        "open" | "next" | "prev" | "close" => match qs_ipc(&["wallpaper", sub]) {
            Ok(out) => {
                if !out.is_empty() {
                    println!("{out}");
                }
                0
            }
            Err(e) => {
                eprintln!("error: {e}");
                1
            }
        },
        "status" => match daemon_request("GET", "/api/system/wallpaper", None, 5) {
            Ok((200, v)) => {
                if json_out {
                    print_val(&v, true);
                } else {
                    let s = &v["state"];
                    println!(
                        "Wallpaper: {}\nFit: {} · Accent: {} ({})",
                        if s["solidBlack"].as_bool().unwrap_or(false) {
                            "solid black"
                        } else {
                            s["path"].as_str().unwrap_or("(none)")
                        },
                        s["fitMode"].as_str().unwrap_or("cover"),
                        s["accentMode"].as_str().unwrap_or("preset"),
                        s["accentPreset"].as_str().unwrap_or("blue"),
                    );
                }
                0
            }
            Ok((code, v)) => {
                eprintln!(
                    "error: HTTP {code}: {}",
                    v["error"].as_str().unwrap_or("failed")
                );
                1
            }
            Err(e) => {
                eprintln!("error: {e}");
                1
            }
        },
        "list" => match daemon_request("GET", "/api/system/wallpaper", None, 5) {
            Ok((200, v)) => {
                if json_out {
                    print_val(&v["items"], true);
                } else if let Some(items) = v["items"].as_array() {
                    for it in items {
                        println!("{}", it["path"].as_str().unwrap_or(""));
                    }
                }
                0
            }
            Ok((code, _)) => {
                eprintln!("error: HTTP {code}");
                1
            }
            Err(e) => {
                eprintln!("error: {e}");
                1
            }
        },
        "rescan" => {
            match daemon_request("POST", "/api/system/wallpaper/rescan", Some(&json!({})), 10) {
                Ok((200, v)) => {
                    let count = v["items"].as_array().map_or(0, Vec::len);
                    if json_out {
                        print_val(&v, true);
                    } else {
                        println!("Rescanned wallpapers: {count} item(s).");
                    }
                    0
                }
                Ok((code, _)) => {
                    eprintln!("error: HTTP {code}");
                    1
                }
                Err(e) => {
                    eprintln!("error: {e}");
                    1
                }
            }
        }
        "set" => {
            let Some(path) = args.get(1) else {
                eprintln!("error: usage: nova wallpaper set <path>");
                return 2;
            };
            let body = json!({ "path": path });
            match daemon_request("POST", "/api/system/wallpaper/set", Some(&body), 10) {
                Ok((200, v)) => {
                    if json_out {
                        print_val(&v, true);
                    } else {
                        println!("Set wallpaper to {path}");
                    }
                    0
                }
                Ok((code, v)) => {
                    eprintln!(
                        "error: HTTP {code}: {}",
                        v["error"].as_str().unwrap_or("failed")
                    );
                    1
                }
                Err(e) => {
                    eprintln!("error: {e}");
                    1
                }
            }
        }
        other => {
            eprintln!("error: unknown wallpaper action '{other}' (use open|next|prev|close|status|list|rescan|set)");
            2
        }
    }
}

pub fn cmd_theme(args: &[String], json_out: bool) -> i32 {
    let sub = args.first().map(String::as_str).unwrap_or("status");
    match sub {
        "status" => match daemon_request("GET", "/api/system/wallpaper", None, 5) {
            Ok((200, v)) => {
                let s = &v["state"];
                if json_out {
                    print_val(
                        &json!({
                            "accentMode": s["accentMode"],
                            "accentPreset": s["accentPreset"],
                            "dynamicAccent": s["dynamicAccent"],
                            "swatches": s["swatches"],
                        }),
                        true,
                    );
                } else {
                    println!(
                        "Theme mode: {} · preset: {} · dynamic: {}",
                        s["accentMode"].as_str().unwrap_or("?"),
                        s["accentPreset"].as_str().unwrap_or("?"),
                        s["dynamicAccent"].as_str().unwrap_or("(none)"),
                    );
                }
                0
            }
            Ok((code, _)) => {
                eprintln!("error: HTTP {code}");
                1
            }
            Err(e) => {
                eprintln!("error: {e}");
                1
            }
        },
        "auto" => {
            let body = json!({ "accentMode": "auto" });
            match daemon_request("POST", "/api/system/wallpaper/set", Some(&body), 10) {
                Ok((200, v)) => {
                    if json_out {
                        print_val(&v, true);
                    } else {
                        println!(
                            "Theme set to auto (accent: {})",
                            v["state"]["dynamicAccent"].as_str().unwrap_or("auto")
                        );
                    }
                    0
                }
                Ok((code, v)) => {
                    eprintln!(
                        "error: HTTP {code}: {}",
                        v["error"].as_str().unwrap_or("failed")
                    );
                    1
                }
                Err(e) => {
                    eprintln!("error: {e}");
                    1
                }
            }
        }
        "preset" => {
            let Some(name) = args.get(1) else {
                eprintln!(
                    "error: usage: nova theme preset <{}>",
                    VALID_PRESETS.join("|")
                );
                return 2;
            };
            let low = name.to_ascii_lowercase();
            if !VALID_PRESETS.contains(&low.as_str()) {
                eprintln!(
                    "error: unknown preset '{name}'. Valid: {}",
                    VALID_PRESETS.join(", ")
                );
                return 2;
            }
            let body = json!({ "accentMode": "preset", "accentPreset": low });
            match daemon_request("POST", "/api/system/wallpaper/set", Some(&body), 10) {
                Ok((200, v)) => {
                    if json_out {
                        print_val(&v, true);
                    } else {
                        println!("Theme set to preset '{low}'");
                    }
                    0
                }
                Ok((code, v)) => {
                    eprintln!(
                        "error: HTTP {code}: {}",
                        v["error"].as_str().unwrap_or("failed")
                    );
                    1
                }
                Err(e) => {
                    eprintln!("error: {e}");
                    1
                }
            }
        }
        other => {
            eprintln!("error: unknown theme action '{other}' (use status|auto|preset <name>)");
            2
        }
    }
}

pub fn cmd_wakeword(args: &[String], json_out: bool) -> i32 {
    let sub = args.first().map(String::as_str).unwrap_or("status");
    match sub {
        "status" => match daemon_request("GET", "/api/chat/wakeword", None, 5) {
            Ok((200, v)) => {
                if json_out {
                    print_val(&v, true);
                } else {
                    let state = if v["ready"].as_bool().unwrap_or(false) {
                        "listening"
                    } else if v["active"].as_bool().unwrap_or(false) {
                        "starting"
                    } else {
                        "off"
                    };
                    println!(
                        "Wake word: {state} (verifier={}, threshold={:.2})",
                        v["verifier"].as_bool().unwrap_or(false),
                        v["threshold"].as_f64().unwrap_or(0.0),
                    );
                    if let Some(err) = v["lastError"].as_str().filter(|s| !s.is_empty()) {
                        println!("Last error: {err}");
                    }
                }
                0
            }
            Ok((code, _)) => {
                eprintln!("error: HTTP {code}");
                1
            }
            Err(e) => {
                eprintln!("error: {e}");
                1
            }
        },
        "on" | "off" | "restart" => {
            let body = match sub {
                "on" => json!({ "enabled": true }),
                "off" => json!({ "enabled": false }),
                _ => json!({ "enabled": true, "restart": true }),
            };
            match daemon_request("POST", "/api/chat/wakeword", Some(&body), 10) {
                Ok((200, v)) => {
                    if json_out {
                        print_val(&v, true);
                    } else {
                        println!("Wake word {sub}: ok");
                    }
                    0
                }
                Ok((code, v)) => {
                    eprintln!(
                        "error: HTTP {code}: {}",
                        v["error"].as_str().unwrap_or("failed")
                    );
                    1
                }
                Err(e) => {
                    eprintln!("error: {e}");
                    1
                }
            }
        }
        other => {
            eprintln!("error: unknown wakeword action '{other}' (use status|on|off|restart)");
            2
        }
    }
}

pub fn cmd_logs(args: &[String]) -> i32 {
    let mut target = "daemon";
    let mut lines: usize = 40;
    let mut i = 0;
    while i < args.len() {
        match args[i].as_str() {
            "daemon" | "shell" | "errors" => target = args[i].as_str(),
            "-n" | "--lines" => {
                i += 1;
                if let Some(v) = args.get(i).and_then(|s| s.parse::<usize>().ok()) {
                    lines = v.clamp(1, 500);
                } else {
                    eprintln!("error: -n requires a positive integer");
                    return 2;
                }
            }
            other => {
                eprintln!(
                    "error: unknown logs argument '{other}' (use daemon|shell|errors [-n N])"
                );
                return 2;
            }
        }
        i += 1;
    }

    let n_str = lines.to_string();
    match target {
        "daemon" => Command::new("journalctl")
            .args([
                "--user",
                "-u",
                "nova-daemon.service",
                "-n",
                &n_str,
                "--no-pager",
            ])
            .status()
            .map(|s| s.code().unwrap_or(1))
            .unwrap_or(1),
        "shell" => Command::new("qs")
            .args(["log", "-c", "nova", "--no-color", "-t", &n_str])
            .status()
            .map(|s| s.code().unwrap_or(1))
            .unwrap_or(1),
        "errors" => {
            let Some(path) = data_dir().map(|d| d.join("logs/errors.jsonl")) else {
                eprintln!("error: could not determine data dir");
                return 1;
            };
            if !path.is_file() {
                println!("No errors logged ({}).", path.display());
                return 0;
            }
            match std::fs::read_to_string(&path) {
                Ok(txt) => {
                    let all: Vec<&str> = txt.lines().filter(|l| !l.trim().is_empty()).collect();
                    let start = all.len().saturating_sub(lines);
                    for ln in &all[start..] {
                        println!("{ln}");
                    }
                    0
                }
                Err(e) => {
                    eprintln!("error: failed reading {}: {e}", path.display());
                    1
                }
            }
        }
        _ => 2,
    }
}

pub fn cmd_reload(args: &[String]) -> i32 {
    let target = args.first().map(String::as_str).unwrap_or("all");
    let mut rc = 0;
    if target == "daemon" || target == "all" {
        let s = Command::new("systemctl")
            .args(["--user", "restart", "nova-daemon.service"])
            .status();
        if s.map(|x| x.success()).unwrap_or(false) {
            println!("Restarted nova-daemon.service");
        } else {
            eprintln!("error: failed restarting nova-daemon.service");
            rc = 1;
        }
    }
    if target == "shell" || target == "all" {
        let _ = Command::new("qs").args(["kill", "-c", "nova"]).status();
        std::thread::sleep(std::time::Duration::from_millis(400));
        let s = Command::new("qs").args(["-c", "nova", "-n", "-d"]).status();
        if s.map(|x| x.success()).unwrap_or(false) {
            println!("Restarted qs -c nova");
        } else {
            eprintln!("error: failed restarting qs -c nova");
            rc = 1;
        }
    }
    if !matches!(target, "daemon" | "shell" | "all") {
        eprintln!("error: unknown reload target '{target}' (use daemon|shell|all)");
        return 2;
    }
    rc
}

pub fn cmd_test(args: &[String]) -> i32 {
    let suite = args.first().map(String::as_str).unwrap_or("quick");
    let Some(repo) = resolve_repo_dir() else {
        eprintln!("error: could not locate NOVA repo (set NOVA_REPO=/path/to/NOVA)");
        return 1;
    };
    let (prog, prog_args): (&str, Vec<&str>) = match suite {
        "quick" => ("make", vec!["lint", "test-js", "smoke"]),
        "lint" => ("make", vec!["lint"]),
        "features" => ("python3", vec!["tests/stress_features.py"]),
        "perf" => ("make", vec!["test-perf"]),
        "security" => ("make", vec!["test-security"]),
        "resilience" => ("make", vec!["test-resilience"]),
        "lock" => ("bash", vec!["tests/nested/stress_lock.sh"]),
        "all" => ("make", vec!["stress"]),
        other => {
            eprintln!(
                "error: unknown test suite '{other}' (use quick|lint|features|perf|security|resilience|lock|all)"
            );
            return 2;
        }
    };
    Command::new(prog)
        .args(prog_args)
        .current_dir(repo)
        .status()
        .map(|s| s.code().unwrap_or(1))
        .unwrap_or(1)
}
