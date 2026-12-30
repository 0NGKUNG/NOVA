#!/usr/bin/env python3
"""Deep 13-feature functional stress & safety verification suite for NOVA.

Tests every feature, sub-page, IPC domain, daemon read-only API endpoint,
malformed-input rejection path, and helper script without mutating user data
(synthetic calendar items are always removed in a finally block).
"""
import importlib.util
import json
import os
import struct
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.request
import zlib

DAEMON_URL = "http://127.0.0.1:47920"
TOK_FILE = os.path.expanduser("~/.local/share/nova/ipc.token")
REPO_DIR = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))


def run_qs_ipc(*args: str, timeout: float = 10.0) -> str:
    res = subprocess.run(
        ["qs", "-c", "nova", "ipc", "call", "island", *args],
        capture_output=True,
        text=True,
        timeout=timeout,
    )
    if res.returncode != 0:
        raise AssertionError(f"IPC failed ({args}): rc={res.returncode} err={res.stderr.strip()}")
    return res.stdout.strip()


def ipc_action(payload: dict | str) -> dict:
    raw = payload if isinstance(payload, str) else json.dumps(payload)
    out = run_qs_ipc("action", raw)
    try:
        return json.loads(out)
    except Exception as exc:
        raise AssertionError(f"IPC action returned non-JSON for {raw}: {out!r} ({exc})") from exc


def ipc_state(page: str) -> dict:
    out = run_qs_ipc("state", page)
    return json.loads(out)


def ipc_debug(slot: str) -> dict:
    return json.loads(run_qs_ipc(slot))


def http_req(path: str, token: str | None = None, method: str = "GET", body: bytes | None = None) -> tuple[int, str]:
    headers = {}
    if token is not None:
        headers["X-Nova-Token"] = token
    if body is not None:
        headers["Content-Type"] = "application/json"
    req = urllib.request.Request(DAEMON_URL + path, data=body, headers=headers, method=method)
    try:
        with urllib.request.urlopen(req, timeout=8) as resp:
            return resp.status, resp.read().decode("utf-8", errors="replace")
    except urllib.error.HTTPError as e:
        return e.code, e.read().decode("utf-8", errors="replace")


def check_1_search_calc() -> None:
    r = ipc_action({"domain": "search", "action": "calc", "expression": "(12 + 8) * 3"})
    assert r.get("ok") is True and str(r.get("state", {}).get("result")) == "60", r
    r2 = ipc_action({"domain": "search", "action": "calc", "expression": "7 / 2"})
    assert r2.get("ok") is True and str(r2.get("state", {}).get("result")) == "3.5", r2
    for bad in ("", "(((", "1/0"):
        rb = ipc_action({"domain": "search", "action": "calc", "expression": bad})
        assert rb.get("ok") is False, f"expected ok=false for calc {bad!r}: {rb}"
    for q in ("Lock Screen", "kitty", "", "zzz_no_such_item_999", "a" * 500):
        rq = ipc_action({"domain": "search", "action": "query", "query": q})
        assert rq.get("ok") is True, f"query failed for len={len(q)}: {rq}"
    st = ipc_state("search")
    assert "content" in st and "Lock Screen" in st["content"].get("commands", []), st
    print("  [1/14] Search & Calculator: OK")


def check_2_focus_timer() -> None:
    orig = ipc_action({"domain": "focus", "action": "status"})
    assert orig.get("ok") is True, orig
    try:
        for mode in ("focus", "short", "long"):
            rm = ipc_action({"domain": "focus", "action": "set_mode", "mode": mode})
            assert rm.get("ok") is True, rm
        rb = ipc_action({"domain": "focus", "action": "set_mode", "mode": "bogus"})
        assert rb.get("ok") is False, rb
        rs = ipc_action({"domain": "focus", "action": "start", "mode": "focus"})
        assert rs.get("ok") is True, rs
        st = ipc_action({"domain": "focus", "action": "status"})
        assert st.get("state", {}).get("running") is True, st
        rp = ipc_action({"domain": "focus", "action": "pause"})
        assert rp.get("ok") is True, rp
        st2 = ipc_action({"domain": "focus", "action": "status"})
        assert st2.get("state", {}).get("running") is False, st2
        rt = ipc_action({"domain": "focus", "action": "toggle"})
        assert rt.get("ok") is True, rt
    finally:
        ipc_action({"domain": "focus", "action": "pause"})
        ipc_action({"domain": "focus", "action": "reset"})
        ipc_action({"domain": "focus", "action": "set_mode", "mode": "focus"})
    print("  [2/14] Focus / Pomodoro timer: OK")


def check_3_calendar_crud() -> None:
    marker = "__NOVA_STRESS_TEST_TODO__"
    created_id = None
    try:
        rd = ipc_action({"domain": "calendar", "action": "list"})
        assert rd.get("ok") is True, rd
        rm = ipc_action({"domain": "calendar", "action": "list", "scope": "month"})
        assert rm.get("ok") is True, rm
        for v in ("today", "month", "repeat"):
            rv = ipc_action({"domain": "calendar", "action": "set_view", "view": v})
            assert rv.get("ok") is True, rv
        rb = ipc_action({"domain": "calendar", "action": "set_view", "view": "bogus"})
        assert rb.get("ok") is False, rb
        for nav in ({"step": "next_day"}, {"step": "prev_day"}, {"step": "prev_month"}, {"step": "next_month"}, {"step": "today"}):
            rn = ipc_action({"domain": "calendar", "action": "navigate", **nav})
            assert rn.get("ok") is True, rn
        ra = ipc_action({"domain": "calendar", "action": "add", "title": marker, "tag": "Test"})
        assert ra.get("ok") is True, ra
        created_id = ra.get("state", {}).get("item", {}).get("id")
        assert created_id, f"missing created calendar id: {ra}"
        # Allow async FileView sync to settle
        time.sleep(0.15)
        rl = ipc_action({"domain": "calendar", "action": "list"})
        assert marker in json.dumps(rl), f"added calendar item missing from list: {rl}"
        rt = ipc_action({"domain": "calendar", "action": "toggle_done", "id": created_id})
        assert rt.get("ok") is True, rt
        rdel = ipc_action({"domain": "calendar", "action": "delete", "id": created_id})
        assert rdel.get("ok") is True, rdel
        created_id = None
        time.sleep(0.15)
        rl2 = ipc_action({"domain": "calendar", "action": "list"})
        assert marker not in json.dumps(rl2), f"deleted calendar item still present: {rl2}"
    finally:
        if created_id:
            ipc_action({"domain": "calendar", "action": "delete", "id": created_id})
        ipc_action({"domain": "calendar", "action": "set_view", "view": "today"})
        run_qs_ipc("close")
    print("  [3/14] Calendar full CRUD & navigation: OK")


def check_4_monitor() -> None:
    rs = ipc_action({"domain": "monitor", "action": "summary"})
    assert rs.get("ok") is True, rs
    rp = ipc_action({"domain": "monitor", "action": "list_processes", "limit": 10})
    assert rp.get("ok") is True, rp
    ri1 = ipc_action({"domain": "monitor", "action": "inspect_process", "pid": 1})
    assert ri1.get("ok") is True, ri1
    rib = ipc_action({"domain": "monitor", "action": "inspect_process", "pid": -1})
    assert rib.get("ok") is False, rib
    for m in ("cpu", "memory", "disk", "network", "gpu", "overview"):
        rf = ipc_action({"domain": "monitor", "action": "focus_metric", "metric": m})
        assert rf.get("ok") is True, rf
    assert ipc_action({"domain": "monitor", "action": "focus_metric", "metric": "bogus"}).get("ok") is False
    for rng in ("3m", "15m", "1h", "24h"):
        assert ipc_action({"domain": "monitor", "action": "set_range", "range": rng}).get("ok") is True
    assert ipc_action({"domain": "monitor", "action": "set_range", "range": "bogus"}).get("ok") is False
    assert ipc_action({"domain": "monitor", "action": "set_range", "range": "15m"}).get("ok") is True
    assert ipc_action({"domain": "monitor", "action": "filter", "query": "qs"}).get("ok") is True
    assert ipc_action({"domain": "monitor", "action": "filter", "query": ""}).get("ok") is True
    assert ipc_action({"domain": "monitor", "action": "pause"}).get("ok") is True
    assert ipc_action({"domain": "monitor", "action": "resume"}).get("ok") is True
    assert ipc_action({"domain": "monitor", "action": "unfocus"}).get("ok") is True
    rn = ipc_action({"domain": "monitor", "action": "nvme_smart"})
    assert rn.get("ok") is True, rn
    print("  [4/14] System monitor / tasks: OK")


def check_5_clipboard() -> None:
    for flt in ("all", "text", "images"):
        rl = ipc_action({"domain": "clip", "action": "list", "filter": flt})
        assert rl.get("ok") is True, rl
    assert "content" in ipc_state("clip")
    for act in ("pin", "delete", "copy"):
        rb = ipc_action({"domain": "clip", "action": act, "id": "__nova_missing_id__"})
        assert rb.get("ok") is False, rb
    rc = ipc_action({"domain": "clip", "action": "clear"})
    assert rc.get("ok") is False and rc.get("requiresConfirmation") is True, rc
    print("  [5/14] Clipboard (non-destructive + confirm guard): OK")


def check_6_system_panels() -> None:
    assert "content" in ipc_state("system")
    for panel in ("wifi", "bluetooth", "sound", "display", "notifs", "close"):
        rp = ipc_action({"domain": "system", "action": "open_panel", "panel": panel})
        assert rp.get("ok") is True, rp
    assert ipc_action({"domain": "system", "action": "open_panel", "panel": "bogus"}).get("ok") is False
    assert ipc_action({"domain": "system", "action": "display_mode", "mode": "bogus"}).get("ok") is False
    assert ipc_action({"domain": "system", "action": "brightness", "value": "bogus"}).get("ok") is False
    assert ipc_action({"domain": "system", "action": "volume", "value": "bogus"}).get("ok") is False
    run_qs_ipc("close")
    print("  [6/14] System quick controls & panels: OK")


def check_7_agents_chat() -> None:
    assert "content" in ipc_state("agents")
    assert "content" in ipc_state("chat")
    for act in ("switch_chat", "close_chat_tab", "delete_chat"):
        rb = ipc_action({"domain": "agent_chat", "action": act, "id": "__nova_missing__", "thread_id": "__nova_missing__"})
        assert rb.get("ok") is False, f"{act}: {rb}"
    rbm = ipc_action({"domain": "agent_chat", "action": "set_agent_model", "model": ""})
    assert rbm.get("ok") is False, rbm

    # Full live UI geometry audit: all 7 island tabs + every Agent drawer / slash state
    def _wait_settled_state(tab: str | None = None, timeout: float = 1.2) -> dict:
        deadline = time.monotonic() + timeout
        last: dict = {}
        while time.monotonic() < deadline:
            last = ipc_debug("debug_island_state")
            tab_ok = (tab is None) or (last.get("displayedTab") == tab and last.get("activeLoaderStatus") == 1)
            size_ok = abs(int(last.get("actualHeight", 0)) - int(last.get("expandedHeight", 0))) <= 4
            if tab_ok and size_ok:
                return last
            time.sleep(0.03)
        return last

    try:
        print("    [UI sizes — all 7 island tabs]")
        for tab in ("search", "agents", "chat", "system", "apps", "focus", "clip"):
            run_qs_ipc("open", tab)
            time.sleep(0.28)
            st = _wait_settled_state(tab)
            ew, eh = int(st.get("expandedWidth", 0)), int(st.get("expandedHeight", 0))
            aw, ah = int(st.get("actualWidth", 0)), int(st.get("actualHeight", 0))
            print(f"      tab:{tab:<7} -> {ew}x{eh} (actual {aw}x{ah})")
            assert ew >= 500 and eh >= 120, f"Tab {tab} collapsed: {st}"
            assert abs(ah - eh) <= 4, f"Tab {tab} height mismatch: actual={ah} expanded={eh}"

        run_qs_ipc("open", "agents")
        time.sleep(0.28)
        run_qs_ipc("debug_agent_panel", "new")
        time.sleep(0.32)
        base_st = _wait_settled_state("agents")
        base_h = int(base_st.get("expandedHeight", 0))
        print(f"    [UI sizes — Agent drawers & slash menu (baseline new={base_h}px)]")

        drawer_reqs = [
            ("new", 0),
            ("slash:", 150),
            ("slash:mo", 60),
            ("slash:zzz_none", 40),
            ("model", 140),
            ("admin", 140),
            ("usage", 140),
            ("add_dir", 140),
            ("agents", 140),
            ("tasks", 140),
            ("effort", 75),
            ("project", 75),
            ("resume", 75),
            ("diff", 75),
            ("rewind", 75),
            ("rename", 50),
        ]
        for token, min_delta in drawer_reqs:
            run_qs_ipc("debug_agent_panel", token)
            time.sleep(0.36)
            st = _wait_settled_state("agents")
            ew, eh = int(st.get("expandedWidth", 0)), int(st.get("expandedHeight", 0))
            ah = int(st.get("actualHeight", 0))
            delta = eh - base_h
            print(f"      agent:{token:<15} -> {ew}x{eh} (actualH={ah}, +{delta}px, min +{min_delta}px)")
            assert eh >= base_h + min_delta, f"Agent drawer {token!r} did not expand: {eh} < {base_h + min_delta}"
            assert abs(ah - eh) <= 4, f"Agent drawer {token!r} height mismatch: actual={ah} expanded={eh}"
    finally:
        try:
            run_qs_ipc("debug_agent_panel", "restore_session")
        except Exception:
            pass
        run_qs_ipc("close")
        time.sleep(0.2)
    print("  [7/14] Agents & Chat (non-destructive + UI size audit): OK")


def check_8_settings_all_pages() -> None:
    targets = [
        ("api", ""),
        ("voice", ""),
        ("agents", ""),
        ("agents", "account"),
        ("agents", "models"),
        ("agents", "extensions"),
        ("agents", "sessions"),
        ("memory", ""),
        ("system", ""),
        ("system", "display"),
        ("system", "appearance"),
        ("system", "sound"),
        ("system", "network"),
        ("system", "bluetooth"),
        ("system", "power"),
        ("shortcuts", ""),
        ("diagnostics", ""),
    ]
    try:
        for page, sub in targets:
            payload = {"domain": "system", "action": "open_settings", "page": page}
            if sub:
                payload["sub_page"] = sub
            res = ipc_action(payload)
            assert res.get("ok") is True, f"settings {page}/{sub}: {res}"
            time.sleep(0.15)
        h = ipc_debug("debug_health")
        assert h.get("healthy") is True and h.get("faultCount") == 0, f"Settings fault: {h}"
    finally:
        run_qs_ipc("openSettings", "close")
        time.sleep(0.5)
    print(f"  [8/14] Settings all 7 pages + 10 sub-pages ({len(targets)} views): OK")


def check_9_wallpaper_strip() -> None:
    try:
        run_qs_ipc("wallpaper", "open")
        time.sleep(0.25)
        s0 = ipc_debug("debug_island_state")["wallpaper"]
        assert s0["pickerOpen"] is True and s0["hasImportCard"] is False and s0["cardOverflowPx"] == 0, s0
        assert abs(s0["selectedCenterErrorPx"]) <= 1.5, s0
        run_qs_ipc("wallpaper", "next")
        time.sleep(0.22)
        s_next = ipc_debug("debug_island_state")["wallpaper"]
        run_qs_ipc("wallpaper", "prev")
        time.sleep(0.22)
        s_end = ipc_debug("debug_island_state")["wallpaper"]
        assert s_next["cardOverflowPx"] == 0 and abs(s_next["selectedCenterErrorPx"]) <= 1.5, s_next
        assert s_end["cardOverflowPx"] == 0 and abs(s_end["selectedCenterErrorPx"]) <= 1.5, s_end
        if s0["cardCount"] > 1:
            assert s_next["selectedIndex"] != s0["selectedIndex"], (s0, s_next)
            assert s_end["selectedIndex"] == s0["selectedIndex"], (s0, s_end)
    finally:
        run_qs_ipc("wallpaper", "close")
    print("  [9/14] Wallpaper strip (next/next/prev/prev + geometry): OK")


def check_10_overview() -> None:
    for _ in range(3):
        run_qs_ipc("overview", "toggle")
        time.sleep(0.15)
        run_qs_ipc("overview", "close")
        time.sleep(0.12)
    print("  [10/14] Visual Workspace Overview (3x rapid toggle): OK")


def check_11_capture_overlay() -> None:
    for mode in ("region", "window", "screen"):
        run_qs_ipc("capture", mode)
        time.sleep(0.14)
        run_qs_ipc("capture", "cancel")
        time.sleep(0.10)
    run_qs_ipc("capture", "toggle")
    time.sleep(0.14)
    run_qs_ipc("capture", "toggle")
    time.sleep(0.10)
    print("  [11/14] Capture overlay (region/window/screen/toggle/cancel): OK")


def check_12_daemon_full_api() -> None:
    if not os.path.isfile(TOK_FILE):
        print("  [12/14] Daemon API skipped (no token file)")
        return
    tok = open(TOK_FILE, encoding="utf-8").read().strip()
    pid_before = subprocess.check_output(
        ["systemctl", "--user", "show", "-p", "MainPID", "--value", "nova-daemon.service"],
        text=True,
    ).strip()
    if pid_before == "0" or not pid_before:
        print("  [12/14] Daemon API skipped (service not active)")
        return

    # Auth enforcement
    code_no, _ = http_req("/api/system/hypr/monitors", token=None)
    code_bad, _ = http_req("/api/system/hypr/monitors", token="invalid_token_xyz")
    assert code_no in (401, 403), f"unauth allowed: {code_no}"
    assert code_bad in (401, 403), f"bad token allowed: {code_bad}"

    get_routes = [
        "/api/health",
        "/api/snapshot",
        "/api/system/capabilities",
        "/api/system/hypr/monitors",
        "/api/system/hypr/clients",
        "/api/system/hypr/devices",
        "/api/system/clipboard",
        "/api/system/shortcuts",
        "/api/system/wallpaper",
        "/api/system/audio/devices",
        "/api/system/viz",
        "/api/system/nvme-smart",
        "/api/knowledge",
        "/api/computer-use/status",
        "/api/monitor/history",
        "/api/calendar",
        "/api/chat/threads",
        "/api/chat/secrets/status",
        "/api/chat/memory",
        "/api/capture/record/status",
        "/api/chat/wakeword",
    ]
    for route in get_routes:
        code, body = http_req(route, token=tok)
        assert code == 200, f"GET {route} -> HTTP {code}: {body[:160]}"
        json.loads(body)

    # Fuzz POST endpoint (pure validation — never takes screenshots or modifies clipboard)
    for bad in (b"{", b"not-json", b"[]", b'{"target":123}'):
        code, _ = http_req("/api/system/hypr/dispatch", token=tok, method="POST", body=bad)
        assert 400 <= code < 500, f"fuzz unexpected HTTP {code} for {bad!r}"
    # 2-cycle live FFT visualizer toggle check
    try:
        for cycle in (1, 2):
            c_on, b_on = http_req("/api/system/viz", token=tok, method="POST", body=b'{"active":true}')
            assert c_on == 200 and json.loads(b_on).get("active") is True, f"viz cycle {cycle} ON HTTP {c_on}: {b_on}"
            time.sleep(0.1)
            c_off, b_off = http_req("/api/system/viz", token=tok, method="POST", body=b'{"active":false}')
            assert c_off == 200 and json.loads(b_off).get("active") is False, f"viz cycle {cycle} OFF HTTP {c_off}: {b_off}"
    finally:
        http_req("/api/system/viz", token=tok, method="POST", body=b'{"active":false}')

    # 2-cycle live wake-word ON -> ready -> OFF + hot-restart check (restores original state)
    code_ww_get, body_ww_get = http_req("/api/chat/wakeword", token=tok)
    assert code_ww_get == 200, f"GET /api/chat/wakeword -> HTTP {code_ww_get}"
    orig_ww_active = bool(json.loads(body_ww_get).get("active"))

    def _wait_wakeword_ready(label: str) -> None:
        last_st = {}
        deadline = time.time() + 5.0
        while time.time() < deadline:
            _, b_st = http_req("/api/chat/wakeword", token=tok)
            last_st = json.loads(b_st)
            if last_st.get("lastError"):
                raise AssertionError(f"wakeword {label} error: {last_st}")
            if last_st.get("ready") is True:
                return
            time.sleep(0.15)
        raise AssertionError(f"wakeword {label} did not become ready: {last_st}")

    try:
        for cycle in (1, 2):
            c_on, b_on = http_req("/api/chat/wakeword", token=tok, method="POST", body=b'{"enabled":true}')
            assert c_on == 200 and json.loads(b_on).get("ok") is True, f"wakeword cycle {cycle} ON HTTP {c_on}: {b_on}"
            _wait_wakeword_ready(f"cycle {cycle}")
            if cycle == 2:
                c_rst, b_rst = http_req(
                    "/api/chat/wakeword",
                    token=tok,
                    method="POST",
                    body=b'{"enabled":true,"restart":true}',
                )
                assert c_rst == 200 and json.loads(b_rst).get("ok") is True, f"wakeword restart HTTP {c_rst}: {b_rst}"
                _wait_wakeword_ready("hot-restart")
            c_off, b_off = http_req("/api/chat/wakeword", token=tok, method="POST", body=b'{"enabled":false}')
            st_off = json.loads(b_off)
            assert c_off == 200 and st_off.get("active") is False, f"wakeword cycle {cycle} OFF failed: {st_off}"
    finally:
        restore_body = b'{"enabled":true}' if orig_ww_active else b'{"enabled":false}'
        http_req("/api/chat/wakeword", token=tok, method="POST", body=restore_body)

    # Idempotent default sink/source round-trip (re-applies current defaults without disrupting audio)
    c_dev, b_dev = http_req("/api/system/audio/devices", token=tok)
    assert c_dev == 200, f"GET /api/system/audio/devices -> HTTP {c_dev}"
    devs = json.loads(b_dev)
    for kind, key in (("sink", "defaultSink"), ("source", "defaultSource")):
        name = str(devs.get(key) or "").strip()
        if name:
            payload = json.dumps({"kind": kind, "name": name}).encode("utf-8")
            c_set, b_set = http_req("/api/system/audio/default", token=tok, method="POST", body=payload)
            assert c_set == 200 and json.loads(b_set).get("ok") is True, f"audio default {kind} round-trip HTTP {c_set}: {b_set}"

    code_audio, _ = http_req("/api/system/audio/default", token=tok, method="POST", body=b'{"kind":"invalid","name":""}')
    assert code_audio == 400, f"expected 400 for invalid audio default, got {code_audio}"

    # Live native VA-API recording smoke check + traversal rejection
    c_bad_rec, _ = http_req(
        "/api/capture/record/start",
        token=tok,
        method="POST",
        body=b'{"target":"screen","outputPath":"/tmp/../etc/bad.mp4"}',
    )
    assert c_bad_rec == 400, f"expected 400 for traversal outputPath, got {c_bad_rec}"
    rec_tmp = "/tmp/nova-stress-rec.mp4"
    if os.path.exists(rec_tmp):
        os.unlink(rec_tmp)
    try:
        start_body = json.dumps({
            "target": "region",
            "x": 0,
            "y": 0,
            "width": 320,
            "height": 180,
            "fps": 30,
            "audioOut": True,
            "outputPath": rec_tmp,
        }).encode("utf-8")
        c_rs, b_rs = http_req("/api/capture/record/start", token=tok, method="POST", body=start_body)
        rs_json = json.loads(b_rs)
        assert c_rs == 200 and rs_json.get("recording") is True, f"record start HTTP {c_rs}: {b_rs}"
        time.sleep(0.6)
        c_rp, b_rp = http_req("/api/capture/record/stop", token=tok, method="POST", body=b"{}")
        rp_json = json.loads(b_rp)
        assert c_rp == 200 and rp_json.get("recording") is False, f"record stop HTTP {c_rp}: {b_rp}"
        assert int(rp_json.get("frames", 0)) > 0 and int(rp_json.get("bytes", 0)) > 2048, rp_json
    finally:
        http_req("/api/capture/record/stop", token=tok, method="POST", body=b"{}")
        if os.path.exists(rec_tmp):
            os.unlink(rec_tmp)

    # Verify installed `nova` CLI
    nova_bin = os.path.expanduser("~/.local/share/nova/bin/nova")
    if not os.path.isfile(nova_bin):
        nova_bin = "nova"
    for cmd_args in ([nova_bin, "--version"], [nova_bin, "doctor", "--json"], [nova_bin, "status", "--json"]):
        r_cli = subprocess.run(cmd_args, capture_output=True, text=True, timeout=10)
        assert r_cli.returncode == 0, f"{cmd_args} failed rc={r_cli.returncode}: {r_cli.stderr}"
        if "--json" in cmd_args:
            parsed_cli = json.loads(r_cli.stdout)
            if "doctor" in cmd_args:
                assert parsed_cli.get("ok") is True, parsed_cli

    code_404, _ = http_req("/api/__nova_nonexistent__", token=tok)
    assert code_404 == 404, f"expected 404, got {code_404}"

    pid_after = subprocess.check_output(
        ["systemctl", "--user", "show", "-p", "MainPID", "--value", "nova-daemon.service"],
        text=True,
    ).strip()
    assert pid_before == pid_after, f"nova-daemon PID changed: {pid_before} -> {pid_after}"
    print(f"  [12/14] Daemon full API ({len(get_routes)} GET routes + auth + fuzz): OK (pid={pid_before})")


def check_13_helper_scripts() -> None:
    scripts = [
        "shell/scripts/nova-sysmon-extra.py",
        "shell/scripts/fetch-lyrics.py",
        "shell/scripts/nova-a11y-marks.py",
        "shell/scripts/sync-th-holidays.py",
    ]
    for rel in scripts:
        full = os.path.join(REPO_DIR, rel)
        assert os.path.isfile(full), f"missing script: {full}"
        spec = importlib.util.spec_from_file_location("_nova_smoke_mod", full)
        assert spec and spec.loader, f"cannot load spec: {rel}"
        with open(full, "r", encoding="utf-8") as f:
            compile(f.read(), full, "exec")
    for retired in ("shell/scripts/nova-viz.py", "shell/scripts/nova-wakeword.py"):
        assert not os.path.exists(os.path.join(REPO_DIR, retired)), f"retired script still present: {retired}"
    # Safe CLI checks (bounded timeout, non-mutating)
    res_sysmon = subprocess.run(
        ["python3", os.path.join(REPO_DIR, "shell/scripts/nova-sysmon-extra.py")],
        capture_output=True,
        text=True,
        timeout=10,
    )
    assert res_sysmon.returncode == 0, f"nova-sysmon-extra.py failed: {res_sysmon.stderr}"
    json.loads(res_sysmon.stdout)
    print(f"  [13/14] Helper Python scripts ({len(scripts)} compiled + sysmon-extra JSON): OK")


def _write_test_png(path: str, width: int = 32, height: int = 32) -> None:
    def chunk(tag: bytes, data: bytes) -> bytes:
        crc = zlib.crc32(tag + data) & 0xFFFFFFFF
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", crc)

    raw_rows = b"".join(b"\x00" + (b"\x1e\x20\x2e\xff" * width) for _ in range(height))
    ihdr = struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0)
    png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", zlib.compress(raw_rows)) + chunk(b"IEND", b"")
    with open(path, "wb") as f:
        f.write(png)


def check_14_capture_annotator() -> None:
    fd, tmp_png = tempfile.mkstemp(prefix="nova-annotate-smoke-", suffix=".png")
    os.close(fd)
    try:
        _write_test_png(tmp_png, 32, 32)
        res = run_qs_ipc("capture", f"annotate:{tmp_png}")
        assert res == "annotating", f"expected annotating, got {res!r}"
        time.sleep(0.25)
        health = ipc_debug("debug_health")
        assert health.get("healthy") is True and health.get("faultCount") == 0, f"Fault opening annotator: {health}"
    finally:
        run_qs_ipc("capture", "cancel")
        time.sleep(0.15)
        if os.path.exists(tmp_png):
            os.unlink(tmp_png)
    print("  [14/14] Capture Annotator live open/cancel smoke: OK")


def main() -> int:
    print("=== Deep 14-feature functional stress suite ===")
    # Ensure malformed IPC payloads fail closed cleanly first
    for bad in ("{", "null", "{}", '{"domain":"nope","action":"x"}', '{"domain":"system","action":"nope"}'):
        res = ipc_action(bad)
        assert res.get("ok") is False, f"expected ok=false for {bad}: {res}"

    # Verify unknown open/toggle mode doesn't crash shell
    run_qs_ipc("open", "__nova_invalid_tab__")
    time.sleep(0.08)
    run_qs_ipc("close")

    check_1_search_calc()
    check_2_focus_timer()
    check_3_calendar_crud()
    check_4_monitor()
    check_5_clipboard()
    check_6_system_panels()
    check_7_agents_chat()
    check_8_settings_all_pages()
    check_9_wallpaper_strip()
    check_10_overview()
    check_11_capture_overlay()
    check_12_daemon_full_api()
    check_13_helper_scripts()
    check_14_capture_annotator()
    print("=== ALL 14 DEEP FEATURE CHECKS PASSED ===")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
