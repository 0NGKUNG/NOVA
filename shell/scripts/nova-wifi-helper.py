#!/usr/bin/env python3
"""
NOVA Wi-Fi helper — reliable NetworkManager (nmcli) connect, PSK connect,
disconnect, and forget with clean status output for Quickshell.

Usage:
  nova-wifi-helper.py --check
  nova-wifi-helper.py connect <SSID>
  NOVA_WIFI_PSK=... nova-wifi-helper.py connect-psk <SSID>
  nova-wifi-helper.py disconnect [IFACE]
  nova-wifi-helper.py forget <SSID>
"""

import os
import shutil
import subprocess
import sys


def emit(prefix: str, msg: str) -> None:
    print(f"{prefix}:{msg}", flush=True)


def run_nm(args: list[str], timeout: int = 30) -> subprocess.CompletedProcess:
    return subprocess.run(
        ["nmcli", *args],
        capture_output=True,
        text=True,
        timeout=timeout,
    )


def find_wifi_profiles(ssid: str) -> list[str]:
    """Return all saved 802-11-wireless profile UUIDs matching the given SSID."""
    res = run_nm(["-t", "-f", "UUID,TYPE", "connection", "show"], timeout=10)
    if res.returncode != 0:
        return []
    uuids: list[str] = []
    for line in res.stdout.splitlines():
        if not line:
            continue
        parts = line.split(":", 1)
        if len(parts) != 2:
            continue
        uuid, ctype = parts[0].strip(), parts[1].strip()
        if ctype != "802-11-wireless" or not uuid:
            continue
        ssid_res = run_nm(
            ["-g", "802-11-wireless.ssid", "connection", "show", "uuid", uuid],
            timeout=10,
        )
        if ssid_res.returncode == 0 and ssid_res.stdout.strip() == ssid:
            uuids.append(uuid)
    return uuids


def active_wifi_iface() -> str:
    res = run_nm(["-t", "-f", "DEVICE,TYPE,STATE", "device"], timeout=10)
    if res.returncode != 0:
        return ""
    for line in res.stdout.splitlines():
        parts = line.split(":")
        if len(parts) >= 3 and parts[1] == "wifi" and parts[2].startswith("connected"):
            return parts[0].strip()
    return ""


def is_secrets_error(text: str) -> bool:
    low = (text or "").lower()
    return any(
        k in low
        for k in (
            "secrets were required",
            "no suitable",
            "802-11-wireless-security",
            "key-mgmt",
            "password",
            "passphrase",
            "wrong",
            "invalid secret",
            "authentication",
            "supplicant failed",
        )
    )


def delete_profiles(uuids: list[str]) -> None:
    for uuid in uuids:
        try:
            run_nm(["connection", "delete", "uuid", uuid], timeout=10)
        except Exception:
            pass


def cmd_check() -> int:
    if not shutil.which("nmcli"):
        emit("ERROR", "nmcli not installed")
        return 1
    res = run_nm(["general", "status"], timeout=10)
    if res.returncode != 0:
        emit("ERROR", (res.stderr or "NetworkManager unavailable").strip())
        return 1
    emit("OK", "ready")
    return 0


def cmd_connect(ssid: str) -> int:
    emit("STATUS", "Connecting…")
    uuids = find_wifi_profiles(ssid)
    if uuids:
        res = run_nm(["--wait", "20", "connection", "up", "uuid", uuids[0]], timeout=25)
        out = ((res.stdout or "") + "\n" + (res.stderr or "")).strip()
        if res.returncode == 0:
            emit("OK", "Connected")
            return 0
        if is_secrets_error(out):
            emit("NEED_PSK", ssid)
            return 2
        emit("ERROR", out.splitlines()[-1] if out else "Connection failed")
        return 1

    res = run_nm(["--wait", "20", "device", "wifi", "connect", ssid], timeout=25)
    out = ((res.stdout or "") + "\n" + (res.stderr or "")).strip()
    if res.returncode == 0:
        emit("OK", "Connected")
        return 0
    if is_secrets_error(out):
        emit("NEED_PSK", ssid)
        return 2
    emit("ERROR", out.splitlines()[-1] if out else "Connection failed")
    return 1


def cmd_connect_psk(ssid: str) -> int:
    psk = os.environ.get("NOVA_WIFI_PSK", "")
    if not psk:
        emit("ERROR", "Enter a password")
        return 1

    emit("STATUS", "Connecting…")
    old_uuids = find_wifi_profiles(ssid)
    if old_uuids:
        delete_profiles(old_uuids)

    res = run_nm(
        ["--wait", "25", "device", "wifi", "connect", ssid, "password", psk],
        timeout=30,
    )
    out = ((res.stdout or "") + "\n" + (res.stderr or "")).strip()
    if res.returncode == 0:
        emit("OK", "Connected")
        return 0

    low = out.lower()
    if is_secrets_error(out) or "timeout" in low or "timed out" in low:
        # Remove half-created failed profile so next try starts cleanly
        delete_profiles(find_wifi_profiles(ssid))
        emit("AUTH_FAILED", "Wrong password or authentication failed")
        return 2

    emit("ERROR", out.splitlines()[-1] if out else "Connection failed")
    return 1


def cmd_disconnect(iface: str) -> int:
    emit("STATUS", "Disconnecting…")
    target = iface.strip() or active_wifi_iface()
    if not target:
        emit("ERROR", "No active Wi-Fi interface found")
        return 1
    res = run_nm(["device", "disconnect", target], timeout=12)
    out = ((res.stdout or "") + "\n" + (res.stderr or "")).strip()
    if res.returncode == 0:
        emit("OK", "Disconnected")
        return 0
    emit("ERROR", out.splitlines()[-1] if out else "Disconnect failed")
    return 1


def cmd_forget(ssid: str) -> int:
    emit("STATUS", "Forgetting…")
    uuids = find_wifi_profiles(ssid)
    if not uuids:
        emit("OK", "Forgotten")
        return 0
    delete_profiles(uuids)
    emit("OK", "Forgotten")
    return 0


def main() -> int:
    if len(sys.argv) < 2:
        emit("ERROR", "Usage: nova-wifi-helper.py <--check|connect|connect-psk|disconnect|forget> [arg]")
        return 1

    action = sys.argv[1].strip().lower()
    try:
        if action == "--check":
            return cmd_check()
        if action == "disconnect":
            return cmd_disconnect(sys.argv[2] if len(sys.argv) >= 3 else "")
        if len(sys.argv) < 3:
            emit("ERROR", "Missing SSID")
            return 1
        ssid = sys.argv[2]
        if action == "connect":
            return cmd_connect(ssid)
        if action == "connect-psk":
            return cmd_connect_psk(ssid)
        if action == "forget":
            return cmd_forget(ssid)
        emit("ERROR", f"Unknown action: {action}")
        return 1
    except subprocess.TimeoutExpired:
        emit("ERROR", "Wi-Fi request timed out")
        return 1
    except Exception as exc:
        emit("ERROR", str(exc)[:72] or "Wi-Fi helper failed")
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
