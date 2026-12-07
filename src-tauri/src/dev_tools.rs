use crate::agents::silent_std_command;
use crate::models::{
    DevDockerContainer, DevDockerOverview, DevGhIssue, DevGhOverview, DevGhPr, DevGhRun,
    DevGitChangedFile, DevGitRepoStatus, DevGitWorktree, DevHardwareSnapshot, DevManagedTask,
    DevPortEntry, DevProcessMetric, DevProjectScript,
};
use crate::state::worktree::is_nova_worktree_path;
use crate::system_tools::kill_owned_child_tree;
use serde_json::{json, Value};
use std::collections::{HashMap, HashSet, VecDeque};
use std::fs;
use std::io::{BufRead, BufReader};
use std::path::{Path, PathBuf};
use std::process::Stdio;
use std::sync::{Arc, Mutex};
use tokio::sync::broadcast;

const MAX_TASK_LOG_LINES: usize = 400;

pub struct DevTaskLive {
    pub info: DevManagedTask,
    pub logs: VecDeque<String>,
    pub started_instant: std::time::Instant,
}

impl DevTaskLive {
    pub fn to_summary(&self) -> DevManagedTask {
        let mut out = self.info.clone();
        out.log_count = self.logs.len();
        out.tail_lines = self
            .logs
            .iter()
            .rev()
            .take(60)
            .cloned()
            .collect::<Vec<_>>()
            .into_iter()
            .rev()
            .collect();
        out
    }
}

pub fn is_protected_process_name(name: &str) -> bool {
    let lower = name.trim().to_ascii_lowercase();
    matches!(
        lower.as_str(),
        "system"
            | "idle"
            | "smss.exe"
            | "csrss.exe"
            | "wininit.exe"
            | "services.exe"
            | "lsass.exe"
            | "winlogon.exe"
            | "svchost.exe"
            | "explorer.exe"
            | "dwm.exe"
            | "audiodg.exe"
            | "fontdrvhost.exe"
            | "memory compression"
            | "nova.exe"
            | "nova"
    )
}

pub fn is_error_log_line(line: &str) -> bool {
    let lower = line.to_ascii_lowercase();
    lower.contains("error[")
        || lower.contains("error:")
        || lower.contains("npm err!")
        || lower.contains("panicked at")
        || lower.contains("traceback (most recent call last)")
        || lower.contains("syntaxerror:")
        || lower.contains("typeerror:")
        || lower.contains("referenceerror:")
        || lower.contains("build failed")
        || lower.contains("test result: failed")
        || lower.contains("exited with code")
        || lower.contains("fatal:")
}

pub fn parse_netstat_listening_ports(output: &str) -> Vec<(u16, u32, String)> {
    let mut seen: HashSet<(u16, u32)> = HashSet::new();
    let mut out: Vec<(u16, u32, String)> = Vec::new();

    for raw_line in output.lines() {
        let line = raw_line.trim();
        if !line.starts_with("TCP") {
            continue;
        }
        let cols: Vec<&str> = line.split_whitespace().collect();
        if cols.len() < 5 {
            continue;
        }
        if !cols[3].eq_ignore_ascii_case("LISTENING") {
            continue;
        }
        let local_addr = cols[1];
        let Some((host, port_str)) = local_addr.rsplit_once(':') else {
            continue;
        };
        let Ok(port) = port_str.parse::<u16>() else {
            continue;
        };
        let Ok(pid) = cols[4].parse::<u32>() else {
            continue;
        };
        if port == 0 || pid <= 4 {
            continue;
        }
        if seen.insert((port, pid)) {
            out.push((port, pid, host.to_string()));
        }
    }

    out.sort_by_key(|(port, pid, _)| (*port, *pid));
    out
}

fn is_known_dev_runtime(proc_name: &str) -> bool {
    let lower = proc_name.trim().to_ascii_lowercase();
    [
        "node",
        "bun",
        "deno",
        "vite",
        "next",
        "python",
        "uvicorn",
        "gunicorn",
        "cargo",
        "rustc",
        "go",
        "ruby",
        "php",
        "java",
        "dotnet",
        "postgres",
        "mysqld",
        "redis",
        "mongod",
        "nginx",
        "caddy",
        "docker",
        "cloudflared",
        "ngrok",
        "ollama",
        "nova",
    ]
    .iter()
    .any(|k| lower.contains(k))
}

fn is_common_dev_port(port: u16) -> bool {
    matches!(
        port,
        1420 | 5432 | 6379 | 8080 | 8888 | 11434 | 27017 | 47920
    ) || (3000..=3999).contains(&port)
        || (4000..=4999).contains(&port)
        || (5000..=5999).contains(&port)
        || (8000..=8999).contains(&port)
        || (9000..=9999).contains(&port)
}

fn match_workspace_for_process(
    cwd: Option<&Path>,
    cmd_args: &[String],
    known_workspaces: &[String],
) -> Option<(String, String)> {
    let normalize = |p: &str| p.replace('\\', "/").trim_end_matches('/').to_ascii_lowercase();

    for ws in known_workspaces {
        let ws_norm = normalize(ws);
        if ws_norm.is_empty() {
            continue;
        }
        if let Some(c) = cwd {
            let c_norm = normalize(&c.to_string_lossy());
            if c_norm == ws_norm || c_norm.starts_with(&format!("{ws_norm}/")) {
                let name = Path::new(ws)
                    .file_name()
                    .map(|n| n.to_string_lossy().to_string())
                    .unwrap_or_else(|| ws.clone());
                return Some((ws.clone(), name));
            }
        }
        if cmd_args.iter().any(|arg| {
            let a = normalize(arg);
            a == ws_norm || a.starts_with(&format!("{ws_norm}/"))
        }) {
            let name = Path::new(ws)
                .file_name()
                .map(|n| n.to_string_lossy().to_string())
                .unwrap_or_else(|| ws.clone());
            return Some((ws.clone(), name));
        }
    }

    if let Some(c) = cwd {
        let s = c.to_string_lossy().to_string();
        if !s.is_empty() && !s.eq_ignore_ascii_case(r"C:\Windows\System32") {
            let name = c
                .file_name()
                .map(|n| n.to_string_lossy().to_string())
                .unwrap_or_else(|| s.clone());
            return Some((s, name));
        }
    }

    None
}

pub fn scan_listening_ports(
    known_workspaces: &[String],
    sys: &sysinfo::System,
) -> Vec<DevPortEntry> {
    let raw = silent_std_command("netstat")
        .args(["-ano", "-p", "TCP"])
        .output()
        .map(|o| String::from_utf8_lossy(&o.stdout).to_string())
        .unwrap_or_default();

    let my_pid = std::process::id();
    let parsed = parse_netstat_listening_ports(&raw);
    let mut entries = Vec::new();

    for (port, pid, bind_addr) in parsed {
        let proc_opt = sys.process(sysinfo::Pid::from_u32(pid));
        let proc_name = proc_opt
            .map(|p| p.name().to_string_lossy().to_string())
            .unwrap_or_else(|| format!("pid:{pid}"));

        if is_protected_process_name(&proc_name) && pid != my_pid {
            continue;
        }

        let cwd = proc_opt.and_then(|p| p.cwd());
        let cmd_args: Vec<String> = proc_opt
            .map(|p| {
                p.cmd()
                    .iter()
                    .map(|s| s.to_string_lossy().to_string())
                    .collect()
            })
            .unwrap_or_default();
        let mem = proc_opt.map(|p| p.memory()).unwrap_or(0);

        let matched_ws = match_workspace_for_process(cwd, &cmd_args, known_workspaces);
        let matches_known = matched_ws
            .as_ref()
            .is_some_and(|(p, _)| known_workspaces.iter().any(|w| w.eq_ignore_ascii_case(p)));

        let relevant = pid == my_pid
            || matches_known
            || is_known_dev_runtime(&proc_name)
            || (is_common_dev_port(port) && port < 49152);

        if !relevant {
            continue;
        }

        let (workspace_path, workspace_name) = match matched_ws {
            Some((p, n)) => (Some(p), Some(n)),
            None => (None, None),
        };

        entries.push(DevPortEntry {
            port,
            pid,
            process_name: proc_name.clone(),
            bind_addr,
            workspace_path,
            workspace_name,
            memory_bytes: mem,
            url: format!("http://127.0.0.1:{port}"),
            protected: pid == my_pid || is_protected_process_name(&proc_name),
        });
    }

    entries.sort_by_key(|e| (e.protected, e.port));
    entries
}

pub fn sample_hardware_snapshot(sys: &mut sysinfo::System) -> DevHardwareSnapshot {
    sys.refresh_cpu_usage();
    sys.refresh_memory();
    sys.refresh_processes(sysinfo::ProcessesToUpdate::All, true);

    let cpu_percent = sys.global_cpu_usage();
    let memory_used_bytes = sys.used_memory();
    let memory_total_bytes = sys.total_memory();
    let my_pid = std::process::id();

    let mut procs: Vec<DevProcessMetric> = sys
        .processes()
        .iter()
        .filter_map(|(pid, p)| {
            let pid_u32 = pid.as_u32();
            if pid_u32 <= 4 {
                return None;
            }
            let name = p.name().to_string_lossy().to_string();
            if name.trim().is_empty() || name.eq_ignore_ascii_case("System Idle Process") {
                return None;
            }
            let mem = p.memory();
            let cpu = p.cpu_usage();
            if mem < 20 * 1024 * 1024 && cpu < 1.0 {
                return None;
            }
            Some(DevProcessMetric {
                pid: pid_u32,
                name: name.clone(),
                cpu_percent: cpu,
                memory_bytes: mem,
                killable: pid_u32 != my_pid && !is_protected_process_name(&name),
            })
        })
        .collect();

    procs.sort_by(|a, b| {
        b.memory_bytes
            .cmp(&a.memory_bytes)
            .then_with(|| b.cpu_percent.total_cmp(&a.cpu_percent))
    });
    procs.truncate(6);

    DevHardwareSnapshot {
        cpu_percent,
        memory_used_bytes,
        memory_total_bytes,
        gpu_percent: None,
        top_processes: procs,
    }
}

pub fn discover_project_scripts(workspace_path: &str) -> Vec<DevProjectScript> {
    let root = Path::new(workspace_path.trim());
    if !root.is_dir() {
        return Vec::new();
    }

    let mut scripts: Vec<DevProjectScript> = Vec::new();

    // 1. package.json
    let pkg_path = root.join("package.json");
    if let Ok(raw) = fs::read_to_string(&pkg_path) {
        if let Ok(val) = serde_json::from_str::<Value>(&raw) {
            if let Some(obj) = val.get("scripts").and_then(|s| s.as_object()) {
                let runner = if root.join("bun.lock").is_file() || root.join("bun.lockb").is_file()
                {
                    "bun run"
                } else if root.join("pnpm-lock.yaml").is_file() {
                    "pnpm run"
                } else if root.join("yarn.lock").is_file() {
                    "yarn"
                } else {
                    "npm run"
                };

                let mut keys: Vec<String> = obj.keys().cloned().collect();
                keys.sort_by_key(|k| {
                    let priority = match k.as_str() {
                        "dev" => 0,
                        "start" => 1,
                        "test" => 2,
                        "build" => 3,
                        "lint" => 4,
                        "typecheck" | "check" => 5,
                        _ => 10,
                    };
                    (priority, k.clone())
                });
                for key in keys.into_iter().take(12) {
                    if key.chars().any(|c| c.is_control() || matches!(c, '&' | '|' | ';' | '`')) {
                        continue;
                    }
                    scripts.push(DevProjectScript {
                        id: format!("pkg:{key}"),
                        label: key.clone(),
                        command: format!("{runner} {key}"),
                        source: "package.json".to_string(),
                    });
                }
            }
        }
    }

    // 2. Cargo.toml
    if root.join("Cargo.toml").is_file() {
        for (id, label, cmd) in [
            ("cargo:check", "cargo check", "cargo check"),
            ("cargo:test", "cargo test", "cargo test"),
            ("cargo:build", "cargo build", "cargo build"),
        ] {
            scripts.push(DevProjectScript {
                id: id.to_string(),
                label: label.to_string(),
                command: cmd.to_string(),
                source: "Cargo.toml".to_string(),
            });
        }
    }

    // 3. justfile / Makefile
    for (file_name, runner, prefix) in [
        ("justfile", "just", "just"),
        ("Makefile", "make", "make"),
    ] {
        let p = root.join(file_name);
        if let Ok(raw) = fs::read_to_string(&p) {
            let mut count = 0usize;
            for line in raw.lines() {
                if count >= 6 {
                    break;
                }
                let trimmed = line.trim_end();
                if trimmed.is_empty()
                    || trimmed.starts_with('#')
                    || trimmed.starts_with('\t')
                    || trimmed.starts_with(' ')
                    || trimmed.starts_with('.')
                {
                    continue;
                }
                let Some((target_part, _rest)) = trimmed.split_once(':') else {
                    continue;
                };
                let target = target_part
                    .split_whitespace()
                    .next()
                    .unwrap_or("")
                    .trim();
                if target.is_empty()
                    || target.contains('=')
                    || !target
                        .chars()
                        .all(|c| c.is_ascii_alphanumeric() || matches!(c, '-' | '_' | '.'))
                {
                    continue;
                }
                scripts.push(DevProjectScript {
                    id: format!("{prefix}:{target}"),
                    label: format!("{prefix} {target}"),
                    command: format!("{runner} {target}"),
                    source: file_name.to_string(),
                });
                count += 1;
            }
        }
    }

    // 4. pyproject.toml
    if root.join("pyproject.toml").is_file() {
        scripts.push(DevProjectScript {
            id: "py:pytest".to_string(),
            label: "pytest".to_string(),
            command: "pytest".to_string(),
            source: "pyproject.toml".to_string(),
        });
    }

    scripts
}

pub fn kill_dev_process(pid: u32) -> Result<(), String> {
    if pid <= 4 || pid == std::process::id() {
        return Err("Cannot terminate protected system or NOVA process".to_string());
    }
    let mut sys = sysinfo::System::new();
    sys.refresh_processes(sysinfo::ProcessesToUpdate::Some(&[sysinfo::Pid::from_u32(pid)]), true);
    if let Some(p) = sys.process(sysinfo::Pid::from_u32(pid)) {
        let name = p.name().to_string_lossy().to_string();
        if is_protected_process_name(&name) {
            return Err(format!("Refused terminating protected process: {name}"));
        }
    }
    kill_owned_child_tree(pid)
}

pub fn start_dev_script(
    tasks_map: &Arc<Mutex<HashMap<String, Arc<Mutex<DevTaskLive>>>>>,
    events_tx: &broadcast::Sender<Value>,
    workspace_path: &str,
    script_id: &str,
) -> Result<DevManagedTask, String> {
    let dir = Path::new(workspace_path.trim());
    if !dir.is_dir() {
        return Err("Workspace directory does not exist".to_string());
    }

    let scripts = discover_project_scripts(workspace_path);
    let Some(script) = scripts.into_iter().find(|s| s.id == script_id) else {
        return Err("Requested project script was not found".to_string());
    };

    let task_id = uuid::Uuid::new_v4().to_string();
    let started_at = chrono::Utc::now().to_rfc3339();

    let mut cmd = if cfg!(windows) {
        let mut c = silent_std_command("cmd.exe");
        c.args(["/C", &script.command]);
        c
    } else {
        let mut c = silent_std_command("sh");
        c.args(["-c", &script.command]);
        c
    };

    cmd.current_dir(dir)
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped());

    let mut child = cmd
        .spawn()
        .map_err(|e| format!("Failed starting script '{}': {e}", script.command))?;
    let pid = child.id();

    let stdout = child.stdout.take();
    let stderr = child.stderr.take();

    let live = Arc::new(Mutex::new(DevTaskLive {
        info: DevManagedTask {
            id: task_id.clone(),
            workspace_path: workspace_path.to_string(),
            label: script.label.clone(),
            command: script.command.clone(),
            status: "running".to_string(),
            pid: Some(pid),
            exit_code: None,
            started_at,
            finished_at: None,
            error_detected: false,
            log_count: 0,
            tail_lines: Vec::new(),
        },
        logs: VecDeque::with_capacity(MAX_TASK_LOG_LINES),
        started_instant: std::time::Instant::now(),
    }));

    {
        let mut map = tasks_map.lock().unwrap();
        // Retain at most 12 finished tasks to keep memory tidy.
        if map.len() > 16 {
            let stale_keys: Vec<String> = map
                .iter()
                .filter_map(|(k, v)| {
                    let g = v.lock().unwrap();
                    if g.info.status != "running" {
                        Some(k.clone())
                    } else {
                        None
                    }
                })
                .take(4)
                .collect();
            for k in stale_keys {
                map.remove(&k);
            }
        }
        map.insert(task_id.clone(), live.clone());
    }

    let summary = live.lock().unwrap().to_summary();

    let push_line = |target: &Arc<Mutex<DevTaskLive>>, line: String| {
        let mut g = target.lock().unwrap();
        if is_error_log_line(&line) {
            g.info.error_detected = true;
        }
        if g.logs.len() >= MAX_TASK_LOG_LINES {
            g.logs.pop_front();
        }
        g.logs.push_back(line);
    };

    if let Some(out) = stdout {
        let target = live.clone();
        std::thread::spawn(move || {
            let reader = BufReader::new(out);
            for line in reader.lines().map_while(Result::ok) {
                push_line(&target, line);
            }
        });
    }

    if let Some(err) = stderr {
        let target = live.clone();
        std::thread::spawn(move || {
            let reader = BufReader::new(err);
            for line in reader.lines().map_while(Result::ok) {
                push_line(&target, line);
            }
        });
    }

    let wait_live = live.clone();
    let wait_tx = events_tx.clone();
    let ws_label = Path::new(workspace_path)
        .file_name()
        .map(|n| n.to_string_lossy().to_string())
        .unwrap_or_else(|| workspace_path.to_string());
    let script_label = script.label;
    let ws_path_owned = workspace_path.to_string();

    std::thread::spawn(move || {
        let exit_code = child
            .wait()
            .ok()
            .and_then(|s| s.code())
            .unwrap_or(-1);
        let finished_at = chrono::Utc::now().to_rfc3339();
        let (elapsed_ms, err_detected, excerpt) = {
            let mut g = wait_live.lock().unwrap();
            g.info.exit_code = Some(exit_code);
            g.info.finished_at = Some(finished_at);
            g.info.status = if exit_code == 0 {
                "exited_ok".to_string()
            } else {
                "exited_err".to_string()
            };
            let elapsed = g.started_instant.elapsed().as_millis() as u64;
            let err_lines: Vec<String> = g
                .logs
                .iter()
                .rev()
                .take(12)
                .cloned()
                .collect::<Vec<_>>()
                .into_iter()
                .rev()
                .collect();
            (elapsed, g.info.error_detected, err_lines.join("\n"))
        };

        if exit_code != 0 || elapsed_ms >= 4_000 {
            let tone = if exit_code == 0 { "ok" } else { "error" };
            let title = if exit_code == 0 {
                format!("{ws_label}: `{script_label}` finished")
            } else {
                format!("{ws_label}: `{script_label}` failed (exit {exit_code})")
            };
            let summary_txt = if exit_code == 0 {
                format!("Completed in {:.1}s", (elapsed_ms as f64) / 1000.0)
            } else if err_detected {
                "Error detected in output — ready to inspect or send to Agent.".to_string()
            } else {
                format!("Exited with status {exit_code}.")
            };
            let action_prompt = if exit_code != 0 {
                Some(format!(
                    "The dev script `{script_label}` in `{ws_path_owned}` failed (exit {exit_code}). Diagnose and fix the root cause from this log excerpt:\n\n```\n{excerpt}\n```"
                ))
            } else {
                None
            };
            let _ = wait_tx.send(json!({
                "type": "dev_event",
                "event": {
                    "id": format!("dev-task-{task_id}"),
                    "tone": tone,
                    "title": title,
                    "summary": summary_txt,
                    "workspacePath": ws_path_owned,
                    "actionLabel": if exit_code != 0 { Some("Fix in Agent") } else { None },
                    "actionPrompt": action_prompt,
                    "timestampMs": chrono::Utc::now().timestamp_millis(),
                }
            }));
        }
    });

    Ok(summary)
}

pub fn stop_dev_script(
    tasks_map: &Arc<Mutex<HashMap<String, Arc<Mutex<DevTaskLive>>>>>,
    task_id: &str,
) -> Result<(), String> {
    let pid = {
        let map = tasks_map.lock().unwrap();
        let Some(entry) = map.get(task_id) else {
            return Err("Task not found".to_string());
        };
        let g = entry.lock().unwrap();
        g.info.pid.ok_or_else(|| "Task has no active PID".to_string())?
    };
    kill_dev_process(pid)
}

pub fn list_dev_tasks(
    tasks_map: &Arc<Mutex<HashMap<String, Arc<Mutex<DevTaskLive>>>>>,
    workspace_path: Option<&str>,
) -> Vec<DevManagedTask> {
    let map = tasks_map.lock().unwrap();
    let mut list: Vec<DevManagedTask> = map
        .values()
        .filter_map(|v| {
            let g = v.lock().unwrap();
            if let Some(ws) = workspace_path {
                if !ws.trim().is_empty() && !g.info.workspace_path.eq_ignore_ascii_case(ws.trim()) {
                    return None;
                }
            }
            Some(g.to_summary())
        })
        .collect();
    list.sort_by(|a, b| {
        let a_run = a.status == "running";
        let b_run = b.status == "running";
        b_run
            .cmp(&a_run)
            .then_with(|| b.started_at.cmp(&a.started_at))
    });
    list
}

pub fn get_dev_task_logs(
    tasks_map: &Arc<Mutex<HashMap<String, Arc<Mutex<DevTaskLive>>>>>,
    task_id: &str,
) -> Result<DevManagedTask, String> {
    let entry = {
        let map = tasks_map.lock().unwrap();
        map.get(task_id).cloned()
    }
    .ok_or_else(|| "Task not found".to_string())?;
    let summary = entry.lock().unwrap().to_summary();
    Ok(summary)
}

static DOCKER_UNAVAILABLE_UNTIL: Mutex<Option<std::time::Instant>> = Mutex::new(None);

pub fn scan_docker_containers() -> DevDockerOverview {
    if let Some(until) = *DOCKER_UNAVAILABLE_UNTIL.lock().unwrap() {
        if std::time::Instant::now() < until {
            return DevDockerOverview::default();
        }
    }

    let mark_unavailable = || {
        *DOCKER_UNAVAILABLE_UNTIL.lock().unwrap() =
            Some(std::time::Instant::now() + std::time::Duration::from_secs(15));
    };

    let Ok(mut child) = silent_std_command("docker")
        .args(["ps", "-a", "--format", "{{json .}}"])
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .spawn()
    else {
        mark_unavailable();
        return DevDockerOverview::default();
    };

    let stdout_handle = child.stdout.take().map(|out| {
        std::thread::spawn(move || {
            use std::io::Read;
            let mut buf = Vec::new();
            let mut reader = std::io::BufReader::new(out);
            let _ = reader.read_to_end(&mut buf);
            buf
        })
    });

    let started = std::time::Instant::now();
    let exit_ok = loop {
        match child.try_wait() {
            Ok(Some(status)) => break status.success(),
            Ok(None) => {
                if started.elapsed() >= std::time::Duration::from_millis(700) {
                    let _ = child.kill();
                    let _ = child.wait();
                    break false;
                }
                std::thread::sleep(std::time::Duration::from_millis(25));
            }
            Err(_) => {
                let _ = child.kill();
                let _ = child.wait();
                break false;
            }
        }
    };

    if !exit_ok {
        mark_unavailable();
        return DevDockerOverview::default();
    }

    *DOCKER_UNAVAILABLE_UNTIL.lock().unwrap() = None;
    let raw_bytes = stdout_handle
        .and_then(|h| h.join().ok())
        .unwrap_or_default();
    let stdout = String::from_utf8_lossy(&raw_bytes);
    let mut containers = Vec::new();
    for line in stdout.lines() {
        let trimmed = line.trim();
        if trimmed.is_empty() {
            continue;
        }
        if let Ok(v) = serde_json::from_str::<Value>(trimmed) {
            let id = v.get("ID").and_then(|x| x.as_str()).unwrap_or_default().to_string();
            let name = v.get("Names").and_then(|x| x.as_str()).unwrap_or_default().to_string();
            let image = v.get("Image").and_then(|x| x.as_str()).unwrap_or_default().to_string();
            let state = v.get("State").and_then(|x| x.as_str()).unwrap_or_default().to_string();
            let status = v.get("Status").and_then(|x| x.as_str()).unwrap_or_default().to_string();
            let ports = v.get("Ports").and_then(|x| x.as_str()).unwrap_or_default().to_string();
            if !id.is_empty() {
                containers.push(DevDockerContainer {
                    id,
                    name,
                    image,
                    state,
                    status,
                    ports,
                });
            }
        }
    }
    DevDockerOverview {
        available: true,
        containers,
    }
}

pub fn validate_docker_container_id(container_id: &str) -> Result<&str, String> {
    let trimmed = container_id.trim();
    if trimmed.is_empty()
        || trimmed.len() > 128
        || !trimmed
            .chars()
            .all(|c| c.is_ascii_alphanumeric() || matches!(c, '_' | '.' | '-'))
    {
        return Err("Invalid Docker container ID".to_string());
    }
    Ok(trimmed)
}

pub fn run_docker_action(container_id: &str, action: &str) -> Result<String, String> {
    let cid = validate_docker_container_id(container_id)?;
    let args: Vec<&str> = match action.trim() {
        "start" => vec!["start", cid],
        "stop" => vec!["stop", cid],
        "restart" => vec!["restart", cid],
        "logs" => vec!["logs", "--tail", "80", cid],
        other => return Err(format!("Unsupported Docker action: {other}")),
    };
    let out = silent_std_command("docker")
        .args(&args)
        .output()
        .map_err(|e| format!("Docker CLI failed: {e}"))?;
    if !out.status.success() {
        let err = String::from_utf8_lossy(&out.stderr).trim().to_string();
        return Err(if err.is_empty() {
            "Docker command failed".to_string()
        } else {
            err
        });
    }
    let stdout = String::from_utf8_lossy(&out.stdout).to_string();
    let stderr = String::from_utf8_lossy(&out.stderr).to_string();
    Ok(if stdout.trim().is_empty() {
        stderr
    } else {
        stdout
    })
}

#[derive(Debug, Default, PartialEq, Eq)]
pub struct GitParsedStatus {
    pub branch: Option<String>,
    pub ahead: u32,
    pub behind: u32,
    pub staged: u32,
    pub unstaged: u32,
    pub untracked: u32,
    pub files: Vec<(String, String)>,
}

pub fn parse_git_porcelain_v2(output: &str) -> GitParsedStatus {
    let mut res = GitParsedStatus::default();
    for line in output.lines() {
        if let Some(rest) = line.strip_prefix("# branch.head ") {
            let b = rest.trim();
            if b != "(detached)" && !b.is_empty() {
                res.branch = Some(b.to_string());
            } else if b == "(detached)" {
                res.branch = Some("HEAD (detached)".to_string());
            }
        } else if let Some(rest) = line.strip_prefix("# branch.ab ") {
            for tok in rest.split_whitespace() {
                if let Some(a) = tok.strip_prefix('+') {
                    res.ahead = a.parse().unwrap_or(0);
                } else if let Some(b) = tok.strip_prefix('-') {
                    res.behind = b.parse().unwrap_or(0);
                }
            }
        } else if let Some(rest) = line.strip_prefix("? ") {
            res.untracked += 1;
            if res.files.len() < 40 {
                res.files.push((rest.trim().to_string(), "??".to_string()));
            }
        } else if line.starts_with("1 ") || line.starts_with("2 ") {
            let cols: Vec<&str> = line.splitn(9, ' ').collect();
            if cols.len() >= 9 {
                let xy = cols[1];
                let mut chars = xy.chars();
                let x = chars.next().unwrap_or('.');
                let y = chars.next().unwrap_or('.');
                if x != '.' {
                    res.staged += 1;
                }
                if y != '.' {
                    res.unstaged += 1;
                }
                if res.files.len() < 40 {
                    let path = cols.last().unwrap_or(&"").trim().to_string();
                    res.files.push((path, xy.to_string()));
                }
            }
        } else if line.starts_with("u ") {
            res.unstaged += 1;
            if let Some(path) = line.split_whitespace().last() {
                if res.files.len() < 40 {
                    res.files.push((path.to_string(), "UU".to_string()));
                }
            }
        }
    }
    res
}

pub fn parse_git_worktree_list(output: &str, main_root: &str) -> Vec<DevGitWorktree> {
    let mut out = Vec::new();
    let norm = |s: &str| {
        s.trim()
            .replace('\\', "/")
            .trim_end_matches('/')
            .to_ascii_lowercase()
    };
    let main_norm = norm(main_root);

    for block in output.split("\n\n") {
        let trimmed = block.trim();
        if trimmed.is_empty() {
            continue;
        }
        let mut wt_path = String::new();
        let mut head: Option<String> = None;
        let mut branch: Option<String> = None;
        let mut prunable = false;

        for line in trimmed.lines() {
            if let Some(p) = line.strip_prefix("worktree ") {
                wt_path = p.trim().to_string();
            } else if let Some(h) = line.strip_prefix("HEAD ") {
                head = Some(h.trim().chars().take(8).collect());
            } else if let Some(b) = line.strip_prefix("branch ") {
                let raw_b = b.trim();
                branch = Some(
                    raw_b
                        .strip_prefix("refs/heads/")
                        .unwrap_or(raw_b)
                        .to_string(),
                );
            } else if line.starts_with("prunable") {
                prunable = true;
            }
        }

        if wt_path.is_empty() {
            continue;
        }
        let is_main = out.is_empty() || norm(&wt_path) == main_norm;
        let is_nova = is_nova_worktree_path(&wt_path);
        out.push(DevGitWorktree {
            path: wt_path,
            branch,
            head,
            is_main,
            is_nova,
            prunable,
        });
    }

    out
}

pub fn inspect_git_workspaces(paths: &[String]) -> Vec<DevGitRepoStatus> {
    let mut seen: HashSet<String> = HashSet::new();
    let mut out = Vec::new();

    for raw in paths {
        let trimmed = raw.trim();
        if trimmed.is_empty() {
            continue;
        }
        let key = trimmed.replace('\\', "/").to_ascii_lowercase();
        if !seen.insert(key) {
            continue;
        }
        let dir = Path::new(trimmed);
        if !dir.is_dir() {
            continue;
        }
        let name = dir
            .file_name()
            .map(|n| n.to_string_lossy().to_string())
            .unwrap_or_else(|| trimmed.to_string());

        let status_out = silent_std_command("git")
            .current_dir(dir)
            .args(["status", "--porcelain=v2", "--branch"])
            .output();

        let Ok(st) = status_out else {
            out.push(DevGitRepoStatus {
                workspace_path: trimmed.to_string(),
                workspace_name: name,
                is_git_repo: false,
                branch: None,
                ahead: 0,
                behind: 0,
                staged: 0,
                unstaged: 0,
                untracked: 0,
                files: Vec::new(),
                worktrees: Vec::new(),
            });
            continue;
        };

        if !st.status.success() {
            out.push(DevGitRepoStatus {
                workspace_path: trimmed.to_string(),
                workspace_name: name,
                is_git_repo: false,
                branch: None,
                ahead: 0,
                behind: 0,
                staged: 0,
                unstaged: 0,
                untracked: 0,
                files: Vec::new(),
                worktrees: Vec::new(),
            });
            continue;
        }

        let parsed = parse_git_porcelain_v2(&String::from_utf8_lossy(&st.stdout));
        let wt_out = silent_std_command("git")
            .current_dir(dir)
            .args(["worktree", "list", "--porcelain"])
            .output()
            .ok()
            .filter(|o| o.status.success())
            .map(|o| parse_git_worktree_list(&String::from_utf8_lossy(&o.stdout), trimmed))
            .unwrap_or_default();

        out.push(DevGitRepoStatus {
            workspace_path: trimmed.to_string(),
            workspace_name: name,
            is_git_repo: true,
            branch: parsed.branch,
            ahead: parsed.ahead,
            behind: parsed.behind,
            staged: parsed.staged,
            unstaged: parsed.unstaged,
            untracked: parsed.untracked,
            files: parsed
                .files
                .into_iter()
                .map(|(path, status)| DevGitChangedFile { path, status })
                .collect(),
            worktrees: wt_out,
        });
    }

    out
}

pub fn read_git_workspace_diff(
    workspace_path: &str,
    file_path: Option<&str>,
) -> Result<String, String> {
    let dir = Path::new(workspace_path.trim());
    if !dir.is_dir() {
        return Err("Workspace directory does not exist".to_string());
    }
    let mut args = vec!["diff", "HEAD"];
    if let Some(fp) = file_path.map(str::trim).filter(|s| !s.is_empty()) {
        args.push("--");
        args.push(fp);
    }
    let out = silent_std_command("git")
        .current_dir(dir)
        .args(&args)
        .output()
        .map_err(|e| format!("git diff failed: {e}"))?;
    let mut text = String::from_utf8_lossy(&out.stdout).to_string();
    if text.trim().is_empty() {
        // Fallback when HEAD doesn't exist yet
        let unstaged = silent_std_command("git")
            .current_dir(dir)
            .args(["diff"])
            .output()
            .ok()
            .map(|o| String::from_utf8_lossy(&o.stdout).to_string())
            .unwrap_or_default();
        text = unstaged;
    }
    const MAX_DIFF_CHARS: usize = 60_000;
    if text.chars().count() > MAX_DIFF_CHARS {
        text = text.chars().take(MAX_DIFF_CHARS).collect();
        text.push_str("\n… (diff truncated)");
    }
    Ok(text)
}

pub fn fetch_git_workspace(workspace_path: &str) -> Result<String, String> {
    let dir = Path::new(workspace_path.trim());
    if !dir.is_dir() {
        return Err("Workspace directory does not exist".to_string());
    }
    let out = silent_std_command("git")
        .current_dir(dir)
        .args(["fetch", "--prune"])
        .output()
        .map_err(|e| format!("git fetch failed: {e}"))?;
    if !out.status.success() {
        return Err(String::from_utf8_lossy(&out.stderr).trim().to_string());
    }
    Ok("Fetched origin cleanly".to_string())
}

pub fn prune_git_worktree(
    workspace_path: &str,
    worktree_path: Option<&str>,
) -> Result<String, String> {
    let dir = Path::new(workspace_path.trim());
    if !dir.is_dir() {
        return Err("Workspace directory does not exist".to_string());
    }
    if let Some(wt_raw) = worktree_path.map(str::trim).filter(|s| !s.is_empty()) {
        let main_canon = fs::canonicalize(dir).unwrap_or_else(|_| PathBuf::from(dir));
        let wt_buf = PathBuf::from(wt_raw);
        let wt_canon = fs::canonicalize(&wt_buf).unwrap_or_else(|_| wt_buf.clone());
        if wt_canon == main_canon {
            return Err("Refusing to remove the main repository worktree".to_string());
        }
        let out = silent_std_command("git")
            .current_dir(dir)
            .args(["worktree", "remove", "--force", wt_raw])
            .output()
            .map_err(|e| format!("git worktree remove failed: {e}"))?;
        if !out.status.success() {
            // If directory already gone, prune metadata cleanly.
            let _ = silent_std_command("git")
                .current_dir(dir)
                .args(["worktree", "prune"])
                .output();
            if wt_buf.exists() {
                return Err(String::from_utf8_lossy(&out.stderr).trim().to_string());
            }
        }
        return Ok("Removed worktree".to_string());
    }

    let out = silent_std_command("git")
        .current_dir(dir)
        .args(["worktree", "prune"])
        .output()
        .map_err(|e| format!("git worktree prune failed: {e}"))?;
    if !out.status.success() {
        return Err(String::from_utf8_lossy(&out.stderr).trim().to_string());
    }
    Ok("Pruned stale worktree metadata".to_string())
}

pub fn fetch_gh_overview(workspace_path: &str) -> DevGhOverview {
    let dir = Path::new(workspace_path.trim());
    if !dir.is_dir() {
        return DevGhOverview {
            error: Some("Select an active project workspace first.".to_string()),
            ..Default::default()
        };
    }

    let ver = silent_std_command("gh").arg("--version").output();
    if ver.map(|o| !o.status.success()).unwrap_or(true) {
        return DevGhOverview {
            gh_installed: false,
            gh_authenticated: false,
            error: Some("GitHub CLI (`gh`) not found in PATH.".to_string()),
            ..Default::default()
        };
    }

    let auth = silent_std_command("gh")
        .args(["auth", "status"])
        .output();
    let authed = auth.map(|o| o.status.success()).unwrap_or(false);
    if !authed {
        return DevGhOverview {
            gh_installed: true,
            gh_authenticated: false,
            error: Some("Run `gh auth login` once in terminal to enable PRs, CI, and Issues.".to_string()),
            ..Default::default()
        };
    }

    let repo_out = silent_std_command("gh")
        .current_dir(dir)
        .args(["repo", "view", "--json", "nameWithOwner,url"])
        .output();
    let (repo_name, repo_url) = match repo_out {
        Ok(o) if o.status.success() => {
            let v: Value = serde_json::from_slice(&o.stdout).unwrap_or(Value::Null);
            (
                v.get("nameWithOwner").and_then(|x| x.as_str()).map(String::from),
                v.get("url").and_then(|x| x.as_str()).map(String::from),
            )
        }
        Ok(o) => {
            let msg = String::from_utf8_lossy(&o.stderr).trim().to_string();
            return DevGhOverview {
                gh_installed: true,
                gh_authenticated: true,
                error: Some(if msg.is_empty() {
                    "Current workspace is not linked to a GitHub remote.".to_string()
                } else {
                    msg
                }),
                ..Default::default()
            };
        }
        Err(e) => {
            return DevGhOverview {
                gh_installed: true,
                gh_authenticated: true,
                error: Some(e.to_string()),
                ..Default::default()
            };
        }
    };

    // Fetch PRs, Actions Runs, and Issues concurrently on lightweight OS threads.
    let dir_pr = dir.to_path_buf();
    let pr_handle = std::thread::spawn(move || {
        let out = silent_std_command("gh")
            .current_dir(&dir_pr)
            .args([
                "pr",
                "list",
                "--limit",
                "12",
                "--json",
                "number,title,url,state,isDraft,headRefName,reviewDecision,updatedAt,statusCheckRollup",
            ])
            .output()
            .ok()?;
        if !out.status.success() {
            return None;
        }
        let arr: Vec<Value> = serde_json::from_slice(&out.stdout).ok()?;
        let prs = arr
            .into_iter()
            .filter_map(|v| {
                let rollup = v.get("statusCheckRollup").and_then(|x| x.as_array());
                let checks_state = if let Some(checks) = rollup {
                    if checks.is_empty() {
                        "none".to_string()
                    } else if checks.iter().any(|c| {
                        let concl = c
                            .get("conclusion")
                            .and_then(|x| x.as_str())
                            .unwrap_or_default();
                        let state = c.get("state").and_then(|x| x.as_str()).unwrap_or_default();
                        matches!(concl, "FAILURE" | "TIMED_OUT" | "CANCELLED")
                            || matches!(state, "FAILURE" | "ERROR")
                    }) {
                        "fail".to_string()
                    } else if checks.iter().any(|c| {
                        let status = c.get("status").and_then(|x| x.as_str()).unwrap_or_default();
                        let state = c.get("state").and_then(|x| x.as_str()).unwrap_or_default();
                        matches!(status, "IN_PROGRESS" | "QUEUED" | "PENDING")
                            || state == "PENDING"
                    }) {
                        "pending".to_string()
                    } else {
                        "pass".to_string()
                    }
                } else {
                    "none".to_string()
                };

                Some(DevGhPr {
                    number: v.get("number")?.as_u64()?,
                    title: v.get("title")?.as_str()?.to_string(),
                    url: v.get("url")?.as_str()?.to_string(),
                    state: v.get("state").and_then(|x| x.as_str()).unwrap_or("OPEN").to_string(),
                    is_draft: v.get("isDraft").and_then(|x| x.as_bool()).unwrap_or(false),
                    head_ref: v
                        .get("headRefName")
                        .and_then(|x| x.as_str())
                        .unwrap_or_default()
                        .to_string(),
                    review_decision: v
                        .get("reviewDecision")
                        .and_then(|x| x.as_str())
                        .filter(|s| !s.is_empty())
                        .map(String::from),
                    checks_state,
                    updated_at: v
                        .get("updatedAt")
                        .and_then(|x| x.as_str())
                        .map(String::from),
                })
            })
            .collect::<Vec<_>>();
        Some(prs)
    });

    let dir_runs = dir.to_path_buf();
    let run_handle = std::thread::spawn(move || {
        let out = silent_std_command("gh")
            .current_dir(&dir_runs)
            .args([
                "run",
                "list",
                "--limit",
                "12",
                "--json",
                "databaseId,name,displayTitle,status,conclusion,headBranch,url,createdAt",
            ])
            .output()
            .ok()?;
        if !out.status.success() {
            return None;
        }
        let arr: Vec<Value> = serde_json::from_slice(&out.stdout).ok()?;
        let runs = arr
            .into_iter()
            .filter_map(|v| {
                Some(DevGhRun {
                    id: v.get("databaseId")?.as_u64()?,
                    name: v.get("name").and_then(|x| x.as_str()).unwrap_or("Workflow").to_string(),
                    display_title: v
                        .get("displayTitle")
                        .and_then(|x| x.as_str())
                        .unwrap_or_default()
                        .to_string(),
                    status: v.get("status").and_then(|x| x.as_str()).unwrap_or_default().to_string(),
                    conclusion: v
                        .get("conclusion")
                        .and_then(|x| x.as_str())
                        .filter(|s| !s.is_empty())
                        .map(String::from),
                    branch: v
                        .get("headBranch")
                        .and_then(|x| x.as_str())
                        .unwrap_or_default()
                        .to_string(),
                    url: v.get("url")?.as_str()?.to_string(),
                    created_at: v.get("createdAt").and_then(|x| x.as_str()).map(String::from),
                })
            })
            .collect::<Vec<_>>();
        Some(runs)
    });

    let dir_issues = dir.to_path_buf();
    let issue_handle = std::thread::spawn(move || {
        let out = silent_std_command("gh")
            .current_dir(&dir_issues)
            .args([
                "issue",
                "list",
                "--limit",
                "15",
                "--json",
                "number,title,url,labels,assignees,updatedAt,body",
            ])
            .output()
            .ok()?;
        if !out.status.success() {
            return None;
        }
        let arr: Vec<Value> = serde_json::from_slice(&out.stdout).ok()?;
        let issues = arr
            .into_iter()
            .filter_map(|v| {
                let labels = v
                    .get("labels")
                    .and_then(|x| x.as_array())
                    .map(|arr| {
                        arr.iter()
                            .filter_map(|l| l.get("name").and_then(|n| n.as_str()).map(String::from))
                            .collect()
                    })
                    .unwrap_or_default();
                let assignees = v
                    .get("assignees")
                    .and_then(|x| x.as_array())
                    .map(|arr| {
                        arr.iter()
                            .filter_map(|a| a.get("login").and_then(|n| n.as_str()).map(String::from))
                            .collect()
                    })
                    .unwrap_or_default();
                let body = v
                    .get("body")
                    .and_then(|x| x.as_str())
                    .map(|s| s.chars().take(4000).collect());

                Some(DevGhIssue {
                    number: v.get("number")?.as_u64()?,
                    title: v.get("title")?.as_str()?.to_string(),
                    url: v.get("url")?.as_str()?.to_string(),
                    labels,
                    assignees,
                    updated_at: v.get("updatedAt").and_then(|x| x.as_str()).map(String::from),
                    body,
                })
            })
            .collect::<Vec<_>>();
        Some(issues)
    });

    DevGhOverview {
        gh_installed: true,
        gh_authenticated: true,
        repo_name,
        repo_url,
        error: None,
        prs: pr_handle.join().ok().flatten().unwrap_or_default(),
        runs: run_handle.join().ok().flatten().unwrap_or_default(),
        issues: issue_handle.join().ok().flatten().unwrap_or_default(),
    }
}

pub fn fetch_gh_failed_run_log(workspace_path: &str, run_id: u64) -> Result<String, String> {
    let dir = Path::new(workspace_path.trim());
    if !dir.is_dir() {
        return Err("Workspace directory does not exist".to_string());
    }
    let out = silent_std_command("gh")
        .current_dir(dir)
        .args(["run", "view", &run_id.to_string(), "--log-failed"])
        .output()
        .map_err(|e| format!("gh run view failed: {e}"))?;
    let raw = if out.status.success() {
        String::from_utf8_lossy(&out.stdout).to_string()
    } else {
        let stderr = String::from_utf8_lossy(&out.stderr).trim().to_string();
        if stderr.is_empty() {
            return Err("Failed fetching GitHub Actions log".to_string());
        }
        stderr
    };
    const MAX_CHARS: usize = 12_000;
    let count = raw.chars().count();
    if count <= MAX_CHARS {
        Ok(raw)
    } else {
        let tail: String = raw.chars().skip(count - MAX_CHARS).collect();
        Ok(format!("… (trimmed to last {MAX_CHARS} chars)\n{tail}"))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_netstat_listening_tcp_ports_cleanly() {
        let sample = "\
  Proto  Local Address          Foreign Address        State           PID
  TCP    0.0.0.0:135            0.0.0.0:0              LISTENING       1020
  TCP    127.0.0.1:5173         0.0.0.0:0              LISTENING       4420
  TCP    127.0.0.1:5173         127.0.0.1:55210        ESTABLISHED     4420
  TCP    [::1]:47920            [::]:0                 LISTENING       8112
  TCP    0.0.0.0:8080           0.0.0.0:0              LISTENING       4
";
        let parsed = parse_netstat_listening_ports(sample);
        assert_eq!(parsed.len(), 3);
        assert_eq!(parsed[0], (135, 1020, "0.0.0.0".to_string()));
        assert_eq!(parsed[1], (5173, 4420, "127.0.0.1".to_string()));
        assert_eq!(parsed[2], (47920, 8112, "[::1]".to_string()));
    }

    #[test]
    fn parses_git_porcelain_v2_and_worktree_list() {
        let status_sample = "\
# branch.oid 1234567890
# branch.head feat/nova-dev
# branch.upstream origin/feat/nova-dev
# branch.ab +2 -1
1 M. N... 100644 100644 100644 abc def src/App.tsx
1 .M N... 100644 100644 100644 abc def src/styles.css
? src/components/DevPanel.tsx
";
        let st = parse_git_porcelain_v2(status_sample);
        assert_eq!(st.branch.as_deref(), Some("feat/nova-dev"));
        assert_eq!(st.ahead, 2);
        assert_eq!(st.behind, 1);
        assert_eq!(st.staged, 1);
        assert_eq!(st.unstaged, 1);
        assert_eq!(st.untracked, 1);
        assert_eq!(st.files.len(), 3);

        let wt_sample = "\
worktree C:/repos/NOVA
HEAD abcdef123456
branch refs/heads/main

worktree C:/Users/dev/AppData/Local/NOVA/worktrees/NOVA/wt-1234
HEAD 9876543210ab
branch refs/heads/nova/wt-1234
prunable gitdir file points to non-existent location
";
        let wts = parse_git_worktree_list(wt_sample, r"C:\repos\NOVA");
        assert_eq!(wts.len(), 2);
        assert!(wts[0].is_main);
        assert!(!wts[1].is_main);
        assert_eq!(wts[1].branch.as_deref(), Some("nova/wt-1234"));
        assert!(wts[1].prunable);
    }

    #[test]
    fn discovers_scripts_and_validates_docker_ids() {
        let root = std::env::temp_dir().join(format!(
            "nova-dev-scripts-{}",
            uuid::Uuid::new_v4().simple()
        ));
        std::fs::create_dir_all(&root).unwrap();
        std::fs::write(
            root.join("package.json"),
            r#"{"scripts":{"dev":"vite","test":"node --test","build":"tsc && vite build"}}"#,
        )
        .unwrap();
        std::fs::write(root.join("pnpm-lock.yaml"), "lockfileVersion: '9.0'").unwrap();
        std::fs::write(root.join("Cargo.toml"), "[package]\nname='demo'").unwrap();

        let scripts = discover_project_scripts(root.to_string_lossy().as_ref());
        assert!(scripts.iter().any(|s| s.command == "pnpm run dev"));
        assert!(scripts.iter().any(|s| s.command == "cargo test"));

        assert!(validate_docker_container_id("my_app-db.1").is_ok());
        assert!(validate_docker_container_id("bad;rm -rf").is_err());

        let _ = std::fs::remove_dir_all(&root);
    }
}
