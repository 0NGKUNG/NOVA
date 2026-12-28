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

    Component.onCompleted: {
        refreshBrightness();
        refreshNightLight();
        refreshPowerSaver();
        refreshChargeLimit();
        refreshAutoRotate();
        refreshDisplays();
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

    // ---- Brightness (brightnessctl) ----
    property int brightnessPercent: 50
    property bool _pendingBrightnessOsd: false
    property int _queuedBrightness: -1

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
                    root.brightnessOsdRequested();
                }
            }
        }
    }

    Process {
        id: brightSetProc
        running: false
        onExited: {
            if (root._queuedBrightness >= 0) {
                const next = root._queuedBrightness;
                root._queuedBrightness = -1;
                brightSetProc.command = ["brightnessctl", "set", next + "%"];
                brightSetProc.running = true;
            } else {
                root.refreshBrightness();
            }
        }
    }

    function refreshBrightness() {
        if (!brightProc.running && !brightSetProc.running && root._queuedBrightness < 0) {
            brightProc.running = true;
        }
    }

    function triggerBrightnessOsd() {
        root._pendingBrightnessOsd = true;
        if (brightProc.running) {
            root.brightnessOsdRequested();
        } else {
            refreshBrightness();
        }
    }

    function setBrightnessPercent(pct) {
        const clamped = Math.max(5, Math.min(100, Math.round(pct)));
        root.brightnessPercent = clamped;
        root.brightnessOsdRequested();
        if (brightSetProc.running) {
            root._queuedBrightness = clamped;
        } else {
            brightSetProc.command = ["brightnessctl", "set", clamped + "%"];
            brightSetProc.running = true;
        }
    }

    // ---- Uni Power Saver preset ($XDG_CONFIG_HOME/hypr/scripts/power-saver.sh) ----
    property bool powerSaverActive: PowerProfiles.profile === PowerProfile.PowerSaver
    readonly property string _powerSaverScript: Config.powerSaverScript

    Process {
        id: powerSaverCheckProc
        command: [root._powerSaverScript, "status"]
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
        command: [root._powerSaverScript, "toggle"]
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

    // ---- Night Light (on-demand hyprsunset) ----
    property bool nightLightEnabled: false
    property int nightLightTemp: 4000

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
        if (root.nightLightEnabled) setNightLight(true);
    }

    // ---- 80% Battery Charge Limit (hp-charge-limit-rs) ----
    property bool chargeLimitEnabled: true
    property bool chargeLimitAvailable: false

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
        onExited: root.refreshChargeLimit()
    }

    function refreshChargeLimit() {
        if (!chargeLimitStatusProc.running) chargeLimitStatusProc.running = true;
    }

    function setChargeLimit(enabled) {
        if (chargeLimitSetProc.running) return;
        const want = !!enabled;
        const arg = want ? "off" : "on";
        root.chargeLimitEnabled = want;
        chargeLimitSetProc.command = [
            "sh", "-c",
            "sudo -n /usr/bin/hp-charge-limit-rs bypass " + arg + " >/dev/null 2>&1 || pkexec /usr/bin/hp-charge-limit-rs bypass " + arg + " >/dev/null 2>&1"
        ];
        chargeLimitSetProc.running = true;
    }

    function toggleChargeLimit() {
        setChargeLimit(!root.chargeLimitEnabled);
    }

    // ---- Stay Awake (systemd-inhibit --what=idle) ----
    property bool stayAwakeEnabled: false

    Process {
        id: stayAwakeProc
        running: root.stayAwakeEnabled || VoiceService.voiceState === "live_talk"
        command: ["systemd-inhibit", "--what=idle", "--who=NOVA", "--why=Stay Awake", "sleep", "infinity"]
    }

    function setStayAwake(enabled) {
        root.stayAwakeEnabled = !!enabled;
    }

    function toggleStayAwake() {
        setStayAwake(!root.stayAwakeEnabled);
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

    // ---- Display Cast Mode Switcher (via HyprlandService.dispatchMonitorLua) ----
    property var displays: []
    property string internalMonitorName: Config.defaultInternalMonitor
    property string externalMonitorName: ""
    property bool hasExternalMonitor: false
    property string displayCastMode: "laptop"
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
        onExited: {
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
                    if (name === Config.defaultInternalMonitor || name.indexOf("eDP") === 0 || name.indexOf("LVDS") === 0) internalMon = m;
                    else if (!externalMon) externalMon = m;
                }
                root.displays = list;
                root.internalMonitorName = internalMon ? String(internalMon.name) : Config.defaultInternalMonitor;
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
        const intName = root.internalMonitorName || Config.defaultInternalMonitor;
        const extName = root.externalMonitorName;
        if (!/^[A-Za-z0-9._-]+$/.test(intName)) return;
        if (extName && !/^[A-Za-z0-9._-]+$/.test(extName)) return;
        const intMode = root.powerSaverActive ? Config.internalModeSaver : Config.internalModeNormal;
        const intScale = Config.internalScale;
        if (!extName && m !== "laptop") return;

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
        displaysRefreshTimer.restart();
    }
}
