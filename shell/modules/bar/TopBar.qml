import QtQuick
import Quickshell
import Quickshell.Wayland
import "../../config"

// Flush Edge-to-Edge Borderless Frosted Glass Top Bar
PanelWindow {
    id: win

    color: "transparent"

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
    exclusiveZone: Config.barHeight

    Rectangle {
        id: barSurface
        anchors.fill: parent
        color: Theme.glassBar

        // LEFT ZONE: Workspaces
        Workspaces {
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
