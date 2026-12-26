#!/usr/bin/env python3
"""Lazy on-demand helper for NOVA Task Manager extra tabs:
- connections
- services <user|system>
- startup
- service-action <start|stop|restart|enable|disable> <unit>
"""

import json
import os
import re
import subprocess
import sys

UNIT_RE = re.compile(r"^[A-Za-z0-9@._:-]+\.service$")
ALLOWED_ACTIONS = {"start", "stop", "restart", "enable", "disable"}
PROC_RE = re.compile(r'"([^"]+)",pid=(\d+)')


def emit(obj):
    sys.stdout.write(json.dumps(obj, separators=(",", ":")) + "\n")
    sys.stdout.flush()


def cmd_connections():
    items = []
    seen = set()
    try:
        out = subprocess.check_output(
            ["ss", "-tunapH"], text=True, stderr=subprocess.DEVNULL, timeout=4
        )
        for line in out.splitlines():
            cols = line.split()
            if len(cols) < 6:
                continue
            proto = cols[0].upper()
            state = cols[1].upper()
            local = cols[4]
            remote = cols[5]
            rest = " ".join(cols[6:]) if len(cols) > 6 else ""
            m = PROC_RE.search(rest)
            proc = m.group(1) if m else "system"
            pid = int(m.group(2)) if m else 0
            port = 0
            if ":" in local:
                try:
                    port = int(local.rsplit(":", 1)[1])
                except ValueError:
                    port = 0
            key = (proto, state, local, remote, pid)
            if key in seen:
                continue
            seen.add(key)
            items.append({
                "proto": proto,
                "state": state,
                "local": local,
                "remote": remote,
                "port": port,
                "proc": proc,
                "pid": pid,
            })
    except Exception:
        pass

    rank = {"LISTEN": 0, "ESTAB": 1, "SYN-SENT": 2, "TIME-WAIT": 3}
    items.sort(key=lambda x: (rank.get(x["state"], 4), x["port"], x["proc"].lower()))
    emit({"type": "connections", "items": items[:200]})


def cmd_services(scope):
    is_user = scope != "system"
    base = ["systemctl"] + (["--user"] if is_user else [])
    items = []
    active_units = []
    try:
        out = subprocess.check_output(
            base + ["list-units", "--type=service", "--all", "--no-legend", "--no-pager", "--plain"],
            text=True,
            stderr=subprocess.DEVNULL,
            timeout=5,
        )
        for line in out.splitlines():
            line = line.strip()
            if not line:
                continue
            parts = line.split(None, 4)
            if len(parts) < 4:
                continue
            unit, _load, active, sub = parts[0], parts[1], parts[2], parts[3]
            desc = parts[4] if len(parts) > 4 else ""
            if not unit.endswith(".service"):
                continue
            if active == "active":
                active_units.append(unit)
            items.append({
                "unit": unit,
                "name": unit[:-8],
                "active": active,
                "sub": sub,
                "desc": desc,
                "pid": 0,
                "memKb": 0,
            })
    except Exception:
        pass

    if active_units:
        meta = {}
        try:
            sout = subprocess.check_output(
                base + ["show", "--property=Id,MainPID,MemoryCurrent"] + active_units[:80],
                text=True,
                stderr=subprocess.DEVNULL,
                timeout=4,
            )
            cur = {}
            for raw in sout.splitlines() + [""]:
                if not raw.strip():
                    uid = cur.get("Id")
                    if uid:
                        meta[uid] = cur
                    cur = {}
                    continue
                if "=" in raw:
                    k, v = raw.split("=", 1)
                    cur[k] = v
            for it in items:
                m = meta.get(it["unit"])
                if not m:
                    continue
                try:
                    pid = int(m.get("MainPID", "0") or 0)
                    it["pid"] = pid if pid > 0 else 0
                except ValueError:
                    pass
                mem_s = m.get("MemoryCurrent", "")
                if mem_s.isdigit():
                    it["memKb"] = int(mem_s) // 1024
        except Exception:
            pass

    state_rank = {"failed": 0, "active": 1, "activating": 2, "inactive": 3}
    items.sort(key=lambda x: (state_rank.get(x["active"], 4), x["unit"].lower()))
    emit({"type": "services", "scope": "user" if is_user else "system", "items": items})


def parse_desktop_entry(path):
    name = ""
    exec_cmd = ""
    hidden = False
    in_entry = False
    try:
        with open(path, "r", encoding="utf-8", errors="ignore") as f:
            for raw in f:
                line = raw.strip()
                if line.startswith("["):
                    in_entry = line == "[Desktop Entry]"
                    continue
                if not in_entry or not line or line.startswith("#") or "=" not in line:
                    continue
                k, v = line.split("=", 1)
                k = k.strip()
                v = v.strip()
                if k == "Name" and not name:
                    name = v
                elif k == "Exec" and not exec_cmd:
                    exec_cmd = v
                elif k == "Hidden" and v.lower() == "true":
                    hidden = True
                elif k == "X-GNOME-Autostart-enabled" and v.lower() == "false":
                    hidden = True
    except OSError:
        return None
    return {"name": name, "exec": exec_cmd, "hidden": hidden}


def cmd_startup():
    items = []

    # 1. Hyprland autostart commands inside hyprland.start
    hypr_cfg = os.path.expanduser("~/.config/hypr/hyprland.lua")
    if os.path.isfile(hypr_cfg):
        try:
            with open(hypr_cfg, "r", encoding="utf-8", errors="ignore") as f:
                text = f.read()
            m_blk = re.search(r'hl\.on\(\s*"hyprland\.start"\s*,\s*function\s*\(\)(.*?)end\s*\)', text, re.S)
            if m_blk:
                blk = m_blk.group(1)
                for m_cmd in re.finditer(r'hl\.exec_cmd\(\s*["\']([^"\']+)["\']\s*\)', blk):
                    cmd = m_cmd.group(1).strip()
                    label = cmd.split()[0].rsplit("/", 1)[-1] if cmd else "Command"
                    items.append({
                        "id": "hypr:" + cmd,
                        "name": label,
                        "detail": cmd,
                        "source": "Hyprland",
                        "enabled": True,
                        "active": "configured",
                        "toggleable": False,
                        "unit": "",
                    })
        except OSError:
            pass

    # 2. Enabled systemd --user services
    user_enabled = []
    try:
        out = subprocess.check_output(
            ["systemctl", "--user", "list-unit-files", "--type=service", "--state=enabled", "--no-legend", "--no-pager"],
            text=True,
            stderr=subprocess.DEVNULL,
            timeout=4,
        )
        for line in out.splitlines():
            parts = line.split()
            if parts and parts[0].endswith(".service"):
                user_enabled.append(parts[0])
    except Exception:
        pass

    active_map = {}
    if user_enabled:
        try:
            sout = subprocess.check_output(
                ["systemctl", "--user", "list-units", "--type=service", "--all", "--no-legend", "--no-pager", "--plain"],
                text=True,
                stderr=subprocess.DEVNULL,
                timeout=4,
            )
            for line in sout.splitlines():
                parts = line.split(None, 4)
                if len(parts) >= 4:
                    active_map[parts[0]] = parts[2]
        except Exception:
            pass

    for unit in sorted(set(user_enabled)):
        items.append({
            "id": "unit:" + unit,
            "name": unit[:-8],
            "detail": unit,
            "source": "systemd --user",
            "enabled": True,
            "active": active_map.get(unit, "inactive"),
            "toggleable": True,
            "unit": unit,
        })

    # 3. XDG Autostart entries (user overrides /etc)
    xdg = {}
    for dpath in ("/etc/xdg/autostart", os.path.expanduser("~/.config/autostart")):
        if not os.path.isdir(dpath):
            continue
        try:
            for fn in sorted(os.listdir(dpath)):
                if not fn.endswith(".desktop"):
                    continue
                ent = parse_desktop_entry(os.path.join(dpath, fn))
                if ent is not None:
                    xdg[fn] = ent
        except OSError:
            pass

    for fn in sorted(xdg.keys()):
        ent = xdg[fn]
        items.append({
            "id": "xdg:" + fn,
            "name": ent["name"] or fn[:-8],
            "detail": ent["exec"] or fn,
            "source": "XDG Autostart",
            "enabled": not ent["hidden"],
            "active": "disabled" if ent["hidden"] else "enabled",
            "toggleable": False,
            "unit": "",
        })

    emit({"type": "startup", "items": items})


def cmd_service_action(action, unit):
    if action not in ALLOWED_ACTIONS or not UNIT_RE.match(unit):
        emit({"type": "action", "ok": False, "error": "Invalid action or unit name"})
        return
    try:
        res = subprocess.run(
            ["systemctl", "--user", action, unit],
            capture_output=True,
            text=True,
            timeout=6,
        )
        if res.returncode == 0:
            emit({"type": "action", "ok": True, "action": action, "unit": unit})
        else:
            err = (res.stderr or res.stdout or "Command failed").strip().splitlines()
            emit({"type": "action", "ok": False, "error": err[0] if err else "Failed"})
    except Exception as exc:
        emit({"type": "action", "ok": False, "error": str(exc)})


def main():
    args = sys.argv[1:]
    if not args:
        emit({"type": "error", "error": "Missing command"})
        return
    cmd = args[0]
    if cmd == "connections":
        cmd_connections()
    elif cmd == "services":
        cmd_services(args[1] if len(args) > 1 else "user")
    elif cmd == "startup":
        cmd_startup()
    elif cmd == "service-action" and len(args) >= 3:
        cmd_service_action(args[1], args[2])
    else:
        emit({"type": "error", "error": "Unknown command"})


if __name__ == "__main__":
    main()
