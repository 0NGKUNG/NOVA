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
    readonly property int micVolumePercent: micReady ? Math.round(defaultSource.audio.volume * 100) : 0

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
        refreshAudioSources();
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

    function setMicVolumePercent(pct) {
        if (!micReady) return;
        const clamped = Math.max(0, Math.min(100, Math.round(pct)));
        defaultSource.audio.volume = clamped / 100.0;
        if (clamped > 0 && defaultSource.audio.muted) {
            defaultSource.audio.muted = false;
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

    // ---- Audio Input / Microphone Switcher (serialized defaultSourceProc -> audioSourcesProc) ----
    property var audioSources: []
    property string defaultSourceName: ""
    property string _audioSourcesBuf: ""

    readonly property bool echoCancelAvailable: {
        for (let i = 0; i < audioSources.length; i++) {
            if (audioSources[i] && audioSources[i].isEchoCancel) return true;
        }
        return false;
    }

    readonly property bool echoCancelActive: {
        const n = String(defaultSourceName || "").toLowerCase();
        if (n === "nova_voice_clean" || n.indexOf("echo") !== -1) return true;
        for (let i = 0; i < audioSources.length; i++) {
            const s = audioSources[i];
            if (s && s.name === defaultSourceName && s.isEchoCancel) return true;
        }
        return false;
    }

    function _shortSourceLabel(rawDesc, rawName) {
        const d = String(rawDesc || "");
        const n = String(rawName || "").toLowerCase();
        if (n === "nova_voice_clean") return "NOVA Clean Mic";
        if (n.indexOf("bluez_input") !== -1 || d.toLowerCase().indexOf("bluetooth") !== -1) return "Bluetooth Mic";
        if (d.toLowerCase().indexOf("usb") !== -1 || n.indexOf("usb") !== -1) return "USB Mic";
        if (d.toLowerCase().indexOf("headset") !== -1 || n.indexOf("headset") !== -1) return "Headset Mic";
        if (d.toLowerCase().indexOf("digital microphone") !== -1) return "Internal Mic (Digital)";
        if (d.toLowerCase().indexOf("stereo microphone") !== -1) return "Internal Mic (Stereo)";
        const trimmed = d.replace(/^.*?(Controller|Audio)\s+/i, "").trim();
        return trimmed.length > 0 ? trimmed : "Microphone";
    }

    function audioSourceIcon(src) {
        if (!src) return "󰍬";
        const n = String(src.name || "").toLowerCase();
        const l = String(src.label || "").toLowerCase();
        if (src.isEchoCancel) return "󰚩";
        if (n.indexOf("bluez") !== -1 || l.indexOf("headset") !== -1) return "󰋎";
        return "󰍬";
    }

    Process {
        id: defaultSourceProc
        command: ["pactl", "get-default-source"]
        running: false
        stdout: SplitParser {
            onRead: data => {
                const s = String(data || "").trim();
                if (s.length > 0) root.defaultSourceName = s;
            }
        }
        onExited: {
            if (!audioSourcesProc.running) {
                root._audioSourcesBuf = "";
                audioSourcesProc.running = true;
            }
        }
    }

    Process {
        id: audioSourcesProc
        command: ["pactl", "-f", "json", "list", "sources"]
        running: false
        stdout: SplitParser {
            onRead: data => {
                root._audioSourcesBuf += String(data || "");
            }
        }
        onExited: {
            try {
                const raw = JSON.parse(root._audioSourcesBuf || "[]");
                const list = [];
                for (let i = 0; i < raw.length; i++) {
                    const s = raw[i];
                    if (!s || !s.name) continue;
                    const sName = String(s.name);
                    if (sName.endsWith(".monitor") || (s.monitor_of !== undefined && s.monitor_of !== null)) continue;
                    const desc = String(s.description || sName);
                    const isEc = sName === "nova_voice_clean"
                        || sName.toLowerCase().indexOf("echo") !== -1
                        || desc.toLowerCase().indexOf("echo cancel") !== -1;
                    list.push({
                        name: sName,
                        description: desc,
                        label: root._shortSourceLabel(desc, sName),
                        isDefault: sName === root.defaultSourceName,
                        isEchoCancel: isEc
                    });
                }
                root.audioSources = list;
            } catch (e) {
                // Keep previous list on parse hiccup
            }
            root._audioSourcesBuf = "";
        }
    }

    Process {
        id: setDefaultSourceProc
        running: false
        onExited: audioSourceRefreshTimer.restart()
    }

    Timer {
        id: audioSourceRefreshTimer
        interval: 250
        repeat: false
        onTriggered: root.refreshAudioSources()
    }

    onDefaultSourceChanged: {
        audioSourceRefreshTimer.restart();
    }

    function refreshAudioSources() {
        if (!defaultSourceProc.running) {
            defaultSourceProc.running = true;
        } else if (!audioSourcesProc.running) {
            root._audioSourcesBuf = "";
            audioSourcesProc.running = true;
        }
    }

    function setDefaultAudioSource(sourceName) {
        const clean = String(sourceName || "").trim();
        if (!clean || setDefaultSourceProc.running) return;
        root.defaultSourceName = clean;
        setDefaultSourceProc.command = ["pactl", "set-default-source", clean];
        setDefaultSourceProc.running = true;
    }
}
