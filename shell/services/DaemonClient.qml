pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import "../config"

// Core HTTP + NDJSON streaming client for the headless Rust nova-daemon (127.0.0.1:47920).
// Uses native FileView for ipc.token and curl -K - so tokens never appear in argv.
Singleton {
    id: root

    readonly property string baseUrl: Config.daemonBaseUrl
    property string ipcToken: ""
    readonly property bool tokenReady: ipcToken.length > 0
    property bool connected: false
    property int _reconnectAttempts: 0

    // Typed event signals consumed by domain services
    signal connectionReady()
    signal disconnected()
    signal snapshotReceived(var data)
    signal approvalsReceived(var pendingApprovals, var pendingQuestions)
    signal chatStreamReceived(var ev)
    signal voiceStateReceived(var status)
    signal voiceJobReceived(var ev)
    signal voiceLiveReceived(var ev)
    signal hyprEventReceived(string name, string data)
    signal clipboardChanged()
    signal wallpaperChanged(var state)
    signal vizBarsReceived(var bars)
    signal wakeWordEventReceived(var ev)
    signal recordingStateReceived(var ev)

    FileView {
        id: tokenFile
        path: Config.daemonTokenPath
        preload: true
        printErrors: false
        onLoaded: root._onTokenRead(tokenFile.text())
        onLoadFailed: root._onTokenRead("")
    }

    function _onTokenRead(raw) {
        const clean = String(raw || "").trim();
        if (clean.length > 0) {
            root.ipcToken = clean;
            if (!streamProc.running) {
                streamProc.running = true;
            }
            root.connectionReady();
        } else {
            root.ipcToken = "";
            root.connected = false;
            reconnectTimer.restart();
        }
    }

    function reloadToken() {
        tokenFile.reload();
    }

    Timer {
        id: reconnectTimer
        interval: 1500
        repeat: false
        onTriggered: {
            if (!streamProc.running) {
                tokenFile.reload();
            }
        }
    }

    Timer {
        id: authRetryTimer
        interval: 350
        repeat: false
        property var queue: []
        onTriggered: {
            const pending = authRetryTimer.queue.slice();
            authRetryTimer.queue = [];
            for (let i = 0; i < pending.length; i++) {
                const req = pending[i];
                root.apiRequest(req.method, req.path, req.payload, req.onOk, req.onErr, true, req.timeoutMs);
            }
        }
    }

    // Persistent NDJSON event stream via bash exec curl -K - (no idle shell parent, token kept out of argv)
    Process {
        id: streamProc
        command: [
            "bash", "-c",
            "tok=$(tr -d '\\r\\n' < \"$1\" 2>/dev/null); [ -n \"$tok\" ] || exit 1; exec curl -sN --no-buffer --connect-timeout 5 --keepalive-time 15 -K - \"$2/api/events?compact=1\" <<< \"header = \\\"X-Nova-Token: $tok\\\"\"",
            "_",
            Config.daemonTokenPath,
            Config.daemonBaseUrl
        ]
        running: false

        stdout: SplitParser {
            onRead: data => root.handleStreamLine(data)
        }

        onExited: {
            root.connected = false;
            root.disconnected();
            root._reconnectAttempts = Math.min(root._reconnectAttempts + 1, 5);
            const backoffs = [1500, 3000, 6000, 15000, 30000];
            reconnectTimer.interval = backoffs[Math.min(root._reconnectAttempts - 1, backoffs.length - 1)];
            reconnectTimer.restart();
        }
    }

    function handleStreamLine(rawLine) {
        const line = String(rawLine || "").trim();
        if (!line) return;
        let ev = null;
        try {
            ev = JSON.parse(line);
        } catch (e) {
            return;
        }
        if (!ev || !ev.type) return;

        root.connected = true;
        root._reconnectAttempts = 0;

        if (ev.type === "ping") return;
        if (ev.type === "approvals") {
            root.approvalsReceived(
                Array.isArray(ev.pendingApprovals) ? ev.pendingApprovals : [],
                Array.isArray(ev.pendingQuestions) ? ev.pendingQuestions : []
            );
            return;
        }
        if (ev.type === "snapshot" && ev.data) {
            root.snapshotReceived(ev.data);
            return;
        }
        if (ev.type === "chat_stream") {
            root.chatStreamReceived(ev);
            return;
        }
        if (ev.type === "voice_state" && ev.status) {
            root.voiceStateReceived(ev.status);
            return;
        }
        if (ev.type === "voice_job") {
            root.voiceJobReceived(ev);
            return;
        }
        if (ev.type === "voice_live") {
            root.voiceLiveReceived(ev);
            return;
        }
        if (ev.type === "hypr_event" && ev.name) {
            root.hyprEventReceived(String(ev.name), String(ev.data || ""));
            return;
        }
        if (ev.type === "clipboard_changed") {
            root.clipboardChanged();
            return;
        }
        if (ev.type === "wallpaper_changed" && ev.state) {
            root.wallpaperChanged(ev.state);
            return;
        }
        if (ev.type === "viz_bars" && Array.isArray(ev.bars)) {
            root.vizBarsReceived(ev.bars);
            return;
        }
        if (ev.type === "wake_word") {
            root.wakeWordEventReceived(ev);
            return;
        }
        if (ev.type === "recording_state") {
            root.recordingStateReceived(ev);
            return;
        }
    }

    function apiRequest(method, path, payload, onOk, onErr, _retriedAuth, timeoutMs) {
        if (!root.ipcToken) {
            if (onErr) onErr("Daemon token not ready");
            return;
        }
        const xhr = new XMLHttpRequest();
        xhr.open(method, root.baseUrl + path, true);
        xhr.timeout = timeoutMs || 20000;
        xhr.setRequestHeader("X-Nova-Token", root.ipcToken);
        xhr.setRequestHeader("Content-Type", "application/json");
        xhr.ontimeout = function() {
            if (onErr) onErr("Request timed out");
        };
        xhr.onerror = function() {
            if (onErr) onErr("Network error communicating with daemon");
        };
        xhr.onreadystatechange = function() {
            if (xhr.readyState !== XMLHttpRequest.DONE) return;
            if (xhr.status === 0) return;
            if (xhr.status === 401 && !_retriedAuth) {
                tokenFile.reload();
                const q = authRetryTimer.queue.slice();
                q.push({ method: method, path: path, payload: payload, onOk: onOk, onErr: onErr, timeoutMs: timeoutMs });
                authRetryTimer.queue = q;
                if (!authRetryTimer.running) authRetryTimer.start();
                return;
            }
            let parsed = null;
            try {
                if (xhr.responseText && xhr.responseText.trim().length > 0) {
                    parsed = JSON.parse(xhr.responseText);
                }
            } catch (e) {
                parsed = null;
            }
            if (xhr.status >= 200 && xhr.status < 300) {
                if (onOk) onOk(parsed || { ok: true });
            } else {
                const errMsg = (parsed && parsed.error) ? parsed.error : ("HTTP " + xhr.status);
                if (onErr) onErr(errMsg);
            }
        };
        if (payload !== undefined && payload !== null && method !== "GET") {
            xhr.send(JSON.stringify(payload));
        } else {
            xhr.send();
        }
    }

    // Convenience wrapper that always resolves onDone({ ok: false, error }) on failure
    function apiCall(method, path, payload, onDone, errFallback) {
        root.apiRequest(
            method,
            path,
            payload,
            res => { if (onDone) onDone(res); },
            err => {
                if (onDone) {
                    const out = Object.assign({ ok: false, error: err }, errFallback || {});
                    onDone(out);
                }
            }
        );
    }
}
