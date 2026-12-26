pragma Singleton

import QtQuick
import Quickshell
import "../config"
import "../utils/Formatters.js" as Fmt

// Small shared helpers for services & views (zero daemon coupling).
Singleton {
    id: root

    readonly property string homeDir: Config.homeDir

    function asList(v) {
        return (v && typeof v.length === "number") ? v : [];
    }

    function basenameOf(p) {
        return Fmt.basename(p);
    }

    function expandHome(raw) {
        return Fmt.expandHome(raw, Config.homeDir);
    }

    function isInternalSandboxPath(p) {
        const s = String(p || "").toLowerCase();
        return s.indexOf("chat-sandbox") !== -1 || s.indexOf("nova-chat") !== -1 || s.indexOf("/nova/chat") !== -1;
    }

    function parseJsonSafe(raw, fallback) {
        const s = String(raw || "").trim();
        if (!s) return fallback;
        try {
            return JSON.parse(s);
        } catch (e) {
            console.warn("StateUtils.parseJsonSafe:", e);
            return fallback;
        }
    }
}
