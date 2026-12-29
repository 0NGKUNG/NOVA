pragma Singleton

import QtQuick
import Quickshell
import "../config"
import "."

// Native Wallpaper Engine & Dynamic Palette service backed by nova-daemon (0 Process {} objects).
Singleton {
    id: root

    property string wallpaperPath: ""
    readonly property string wallpaperUrl: wallpaperPath.length > 0 ? ("file://" + wallpaperPath) : ""
    property string fitMode: "cover"          // "cover" | "contain" | "fill"
    property string accentMode: "preset"      // "preset" | "auto"
    property string accentPreset: "blue"
    property string dynamicAccent: ""
    property var swatches: []
    property var items: []
    property bool loading: false
    property bool pickerOpen: false

    Component.onCompleted: {
        if (DaemonClient.tokenReady) root.refresh();
    }

    Connections {
        target: DaemonClient
        function onConnectionReady() {
            root.refresh();
        }
        function onWallpaperChanged(state) {
            root._applyState(state);
        }
    }

    function _syncTheme() {
        Theme.accentOverrideMode = root.accentMode;
        Theme.accentOverridePreset = root.accentPreset;
        Theme.dynamicAccentHex = root.dynamicAccent;
    }

    function _applyState(st) {
        if (!st || typeof st !== "object") return;
        if (st.path !== undefined) root.wallpaperPath = String(st.path || "");
        if (st.fitMode) root.fitMode = String(st.fitMode);
        if (st.accentMode) root.accentMode = String(st.accentMode);
        if (st.accentPreset) root.accentPreset = String(st.accentPreset);
        if (st.dynamicAccent !== undefined) root.dynamicAccent = String(st.dynamicAccent || "");
        if (Array.isArray(st.swatches)) root.swatches = st.swatches;
        root._syncTheme();
    }

    function refresh() {
        if (!DaemonClient.tokenReady) return;
        root.loading = true;
        DaemonClient.apiRequest("GET", "/api/system/wallpaper", null, res => {
            root.loading = false;
            if (res && res.ok) {
                root._applyState(res.state);
                if (Array.isArray(res.items)) root.items = res.items;
            }
        }, _err => {
            root.loading = false;
        });
    }

    function rescan() {
        if (!DaemonClient.tokenReady) return;
        root.loading = true;
        DaemonClient.apiRequest("POST", "/api/system/wallpaper/rescan", {}, res => {
            root.loading = false;
            if (res && res.ok) {
                root._applyState(res.state);
                if (Array.isArray(res.items)) root.items = res.items;
            }
        }, _err => {
            root.loading = false;
        });
    }

    function setWallpaper(path) {
        if (!DaemonClient.tokenReady) return;
        const p = String(path || "").trim();
        if (!p) return;
        DaemonClient.apiRequest("POST", "/api/system/wallpaper/set", { path: p }, res => {
            if (res && res.ok) root._applyState(res.state);
        }, null);
    }

    function setFitMode(mode) {
        if (!DaemonClient.tokenReady) return;
        const m = String(mode || "cover").trim().toLowerCase();
        root.fitMode = m;
        DaemonClient.apiRequest("POST", "/api/system/wallpaper/set", { fitMode: m }, res => {
            if (res && res.ok) root._applyState(res.state);
        }, null);
    }

    function setAccentMode(mode) {
        if (!DaemonClient.tokenReady) return;
        const m = String(mode || "preset").trim().toLowerCase();
        root.accentMode = m;
        root._syncTheme();
        DaemonClient.apiRequest("POST", "/api/system/wallpaper/set", { accentMode: m }, res => {
            if (res && res.ok) root._applyState(res.state);
        }, null);
    }

    function setAccentPreset(preset) {
        if (!DaemonClient.tokenReady) return;
        const p = String(preset || "blue").trim().toLowerCase();
        root.accentMode = "preset";
        root.accentPreset = p;
        root._syncTheme();
        DaemonClient.apiRequest("POST", "/api/system/wallpaper/set", {
            accentMode: "preset",
            accentPreset: p
        }, res => {
            if (res && res.ok) root._applyState(res.state);
        }, null);
    }

    function openPicker() {
        IslandState.close();
        IslandState.closeOverview();
        root.refresh();
        root.pickerOpen = true;
    }

    function closePicker() {
        root.pickerOpen = false;
    }

    function togglePicker() {
        if (root.pickerOpen) root.closePicker();
        else root.openPicker();
    }
}
