pragma Singleton

import QtQuick
import Quickshell
import "."

// Dedicated Native Wayland Clipboard Manager backed by nova-daemon (`zwlr_data_control_manager_v1`).
Singleton {
    id: root

    property var items: []
    property string statusMsg: ""
    property bool loading: false

    Timer {
        id: statusTimer
        interval: 1500
        onTriggered: root.statusMsg = ""
    }

    Timer {
        id: refreshDebounceTimer
        interval: 120
        repeat: false
        onTriggered: root.refresh()
    }

    Connections {
        target: DaemonClient
        function onConnectionReady() {
            root.refresh();
        }
        function onClipboardChanged() {
            refreshDebounceTimer.restart();
        }
    }

    function showStatus(msg) {
        root.statusMsg = msg;
        statusTimer.restart();
    }

    function refresh() {
        if (!DaemonClient.tokenReady) return;
        root.loading = true;
        DaemonClient.apiRequest("GET", "/api/system/clipboard?limit=50", null, res => {
            root.loading = false;
            if (res && res.ok && Array.isArray(res.items)) {
                root.items = res.items;
            }
        }, _err => {
            root.loading = false;
        });
    }

    function copyText(text) {
        if (!DaemonClient.tokenReady) return;
        const s = String(text === undefined || text === null ? "" : text);
        DaemonClient.apiRequest("POST", "/api/system/clipboard/copy", { text: s }, _res => {
            refreshDebounceTimer.restart();
        }, null);
    }

    function copyItem(item) {
        if (!item || !item.id || !DaemonClient.tokenReady) return;
        DaemonClient.apiRequest("POST", "/api/system/clipboard/copy", { id: String(item.id) }, res => {
            if (res && res.ok) {
                root.showStatus("Copied");
                refreshDebounceTimer.restart();
            }
        }, null);
    }

    function togglePin(item) {
        if (!item || !item.id || !DaemonClient.tokenReady) return;
        DaemonClient.apiRequest("POST", "/api/system/clipboard/pin", { id: String(item.id) }, res => {
            if (res && res.ok && res.item) {
                root.showStatus(res.item.pinned ? (res.item.isImage ? "Image pinned" : "Pinned") : "Unpinned");
                root.refresh();
            }
        }, null);
    }

    function deleteItem(item) {
        if (!item || !item.id || !DaemonClient.tokenReady) return;
        DaemonClient.apiRequest("POST", "/api/system/clipboard/delete", { id: String(item.id) }, _res => {
            root.refresh();
        }, null);
    }

    function clearHistory() {
        if (!DaemonClient.tokenReady) return;
        DaemonClient.apiRequest("POST", "/api/system/clipboard/clear", {}, _res => {
            root.showStatus("History cleared");
            root.refresh();
        }, null);
    }
}
