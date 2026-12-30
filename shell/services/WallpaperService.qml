pragma Singleton

import QtQuick
import Quickshell
import "../config"
import "."

// Native Wallpaper Engine & Dynamic Palette service backed by nova-daemon (0 Process {} objects).
Singleton {
    id: root

    property string wallpaperPath: ""
    property bool solidBlack: false
    readonly property string wallpaperUrl: (!solidBlack && wallpaperPath.length > 0) ? ("file://" + wallpaperPath) : ""

    // Transient live-preview state used by the horizontal wallpaper carousel
    property bool previewActive: false
    property string previewPath: ""
    property bool previewSolidBlack: false
    readonly property bool effectiveSolidBlack: previewActive ? previewSolidBlack : solidBlack
    readonly property string effectivePath: previewActive ? (previewSolidBlack ? "" : previewPath) : (solidBlack ? "" : wallpaperPath)
    readonly property string effectiveUrl: effectivePath.length > 0 ? ("file://" + effectivePath) : ""

    property string fitMode: "cover"          // "cover" | "contain" | "fill"
    property string accentMode: "preset"      // "preset" | "auto"
    property string accentPreset: "blue"
    property string dynamicAccent: ""
    property var swatches: []
    property var items: []
    property bool loading: false
    property bool importing: false
    property bool pickerOpen: false

    Component.onCompleted: {
        const envWall = String(Quickshell.env("NOVA_LOCK_WALLPAPER") || "").trim();
        const envFit = String(Quickshell.env("NOVA_LOCK_FIT_MODE") || "").trim();
        const envBlack = String(Quickshell.env("NOVA_LOCK_SOLID_BLACK") || "").trim();
        if (envBlack === "1") {
            root.solidBlack = true;
        } else if (envWall.length > 0) {
            root.solidBlack = false;
            root.wallpaperPath = envWall;
        }
        if (envFit === "cover" || envFit === "contain" || envFit === "fill") {
            root.fitMode = envFit;
        }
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
        if (st.solidBlack !== undefined) root.solidBlack = !!st.solidBlack;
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

    function setPreviewWallpaper(path) {
        const p = String(path || "").trim();
        if (!p) return;
        root.previewSolidBlack = false;
        root.previewPath = p;
        root.previewActive = true;
    }

    function setPreviewSolidBlack() {
        root.previewSolidBlack = true;
        root.previewPath = "";
        root.previewActive = true;
    }

    function clearPreview() {
        root.previewActive = false;
        root.previewPath = "";
        root.previewSolidBlack = false;
    }

    function setWallpaper(path) {
        if (!DaemonClient.tokenReady) return;
        const p = String(path || "").trim();
        if (!p) return;
        root.solidBlack = false;
        root.wallpaperPath = p;
        root.clearPreview();
        DaemonClient.apiRequest("POST", "/api/system/wallpaper/set", {
            path: p,
            solidBlack: false
        }, res => {
            if (res && res.ok) root._applyState(res.state);
        }, null);
    }

    function setSolidBlack() {
        if (!DaemonClient.tokenReady) return;
        root.solidBlack = true;
        root.wallpaperPath = "";
        root.clearPreview();
        DaemonClient.apiRequest("POST", "/api/system/wallpaper/set", {
            solidBlack: true
        }, res => {
            if (res && res.ok) root._applyState(res.state);
        }, null);
    }

    function importFromDialog() {
        if (!DaemonClient.tokenReady || root.importing) return;
        root.importing = true;
        // Release overlay focus grab before opening the native XDG Desktop Portal dialog.
        root.pickerOpen = false;
        DaemonClient.apiRequest("POST", "/api/system/wallpaper/import", {}, res => {
            root.importing = false;
            root.clearPreview();
            if (res && res.ok) {
                if (res.state) root._applyState(res.state);
                if (Array.isArray(res.items)) root.items = res.items;
            }
        }, _err => {
            root.importing = false;
            root.clearPreview();
        }, false, 180000);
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
        root.clearPreview();
        root.refresh();
        root.pickerOpen = true;
    }

    function cancelPicker() {
        root.clearPreview();
        root.pickerOpen = false;
    }

    function closePicker() {
        root.clearPreview();
        root.pickerOpen = false;
    }

    function togglePicker() {
        if (root.pickerOpen) root.cancelPicker();
        else root.openPicker();
    }
}
