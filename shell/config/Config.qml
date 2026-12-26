pragma Singleton

import QtQuick
import Quickshell

// Runtime settings for NOVA Shell
Singleton {
    id: root

    // Flush edge-to-edge top bar geometry
    readonly property int barHeight:    32
    readonly property int barMarginX:   0
    readonly property int barMarginTop: 0

    // Workspace dots always shown on the left
    readonly property int persistentWorkspaces: 5

    // Toggle false when swapping the placeholder Island for a standalone Linux-native NOVA app
    readonly property bool enableBuiltinIsland: true

    // Island-Only Mode by default (toggle live via System tab or `qs -c nova ipc call island topbar`)
    property bool enableTopBar: false
}
