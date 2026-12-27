#!/usr/bin/env python3
"""Lazy on-demand helper for NOVA Monitor:
- nvme-smart
- proc-details <pid>
- set-affinity <pid> <csv_cores>
"""

import json
import os
import subprocess
import sys

from _nova_common import c_locale_env


def emit(obj):
    sys.stdout.write(json.dumps(obj, separators=(",", ":")) + "\n")
    sys.stdout.flush()


def _read_small(path, limit=4096):
    try:
        with open(path, "r", encoding="utf-8", errors="replace") as f:
            return f.read(limit).strip()
    except OSError:
        return ""


def _busctl_prop(obj_path, iface, prop):
    try:
        out = subprocess.check_output(
            ["busctl", "get-property", "--json=short", "org.freedesktop.UDisks2", obj_path, iface, prop],
            text=True,
            stderr=subprocess.DEVNULL,
            timeout=3,
            env=c_locale_env(),
        )
        return json.loads(out).get("data")
    except Exception:
        return None


def cmd_nvme_smart():
    env = c_locale_env()
    try:
        tree_out = subprocess.check_output(
            ["busctl", "tree", "--list", "org.freedesktop.UDisks2"],
            text=True,
            stderr=subprocess.DEVNULL,
            timeout=3,
            env=env,
        )
        drives = [ln.strip() for ln in tree_out.splitlines() if ln.strip().startswith("/org/freedesktop/UDisks2/drives/")]
    except Exception as exc:
        emit({"type": "nvme-smart", "ok": False, "error": f"UDisks2 unavailable: {exc}"})
        return

    iface = "org.freedesktop.UDisks2.NVMe.Controller"
    target = None
    attrs = None
    for drv in drives:
        try:
            out = subprocess.check_output(
                ["busctl", "call", "--json=short", "org.freedesktop.UDisks2", drv, iface, "SmartGetAttributes", "a{sv}", "0"],
                text=True,
                stderr=subprocess.DEVNULL,
                timeout=3,
                env=env,
            )
            parsed = json.loads(out)
            data_list = parsed.get("data")
            if isinstance(data_list, list) and data_list and isinstance(data_list[0], dict):
                target = drv
                attrs = data_list[0]
                break
        except Exception:
            continue

    if not target or not attrs:
        emit({"type": "nvme-smart", "ok": False, "error": "No NVMe SMART controller found"})
        return

    def aval(key, default=0):
        item = attrs.get(key)
        if isinstance(item, dict):
            return item.get("data", default)
        return default

    pct_used = int(aval("percent_used", 0) or 0)
    avail_spare = int(aval("avail_spare", 100) or 0)
    total_read_bytes = int(aval("total_data_read", 0) or 0)
    total_written_bytes = int(aval("total_data_written", 0) or 0)
    power_cycles = int(aval("power_cycles", 0) or 0)
    unsafe_shutdowns = int(aval("unsafe_shutdowns", 0) or 0)
    media_errors = int(aval("media_errors", 0) or 0)

    temp_k = _busctl_prop(target, iface, "SmartTemperature")
    temp_c = int(round(float(temp_k) - 273.15)) if temp_k is not None else 0
    if temp_c <= 0:
        temps = aval("temp_sensors", [])
        if isinstance(temps, list) and temps and int(temps[0]) > 200:
            temp_c = int(round(float(temps[0]) - 273.15))

    poh = _busctl_prop(target, iface, "SmartPowerOnHours")
    selftest = _busctl_prop(target, iface, "SmartSelftestStatus") or ""
    crit_warn = _busctl_prop(target, iface, "SmartCriticalWarning")
    crit_list = crit_warn if isinstance(crit_warn, list) else []

    emit({
        "type": "nvme-smart",
        "ok": True,
        "model": _read_small("/sys/class/nvme/nvme0/model"),
        "firmware": _read_small("/sys/class/nvme/nvme0/firmware_rev"),
        "healthPct": max(0, min(100, 100 - pct_used)),
        "percentUsed": pct_used,
        "availSpare": avail_spare,
        "tempC": temp_c,
        "powerOnHours": int(poh or 0),
        "powerCycles": power_cycles,
        "totalReadTb": round(total_read_bytes / 1e12, 2),
        "totalWrittenTb": round(total_written_bytes / 1e12, 2),
        "mediaErrors": media_errors,
        "unsafeShutdowns": unsafe_shutdowns,
        "selftestStatus": str(selftest),
        "criticalWarning": ",".join(str(x) for x in crit_list) if crit_list else "",
    })


def _classify_fd(target):
    if target.startswith("socket:"):
        return "socket"
    if target.startswith("pipe:"):
        return "pipe"
    if target.startswith("anon_inode:"):
        return "anon"
    if target.startswith("/dev/"):
        return "dev"
    return "file"


def cmd_proc_details(pid_str):
    try:
        pid = int(pid_str)
    except ValueError:
        emit({"type": "proc-details", "ok": False, "error": "Invalid PID"})
        return
    if pid <= 0 or not os.path.isdir(f"/proc/{pid}"):
        emit({"type": "proc-details", "ok": False, "pid": pid, "error": "Process not found"})
        return

    cpu_count = os.cpu_count() or 1
    affinity = []
    try:
        affinity = sorted(os.sched_getaffinity(pid))
    except OSError:
        affinity = []

    ppid = 0
    state = "S"
    rss_kb = 0
    swap_kb = 0
    status_txt = _read_small(f"/proc/{pid}/status", 8192)
    for ln in status_txt.splitlines():
        if ln.startswith("PPid:"):
            try:
                ppid = int(ln[5:].strip())
            except ValueError:
                pass
        elif ln.startswith("State:"):
            state = ln[6:].strip()
        elif ln.startswith("VmRSS:"):
            parts = ln[6:].split()
            if parts:
                try:
                    rss_kb = int(parts[0])
                except ValueError:
                    pass
        elif ln.startswith("VmSwap:"):
            parts = ln[7:].split()
            if parts:
                try:
                    swap_kb = int(parts[0])
                except ValueError:
                    pass

    exe = ""
    cwd = ""
    try:
        exe = os.readlink(f"/proc/{pid}/exe")
    except OSError:
        pass
    try:
        cwd = os.readlink(f"/proc/{pid}/cwd")
    except OSError:
        pass
    cmdline = ""
    try:
        with open(f"/proc/{pid}/cmdline", "rb") as f:
            raw = f.read(1024)
        cmdline = raw.replace(b"\x00", b" ").decode("utf-8", errors="replace").strip()
    except OSError:
        pass

    threads = []
    total_threads = 0
    task_dir = f"/proc/{pid}/task"
    try:
        tids = [int(x) for x in os.listdir(task_dir) if x.isdigit()]
        total_threads = len(tids)
        for tid in tids[:120]:
            tname = _read_small(f"{task_dir}/{tid}/comm", 128)
            tstat = _read_small(f"{task_dir}/{tid}/stat", 512)
            tstate = "S"
            ticks = 0
            rp = tstat.rfind(")")
            if rp > 0 and rp + 2 < len(tstat):
                fields = tstat[rp + 2:].split()
                if len(fields) >= 13:
                    tstate = fields[0]
                    try:
                        ticks = int(fields[11]) + int(fields[12])
                    except ValueError:
                        ticks = 0
            threads.append({"tid": tid, "name": tname or str(tid), "state": tstate, "cpuTicks": ticks})
        threads.sort(key=lambda t: (-t["cpuTicks"], t["tid"]))
        threads = threads[:40]
    except OSError:
        pass

    fds = []
    total_fds = 0
    fd_dir = f"/proc/{pid}/fd"
    try:
        entries = sorted((int(x) for x in os.listdir(fd_dir) if x.isdigit()))
        total_fds = len(entries)
        for fdn in entries[:120]:
            try:
                tgt = os.readlink(f"{fd_dir}/{fdn}")
            except OSError:
                continue
            kind = _classify_fd(tgt)
            fds.append({"fd": fdn, "kind": kind, "target": tgt})
            if len(fds) >= 50:
                break
    except OSError:
        pass

    ports = []
    marker = f"pid={pid},"
    marker_end = f"pid={pid})"
    try:
        out = subprocess.check_output(
            ["ss", "-tunapH"],
            text=True,
            stderr=subprocess.DEVNULL,
            timeout=3,
            env=c_locale_env(),
        )
        for ln in out.splitlines():
            if marker not in ln and marker_end not in ln:
                continue
            cols = ln.split()
            if len(cols) < 6:
                continue
            proto, pstate, local, remote = cols[0].upper(), cols[1].upper(), cols[4], cols[5]
            port = 0
            if ":" in local:
                try:
                    port = int(local.rsplit(":", 1)[1])
                except ValueError:
                    port = 0
            ports.append({"proto": proto, "state": pstate, "local": local, "remote": remote, "port": port})
        ports.sort(key=lambda x: (0 if x["state"] == "LISTEN" else 1, x["port"]))
    except Exception:
        pass

    emit({
        "type": "proc-details",
        "ok": True,
        "pid": pid,
        "ppid": ppid,
        "state": state,
        "rssKb": rss_kb,
        "swapKb": swap_kb,
        "cpuCount": cpu_count,
        "affinity": affinity,
        "threads": threads,
        "totalThreads": total_threads,
        "fds": fds,
        "totalFds": total_fds,
        "ports": ports[:40],
        "exe": exe,
        "cwd": cwd,
        "cmdline": cmdline,
    })


def cmd_set_affinity(pid_str, cores_csv):
    try:
        pid = int(pid_str)
    except ValueError:
        emit({"type": "affinity-action", "ok": False, "error": "Invalid PID"})
        return
    if pid <= 1:
        emit({"type": "affinity-action", "ok": False, "error": "Refusing to change affinity for PID <= 1"})
        return
    cpu_count = os.cpu_count() or 1
    cores = set()
    for part in str(cores_csv or "").split(","):
        part = part.strip()
        if not part:
            continue
        try:
            c = int(part)
        except ValueError:
            emit({"type": "affinity-action", "ok": False, "error": f"Invalid core: {part}"})
            return
        if 0 <= c < cpu_count:
            cores.add(c)
    if not cores:
        emit({"type": "affinity-action", "ok": False, "error": "Select at least one CPU core"})
        return
    try:
        os.sched_setaffinity(pid, cores)
        emit({"type": "affinity-action", "ok": True, "pid": pid, "affinity": sorted(cores)})
    except OSError as exc:
        emit({"type": "affinity-action", "ok": False, "pid": pid, "error": str(exc)})


def main():
    args = sys.argv[1:]
    if not args:
        emit({"type": "error", "error": "Missing command"})
        return
    cmd = args[0]
    if cmd == "nvme-smart":
        cmd_nvme_smart()
    elif cmd == "proc-details" and len(args) >= 2:
        cmd_proc_details(args[1])
    elif cmd == "set-affinity" and len(args) >= 3:
        cmd_set_affinity(args[1], args[2])
    else:
        emit({"type": "error", "error": "Unknown command"})


if __name__ == "__main__":
    main()
