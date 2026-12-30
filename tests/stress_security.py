#!/usr/bin/env python3
"""NOVA Security, File-Permissions, Traversal, Injection & Secret-Leak Audit."""
import json
import os
import stat
import subprocess
import urllib.error
import urllib.parse
import urllib.request

DAEMON_URL = "http://127.0.0.1:47920"
NOVA_DATA = os.path.expanduser("~/.local/share/nova")
NOVA_CFG = os.path.expanduser("~/.config/nova")
TOK_FILE = os.path.join(NOVA_DATA, "ipc.token")


def http_req(path: str, token: str | None = None, method: str = "GET", body: bytes | None = None) -> tuple[int, str]:
    headers = {}
    if token is not None:
        headers["X-Nova-Token"] = token
    if body is not None:
        headers["Content-Type"] = "application/json"
    req = urllib.request.Request(DAEMON_URL + path, data=body, headers=headers, method=method)
    try:
        with urllib.request.urlopen(req, timeout=6) as resp:
            return resp.status, resp.read().decode("utf-8", errors="replace")
    except urllib.error.HTTPError as e:
        return e.code, e.read().decode("utf-8", errors="replace")


def qs_ipc(*args: str) -> str:
    res = subprocess.run(
        ["qs", "-c", "nova", "ipc", "call", "island", *args],
        capture_output=True,
        text=True,
        timeout=8,
    )
    return res.stdout.strip()


def check_permissions() -> None:
    targets = [
        os.path.join(NOVA_DATA, "ipc.token"),
        os.path.join(NOVA_DATA, "chat_secrets.json"),
        os.path.join(NOVA_DATA, "gemini_pool.json"),
        os.path.join(NOVA_CFG, "chat_secrets.json"),
        os.path.join(NOVA_CFG, "gemini_pool.json"),
    ]
    checked = 0
    for path in targets:
        if not os.path.exists(path):
            continue
        mode = stat.S_IMODE(os.stat(path).st_mode)
        assert (mode & 0o077) == 0, f"Insecure permissions {oct(mode)} on {path} (expected 0o600)"
        checked += 1
    print(f"  [1/4] Sensitive file permissions (0600 enforced on {checked} file(s)): OK")


def check_path_traversal() -> None:
    if not os.path.isfile(TOK_FILE):
        print("  [2/4] Path traversal skipped (no token)")
        return
    tok = open(TOK_FILE, encoding="utf-8").read().strip()
    pid_before = subprocess.check_output(
        ["systemctl", "--user", "show", "-p", "MainPID", "--value", "nova-daemon.service"],
        text=True,
    ).strip()

    probes = [
        "/api/workspace/files?dir=" + urllib.parse.quote("../../etc"),
        "/api/workspace/files?dir=" + urllib.parse.quote("/etc"),
        "/api/workspace/files?dir=" + urllib.parse.quote("../../../.ssh"),
    ]
    for path in probes:
        code, body = http_req(path, token=tok)
        assert "root:x:0:0:" not in body, f"Path traversal leaked /etc/passwd via {path}!"
        assert code in (200, 400, 403, 404), f"Unexpected HTTP {code} on {path}"

    for bad_path in ("../../etc/passwd", "/etc/shadow", "../../../.ssh/id_rsa"):
        for ep, key in (
            ("/api/system/wallpaper/set", "path"),
            ("/api/capture/file-attachment", "path"),
        ):
            code, body = http_req(ep, token=tok, method="POST", body=json.dumps({key: bad_path}).encode())
            assert "root:x:0:0:" not in body, f"Secret leaked via {ep} with {bad_path}"
            if code == 200:
                parsed = json.loads(body)
                assert parsed.get("ok") is False, f"{ep} accepted traversal path {bad_path}: {parsed}"

    pid_after = subprocess.check_output(
        ["systemctl", "--user", "show", "-p", "MainPID", "--value", "nova-daemon.service"],
        text=True,
    ).strip()
    assert pid_before == pid_after, f"nova-daemon PID changed during traversal probes: {pid_before} -> {pid_after}"
    print("  [2/4] Path traversal probes (all blocked / no leak): OK")


def check_command_injection() -> None:
    payloads = ["; id", "$(whoami)", "`id`", "| cat /etc/passwd", "&& uname -a"]
    for p in payloads:
        for action in (
            {"domain": "search", "action": "calc", "expression": p},
            {"domain": "search", "action": "query", "query": p},
            {"domain": "monitor", "action": "filter", "query": p},
            {"domain": "clip", "action": "list", "filter": "all", "query": p},
        ):
            out = qs_ipc("action", json.dumps(action))
            assert "uid=" not in out and "root:x:0:0:" not in out, f"Injection leaked via {action}: {out}"
    qs_ipc("action", json.dumps({"domain": "monitor", "action": "filter", "query": ""}))
    print("  [3/4] IPC command injection probes (zero execution): OK")


def _extract_secrets(obj, out: set[str]) -> None:
    if isinstance(obj, str):
        s = obj.strip()
        if len(s) >= 16 and not s.startswith("http") and " " not in s:
            out.add(s)
    elif isinstance(obj, dict):
        for k, v in obj.items():
            kl = str(k).lower()
            if any(tok in kl for tok in ("key", "secret", "token", "password")):
                _extract_secrets(v, out)
    elif isinstance(obj, list):
        for item in obj:
            _extract_secrets(item, out)


def check_secret_leaks() -> None:
    secrets: set[str] = set()
    if os.path.isfile(TOK_FILE):
        tok = open(TOK_FILE, encoding="utf-8").read().strip()
        if len(tok) >= 16:
            secrets.add(tok)
    for path in (
        os.path.join(NOVA_DATA, "chat_secrets.json"),
        os.path.join(NOVA_DATA, "gemini_pool.json"),
        os.path.join(NOVA_CFG, "chat_secrets.json"),
        os.path.join(NOVA_CFG, "gemini_pool.json"),
    ):
        if os.path.isfile(path):
            try:
                _extract_secrets(json.load(open(path, encoding="utf-8")), secrets)
            except Exception:
                pass

    # Gather public logs and debug snapshots
    surfaces: dict[str, str] = {}
    surfaces["qs-log"] = subprocess.run(
        ["qs", "log", "-c", "nova", "--no-color", "-t", "300"],
        capture_output=True,
        text=True,
    ).stdout
    surfaces["debug_lock_state"] = qs_ipc("debug_lock_state")
    surfaces["debug_health"] = qs_ipc("debug_health")
    surfaces["debug_island_state"] = qs_ipc("debug_island_state")
    log_dir = os.path.join(NOVA_DATA, "logs")
    if os.path.isdir(log_dir):
        for name in os.listdir(log_dir):
            if name.endswith((".log", ".jsonl")):
                with open(os.path.join(log_dir, name), encoding="utf-8", errors="replace") as f:
                    surfaces[f"log:{name}"] = f.read()
    if os.path.isfile(TOK_FILE):
        tok = open(TOK_FILE, encoding="utf-8").read().strip()
        for ep in ("/api/snapshot", "/api/chat/secrets/status"):
            _, body = http_req(ep, token=tok)
            surfaces[ep] = body

    leaks = []
    for sec in secrets:
        for name, text in surfaces.items():
            if sec in text:
                leaks.append((name, sec[:6] + "..."))
    assert not leaks, f"SECRET LEAK DETECTED: {leaks}"
    print(f"  [4/4] Secret & token leak audit ({len(secrets)} secret(s) scanned across {len(surfaces)} surface(s)): OK")


def main() -> int:
    print("=== NOVA Security & Permissions Audit ===")
    check_permissions()
    check_path_traversal()
    check_command_injection()
    check_secret_leaks()
    print("=== SECURITY AUDIT PASSED ===")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
