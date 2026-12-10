use super::*;

pub(super) const MAX_TASK_LOG_LINES: usize = 400;

pub type DevTaskMap = Arc<Mutex<HashMap<String, Arc<Mutex<DevTaskLive>>>>>;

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

pub(super) fn is_known_dev_runtime(proc_name: &str) -> bool {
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

pub(super) fn is_common_dev_port(port: u16) -> bool {
    matches!(
        port,
        1420 | 5432 | 6379 | 8080 | 8888 | 11434 | 27017 | 47920
    ) || (3000..=3999).contains(&port)
        || (4000..=4999).contains(&port)
        || (5000..=5999).contains(&port)
        || (8000..=8999).contains(&port)
        || (9000..=9999).contains(&port)
}

pub(super) fn match_workspace_for_process(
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
    tasks_map: &DevTaskMap,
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
    tasks_map: &DevTaskMap,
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
    tasks_map: &DevTaskMap,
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
    tasks_map: &DevTaskMap,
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
