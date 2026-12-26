pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Bluetooth
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Networking
import Quickshell.Services.Pipewire
import Quickshell.Services.UPower
import "."

// Event-driven system state (zero polling loops for Hyprland, PipeWire, UPower, Network)
Singleton {
    id: root

    // ---- Fullscreen Detection (event-driven via Quickshell.Hyprland, zero polling) ----
    readonly property bool fullscreenActive: !!(Hyprland.focusedWorkspace && Hyprland.focusedWorkspace.hasFullscreen)

    function syncFullscreenState() {
        const fs = root.fullscreenActive;
        IslandState.fullscreenSuppressed = fs;
        NotifService.fullscreenSuppressed = fs;
        if (fs) {
            IslandState.clearTransient();
            NotifService.dismissToast();
            root.setWifiScanning(false);
            root.setBtDiscovering(false);
            if (IslandState.open) IslandState.close();
        }
    }

    onFullscreenActiveChanged: syncFullscreenState()

    // ---- Clock ----
    SystemClock {
        id: clock
        enabled: !root.fullscreenActive
        precision: SystemClock.Minutes
    }

    readonly property string clockText: Qt.formatDateTime(clock.date, "HH:mm  ·  ddd, MMM d")
    readonly property string timeText:  Qt.formatDateTime(clock.date, "HH:mm")
    readonly property string dateText:  Qt.formatDateTime(clock.date, "ddd, MMM d")

    // ---- Keyboard Layout (EN / TH, updated live via Hyprland rawEvent) ----
    property string keyboardLayout: "EN"

    function parseLayoutName(raw) {
        if (!raw) return "EN";
        const s = raw.toLowerCase();
        if (s.includes("thai")) return "TH";
        return "EN";
    }

    Process {
        id: initLayoutProc
        command: ["sh", "-c", "hyprctl devices -j | python3 -c 'import sys,json; k=[k for k in json.load(sys.stdin).get(\"keyboards\",[]) if k.get(\"main\")]; print(k[0].get(\"active_keymap\",\"\") if k else \"\")'"]
        running: true
        stdout: SplitParser {
            onRead: data => {
                const line = data.trim();
                if (line.length > 0) root.keyboardLayout = root.parseLayoutName(line);
            }
        }
    }

    Connections {
        target: Hyprland
        function onRawEvent(event) {
            if (event.name === "fullscreen"
                || event.name === "closewindow"
                || event.name === "movewindow"
                || event.name === "movewindowv2") {
                if (Hyprland.monitors.values.length > 0) Hyprland.refreshWorkspaces();
            }
            if (event.name === "activelayout") {
                const parts = event.data.split(",");
                if (parts.length >= 2) {
                    const nextLayout = root.parseLayoutName(parts.slice(1).join(","));
                    if (nextLayout !== root.keyboardLayout) {
                        root.keyboardLayout = nextLayout;
                        IslandState.showTransient("layout", 1250);
                    }
                }
            }
        }
    }

    function switchKeyboardLayout() {
        Quickshell.execDetached(["hyprctl", "switchxkblayout", "all", "next"]);
    }

    // ---- Audio (Native PipeWire) ----
    PwObjectTracker {
        objects: [ Pipewire.defaultAudioSink, Pipewire.defaultAudioSource ]
    }

    readonly property var defaultSink: Pipewire.defaultAudioSink
    readonly property bool audioReady: !!(defaultSink && defaultSink.audio)
    readonly property bool audioMuted: audioReady ? defaultSink.audio.muted : false
    readonly property var defaultSource: Pipewire.defaultAudioSource
    readonly property bool micReady: !!(defaultSource && defaultSource.audio)
    readonly property bool micMuted: micReady ? defaultSource.audio.muted : true
    readonly property bool micActive: micReady && !defaultSource.audio.muted
    readonly property int volumePercent: audioReady ? Math.round(defaultSink.audio.volume * 100) : 0

    onVolumePercentChanged: {
        if (audioReady) IslandState.showTransient("volume", 1350);
    }

    // Sound mute & active mic show permanently inside the collapsed notch until toggled off.

    readonly property string volumeIcon: {
        if (audioMuted || volumePercent === 0) return "󰖁";
        if (volumePercent < 35) return "󰕿";
        if (volumePercent < 70) return "󰖀";
        return "󰕾";
    }

    function adjustVolume(deltaPercent) {
        if (!audioReady) return;
        const next = Math.max(0.0, Math.min(1.0, defaultSink.audio.volume + deltaPercent / 100.0));
        defaultSink.audio.volume = next;
    }

    function toggleMute() {
        if (!audioReady) return;
        defaultSink.audio.muted = !defaultSink.audio.muted;
    }

    function toggleMicMute() {
        if (!micReady) return;
        defaultSource.audio.muted = !defaultSource.audio.muted;
    }

    function setVolumePercent(pct) {
        if (!audioReady) return;
        const clamped = Math.max(0, Math.min(100, Math.round(pct)));
        defaultSink.audio.volume = clamped / 100.0;
        if (clamped > 0 && defaultSink.audio.muted) {
            defaultSink.audio.muted = false;
        }
    }

    // ---- Brightness (brightnessctl, updated on demand when System tab opens) ----
    property int brightnessPercent: 50
    property bool _pendingBrightnessOsd: false

    Component.onCompleted: {
        syncFullscreenState();
        refreshBrightness();
        refreshNightLight();
        refreshPowerSaver();
        refreshChargeLimit();
        refreshAutoRotate();
        refreshAudioSinks();
        refreshDisplays();
        connNotifInitTimer.start();
    }

    Process {
        id: brightProc
        command: ["brightnessctl", "-m"]
        running: false
        stdout: SplitParser {
            onRead: data => {
                const parts = String(data || "").trim().split(",");
                if (parts.length >= 4) {
                    const val = parseInt(parts[3].replace("%", ""), 10);
                    if (!isNaN(val)) root.brightnessPercent = Math.max(0, Math.min(100, val));
                }
                if (root._pendingBrightnessOsd) {
                    root._pendingBrightnessOsd = false;
                    IslandState.showTransient("brightness", 1350);
                }
            }
        }
    }

    function refreshBrightness() {
        if (!brightProc.running) brightProc.running = true;
    }

    function triggerBrightnessOsd() {
        if (root.fullscreenActive) return;
        root._pendingBrightnessOsd = true;
        if (brightProc.running) {
            IslandState.showTransient("brightness", 1350);
        } else {
            refreshBrightness();
        }
    }

    function setBrightnessPercent(pct) {
        const clamped = Math.max(5, Math.min(100, Math.round(pct)));
        root.brightnessPercent = clamped;
        Quickshell.execDetached(["brightnessctl", "set", clamped + "%"]);
        if (!IslandState.open) IslandState.showTransient("brightness", 1350);
    }

    // ---- Network (Native Quickshell.Networking + active nmcli rescan) ----
    readonly property bool wifiEnabled: Networking.wifiEnabled
    property bool wifiPanelOpen: false
    property int wifiRefreshTick: 0
    property bool wifiRescanPending: false

    readonly property var wifiDevice: {
        const devs = Networking.devices.values;
        for (let i = 0; i < devs.length; i++) {
            const d = devs[i];
            if (d && d.type === DeviceType.Wifi) return d;
        }
        return null;
    }

    readonly property bool wifiScanning: !!(wifiDevice && wifiDevice.scannerEnabled)
    // Keep wifiDevice.scannerEnabled true while the Wi-Fi panel is open so unsaved APs stay listed;
    // drive the "Scanning" spinner/shimmer strictly from wifiRescanPending.
    readonly property bool wifiActivelyScanning: wifiRescanPending

    Process {
        id: nmRescanProc
        command: ["nmcli", "device", "wifi", "rescan"]
        running: false
        onExited: (code, status) => {
            root.wifiRefreshTick += 1;
            wifiRescanEndTimer.restart();
        }
    }

    Timer {
        id: wifiRescanEndTimer
        interval: 1800
        repeat: false
        onTriggered: {
            wifiRescanGuardTimer.stop();
            root.wifiRescanPending = false;
            root.wifiRefreshTick += 1;
        }
    }

    Timer {
        id: wifiRescanGuardTimer
        interval: 6500
        repeat: false
        onTriggered: {
            wifiRescanEndTimer.stop();
            root.wifiRescanPending = false;
            root.wifiRefreshTick += 1;
        }
    }

    Timer {
        id: wifiRefreshTimer
        interval: 1500
        repeat: true
        running: root.wifiPanelOpen && root.wifiEnabled
        onTriggered: root.wifiRefreshTick += 1
    }

    Timer {
        id: wifiPostEnableScanTimer
        interval: 550
        repeat: false
        onTriggered: {
            if (root.wifiPanelOpen && root.wifiEnabled) root.requestWifiRescan();
        }
    }

    onWifiEnabledChanged: {
        if (root.wifiEnabled && root.wifiPanelOpen) {
            wifiPostEnableScanTimer.restart();
        } else if (!root.wifiEnabled) {
            wifiRescanEndTimer.stop();
            wifiRescanGuardTimer.stop();
            root.wifiRescanPending = false;
        }
    }

    function setWifiScanning(enabled) {
        if (wifiDevice) wifiDevice.scannerEnabled = !!enabled;
        if (!enabled) {
            wifiRescanEndTimer.stop();
            wifiRescanGuardTimer.stop();
            root.wifiRescanPending = false;
        }
    }

    function requestWifiRescan() {
        if (!root.wifiEnabled) return;
        if (wifiDevice) wifiDevice.scannerEnabled = true;
        root.wifiRescanPending = true;
        root.wifiRefreshTick += 1;
        wifiRescanGuardTimer.restart();
        if (!nmRescanProc.running) nmRescanProc.running = true;
    }

    function toggleWifiScanning() {
        if (root.wifiRescanPending) {
            wifiRescanEndTimer.stop();
            wifiRescanGuardTimer.stop();
            root.wifiRescanPending = false;
        } else {
            root.requestWifiRescan();
        }
    }

    function disconnectWifi() {
        if (wifiDevice && wifiDevice.connected) wifiDevice.disconnect();
    }

    readonly property var activeNetDevice: {
        const devs = Networking.devices.values;
        for (let i = 0; i < devs.length; i++) {
            if (devs[i].connected && devs[i].type === DeviceType.Wired) return devs[i];
        }
        for (let i = 0; i < devs.length; i++) {
            if (devs[i].connected && devs[i].type === DeviceType.Wifi) return devs[i];
        }
        return null;
    }

    readonly property string wifiSsid: {
        const devs = Networking.devices.values;
        for (let i = 0; i < devs.length; i++) {
            const d = devs[i];
            if (d && d.type === DeviceType.Wifi && d.connected && d.networks) {
                const nets = d.networks.values;
                for (let j = 0; j < nets.length; j++) {
                    if (nets[j] && nets[j].connected && nets[j].name) return String(nets[j].name);
                }
            }
        }
        return "";
    }

    function wifiSignalPercent(net) {
        if (!net) return 0;
        const raw = Number(net.signalStrength || 0);
        const pct = raw <= 1.0 ? Math.round(raw * 100) : Math.round(raw);
        return Math.max(0, Math.min(100, pct));
    }

    function wifiSignalIcon(net) {
        const pct = wifiSignalPercent(net);
        if (pct >= 75) return "󰤨";
        if (pct >= 50) return "󰤥";
        if (pct >= 25) return "󰤢";
        if (pct > 0) return "󰤟";
        return "󰤯";
    }

    function wifiIsSecured(net) {
        if (!net) return false;
        return net.security !== WifiSecurityType.Open && net.security !== WifiSecurityType.Owe;
    }

    function wifiSecurityLabel(net) {
        if (!net) return "Open";
        const s = net.security;
        if (s === WifiSecurityType.Open || s === WifiSecurityType.Owe) return "Open";
        if (s === WifiSecurityType.Sae || s === WifiSecurityType.Wpa3SuiteB192) return "WPA3";
        if (s === WifiSecurityType.Wpa2Psk || s === WifiSecurityType.Wpa2Eap) return "WPA2";
        if (s === WifiSecurityType.WpaPsk || s === WifiSecurityType.WpaEap) return "WPA";
        return "Secured";
    }

    readonly property var wifiNetworks: {
        const _ssid = root.wifiSsid;
        const _wt = root.wifiRefreshTick;
        if (!wifiEnabled || !wifiDevice || !wifiDevice.networks) return [];
        const raw = wifiDevice.networks.values;
        const byName = ({});
        for (let i = 0; i < raw.length; i++) {
            const n = raw[i];
            if (!n) continue;
            const name = String(n.name || "").trim();
            if (name.length === 0) continue;
            const prev = byName[name];
            if (!prev) {
                byName[name] = n;
                continue;
            }
            if (n.connected && !prev.connected) {
                byName[name] = n;
            } else if (!prev.connected && n.stateChanging && !prev.stateChanging) {
                byName[name] = n;
            } else if (!prev.connected && !prev.stateChanging && Number(n.signalStrength || 0) > Number(prev.signalStrength || 0)) {
                byName[name] = n;
            }
        }
        const list = [];
        const keys = Object.keys(byName);
        for (let k = 0; k < keys.length; k++) {
            list.push(byName[keys[k]]);
        }
        list.sort((a, b) => {
            if (!!a.connected !== !!b.connected) return a.connected ? -1 : 1;
            if (!!a.stateChanging !== !!b.stateChanging) return a.stateChanging ? -1 : 1;
            if (!!a.known !== !!b.known) return a.known ? -1 : 1;
            const sigDiff = Number(b.signalStrength || 0) - Number(a.signalStrength || 0);
            if (Math.abs(sigDiff) > 0.001) return sigDiff;
            return String(a.name || "").localeCompare(String(b.name || ""));
        });
        return list;
    }

    // ---- Wi-Fi Actions (via nova-wifi-helper.py / nmcli) ----
    property string wifiBusySsid: ""
    property string wifiBusyAction: ""
    property string wifiStatusError: ""
    signal wifiNeedsPassword(string ssid, string reason)

    Timer {
        id: wifiErrClearTimer
        interval: 5000
        repeat: false
        onTriggered: root.wifiStatusError = ""
    }

    Process {
        id: wifiActionProc
        running: false
        stdout: SplitParser {
            onRead: data => {
                const line = String(data || "").trim();
                if (!line) return;
                if (line.indexOf("STATUS:") === 0) {
                    root.wifiBusyAction = line.slice(7);
                } else if (line.indexOf("NEED_PSK:") === 0) {
                    const ssid = line.slice(9);
                    root.wifiStatusError = "Password required";
                    wifiErrClearTimer.restart();
                    root.wifiNeedsPassword(ssid, "Password required");
                } else if (line.indexOf("AUTH_FAILED:") === 0) {
                    const msg = line.slice(12) || "Wrong password or authentication failed";
                    root.wifiStatusError = msg;
                    wifiErrClearTimer.restart();
                    if (root.wifiBusySsid) root.wifiNeedsPassword(root.wifiBusySsid, msg);
                } else if (line.indexOf("ERROR:") === 0) {
                    root.wifiStatusError = line.slice(6) || "Connection failed";
                    wifiErrClearTimer.restart();
                }
            }
        }
        onExited: (code, status) => {
            root.wifiBusySsid = "";
            root.wifiBusyAction = "";
            wifiActionProc.environment = ({});
            root.wifiRefreshTick += 1;
        }
    }

    function wifiConnect(net) {
        if (!net || wifiActionProc.running) return;
        const ssid = String(net.name || "").trim();
        if (!ssid) return;
        wifiErrClearTimer.stop();
        root.wifiStatusError = "";
        root.wifiBusySsid = ssid;
        root.wifiBusyAction = "Connecting…";
        wifiActionProc.environment = ({});
        wifiActionProc.command = [
            "python3",
            Quickshell.env("HOME") + "/.config/quickshell/nova/scripts/nova-wifi-helper.py",
            "connect",
            ssid
        ];
        wifiActionProc.running = true;
    }

    function wifiConnectWithPsk(ssid, psk) {
        const clean = String(ssid || "").trim();
        if (!clean || wifiActionProc.running) return;
        wifiErrClearTimer.stop();
        root.wifiStatusError = "";
        root.wifiBusySsid = clean;
        root.wifiBusyAction = "Connecting…";
        wifiActionProc.environment = ({ "NOVA_WIFI_PSK": String(psk || "") });
        wifiActionProc.command = [
            "python3",
            Quickshell.env("HOME") + "/.config/quickshell/nova/scripts/nova-wifi-helper.py",
            "connect-psk",
            clean
        ];
        wifiActionProc.running = true;
    }

    function wifiDisconnectNet(net) {
        if (wifiActionProc.running) return;
        const ssid = net ? String(net.name || "") : "";
        const iface = (wifiDevice && wifiDevice.name) ? String(wifiDevice.name) : "";
        wifiErrClearTimer.stop();
        root.wifiStatusError = "";
        root.wifiBusySsid = ssid;
        root.wifiBusyAction = "Disconnecting…";
        wifiActionProc.environment = ({});
        wifiActionProc.command = iface
            ? ["python3", Quickshell.env("HOME") + "/.config/quickshell/nova/scripts/nova-wifi-helper.py", "disconnect", iface]
            : ["python3", Quickshell.env("HOME") + "/.config/quickshell/nova/scripts/nova-wifi-helper.py", "disconnect"];
        wifiActionProc.running = true;
    }

    function wifiForgetNet(net) {
        if (!net || wifiActionProc.running) return;
        const ssid = String(net.name || "").trim();
        if (!ssid) return;
        wifiErrClearTimer.stop();
        root.wifiStatusError = "";
        root.wifiBusySsid = ssid;
        root.wifiBusyAction = "Forgetting…";
        wifiActionProc.environment = ({});
        wifiActionProc.command = [
            "python3",
            Quickshell.env("HOME") + "/.config/quickshell/nova/scripts/nova-wifi-helper.py",
            "forget",
            ssid
        ];
        wifiActionProc.running = true;
    }

    function toggleWifi() {
        Networking.wifiEnabled = !Networking.wifiEnabled;
    }

    readonly property bool networkConnected: activeNetDevice !== null
    readonly property bool isWired: activeNetDevice !== null && activeNetDevice.type === DeviceType.Wired
    readonly property string networkIcon: {
        if (!networkConnected) return "󰤭";
        if (isWired) return "󰈀";
        return "󰤨";
    }

    // ---- Bluetooth (Native Quickshell.Bluetooth + UPower HID Battery Fallback) ----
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
        onExited: (code, status) => {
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
        btActionProc.command = [
            "python3",
            Quickshell.env("HOME") + "/.config/quickshell/nova/scripts/nova-bt-helper.py",
            action,
            addr
        ];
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

    function toggleBtDiscovering() {
        if (btDiscovering) setBtDiscovering(false);
        else requestBtScan();
    }

    function _normBtKey(raw) {
        return String(raw || "").toLowerCase().replace(/[:\-_\s]+/g, "");
    }

    function btDeviceBattery(dev) {
        if (!dev) return -1;
        // 1. Primary: BlueZ Battery1 interface
        if (dev.batteryAvailable) {
            const raw = Number(dev.battery);
            if (!isNaN(raw) && raw >= 0) {
                const pct = raw <= 1.0 ? Math.round(raw * 100) : Math.round(raw);
                return Math.max(0, Math.min(100, pct));
            }
        }
        // 2. Fallback: Connected HID Bluetooth devices reporting battery via UPower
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

    readonly property int btConnectedBattery: btConnectedDevice ? btDeviceBattery(btConnectedDevice) : -1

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

    // ---- Battery & Power Profile (Native UPower) ----
    readonly property var battery: UPower.displayDevice
    readonly property bool hasBattery: !!(battery && battery.isLaptopBattery)
    readonly property int batteryPercent: hasBattery ? Math.round(battery.percentage * 100) : 100
    readonly property bool batteryCharging: hasBattery && battery.state === UPowerDeviceState.Charging
    readonly property bool batteryFull: hasBattery && battery.state === UPowerDeviceState.FullyCharged
    readonly property bool batteryWarning: hasBattery && !batteryCharging && batteryPercent <= 30 && batteryPercent > 15
    readonly property bool batteryCritical: hasBattery && !batteryCharging && batteryPercent <= 15

    readonly property string batteryIcon: {
        if (batteryCharging) return "󰂄";
        if (batteryFull) return "󰚥";
        if (batteryPercent <= 15) return "󰁺";
        if (batteryPercent <= 35) return "󰁼";
        if (batteryPercent <= 60) return "󰁾";
        if (batteryPercent <= 85) return "󰂀";
        return "󰁹";
    }

    // ---- Uni Power Saver preset (~/.config/hypr/scripts/power-saver.sh) ----
    property bool powerSaverActive: PowerProfiles.profile === PowerProfile.PowerSaver

    Process {
        id: powerSaverCheckProc
        command: ["sh", "-c", "\"$HOME/.config/hypr/scripts/power-saver.sh\" status"]
        running: false
        stdout: SplitParser {
            onRead: data => {
                const s = String(data || "").trim();
                if (s === "on") root.powerSaverActive = true;
                else if (s === "off") root.powerSaverActive = false;
            }
        }
    }

    Process {
        id: powerSaverToggleProc
        command: ["sh", "-c", "\"$HOME/.config/hypr/scripts/power-saver.sh\" toggle"]
        running: false
        onExited: {
            root.refreshPowerSaver();
            root.refreshBrightness();
        }
    }

    Timer {
        id: powerSaverVerifyTimer
        interval: 450
        repeat: false
        onTriggered: {
            root.refreshPowerSaver();
            root.refreshBrightness();
        }
    }

    Connections {
        target: PowerProfiles
        function onProfileChanged() {
            root.refreshPowerSaver();
            powerSaverVerifyTimer.restart();
        }
    }

    function refreshPowerSaver() {
        if (!powerSaverCheckProc.running) powerSaverCheckProc.running = true;
    }

    function togglePowerSaver() {
        if (powerSaverToggleProc.running) return;
        root.powerSaverActive = !root.powerSaverActive;
        powerSaverToggleProc.running = true;
    }

    // ---- Night Light (on-demand hyprsunset: 0 RAM/GPU when off) ----
    property bool nightLightEnabled: false
    property int nightLightTemp: 4000 // Kelvin (2500..6000)

    Process {
        id: nightLightCheckProc
        command: ["sh", "-c", "pgrep -x hyprsunset >/dev/null 2>&1 && echo ON || echo OFF"]
        running: false
        stdout: SplitParser {
            onRead: data => {
                const s = String(data || "").trim();
                if (s === "ON") root.nightLightEnabled = true;
                else if (s === "OFF") root.nightLightEnabled = false;
            }
        }
    }

    Timer {
        id: nightLightVerifyTimer
        interval: 350
        repeat: false
        onTriggered: root.refreshNightLight()
    }

    function refreshNightLight() {
        if (!nightLightCheckProc.running) nightLightCheckProc.running = true;
    }

    function setNightLight(enabled) {
        const want = !!enabled;
        root.nightLightEnabled = want;
        if (want) {
            const t = Math.max(2500, Math.min(6000, Math.round(root.nightLightTemp)));
            Quickshell.execDetached([
                "sh", "-c",
                "if pgrep -x hyprsunset >/dev/null 2>&1; then hyprctl hyprsunset temperature " + t + " >/dev/null 2>&1 || true; else hyprsunset -t " + t + " >/dev/null 2>&1 & fi"
            ]);
            nightLightVerifyTimer.restart();
        } else {
            nightLightVerifyTimer.stop();
            Quickshell.execDetached(["sh", "-c", "pkill -x hyprsunset >/dev/null 2>&1 || true"]);
        }
    }

    function toggleNightLight() {
        setNightLight(!root.nightLightEnabled);
    }

    function adjustNightLightTemp(deltaK) {
        const next = Math.max(2500, Math.min(6000, Math.round((root.nightLightTemp + deltaK) / 250) * 250));
        if (next === root.nightLightTemp) return;
        root.nightLightTemp = next;
        if (root.nightLightEnabled) {
            setNightLight(true);
        }
    }

    // ---- 80% Battery Charge Limit (hp-charge-limit-rs, no sudo needed for bypass) ----
    property bool chargeLimitEnabled: true    // true = 80% Cap active (bypass disabled)
    property bool chargeLimitAvailable: false // true when hp-charge-limit-rs.service is active

    Process {
        id: chargeLimitStatusProc
        command: ["hp-charge-limit-rs", "status"]
        running: false
        stdout: SplitParser {
            onRead: data => {
                const line = String(data || "").trim();
                if (/^bypass:\s*enabled/i.test(line)) {
                    root.chargeLimitEnabled = false;
                } else if (/^bypass:\s*disabled/i.test(line)) {
                    root.chargeLimitEnabled = true;
                } else if (line.indexOf("service:") === 0) {
                    root.chargeLimitAvailable = line.toLowerCase().indexOf("active") !== -1;
                }
            }
        }
    }

    Process {
        id: chargeLimitSetProc
        running: false
        onExited: (code, status) => root.refreshChargeLimit()
    }

    function refreshChargeLimit() {
        if (!chargeLimitStatusProc.running) chargeLimitStatusProc.running = true;
    }

    function setChargeLimit(enabled) {
        if (chargeLimitSetProc.running) return;
        const want = !!enabled;
        const arg = want ? "off" : "on";
        root.chargeLimitEnabled = want;
        // Polarity: bypass off = 80% Cap ON; bypass on = 100% Full / Cap OFF
        // Uses passwordless sudo if configured in /etc/sudoers.d/hp-charge-limit-rs, else falls back to pkexec
        chargeLimitSetProc.command = [
            "sh", "-c",
            "sudo -n /usr/bin/hp-charge-limit-rs bypass " + arg + " >/dev/null 2>&1 || pkexec /usr/bin/hp-charge-limit-rs bypass " + arg + " >/dev/null 2>&1"
        ];
        chargeLimitSetProc.running = true;
    }

    function toggleChargeLimit() {
        setChargeLimit(!root.chargeLimitEnabled);
    }

    // ---- Stay Awake (systemd-inhibit --what=idle, auto-releases when stopped) ----
    property bool stayAwakeEnabled: false

    Process {
        id: stayAwakeProc
        running: root.stayAwakeEnabled
        command: ["systemd-inhibit", "--what=idle", "--who=NOVA", "--why=Stay Awake", "sleep", "infinity"]
    }

    function setStayAwake(enabled) {
        root.stayAwakeEnabled = !!enabled;
    }

    function toggleStayAwake() {
        setStayAwake(!root.stayAwakeEnabled);
    }

    // ---- Auto-Rotate (auto-rotate.service for HP Envy x360 2-in-1) ----
    property bool autoRotateEnabled: false

    Process {
        id: autoRotateCheckProc
        command: ["systemctl", "--user", "is-active", "auto-rotate.service"]
        running: false
        stdout: SplitParser {
            onRead: data => {
                const s = String(data || "").trim();
                root.autoRotateEnabled = (s === "active");
            }
        }
    }

    Process {
        id: autoRotateSetProc
        running: false
        onExited: root.refreshAutoRotate()
    }

    function refreshAutoRotate() {
        if (!autoRotateCheckProc.running) autoRotateCheckProc.running = true;
    }

    function toggleAutoRotate() {
        if (autoRotateSetProc.running) return;
        const next = !root.autoRotateEnabled;
        root.autoRotateEnabled = next;
        autoRotateSetProc.command = ["systemctl", "--user", next ? "start" : "stop", "auto-rotate.service"];
        autoRotateSetProc.running = true;
    }

    // ---- Audio Output Switcher (native in-NOVA via pactl / PipeWire) ----
    property var audioSinks: []
    property string defaultSinkName: ""
    property string _audioSinksBuf: ""

    function _shortSinkLabel(rawDesc, rawName) {
        const d = String(rawDesc || "");
        const n = String(rawName || "").toLowerCase();
        if (n.indexOf("bluez_output") !== -1 || d.toLowerCase().indexOf("bluetooth") !== -1) {
            const clean = d.replace(/\(.*?\)/g, "").trim();
            return clean.length > 0 ? clean : "Bluetooth";
        }
        const hdmiMatch = d.match(/HDMI\s*\/?\s*DisplayPort\s*(\d*)/i) || n.match(/hdmi(\d*)/i);
        if (hdmiMatch) return "HDMI" + (hdmiMatch[1] ? (" " + hdmiMatch[1]) : "");
        if (n.indexOf("headphone") !== -1 || d.toLowerCase().indexOf("headphone") !== -1) return "Headphones";
        if (n.indexOf("headset") !== -1 || d.toLowerCase().indexOf("headset") !== -1) return "Headset";
        if (n.indexOf("speaker") !== -1 || d.toLowerCase().indexOf("speaker") !== -1) return "Speaker";
        const trimmed = d.replace(/^.*?(Controller|Audio)\s+/i, "").trim();
        return trimmed.length > 0 ? trimmed : "Output";
    }

    function audioSinkIcon(sink) {
        if (!sink) return "󰓃";
        const n = String(sink.name || "").toLowerCase();
        const l = String(sink.label || "").toLowerCase();
        if (n.indexOf("bluez") !== -1) return "󰋋";
        if (l.indexOf("headphone") !== -1 || l.indexOf("headset") !== -1) return "󰋋";
        if (l.indexOf("hdmi") !== -1 || n.indexOf("hdmi") !== -1) return "󰍹";
        return "󰓃";
    }

    readonly property string defaultSinkShortName: {
        for (let i = 0; i < audioSinks.length; i++) {
            if (audioSinks[i] && audioSinks[i].name === defaultSinkName) {
                return audioSinks[i].label;
            }
        }
        if (defaultSink && defaultSink.description) {
            return _shortSinkLabel(defaultSink.description, defaultSink.name);
        }
        return "Output";
    }

    Process {
        id: defaultSinkProc
        command: ["pactl", "get-default-sink"]
        running: false
        stdout: SplitParser {
            onRead: data => {
                const s = String(data || "").trim();
                if (s.length > 0) root.defaultSinkName = s;
            }
        }
        onExited: {
            if (!audioSinksProc.running) {
                root._audioSinksBuf = "";
                audioSinksProc.running = true;
            }
        }
    }

    Process {
        id: audioSinksProc
        command: ["pactl", "-f", "json", "list", "sinks"]
        running: false
        stdout: SplitParser {
            onRead: data => {
                root._audioSinksBuf += String(data || "");
            }
        }
        onExited: (code, status) => {
            try {
                const raw = JSON.parse(root._audioSinksBuf || "[]");
                const list = [];
                for (let i = 0; i < raw.length; i++) {
                    const s = raw[i];
                    if (!s || !s.name) continue;
                    const sName = String(s.name);
                    const isDef = sName === root.defaultSinkName;
                    // Skip disconnected outputs (e.g. unplugged HDMI/DP ports) unless currently selected
                    if (!isDef && Array.isArray(s.ports) && s.active_port) {
                        let unavailable = false;
                        for (let p = 0; p < s.ports.length; p++) {
                            const port = s.ports[p];
                            if (port && port.name === s.active_port && port.availability === "not available") {
                                unavailable = true;
                                break;
                            }
                        }
                        if (unavailable) continue;
                    }
                    const desc = String(s.description || sName);
                    list.push({
                        name: sName,
                        description: desc,
                        label: root._shortSinkLabel(desc, sName),
                        isDefault: isDef
                    });
                }
                root.audioSinks = list;
            } catch (e) {
                // Keep previous list on parse hiccup
            }
            root._audioSinksBuf = "";
        }
    }

    Process {
        id: setDefaultSinkProc
        running: false
        onExited: {
            audioSinkRefreshTimer.restart();
        }
    }

    Timer {
        id: audioSinkRefreshTimer
        interval: 250
        repeat: false
        onTriggered: root.refreshAudioSinks()
    }

    onDefaultSinkChanged: {
        audioSinkRefreshTimer.restart();
    }

    function refreshAudioSinks() {
        if (!defaultSinkProc.running) {
            defaultSinkProc.running = true;
        } else if (!audioSinksProc.running) {
            root._audioSinksBuf = "";
            audioSinksProc.running = true;
        }
    }

    function setDefaultAudioSink(sinkName) {
        const clean = String(sinkName || "").trim();
        if (!clean || setDefaultSinkProc.running) return;
        root.defaultSinkName = clean;
        setDefaultSinkProc.command = ["pactl", "set-default-sink", clean];
        setDefaultSinkProc.running = true;
    }

    // ---- Display Cast Mode Switcher (native in-NOVA via Hyprland Lua API) ----
    property var displays: []
    property string internalMonitorName: "eDP-1"
    property string externalMonitorName: ""
    property bool hasExternalMonitor: false
    property string displayCastMode: "laptop" // "laptop" | "extend" | "mirror" | "external"
    property string _displaysBuf: ""

    readonly property string displayCastLabel: {
        if (!hasExternalMonitor) return "Laptop";
        if (displayCastMode === "extend") return "Extend";
        if (displayCastMode === "mirror") return "Mirror";
        if (displayCastMode === "external") return "External";
        return "Laptop";
    }

    Process {
        id: displaysProc
        command: ["hyprctl", "monitors", "all", "-j"]
        running: false
        stdout: SplitParser {
            onRead: data => {
                root._displaysBuf += String(data || "");
            }
        }
        onExited: (code, status) => {
            try {
                const raw = JSON.parse(root._displaysBuf || "[]");
                const list = [];
                let internalMon = null;
                let externalMon = null;
                for (let i = 0; i < raw.length; i++) {
                    const m = raw[i];
                    if (!m || !m.name) continue;
                    const name = String(m.name);
                    list.push({
                        name: name,
                        width: Number(m.width || 0),
                        height: Number(m.height || 0),
                        refreshRate: Math.round(Number(m.refreshRate || 0)),
                        disabled: !!m.disabled,
                        mirrorOf: String(m.mirrorOf || "none")
                    });
                    if (name.indexOf("eDP") === 0) internalMon = m;
                    else if (!externalMon) externalMon = m;
                }
                root.displays = list;
                root.internalMonitorName = internalMon ? String(internalMon.name) : "eDP-1";
                root.externalMonitorName = externalMon ? String(externalMon.name) : "";
                root.hasExternalMonitor = externalMon !== null;

                if (!externalMon) {
                    root.displayCastMode = "laptop";
                } else if (internalMon && internalMon.disabled) {
                    root.displayCastMode = "external";
                } else if (externalMon.disabled) {
                    root.displayCastMode = "laptop";
                } else if (externalMon.mirrorOf && externalMon.mirrorOf !== "none") {
                    root.displayCastMode = "mirror";
                } else {
                    root.displayCastMode = "extend";
                }
            } catch (e) {
                // Keep previous state on parse hiccup
            }
            root._displaysBuf = "";
        }
    }

    Timer {
        id: displaysRefreshTimer
        interval: 450
        repeat: false
        onTriggered: root.refreshDisplays()
    }

    function refreshDisplays() {
        if (!displaysProc.running) {
            root._displaysBuf = "";
            displaysProc.running = true;
        }
    }

    function setDisplayCastMode(mode) {
        const m = String(mode || "laptop");
        const intName = root.internalMonitorName || "eDP-1";
        const extName = root.externalMonitorName;
        if (!/^[A-Za-z0-9._-]+$/.test(intName)) return;
        if (extName && !/^[A-Za-z0-9._-]+$/.test(extName)) return;
        const intMode = root.powerSaverActive ? "2880x1800@48" : "2880x1800@120";
        if (!extName && m !== "laptop") return;

        let lua = "";
        if (m === "laptop") {
            lua = "hl.monitor({ output = \"" + intName + "\", mode = \"" + intMode + "\", position = \"0x0\", scale = 2 })";
            if (extName) {
                lua += " hl.monitor({ output = \"" + extName + "\", disabled = true })";
            }
        } else if (m === "extend") {
            lua = "hl.monitor({ output = \"" + intName + "\", mode = \"" + intMode + "\", position = \"0x0\", scale = 2 }) "
                + "hl.monitor({ output = \"" + extName + "\", mode = \"preferred\", position = \"auto-right\", scale = 1 })";
        } else if (m === "mirror") {
            lua = "hl.monitor({ output = \"" + intName + "\", mode = \"" + intMode + "\", position = \"0x0\", scale = 2 }) "
                + "hl.monitor({ output = \"" + extName + "\", mode = \"preferred\", position = \"auto\", scale = 1, mirror = \"" + intName + "\" })";
        } else if (m === "external") {
            lua = "hl.monitor({ output = \"" + extName + "\", mode = \"preferred\", position = \"0x0\", scale = 1 }) "
                + "hl.monitor({ output = \"" + intName + "\", disabled = true })";
        } else {
            return;
        }
        root.displayCastMode = m;
        Quickshell.execDetached(["hyprctl", "eval", lua]);
        displaysRefreshTimer.restart();
    }

    // ---- Connectivity Notifications (Wi-Fi / Ethernet & Bluetooth connect / disconnect) ----
    property bool _connNotifReady: false
    property bool _lastNetConnected: false
    property string _lastWifiSsid: ""
    property bool _lastIsWired: false
    property var _lastBtConnectedMap: ({})

    function _sendConnNotif(appName, iconName, title, body) {
        Quickshell.execDetached(["notify-send", "-a", appName, "-i", iconName, title, body]);
    }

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

    // Reactive signature touching d.connected on every device so QML tracks all connect/disconnect transitions
    readonly property string btConnectedSignature: {
        const devs = Bluetooth.devices.values;
        const connectedKeys = [];
        for (let i = 0; i < devs.length; i++) {
            const d = devs[i];
            if (!d) continue;
            const isConn = !!d.connected;
            if (isConn) {
                connectedKeys.push(_normBtKey(d.address || d.dbusPath || d.name || String(i)));
            }
        }
        connectedKeys.sort();
        return connectedKeys.join(",");
    }

    Timer {
        id: connNotifInitTimer
        interval: 2800
        repeat: false
        onTriggered: {
            root._lastNetConnected = root.networkConnected;
            root._lastWifiSsid = root.wifiSsid;
            root._lastIsWired = root.isWired;
            root._lastBtConnectedMap = root._buildBtConnectedMap();
            root._connNotifReady = true;
        }
    }

    Timer {
        id: netNotifDebounce
        interval: 600
        repeat: false
        onTriggered: root._checkNetNotif()
    }

    Timer {
        id: btNotifDebounce
        interval: 400
        repeat: false
        onTriggered: root._checkBtNotif()
    }

    onNetworkConnectedChanged: {
        if (root._connNotifReady) netNotifDebounce.restart();
    }
    onWifiSsidChanged: {
        if (root._connNotifReady) netNotifDebounce.restart();
    }
    onIsWiredChanged: {
        if (root._connNotifReady) netNotifDebounce.restart();
    }
    onBtConnectedSignatureChanged: {
        if (root._connNotifReady) btNotifDebounce.restart();
    }

    function _checkNetNotif() {
        const curConn = root.networkConnected;
        const curSsid = root.wifiSsid;
        const curWired = root.isWired;

        if (curConn && (!root._lastNetConnected || (curSsid.length > 0 && curSsid !== root._lastWifiSsid) || curWired !== root._lastIsWired)) {
            if (curWired) {
                root._sendConnNotif("Network", "network-wired", "Ethernet Connected", "Wired connection active");
            } else {
                root._sendConnNotif("Wi-Fi", "network-wireless", "Wi-Fi Connected", curSsid ? ("Connected to " + curSsid) : "Wi-Fi connected");
            }
        } else if (!curConn && root._lastNetConnected) {
            if (root._lastIsWired) {
                root._sendConnNotif("Network", "network-offline", "Ethernet Disconnected", "Wired connection lost");
            } else {
                root._sendConnNotif("Wi-Fi", "network-wireless-offline", "Wi-Fi Disconnected", root._lastWifiSsid ? ("Disconnected from " + root._lastWifiSsid) : "Wi-Fi disconnected");
            }
        }

        root._lastNetConnected = curConn;
        root._lastWifiSsid = curSsid;
        root._lastIsWired = curWired;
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
                root._sendConnNotif("Bluetooth", "bluetooth-active", "Bluetooth Connected", body);
            }
        }

        const prevKeys = Object.keys(prevMap);
        for (let i = 0; i < prevKeys.length; i++) {
            const k = prevKeys[i];
            if (!curMap[k]) {
                root._sendConnNotif("Bluetooth", "bluetooth-disabled", "Bluetooth Disconnected", prevMap[k].name);
            }
        }

        root._lastBtConnectedMap = curMap;
    }

    // ---- Native Notification Server (replaces swaync) ----
    readonly property int notifCount: NotifService.count
    readonly property bool notifDnd: NotifService.dnd

    readonly property string notifIcon: {
        if (notifDnd) return "󰂛";
        if (notifCount > 0) return "󰅸";
        return "󰂚";
    }
}
