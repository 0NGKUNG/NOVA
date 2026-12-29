pragma Singleton

import QtQuick
import Quickshell
import "."

// Standalone Pomodoro focus timer (zero daemon dependency).
Singleton {
    id: root

    property bool focusRunning: false
    property string focusMode: "focus" // "focus" | "short" | "long"
    property int focusRemainingSec: 1500
    property int focusTotalSec: 1500

    readonly property string focusTimeText: {
        const s = Math.max(0, focusRemainingSec);
        const mins = Math.floor(s / 60);
        const secs = s % 60;
        return (mins < 10 ? "0" : "") + mins + ":" + (secs < 10 ? "0" : "") + secs;
    }

    readonly property real focusProgress: focusTotalSec > 0
        ? Math.max(0.0, Math.min(1.0, 1.0 - (focusRemainingSec / focusTotalSec)))
        : 0.0

    Timer {
        id: focusTicker
        interval: 1000
        repeat: true
        running: root.focusRunning
        onTriggered: {
            if (root.focusRemainingSec > 1) {
                root.focusRemainingSec -= 1;
            } else {
                root.focusRemainingSec = 0;
                root.focusRunning = false;
                DaemonClient.apiRequest("POST", "/api/system/notify", {
                    appName: "NOVA Focus",
                    summary: "NOVA Focus",
                    body: "Session complete!"
                }, null, null);
            }
        }
    }

    function toggleFocus() {
        if (root.focusRemainingSec <= 0) resetFocus();
        root.focusRunning = !root.focusRunning;
    }

    function setFocusMode(mode) {
        root.focusRunning = false;
        root.focusMode = mode;
        if (mode === "short") {
            root.focusTotalSec = 5 * 60;
        } else if (mode === "long") {
            root.focusTotalSec = 15 * 60;
        } else {
            root.focusTotalSec = 25 * 60;
        }
        root.focusRemainingSec = root.focusTotalSec;
    }

    function resetFocus() {
        root.focusRunning = false;
        root.focusRemainingSec = root.focusTotalSec;
    }
}
