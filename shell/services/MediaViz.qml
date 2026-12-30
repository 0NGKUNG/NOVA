pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Services.Mpris
import "../config"

// Shared stereo PipeWire music visualizer feed for BOTH the collapsed notch and SystemTab.
// Driven by nova-daemon's native in-process PipeWire monitor capture + RustFFT stream
// (zero Process {}, zero Python/numpy, zero parec; 0% CPU when paused or hidden).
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
    property bool _daemonWanted: false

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

    function _syncDaemonViz(want, force) {
        const nextWant = !!want;
        if (!DaemonClient.tokenReady) return;
        if (!force && root._daemonWanted === nextWant) return;
        root._daemonWanted = nextWant;
        DaemonClient.apiRequest("POST", "/api/system/viz", { active: nextWant }, null, _err => {
            if (root._daemonWanted === nextWant) root._daemonWanted = !nextWant;
        });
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

    Component.onCompleted: {
        if (DaemonClient.tokenReady && root.wanted) {
            root._syncDaemonViz(true, true);
        }
    }

    onWantedChanged: {
        if (root.wanted) {
            meltAnim.stop();
            if (root.meltScale < 0.999) {
                const s = root.meltScale;
                const scaled = [];
                for (let i = 0; i < root.barCount; i++) {
                    scaled.push(s > 0.005 ? Math.round((root.bars[i] || 0) * s) : 0);
                }
                root.bars = scaled;
                root.meltScale = 1.0;
            }
            root._syncDaemonViz(true, false);
        } else {
            root._syncDaemonViz(false, false);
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

    Connections {
        target: DaemonClient
        function onConnectionReady() {
            if (root.wanted) root._syncDaemonViz(true, true);
        }
        function onVizBarsReceived(incoming) {
            if (!root.wanted || !Array.isArray(incoming) || incoming.length < root.barCount) return;
            const next = [];
            let changed = !root.bars || root.bars.length !== root.barCount;
            for (let i = 0; i < root.barCount; i++) {
                const v = parseInt(incoming[i], 10);
                const clamped = isNaN(v) ? 0 : Math.max(0, Math.min(1000, v));
                next.push(clamped);
                if (!changed && root.bars[i] !== clamped) changed = true;
            }
            if (changed) root.bars = next;
            if (root.meltScale !== 1.0) root.meltScale = 1.0;
        }
    }
}
