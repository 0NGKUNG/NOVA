pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Pipewire

// Pure audio state backed by native PipeWire + serialized pactl sink discovery.
Singleton {
    id: root

    signal volumeOsdRequested()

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

    // Suppress volume OSD until hydrated and briefly across default-sink switches
    property bool _hydrated: false
    property bool _suppressOsd: false

    Timer {
        id: hydrateTimer
        interval: 900
        repeat: false
        running: true
        onTriggered: root._hydrated = true
    }

    Timer {
        id: sinkSwapSuppressTimer
        interval: 250
        repeat: false
        onTriggered: root._suppressOsd = false
    }

    Component.onCompleted: {
        refreshAudioSinks();
    }

    onVolumePercentChanged: {
        if (root.audioReady && root._hydrated && !root._suppressOsd) {
            root.volumeOsdRequested();
        }
    }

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

    // ---- Audio Output Switcher (serialized defaultSinkProc -> audioSinksProc) ----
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
        onExited: {
            try {
                const raw = JSON.parse(root._audioSinksBuf || "[]");
                const list = [];
                for (let i = 0; i < raw.length; i++) {
                    const s = raw[i];
                    if (!s || !s.name) continue;
                    const sName = String(s.name);
                    const isDef = sName === root.defaultSinkName;
                    // Skip disconnected outputs unless currently selected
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
        root._suppressOsd = true;
        sinkSwapSuppressTimer.restart();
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
        root._suppressOsd = true;
        sinkSwapSuppressTimer.restart();
        root.defaultSinkName = clean;
        setDefaultSinkProc.command = ["pactl", "set-default-sink", clean];
        setDefaultSinkProc.running = true;
    }
}
