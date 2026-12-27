pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import "ConfigLoader.js" as CfgLoader

// Runtime settings, XDG paths & hardware defaults for NOVA Shell.
// Optional overrides live at ~/.config/nova/shell.json (live-reloaded & strictly validated).
// See shell/config/shell.example.json for supported keys.
Singleton {
    id: root

    // Centralized XDG paths (zero hardcoded usernames)
    readonly property string homeDir:        Quickshell.env("HOME") || "/tmp"
    readonly property string cacheDir:       Quickshell.env("XDG_CACHE_HOME") || (homeDir + "/.cache")
    readonly property string configDir:      Quickshell.env("XDG_CONFIG_HOME") || (homeDir + "/.config")
    readonly property string dataDir:        (Quickshell.env("XDG_DATA_HOME") || (homeDir + "/.local/share")) + "/nova"
    readonly property string runtimeDir:     (Quickshell.env("XDG_RUNTIME_DIR") || "/tmp/nova-runtime") + "/nova"
    readonly property string scriptsDir:     String(Qt.resolvedUrl("../scripts")).replace(/^file:\/\//, "").replace(/\/+$/, "")
    readonly property string userConfigPath: configDir + "/nova/shell.json"

    function scriptPath(name) {
        return scriptsDir + "/" + String(name || "");
    }

    // Built-in defaults (used directly when ~/.config/nova/shell.json is absent)
    readonly property var _defaults: ({
        barHeight:              32,
        barMarginX:             0,
        barMarginTop:           0,
        persistentWorkspaces:   5,
        enableBuiltinIsland:    true,
        enableTopBar:           false,
        daemonBaseUrl:          "http://127.0.0.1:47920",
        terminalBin:            "kitty",
        volumeStep:             5,
        brightnessStep:         5,
        maxNotifHistory:        80,
        taskHistoryLen:         36,
        defaultInternalMonitor: "eDP-1",
        internalModeNormal:     "2880x1800@120",
        internalModeSaver:      "2880x1800@48",
        internalScale:          2,
        powerSaverScript:       configDir + "/hypr/scripts/power-saver.sh",
        accentPreset:           "blue",
        fontUI:                 "Adwaita Sans",
        fontMono:               "JetBrainsMono Nerd Font"
    })

    property var _effective: _defaults
    property bool userConfigLoaded: false
    property string configError: ""
    property var _lastFileTopBar: undefined

    FileView {
        id: userConfigFile
        path: root.userConfigPath
        preload: true
        watchChanges: true
        printErrors: false
        onFileChanged: userConfigFile.reload()
        onLoaded: root._applyUserConfig(userConfigFile.text())
        onLoadFailed: root._resetUserConfig()
    }

    function _applyUserConfig(raw) {
        const res = CfgLoader.mergeConfig(root._defaults, raw, root.homeDir);
        root._effective = res.values;
        root.configError = res.error;
        root.userConfigLoaded = true;
        if (res.hasTopBarOverride && res.values.enableTopBar !== root._lastFileTopBar) {
            root._lastFileTopBar = res.values.enableTopBar;
            root.enableTopBar = res.values.enableTopBar;
        }
        if (res.error) {
            console.warn("[NOVA Config]", res.error);
        }
    }

    function _resetUserConfig() {
        root._effective = root._defaults;
        root.userConfigLoaded = false;
        root.configError = "";
    }

    function reloadUserConfig() {
        userConfigFile.reload();
    }

    // Flush edge-to-edge top bar geometry
    readonly property int barHeight:    root._effective.barHeight
    readonly property int barMarginX:   root._effective.barMarginX
    readonly property int barMarginTop: root._effective.barMarginTop

    // Workspace dots always shown on the left
    readonly property int persistentWorkspaces: root._effective.persistentWorkspaces

    // Toggle false when swapping the built-in Island for a standalone app
    readonly property bool enableBuiltinIsland: root._effective.enableBuiltinIsland

    // Island-Only Mode by default (toggle live via System tab or `qs -c nova ipc call island topbar`)
    property bool enableTopBar: false

    // Daemon transport defaults (loopback-only)
    readonly property string daemonBaseUrl:   root._effective.daemonBaseUrl
    readonly property string daemonTokenPath: dataDir + "/ipc.token"

    // External tool & UX defaults
    readonly property string terminalBin:      root._effective.terminalBin
    readonly property int volumeStep:          root._effective.volumeStep
    readonly property int brightnessStep:      root._effective.brightnessStep
    readonly property int maxNotifHistory:     root._effective.maxNotifHistory
    readonly property int taskHistoryLen:      root._effective.taskHistoryLen
    readonly property string powerSaverScript: root._effective.powerSaverScript

    // Theme preset & font defaults
    readonly property string accentPreset: root._effective.accentPreset
    readonly property string fontUI:       root._effective.fontUI
    readonly property string fontMono:     root._effective.fontMono

    // Hardware display defaults (used as fallback when Hyprland reports no override)
    readonly property string defaultInternalMonitor: root._effective.defaultInternalMonitor
    readonly property string internalModeNormal:     root._effective.internalModeNormal
    readonly property string internalModeSaver:      root._effective.internalModeSaver
    readonly property real internalScale:            root._effective.internalScale
}
