#!/usr/bin/env python3
"""
NOVA Wi-Fi helper — NetworkManager D-Bus connect, PSK connect,
disconnect, and forget with zero argv secret leakage.

Usage:
  nova-wifi-helper.py --check
  nova-wifi-helper.py connect <SSID>
  NOVA_WIFI_PSK=... nova-wifi-helper.py connect-psk <SSID>
  nova-wifi-helper.py disconnect [IFACE]
  nova-wifi-helper.py forget <SSID>
"""

from __future__ import annotations

import copy
import os
import re
import sys
import time
import uuid as uuid_mod

import dbus

from _nova_common import log_err

NM_BUS = "org.freedesktop.NetworkManager"
NM_PATH = "/org/freedesktop/NetworkManager"
NM_SETTINGS_PATH = "/org/freedesktop/NetworkManager/Settings"
NM_IFACE = "org.freedesktop.NetworkManager"
SETTINGS_IFACE = "org.freedesktop.NetworkManager.Settings"
CONN_IFACE = "org.freedesktop.NetworkManager.Settings.Connection"
DEV_IFACE = "org.freedesktop.NetworkManager.Device"
WIFI_IFACE = "org.freedesktop.NetworkManager.Device.Wireless"
AP_IFACE = "org.freedesktop.NetworkManager.AccessPoint"
AC_IFACE = "org.freedesktop.NetworkManager.Connection.Active"
PROPS_IFACE = "org.freedesktop.DBus.Properties"

NM_DEVICE_TYPE_WIFI = 2
NM_AC_STATE_ACTIVATING = 1
NM_AC_STATE_ACTIVATED = 2
NM_AC_STATE_DEACTIVATING = 3
NM_AC_STATE_DEACTIVATED = 4

# ActiveConnectionStateReason values related to auth / secrets
SECRET_FAIL_REASONS = {
    7,   # NM_ACTIVE_CONNECTION_STATE_REASON_NO_SECRETS
    10,  # NM_ACTIVE_CONNECTION_STATE_REASON_LOGIN_FAILED
}

IFACE_RE = re.compile(r"^[A-Za-z0-9._:-]+$")


def emit(prefix: str, msg: str) -> None:
    print(f"{prefix}:{msg}", flush=True)


def ssid_bytes_to_str(raw) -> str:
    try:
        return bytes(int(b) for b in raw).decode("utf-8", errors="replace")
    except Exception:
        return ""


def str_to_ssid_bytes(ssid: str) -> dbus.Array:
    return dbus.Array([dbus.Byte(b) for b in ssid.encode("utf-8")], signature="y")


def get_bus() -> dbus.SystemBus:
    return dbus.SystemBus()


def find_wifi_device(bus: dbus.SystemBus, preferred_iface: str = "") -> str:
    nm = dbus.Interface(bus.get_object(NM_BUS, NM_PATH), NM_IFACE)
    fallback = ""
    for dev_path in nm.GetDevices():
        props = dbus.Interface(bus.get_object(NM_BUS, dev_path), PROPS_IFACE)
        if int(props.Get(DEV_IFACE, "DeviceType")) != NM_DEVICE_TYPE_WIFI:
            continue
        iface = str(props.Get(DEV_IFACE, "Interface"))
        if preferred_iface and iface == preferred_iface:
            return str(dev_path)
        if not fallback:
            fallback = str(dev_path)
    return fallback


def find_active_wifi_device(bus: dbus.SystemBus, preferred_iface: str = "") -> str:
    nm = dbus.Interface(bus.get_object(NM_BUS, NM_PATH), NM_IFACE)
    for dev_path in nm.GetDevices():
        props = dbus.Interface(bus.get_object(NM_BUS, dev_path), PROPS_IFACE)
        if int(props.Get(DEV_IFACE, "DeviceType")) != NM_DEVICE_TYPE_WIFI:
            continue
        iface = str(props.Get(DEV_IFACE, "Interface"))
        if preferred_iface and iface != preferred_iface:
            continue
        state = int(props.Get(DEV_IFACE, "State"))
        if state >= 100 or str(props.Get(DEV_IFACE, "ActiveConnection")) != "/":
            return str(dev_path)
    return ""


def find_wifi_profiles(bus: dbus.SystemBus, ssid: str) -> list[tuple[str, dict]]:
    settings_mgr = dbus.Interface(bus.get_object(NM_BUS, NM_SETTINGS_PATH), SETTINGS_IFACE)
    matches: list[tuple[str, dict]] = []
    for path in settings_mgr.ListConnections():
        try:
            conn = dbus.Interface(bus.get_object(NM_BUS, path), CONN_IFACE)
            cfg = conn.GetSettings()
            if str(cfg.get("connection", {}).get("type", "")) != "802-11-wireless":
                continue
            w = cfg.get("802-11-wireless", {})
            if ssid_bytes_to_str(w.get("ssid", [])) == ssid:
                matches.append((str(path), cfg))
        except dbus.DBusException as exc:
            log_err(f"skipping unreadable NM profile {path}: {exc}")
    return matches


def find_best_ap(bus: dbus.SystemBus, dev_path: str, ssid: str) -> tuple[str, int]:
    wifi = dbus.Interface(bus.get_object(NM_BUS, dev_path), WIFI_IFACE)
    best_path = "/"
    best_strength = -1
    best_flags = 0
    for ap_path in wifi.GetAllAccessPoints():
        try:
            props = dbus.Interface(bus.get_object(NM_BUS, ap_path), PROPS_IFACE)
            ap_ssid = ssid_bytes_to_str(props.Get(AP_IFACE, "Ssid"))
            if ap_ssid != ssid:
                continue
            strength = int(props.Get(AP_IFACE, "Strength"))
            if strength > best_strength:
                best_strength = strength
                best_path = str(ap_path)
                best_flags = int(props.Get(AP_IFACE, "Flags")) | int(props.Get(AP_IFACE, "WpaFlags")) | int(props.Get(AP_IFACE, "RsnFlags"))
        except dbus.DBusException:
            continue
    return best_path, best_flags


def wait_for_activation(bus: dbus.SystemBus, ac_path: str, timeout_s: float = 25.0) -> tuple[str, str]:
    """Return ('ok'|'secrets'|'timeout'|'error', detail)."""
    deadline = time.monotonic() + timeout_s
    while time.monotonic() < deadline:
        try:
            props = dbus.Interface(bus.get_object(NM_BUS, ac_path), PROPS_IFACE)
            state = int(props.Get(AC_IFACE, "State"))
            if state == NM_AC_STATE_ACTIVATED:
                return "ok", "Connected"
            if state == NM_AC_STATE_DEACTIVATED:
                reason = 0
                try:
                    reason = int(props.Get(AC_IFACE, "StateReason"))
                except dbus.DBusException:
                    reason = 0
                if reason in SECRET_FAIL_REASONS:
                    return "secrets", "Wrong password or authentication failed"
                return "error", f"Connection failed (reason {reason})" if reason else "Connection failed"
        except dbus.DBusException:
            # ActiveConnection disappears once deactivated; check if device actually connected
            return "secrets", "Authentication failed or connection dropped"
        time.sleep(0.25)
    return "timeout", "Connection timed out"


def is_secrets_dbus_err(err: Exception) -> bool:
    low = str(err).lower()
    if isinstance(err, dbus.DBusException):
        low += " " + (err.get_dbus_name() or "").lower()
    return any(
        k in low
        for k in ("nosecrets", "secret", "password", "auth", "key-mgmt", "security")
    )


def map_nm_err(err: Exception, fallback: str = "Connection failed") -> str:
    msg = str(err)
    if isinstance(err, dbus.DBusException):
        msg = err.get_dbus_message() or msg
    msg = msg.strip().splitlines()[-1] if msg.strip() else fallback
    return msg[:96]


def cmd_check() -> int:
    bus = get_bus()
    props = dbus.Interface(bus.get_object(NM_BUS, NM_PATH), PROPS_IFACE)
    props.Get(NM_IFACE, "State")
    emit("OK", "ready")
    return 0


def cmd_connect(ssid: str) -> int:
    emit("STATUS", "Connecting…")
    bus = get_bus()
    nm = dbus.Interface(bus.get_object(NM_BUS, NM_PATH), NM_IFACE)
    dev_path = find_wifi_device(bus)
    if not dev_path:
        emit("ERROR", "No Wi-Fi adapter found")
        return 1

    ap_path, sec_flags = find_best_ap(bus, dev_path, ssid)
    profiles = find_wifi_profiles(bus, ssid)
    if profiles:
        conn_path = profiles[0][0]
        try:
            ac_path = str(nm.ActivateConnection(conn_path, dev_path, ap_path))
        except dbus.DBusException as exc:
            if is_secrets_dbus_err(exc):
                emit("NEED_PSK", ssid)
                return 2
            emit("ERROR", map_nm_err(exc))
            return 1
        status, msg = wait_for_activation(bus, ac_path, timeout_s=20.0)
        if status == "ok":
            emit("OK", msg)
            return 0
        if status == "secrets":
            emit("NEED_PSK", ssid)
            return 2
        emit("ERROR", msg)
        return 1

    # No saved profile: if AP requires security, ask UI for PSK immediately
    if sec_flags != 0:
        emit("NEED_PSK", ssid)
        return 2

    # Open network
    cfg = dbus.Dictionary({
        "connection": dbus.Dictionary({
            "id": ssid,
            "type": "802-11-wireless",
            "uuid": str(uuid_mod.uuid4()),
            "autoconnect": dbus.Boolean(True),
        }, signature="sv"),
        "802-11-wireless": dbus.Dictionary({
            "ssid": str_to_ssid_bytes(ssid),
            "mode": "infrastructure",
        }, signature="sv"),
    }, signature="sa{sv}")
    try:
        _cpath, ac_path = nm.AddAndActivateConnection(cfg, dev_path, ap_path)
    except dbus.DBusException as exc:
        if is_secrets_dbus_err(exc):
            emit("NEED_PSK", ssid)
            return 2
        emit("ERROR", map_nm_err(exc))
        return 1
    status, msg = wait_for_activation(bus, str(ac_path), timeout_s=20.0)
    if status == "ok":
        emit("OK", msg)
        return 0
    if status == "secrets":
        emit("NEED_PSK", ssid)
        return 2
    emit("ERROR", msg)
    return 1


def _strip_empty_ipv4_ipv6_addresses(cfg: dict) -> dict:
    # NM Update() rejects some read-only/legacy fields if passed back verbatim
    cleaned = copy.deepcopy(cfg)
    for sec in ("ipv4", "ipv6"):
        if sec in cleaned:
            cleaned[sec].pop("addresses", None)
            cleaned[sec].pop("routes", None)
            cleaned[sec].pop("address-data", None)
            cleaned[sec].pop("route-data", None)
    return cleaned


def cmd_connect_psk(ssid: str) -> int:
    psk = os.environ.get("NOVA_WIFI_PSK", "")
    if not psk:
        emit("ERROR", "Enter a password")
        return 1

    emit("STATUS", "Connecting…")
    bus = get_bus()
    nm = dbus.Interface(bus.get_object(NM_BUS, NM_PATH), NM_IFACE)
    dev_path = find_wifi_device(bus)
    if not dev_path:
        emit("ERROR", "No Wi-Fi adapter found")
        return 1

    ap_path, _sec_flags = find_best_ap(bus, dev_path, ssid)
    profiles = find_wifi_profiles(bus, ssid)

    # Create a new profile first so existing working profiles are NOT destroyed before auth succeeds.
    if profiles:
        existing_path, existing_cfg = profiles[0]
        conn_obj = dbus.Interface(bus.get_object(NM_BUS, existing_path), CONN_IFACE)
        prev_cfg = None
        try:
            prev_cfg = copy.deepcopy(existing_cfg)
            updated = _strip_empty_ipv4_ipv6_addresses(existing_cfg)
            sec = dict(updated.get("802-11-wireless-security", {}))
            sec["key-mgmt"] = "wpa-psk"
            sec["psk"] = psk
            updated["802-11-wireless-security"] = dbus.Dictionary(sec, signature="sv")
            conn_obj.Update(updated)
            ac_path = str(nm.ActivateConnection(existing_path, dev_path, ap_path))
        except dbus.DBusException as exc:
            if prev_cfg is not None:
                try:
                    conn_obj.Update(_strip_empty_ipv4_ipv6_addresses(prev_cfg))
                except dbus.DBusException as r_exc:
                    log_err(f"failed to restore previous Wi-Fi profile: {r_exc}")
            if is_secrets_dbus_err(exc):
                emit("AUTH_FAILED", "Wrong password or authentication failed")
                return 2
            emit("ERROR", map_nm_err(exc))
            return 1

        status, msg = wait_for_activation(bus, ac_path, timeout_s=25.0)
        if status == "ok":
            emit("OK", msg)
            return 0
        if status == "secrets":
            # Restore prior profile instead of deleting a possibly valid saved config
            if prev_cfg is not None:
                try:
                    conn_obj.Update(_strip_empty_ipv4_ipv6_addresses(prev_cfg))
                except dbus.DBusException as r_exc:
                    log_err(f"failed to restore previous Wi-Fi profile: {r_exc}")
            emit("AUTH_FAILED", "Wrong password or authentication failed")
            return 2
        if status == "timeout":
            emit("ERROR", "Connection timed out")
            return 1
        emit("ERROR", msg)
        return 1

    # Fresh profile for new SSID
    cfg = dbus.Dictionary({
        "connection": dbus.Dictionary({
            "id": ssid,
            "type": "802-11-wireless",
            "uuid": str(uuid_mod.uuid4()),
            "autoconnect": dbus.Boolean(True),
        }, signature="sv"),
        "802-11-wireless": dbus.Dictionary({
            "ssid": str_to_ssid_bytes(ssid),
            "mode": "infrastructure",
        }, signature="sv"),
        "802-11-wireless-security": dbus.Dictionary({
            "key-mgmt": "wpa-psk",
            "psk": psk,
        }, signature="sv"),
    }, signature="sa{sv}")
    try:
        new_cpath, ac_path = nm.AddAndActivateConnection(cfg, dev_path, ap_path)
    except dbus.DBusException as exc:
        if is_secrets_dbus_err(exc):
            emit("AUTH_FAILED", "Wrong password or authentication failed")
            return 2
        emit("ERROR", map_nm_err(exc))
        return 1

    status, msg = wait_for_activation(bus, str(ac_path), timeout_s=25.0)
    if status == "ok":
        emit("OK", msg)
        return 0
    if status == "secrets":
        # Remove only the newly created invalid profile
        try:
            dbus.Interface(bus.get_object(NM_BUS, str(new_cpath)), CONN_IFACE).Delete()
        except dbus.DBusException as d_exc:
            log_err(f"cleanup of invalid Wi-Fi profile failed: {d_exc}")
        emit("AUTH_FAILED", "Wrong password or authentication failed")
        return 2
    if status == "timeout":
        emit("ERROR", "Connection timed out")
        return 1
    emit("ERROR", msg)
    return 1


def cmd_disconnect(iface: str) -> int:
    emit("STATUS", "Disconnecting…")
    pref = iface.strip()
    if pref and not IFACE_RE.match(pref):
        emit("ERROR", "Invalid interface name")
        return 1
    bus = get_bus()
    dev_path = find_active_wifi_device(bus, pref)
    if not dev_path:
        emit("ERROR", "No active Wi-Fi interface found")
        return 1
    dev = dbus.Interface(bus.get_object(NM_BUS, dev_path), DEV_IFACE)
    dev.Disconnect()
    emit("OK", "Disconnected")
    return 0


def cmd_forget(ssid: str) -> int:
    emit("STATUS", "Forgetting…")
    bus = get_bus()
    profiles = find_wifi_profiles(bus, ssid)
    if not profiles:
        emit("OK", "Forgotten")
        return 0
    failed = 0
    for path, _cfg in profiles:
        try:
            dbus.Interface(bus.get_object(NM_BUS, path), CONN_IFACE).Delete()
        except dbus.DBusException as exc:
            failed += 1
            log_err(f"delete Wi-Fi profile {path} failed: {exc}")
    if failed == len(profiles):
        emit("ERROR", "Could not remove saved Wi-Fi profile")
        return 1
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
    except Exception as exc:
        log_err(f"{action} failed: {exc}")
        emit("ERROR", map_nm_err(exc, "Wi-Fi helper failed"))
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
