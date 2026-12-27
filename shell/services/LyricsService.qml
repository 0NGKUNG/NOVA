pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import "../config"

// Race-guarded synced lyrics fetcher backed by lrclib.net (fetch-lyrics.py).
Singleton {
    id: root

    property var syncedLyrics: []
    property bool fetching: false
    property string activeKey: ""
    property int _fetchSeq: 0
    property string _buf: ""

    readonly property var displayLyrics: {
        const src = root.syncedLyrics;
        if (!src || src.length === 0) return [];
        const out = [];
        if (src[0] && Number(src[0].t || 0) >= 2.0) {
            out.push({ t: 0.0, text: "♪  ·  ·  ·", isBreak: true });
        }
        for (let i = 0; i < src.length; i++) {
            const cur = src[i];
            if (!cur) continue;
            const text = String(cur.text || "").trim();
            if (text.length === 0) {
                if (out.length > 0 && !out[out.length - 1].isBreak) {
                    out.push({ t: Number(cur.t || 0), text: "♪  ·  ·  ·", isBreak: true });
                }
                continue;
            }
            out.push({ t: Number(cur.t || 0), text: text, isBreak: false });
            const next = (i + 1 < src.length) ? src[i + 1] : null;
            if (next && String(next.text || "").trim().length > 0) {
                const gap = Number(next.t || 0) - Number(cur.t || 0);
                // Estimate how long this line is actually sung so slow/long lines don't falsely flip to ♪ · · ·
                const estSing = Math.max(3.2, Math.min(7.5, text.length * 0.12 + 2.0));
                if (gap >= 8.0 && (gap - estSing) >= 4.5) {
                    out.push({ t: Math.round((Number(cur.t || 0) + estSing + 0.8) * 100) / 100, text: "♪  ·  ·  ·", isBreak: true });
                }
            }
        }
        return out;
    }

    function clear() {
        root._fetchSeq += 1;
        root._buf = "";
        root.fetching = false;
        root.activeKey = "";
        root.syncedLyrics = [];
        if (lyricsProc.running) lyricsProc.running = false;
    }

    function fetchForTrack(title, artist, durationSec, trackKey) {
        const cleanTitle = String(title || "").trim();
        const key = String(trackKey || (cleanTitle + "|" + String(artist || "")));
        if (!cleanTitle) {
            root.clear();
            return;
        }
        if (key === root.activeKey && (root.fetching || root.syncedLyrics.length > 0)) return;

        root._fetchSeq += 1;
        const seq = root._fetchSeq;
        root.activeKey = key;
        root.syncedLyrics = [];
        root.fetching = true;
        root._buf = "";

        if (lyricsProc.running) lyricsProc.running = false;
        lyricsProc.seq = seq;
        lyricsProc.command = [
            "python3",
            Config.scriptPath("fetch-lyrics.py"),
            cleanTitle,
            String(artist || ""),
            String(Math.max(0, Math.round(Number(durationSec || 0))))
        ];
        lyricsProc.running = true;
    }

    Process {
        id: lyricsProc
        running: false
        property int seq: 0

        stdout: SplitParser {
            onRead: data => {
                if (lyricsProc.seq === root._fetchSeq) {
                    root._buf += String(data || "");
                }
            }
        }

        onExited: (code, status) => {
            if (lyricsProc.seq !== root._fetchSeq) return;
            const raw = root._buf.trim();
            root._buf = "";
            root.fetching = false;
            if (!raw) {
                root.syncedLyrics = [];
                return;
            }
            try {
                const obj = JSON.parse(raw);
                root.syncedLyrics = (obj && Array.isArray(obj.synced)) ? obj.synced : [];
            } catch (e) {
                console.warn("LyricsService: invalid JSON", e);
                root.syncedLyrics = [];
            }
        }
    }
}
