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
        if (DaemonClient.tokenReady) {
            root.refreshVoiceStatus();
            root._hydrateWakeWordStatus();
            root._syncWakeWord(false);
        }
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
            root._hydrateWakeWordStatus();
            root._syncWakeWord(false);
        }
        function onDisconnected() {
            root.voiceState = "idle";
            root.voiceLiveBands = root._zeroBands();
            root.voiceLiveSpeaker = "listening";
            root._voiceLiveThreadId = "";
            root._activeLiveSessionId = "";
            root._voiceLiveUserLine = "";
            root._voiceLiveModelLine = "";
            root.wakeWordReady = false;
            root._lastSyncedWakeEnabled = null;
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
        function onWakeWordEventReceived(ev) {
            root._handleWakeWordEvent(ev);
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

    // ---- Offline Wake Word ("Hey NOVA", native in-process ONNX via nova-daemon) ----
    property bool wakeWordEnabled: false
    property bool wakeWordReady: false
    property string wakeWordModel: ""
    property string wakeWordError: ""
    property var _lastSyncedWakeEnabled: null

    readonly property bool _wakeWordShouldRun: root.wakeWordEnabled
        && root.voiceState === "idle"
        && !AudioService.micMuted

    on_WakeWordShouldRunChanged: root._syncWakeWord(false)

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
        root._syncWakeWord(false);
    }

    function restartWakeWordIfRunning() {
        if (!root.wakeWordEnabled || !root._wakeWordShouldRun) return;
        root._syncWakeWord(true);
    }

    function _hydrateWakeWordStatus() {
        if (!DaemonClient.tokenReady) return;
        DaemonClient.apiRequest("GET", "/api/chat/wakeword", null, res => {
            if (!res) return;
            root.wakeWordReady = !!res.ready;
            if (res.model) root.wakeWordModel = String(res.model);
            if (res.lastError) root.wakeWordError = String(res.lastError);
        }, null);
    }

    function _syncWakeWord(forceRestart) {
        if (!DaemonClient.tokenReady) return;
        const desired = !!root._wakeWordShouldRun;
        if (!forceRestart && root._lastSyncedWakeEnabled === desired) return;
        root._lastSyncedWakeEnabled = desired;
        DaemonClient.apiRequest("POST", "/api/chat/wakeword", {
            enabled: desired,
            restart: !!forceRestart
        }, res => {
            if (!res) return;
            root.wakeWordReady = !!res.ready;
            if (res.model) root.wakeWordModel = String(res.model);
            if (res.lastError) root.wakeWordError = String(res.lastError);
        }, err => {
            root._lastSyncedWakeEnabled = null;
            if (desired) {
                root.wakeWordReady = false;
                root.wakeWordError = String(err || "Wake word listener failed to start");
                root.wakeWordEnabled = false;
                root._saveWakeWordState();
                root.voiceError(root.wakeWordError);
            }
        });
    }

    function _handleWakeWordEvent(ev) {
        if (!ev || typeof ev !== "object") return;
        const kind = String(ev.event || "");
        if (kind === "ready") {
            root.wakeWordReady = true;
            root.wakeWordModel = String(ev.model || "");
            root.wakeWordError = "";
        } else if (kind === "wake") {
            if (root.voiceState === "idle" && root.wakeWordEnabled) {
                root._triggerLiveFromWake();
            }
        } else if (kind === "stopped") {
            root.wakeWordReady = false;
        } else if (kind === "error") {
            root.wakeWordReady = false;
            root.wakeWordError = String(ev.message || "Wake word error");
            root.wakeWordEnabled = false;
            root._lastSyncedWakeEnabled = false;
            root._saveWakeWordState();
            root.voiceError(root.wakeWordError);
        }
    }

    function _triggerLiveFromWake() {
        DaemonClient.apiRequest("POST", "/api/chat/live/toggle", { modeId: "live" }, res => {
            if (res && res.status) root.applyVoiceStatus(res.status);
        }, err => root.voiceError(err || "Could not start Live Voice from wake word"));
    }
}
