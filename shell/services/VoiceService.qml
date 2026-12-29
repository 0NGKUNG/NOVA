pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import "../config"
import "."

// Voice dictation & live voice state (dead legacy Jarvis/PTT/TTS commands removed).
// Emits signals so ShellCoordinator can route transcripts and notes to ChatService & IslandState.
Singleton {
    id: root

    signal voiceTranscriptReady(string text)
    signal voiceError(string message)
    signal voiceNoteReady(string label, string body, var transcript)
    signal liveThreadCreateRequested(string title, string modeId, string modelName)
    signal liveTurnMessageReady(string threadId, string role, string text, string modelName)

    property string voiceState: "idle" // idle | recording | transcribing | summarizing | speaking | live_talk | live_translate
    property string voiceActiveModeId: "note-record"
    property double voiceRecordingElapsed: 0
    property var voiceLiveBands: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
    property string voiceLiveSpeaker: "listening"
    property string voiceLiveModelName: "gemini-live-1"
    property string pendingVoiceDraft: ""
    property string _voiceLiveUserLine: ""
    property string _voiceLiveModelLine: ""
    property string _voiceLiveThreadId: ""
    property string _activeLiveSessionId: ""

    readonly property string voiceElapsedText: {
        const total = Math.max(0, Math.floor(voiceRecordingElapsed));
        const mins = Math.floor(total / 60);
        const secs = total % 60;
        return mins + ":" + (secs < 10 ? "0" : "") + secs;
    }

    Component.onCompleted: {
        if (DaemonClient.tokenReady) root.refreshVoiceStatus();
    }

    function setLiveThreadId(tid) {
        root._voiceLiveThreadId = String(tid || "");
    }

    function _zeroBands() {
        return [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0];
    }

    Timer {
        id: voiceRecordTicker
        interval: 1000
        repeat: true
        running: root.voiceState === "recording"
        onTriggered: root.voiceRecordingElapsed += 1
    }

    Connections {
        target: DaemonClient
        function onConnectionReady() {
            root.refreshVoiceStatus();
        }
        function onDisconnected() {
            root.voiceState = "idle";
            root.voiceLiveBands = root._zeroBands();
            root.voiceLiveSpeaker = "listening";
            root._voiceLiveThreadId = "";
            root._activeLiveSessionId = "";
            root._voiceLiveUserLine = "";
            root._voiceLiveModelLine = "";
        }
        function onVoiceStateReceived(status) {
            root.applyVoiceStatus(status);
        }
        function onVoiceJobReceived(ev) {
            root._handleVoiceJob(ev);
        }
        function onVoiceLiveReceived(ev) {
            root._handleVoiceLive(ev);
        }
    }

    function applyVoiceStatus(s) {
        if (!s || typeof s !== "object") return;
        const nextState = String(s.state || "idle");
        root.voiceState = nextState;
        if (s.activeModeId) root.voiceActiveModeId = String(s.activeModeId);
        if (nextState === "recording") {
            root.voiceRecordingElapsed = Number(s.recordingElapsedSecs || 0);
            root.voiceLiveSpeaker = "recording";
        } else {
            root.voiceRecordingElapsed = 0;
            if (nextState !== "live_talk" && nextState !== "live_translate") {
                root._activeLiveSessionId = "";
                root.voiceLiveBands = root._zeroBands();
                root.voiceLiveSpeaker = "listening";
            }
        }
    }

    function refreshVoiceStatus() {
        DaemonClient.apiRequest("GET", "/api/chat/voice/status", null, res => {
            if (res && res.status) root.applyVoiceStatus(res.status);
        }, null);
    }

    function _handleVoiceJob(ev) {
        const jkind = ev.event || "";
        if (jkind === "done") {
            const hasSummary = !!(ev.summary && String(ev.summary).trim().length > 0);
            const rawTranscript = (ev.transcript && String(ev.transcript).trim().length > 0)
                ? String(ev.transcript)
                : null;
            if (ev.modeId === "ptt" && !hasSummary && rawTranscript) {
                root.pendingVoiceDraft = rawTranscript;
                root.voiceTranscriptReady(rawTranscript);
                return;
            }
            const body = hasSummary ? String(ev.summary) : (rawTranscript || "");
            const footer = ev.notePath
                ? ("\n\n---\n_Saved note:_ `" + String(ev.notePath) + "`")
                : "";
            root.voiceNoteReady(
                "NOVA · " + String(ev.modeId || "voice"),
                body + footer,
                hasSummary ? rawTranscript : null
            );
        } else if (jkind === "error") {
            root.voiceError(String(ev.error || "Voice job failed"));
        }
    }

    function _flushLiveTurnBuffers() {
        if (root._voiceLiveUserLine.trim().length > 0) {
            root.liveTurnMessageReady(root._voiceLiveThreadId, "user", root._voiceLiveUserLine.trim(), root.voiceLiveModelName);
            root._voiceLiveUserLine = "";
        }
        if (root._voiceLiveModelLine.trim().length > 0) {
            root.liveTurnMessageReady(root._voiceLiveThreadId, "assistant", root._voiceLiveModelLine.trim(), root.voiceLiveModelName);
            root._voiceLiveModelLine = "";
        }
    }

    function _handleVoiceLive(ev) {
        const lkind = ev.event || "";
        const evSid = String(ev.sessionId || "");
        if (lkind === "ready") {
            root._activeLiveSessionId = evSid;
            root._voiceLiveUserLine = "";
            root._voiceLiveModelLine = "";
            root.voiceLiveSpeaker = "listening";
            root.voiceLiveModelName = (ev.modeId === "translate") ? "gemini-4-live-translate" : "gemini-live-1";
            const label = (ev.modeId === "translate") ? "Translate" : "Live";
            const d = new Date();
            const months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];
            const hh = (d.getHours() < 10 ? "0" : "") + d.getHours();
            const mm = (d.getMinutes() < 10 ? "0" : "") + d.getMinutes();
            const title = label + " · " + months[d.getMonth()] + " " + d.getDate() + " " + hh + ":" + mm;
            root.liveThreadCreateRequested(title, String(ev.modeId || "live"), root.voiceLiveModelName);
        } else if (lkind === "level") {
            const isRecording = root.voiceState === "recording";
            if (!isRecording && root.voiceState !== "live_talk" && root.voiceState !== "live_translate") return;
            if (!isRecording && root._activeLiveSessionId && evSid && evSid !== root._activeLiveSessionId) return;
            if (ev.speaker) root.voiceLiveSpeaker = String(ev.speaker);
            const level = Math.max(0.0, Math.min(1.0, Number(ev.level || 0)));
            if (Array.isArray(ev.bands) && ev.bands.length === 18) {
                root.voiceLiveBands = ev.bands;
            } else if (level === 0.0) {
                root.voiceLiveBands = root._zeroBands();
            }
        } else if (lkind === "input_transcript") {
            if (root._activeLiveSessionId && evSid && evSid !== root._activeLiveSessionId) return;
            root._voiceLiveUserLine += String(ev.text || "");
        } else if (lkind === "output_transcript") {
            if (root._activeLiveSessionId && evSid && evSid !== root._activeLiveSessionId) return;
            if (root._voiceLiveUserLine.trim().length > 0) {
                root.liveTurnMessageReady(root._voiceLiveThreadId, "user", root._voiceLiveUserLine.trim(), root.voiceLiveModelName);
                root._voiceLiveUserLine = "";
            }
            root._voiceLiveModelLine += String(ev.text || "");
        } else if (lkind === "turn_complete") {
            if (root._activeLiveSessionId && evSid && evSid !== root._activeLiveSessionId) return;
            root._flushLiveTurnBuffers();
        } else if (lkind === "interrupted") {
            if (root._activeLiveSessionId && evSid && evSid !== root._activeLiveSessionId) return;
            if (root._voiceLiveModelLine.trim().length > 0) {
                root.liveTurnMessageReady(root._voiceLiveThreadId, "assistant", root._voiceLiveModelLine.trim(), root.voiceLiveModelName);
            }
            root._voiceLiveModelLine = "";
            root.voiceLiveBands = root._zeroBands();
            root.voiceLiveSpeaker = "user";
        } else if (lkind === "error") {
            root.voiceError(String(ev.error || "Live voice session error"));
        } else if (lkind === "closed") {
            if (root._activeLiveSessionId && evSid && evSid !== root._activeLiveSessionId) return;
            root._activeLiveSessionId = "";
            root._flushLiveTurnBuffers();
            root.voiceLiveBands = root._zeroBands();
            root.voiceLiveSpeaker = "listening";
            root._voiceLiveThreadId = "";
            if (ev.error) root.voiceError(String(ev.error));
        }
    }

    function toggleVoiceDictation() {
        if (root.voiceState === "recording") {
            DaemonClient.apiRequest("POST", "/api/chat/voice/stop", { dispatchCommand: false }, res => {
                if (res && res.status) root.applyVoiceStatus(res.status);
            }, err => root.voiceError(err || "Failed to stop recording"));
            return;
        }
        DaemonClient.apiRequest("POST", "/api/chat/voice/start", { modeId: "ptt", dispatchCommand: false }, res => {
            if (res && res.status) root.applyVoiceStatus(res.status);
        }, err => root.voiceError(err || "Could not start voice recording"));
    }

    function cancelVoiceActive() {
        DaemonClient.apiRequest("POST", "/api/chat/voice/cancel", {}, res => {
            if (res && res.status) root.applyVoiceStatus(res.status);
        }, null);
    }

    function reportNotchContext(isOpen, activeTab, systemSubTab) {
        if (root.voiceState !== "live_talk") return;
        DaemonClient.apiRequest("POST", "/api/notch/context", {
            open: !!isOpen,
            activeTab: String(activeTab || "search"),
            systemSubTab: String(systemSubTab || "controls")
        }, null, null);
    }

    // ---- Offline Wake Word ("Hey NOVA") ----
    property bool wakeWordEnabled: false
    property bool wakeWordReady: false
    property string wakeWordModel: ""
    property string wakeWordError: ""

    readonly property bool _wakeWordShouldRun: root.wakeWordEnabled
        && !root._wakeRestartPending
        && root.voiceState === "idle"
        && !AudioService.micMuted
    readonly property string _wakeScriptPath: Config.scriptPath("nova-wakeword.py")

    FileView {
        id: wakeWordStateFile
        path: Config.dataDir + "/wakeword-state.json"
        preload: true
        atomicWrites: true
        printErrors: false
        onLoaded: {
            try {
                const parsed = JSON.parse(wakeWordStateFile.text());
                if (parsed && typeof parsed.enabled === "boolean") {
                    root.wakeWordEnabled = parsed.enabled;
                }
            } catch (e) {
                // Ignore invalid JSON
            }
        }
    }

    function _saveWakeWordState() {
        wakeWordStateFile.setText(JSON.stringify({ enabled: !!root.wakeWordEnabled }));
    }

    function toggleWakeWord() {
        root.wakeWordError = "";
        root.wakeWordEnabled = !root.wakeWordEnabled;
        root._saveWakeWordState();
    }

    property bool _wakeRestartPending: false

    Timer {
        id: wakeRestartTimer
        interval: 120
        repeat: false
        onTriggered: {
            root._wakeRestartPending = false;
        }
    }

    function restartWakeWordIfRunning() {
        if (!root.wakeWordEnabled) return;
        root._wakeRestartPending = true;
        wakeRestartTimer.restart();
    }

    function _triggerLiveFromWake() {
        DaemonClient.apiRequest("POST", "/api/chat/live/toggle", { modeId: "live" }, res => {
            if (res && res.status) root.applyVoiceStatus(res.status);
        }, err => root.voiceError(err || "Could not start Live Voice from wake word"));
    }

    Process {
        id: wakeWordProc
        running: root._wakeWordShouldRun
        command: [
            "bash", "-c",
            "VENV=\"${XDG_DATA_HOME:-$HOME/.local/share}/nova/wakeword-venv/bin/python3\"; "
            + "if [ -x \"$VENV\" ]; then exec \"$VENV\" \"$1\"; else exec python3 \"$1\"; fi",
            "_",
            root._wakeScriptPath
        ]

        stdout: SplitParser {
            onRead: line => {
                const s = String(line || "").trim();
                if (!s) return;
                try {
                    const ev = JSON.parse(s);
                    if (ev.event === "ready") {
                        root.wakeWordReady = true;
                        root.wakeWordModel = String(ev.model || "");
                        root.wakeWordError = "";
                    } else if (ev.event === "wake") {
                        if (root.voiceState === "idle" && root.wakeWordEnabled) {
                            root._triggerLiveFromWake();
                        }
                    } else if (ev.event === "error") {
                        root.wakeWordReady = false;
                        root.wakeWordError = String(ev.message || "Wake word error");
                        root.wakeWordEnabled = false;
                        root.voiceError(root.wakeWordError);
                    }
                } catch (e) {
                    // Ignore non-JSON output from underlying audio libs
                }
            }
        }

        onExited: (code) => {
            root.wakeWordReady = false;
            if (code !== 0 && root.wakeWordEnabled && root._wakeWordShouldRun) {
                root.wakeWordEnabled = false;
                if (!root.wakeWordError) {
                    root.wakeWordError = "Wake word listener stopped (exit " + code + ")";
                }
            }
        }
    }
}
