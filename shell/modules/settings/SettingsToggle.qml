import QtQuick
import "../../config"

// Crisp animated pill toggle switch (38x22) for Settings rows.
Item {
    id: toggle

    property bool checked: false
    property color accentColor: Theme.textPrimary
    property bool enabled: true
    property bool _ready: false

    signal toggled()

    Component.onCompleted: Qt.callLater(() => toggle._ready = true)

    implicitWidth: 38
    implicitHeight: 22
    opacity: toggle.enabled ? 1.0 : 0.45

    Rectangle {
        id: track
        anchors.fill: parent
        radius: height / 2
        color: toggle.checked
            ? Theme.alpha(toggle.accentColor, toggleArea.containsMouse ? 1.0 : 0.92)
            : Theme.alpha(Theme.textPrimary, toggleArea.containsMouse ? 0.22 : 0.15)

        Behavior on color {
            enabled: toggle._ready
            ColorAnimation { duration: 140; easing.type: Easing.OutCubic }
        }

        Rectangle {
            id: thumb
            width: 16
            height: 16
            radius: 8
            y: 3
            x: toggle.checked ? 19 : 3
            color: toggle.checked ? Theme.textOnAccent : Theme.textPrimary

            Behavior on x {
                enabled: toggle._ready
                NumberAnimation { duration: 140; easing.type: Easing.OutCubic }
            }
            Behavior on color {
                enabled: toggle._ready
                ColorAnimation { duration: 140; easing.type: Easing.OutCubic }
            }
        }
    }

    MouseArea {
        id: toggleArea
        anchors.fill: parent
        hoverEnabled: true
        enabled: toggle.enabled
        cursorShape: toggle.enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
        onClicked: toggle.toggled()
    }
}
