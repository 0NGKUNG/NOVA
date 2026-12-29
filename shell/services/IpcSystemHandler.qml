import QtQuick
import "../config"
import "."

// System & Focus domain IPC action dispatcher for IslandIpc.
QtObject {
    id: root

    property var snapshots: null

    function _wantBool(args) {
        return (args && typeof args.enabled === "boolean") ? args.enabled : null;
    }

    function dispatchSystem(action, args) {
        if (action === "brightness") {
            let target = PowerDisplayService.brightnessPercent;
            if (args.value !== undefined && args.value !== null && !isNaN(Number(args.value))) {
                target = Number(args.value);
            } else if (args.delta !== undefined && args.delta !== null && !isNaN(Number(args.delta))) {
                target = PowerDisplayService.brightnessPercent + Number(args.delta);
            } else {
                return root.snapshots.err("Provide value (5-100) or delta.");
            }
            target = Math.max(5, Math.min(100, Math.round(target)));
            PowerDisplayService.setBrightnessPercent(target);
            return root.snapshots.ok("system", action, "Brightness " + target + "%", { brightnessPercent: target });
        }
        if (action === "volume") {
            if (args.value !== undefined && args.value !== null && !isNaN(Number(args.value))) {
                const v = Math.max(0, Math.min(150, Math.round(Number(args.value))));
                AudioService.setVolumePercent(v);
                return root.snapshots.ok("system", action, "Volume " + v + "%", { volumePercent: v });
            }
            if (args.delta !== undefined && args.delta !== null && !isNaN(Number(args.delta))) {
                const d = Math.round(Number(args.delta));
                AudioService.adjustVolume(d);
                return root.snapshots.ok("system", action, "Volume adjusted " + (d >= 0 ? "+" : "") + d + "%", { volumePercent: AudioService.volumePercent });
            }
            return root.snapshots.err("Provide value (0-100) or delta.");
        }
        if (action === "mute") {
            const want = root._wantBool(args);
            if (want === null || want !== !!AudioService.audioMuted) AudioService.toggleMute();
            const next = want === null ? !AudioService.audioMuted : want;
            return root.snapshots.ok("system", action, next ? "Audio muted" : "Audio unmuted", { audioMuted: next });
        }
        if (action === "mic_mute") {
            const want = root._wantBool(args);
            if (want === null || want !== !!AudioService.micMuted) AudioService.toggleMicMute();
            const next = want === null ? !AudioService.micMuted : want;
            return root.snapshots.ok("system", action, next ? "Mic muted" : "Mic unmuted", { micMuted: next });
        }
        if (action === "audio_sink") {
            const q = String(args.name || "").trim().toLowerCase();
            const sinks = AudioService.audioSinks || [];
            if (!q) {
                return root.snapshots.ok("system", action, "Available audio sinks", {
                    sinks: sinks.map(s => ({ name: s.name, label: s.label || s.description || s.name }))
                });
            }
            for (let i = 0; i < sinks.length; i++) {
                const s = sinks[i];
                if (!s) continue;
                const hay = (String(s.name || "") + " " + String(s.description || "") + " " + String(s.label || "")).toLowerCase();
                if (hay.indexOf(q) !== -1) {
                    AudioService.setDefaultAudioSink(s.name);
                    return root.snapshots.ok("system", action, "Switched audio to " + (s.label || s.description || s.name), { sink: s.name });
                }
            }
            return root.snapshots.err("No audio sink matching '" + args.name + "'.");
        }
        if (action === "wifi") {
            const want = root._wantBool(args);
            const cur = !!NetworkService.wifiEnabled;
            if (want === null || want !== cur) NetworkService.toggleWifi();
            const next = want === null ? !cur : want;
            return root.snapshots.ok("system", action, next ? "Wi-Fi on" : "Wi-Fi off", { wifiEnabled: next });
        }
        if (action === "bluetooth") {
            const want = root._wantBool(args);
            const cur = !!BluetoothService.btEnabled;
            if (want === null || want !== cur) BluetoothService.toggleBluetooth();
            const next = want === null ? !cur : want;
            return root.snapshots.ok("system", action, next ? "Bluetooth on" : "Bluetooth off", { btEnabled: next });
        }
        if (action === "bluetooth_connect" || action === "bluetooth_disconnect") {
            const isConnect = action === "bluetooth_connect";
            if (isConnect && !BluetoothService.btEnabled) {
                return root.snapshots.err("Bluetooth adapter is off. Turn Bluetooth on first.");
            }
            const q = String(args.name || "").trim().toLowerCase();
            if (!q) return root.snapshots.err("Provide device name or MAC substring (e.g. 'Headphones', 'Controller').");
            const devs = BluetoothService.btDevices || [];
            let matched = null;
            const known = [];
            for (let i = 0; i < devs.length; i++) {
                const d = devs[i];
                if (!d) continue;
                const dName = String(d.name || d.deviceName || "").trim();
                const dAddr = String(d.address || "").trim();
                if (dName) known.push(dName);
                const hay = (dName + " " + dAddr).toLowerCase();
                if (!matched && hay.indexOf(q) !== -1) matched = d;
            }
            if (!matched) {
                return root.snapshots.err(
                    "No Bluetooth device matching '" + args.name + "'."
                    + (known.length > 0 ? (" Available: " + known.slice(0, 8).join(", ")) : "")
                );
            }
            const devName = String(matched.name || matched.deviceName || matched.address || args.name);
            if (isConnect) BluetoothService.btConnect(matched);
            else BluetoothService.btDisconnect(matched);
            return root.snapshots.ok(
                "system",
                action,
                (isConnect ? "Connecting to " : "Disconnecting ") + devName,
                { name: devName, address: String(matched.address || ""), connected: !!matched.connected }
            );
        }
        if (action === "night_light") {
            if (args.deltaK !== undefined && args.deltaK !== null && !isNaN(Number(args.deltaK))) {
                PowerDisplayService.adjustNightLightTemp(Math.round(Number(args.deltaK)));
                return root.snapshots.ok("system", action, "Night Light temp adjusted", { nightLightTemp: PowerDisplayService.nightLightTemp });
            }
            const want = root._wantBool(args);
            const cur = !!PowerDisplayService.nightLightEnabled;
            if (want === null) PowerDisplayService.toggleNightLight();
            else PowerDisplayService.setNightLight(want);
            const next = want === null ? !cur : want;
            return root.snapshots.ok("system", action, next ? "Night Light on" : "Night Light off", { nightLightEnabled: next });
        }
        if (action === "stay_awake") {
            const want = root._wantBool(args);
            const cur = !!PowerDisplayService.stayAwakeEnabled;
            if (want === null) PowerDisplayService.toggleStayAwake();
            else PowerDisplayService.setStayAwake(want);
            const next = want === null ? !cur : want;
            return root.snapshots.ok("system", action, next ? "Stay Awake on" : "Stay Awake off", { stayAwakeEnabled: next });
        }
        if (action === "power_saver") {
            const want = root._wantBool(args);
            const cur = !!PowerDisplayService.powerSaverActive;
            if (want === null || want !== cur) PowerDisplayService.togglePowerSaver();
            const next = want === null ? !cur : want;
            return root.snapshots.ok("system", action, next ? "Power Saver on" : "Power Saver off", { powerSaverActive: next });
        }
        if (action === "charge_limit") {
            const want = root._wantBool(args);
            const cur = !!PowerDisplayService.chargeLimitEnabled;
            if (want === null) PowerDisplayService.toggleChargeLimit();
            else PowerDisplayService.setChargeLimit(want);
            const next = want === null ? !cur : want;
            return root.snapshots.ok("system", action, next ? "Charge Limit on" : "Charge Limit off", { chargeLimitEnabled: next });
        }
        if (action === "auto_rotate") {
            const want = root._wantBool(args);
            const cur = !!PowerDisplayService.autoRotateEnabled;
            if (want === null || want !== cur) PowerDisplayService.toggleAutoRotate();
            const next = want === null ? !cur : want;
            return root.snapshots.ok("system", action, next ? "Auto-rotate on" : "Auto-rotate off", { autoRotateEnabled: next });
        }
        if (action === "dnd") {
            const want = root._wantBool(args);
            const cur = !!NotifService.dnd;
            if (want === null || want !== cur) NotifService.toggleDnd();
            const next = want === null ? !cur : want;
            return root.snapshots.ok("system", action, next ? "DND on" : "DND off", { dnd: next });
        }
        if (action === "clear_notifs") {
            const count = NotifService.count;
            NotifService.clearAll();
            return root.snapshots.ok("system", action, "Cleared " + count + " notifications", { notifCount: 0 });
        }
        if (action === "display_mode") {
            const m = String(args.mode || "").trim().toLowerCase();
            if (["extend", "mirror", "external", "laptop"].indexOf(m) === -1) {
                return root.snapshots.err("Invalid display_mode. Use: extend, mirror, external, laptop.");
            }
            PowerDisplayService.setDisplayCastMode(m);
            return root.snapshots.ok("system", action, "Display mode: " + m, { displayCastMode: m });
        }
        if (action === "topbar") {
            const want = root._wantBool(args);
            Config.enableTopBar = (want === null) ? !Config.enableTopBar : want;
            return root.snapshots.ok("system", action, Config.enableTopBar ? "Top bar shown" : "Top bar hidden", { enableTopBar: !!Config.enableTopBar });
        }
        if (action === "keyboard_layout") {
            DesktopService.switchKeyboardLayout();
            return root.snapshots.ok("system", action, "Switched keyboard layout", { keyboardLayout: String(DesktopService.keyboardLayout || "") });
        }
        if (action === "open_settings") {
            const pg = String(args.page || "api").trim().toLowerCase();
            const sub = String(args.sub_page || "").trim().toLowerCase();
            IslandState.openSettings(pg, sub);
            return root.snapshots.ok(
                "system",
                action,
                "Opened NOVA Settings (" + pg + (sub ? ("/" + sub) : "") + ")",
                { page: pg, subPage: sub }
            );
        }
        if (action === "open_panel") {
            const p = String(args.panel || "").trim().toLowerCase();
            if (["wifi", "bluetooth", "sound", "display", "notifs", "close"].indexOf(p) === -1) {
                return root.snapshots.err("Invalid panel. Use: wifi, bluetooth, sound, display, notifs, close.");
            }
            IslandState.systemPanelTarget = (p === "notifs" || p === "close") ? "" : p;
            IslandState.systemPanelCommandSerial += 1;
            if (!IslandState.open || IslandState.activeTab !== "system") {
                IslandState.openMode("system");
            }
            const extra = { panel: p };
            if (p === "wifi") {
                if (NetworkService.wifiEnabled && typeof NetworkService.requestWifiRescan === "function") {
                    NetworkService.requestWifiRescan();
                }
                const nets = NetworkService.wifiNetworks || [];
                const wifiList = [];
                for (let i = 0; i < nets.length && wifiList.length < 15; i++) {
                    const n = nets[i];
                    if (!n) continue;
                    wifiList.push({
                        ssid: String(n.name || ""),
                        signalPct: NetworkService.wifiSignalPercent(n),
                        connected: !!n.connected,
                        secured: NetworkService.wifiIsSecured(n),
                        security: NetworkService.wifiSecurityLabel(n)
                    });
                }
                extra.wifiEnabled = !!NetworkService.wifiEnabled;
                extra.connectedSsid = String(NetworkService.wifiSsid || "");
                extra.wifiNetworks = wifiList;
                return root.snapshots.ok(
                    "system",
                    action,
                    "Opened wifi panel (" + wifiList.length + " network(s))",
                    extra
                );
            }
            if (p === "bluetooth") {
                const devs = BluetoothService.btDevices || [];
                const btList = [];
                for (let i = 0; i < devs.length && btList.length < 15; i++) {
                    const d = devs[i];
                    if (!d) continue;
                    btList.push({
                        name: String(d.name || d.deviceName || ""),
                        address: String(d.address || ""),
                        connected: !!d.connected,
                        paired: !!(d.paired || d.bonded)
                    });
                }
                extra.btEnabled = !!BluetoothService.btEnabled;
                extra.connectedName = String(BluetoothService.btConnectedName || "");
                extra.btDevices = btList;
                return root.snapshots.ok(
                    "system",
                    action,
                    "Opened bluetooth panel (" + btList.length + " device(s))",
                    extra
                );
            }
            if (p === "sound") {
                const rawSinks = AudioService.audioSinks || [];
                const sinks = [];
                for (let i = 0; i < rawSinks.length && sinks.length < 10; i++) {
                    const s = rawSinks[i];
                    if (!s) continue;
                    sinks.push({
                        name: String(s.name || ""),
                        label: String(s.label || s.description || s.name || ""),
                        isDefault: String(s.name || "") === String(AudioService.defaultSinkName || "")
                    });
                }
                extra.volumePercent = AudioService.volumePercent;
                extra.audioMuted = !!AudioService.audioMuted;
                extra.micMuted = !!AudioService.micMuted;
                extra.audioSinks = sinks;
            }
            return root.snapshots.ok("system", action, p === "close" ? "Closed system panel" : ("Opened " + p + " panel"), extra);
        }
        return root.snapshots.err("Unknown system action '" + action + "'.");
    }

    function dispatchFocus(action, args) {
        if (action === "start") {
            const m = String(args.mode || "").trim().toLowerCase();
            if (m === "focus" || m === "short" || m === "long") FocusService.setFocusMode(m);
            if (!FocusService.focusRunning) FocusService.toggleFocus();
            if (args.open === true) IslandState.openMode("focus");
            return root.snapshots.ok("focus", action, "Focus timer started (" + FocusService.focusTimeText + ")", root.snapshots.buildNotchPageContent("focus"));
        }
        if (action === "pause") {
            if (FocusService.focusRunning) FocusService.toggleFocus();
            return root.snapshots.ok("focus", action, "Focus timer paused", root.snapshots.buildNotchPageContent("focus"));
        }
        if (action === "toggle") {
            FocusService.toggleFocus();
            return root.snapshots.ok("focus", action, FocusService.focusRunning ? "Focus timer running" : "Focus timer paused", root.snapshots.buildNotchPageContent("focus"));
        }
        if (action === "reset") {
            FocusService.resetFocus();
            return root.snapshots.ok("focus", action, "Focus timer reset", root.snapshots.buildNotchPageContent("focus"));
        }
        if (action === "set_mode") {
            const m = String(args.mode || "").trim().toLowerCase();
            if (m !== "focus" && m !== "short" && m !== "long") {
                return root.snapshots.err("Invalid focus mode. Use: focus, short, long.");
            }
            FocusService.setFocusMode(m);
            return root.snapshots.ok("focus", action, "Focus mode set to " + m, root.snapshots.buildNotchPageContent("focus"));
        }
        if (action === "status") {
            return root.snapshots.ok("focus", action, FocusService.focusMode + " " + FocusService.focusTimeText, {
                mode: String(FocusService.focusMode || "focus"),
                running: !!FocusService.focusRunning,
                remainingText: String(FocusService.focusTimeText || ""),
                remainingSec: FocusService.focusRemainingSec,
                totalSec: FocusService.focusTotalSec
            });
        }
        return root.snapshots.err("Unknown focus action '" + action + "'.");
    }
}
