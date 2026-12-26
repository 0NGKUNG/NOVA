pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

// Dedicated Wayland Clipboard Manager backed by cliphist + persistent pinned text & image snippets
Singleton {
    id: root

    property var items: []
    property var pins: []
    property string homeDir: ""
    property string statusMsg: ""
    property bool loading: false
    property var cachedThumbIds: ({})

    Timer {
        id: statusTimer
        interval: 1500
        onTriggered: root.statusMsg = ""
    }

    function showStatus(msg) {
        root.statusMsg = msg;
        statusTimer.restart();
    }

    // Load homeDir + pinned text/image snippets from ~/.local/share/nova/clip-pins.json
    Process {
        id: pinsLoader
        command: [
            "python3", "-c",
            "import json,os; h=os.path.expanduser('~'); p=os.path.join(h,'.local','share','nova','clip-pins.json'); " +
            "pins=json.load(open(p,'r',encoding='utf-8')) if os.path.isfile(p) else []; " +
            "print(json.dumps({'home': h, 'pins': pins if isinstance(pins, list) else []}))"
        ]
        running: true
        property string raw: ""

        stdout: SplitParser {
            onRead: data => {
                pinsLoader.raw += data;
            }
        }

        onExited: (code, status) => {
            try {
                const parsed = JSON.parse(pinsLoader.raw.trim() || "{}");
                if (parsed.home) root.homeDir = String(parsed.home);
                if (Array.isArray(parsed.pins)) root.pins = parsed.pins;
            } catch (e) {
                root.pins = [];
            }
            pinsLoader.raw = "";
        }
    }

    Process {
        id: pinsSaver
        running: false
    }

    Process {
        id: pinFileProc
        running: false
        onExited: (code, status) => root.refresh()
    }

    function savePins() {
        pinsSaver.command = [
            "python3", "-c",
            "import os,sys; p=os.path.expanduser('~/.local/share/nova/clip-pins.json'); os.makedirs(os.path.dirname(p), exist_ok=True); open(p,'w',encoding='utf-8').write(sys.argv[1])",
            JSON.stringify(root.pins)
        ];
        pinsSaver.running = true;
    }

    // Fetch cliphist history (top 80 entries)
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

    // Lazy thumbnail decoder for up to 40 image entries
    Process {
        id: thumbProc
        running: false

        stdout: SplitParser {
            onRead: data => {
                const id = String(data || "").trim();
                if (id.length > 0) {
                    const copy = Object.assign({}, root.cachedThumbIds);
                    copy[id] = true;
                    root.cachedThumbIds = copy;
                }
            }
        }

        onExited: (code, status) => {
            if (root.items.length === 0) return;
            const next = [];
            for (let i = 0; i < root.items.length; i++) {
                const it = root.items[i];
                if (it.isImage && !it.isPinOnly && root.cachedThumbIds[it.id] && !it.thumbPath) {
                    const c = Object.assign({}, it);
                    c.thumbPath = "file:///tmp/nova-clip-thumbs/" + it.id + ".png";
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
        onExited: (code, status) => root.refresh()
    }

    Process {
        id: wipeProc
        command: ["sh", "-c", "cliphist wipe 2>/dev/null || true; rm -rf /tmp/nova-clip-thumbs"]
        running: false
        onExited: (code, status) => {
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
        const pinnedImgMap = {};
        for (let i = 0; i < root.pins.length; i++) {
            const p = root.pins[i];
            if (!p) continue;
            if (p.isImage && p.clipId) {
                pinnedImgMap[String(p.clipId)] = p;
            } else if (!p.isImage && p.text) {
                pinnedTextMap[String(p.text)] = p;
            }
        }

        const out = [];
        const seenTexts = {};
        const seenImgClipIds = {};
        const decodeIds = [];

        for (let i = 0; i < lines.length; i++) {
            const line = lines[i];
            const tabIdx = line.indexOf("\t");
            if (tabIdx <= 0) continue;
            const id = line.slice(0, tabIdx).trim();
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
                    thumbPath = "file:///tmp/nova-clip-thumbs/" + id + ".png";
                } else if (decodeIds.length < 16) {
                    decodeIds.push(id);
                }
                if (!thumbPath && pinImagePath) {
                    thumbPath = "file://" + pinImagePath;
                }
            } else {
                seenTexts[rest] = true;
                const txtPin = pinnedTextMap[rest];
                if (txtPin) {
                    isPinned = true;
                    pinId = txtPin.id || "";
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

        // Prepend pinned-only items (text or image) that aren't currently in cliphist history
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
                if (!seenTexts[t]) {
                    out.unshift({
                        id: p.id || ("pin-" + i),
                        rawLine: "",
                        isImage: false,
                        preview: t,
                        thumbPath: "",
                        pinned: true,
                        pinId: p.id || "",
                        pinImagePath: "",
                        isPinOnly: true
                    });
                }
            }
        }

        root.items = out;

        if (decodeIds.length > 0 && !thumbProc.running) {
            const script = "mkdir -p /tmp/nova-clip-thumbs; for id in " + decodeIds.join(" ") + "; do f=\"/tmp/nova-clip-thumbs/$id.png\"; [ -s \"$f\" ] || cliphist decode \"$id\" > \"$f\" 2>/dev/null; [ -s \"$f\" ] && echo \"$id\"; done";
            thumbProc.command = ["sh", "-c", script];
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
            Quickshell.execDetached(["wl-copy", "--", String(item.preview || "")]);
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
                    pinFileProc.command = ["rm", "-f", String(removedPath)];
                    pinFileProc.running = true;
                } else {
                    refresh();
                }
                showStatus("Unpinned");
            } else {
                const pinId = "pin-img-" + Date.now();
                const destDir = (root.homeDir || "/home/ongkung") + "/.local/share/nova/clip-pins";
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
                pinFileProc.command = [
                    "sh", "-c",
                    "mkdir -p \"$1\"; src=\"/tmp/nova-clip-thumbs/$2.png\"; if [ -s \"$src\" ]; then cp \"$src\" \"$3\"; else cliphist decode \"$2\" > \"$3\" 2>/dev/null; fi",
                    "_", destDir, String(item.id), destPath
                ];
                pinFileProc.running = true;
                showStatus("Image pinned");
            }
            return;
        }

        // Text pin / unpin
        const text = String(item.preview || "");
        if (!text) return;
        const nextPins = [];
        let removed = false;
        for (let i = 0; i < root.pins.length; i++) {
            const p = root.pins[i];
            if (p && !p.isImage && String(p.text) === text) {
                removed = true;
            } else if (p) {
                nextPins.push(p);
            }
        }
        if (!removed) {
            nextPins.unshift({
                id: "pin-" + Date.now(),
                isImage: false,
                text: text,
                createdAt: new Date().toISOString()
            });
            showStatus("Pinned");
        } else {
            showStatus("Unpinned");
        }
        root.pins = nextPins;
        savePins();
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
                const matchTxt = !item.isImage && !p.isImage && String(p.text) === String(item.preview);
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
                    Quickshell.execDetached(["rm", "-f", removedImgPath]);
                }
            }
        }
        if (item.isPinOnly) {
            refresh();
            return;
        }
        deleteProc.command = ["sh", "-c", "printf '%s' \"$1\" | cliphist delete 2>/dev/null || true", "_", String(item.rawLine || "")];
        deleteProc.running = true;
    }

    function clearHistory() {
        wipeProc.running = true;
    }
}
