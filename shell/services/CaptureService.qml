pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Hyprland
import "../config"
import "."

// Notch-native Screen Capture & Screen Recording state machine.
// Both screenshots (zwlr_screencopy) and recordings (VA-API H.264/HEVC + PipeWire AAC MP4)
// run natively inside nova-daemon (/api/capture/screenshot & /api/capture/record/*).
Singleton {
    id: root

    // "idle" | "picking" | "capturing" | "recording" | "preview"
    property string phase: "idle"
    // "screenshot" | "record"
    property string mode: "screenshot"
    // "region" | "window" | "screen"
    property string target: "region"

    property bool recordAudioOut: true
    property bool recordAudioMic: false
    readonly property string screenRecorder: PowerDisplayService.screenRecorder
    readonly property bool hasRecorder: true // Built-in NOVA native VA-API/SW recorder
    readonly property string annotator: PowerDisplayService.annotator
    readonly property bool hasAnnotator: true // Built-in NOVA native annotator

    // Built-in annotator state
    property bool annotating: false
    property string annotatePath: ""
    property int annotateWidth: 0
    property int annotateHeight: 0

    // Active monitor logical coordinates (populated on openPicker)
    property string monName: ""
    property int monX: 0
    property int monY: 0
    property int monW: 1920
    property int monH: 1080

    // Visible windows on active monitor for "window" mode picking
    property var visibleWindows: []
    property var hoveredWindow: null

    // Selection rect in monitor-local logical coordinates
    property int selX: 0
    property int selY: 0
    property int selW: 0
    property int selH: 0
    readonly property bool hasSelection: selW >= 8 && selH >= 8

    // Recording state
    property int recordingElapsedSec: 0
    property string recordingPath: ""
    property string recordingNotice: ""
    readonly property string recordingElapsedText: {
        const total = Math.max(0, Math.floor(recordingElapsedSec));
        const m = Math.floor(total / 60);
        const s = total % 60;
        return (m < 10 ? "0" : "") + m + ":" + (s < 10 ? "0" : "") + s;
    }

    // Preview state
    property string previewPath: ""
    property string previewFilename: ""
    property int previewWidth: 0
    property int previewHeight: 0
    property string previewKind: "image" // "image" | "video"
    property string previewTitle: "Saved & Copied"
    property string previewMeta: ""
    property bool previewHovered: false
    property int previewSerial: 0
    readonly property int previewDismissMs: 3500

    // Internal buffers & pending capture payload
    property string _monitorsBuf: ""
    property string _clientsBuf: ""
    property var _pendingShotPayload: null
    property bool _recordStopPending: false
    property bool _recordUsedHw: true

    Component.onCompleted: {
        if (DaemonClient.tokenReady) root.refreshRecordingStatus();
    }

    Connections {
        target: DaemonClient
        function onConnectionReady() {
            root.refreshRecordingStatus();
        }
        function onRecordingStateReceived(ev) {
            root._handleRecordingEvent(ev);
        }
    }

    function refreshRecordingStatus() {
        if (!DaemonClient.tokenReady) return;
        DaemonClient.apiRequest("GET", "/api/capture/record/status", null, res => {
            if (!res || !res.ok) return;
            if (res.recording) {
                root.recordingPath = String(res.path || "");
                root.recordingElapsedSec = Number(res.elapsedSecs || 0);
                root._recordUsedHw = !!res.usedHw;
                if (root.phase !== "recording") {
                    root.phase = "recording";
                    recordTickTimer.restart();
                }
            } else if (root.phase === "recording" && !root._recordStopPending) {
                recordTickTimer.stop();
                root.phase = "idle";
            }
        }, null);
    }

    function _showSavedRecording(ev) {
        const path = String((ev && ev.path) || root.recordingPath || "");
        const usedHw = (ev && ev.usedHw !== undefined) ? !!ev.usedHw : root._recordUsedHw;
        const elapsed = root.recordingElapsedText;
        root.previewSerial += 1;
        root.previewKind = "video";
        root.previewPath = path;
        const parts = path.split("/");
        root.previewFilename = parts.length > 0 ? parts[parts.length - 1] : "recording.mp4";
        root.previewWidth = Number((ev && ev.width) || 0);
        root.previewHeight = Number((ev && ev.height) || 0);
        root.previewTitle = "Recording Saved";
        root.previewMeta = elapsed + " · MP4" + (usedHw ? " (VA-API)" : "");
        root.phase = "preview";
        previewDismissTimer.restart();
    }

    function _handleRecordingEvent(ev) {
        if (!ev || typeof ev !== "object") return;
        const kind = String(ev.event || "");
        if (kind === "started") {
            root.recordingPath = String(ev.path || "");
            root.recordingElapsedSec = Number(ev.elapsedSecs || 0);
            root._recordUsedHw = !!ev.usedHw;
            root._recordStopPending = false;
            root.phase = "recording";
            recordTickTimer.restart();
        } else if (kind === "stopped") {
            recordTickTimer.stop();
            const wasStopping = root._recordStopPending || root.phase === "recording";
            root._recordStopPending = false;
            if (wasStopping) {
                root._showSavedRecording(ev);
            }
        }
    }

    Timer {
        id: noticeClearTimer
        interval: 3200
        repeat: false
        onTriggered: root.recordingNotice = ""
    }

    Timer {
        id: captureHideTimer
        interval: 40
        repeat: false
        onTriggered: root._executePendingScreenshot()
    }

    Timer {
        id: recordTickTimer
        interval: 1000
        repeat: true
        onTriggered: root.recordingElapsedSec += 1
    }

    Timer {
        id: previewDismissTimer
        interval: root.previewDismissMs
        repeat: false
        onTriggered: {
            if (!root.previewHovered && root.phase === "preview") {
                root.phase = "idle";
            }
        }
    }

    onPreviewHoveredChanged: {
        if (root.phase === "preview") {
            if (root.previewHovered) previewDismissTimer.stop();
            else previewDismissTimer.restart();
        }
    }

    function _refreshMonitorsAndClients() {
        DaemonClient.apiRequest("GET", "/api/system/hypr/monitors", null, res => {
            if (res && res.ok && Array.isArray(res.monitors)) {
                const mons = res.monitors;
                if (mons.length > 0) {
                    const fm = Hyprland.focusedMonitor ? Hyprland.focusedMonitor.name : "";
                    let chosen = null;
                    for (let i = 0; i < mons.length; i++) {
                        if (fm && mons[i] && mons[i].name === fm) { chosen = mons[i]; break; }
                    }
                    if (!chosen) {
                        for (let i = 0; i < mons.length; i++) {
                            if (mons[i] && mons[i].focused) { chosen = mons[i]; break; }
                        }
                    }
                    if (!chosen) chosen = mons[0];
                    if (chosen) {
                        const scale = Number(chosen.scale || 1) || 1;
                        const tf = Number(chosen.transform || 0) || 0;
                        const rotated = (tf % 2) === 1;
                        const pw = Number(chosen.width || 1920);
                        const ph = Number(chosen.height || 1080);
                        root.monName = String(chosen.name || "");
                        root.monX = Math.round(Number(chosen.x || 0));
                        root.monY = Math.round(Number(chosen.y || 0));
                        root.monW = Math.max(1, Math.round((rotated ? ph : pw) / scale));
                        root.monH = Math.max(1, Math.round((rotated ? pw : ph) / scale));
                    }
                }
            }
            root._refreshClients();
        }, _err => {
            root._refreshClients();
        });
    }

    function _refreshClients() {
        DaemonClient.apiRequest("GET", "/api/system/hypr/clients", null, res => {
            if (!res || !res.ok || !Array.isArray(res.clients)) return;
            const list = res.clients;
            const fw = Hyprland.focusedWorkspace ? Number(Hyprland.focusedWorkspace.id) : -1;
            const out = [];
            for (let i = 0; i < list.length; i++) {
                const c = list[i];
                if (!c || c.hidden) continue;
                const wsId = c.workspace ? Number(c.workspace.id) : -1;
                if (fw > 0 && wsId !== fw) continue;
                const at = c.at || [0, 0];
                const sz = c.size || [0, 0];
                const wx = Number(at[0] || 0);
                const wy = Number(at[1] || 0);
                const ww = Number(sz[0] || 0);
                const wh = Number(sz[1] || 0);
                if (ww <= 0 || wh <= 0) continue;
                if (wx + ww <= root.monX || wx >= root.monX + root.monW) continue;
                if (wy + wh <= root.monY || wy >= root.monY + root.monH) continue;
                out.push({
                    address: String(c.address || ""),
                    title: String(c.title || c.class || "Window"),
                    appClass: String(c.class || ""),
                    x: Math.max(0, Math.round(wx - root.monX)),
                    y: Math.max(0, Math.round(wy - root.monY)),
                    w: Math.min(root.monW, Math.round(ww)),
                    h: Math.min(root.monH, Math.round(wh)),
                    floating: !!c.floating
                });
            }
            out.sort((a, b) => (b.floating ? 1 : 0) - (a.floating ? 1 : 0));
            root.visibleWindows = out;
        }, null);
    }

    function showNotice(msg) {
        root.recordingNotice = String(msg || "");
        if (root.recordingNotice.length > 0) noticeClearTimer.restart();
    }

    function openPicker(initialMode, initialTarget) {
        if (root.phase === "recording") return;
        previewDismissTimer.stop();
        captureHideTimer.stop();
        IslandState.close();
        root.mode = (String(initialMode || "").toLowerCase() === "record") ? "record" : "screenshot";
        const t = String(initialTarget || "region").toLowerCase();
        root.target = (t === "window" || t === "screen") ? t : "region";
        root.selX = 0;
        root.selY = 0;
        root.selW = 0;
        root.selH = 0;
        root.hoveredWindow = null;
        root.recordingNotice = "";
        root.visibleWindows = [];
        const fm = Hyprland.focusedMonitor;
        if (fm) {
            const scale = Number(fm.scale || (fm.lastIpcObject && fm.lastIpcObject.scale) || 1) || 1;
            const tf = (fm.lastIpcObject && fm.lastIpcObject.transform !== undefined)
                ? (Number(fm.lastIpcObject.transform) || 0)
                : 0;
            const rotated = (tf % 2) === 1;
            const pw = Number(fm.width || 1920);
            const ph = Number(fm.height || 1080);
            root.monName = String(fm.name || "");
            root.monX = Math.round(Number(fm.x || 0));
            root.monY = Math.round(Number(fm.y || 0));
            root.monW = Math.max(1, Math.round((rotated ? ph : pw) / scale));
            root.monH = Math.max(1, Math.round((rotated ? pw : ph) / scale));
        }
        root.phase = "picking";
        root._refreshMonitorsAndClients();
        PowerDisplayService.refreshCapabilities();
    }

    function setMode(nextMode) {
        root.mode = (nextMode === "record") ? "record" : "screenshot";
        root.recordingNotice = "";
    }

    function setTarget(nextTarget) {
        if (nextTarget === "region" || nextTarget === "window" || nextTarget === "screen") {
            root.target = nextTarget;
            root.hoveredWindow = null;
        }
    }

    function setSelection(x, y, w, h) {
        const nx = Math.max(0, Math.min(root.monW, Math.round(x)));
        const ny = Math.max(0, Math.min(root.monH, Math.round(y)));
        const nw = Math.max(0, Math.min(root.monW - nx, Math.round(w)));
        const nh = Math.max(0, Math.min(root.monH - ny, Math.round(h)));
        root.selX = nx;
        root.selY = ny;
        root.selW = nw;
        root.selH = nh;
    }

    function cancel() {
        captureHideTimer.stop();
        root._pendingShotPayload = null;
        root.hoveredWindow = null;
        root.recordingNotice = "";
        if (root.phase === "picking" || root.phase === "capturing" || root.phase === "preview") {
            root.phase = "idle";
        }
    }

    function _timestamp() {
        const d = new Date();
        const pad = n => (n < 10 ? "0" : "") + n;
        return d.getFullYear() + pad(d.getMonth() + 1) + pad(d.getDate())
            + "_" + pad(d.getHours()) + pad(d.getMinutes()) + pad(d.getSeconds());
    }

    function _queueScreenshot(payload) {
        root._pendingShotPayload = payload;
        root.phase = "capturing";
        captureHideTimer.restart();
    }

    function _executePendingScreenshot() {
        const payload = root._pendingShotPayload;
        root._pendingShotPayload = null;
        if (!payload) {
            root.phase = "idle";
            return;
        }
        DaemonClient.apiRequest("POST", "/api/capture/screenshot", payload, res => {
            if (res && res.ok) {
                root.previewSerial += 1;
                root.previewKind = "image";
                root.previewPath = String(res.path || "");
                root.previewFilename = String(res.filename || "screenshot.png");
                root.previewWidth = Number(res.width || 0);
                root.previewHeight = Number(res.height || 0);
                root.previewTitle = res.copied ? "Saved & Copied" : "Saved";
                root.previewMeta = (root.previewWidth > 0 && root.previewHeight > 0)
                    ? (root.previewWidth + " × " + root.previewHeight + " · PNG")
                    : "PNG";
                root.phase = "preview";
                previewDismissTimer.restart();
            } else {
                root.phase = "idle";
            }
        }, err => {
            console.warn("[NOVA Capture]", err);
            root.phase = "idle";
        });
    }

    function captureFullScreen() {
        if (root.mode === "record") {
            root._startRecording(null);
            return;
        }
        root._queueScreenshot({
            target: "screen",
            output: root.monName,
            copyToClipboard: true
        });
    }

    function captureWindow(winObj) {
        if (!winObj) return;
        const rect = {
            x: root.monX + Math.round(winObj.x),
            y: root.monY + Math.round(winObj.y),
            w: Math.round(winObj.w),
            h: Math.round(winObj.h)
        };
        if (root.mode === "record") {
            root._startRecording(rect);
            return;
        }
        root._queueScreenshot({
            target: "region",
            x: rect.x,
            y: rect.y,
            width: rect.w,
            height: rect.h,
            copyToClipboard: true
        });
    }

    function triggerCapture() {
        if (root.phase !== "picking") return;
        if (root.target === "region" && root.hasSelection) {
            const rect = {
                x: root.monX + root.selX,
                y: root.monY + root.selY,
                w: root.selW,
                h: root.selH
            };
            if (root.mode === "record") {
                root._startRecording(rect);
            } else {
                root._queueScreenshot({
                    target: "region",
                    x: rect.x,
                    y: rect.y,
                    width: rect.w,
                    height: rect.h,
                    copyToClipboard: true
                });
            }
            return;
        }
        if (root.target === "window" && root.hoveredWindow) {
            root.captureWindow(root.hoveredWindow);
            return;
        }
        root.captureFullScreen();
    }

    function _startRecording(rect) {
        if (root.phase === "recording") return;
        const payload = {
            target: (rect && rect.w > 0 && rect.h > 0) ? "region" : "screen",
            output: root.monName,
            fps: 60,
            codec: "h264",
            quality: 22,
            audioOut: !!root.recordAudioOut,
            audioMic: !!root.recordAudioMic
        };
        if (rect && rect.w > 0 && rect.h > 0) {
            payload.x = Math.round(rect.x);
            payload.y = Math.round(rect.y);
            payload.width = Math.round(rect.w);
            payload.height = Math.round(rect.h);
        }
        root.recordingElapsedSec = 0;
        root._recordStopPending = false;
        root.phase = "recording";
        recordTickTimer.restart();
        DaemonClient.apiRequest("POST", "/api/capture/record/start", payload, res => {
            if (res && res.ok) {
                root.recordingPath = String(res.path || "");
                root._recordUsedHw = !!res.usedHw;
            } else {
                recordTickTimer.stop();
                root.phase = "idle";
                root.showNotice((res && res.error) ? String(res.error) : "Recording failed to start");
            }
        }, err => {
            recordTickTimer.stop();
            root.phase = "idle";
            root.showNotice(String(err || "Recording failed to start"));
        });
    }

    function stopRecording() {
        if (root.phase !== "recording" && !root._recordStopPending) {
            recordTickTimer.stop();
            return;
        }
        root._recordStopPending = true;
        DaemonClient.apiRequest("POST", "/api/capture/record/stop", {}, res => {
            recordTickTimer.stop();
            const wasStopping = root._recordStopPending || root.phase === "recording";
            root._recordStopPending = false;
            if (res && res.ok && res.path) {
                if (wasStopping) root._showSavedRecording(res);
            } else if (root.phase === "recording") {
                root.phase = "idle";
            }
        }, err => {
            recordTickTimer.stop();
            root._recordStopPending = false;
            root.phase = "idle";
            root.showNotice(String(err || "Failed stopping recording"));
        });
    }

    function dismissPreview() {
        previewDismissTimer.stop();
        root.previewHovered = false;
        if (root.phase === "preview") root.phase = "idle";
    }

    function annotatePreview() {
        const p = root.previewPath;
        const w = root.previewWidth;
        const h = root.previewHeight;
        if (!p || root.previewKind !== "image") return;
        root.dismissPreview();
        root.openAnnotator(p, w, h);
    }

    function openAnnotator(path, w, h) {
        const clean = String(path || "").trim();
        if (!clean) return;
        root.annotatePath = clean;
        root.annotateWidth = Math.max(0, Math.round(Number(w || 0)));
        root.annotateHeight = Math.max(0, Math.round(Number(h || 0)));
        root.annotating = true;
    }

    function closeAnnotator() {
        root.annotating = false;
    }

    function makeAnnotatedOutputPath(srcPath) {
        const s = String(srcPath || "").trim();
        if (!s) return Config.homeDir + "/Pictures/capture/shot_" + root._timestamp() + "_edit.png";
        const slash = s.lastIndexOf("/");
        const dir = slash > 0 ? s.slice(0, slash) : (Config.homeDir + "/Pictures/capture");
        const base = slash >= 0 ? s.slice(slash + 1) : s;
        const dot = base.lastIndexOf(".");
        const stem = (dot > 0 ? base.slice(0, dot) : base).replace(/_edit$/, "");
        return dir + "/" + stem + "_edit.png";
    }

    function copyImageFile(path) {
        const p = String(path || "").trim();
        if (!p || !DaemonClient.tokenReady) return;
        DaemonClient.apiRequest("POST", "/api/system/clipboard/copy", { path: p }, null, null);
    }

    function finishAnnotation(savedPath, w, h, askNova) {
        const p = String(savedPath || "").trim();
        root.annotating = false;
        if (!p) return;
        root.copyImageFile(p);
        root.previewSerial += 1;
        root.previewKind = "image";
        root.previewPath = p;
        const parts = p.split("/");
        root.previewFilename = parts.length > 0 ? parts[parts.length - 1] : "edited.png";
        root.previewWidth = Math.max(0, Math.round(Number(w || 0)));
        root.previewHeight = Math.max(0, Math.round(Number(h || 0)));
        root.previewTitle = "Edited & Copied";
        root.previewMeta = (root.previewWidth > 0 && root.previewHeight > 0)
            ? (root.previewWidth + " × " + root.previewHeight + " · PNG")
            : "PNG";
        if (askNova) {
            root.askNovaPreview();
        } else {
            root.phase = "preview";
            previewDismissTimer.restart();
        }
    }

    function openPreviewFile() {
        const p = root.previewPath;
        if (!p) return;
        Quickshell.execDetached(["xdg-open", p]);
        root.dismissPreview();
    }

    function openPreviewFolder() {
        const p = root.previewPath;
        if (!p) return;
        const idx = p.lastIndexOf("/");
        const dir = idx > 0 ? p.slice(0, idx) : Config.homeDir;
        Quickshell.execDetached(["xdg-open", dir]);
        root.dismissPreview();
    }

    function askNovaPreview() {
        const p = root.previewPath;
        if (!p || root.previewKind !== "image") return;
        DaemonClient.apiRequest("POST", "/api/capture/file-attachment", { path: p }, res => {
            if (res && res.ok && res.attachment) {
                const cur = ChatService.activeThread;
                const hasMsgs = !!(cur && Array.isArray(cur.messages) && cur.messages.length > 0);
                const isStreamingCur = ChatService.chatStreaming
                    && (!cur || !cur.id || ChatService.streamingThreadId === "" || ChatService.streamingThreadId === cur.id);
                if (hasMsgs || isStreamingCur) {
                    ChatService.createNewThread();
                }
                ChatService.clearPendingAttachments();
                ChatService.addPendingAttachment(res.attachment);
                root.dismissPreview();
                IslandState.openMode("chat");
            }
        }, err => {
            console.warn("[NOVA Capture Ask]", err);
        });
    }
}
