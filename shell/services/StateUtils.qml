pragma Singleton

import QtQuick
import Quickshell
import "../config"
import "../utils/Formatters.js" as Fmt

// Small shared helpers for services & views (zero daemon coupling).
Singleton {
    id: root

    readonly property string homeDir: Config.homeDir
    property var _iconCache: ({})

    function iconPathForClass(cls) {
        const c = String(cls || "").trim();
        if (!c) return "";
        if (Object.prototype.hasOwnProperty.call(root._iconCache, c)) {
            return root._iconCache[c];
        }
        const entry = DesktopEntries.heuristicLookup(c);
        const resolved = (entry && entry.icon) ? (Quickshell.iconPath(String(entry.icon), true) || "") : "";
        root._iconCache[c] = resolved;
        return resolved;
    }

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
