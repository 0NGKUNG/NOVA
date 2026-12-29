import QtQuick
import "../../config"

// Smooth animated pill toggle switch matching macOS / Catppuccin Mocha polish.
Item {
    id: toggle

    property bool checked: false
    property color accentColor: Theme.accent
    property bool enabled: true

    signal toggled()

    implicitWidth: 42
    implicitHeight: 24
    opacity: toggle.enabled ? 1.0 : 0.45

    Rectangle {
        id: track
        anchors.fill: parent
        radius: height / 2
        color: toggle.checked
            ? Theme.alpha(toggle.accentColor, toggleArea.containsMouse ? 0.96 : 0.85)
            : (toggleArea.containsMouse ? Theme.islandPillHover : Theme.trackBg)
        border.width: 1
        border.color: toggle.checked
            ? Theme.alpha(toggle.accentColor, 0.5)
            : Theme.alpha(Theme.textPrimary, 0.08)
        Behavior on color { ColorAnimation { duration: 140; easing.type: Easing.OutCubic } }
        Behavior on border.color { ColorAnimation { duration: 140; easing.type: Easing.OutCubic } }

        Rectangle {
            id: thumb
            width: 18
            height: 18
            radius: 9
            y: 3
            x: toggle.checked ? (track.width - width - 3) : 3
            color: toggle.checked ? Theme.textOnAccent : Theme.textPrimary
            Behavior on x { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }
            Behavior on color { ColorAnimation { duration: 140; easing.type: Easing.OutCubic } }
        }
    }

    MouseArea {
        id: toggleArea
        anchors.fill: parent
        hoverEnabled: true
        enabled: toggle.enabled
        cursorShape: Qt.PointingHandCursor
        onClicked: toggle.toggled()
    }
}
