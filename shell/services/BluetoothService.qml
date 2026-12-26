pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Bluetooth
import Quickshell.Io
import Quickshell.Services.UPower
import "../config"

// Pure Bluetooth state backed by Quickshell.Bluetooth, UPower HID battery, and nova-bt-helper.py.
Singleton {
    id: root

    signal connectivityNotify(string appName, string iconName, string title, string body)

    readonly property var btAdapter: Bluetooth.defaultAdapter
    readonly property bool btEnabled: !!(btAdapter && btAdapter.enabled)
    readonly property bool btDiscovering: !!(btAdapter && btAdapter.discovering)
    property bool btPanelOpen: false
    property int btRefreshTick: 0

    Timer {
        id: btRefreshTimer
        interval: 1200
        repeat: true
        running: root.btPanelOpen && root.btEnabled
        onTriggered: root.btRefreshTick += 1
    }

    Timer {
        id: btPostEnableScanTimer
        interval: 450
        repeat: false
        onTriggered: {
            if (root.btPanelOpen && root.btEnabled) root.requestBtScan();
        }
    }

    onBtEnabledChanged: {
        if (root.btEnabled && root.btPanelOpen) {
            btPostEnableScanTimer.restart();
        } else if (!root.btEnabled && btAdapter) {
            btAdapter.pairable = false;
        }
    }

    function setBtDiscovering(enabled) {
        if (btAdapter) {
            const on = !!(enabled && btAdapter.enabled);
            btAdapter.discovering = on;
            if (!on) btAdapter.pairable = false;
        }
    }

    onBtPanelOpenChanged: {
        if (!root.btPanelOpen && btAdapter) {
            btAdapter.pairable = false;
        }
    }

    function requestBtScan() {
        if (!root.btEnabled) return;
        if (btAdapter) btAdapter.pairable = true;
        root.setBtDiscovering(true);
        root.btRefreshTick += 1;
    }

    // ---- Bluetooth Actions (via nova-bt-helper.py / BlueZ Agent1) ----
    property string btBusyAddress: ""
    property string btBusyAction: ""
    property string btStatusError: ""

    Timer {
        id: btErrClearTimer
        interval: 5500
        repeat: false
        onTriggered: root.btStatusError = ""
    }

    Process {
        id: btActionProc
        running: false
        stdout: SplitParser {
            onRead: data => {
                const line = String(data || "").trim();
                if (!line) return;
                if (line.indexOf("STATUS:") === 0) {
                    root.btBusyAction = line.slice(7);
                } else if (line.indexOf("ERROR:") === 0) {
                    root.btStatusError = line.slice(6) || "Bluetooth operation failed";
                    btErrClearTimer.restart();
                }
            }
        }
        onExited: (code) => {
            root.btBusyAddress = "";
            root.btBusyAction = "";
            if (btAdapter) btAdapter.pairable = false;
            if (code !== 0 && root.btStatusError.length === 0) {
                root.btStatusError = "Bluetooth operation failed";
                btErrClearTimer.restart();
            }
            root.btRefreshTick += 1;
        }
    }

    function _runBtHelper(action, dev, initialLabel) {
        if (!dev || btActionProc.running) return;
        const addr = String(dev.address || "").trim();
        if (!addr) return;
        btErrClearTimer.stop();
        root.btStatusError = "";
        root.btBusyAddress = addr;
        root.btBusyAction = initialLabel;
        btActionProc.command = ["python3", Config.scriptPath("nova-bt-helper.py"), action, addr];
        btActionProc.running = true;
    }

    function btPairAndConnect(dev) {
        if (btAdapter) btAdapter.pairable = true;
        _runBtHelper("pair", dev, "Pairing…");
    }

    function btConnect(dev) {
        _runBtHelper("connect", dev, "Connecting…");
    }

    function btDisconnect(dev) {
        _runBtHelper("disconnect", dev, "Disconnecting…");
    }

    function btForget(dev) {
        _runBtHelper("forget", dev, "Removing…");
    }

    function _normBtKey(raw) {
        return String(raw || "").toLowerCase().replace(/[:\-_\s]+/g, "");
    }

    function btDeviceBattery(dev) {
        if (!dev) return -1;
        if (dev.batteryAvailable) {
            const raw = Number(dev.battery);
            if (!isNaN(raw) && raw >= 0) {
                const pct = raw <= 1.0 ? Math.round(raw * 100) : Math.round(raw);
                return Math.max(0, Math.min(100, pct));
            }
        }
        if (!dev.connected) return -1;
        const addrKey = _normBtKey(dev.address);
        const nameKey = _normBtKey(dev.name || dev.deviceName);
        const uDevs = UPower.devices.values;
        for (let i = 0; i < uDevs.length; i++) {
            const u = uDevs[i];
            if (!u || !u.ready || u.isLaptopBattery) continue;
            if (u.type === UPowerDeviceType.LinePower || u.type === UPowerDeviceType.Unknown) continue;
            const pathKey = _normBtKey(u.nativePath);
            const modelKey = _normBtKey(u.model);
            const addrMatch = addrKey.length >= 6 && pathKey.includes(addrKey);
            const modelMatch = nameKey.length >= 3 && modelKey.length > 0 && modelKey === nameKey;
            if ((addrMatch || modelMatch) && Number(u.percentage) > 0) {
                const upRaw = Number(u.percentage);
                const upPct = upRaw <= 1.0 ? Math.round(upRaw * 100) : Math.round(upRaw);
                return Math.max(0, Math.min(100, upPct));
            }
        }
        return -1;
    }

    function btBatteryIcon(pct) {
        if (pct <= 15) return "󰁺";
        if (pct <= 35) return "󰁼";
        if (pct <= 60) return "󰁾";
        if (pct <= 85) return "󰂀";
        return "󰁹";
    }

    function btDeviceIcon(dev) {
        const ico = String((dev && dev.icon) || "").toLowerCase();
        if (ico.includes("headphone") || ico.includes("headset")) return "󰋋";
        if (ico.includes("audio") || ico.includes("speaker")) return "󰓃";
        if (ico.includes("gaming") || ico.includes("joystick")) return "󰊗";
        if (ico.includes("mouse")) return "󰍽";
        if (ico.includes("keyboard")) return "󰌌";
        if (ico.includes("phone")) return "󰏲";
        if (ico.includes("computer") || ico.includes("laptop")) return "󰌢";
        return "󰂯";
    }

    readonly property var btConnectedDevice: {
        const devs = Bluetooth.devices.values;
        for (let i = 0; i < devs.length; i++) {
            const d = devs[i];
            if (d && d.connected) return d;
        }
        return null;
    }

    readonly property int btConnectedCount: {
        const devs = Bluetooth.devices.values;
        let count = 0;
        for (let i = 0; i < devs.length; i++) {
            if (devs[i] && devs[i].connected) count++;
        }
        return count;
    }

    readonly property string btConnectedName: {
        const d = btConnectedDevice;
        return d ? String(d.name || d.deviceName || "Device") : "";
    }

    readonly property var btDevices: {
        const _c = root.btConnectedName;
        const _d = root.btDiscovering;
        const _t = root.btRefreshTick;
        const _open = root.btPanelOpen;
        if (!btAdapter) return [];
        const raw = Bluetooth.devices.values;
        const macRe = /^([0-9a-f]{2}[:\-_]){5}[0-9a-f]{2}$/i;
        const devRe = /^dev_[0-9a-f_]+$/i;
        const seen = ({});
        const list = [];
        for (let i = 0; i < raw.length; i++) {
            const d = raw[i];
            if (!d) continue;
            const addrKey = _normBtKey(d.address);
            if (addrKey.length > 0 && seen[addrKey]) continue;
            const known = !!(d.connected || d.paired || d.bonded || d.pairing);
            if (!known) {
                if (!btDiscovering && !_open) continue;
                const label = String(d.name || d.deviceName || "").trim();
                if (label.length === 0 || macRe.test(label) || devRe.test(label)) continue;
            }
            if (addrKey.length > 0) seen[addrKey] = true;
            list.push(d);
        }
        list.sort((a, b) => {
            if (!!a.connected !== !!b.connected) return a.connected ? -1 : 1;
            const aBusy = !!(a.pairing || a.state === BluetoothDeviceState.Connecting || a.state === BluetoothDeviceState.Disconnecting);
            const bBusy = !!(b.pairing || b.state === BluetoothDeviceState.Connecting || b.state === BluetoothDeviceState.Disconnecting);
            if (aBusy !== bBusy) return aBusy ? -1 : 1;
            const aPaired = !!(a.paired || a.bonded);
            const bPaired = !!(b.paired || b.bonded);
            if (aPaired !== bPaired) return aPaired ? -1 : 1;
            const aSig = (typeof a.signalStrength === "number") ? a.signalStrength : ((typeof a.rssi === "number") ? a.rssi : -999);
            const bSig = (typeof b.signalStrength === "number") ? b.signalStrength : ((typeof b.rssi === "number") ? b.rssi : -999);
            if (aSig > -999 && bSig > -999 && Math.abs(bSig - aSig) > 0.001) return bSig - aSig;
            const aName = String(a.name || a.deviceName || a.address || "");
            const bName = String(b.name || b.deviceName || b.address || "");
            return aName.localeCompare(bName);
        });
        return list;
    }

    function toggleBluetooth() {
        if (btAdapter) btAdapter.enabled = !btAdapter.enabled;
    }

    // ---- Connectivity transition notifications ----
    property bool _notifReady: false
    property var _lastBtConnectedMap: ({})

    function _buildBtConnectedMap() {
        const map = ({});
        const devs = Bluetooth.devices.values;
        for (let i = 0; i < devs.length; i++) {
            const d = devs[i];
            if (!d || !d.connected) continue;
            const key = _normBtKey(d.address || d.dbusPath || d.name || String(i));
            if (!key) continue;
            map[key] = {
                name: String(d.name || d.deviceName || d.address || "Bluetooth device"),
                bat: root.btDeviceBattery(d)
            };
        }
        return map;
    }

    readonly property string btConnectedSignature: {
        const devs = Bluetooth.devices.values;
        const connectedKeys = [];
        for (let i = 0; i < devs.length; i++) {
            const d = devs[i];
            if (d && d.connected) {
                connectedKeys.push(_normBtKey(d.address || d.dbusPath || d.name || String(i)));
            }
        }
        connectedKeys.sort();
        return connectedKeys.join(",");
    }

    Timer {
        id: notifInitTimer
        interval: 2800
        repeat: false
        running: true
        onTriggered: {
            root._lastBtConnectedMap = root._buildBtConnectedMap();
            root._notifReady = true;
        }
    }

    Timer {
        id: btNotifDebounce
        interval: 400
        repeat: false
        onTriggered: root._checkBtNotif()
    }

    onBtConnectedSignatureChanged: {
        if (root._notifReady) btNotifDebounce.restart();
    }

    function _checkBtNotif() {
        const curMap = root._buildBtConnectedMap();
        const prevMap = root._lastBtConnectedMap || ({});

        const curKeys = Object.keys(curMap);
        for (let i = 0; i < curKeys.length; i++) {
            const k = curKeys[i];
            if (!prevMap[k]) {
                const info = curMap[k];
                const body = info.bat >= 0 ? (info.name + " (" + info.bat + "%)") : info.name;
                root.connectivityNotify("Bluetooth", "bluetooth-active", "Bluetooth Connected", body);
            }
        }

        const prevKeys = Object.keys(prevMap);
        for (let i = 0; i < prevKeys.length; i++) {
            const k = prevKeys[i];
            if (!curMap[k]) {
                root.connectivityNotify("Bluetooth", "bluetooth-disabled", "Bluetooth Disconnected", prevMap[k].name);
            }
        }

        root._lastBtConnectedMap = curMap;
    }
}
