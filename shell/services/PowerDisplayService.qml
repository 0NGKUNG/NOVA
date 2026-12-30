pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.UPower
import "../config"
import "."

// Pure power & display state: UPower battery, Power Saver, 80% charge limit,
// Stay Awake, Auto-Rotate, Brightness, Night Light, and Hyprland display cast.
Singleton {
    id: root

    signal brightnessOsdRequested()
    signal monitorLayoutSaved(bool ok, string message)

    Component.onCompleted: {
        refreshBrightness();
        refreshNightLight();
        refreshPowerSaver();
        refreshChargeLimit();
        refreshAutoRotate();
        refreshHypridle();
        refreshDisplays();
        refreshMonitorsFileStatus();
        refreshStayAwake();
        if (DaemonClient.tokenReady) refreshCapabilities();
    }

    // ---- Host Capabilities (auto-probed from nova-daemon) ----
    property bool hasBacklight: true
    property bool hasAutoRotate: false
    property string chargeLimitBackend: "none" // "sysfs" | "hp-charge-limit-rs" | "none"
    property string chargeLimitPath: ""
    property string detectedInternalMonitor: ""
    property string hyprConfigMode: "lua"
    property string screenRecorder: "nova-vaapi"
    property string annotator: "none"
    property bool hasVaapi: false

    Connections {
        target: DaemonClient
        function onConnectionReady() {
            root.refreshCapabilities();
            root.refreshBrightness();
            root.refreshNightLight();
            root.refreshPowerSaver();
            root.refreshDisplays();
            root.refreshStayAwake();
            if (root._liveVoiceInhibit) root._syncInhibit("live_voice", true, "NOVA Live Voice");
        }
        function onHyprEventReceived(name, _data) {
            if (name === "monitoradded" || name === "monitorremoved") {
                displaysRefreshTimer.restart();
            }
        }
    }

    function refreshCapabilities() {
        DaemonClient.apiRequest("GET", "/api/system/capabilities", null, res => {
            if (!res || !res.capabilities) return;
            const c = res.capabilities;
            root.hasBacklight = c.hasBacklight !== false;
            root.hasAutoRotate = !!c.hasAutoRotate;
            root.chargeLimitBackend = String(c.chargeLimitBackend || "none");
            root.chargeLimitPath = String(c.chargeLimitPath || "");
            root.detectedInternalMonitor = String(c.internalMonitor || "");
            root.hyprConfigMode = String(c.hyprConfigMode || "conf");
            root.screenRecorder = String(c.screenRecorder || "none");
            root.annotator = String(c.annotator || "none");
            root.hasVaapi = !!c.hasVaapi;
            if (root.detectedInternalMonitor && !root.internalMonitorName) {
                root.internalMonitorName = root.detectedInternalMonitor;
            }
            root.refreshMonitorsFileStatus();
            if (root.chargeLimitBackend !== "none") root.refreshChargeLimit();
        }, null);
    }

    // ---- Battery (Native UPower) ----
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

    // ---- Brightness (native sysfs + logind D-Bus) ----
    property int brightnessPercent: 50
    property bool _pendingBrightnessOsd: false
    property int _queuedBrightness: -1
    property bool _brightBusy: false
    property bool _brightRefreshing: false

    function refreshBrightness() {
        if (root._brightRefreshing || root._brightBusy || root._queuedBrightness >= 0) return;
        if (!DaemonClient.tokenReady) return;
        root._brightRefreshing = true;
        DaemonClient.apiRequest("GET", "/api/system/brightness", null, res => {
            root._brightRefreshing = false;
            if (res && res.ok && res.percent !== undefined) {
                const val = Number(res.percent);
                if (!isNaN(val)) root.brightnessPercent = Math.max(0, Math.min(100, Math.round(val)));
            }
            if (root._pendingBrightnessOsd) {
                root._pendingBrightnessOsd = false;
                root.brightnessOsdRequested();
            }
        }, _err => {
            root._brightRefreshing = false;
            if (root._pendingBrightnessOsd) {
                root._pendingBrightnessOsd = false;
                root.brightnessOsdRequested();
            }
        });
    }

    function _sendBrightness(pct) {
        root._brightBusy = true;
        DaemonClient.apiRequest("POST", "/api/system/brightness", { percent: pct }, res => {
            root._brightBusy = false;
            if (root._queuedBrightness >= 0) {
                const next = root._queuedBrightness;
                root._queuedBrightness = -1;
                root._sendBrightness(next);
            } else if (res && res.ok && res.percent !== undefined) {
                root.brightnessPercent = Math.max(0, Math.min(100, Math.round(Number(res.percent))));
            }
        }, _err => {
            root._brightBusy = false;
            if (root._queuedBrightness >= 0) {
                const next = root._queuedBrightness;
                root._queuedBrightness = -1;
                root._sendBrightness(next);
            } else {
                root.refreshBrightness();
            }
        });
    }

    function triggerBrightnessOsd() {
        root._pendingBrightnessOsd = true;
        if (root._brightRefreshing) {
            root.brightnessOsdRequested();
        } else {
            refreshBrightness();
        }
    }

    function setBrightnessPercent(pct) {
        const clamped = Math.max(5, Math.min(100, Math.round(pct)));
        root.brightnessPercent = clamped;
        root.brightnessOsdRequested();
        if (root._brightBusy) {
            root._queuedBrightness = clamped;
        } else {
            root._sendBrightness(clamped);
        }
    }

    // ---- Uni Power Saver preset (native PowerProfiles D-Bus + backlight + Hyprland socket) ----
    property bool powerSaverActive: PowerProfiles.profile === PowerProfile.PowerSaver
    property bool _powerSaverBusy: false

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
        if (!DaemonClient.tokenReady) return;
        DaemonClient.apiRequest("GET", "/api/system/power-saver", null, res => {
            if (res && res.ok && typeof res.active === "boolean") {
                root.powerSaverActive = res.active;
            }
        }, null);
    }

    function togglePowerSaver() {
        if (root._powerSaverBusy || !DaemonClient.tokenReady) return;
        root._powerSaverBusy = true;
        root.powerSaverActive = !root.powerSaverActive;
        DaemonClient.apiRequest("POST", "/api/system/power-saver", {
            action: "toggle",
            internalMonitor: root.internalMonitorName || root.detectedInternalMonitor || Config.defaultInternalMonitor,
            modeSaver: Config.internalModeSaver,
            modeNormal: Config.internalModeNormal,
            scale: Config.internalScale
        }, res => {
            root._powerSaverBusy = false;
            if (res && res.ok && typeof res.active === "boolean") {
                root.powerSaverActive = res.active;
            }
            root.refreshBrightness();
        }, _err => {
            root._powerSaverBusy = false;
            root.refreshPowerSaver();
            root.refreshBrightness();
        });
    }

    // ---- Night Light (native zwlr_gamma_control_manager_v1 via nova-daemon) ----
    property bool nightLightEnabled: false
    property int nightLightTemp: 4000
    property bool nightLightSupported: true

    function refreshNightLight() {
        if (!DaemonClient.tokenReady) return;
        DaemonClient.apiRequest("GET", "/api/system/night-light", null, res => {
            if (res && res.ok) {
                root.nightLightEnabled = !!res.enabled;
                if (res.temperature !== undefined) {
                    const k = Math.round(Number(res.temperature));
                    if (!isNaN(k) && k >= 2500 && k <= 6500) root.nightLightTemp = k;
                }
                if (typeof res.supported === "boolean") {
                    root.nightLightSupported = res.supported;
                }
            }
        }, null);
    }

    function setNightLight(enabled) {
        if (!DaemonClient.tokenReady) return;
        const want = !!enabled;
        const t = Math.max(2500, Math.min(6500, Math.round(root.nightLightTemp)));
        root.nightLightEnabled = want;
        DaemonClient.apiRequest("POST", "/api/system/night-light", {
            enabled: want,
            temperature: t
        }, res => {
            if (res && res.ok) {
                root.nightLightEnabled = !!res.enabled;
                if (res.temperature !== undefined) root.nightLightTemp = Math.round(Number(res.temperature));
                if (typeof res.supported === "boolean") root.nightLightSupported = res.supported;
            }
        }, _err => {
            root.refreshNightLight();
        });
    }

    function toggleNightLight() {
        setNightLight(!root.nightLightEnabled);
    }

    function adjustNightLightTemp(deltaK) {
        const next = Math.max(2500, Math.min(6500, Math.round((root.nightLightTemp + deltaK) / 250) * 250));
        if (next === root.nightLightTemp) return;
        root.nightLightTemp = next;
        setNightLight(root.nightLightEnabled);
    }

    function setNightLightTemp(kelvin) {
        const next = Math.max(2500, Math.min(6500, Math.round(Number(kelvin || 4000) / 250) * 250));
        root.nightLightTemp = next;
        setNightLight(root.nightLightEnabled);
    }

    // ---- 80% Battery Charge Limit (generic sysfs threshold or hp-charge-limit-rs) ----
    property bool chargeLimitEnabled: true
    property bool chargeLimitAvailable: false

    Process {
        id: chargeLimitStatusProc
        command: ["hp-charge-limit-rs", "status"]
        running: false
        stdout: SplitParser {
            onRead: data => {
                const line = String(data || "").trim();
                if (root.chargeLimitBackend === "sysfs") {
                    const n = Number(line);
                    if (!isNaN(n) && n > 0) {
                        root.chargeLimitAvailable = true;
                        root.chargeLimitEnabled = n < 95;
                    }
                    return;
                }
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
        onExited: root.refreshChargeLimit()
    }

    function refreshChargeLimit() {
        if (root.chargeLimitBackend === "none") {
            root.chargeLimitAvailable = false;
            return;
        }
        if (chargeLimitStatusProc.running) return;
        if (root.chargeLimitBackend === "sysfs" && root.chargeLimitPath.length > 0) {
            chargeLimitStatusProc.command = ["cat", root.chargeLimitPath];
        } else if (root.chargeLimitBackend === "hp-charge-limit-rs") {
            chargeLimitStatusProc.command = ["hp-charge-limit-rs", "status"];
        } else {
            return;
        }
        chargeLimitStatusProc.running = true;
    }

    function setChargeLimit(enabled) {
        if (chargeLimitSetProc.running || root.chargeLimitBackend === "none") return;
        const want = !!enabled;
        root.chargeLimitEnabled = want;
        if (root.chargeLimitBackend === "sysfs" && root.chargeLimitPath.length > 0) {
            const val = want ? "80" : "100";
            chargeLimitSetProc.command = [
                "sh", "-c",
                "printf '%s\\n' \"$1\" | tee \"$2\" >/dev/null 2>&1 || printf '%s\\n' \"$1\" | pkexec tee \"$2\" >/dev/null 2>&1",
                "_", val, root.chargeLimitPath
            ];
        } else {
            const arg = want ? "off" : "on";
            chargeLimitSetProc.command = [
                "sh", "-c",
                "sudo -n /usr/bin/hp-charge-limit-rs bypass " + arg + " >/dev/null 2>&1 || pkexec /usr/bin/hp-charge-limit-rs bypass " + arg + " >/dev/null 2>&1"
            ];
        }
        chargeLimitSetProc.running = true;
    }

    function toggleChargeLimit() {
        setChargeLimit(!root.chargeLimitEnabled);
    }

    // ---- Stay Awake (native org.freedesktop.login1.Manager.Inhibit OwnedFd) ----
    property bool stayAwakeEnabled: false
    property bool _hydratingStayAwake: false
    readonly property bool _liveVoiceInhibit: VoiceService.voiceState === "live_talk"

    function refreshStayAwake() {
        if (!DaemonClient.tokenReady) return;
        DaemonClient.apiRequest("GET", "/api/system/inhibit", null, res => {
            if (res && res.ok && Array.isArray(res.holders)) {
                root._hydratingStayAwake = true;
                root.stayAwakeEnabled = res.holders.indexOf("stay_awake") !== -1;
                root._hydratingStayAwake = false;
            }
        }, null);
    }

    function _syncInhibit(source, enabled, reason) {
        if (!DaemonClient.tokenReady) return;
        DaemonClient.apiRequest("POST", "/api/system/inhibit", {
            source: source,
            enabled: !!enabled,
            reason: reason
        }, null, null);
    }

    onStayAwakeEnabledChanged: {
        if (!root._hydratingStayAwake) {
            root._syncInhibit("stay_awake", root.stayAwakeEnabled, "Stay Awake");
        }
    }
    on_LiveVoiceInhibitChanged: root._syncInhibit("live_voice", root._liveVoiceInhibit, "NOVA Live Voice")

    function setStayAwake(enabled) {
        root.stayAwakeEnabled = !!enabled;
    }

    function toggleStayAwake() {
        setStayAwake(!root.stayAwakeEnabled);
    }

    // ---- Idle Daemon (hypridle) ----
    property bool hypridleActive: false

    Process {
        id: hypridleCheckProc
        command: ["sh", "-c", "pgrep -x hypridle >/dev/null 2>&1 && echo ON || echo OFF"]
        running: false
        stdout: SplitParser {
            onRead: data => {
                const s = String(data || "").trim();
                if (s === "ON") root.hypridleActive = true;
                else if (s === "OFF") root.hypridleActive = false;
            }
        }
    }

    Timer {
        id: hypridleVerifyTimer
        interval: 350
        repeat: false
        onTriggered: root.refreshHypridle()
    }

    function refreshHypridle() {
        if (!hypridleCheckProc.running) hypridleCheckProc.running = true;
    }

    function toggleHypridle() {
        const want = !root.hypridleActive;
        root.hypridleActive = want;
        if (want) {
            Quickshell.execDetached(["sh", "-c", "pgrep -x hypridle >/dev/null 2>&1 || hypridle >/dev/null 2>&1 &"]);
        } else {
            Quickshell.execDetached(["sh", "-c", "pkill -x hypridle >/dev/null 2>&1 || true"]);
        }
        hypridleVerifyTimer.restart();
    }

    // ---- Auto-Rotate (auto-rotate.service) ----
    property bool autoRotateEnabled: false

    Process {
        id: autoRotateCheckProc
        command: ["systemctl", "--user", "is-active", "auto-rotate.service"]
        running: false
        stdout: SplitParser {
            onRead: data => {
                root.autoRotateEnabled = (String(data || "").trim() === "active");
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

    // ---- Display Cast Mode & Live Monitor Config (via HyprlandService.dispatchMonitorLua) ----
    property var displays: []
    property string internalMonitorName: root.detectedInternalMonitor || Config.defaultInternalMonitor
    property string externalMonitorName: ""
    property bool hasExternalMonitor: false
    property string displayCastMode: "laptop"
    property string _displaysBuf: ""
    readonly property string monitorsLuaPath: Config.configDir + "/hypr/monitors.lua"
    readonly property string monitorsConfPath: Config.configDir + "/hypr/monitors.conf"
    readonly property string monitorsConfigPath: root.hyprConfigMode === "lua" ? monitorsLuaPath : monitorsConfPath
    readonly property string monitorsConfigName: root.hyprConfigMode === "lua" ? "monitors.lua" : "monitors.conf"
    readonly property string hyprConfigFileName: root.hyprConfigMode === "lua" ? "hyprland.lua" : "hyprland.conf"
    property bool savedMonitorLayoutExists: false
    property bool _monitorsWriteRemoving: false

    readonly property string displayCastLabel: {
        if (!hasExternalMonitor) return "Laptop";
        if (displayCastMode === "extend") return "Extend";
        if (displayCastMode === "mirror") return "Mirror";
        if (displayCastMode === "external") return "External";
        return "Laptop";
    }

    function _parseAvailableModes(rawModes, fallbackW, fallbackH, fallbackHz) {
        const seen = ({});
        const out = [];
        if (Array.isArray(rawModes)) {
            for (let i = 0; i < rawModes.length; i++) {
                const rawStr = String(rawModes[i] || "").trim();
                const cleaned = rawStr.replace(/Hz$/i, "").trim();
                const m = cleaned.match(/^(\d+)x(\d+)@(\d+(?:\.\d+)?)$/);
                if (!m) continue;
                const w = m[1];
                const h = m[2];
                const hzNum = Number(m[3]);
                const hzRound = Math.round(hzNum);
                const key = w + "x" + h + "@" + hzRound;
                if (seen[key]) continue;
                seen[key] = true;
                out.push({
                    mode: w + "x" + h + "@" + Number(m[3]).toFixed(2),
                    label: w + "×" + h + " @ " + hzRound + " Hz",
                    w: Number(w),
                    h: Number(h),
                    hz: hzRound
                });
                if (out.length >= 12) break;
            }
        }
        if (out.length === 0 && fallbackW > 0 && fallbackH > 0) {
            const hz = Math.round(Number(fallbackHz || 60));
            out.push({
                mode: fallbackW + "x" + fallbackH + "@" + hz,
                label: fallbackW + "×" + fallbackH + " @ " + hz + " Hz",
                w: fallbackW,
                h: fallbackH,
                hz: hz
            });
        }
        return out;
    }

    property bool _displaysBusy: false

    function _applyDisplaysList(raw) {
        if (!Array.isArray(raw)) return;
        const list = [];
        let internalMon = null;
        let externalMon = null;
        for (let i = 0; i < raw.length; i++) {
            const m = raw[i];
            if (!m || !m.name) continue;
            const name = String(m.name);
            const w = Number(m.width || 0);
            const h = Number(m.height || 0);
            const hz = Math.round(Number(m.refreshRate || 0));
            list.push({
                name: name,
                description: String(m.description || ""),
                width: w,
                height: h,
                refreshRate: hz,
                x: Math.round(Number(m.x || 0)),
                y: Math.round(Number(m.y || 0)),
                scale: Math.round(Number(m.scale || 1) * 100) / 100,
                transform: Math.round(Number(m.transform || 0)),
                disabled: !!m.disabled,
                mirrorOf: String(m.mirrorOf || "none"),
                availableModes: root._parseAvailableModes(m.availableModes, w, h, m.refreshRate)
            });
            if (name === Config.defaultInternalMonitor || name.indexOf("eDP") === 0 || name.indexOf("LVDS") === 0) internalMon = m;
            else if (!externalMon) externalMon = m;
        }
        root.displays = list;
        root.internalMonitorName = internalMon ? String(internalMon.name) : (root.detectedInternalMonitor || Config.defaultInternalMonitor);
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
    }

    Process {
        id: monitorsFileCheckProc
        command: ["test", "-s", root.monitorsConfigPath]
        running: false
        onExited: code => {
            root.savedMonitorLayoutExists = (code === 0);
        }
    }

    Process {
        id: monitorsWriteProc
        running: false
        onExited: code => {
            const wasRemoving = root._monitorsWriteRemoving;
            root._monitorsWriteRemoving = false;
            root.refreshMonitorsFileStatus();
            if (code === 0) {
                root.monitorLayoutSaved(true, wasRemoving ? ("Removed saved " + root.monitorsConfigName) : ("Saved layout to " + root.monitorsConfigName));
            } else {
                root.monitorLayoutSaved(false, wasRemoving ? ("Failed removing " + root.monitorsConfigName) : ("Failed saving " + root.monitorsConfigName));
            }
        }
    }

    function refreshMonitorsFileStatus() {
        if (!monitorsFileCheckProc.running) {
            monitorsFileCheckProc.command = ["test", "-s", root.monitorsConfigPath];
            monitorsFileCheckProc.running = true;
        }
    }

    function _sanitizeMonitorMode(rawMode) {
        const clean = String(rawMode || "preferred").replace(/Hz$/i, "").trim();
        return /^(preferred|\d+x\d+(@\d+(\.\d+)?)?)$/.test(clean) ? clean : "preferred";
    }

    function _sanitizeMonitorPosition(rawPos) {
        const clean = String(rawPos || "auto").trim();
        return /^(auto|auto-right|auto-left|auto-up|auto-down|-?\d+x-?\d+)$/.test(clean) ? clean : "auto";
    }

    function applyMonitorConfig(name, mode, position, scale, transform, disabled) {
        const cleanName = String(name || "").trim();
        if (!/^[A-Za-z0-9._-]+$/.test(cleanName)) return;
        if (root.hyprConfigMode === "lua") {
            let lua = "";
            if (disabled) {
                lua = "hl.monitor({ output = \"" + cleanName + "\", disabled = true })";
            } else {
                const cleanMode = root._sanitizeMonitorMode(mode);
                const cleanPos = root._sanitizeMonitorPosition(position);
                const cleanScale = Math.max(0.5, Math.min(3.0, Math.round(Number(scale || 1) * 100) / 100));
                const cleanTf = Math.max(0, Math.min(7, Math.round(Number(transform || 0))));
                lua = "hl.monitor({ output = \"" + cleanName + "\", mode = \"" + cleanMode
                    + "\", position = \"" + cleanPos + "\", scale = " + cleanScale
                    + ", transform = " + cleanTf + " })";
            }
            HyprlandService.dispatchMonitorLua(lua);
        } else {
            let spec = "";
            if (disabled) {
                spec = cleanName + ", disable";
            } else {
                const cleanMode = root._sanitizeMonitorMode(mode);
                const cleanPos = root._sanitizeMonitorPosition(position);
                const cleanScale = Math.max(0.5, Math.min(3.0, Math.round(Number(scale || 1) * 100) / 100));
                const cleanTf = Math.max(0, Math.min(7, Math.round(Number(transform || 0))));
                spec = cleanName + ", " + cleanMode + ", " + cleanPos + ", " + cleanScale + ", transform, " + cleanTf;
            }
            HyprlandService.dispatchMonitorConf(spec);
        }
        displaysRefreshTimer.restart();
    }

    function saveMonitorLayout() {
        if (monitorsWriteProc.running) return;
        const isLua = root.hyprConfigMode === "lua";
        const lines = [isLua
            ? "-- Generated by NOVA Settings (safe to remove; hyprland.lua stays untouched)."
            : "# Generated by NOVA Settings (safe to remove; hyprland.conf stays untouched)."];
        for (let i = 0; i < root.displays.length; i++) {
            const m = root.displays[i];
            if (!m || !/^[A-Za-z0-9._-]+$/.test(String(m.name || ""))) continue;
            if (isLua) {
                if (m.disabled) {
                    lines.push("hl.monitor({ output = \"" + m.name + "\", disabled = true })");
                } else {
                    const mode = root._sanitizeMonitorMode(m.width + "x" + m.height + "@" + m.refreshRate);
                    const pos = (i === 0 && m.x === 0 && m.y === 0) ? "0x0" : (m.x + "x" + m.y);
                    const cleanScale = Math.max(0.5, Math.min(3.0, Math.round(Number(m.scale || 1) * 100) / 100));
                    const cleanTf = Math.max(0, Math.min(7, Math.round(Number(m.transform || 0))));
                    let entry = "hl.monitor({ output = \"" + m.name + "\", mode = \"" + mode
                        + "\", position = \"" + root._sanitizeMonitorPosition(pos)
                        + "\", scale = " + cleanScale + ", transform = " + cleanTf;
                    if (m.mirrorOf && m.mirrorOf !== "none" && /^[A-Za-z0-9._-]+$/.test(String(m.mirrorOf))) {
                        entry += ", mirror = \"" + m.mirrorOf + "\"";
                    }
                    entry += " })";
                    lines.push(entry);
                }
            } else {
                if (m.disabled) {
                    lines.push("monitor = " + m.name + ", disable");
                } else {
                    const mode = root._sanitizeMonitorMode(m.width + "x" + m.height + "@" + m.refreshRate);
                    const pos = (i === 0 && m.x === 0 && m.y === 0) ? "0x0" : (m.x + "x" + m.y);
                    const cleanScale = Math.max(0.5, Math.min(3.0, Math.round(Number(m.scale || 1) * 100) / 100));
                    const cleanTf = Math.max(0, Math.min(7, Math.round(Number(m.transform || 0))));
                    let entry = "monitor = " + m.name + ", " + mode + ", " + root._sanitizeMonitorPosition(pos)
                        + ", " + cleanScale + ", transform, " + cleanTf;
                    if (m.mirrorOf && m.mirrorOf !== "none" && /^[A-Za-z0-9._-]+$/.test(String(m.mirrorOf))) {
                        entry += ", mirror, " + m.mirrorOf;
                    }
                    lines.push(entry);
                }
            }
        }
        root._monitorsWriteRemoving = false;
        monitorsWriteProc.environment = ({
            "NOVA_MON_PATH": root.monitorsConfigPath,
            "NOVA_MON_CONTENT": lines.join("\n") + "\n"
        });
        monitorsWriteProc.command = [
            "python3", "-c",
            "import os, pathlib; p = pathlib.Path(os.environ['NOVA_MON_PATH']); p.parent.mkdir(parents=True, exist_ok=True); p.write_text(os.environ['NOVA_MON_CONTENT'], encoding='utf-8')"
        ];
        monitorsWriteProc.running = true;
    }

    function resetMonitorLayout() {
        if (monitorsWriteProc.running) return;
        root._monitorsWriteRemoving = true;
        monitorsWriteProc.environment = ({});
        monitorsWriteProc.command = ["rm", "-f", root.monitorsConfigPath];
        monitorsWriteProc.running = true;
    }

    Timer {
        id: displaysRefreshTimer
        interval: 450
        repeat: false
        onTriggered: root.refreshDisplays()
    }

    function refreshDisplays() {
        if (root._displaysBusy || !DaemonClient.tokenReady) return;
        root._displaysBusy = true;
        DaemonClient.apiRequest("GET", "/api/system/hypr/monitors?all=1", null, res => {
            root._displaysBusy = false;
            if (res && res.ok && Array.isArray(res.monitors)) {
                root._applyDisplaysList(res.monitors);
            }
        }, _err => {
            root._displaysBusy = false;
        });
    }

    function setDisplayCastMode(mode) {
        const m = String(mode || "laptop");
        const intName = root.internalMonitorName || root.detectedInternalMonitor || Config.defaultInternalMonitor;
        const extName = root.externalMonitorName;
        if (!/^[A-Za-z0-9._-]+$/.test(intName)) return;
        if (extName && !/^[A-Za-z0-9._-]+$/.test(extName)) return;
        const intMode = root.powerSaverActive ? Config.internalModeSaver : Config.internalModeNormal;
        const intScale = Config.internalScale;
        if (!extName && m !== "laptop") return;

        if (root.hyprConfigMode === "lua") {
            let lua = "";
            if (m === "laptop") {
                lua = "hl.monitor({ output = \"" + intName + "\", mode = \"" + intMode + "\", position = \"0x0\", scale = " + intScale + " })";
                if (extName) {
                    lua += " hl.monitor({ output = \"" + extName + "\", disabled = true })";
                }
            } else if (m === "extend") {
                lua = "hl.monitor({ output = \"" + intName + "\", mode = \"" + intMode + "\", position = \"0x0\", scale = " + intScale + " }) "
                    + "hl.monitor({ output = \"" + extName + "\", mode = \"preferred\", position = \"auto-right\", scale = 1 })";
            } else if (m === "mirror") {
                lua = "hl.monitor({ output = \"" + intName + "\", mode = \"" + intMode + "\", position = \"0x0\", scale = " + intScale + " }) "
                    + "hl.monitor({ output = \"" + extName + "\", mode = \"preferred\", position = \"auto\", scale = 1, mirror = \"" + intName + "\" })";
            } else if (m === "external") {
                lua = "hl.monitor({ output = \"" + extName + "\", mode = \"preferred\", position = \"0x0\", scale = 1 }) "
                    + "hl.monitor({ output = \"" + intName + "\", disabled = true })";
            } else {
                return;
            }
            root.displayCastMode = m;
            HyprlandService.dispatchMonitorLua(lua);
        } else {
            if (m === "laptop") {
                HyprlandService.dispatchMonitorConf(intName + ", " + intMode + ", 0x0, " + intScale);
                if (extName) HyprlandService.dispatchMonitorConf(extName + ", disable");
            } else if (m === "extend") {
                HyprlandService.dispatchMonitorConf(intName + ", " + intMode + ", 0x0, " + intScale);
                HyprlandService.dispatchMonitorConf(extName + ", preferred, auto-right, 1");
            } else if (m === "mirror") {
                HyprlandService.dispatchMonitorConf(intName + ", " + intMode + ", 0x0, " + intScale);
                HyprlandService.dispatchMonitorConf(extName + ", preferred, auto, 1, mirror, " + intName);
            } else if (m === "external") {
                HyprlandService.dispatchMonitorConf(extName + ", preferred, 0x0, 1");
                HyprlandService.dispatchMonitorConf(intName + ", disable");
            } else {
                return;
            }
            root.displayCastMode = m;
        }
        displaysRefreshTimer.restart();
    }
}
