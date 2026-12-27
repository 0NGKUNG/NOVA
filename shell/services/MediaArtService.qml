pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import "../config"

// Deduplicated, race-guarded album-art border cropper (crop-art-border.py).
Singleton {
    id: root

    property string croppedArtUrl: ""
    property string croppedArtKey: ""
    property int _cropSeq: 0
    property string _buf: ""

    function extractYoutubeFallback(rawUrl) {
        const u = String(rawUrl || "").trim();
        if (!u) return "";
        const m1 = u.match(/i\.ytimg\.com\/vi(?:_webp)?\/([A-Za-z0-9_-]{11})\//);
        if (m1) return "https://i.ytimg.com/vi/" + m1[1] + "/hqdefault.jpg";
        const m2 = u.match(/(?:youtube\.com\/(?:watch\?(?:[^#&]*&)*v=|shorts\/|embed\/|live\/)|youtu\.be\/)([A-Za-z0-9_-]{11})/);
        if (m2) return "https://i.ytimg.com/vi/" + m2[1] + "/mqdefault.jpg";
        return "";
    }

    function clear() {
        root._cropSeq += 1;
        root._buf = "";
        root.croppedArtKey = "";
        root.croppedArtUrl = "";
        if (cropProc.running) cropProc.running = false;
    }

    function requestCrop(rawArtUrl, artKey) {
        const raw = String(rawArtUrl || "").trim();
        const key = String(artKey || raw);
        if (!raw || (raw.indexOf("file://") !== 0 && raw.indexOf("/") !== 0)) {
            root.clear();
            return;
        }
        if (key === root.croppedArtKey && (cropProc.running || root.croppedArtUrl.length > 0)) return;

        root._cropSeq += 1;
        const seq = root._cropSeq;
        root.croppedArtKey = key;
        root.croppedArtUrl = "";
        root._buf = "";

        if (cropProc.running) cropProc.running = false;
        cropProc.seq = seq;
        cropProc.command = ["python3", Config.scriptPath("crop-art-border.py"), raw];
        cropProc.running = true;
    }

    Process {
        id: cropProc
        running: false
        property int seq: 0

        stdout: SplitParser {
            onRead: data => {
                if (cropProc.seq === root._cropSeq) {
                    root._buf += String(data || "");
                }
            }
        }

        onExited: (code, status) => {
            if (cropProc.seq !== root._cropSeq) return;
            const out = root._buf.trim();
            root._buf = "";
            if (code === 0 && out.length > 0) {
                root.croppedArtUrl = out;
            }
        }
    }
}
