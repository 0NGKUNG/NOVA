import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland
import "../../config"

// Flush Edge-to-Edge Borderless Frosted Glass Top Bar
PanelWindow {
    id: win

    readonly property var _monitor: Hyprland.monitorFor(win.screen)
    readonly property bool monitorFullscreen: !!(win._monitor && win._monitor.activeWorkspace && win._monitor.activeWorkspace.hasFullscreen)

    color: "transparent"
    visible: !win.monitorFullscreen

    WlrLayershell.namespace: "nova-bar"
    WlrLayershell.layer: WlrLayer.Top

    anchors {
        top: true
        left: true
        right: true
    }

    margins {
        top:   Config.barMarginTop
        left:  Config.barMarginX
        right: Config.barMarginX
    }

    implicitHeight: Config.barHeight
    exclusiveZone: win.monitorFullscreen ? 0 : Config.barHeight

    Rectangle {
        id: barSurface
        anchors.fill: parent
        color: Theme.glassBar

        // LEFT ZONE: Workspaces
        Workspaces {
            monitor: win._monitor
            anchors.left: parent.left
            anchors.leftMargin: 14
            anchors.verticalCenter: parent.verticalCenter
        }

        // RIGHT ZONE: Essential instant-glance status
        StatusRight {
            barWindow: win
            anchors.right: parent.right
            anchors.rightMargin: 10
            anchors.verticalCenter: parent.verticalCenter
        }
    }
}
