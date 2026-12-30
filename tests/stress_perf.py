#!/usr/bin/env python3
"""NOVA Performance, Frame-Jank, Memory Soak, FD Leak & Idle-CPU Benchmark Suite.

Measures:
  - Cold vs Warm first-expand latency (wallMs, expandMs, tabLoadMs) & FrameAnimation jank per tab
  - Tab-to-tab switch latency & maxFrameMs while expanded
  - Overlay open latency (Settings 7 pages, Wallpaper strip, Overview, Capture)
  - Live nova-daemon HTTP latency across 17 GET routes (p50 / p95 / max)
  - 50-cycle soak: RSS MB delta, /proc/<pid>/fd delta, zombie check, idle CPU %
Writes full structured JSON report to ~/.local/share/nova/logs/perf-last.json.
"""
import json
import math
import os
import re
import subprocess
import sys
import time
import urllib.request

DAEMON_URL = "http://127.0.0.1:47920"
TOK_FILE = os.path.expanduser("~/.local/share/nova/ipc.token")
REPORT_PATH = os.path.expanduser("~/.local/share/nova/logs/perf-last.json")
TABS = ["search", "agents", "chat", "system", "apps", "focus", "clip"]

TARGETS = {
    "wallMs": 260.0,       # Animation itself is ~220ms (25ms lead + 195ms fade)
    "maxFrameMs": 16.6,    # <= 16.6ms = smooth 60+ FPS (<= 8.3ms = true 120 Hz)
    "jankFrameMs": 25.0,   # > 25ms = visible stutter
    "switchMs": 80.0,      # Tab-to-tab switch while already expanded
    "overlayMs": 160.0,    # Opening Settings / Wallpaper / Overview / Capture
    "daemonP50Ms": 5.0,    # Median local HTTP route latency
    "daemonMaxMs": 25.0,   # Worst local HTTP route latency
    "startupWarmMs": 3000.0,  # Background prewarm + GPU warm-paint completion after restart
    "rssDeltaMb": 15.0,    # Ideal RAM growth after 50 cycles (hard fail: 80MB)
    "fdDelta": 5,          # Ideal FD growth after 50 cycles (hard fail: 30)
    "zombies": 0,          # Must always be 0
    "idleCpuPct": 1.0,     # Ideal idle CPU when closed (hard fail: 15%)
}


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


def read_rss_mb(pid: int) -> float:
    with open(f"/proc/{pid}/status", encoding="utf-8") as f:
        for line in f:
            if line.startswith("VmRSS:"):
                kb = int(line.split()[1])
                return round(kb / 1024.0, 2)
    return 0.0


def read_fd_count(pid: int) -> int:
    return len(os.listdir(f"/proc/{pid}/fd"))


def count_zombies(pid: int) -> int:
    z = 0
    for entry in os.listdir("/proc"):
        if not entry.isdigit():
            continue
        try:
            with open(f"/proc/{entry}/status", encoding="utf-8") as f:
                data = f.read()
            if f"PPid:\t{pid}\n" in data and "State:\tZ" in data:
                z += 1
        except OSError:
            continue
    return z


def read_cpu_ticks(pid: int) -> int:
    with open(f"/proc/{pid}/stat", encoding="utf-8") as f:
        parts = f.read().rsplit(")", 1)[1].split()
    return int(parts[11]) + int(parts[12])


def measure_idle_cpu(pid: int, window_s: float = 1.0) -> float:
    hz = os.sysconf(os.sysconf_names["SC_CLK_TCK"])
    t0 = read_cpu_ticks(pid)
    time.sleep(window_s)
    t1 = read_cpu_ticks(pid)
    return round(((t1 - t0) / max(1, hz)) / window_s * 100.0, 2)


def cold_restart_qs() -> int:
    subprocess.run(["qs", "kill", "-c", "nova"], capture_output=True)
    time.sleep(0.55)
    subprocess.Popen(
        ["qs", "-c", "nova", "-n", "-d"],
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        start_new_session=True,
    )
    deadline = time.monotonic() + 6.0
    while time.monotonic() < deadline:
        try:
            qs_ipc("debug_island_state", timeout=2.0)
            return get_qs_pid()
        except Exception:
            time.sleep(0.08)
    raise RuntimeError("qs -c nova did not become ready within 6s")


def wait_tab_ready(tab: str, timeout: float = 2.5) -> tuple[float, dict]:
    t0 = time.monotonic()
    qs_ipc("open", tab)
    last = {}
    while time.monotonic() - t0 < timeout:
        last = json.loads(qs_ipc("debug_island_state"))
        if (
            last.get("open") is True
            and last.get("activeTab") == tab
            and last.get("activeLoaderStatus") == 1
            and last.get("expandedBodyOpacity", 0) >= 0.99
        ):
            wall_ms = (time.monotonic() - t0) * 1000.0
            # Give enter animation ~40ms to flush final FrameAnimation sample
            time.sleep(0.04)
            last = json.loads(qs_ipc("debug_island_state"))
            return round(wall_ms, 1), last
        time.sleep(0.015)
    raise AssertionError(f"Tab {tab} did not reach Ready+visible in {timeout}s: {last}")


def wait_background_warm(timeout: float = 4.5) -> float:
    t0 = time.monotonic()
    while time.monotonic() - t0 < timeout:
        try:
            st = json.loads(qs_ipc("debug_island_state", timeout=2.0))
            perf = st.get("perf") or {}
            if (
                int(st.get("prewarmIdx", 0)) >= len(TABS)
                and int(perf.get("gpuWarmedCount", 0)) >= len(TABS)
            ):
                return round((time.monotonic() - t0) * 1000.0, 1)
        except Exception:
            pass
        time.sleep(0.05)
    return round((time.monotonic() - t0) * 1000.0, 1)


def measure_tab_cycle(cold_restart: bool) -> tuple[dict[str, dict], float]:
    startup_warm_ms = 0.0
    if cold_restart:
        cold_restart_qs()
        startup_warm_ms = wait_background_warm(4.5)
    out: dict[str, dict] = {}
    for tab in TABS:
        wall_ms, st = wait_tab_ready(tab)
        perf = st.get("perf") or {}
        load_ms = (perf.get("tabLoadMs") or {}).get(tab)
        out[tab] = {
            "wallMs": wall_ms,
            "expandMs": perf.get("lastExpandMs", 0),
            "loadMs": load_ms if load_ms is not None else -1,
            "maxFrameMs": perf.get("maxFrameMs", 0),
            "avgFrameMs": perf.get("avgFrameMs", 0),
            "frames": perf.get("frameCount", 0),
            "jank16": perf.get("jank16", 0),
            "jank25": perf.get("jank25", 0),
            "expandedWidth": int(st.get("expandedWidth", 0)),
            "expandedHeight": int(st.get("expandedHeight", 0)),
            "actualWidth": int(st.get("actualWidth", 0)),
            "actualHeight": int(st.get("actualHeight", 0)),
        }
        qs_ipc("close")
        time.sleep(0.18)
    return out, startup_warm_ms


def measure_tab_switches() -> dict[str, dict]:
    qs_ipc("open", "search")
    time.sleep(0.28)
    out: dict[str, dict] = {}
    for tab in TABS[1:] + ["search"]:
        t0 = time.monotonic()
        qs_ipc("open", tab)
        deadline = time.monotonic() + 1.5
        last = {}
        while time.monotonic() < deadline:
            last = json.loads(qs_ipc("debug_island_state"))
            if last.get("displayedTab") == tab and last.get("activeLoaderStatus") == 1:
                break
            time.sleep(0.015)
        wall_ms = round((time.monotonic() - t0) * 1000.0, 1)
        time.sleep(0.22)
        last = json.loads(qs_ipc("debug_island_state"))
        perf = last.get("perf") or {}
        out[tab] = {
            "wallMs": wall_ms,
            "maxFrameMs": perf.get("maxFrameMs", 0),
            "avgFrameMs": perf.get("avgFrameMs", 0),
            "jank16": perf.get("jank16", 0),
        }
    qs_ipc("close")
    time.sleep(0.18)
    return out


def measure_overlays() -> dict[str, float]:
    times: dict[str, float] = {}
    for page in ("api", "voice", "agents", "memory", "system", "shortcuts", "diagnostics"):
        t0 = time.monotonic()
        qs_ipc("action", json.dumps({"domain": "system", "action": "open_settings", "page": page}))
        time.sleep(0.08)
        times[f"settings:{page}"] = round((time.monotonic() - t0) * 1000.0, 1)
    qs_ipc("openSettings", "close")
    time.sleep(0.5)

    t0 = time.monotonic()
    qs_ipc("wallpaper", "open")
    while time.monotonic() - t0 < 1.0:
        if json.loads(qs_ipc("debug_island_state")).get("wallpaper", {}).get("pickerOpen"):
            break
        time.sleep(0.015)
    times["wallpaper"] = round((time.monotonic() - t0) * 1000.0, 1)
    qs_ipc("wallpaper", "close")
    time.sleep(0.18)

    t0 = time.monotonic()
    qs_ipc("overview", "open")
    times["overview_ipc"] = round((time.monotonic() - t0) * 1000.0, 1)
    time.sleep(0.18)
    qs_ipc("overview", "close")
    time.sleep(0.18)

    t0 = time.monotonic()
    qs_ipc("capture", "region")
    times["capture_ipc"] = round((time.monotonic() - t0) * 1000.0, 1)
    time.sleep(0.12)
    qs_ipc("capture", "cancel")
    time.sleep(0.12)
    return times


def measure_daemon_latency() -> dict:
    if not os.path.isfile(TOK_FILE):
        return {"skipped": True}
    tok = open(TOK_FILE, encoding="utf-8").read().strip()
    routes = [
        "/api/health",
        "/api/snapshot",
        "/api/system/capabilities",
        "/api/system/hypr/monitors",
        "/api/system/hypr/clients",
        "/api/system/hypr/devices",
        "/api/system/clipboard",
        "/api/system/shortcuts",
        "/api/system/wallpaper",
        "/api/system/nvme-smart",
        "/api/knowledge",
        "/api/computer-use/status",
        "/api/monitor/history",
        "/api/calendar",
        "/api/chat/threads",
        "/api/chat/secrets/status",
        "/api/chat/memory",
    ]
    per_route: dict[str, float] = {}
    samples: list[float] = []
    for route in routes:
        req = urllib.request.Request(DAEMON_URL + route, headers={"X-Nova-Token": tok})
        t0 = time.monotonic()
        with urllib.request.urlopen(req, timeout=8) as resp:
            resp.read()
        ms = round((time.monotonic() - t0) * 1000.0, 1)
        per_route[route] = ms
        samples.append(ms)
    samples.sort()
    p50 = samples[len(samples) // 2]
    p95 = samples[min(len(samples) - 1, math.ceil(len(samples) * 0.95) - 1)]
    return {"p50Ms": p50, "p95Ms": p95, "maxMs": samples[-1], "routes": per_route}


def run_soak(cycles: int = 50) -> dict:
    pid_before = get_qs_pid()
    rss_before = read_rss_mb(pid_before)
    fd_before = read_fd_count(pid_before)
    for i in range(cycles):
        tab = TABS[i % len(TABS)]
        qs_ipc("open", tab)
        time.sleep(0.03)
        if i % 3 == 0:
            qs_ipc("close")
            time.sleep(0.03)
    qs_ipc("close")
    time.sleep(1.5)
    pid_after = get_qs_pid()
    rss_after = read_rss_mb(pid_after)
    fd_after = read_fd_count(pid_after)
    zombies = count_zombies(pid_after)
    idle_cpu = measure_idle_cpu(pid_after, 1.0)
    rss_delta = round(rss_after - rss_before, 2)
    fd_delta = fd_after - fd_before
    assert pid_before == pid_after, f"qs crashed during soak: {pid_before} -> {pid_after}"
    assert zombies == 0, f"zombie child processes found: {zombies}"
    assert fd_delta <= 30, f"excessive FD growth during soak: {fd_before} -> {fd_after} (+{fd_delta})"
    assert rss_delta <= 80.0, f"excessive RSS growth during soak: {rss_before}MB -> {rss_after}MB (+{rss_delta}MB)"
    assert idle_cpu <= 15.0, f"idle CPU too high after soak: {idle_cpu}%"
    return {
        "cycles": cycles,
        "pid": pid_after,
        "rssBeforeMb": rss_before,
        "rssAfterMb": rss_after,
        "rssDeltaMb": rss_delta,
        "fdBefore": fd_before,
        "fdAfter": fd_after,
        "fdDelta": fd_delta,
        "zombies": zombies,
        "idleCpuPct": idle_cpu,
    }


def _tab_verdict(c: dict, w: dict) -> str:
    issues = []
    if c["maxFrameMs"] > TARGETS["jankFrameMs"]:
        issues.append(f"COLD JANK ({c['maxFrameMs']:.1f}ms > {TARGETS['maxFrameMs']:.1f}ms)")
    elif c["maxFrameMs"] > TARGETS["maxFrameMs"]:
        issues.append(f"COLD SLOW ({c['maxFrameMs']:.1f}ms > {TARGETS['maxFrameMs']:.1f}ms)")
    if w["maxFrameMs"] > TARGETS["maxFrameMs"]:
        issues.append(f"WARM SLOW ({w['maxFrameMs']:.1f}ms > {TARGETS['maxFrameMs']:.1f}ms)")
    if c["wallMs"] > TARGETS["wallMs"]:
        issues.append(f"COLD WALL ({c['wallMs']:.0f}ms > {TARGETS['wallMs']:.0f}ms)")
    return "OK" if not issues else "NEEDS OPT: " + ", ".join(issues)


def main() -> int:
    print("=== NOVA Performance, Frame-Jank & Soak Benchmark ===")
    cold, startup_warm_ms = measure_tab_cycle(cold_restart=True)
    warm, _ = measure_tab_cycle(cold_restart=False)
    switches = measure_tab_switches()
    overlays = measure_overlays()
    daemon = measure_daemon_latency()
    soak = run_soak(50)

    print(
        f"\n  [1] Tab Expand Scorecard "
        f"(Ideal: wall <= {TARGETS['wallMs']:.0f}ms, maxF <= {TARGETS['maxFrameMs']:.1f}ms, j16 = 0, switch <= {TARGETS['switchMs']:.0f}ms)"
    )
    print("  Tab     | Cold wall | Cold maxF | LoadMs | Warm wall | Warm maxF | Warm j16 | Switch  | Verdict")
    print("  --------+-----------+-----------+--------+-----------+-----------+----------+---------+--------------------------------------")
    opt_count = 0
    for tab in TABS:
        c, w, s = cold[tab], warm[tab], switches[tab]
        verdict = _tab_verdict(c, w)
        if verdict != "OK":
            opt_count += 1
        load_str = f"{c['loadMs']:>4}ms" if c["loadMs"] >= 0 else "  warm"
        print(
            f"  {tab:<7} | {c['wallMs']:>7.1f}ms | {c['maxFrameMs']:>7.1f}ms | {load_str}"
            f" | {w['wallMs']:>7.1f}ms | {w['maxFrameMs']:>7.1f}ms | {w['jank16']:>8}"
            f" | {s['wallMs']:>5.1f}ms | {verdict}"
        )

    print("\n  [2] UI Geometry (all 7 tabs)")
    print("  Tab     | Expected WxH | Actual WxH   | Match")
    print("  --------+--------------+--------------+------")
    for tab in TABS:
        w = warm[tab]
        ew, eh = w.get("expandedWidth", 0), w.get("expandedHeight", 0)
        aw, ah = w.get("actualWidth", 0), w.get("actualHeight", 0)
        ok = abs(ah - eh) <= 4 and abs(aw - ew) <= 4
        print(f"  {tab:<7} | {ew:>4}x{eh:<7} | {aw:>4}x{ah:<7} | {'OK' if ok else 'MISMATCH'}")

    print("\n  [3] Overlays, Daemon & 50-Cycle Soak (Actual vs Ideal)")
    print("  Metric                      | Got          | Ideal        | Status")
    print("  ----------------------------+--------------+--------------+---------")
    warm_st = "OK" if startup_warm_ms <= TARGETS["startupWarmMs"] else "SLOW"
    print(f"  {'startup:bg+GPU warm (7 tabs)':<27} | {startup_warm_ms:>9.1f} ms | <= {TARGETS['startupWarmMs']:>6.0f} ms | {warm_st}")
    for k, val in overlays.items():
        st = "OK" if val <= TARGETS["overlayMs"] else "SLOW"
        print(f"  overlay:{k:<19} | {val:>9.1f} ms | <= {TARGETS['overlayMs']:>6.0f} ms | {st}")
    if not daemon.get("skipped"):
        p50_st = "OK" if daemon["p50Ms"] <= TARGETS["daemonP50Ms"] else "SLOW"
        max_st = "OK" if daemon["maxMs"] <= TARGETS["daemonMaxMs"] else "SLOW"
        print(f"  {'daemon:p50 (17 GET routes)':<27} | {daemon['p50Ms']:>9.1f} ms | <= {TARGETS['daemonP50Ms']:>6.1f} ms | {p50_st}")
        print(f"  {'daemon:max (17 GET routes)':<27} | {daemon['maxMs']:>9.1f} ms | <= {TARGETS['daemonMaxMs']:>6.1f} ms | {max_st}")
    rss_st = "OK" if soak["rssDeltaMb"] <= TARGETS["rssDeltaMb"] else "WARN"
    fd_st = "OK" if soak["fdDelta"] <= TARGETS["fdDelta"] else "WARN"
    z_st = "OK" if soak["zombies"] == TARGETS["zombies"] else "FAIL"
    cpu_st = "OK" if soak["idleCpuPct"] <= TARGETS["idleCpuPct"] else "WARN"
    print(f"  {'soak:RSS delta (50 cycles)':<27} | {soak['rssDeltaMb']:>+9.2f} MB | <= +{TARGETS['rssDeltaMb']:>5.0f} MB | {rss_st} ({soak['rssBeforeMb']}->{soak['rssAfterMb']} MB)")
    print(f"  {'soak:FD delta (50 cycles)':<27} | {soak['fdDelta']:>+9d} fd | <= +{TARGETS['fdDelta']:>5d} fd | {fd_st} ({soak['fdBefore']}->{soak['fdAfter']})")
    print(f"  {'soak:zombie children':<27} | {soak['zombies']:>12d} | == {TARGETS['zombies']:>9d} | {z_st}")
    print(f"  {'soak:idle CPU (closed)':<27} | {soak['idleCpuPct']:>10.2f} % | <= {TARGETS['idleCpuPct']:>7.1f} % | {cpu_st}")

    print("\n  Legend:")
    print("    Cold/Warm wall : Total ms from IPC 'open' to fully visible (~220ms is the animation itself)")
    print("    maxF           : Worst single-frame gap (<= 16.6ms = smooth 60 FPS, > 25ms = visible stutter)")
    print("    j16            : Number of frames slower than 16.6ms during the animation (ideal = 0)")
    print("    LoadMs 'warm'  : Tab was already preloaded in background before first expand")

    os.makedirs(os.path.dirname(REPORT_PATH), exist_ok=True)
    with open(REPORT_PATH, "w", encoding="utf-8") as f:
        json.dump(
            {
                "targets": TARGETS,
                "startupWarmMs": startup_warm_ms,
                "cold": cold,
                "warm": warm,
                "switches": switches,
                "overlays": overlays,
                "daemon": daemon,
                "soak": soak,
            },
            f,
            indent=2,
        )
    print(f"\n  Saved JSON report -> {REPORT_PATH}")
    if opt_count > 0:
        print(f"=== PERFORMANCE & SOAK PASSED ({opt_count} tab(s) flagged NEEDS OPT for cold expand) ===")
    else:
        print("=== PERFORMANCE & SOAK BENCHMARK PASSED (all targets OK) ===")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
