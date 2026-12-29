pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Hyprland
import "."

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

    function parseLayoutName(raw) {
        if (!raw) return "EN";
        return String(raw).toLowerCase().includes("thai") ? "TH" : "EN";
    }

    function _refreshInitialLayout() {
        if (!DaemonClient.tokenReady) return;
        DaemonClient.apiRequest("GET", "/api/system/hypr/devices", null, res => {
            const parsed = (res && res.ok && res.devices) ? res.devices : null;
            const kbs = (parsed && Array.isArray(parsed.keyboards)) ? parsed.keyboards : [];
            for (let i = 0; i < kbs.length; i++) {
                if (kbs[i] && kbs[i].main) {
                    const km = String(kbs[i].active_keymap || "").trim();
                    if (km.length > 0) root.keyboardLayout = root.parseLayoutName(km);
                    break;
                }
            }
        }, null);
    }

    Component.onCompleted: {
        if (DaemonClient.tokenReady) root._refreshInitialLayout();
    }

    Connections {
        target: DaemonClient
        function onConnectionReady() {
            root._refreshInitialLayout();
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
        DaemonClient.apiRequest("POST", "/api/system/hypr/dispatch", {
            mode: "switchxkblayout",
            device: "all",
            action: "next"
        }, null, null);
    }
}
