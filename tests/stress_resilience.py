#!/usr/bin/env python3
"""NOVA Resilience, Corruption, Clean-Install, TH/EN Layout, Concurrency & Focus Suite."""
import concurrent.futures
import json
import os
import re
import shutil
import subprocess
import tempfile
import time
import urllib.request

REPO_DIR = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
DAEMON_URL = "http://127.0.0.1:47920"
TOK_FILE = os.path.expanduser("~/.local/share/nova/ipc.token")


def qs_ipc(*args: str, timeout: float = 10.0) -> str:
    res = subprocess.run(
        ["qs", "-c", "nova", "ipc", "call", "island", *args],
        capture_output=True,
        text=True,
        timeout=timeout,
    )
    if res.returncode != 0:
        raise RuntimeError(f"qs ipc {args} failed: {res.stderr.strip()}")
    return res.stdout.strip()


def get_qs_pid() -> int:
    out = subprocess.check_output(["qs", "list", "-c", "nova"], text=True, stderr=subprocess.DEVNULL)
    m = re.search(r"Process ID:\s*(\d+)", out)
    if not m:
        raise RuntimeError("qs -c nova is not running")
    return int(m.group(1))


def run_qml_snippet(qml_code: str) -> str:
    fd, path = tempfile.mkstemp(suffix=".qml", prefix="nova-res-")
    os.close(fd)
    try:
        with open(path, "w", encoding="utf-8") as f:
            f.write(qml_code)
        env = os.environ.copy()
        env["QT_QPA_PLATFORM"] = "offscreen"
        res = subprocess.run(["qml6", path], capture_output=True, text=True, env=env, timeout=15)
        if res.returncode != 0:
            raise AssertionError(f"qml6 test failed (rc={res.returncode}):\n{res.stdout}\n{res.stderr}")
        return res.stdout + "\n" + res.stderr
    finally:
        os.unlink(path)


def check_1_config_corruption() -> None:
    cfg_js = os.path.join(REPO_DIR, "shell/config/ConfigLoader.js")
    qml = f'''import QtQuick
import "{cfg_js}" as CfgLoader

QtObject {{
    Component.onCompleted: {{
        const defs = {{ barHeight: 32, enableTopBar: false, persistentWorkspaces: 5, terminalBin: "kitty", volumeStep: 5 }};
        const cases = ["", "{{bad", "null", "[]", '{{"barHeight":"bad","unknownLegacyKey":123}}', '{{"persistentWorkspaces":-99}}'];
        let passed = 0;
        for (let i = 0; i < cases.length; i++) {{
            const r = CfgLoader.mergeConfig(defs, cases[i], "/tmp");
            if (!r || !r.values || typeof r.values.barHeight !== "number" || r.values.barHeight <= 0) {{
                console.error("FAIL case " + i + ": " + JSON.stringify(r));
                Qt.exit(1);
                return;
            }}
            passed += 1;
        }}
        console.log("CONFIG_CORRUPTION_OK=" + passed);
        Qt.exit(0);
    }}
}}
'''
    out = run_qml_snippet(qml)
    assert "CONFIG_CORRUPTION_OK=6" in out, out
    print("  [1/8] Corrupted config & legacy schema recovery (6 cases): OK")


def check_2_clean_install_idempotency() -> None:
    tmp = tempfile.mkdtemp(prefix="nova-clean-install-")
    try:
        subprocess.run(
            ["bash", os.path.join(REPO_DIR, "install.sh"), "--prefix", tmp, "--skip-build", "--skip-service", "--init-config"],
            check=True,
            capture_output=True,
        )
        cfg_path = os.path.join(tmp, ".config/nova/shell.json")
        assert os.path.isfile(cfg_path), "clean install did not create shell.json"
        marker = '{"customMarker": "keep-me", "barHeight": 36}\n'
        with open(cfg_path, "w", encoding="utf-8") as f:
            f.write(marker)
        # Re-run installer and verify existing user shell.json is NEVER overwritten
        subprocess.run(
            ["bash", os.path.join(REPO_DIR, "install.sh"), "--prefix", tmp, "--skip-build", "--skip-service", "--init-config"],
            check=True,
            capture_output=True,
        )
        with open(cfg_path, encoding="utf-8") as f:
            assert f.read() == marker, "install.sh overwrote existing user shell.json!"
    finally:
        shutil.rmtree(tmp, ignore_errors=True)
    print("  [2/8] Clean-install & idempotent config preservation: OK")


def check_3_thai_en_and_high_volume() -> None:
    long_th = "ทดสอบภาษาไทยยาวๆ " * 8 + "EN_LONG_TOKEN_" * 4
    created_id = None
    try:
        r1 = json.loads(qs_ipc("action", json.dumps({"domain": "search", "action": "query", "query": long_th})))
        assert r1.get("ok") is True, r1
        r2 = json.loads(qs_ipc("action", json.dumps({"domain": "monitor", "action": "filter", "query": long_th})))
        assert r2.get("ok") is True, r2
        qs_ipc("action", json.dumps({"domain": "monitor", "action": "filter", "query": ""}))
        ra = json.loads(qs_ipc("action", json.dumps({"domain": "calendar", "action": "add", "title": "__NOVA_TH__" + long_th[:40]})))
        assert ra.get("ok") is True, ra
        created_id = ra.get("state", {}).get("item", {}).get("id")
        assert created_id
    finally:
        if created_id:
            qs_ipc("action", json.dumps({"domain": "calendar", "action": "delete", "id": created_id}))

    ov_js = os.path.join(REPO_DIR, "shell/utils/OverviewLogic.js")
    qml = f'''import QtQuick
import "{ov_js}" as OverviewLogic

QtObject {{
    Component.onCompleted: {{
        const sizes = [0, 1, 200];
        for (let s = 0; s < sizes.length; s++) {{
            const n = sizes[s];
            const tls = [];
            for (let i = 0; i < n; i++) {{
                tls.push({{
                    address: "0x" + (i + 1).toString(16),
                    title: (i % 2 === 0 ? "หน้าต่างทดสอบที่ " : "Window ") + i,
                    className: "kitty",
                    workspace: {{ id: (i % 9) + 1 }},
                    at: [((i * 73) % 1200), ((i * 41) % 700)],
                    size: [480, 320]
                }});
            }}
            const model = OverviewLogic.buildFixedWorkspaces([], tls, 1, 9, "");
            if (!model || !Array.isArray(model.workspaces) || model.workspaces.length !== 9) {{
                console.error("FAIL overview size " + n);
                Qt.exit(1);
                return;
            }}
            if (model.totalWindows !== n) {{
                console.error("FAIL count mismatch " + n + " != " + model.totalWindows);
                Qt.exit(1);
                return;
            }}
        }}
        console.log("HIGH_VOLUME_OK");
        Qt.exit(0);
    }}
}}
'''
    out = run_qml_snippet(qml)
    assert "HIGH_VOLUME_OK" in out, out
    print("  [3/8] TH/EN long strings + 0/1/200-window high-volume layout: OK")


def check_4_concurrency_race() -> None:
    pid_before = get_qs_pid()
    calls = [
        ("open", "search"),
        ("open", "chat"),
        ("open", "system"),
        ("wallpaper", "open"),
        ("overview", "toggle"),
        ("capture", "region"),
        ("action", json.dumps({"domain": "focus", "action": "status"})),
        ("close",),
    ]
    with concurrent.futures.ThreadPoolExecutor(max_workers=8) as ex:
        futs = [ex.submit(qs_ipc, *c) for c in calls]
        for f in futs:
            f.result(timeout=10)
    # Cleanly close all overlays
    qs_ipc("capture", "cancel")
    qs_ipc("wallpaper", "close")
    qs_ipc("overview", "close")
    qs_ipc("close")
    time.sleep(0.25)
    pid_after = get_qs_pid()
    assert pid_before == pid_after, f"qs crashed during concurrency storm: {pid_before} -> {pid_after}"
    health = json.loads(qs_ipc("debug_health"))
    assert health.get("healthy") is True and health.get("faultCount") == 0, f"Fault after race storm: {health}"
    print("  [4/8] Concurrency race storm (8 parallel IPC calls): OK")


def check_5_daemon_restart_reconnect() -> None:
    if not os.path.isfile(TOK_FILE):
        print("  [5/8] Daemon restart skipped (no token)")
        return
    tok = open(TOK_FILE, encoding="utf-8").read().strip()
    pid_before = get_qs_pid()
    subprocess.run(["systemctl", "--user", "restart", "nova-daemon.service"], check=True, timeout=15)
    deadline = time.monotonic() + 6.0
    ok = False
    while time.monotonic() < deadline:
        try:
            req = urllib.request.Request(DAEMON_URL + "/api/health", headers={"X-Nova-Token": tok})
            with urllib.request.urlopen(req, timeout=2) as resp:
                if resp.status == 200:
                    ok = True
                    break
        except Exception:
            time.sleep(0.15)
    assert ok, "nova-daemon did not come back up within 6s"
    time.sleep(0.35)
    pid_after = get_qs_pid()
    assert pid_before == pid_after, f"qs died during daemon restart: {pid_before} -> {pid_after}"
    for tab in ("agents", "chat", "clip"):
        st = json.loads(qs_ipc("state", tab))
        assert "content" in st, f"state {tab} broken after daemon restart"
    health = json.loads(qs_ipc("debug_health"))
    assert health.get("healthy") is True and health.get("faultCount") == 0, health
    print("  [5/8] Daemon restart mid-use & shell auto-reconnect: OK")


def check_6_keyboard_focus_and_layout() -> None:
    # Keyboard tab stepping & clean focus release
    qs_ipc("open", "search")
    time.sleep(0.22)
    f_open = json.loads(qs_ipc("debug_focus"))
    assert f_open.get("open") is True and f_open.get("activeTab") == "search", f_open
    for _ in range(7):
        st = json.loads(qs_ipc("step", "1"))
        assert "activeTab" in st, st
    qs_ipc("close")
    time.sleep(0.22)
    f_closed = json.loads(qs_ipc("debug_focus"))
    assert f_closed.get("open") is False and f_closed.get("focusStage") == "none", f_closed

    # TH <-> EN layout switch round-trip (always restore original!)
    before = json.loads(qs_ipc("state", "system"))
    orig_layout = str((before.get("content") or {}).get("keyboardLayout", "")).upper()
    try:
        sw1 = json.loads(qs_ipc("action", json.dumps({"domain": "system", "action": "keyboard_layout"})))
        assert sw1.get("ok") is True, sw1
        time.sleep(0.15)
        sw2 = json.loads(qs_ipc("action", json.dumps({"domain": "system", "action": "keyboard_layout"})))
        assert sw2.get("ok") is True, sw2
    finally:
        if orig_layout:
            cur = json.loads(qs_ipc("state", "system"))
            cur_layout = str((cur.get("content") or {}).get("keyboardLayout", "")).upper()
            if cur_layout and cur_layout != orig_layout:
                qs_ipc("action", json.dumps({"domain": "system", "action": "keyboard_layout"}))
    print("  [6/8] Keyboard tab-stepping, focus release & TH<->EN layout toggle: OK")


def check_7_live_fault_guard() -> None:
    err_path = os.path.expanduser("~/.local/share/nova/logs/errors.jsonl")
    existed = os.path.exists(err_path)
    orig_size = os.path.getsize(err_path) if existed else 0
    pid_before = get_qs_pid()
    try:
        after = json.loads(qs_ipc("debug_test_fault"))
        assert after.get("healthy") is False and after.get("faultCount", 0) >= 1, after
        mod = (after.get("modules") or {}).get("selftest:probe") or {}
        assert mod.get("status") == "faulted", after

        deadline = time.monotonic() + 2.0
        found_rec = None
        while time.monotonic() < deadline:
            if os.path.exists(err_path) and os.path.getsize(err_path) > orig_size:
                with open(err_path, "rb") as f:
                    f.seek(orig_size)
                    chunk = f.read().decode("utf-8", errors="replace")
                for line in chunk.splitlines():
                    s = line.strip()
                    if not s:
                        continue
                    rec = json.loads(s)
                    if rec.get("component") == "selftest:probe":
                        found_rec = rec
                        break
            if found_rec is not None:
                break
            time.sleep(0.05)

        assert found_rec is not None, "FaultGuard did not persist selftest:probe record to errors.jsonl within 2s"
        for key in ("ts", "component", "severity", "reason", "actionTaken"):
            assert key in found_rec, f"errors.jsonl record missing {key}: {found_rec}"

        # Shell stays responsive after an isolated fault
        qs_ipc("open", "search")
        time.sleep(0.18)
        qs_ipc("close")
        time.sleep(0.12)
        assert get_qs_pid() == pid_before, "qs crashed after FaultGuard selftest fault"
    finally:
        cleared = json.loads(qs_ipc("debug_clear_selftest"))
        assert cleared.get("healthy") is True and cleared.get("faultCount") == 0, f"clear_selftest failed: {cleared}"
        if os.path.exists(err_path):
            with open(err_path, "rb") as f:
                prefix = f.read(orig_size) if orig_size > 0 else b""
                tail = f.read().decode("utf-8", errors="replace")
            kept_lines = []
            for line in tail.splitlines(keepends=True):
                try:
                    rec = json.loads(line)
                    if rec.get("component") == "selftest:probe":
                        continue
                except Exception:
                    pass
                kept_lines.append(line)
            new_bytes = prefix + "".join(kept_lines).encode("utf-8")
            if not existed and len(new_bytes) == 0:
                os.unlink(err_path)
            else:
                with open(err_path, "wb") as f:
                    f.write(new_bytes)
    print("  [7/8] Live FaultGuard degradation & JSONL persistence: OK")


def check_8_topbar_and_fullscreen_recovery() -> None:
    pid_before = get_qs_pid()
    # TopBar toggle round-trip (always restores original state)
    t1 = qs_ipc("topbar")
    assert t1 in ("shown", "hidden"), f"unexpected topbar state: {t1}"
    qs_ipc("open", "search")
    time.sleep(0.15)
    qs_ipc("close")
    time.sleep(0.15)
    t2 = qs_ipc("topbar")
    assert t2 in ("shown", "hidden") and t2 != t1, f"topbar did not toggle back: {t1} -> {t2}"

    # Fullscreen unload & reload recovery
    qs_ipc("close")
    time.sleep(0.20)
    try:
        r_on = qs_ipc("debug_fullscreen_sim", "on")
        assert r_on == "fullscreen_on", f"unexpected fullscreen sim response: {r_on}"
        time.sleep(0.55)
        st_unmounted = json.loads(qs_ipc("debug_island_state"))
        assert st_unmounted.get("error") == "island_unmounted", f"expected island_unmounted, got {st_unmounted}"
    finally:
        qs_ipc("debug_fullscreen_sim", "off")

    deadline = time.monotonic() + 2.5
    remounted = False
    while time.monotonic() < deadline:
        st = json.loads(qs_ipc("debug_island_state"))
        if "error" not in st:
            remounted = True
            break
        time.sleep(0.05)
    assert remounted, "island did not remount after fullscreen exit"

    for tab in ("search", "system"):
        qs_ipc("open", tab)
        t0 = time.monotonic()
        last = {}
        while time.monotonic() - t0 < 2.0:
            last = json.loads(qs_ipc("debug_island_state"))
            if (
                last.get("open") is True
                and last.get("activeTab") == tab
                and last.get("activeLoaderStatus") == 1
                and last.get("expandedBodyOpacity", 0) >= 0.99
            ):
                break
            time.sleep(0.02)
        assert last.get("activeLoaderStatus") == 1 and last.get("expandedBodyOpacity", 0) >= 0.99, f"tab {tab} failed after fullscreen reload: {last}"
        qs_ipc("close")
        time.sleep(0.15)

    assert get_qs_pid() == pid_before, "qs crashed during topbar/fullscreen recovery"
    health = json.loads(qs_ipc("debug_health"))
    assert health.get("healthy") is True and health.get("faultCount") == 0, health
    print("  [8/8] TopBar toggle & fullscreen unload/reload recovery: OK")


def main() -> int:
    print("=== NOVA Resilience, Layout, Concurrency & Focus Suite ===")
    check_1_config_corruption()
    check_2_clean_install_idempotency()
    check_3_thai_en_and_high_volume()
    check_4_concurrency_race()
    check_5_daemon_restart_reconnect()
    check_6_keyboard_focus_and_layout()
    check_7_live_fault_guard()
    check_8_topbar_and_fullscreen_recovery()
    print("=== RESILIENCE SUITE PASSED ===")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
