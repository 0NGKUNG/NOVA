pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Mpris
import "../config"

// Shared stereo PipeWire music visualizer feed for BOTH the collapsed notch and SystemTab.
// Runs a single nova-viz.py process while playing and either collapsed or on SystemTab
// (0 cost otherwise) so the adaptive AGC / sensitivity never resets between views.
Singleton {
    id: root

    readonly property int barCount: 24

    readonly property var activePlayer: {
        const list = Mpris.players.values;
        if (!list || list.length === 0) return null;
        let fallback = null;
        for (let i = 0; i < list.length; i++) {
            const p = list[i];
            if (!p) continue;
            if (p.isPlaying) return p;
            if (!fallback) fallback = p;
        }
        return fallback;
    }

    readonly property bool playing: !!(activePlayer && activePlayer.isPlaying)
    property bool _pauseLatch: false
    readonly property bool wanted: !root._pauseLatch && playing && !DesktopService.fullscreenActive && (!IslandState.open || IslandState.activeTab === "system")

    Timer {
        id: pauseLatchTimer
        interval: 600
        repeat: false
        onTriggered: root._pauseLatch = false
    }

    function latchPause() {
        root._pauseLatch = true;
        pauseLatchTimer.restart();
    }

    function clearPauseLatch() {
        root._pauseLatch = false;
        pauseLatchTimer.stop();
    }

    property var bars: [0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0]
    property real meltScale: 0.0

    // Active whenever music is playing or melting down after pause (stage visibility is owned by NovaIsland)
    readonly property bool active: activePlayer !== null && (playing || meltScale > 0.005)
    readonly property bool show: !IslandState.open && active

    // Song-theme palette (published by modules/island/MediaPalette.qml from the album art)
    property color artCol1: Theme.accent
    property color artCol2: Theme.lavender
    property color artCol3: Theme.pink
    property bool isMonochromeArt: false

    Behavior on artCol1 { ColorAnimation { duration: 380; easing.type: Easing.OutCubic } }
    Behavior on artCol2 { ColorAnimation { duration: 380; easing.type: Easing.OutCubic } }
    Behavior on artCol3 { ColorAnimation { duration: 380; easing.type: Easing.OutCubic } }

    function colorFor(idx) {
        if (root.isMonochromeArt) return Theme.alpha(Theme.textWhite, 0.96);
        const t = Math.max(0, Math.min(1, idx / Math.max(1, barCount - 1)));
        const a = t <= 0.5 ? root.artCol1 : root.artCol2;
        const b = t <= 0.5 ? root.artCol2 : root.artCol3;
        const u = t <= 0.5 ? t * 2.0 : (t - 0.5) * 2.0;
        return Qt.rgba(a.r + (b.r - a.r) * u, a.g + (b.g - a.g) * u, a.b + (b.b - a.b) * u, 1.0);
    }

    function _zero() {
        root.bars = [0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0];
    }

    NumberAnimation {
        id: meltAnim
        target: root
        property: "meltScale"
        to: 0.0
        duration: 420
        easing.type: Easing.OutCubic
        onStopped: {
            if (!root.wanted && root.meltScale <= 0.001) root._zero();
        }
    }

    property int _restartAttempts: 0

    Timer {
        id: vizRestartTimer
        interval: 1000
        repeat: false
        onTriggered: {
            if (root.wanted && !vizProc.running) {
                vizProc.running = true;
            }
        }
    }

    Component.onCompleted: {
        vizProc.running = root.wanted;
    }

    onWantedChanged: {
        if (root.wanted) {
            meltAnim.stop();
            vizRestartTimer.stop();
            if (root.meltScale < 0.999) {
                const s = root.meltScale;
                const scaled = [];
                for (let i = 0; i < root.barCount; i++) {
                    scaled.push(s > 0.005 ? Math.round((root.bars[i] || 0) * s) : 0);
                }
                root.bars = scaled;
                root.meltScale = 1.0;
            }
            if (!vizProc.running) vizProc.running = true;
        } else {
            vizRestartTimer.stop();
            root._restartAttempts = 0;
            if (vizProc.running) vizProc.running = false;
            if ((!IslandState.open || IslandState.activeTab === "system") && !DesktopService.fullscreenActive && root.activePlayer !== null && root.meltScale > 0.005) {
                meltAnim.from = root.meltScale;
                meltAnim.restart();
            } else {
                meltAnim.stop();
                root.meltScale = 0.0;
                root._zero();
            }
        }
    }

    Process {
        id: vizProc
        running: false
        command: [
            "sh", "-c",
            "PY=\"${XDG_DATA_HOME:-$HOME/.local/share}/nova/wakeword-venv/bin/python3\"; [ -x \"$PY\" ] || PY=python3; exec \"$PY\" \"$1\"",
            "_", Config.scriptPath("nova-viz.py")
        ]
        onExited: (code, status) => {
            if (root.wanted && root._restartAttempts < 5) {
                root._restartAttempts += 1;
                vizRestartTimer.interval = Math.min(8000, 1000 * root._restartAttempts);
                vizRestartTimer.restart();
            }
        }
        stdout: SplitParser {
            onRead: data => {
                if (!root.wanted) return;
                root._restartAttempts = 0;
                const raw = String(data || "").trim();
                if (!raw) return;
                const parts = raw.split(",");
                if (parts.length < root.barCount) return;
                const next = [];
                let changed = !root.bars || root.bars.length !== root.barCount;
                for (let i = 0; i < root.barCount; i++) {
                    const v = parseInt(parts[i], 10);
                    const clamped = isNaN(v) ? 0 : Math.max(0, Math.min(1000, v));
                    next.push(clamped);
                    if (!changed && root.bars[i] !== clamped) changed = true;
                }
                if (changed) root.bars = next;
                if (root.meltScale !== 1.0) root.meltScale = 1.0;
            }
        }
    }
}
