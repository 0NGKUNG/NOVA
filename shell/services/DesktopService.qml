pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io

// Pure OS/desktop state: fullscreen detection, system clock, and keyboard layout.
// Emits signals instead of mutating UI singletons directly.
Singleton {
    id: root

    signal fullscreenChanged(bool active)
    signal keyboardLayoutOsdRequested()

    // ---- Fullscreen Detection (event-driven via Quickshell.Hyprland) ----
    readonly property bool fullscreenActive: !!(Hyprland.focusedWorkspace && Hyprland.focusedWorkspace.hasFullscreen)

    onFullscreenActiveChanged: root.fullscreenChanged(root.fullscreenActive)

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
    property string _devicesBuf: ""

    function parseLayoutName(raw) {
        if (!raw) return "EN";
        return String(raw).toLowerCase().includes("thai") ? "TH" : "EN";
    }

    Process {
        id: initLayoutProc
        command: ["hyprctl", "devices", "-j"]
        running: true
        stdout: SplitParser {
            onRead: data => {
                root._devicesBuf += String(data || "");
            }
        }
        onExited: {
            try {
                const parsed = JSON.parse(root._devicesBuf || "{}");
                const kbs = Array.isArray(parsed.keyboards) ? parsed.keyboards : [];
                for (let i = 0; i < kbs.length; i++) {
                    if (kbs[i] && kbs[i].main) {
                        const km = String(kbs[i].active_keymap || "").trim();
                        if (km.length > 0) root.keyboardLayout = root.parseLayoutName(km);
                        break;
                    }
                }
            } catch (e) {
                // Keep default EN layout if hyprctl JSON fails
            }
            root._devicesBuf = "";
        }
    }

    // Debounce Hyprland workspace refreshes during bursts of move/fullscreen/close events
    Timer {
        id: wsRefreshDebounce
        interval: 60
        repeat: false
        onTriggered: {
            if (Hyprland.monitors.values.length > 0) Hyprland.refreshWorkspaces();
        }
    }

    Connections {
        target: Hyprland
        function onRawEvent(event) {
            if (event.name === "fullscreen"
                || event.name === "closewindow"
                || event.name === "movewindow"
                || event.name === "movewindowv2") {
                wsRefreshDebounce.restart();
            }
            if (event.name === "activelayout") {
                const parts = event.data.split(",");
                if (parts.length >= 2) {
                    const nextLayout = root.parseLayoutName(parts.slice(1).join(","));
                    if (nextLayout !== root.keyboardLayout) {
                        root.keyboardLayout = nextLayout;
                        root.keyboardLayoutOsdRequested();
                    }
                }
            }
        }
    }

    function switchKeyboardLayout() {
        Quickshell.execDetached(["hyprctl", "switchxkblayout", "all", "next"]);
    }
}
