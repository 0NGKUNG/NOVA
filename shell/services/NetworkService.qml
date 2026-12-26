pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Networking
import "../config"

// Pure Wi-Fi & Ethernet state backed by Quickshell.Networking + nova-wifi-helper.py.
Singleton {
    id: root

    signal wifiNeedsPassword(string ssid, string reason)
    signal connectivityNotify(string appName, string iconName, string title, string body)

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
    readonly property bool wifiActivelyScanning: wifiRescanPending

    Process {
        id: nmRescanProc
        command: ["nmcli", "device", "wifi", "rescan"]
        running: false
        onExited: {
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

    // ---- Wi-Fi Actions (via nova-wifi-helper.py / NM D-Bus) ----
    property string wifiBusySsid: ""
    property string wifiBusyAction: ""
    property string wifiStatusError: ""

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
        onExited: {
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
        wifiActionProc.command = ["python3", Config.scriptPath("nova-wifi-helper.py"), "connect", ssid];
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
        wifiActionProc.command = ["python3", Config.scriptPath("nova-wifi-helper.py"), "connect-psk", clean];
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
            ? ["python3", Config.scriptPath("nova-wifi-helper.py"), "disconnect", iface]
            : ["python3", Config.scriptPath("nova-wifi-helper.py"), "disconnect"];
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
        wifiActionProc.command = ["python3", Config.scriptPath("nova-wifi-helper.py"), "forget", ssid];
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

    // ---- Connectivity transition notifications ----
    property bool _notifReady: false
    property bool _lastNetConnected: false
    property string _lastWifiSsid: ""
    property bool _lastIsWired: false

    Timer {
        id: notifInitTimer
        interval: 2800
        repeat: false
        running: true
        onTriggered: {
            root._lastNetConnected = root.networkConnected;
            root._lastWifiSsid = root.wifiSsid;
            root._lastIsWired = root.isWired;
            root._notifReady = true;
        }
    }

    Timer {
        id: netNotifDebounce
        interval: 600
        repeat: false
        onTriggered: root._checkNetNotif()
    }

    onNetworkConnectedChanged: {
        if (root._notifReady) netNotifDebounce.restart();
    }
    onWifiSsidChanged: {
        if (root._notifReady) netNotifDebounce.restart();
    }
    onIsWiredChanged: {
        if (root._notifReady) netNotifDebounce.restart();
    }

    function _checkNetNotif() {
        const curConn = root.networkConnected;
        const curSsid = root.wifiSsid;
        const curWired = root.isWired;

        if (curConn && (!root._lastNetConnected || (curSsid.length > 0 && curSsid !== root._lastWifiSsid) || curWired !== root._lastIsWired)) {
            if (curWired) {
                root.connectivityNotify("Network", "network-wired", "Ethernet Connected", "Wired connection active");
            } else {
                root.connectivityNotify("Wi-Fi", "network-wireless", "Wi-Fi Connected", curSsid ? ("Connected to " + curSsid) : "Wi-Fi connected");
            }
        } else if (!curConn && root._lastNetConnected) {
            if (root._lastIsWired) {
                root.connectivityNotify("Network", "network-offline", "Ethernet Disconnected", "Wired connection lost");
            } else {
                root.connectivityNotify("Wi-Fi", "network-wireless-offline", "Wi-Fi Disconnected", root._lastWifiSsid ? ("Disconnected from " + root._lastWifiSsid) : "Wi-Fi disconnected");
            }
        }

        root._lastNetConnected = curConn;
        root._lastWifiSsid = curSsid;
        root._lastIsWired = curWired;
    }
}
