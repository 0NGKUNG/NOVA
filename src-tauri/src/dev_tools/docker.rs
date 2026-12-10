use super::*;

pub(super) static DOCKER_UNAVAILABLE_UNTIL: Mutex<Option<std::time::Instant>> = Mutex::new(None);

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
