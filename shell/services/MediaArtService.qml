pragma Singleton

import QtQuick
import Quickshell
import "."

// Deduplicated, race-guarded album-art border cropper backed by native nova-daemon imaging.
Singleton {
    id: root

    property string croppedArtUrl: ""
    property string croppedArtKey: ""
    property int _cropSeq: 0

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
        root.croppedArtKey = "";
        root.croppedArtUrl = "";
    }

    function requestCrop(rawArtUrl, artKey) {
        const raw = String(rawArtUrl || "").trim();
        const key = String(artKey || raw);
        if (!raw || (raw.indexOf("file://") !== 0 && raw.indexOf("/") !== 0)) {
            root.clear();
            return;
        }
        if (key === root.croppedArtKey && root.croppedArtUrl.length > 0) return;

        root._cropSeq += 1;
        const seq = root._cropSeq;
        root.croppedArtKey = key;
        root.croppedArtUrl = "";
        if (!DaemonClient.tokenReady) return;

        DaemonClient.apiRequest("POST", "/api/system/media/crop-art", { url: raw }, res => {
            if (seq !== root._cropSeq) return;
            if (res && res.ok && res.url) {
                root.croppedArtUrl = String(res.url);
            }
        }, _err => {
            if (seq !== root._cropSeq) return;
            root.croppedArtUrl = raw;
        });
    }
}
