pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import "../config"
import "."

// Dedicated Wayland Clipboard Manager backed by cliphist + FileView-persisted pins
Singleton {
    id: root

    property var items: []
    property var pins: []
    readonly property string homeDir: Config.homeDir
    readonly property string thumbDir: Config.runtimeDir + "/clip-thumbs"
    property string statusMsg: ""
    property bool loading: false
    property var cachedThumbIds: ({})
    property int _pinCounter: 0
    property int _clearEpoch: 0

    Timer {
        id: statusTimer
        interval: 1500
        onTriggered: root.statusMsg = ""
    }

    function showStatus(msg) {
        root.statusMsg = msg;
        statusTimer.restart();
    }

    // Stdin-backed clipboard writer (avoids MAX_ARG_STRLEN E2BIG on large payloads and shell quoting)
    Process {
        id: copyTextProc
        command: ["wl-copy"]
        stdinEnabled: true
        running: false
        property string pendingText: ""

        onStarted: {
            copyTextProc.write(copyTextProc.pendingText);
            copyTextProc.pendingText = "";
            copyTextProc.stdinEnabled = false;
            copyTextProc.stdinEnabled = true;
        }
    }

    function copyText(text) {
        const s = String(text === undefined || text === null ? "" : text);
        if (!copyTextProc.running) {
            copyTextProc.pendingText = s;
            copyTextProc.command = ["wl-copy"];
            copyTextProc.running = true;
        } else {
            // Small fallback queue via stdin using python3 avoiding argv overflow if wl-copy is still busy
            Quickshell.execDetached(["wl-copy", "--", s.length <= 65536 ? s : s.slice(0, 65536)]);
        }
    }

    // Native FileView persistence (replaces 2 startup/save python3 subprocesses)
    FileView {
        id: pinsFile
        path: Config.dataDir + "/clip-pins.json"
        preload: true
        atomicWrites: true
        printErrors: false
        onLoaded: {
            const parsed = StateUtils.parseJsonSafe(pinsFile.text(), []);
            root.pins = Array.isArray(parsed) ? parsed : [];
            if (!root.loading) root.refresh();
        }
        onLoadFailed: {
            root.pins = [];
            if (!root.loading) root.refresh();
        }
    }

    property var _pinFileQueue: []
    property var _deleteQueue: []

    Process {
        id: pinFileProc
        running: false
        onExited: (code, status) => {
            if (root._pinFileQueue.length > 0) {
                const nextCmd = root._pinFileQueue.shift();
                pinFileProc.command = nextCmd;
                pinFileProc.running = true;
            } else {
                root.refresh();
            }
        }
    }

    function _enqueuePinFileCmd(cmd) {
        if (!pinFileProc.running) {
            pinFileProc.command = cmd;
            pinFileProc.running = true;
        } else {
            const q = root._pinFileQueue.slice();
            q.push(cmd);
            root._pinFileQueue = q;
        }
    }

    // Decodes full text content when pinning a text entry so pinned snippets are never truncated
    Process {
        id: textPinDecodeProc
        running: false
        property string raw: ""
        property string clipId: ""
        property string preview: ""

        stdout: SplitParser {
            onRead: data => {
                textPinDecodeProc.raw += (data || "") + "\n";
            }
        }

        onExited: (code, status) => {
            const fullRaw = textPinDecodeProc.raw;
            const fullText = fullRaw.endsWith("\n") ? fullRaw.slice(0, -1) : fullRaw;
            const finalText = fullText.length > 0 ? fullText : textPinDecodeProc.preview;
            const clipId = textPinDecodeProc.clipId;
            const preview = textPinDecodeProc.preview;
            textPinDecodeProc.raw = "";
            textPinDecodeProc.clipId = "";
            textPinDecodeProc.preview = "";
            if (!finalText) return;
            root._pinCounter += 1;
            const nextPins = root.pins.slice();
            nextPins.unshift({
                id: "pin-" + Date.now() + "-" + root._pinCounter,
                isImage: false,
                clipId: clipId,
                preview: preview,
                text: finalText,
                createdAt: new Date().toISOString()
            });
            root.pins = nextPins;
            root.savePins();
            root.showStatus("Pinned");
            root.refresh();
        }
    }

    function savePins() {
        pinsFile.setText(JSON.stringify(root.pins));
    }

    // Fetch cliphist history (top 50 entries)
    Process {
        id: listProc
        command: ["sh", "-c", "cliphist list 2>/dev/null | head -n 50"]
        running: false
        property var buf: []

        stdout: SplitParser {
            onRead: data => {
                const line = String(data || "");
                if (line.length > 0) listProc.buf.push(line);
            }
        }

        onExited: (code, status) => {
            const lines = listProc.buf.slice();
            listProc.buf = [];
            root.loading = false;
            root.buildMergedItems(lines);
        }
    }

    // Lazy thumbnail decoder for up to 16 image entries (validated numeric IDs via positional args)
    Process {
        id: thumbProc
        running: false
        property int epoch: 0
        property var foundIds: []

        stdout: SplitParser {
            onRead: data => {
                const id = String(data || "").trim();
                if (/^\d+$/.test(id)) {
                    thumbProc.foundIds.push(id);
                }
            }
        }

        onExited: (code, status) => {
            const ids = thumbProc.foundIds.slice();
            thumbProc.foundIds = [];
            if (thumbProc.epoch !== root._clearEpoch || ids.length === 0) return;

            const copy = Object.assign({}, root.cachedThumbIds);
            for (let i = 0; i < ids.length; i++) copy[ids[i]] = true;
            root.cachedThumbIds = copy;

            if (root.items.length === 0) return;
            const next = [];
            for (let i = 0; i < root.items.length; i++) {
                const it = root.items[i];
                if (it.isImage && !it.isPinOnly && root.cachedThumbIds[it.id] && !it.thumbPath) {
                    const c = Object.assign({}, it);
                    c.thumbPath = "file://" + root.thumbDir + "/" + it.id + ".png";
                    next.push(c);
                } else {
                    next.push(it);
                }
            }
            root.items = next;
        }
    }

    Process {
        id: deleteProc
        running: false
        onExited: (code, status) => {
            if (root._deleteQueue.length > 0) {
                const nextCmd = root._deleteQueue.shift();
                deleteProc.command = nextCmd;
                deleteProc.running = true;
            } else {
                root.refresh();
            }
        }
    }

    function _enqueueDeleteCmd(cmd) {
        if (!deleteProc.running) {
            deleteProc.command = cmd;
            deleteProc.running = true;
        } else {
            const q = root._deleteQueue.slice();
            q.push(cmd);
            root._deleteQueue = q;
        }
    }

    Process {
        id: wipeProc
        command: ["sh", "-c", "cliphist wipe 2>/dev/null || true; rm -rf -- \"$1\"", "_", root.thumbDir]
        running: false
        onExited: (code, status) => {
            root._clearEpoch += 1;
            root.cachedThumbIds = ({});
            root.refresh();
            root.showStatus("History cleared");
        }
    }

    function refresh() {
        if (listProc.running) return;
        listProc.buf = [];
        root.loading = true;
        listProc.running = true;
    }

    function buildMergedItems(lines) {
        const pinnedTextMap = {};
        const pinnedClipIdMap = {};
        const pinnedImgMap = {};
        for (let i = 0; i < root.pins.length; i++) {
            const p = root.pins[i];
            if (!p) continue;
            if (p.isImage && p.clipId) {
                pinnedImgMap[String(p.clipId)] = p;
            } else if (!p.isImage) {
                if (p.clipId) pinnedClipIdMap[String(p.clipId)] = p;
                if (p.preview) pinnedTextMap[String(p.preview)] = p;
                if (p.text) pinnedTextMap[String(p.text)] = p;
            }
        }

        const out = [];
        const seenTexts = {};
        const seenPinIds = {};
        const seenImgClipIds = {};
        const decodeIds = [];

        for (let i = 0; i < lines.length; i++) {
            const line = lines[i];
            const tabIdx = line.indexOf("\t");
            if (tabIdx <= 0) continue;
            const id = line.slice(0, tabIdx).trim();
            if (!/^\d+$/.test(id)) continue;
            const rest = line.slice(tabIdx + 1);
            const isImage = rest.indexOf("[[ binary data ") === 0;

            let isPinned = false;
            let pinId = "";
            let pinImagePath = "";
            let thumbPath = "";

            if (isImage) {
                seenImgClipIds[id] = true;
                const imgPin = pinnedImgMap[id];
                if (imgPin) {
                    isPinned = true;
                    pinId = imgPin.id || "";
                    pinImagePath = imgPin.imagePath || "";
                }
                if (root.cachedThumbIds[id]) {
                    thumbPath = "file://" + root.thumbDir + "/" + id + ".png";
                } else if (decodeIds.length < 16) {
                    decodeIds.push(id);
                }
                if (!thumbPath && pinImagePath) {
                    thumbPath = "file://" + pinImagePath;
                }
            } else {
                seenTexts[rest] = true;
                const txtPin = pinnedClipIdMap[id] || pinnedTextMap[rest];
                if (txtPin) {
                    isPinned = true;
                    pinId = txtPin.id || "";
                    seenPinIds[pinId] = true;
                }
            }

            out.push({
                id: id,
                rawLine: line,
                isImage: isImage,
                preview: rest,
                thumbPath: thumbPath,
                pinned: isPinned,
                pinId: pinId,
                pinImagePath: pinImagePath,
                isPinOnly: false
            });
        }

        for (let i = root.pins.length - 1; i >= 0; i--) {
            const p = root.pins[i];
            if (!p) continue;
            if (p.isImage && p.imagePath) {
                if (!p.clipId || !seenImgClipIds[String(p.clipId)]) {
                    out.unshift({
                        id: p.id || ("pin-img-" + i),
                        rawLine: "",
                        isImage: true,
                        preview: "Pinned image",
                        thumbPath: "file://" + String(p.imagePath),
                        pinned: true,
                        pinId: p.id || "",
                        pinImagePath: String(p.imagePath),
                        isPinOnly: true
                    });
                }
            } else if (!p.isImage && p.text) {
                const t = String(p.text);
                const pid = String(p.id || "");
                const prev = String(p.preview || t);
                if (!seenPinIds[pid] && !seenTexts[t] && !seenTexts[prev]) {
                    out.unshift({
                        id: pid || ("pin-" + i),
                        rawLine: "",
                        isImage: false,
                        preview: t,
                        thumbPath: "",
                        pinned: true,
                        pinId: pid,
                        pinImagePath: "",
                        isPinOnly: true
                    });
                }
            }
        }

        root.items = out;

        if (decodeIds.length > 0 && !thumbProc.running) {
            thumbProc.epoch = root._clearEpoch;
            thumbProc.foundIds = [];
            const script = 'dir="$1"; shift; mkdir -p -m 700 "$dir"; for id in "$@"; do f="$dir/$id.png"; [ -s "$f" ] || cliphist decode "$id" > "$f" 2>/dev/null; [ -s "$f" ] && echo "$id"; done';
            thumbProc.command = ["sh", "-c", script, "_", root.thumbDir].concat(decodeIds);
            thumbProc.running = true;
        }
    }

    function copyItem(item) {
        if (!item) return;
        if (item.isPinOnly && item.isImage) {
            Quickshell.execDetached([
                "sh", "-c",
                "f=\"$1\"; [ -s \"$f\" ] || exit 1; m=$(file -b --mime-type \"$f\" 2>/dev/null || echo image/png); wl-copy --type \"$m\" < \"$f\"",
                "_", String(item.pinImagePath || "")
            ]);
        } else if (item.isPinOnly && !item.isImage) {
            root.copyText(String(item.preview || ""));
        } else {
            Quickshell.execDetached(["sh", "-c", "printf '%s' \"$1\" | cliphist decode | wl-copy", "_", String(item.rawLine || "")]);
        }
        showStatus("Copied");
    }

    function togglePin(item) {
        if (!item) return;
        if (item.isImage) {
            const nextPins = [];
            let removedPath = "";
            for (let i = 0; i < root.pins.length; i++) {
                const p = root.pins[i];
                if (!p) continue;
                const matchByPinId = item.pinId && p.id === item.pinId;
                const matchByClipId = p.isImage && p.clipId && String(p.clipId) === String(item.id);
                if (matchByPinId || matchByClipId) {
                    removedPath = p.imagePath || "";
                } else {
                    nextPins.push(p);
                }
            }
            if (removedPath || item.pinned) {
                root.pins = nextPins;
                savePins();
                if (removedPath) {
                    root._enqueuePinFileCmd(["rm", "-f", "--", String(removedPath)]);
                } else {
                    refresh();
                }
                showStatus("Unpinned");
            } else {
                if (!/^\d+$/.test(String(item.id || ""))) return;
                root._pinCounter += 1;
                const pinId = "pin-img-" + Date.now() + "-" + root._pinCounter;
                const destDir = Config.dataDir + "/clip-pins";
                const destPath = destDir + "/" + pinId + ".png";
                nextPins.unshift({
                    id: pinId,
                    isImage: true,
                    clipId: String(item.id),
                    imagePath: destPath,
                    createdAt: new Date().toISOString()
                });
                root.pins = nextPins;
                savePins();
                root._enqueuePinFileCmd([
                    "sh", "-c",
                    "mkdir -p -m 700 \"$1\"; src=\"$2/$3.png\"; if [ -s \"$src\" ]; then cp \"$src\" \"$4\"; else cliphist decode \"$3\" > \"$4\" 2>/dev/null; fi",
                    "_", destDir, root.thumbDir, String(item.id), destPath
                ]);
                showStatus("Image pinned");
            }
            return;
        }

        // Text pin / unpin (decodes full content via cliphist instead of saving truncated preview)
        const preview = String(item.preview || "");
        if (!preview) return;
        const nextPins = [];
        let removed = false;
        for (let i = 0; i < root.pins.length; i++) {
            const p = root.pins[i];
            if (!p) continue;
            const matches = !p.isImage && (
                (item.pinId && p.id === item.pinId)
                || (p.clipId && String(p.clipId) === String(item.id))
                || String(p.text) === preview
                || String(p.preview || "") === preview
            );
            if (matches) {
                removed = true;
            } else {
                nextPins.push(p);
            }
        }
        if (removed) {
            root.pins = nextPins;
            savePins();
            showStatus("Unpinned");
            refresh();
            return;
        }
        if (!item.isPinOnly && /^\d+$/.test(String(item.id || "")) && !textPinDecodeProc.running) {
            textPinDecodeProc.raw = "";
            textPinDecodeProc.clipId = String(item.id);
            textPinDecodeProc.preview = preview;
            textPinDecodeProc.command = ["cliphist", "decode", String(item.id)];
            textPinDecodeProc.running = true;
            return;
        }
        root._pinCounter += 1;
        nextPins.unshift({
            id: "pin-" + Date.now() + "-" + root._pinCounter,
            isImage: false,
            preview: preview,
            text: preview,
            createdAt: new Date().toISOString()
        });
        root.pins = nextPins;
        savePins();
        showStatus("Pinned");
        refresh();
    }

    function deleteItem(item) {
        if (!item) return;
        let removedPin = false;
        let removedImgPath = "";
        if (item.pinned || item.isPinOnly) {
            const nextPins = [];
            for (let i = 0; i < root.pins.length; i++) {
                const p = root.pins[i];
                if (!p) continue;
                const matchImg = item.isImage && p.isImage && ((item.pinId && p.id === item.pinId) || (p.clipId && String(p.clipId) === String(item.id)));
                const matchTxt = !item.isImage && !p.isImage && (
                    (item.pinId && p.id === item.pinId)
                    || String(p.text) === String(item.preview)
                    || String(p.preview || "") === String(item.preview)
                );
                if (matchImg || matchTxt) {
                    removedPin = true;
                    if (p.isImage && p.imagePath) removedImgPath = String(p.imagePath);
                } else {
                    nextPins.push(p);
                }
            }
            if (removedPin) {
                root.pins = nextPins;
                savePins();
                if (removedImgPath) {
                    Quickshell.execDetached(["rm", "-f", "--", removedImgPath]);
                }
            }
        }
        if (item.isPinOnly) {
            refresh();
            return;
        }
        root._enqueueDeleteCmd(["sh", "-c", "printf '%s' \"$1\" | cliphist delete 2>/dev/null || true", "_", String(item.rawLine || "")]);
    }

    function clearHistory() {
        if (wipeProc.running) return;
        wipeProc.running = true;
    }
}
