pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Services.Pipewire

// Pure audio state backed by native PipeWire + nova-daemon graph/routing API (zero pactl/wpctl).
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
        if (DaemonClient.tokenReady) refreshAudioDevices();
    }

    Connections {
        target: DaemonClient
        function onConnectionReady() {
            root.refreshAudioDevices();
        }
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

    // ---- Audio Output & Input Switchers (native PipeWire via nova-daemon) ----
    property var audioSinks: []
    property string defaultSinkName: ""
    property var audioSources: []
    property string defaultSourceName: ""
    property bool _devicesLoading: false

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

    Timer {
        id: audioDeviceRefreshTimer
        interval: 250
        repeat: false
        onTriggered: root.refreshAudioDevices()
    }

    onDefaultSinkChanged: {
        root._suppressOsd = true;
        sinkSwapSuppressTimer.restart();
        audioDeviceRefreshTimer.restart();
    }

    onDefaultSourceChanged: {
        audioDeviceRefreshTimer.restart();
    }

    function refreshAudioDevices() {
        if (!DaemonClient.tokenReady || root._devicesLoading) return;
        root._devicesLoading = true;
        DaemonClient.apiRequest("GET", "/api/system/audio/devices", null, res => {
            root._devicesLoading = false;
            if (!res || !res.ok) return;
            const defSink = String(res.defaultSink || "");
            const defSource = String(res.defaultSource || "");
            root.defaultSinkName = defSink;
            root.defaultSourceName = defSource;

            const rawSinks = Array.isArray(res.sinks) ? res.sinks : [];
            const sinkList = [];
            for (let i = 0; i < rawSinks.length; i++) {
                const s = rawSinks[i];
                if (!s || !s.name) continue;
                const sName = String(s.name);
                const desc = String(s.description || sName);
                sinkList.push({
                    name: sName,
                    description: desc,
                    label: root._shortSinkLabel(desc, sName),
                    isDefault: sName === defSink
                });
            }
            root.audioSinks = sinkList;

            const rawSources = Array.isArray(res.sources) ? res.sources : [];
            const srcList = [];
            for (let i = 0; i < rawSources.length; i++) {
                const s = rawSources[i];
                if (!s || !s.name) continue;
                const sName = String(s.name);
                if (sName.endsWith(".monitor")) continue;
                const desc = String(s.description || sName);
                const isEc = sName === "nova_voice_clean"
                    || sName.toLowerCase().indexOf("echo") !== -1
                    || desc.toLowerCase().indexOf("echo cancel") !== -1;
                srcList.push({
                    name: sName,
                    description: desc,
                    label: root._shortSourceLabel(desc, sName),
                    isDefault: sName === defSource,
                    isEchoCancel: isEc
                });
            }
            root.audioSources = srcList;
        }, _err => {
            root._devicesLoading = false;
        });
    }

    function refreshAudioSinks() {
        root.refreshAudioDevices();
    }

    function refreshAudioSources() {
        root.refreshAudioDevices();
    }

    function setDefaultAudioSink(sinkName) {
        const clean = String(sinkName || "").trim();
        if (!clean || !DaemonClient.tokenReady) return;
        root._suppressOsd = true;
        sinkSwapSuppressTimer.restart();
        root.defaultSinkName = clean;
        DaemonClient.apiRequest("POST", "/api/system/audio/default", { kind: "sink", name: clean }, _res => {
            audioDeviceRefreshTimer.restart();
        }, _err => {
            audioDeviceRefreshTimer.restart();
        });
    }

    function setDefaultAudioSource(sourceName) {
        const clean = String(sourceName || "").trim();
        if (!clean || !DaemonClient.tokenReady) return;
        root.defaultSourceName = clean;
        DaemonClient.apiRequest("POST", "/api/system/audio/default", { kind: "source", name: clean }, _res => {
            audioDeviceRefreshTimer.restart();
        }, _err => {
            audioDeviceRefreshTimer.restart();
        });
    }
}
