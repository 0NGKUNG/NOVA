pragma Singleton

import QtQuick
import Quickshell

// Runtime settings, XDG paths & hardware defaults for NOVA Shell
Singleton {
    id: root

    // Flush edge-to-edge top bar geometry
    readonly property int barHeight:    32
    readonly property int barMarginX:   0
    readonly property int barMarginTop: 0

    // Workspace dots always shown on the left
    readonly property int persistentWorkspaces: 5

    // Toggle false when swapping the built-in Island for a standalone app
    readonly property bool enableBuiltinIsland: true

    // Island-Only Mode by default (toggle live via System tab or `qs -c nova ipc call island topbar`)
    property bool enableTopBar: false

    // Centralized XDG paths (zero hardcoded usernames)
    readonly property string homeDir:    Quickshell.env("HOME") || "/tmp"
    readonly property string cacheDir:   Quickshell.env("XDG_CACHE_HOME") || (homeDir + "/.cache")
    readonly property string configDir:  Quickshell.env("XDG_CONFIG_HOME") || (homeDir + "/.config")
    readonly property string dataDir:    (Quickshell.env("XDG_DATA_HOME") || (homeDir + "/.local/share")) + "/nova"
    readonly property string runtimeDir: (Quickshell.env("XDG_RUNTIME_DIR") || "/tmp/nova-runtime") + "/nova"
    readonly property string scriptsDir: String(Qt.resolvedUrl("../scripts")).replace(/^file:\/\//, "").replace(/\/+$/, "")

    function scriptPath(name) {
        return scriptsDir + "/" + String(name || "");
    }

    // Daemon transport defaults
    readonly property string daemonBaseUrl:   "http://127.0.0.1:47920"
    readonly property string daemonTokenPath: dataDir + "/ipc.token"

    // External tool & UX defaults
    readonly property string terminalBin:    "kitty"
    readonly property int volumeStep:        5
    readonly property int brightnessStep:    5
    readonly property int maxNotifHistory:   80
    readonly property int taskHistoryLen:    36

    // Hardware display defaults (used as fallback when Hyprland reports no override)
    readonly property string defaultInternalMonitor: "eDP-1"
    readonly property string internalModeNormal:     "2880x1800@120"
    readonly property string internalModeSaver:      "2880x1800@48"
    readonly property int internalScale:             2
}
