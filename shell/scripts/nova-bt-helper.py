#!/usr/bin/env python3
"""
NOVA Bluetooth helper — reliable BlueZ D-Bus Agent1 pairing, trusting,
connecting, disconnecting, and forgetting without needing blueman-applet.

Usage:
  nova-bt-helper.py --check
  nova-bt-helper.py pair <MAC>
  nova-bt-helper.py connect <MAC>
  nova-bt-helper.py disconnect <MAC>
  nova-bt-helper.py forget <MAC>
"""

import os
import re
import subprocess
import sys
import time

import dbus
import dbus.mainloop.glib
import dbus.service
from gi.repository import GLib

AGENT_IFACE = "org.bluez.Agent1"
AGENT_MGR_IFACE = "org.bluez.AgentManager1"
ADAPTER_IFACE = "org.bluez.Adapter1"
DEVICE_IFACE = "org.bluez.Device1"
PROPS_IFACE = "org.freedesktop.DBus.Properties"
OBJ_MGR_IFACE = "org.freedesktop.DBus.ObjectManager"


def emit(prefix: str, msg: str) -> None:
    print(f"{prefix}:{msg}", flush=True)


def norm_mac(raw: str) -> str:
    return re.sub(r"[^0-9a-fA-F]", "", raw or "").lower()


def notify(title: str, body: str) -> None:
    try:
        subprocess.Popen(
            ["notify-send", "-a", "NOVA Bluetooth", title, body],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )
    except Exception:
        pass


def map_bt_error(err: Exception, fallback: str = "Bluetooth operation failed") -> str:
    name = ""
    msg = str(err)
    if isinstance(err, dbus.DBusException):
        name = err.get_dbus_name() or ""
        msg = err.get_dbus_message() or msg
    low = (name + " " + msg).lower()

    if "authenticationcanceled" in low or "canceled" in low or "cancelled" in low:
        return "Pairing canceled"
    if "authenticationfailed" in low or "authenticationrejected" in low:
        return "Pairing rejected — put device in pairing mode"
    if "authenticationtimeout" in low:
        return "Pairing timed out — try again"
    if "doesnotexist" in low or "unknownobject" in low:
        return "Device out of range — scan again"
    if "inprogress" in low:
        return "Already in progress — wait a moment"
    if "br-connection-page-timeout" in low or "page-timeout" in low:
        return "Connection timed out — make sure device is on"
    if "br-connection-refused" in low or "connection refused" in low:
        return "Connection refused by device"
    if "not available" in low or "notready" in low:
        return "Bluetooth adapter not ready"
    if "failed" in low and "timeout" in low:
        return "Connection timed out — make sure device is on"
    if msg and len(msg) <= 72:
        return msg
    return fallback


def is_transient_connect_error(err: Exception) -> bool:
    low = str(err).lower()
    if isinstance(err, dbus.DBusException):
        low += " " + (err.get_dbus_name() or "").lower()
    return any(
        k in low
        for k in (
            "br-connection-page-timeout",
            "page-timeout",
            "inprogress",
            "br-connection-canceled",
            "resource temporarily unavailable",
            "software caused connection abort",
            "timeout",
        )
    )


def device_display_name(bus: dbus.SystemBus, dev_path: str) -> str:
    try:
        props = dbus.Interface(bus.get_object("org.bluez", dev_path), PROPS_IFACE)
        for key in ("Alias", "Name", "Address"):
            val = props.Get(DEVICE_IFACE, key)
            if val:
                return str(val)
    except Exception:
        pass
    return "Bluetooth device"


class NovaBtAgent(dbus.service.Object):
    """Temporary BlueZ Agent1 registered only during active pair/connect calls."""

    def __init__(self, bus: dbus.SystemBus, path: str):
        super().__init__(bus, path)
        self.bus = bus
        self.path = path

    @dbus.service.method(AGENT_IFACE, in_signature="", out_signature="")
    def Release(self):
        return None

    @dbus.service.method(AGENT_IFACE, in_signature="os", out_signature="")
    def AuthorizeService(self, device, uuid):
        return None

    @dbus.service.method(AGENT_IFACE, in_signature="o", out_signature="s")
    def RequestPinCode(self, device):
        return "0000"

    @dbus.service.method(AGENT_IFACE, in_signature="o", out_signature="u")
    def RequestPasskey(self, device):
        return dbus.UInt32(0)

    @dbus.service.method(AGENT_IFACE, in_signature="ouq", out_signature="")
    def DisplayPasskey(self, device, passkey, entered):
        name = device_display_name(self.bus, str(device))
        notify("Pairing Passkey", f"Enter {int(passkey):06d} on {name}")

    @dbus.service.method(AGENT_IFACE, in_signature="os", out_signature="")
    def DisplayPinCode(self, device, pincode):
        name = device_display_name(self.bus, str(device))
        notify("Pairing PIN", f"Enter PIN {pincode} on {name}")

    @dbus.service.method(AGENT_IFACE, in_signature="ou", out_signature="")
    def RequestConfirmation(self, device, passkey):
        name = device_display_name(self.bus, str(device))
        notify("Bluetooth Pairing", f"Confirming {int(passkey):06d} with {name}")
        return None

    @dbus.service.method(AGENT_IFACE, in_signature="o", out_signature="")
    def RequestAuthorization(self, device):
        return None

    @dbus.service.method(AGENT_IFACE, in_signature="", out_signature="")
    def Cancel(self):
        return None


def find_adapter_and_device(bus: dbus.SystemBus, target_mac: str = ""):
    om = dbus.Interface(bus.get_object("org.bluez", "/"), OBJ_MGR_IFACE)
    objects = om.GetManagedObjects()
    adapter_path = None
    device_path = None
    want = norm_mac(target_mac)

    for path, ifaces in objects.items():
        if adapter_path is None and ADAPTER_IFACE in ifaces:
            adapter_path = str(path)
        if want and DEVICE_IFACE in ifaces:
            addr = str(ifaces[DEVICE_IFACE].get("Address", ""))
            if norm_mac(addr) == want:
                device_path = str(path)
                dev_adapter = str(ifaces[DEVICE_IFACE].get("Adapter", ""))
                if dev_adapter:
                    adapter_path = dev_adapter
    return adapter_path, device_path


def register_agent(bus: dbus.SystemBus):
    agent_path = f"/org/nova/bt_agent_{os.getpid()}"
    agent = NovaBtAgent(bus, agent_path)
    mgr = dbus.Interface(bus.get_object("org.bluez", "/org/bluez"), AGENT_MGR_IFACE)
    mgr.RegisterAgent(agent_path, "DisplayYesNo")
    try:
        mgr.RequestDefaultAgent(agent_path)
    except dbus.DBusException:
        pass
    return mgr, agent, agent_path


def unregister_agent(mgr, agent, agent_path: str) -> None:
    try:
        mgr.UnregisterAgent(agent_path)
    except Exception:
        pass
    try:
        agent.remove_from_connection()
    except Exception:
        pass


def ensure_adapter_ready(bus: dbus.SystemBus, adapter_path: str, pairable: bool = False) -> None:
    props = dbus.Interface(bus.get_object("org.bluez", adapter_path), PROPS_IFACE)
    if not bool(props.Get(ADAPTER_IFACE, "Powered")):
        props.Set(ADAPTER_IFACE, "Powered", dbus.Boolean(True))
        time.sleep(0.35)
    if pairable:
        try:
            props.Set(ADAPTER_IFACE, "PairableTimeout", dbus.UInt32(180))
            props.Set(ADAPTER_IFACE, "Pairable", dbus.Boolean(True))
        except dbus.DBusException:
            pass


def stop_discovery_if_running(bus: dbus.SystemBus, adapter_path: str) -> None:
    try:
        props = dbus.Interface(bus.get_object("org.bluez", adapter_path), PROPS_IFACE)
        if bool(props.Get(ADAPTER_IFACE, "Discovering")):
            adapter = dbus.Interface(bus.get_object("org.bluez", adapter_path), ADAPTER_IFACE)
            adapter.StopDiscovery()
            time.sleep(0.25)
    except Exception:
        pass


def run_async_pair_and_connect(bus: dbus.SystemBus, dev_path: str, do_pair: bool) -> int:
    dev_obj = bus.get_object("org.bluez", dev_path)
    dev_iface = dbus.Interface(dev_obj, DEVICE_IFACE)
    dev_props = dbus.Interface(dev_obj, PROPS_IFACE)
    loop = GLib.MainLoop()
    state = {"rc": 0, "done": False, "retried": False, "timer_id": None}

    def finish(rc: int, prefix: str, msg: str) -> None:
        if state["done"]:
            return
        state["done"] = True
        if state["timer_id"] is not None:
            try:
                GLib.source_remove(state["timer_id"])
            except Exception:
                pass
            state["timer_id"] = None
        state["rc"] = rc
        emit(prefix, msg)
        loop.quit()

    def reset_timeout(seconds: int, message: str) -> None:
        if state["timer_id"] is not None:
            try:
                GLib.source_remove(state["timer_id"])
            except Exception:
                pass

        def on_timeout():
            state["timer_id"] = None
            finish(1, "ERROR", message)
            return False

        state["timer_id"] = GLib.timeout_add_seconds(seconds, on_timeout)

    def do_connect() -> None:
        if state["done"]:
            return
        emit("STATUS", "Connecting…")
        reset_timeout(20, "Connection timed out — make sure device is on")

        def on_conn_ok():
            finish(0, "OK", "Connected")

        def on_conn_err(err):
            if state["done"]:
                return
            if not state["retried"] and is_transient_connect_error(err):
                state["retried"] = True
                emit("STATUS", "Retrying…")

                def retry_cb():
                    do_connect()
                    return False

                GLib.timeout_add(900, retry_cb)
                return
            finish(1, "ERROR", map_bt_error(err, "Connection failed"))

        dev_iface.Connect(
            reply_handler=on_conn_ok,
            error_handler=on_conn_err,
            timeout=18,
        )

    def trust_then_connect() -> None:
        if state["done"]:
            return
        emit("STATUS", "Trusting…")
        try:
            dev_props.Set(DEVICE_IFACE, "Trusted", dbus.Boolean(True))
        except Exception:
            pass

        def after_delay():
            do_connect()
            return False

        GLib.timeout_add(450, after_delay)

    def start_pair() -> None:
        emit("STATUS", "Pairing…")
        reset_timeout(30, "Pairing timed out — put device in pairing mode")

        def on_pair_ok():
            trust_then_connect()

        def on_pair_err(err):
            low = str(err).lower()
            if isinstance(err, dbus.DBusException):
                low += " " + (err.get_dbus_name() or "").lower()
            if "alreadyexists" in low or "already paired" in low:
                trust_then_connect()
                return
            finish(1, "ERROR", map_bt_error(err, "Pairing failed"))

        dev_iface.Pair(
            reply_handler=on_pair_ok,
            error_handler=on_pair_err,
            timeout=28,
        )

    if do_pair:
        already_paired = False
        try:
            already_paired = bool(dev_props.Get(DEVICE_IFACE, "Paired"))
        except Exception:
            pass
        if already_paired:
            GLib.idle_add(lambda: (trust_then_connect(), False)[1])
        else:
            GLib.idle_add(lambda: (start_pair(), False)[1])
    else:
        GLib.idle_add(lambda: (trust_then_connect(), False)[1])

    loop.run()
    return state["rc"]


def cmd_check() -> int:
    dbus.mainloop.glib.DBusGMainLoop(set_as_default=True)
    bus = dbus.SystemBus()
    adapter_path, _ = find_adapter_and_device(bus)
    if not adapter_path:
        emit("ERROR", "No Bluetooth adapter found")
        return 1
    mgr, agent, agent_path = register_agent(bus)
    try:
        emit("OK", "ready")
        return 0
    finally:
        unregister_agent(mgr, agent, agent_path)


def main() -> int:
    if len(sys.argv) < 2:
        emit("ERROR", "Usage: nova-bt-helper.py <--check|pair|connect|disconnect|forget> [MAC]")
        return 1

    action = sys.argv[1].strip().lower()
    if action == "--check":
        try:
            return cmd_check()
        except Exception as exc:
            emit("ERROR", map_bt_error(exc, "Bluetooth D-Bus check failed"))
            return 1

    if len(sys.argv) < 3:
        emit("ERROR", "Missing device address")
        return 1

    mac = sys.argv[2].strip()
    dbus.mainloop.glib.DBusGMainLoop(set_as_default=True)
    bus = dbus.SystemBus()

    try:
        adapter_path, dev_path = find_adapter_and_device(bus, mac)
    except Exception as exc:
        emit("ERROR", map_bt_error(exc, "Could not query BlueZ"))
        return 1

    if not adapter_path:
        emit("ERROR", "No Bluetooth adapter found")
        return 1
    if not dev_path:
        emit("ERROR", "Device out of range — scan again")
        return 1

    if action == "disconnect":
        emit("STATUS", "Disconnecting…")
        try:
            dev = dbus.Interface(bus.get_object("org.bluez", dev_path), DEVICE_IFACE)
            dev.Disconnect(timeout=10)
            emit("OK", "Disconnected")
            return 0
        except Exception as exc:
            emit("ERROR", map_bt_error(exc, "Disconnect failed"))
            return 1

    if action == "forget":
        emit("STATUS", "Removing…")
        try:
            adapter = dbus.Interface(bus.get_object("org.bluez", adapter_path), ADAPTER_IFACE)
            adapter.RemoveDevice(dev_path, timeout=10)
            emit("OK", "Removed")
            return 0
        except Exception as exc:
            emit("ERROR", map_bt_error(exc, "Could not remove device"))
            return 1

    if action not in ("pair", "connect"):
        emit("ERROR", f"Unknown action: {action}")
        return 1

    mgr = None
    agent = None
    agent_path = ""
    try:
        ensure_adapter_ready(bus, adapter_path, pairable=(action == "pair"))
        if action == "pair":
            stop_discovery_if_running(bus, adapter_path)
        mgr, agent, agent_path = register_agent(bus)
        return run_async_pair_and_connect(bus, dev_path, do_pair=(action == "pair"))
    except Exception as exc:
        emit("ERROR", map_bt_error(exc))
        return 1
    finally:
        if mgr is not None and agent is not None:
            unregister_agent(mgr, agent, agent_path)


if __name__ == "__main__":
    raise SystemExit(main())
