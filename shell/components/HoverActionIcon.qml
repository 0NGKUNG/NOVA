import QtQuick
import "../config"

// Compact icon micro-button used in row hover actions (edit, pin, delete, close).
Rectangle {
    id: root

    property string glyph: ""
    property int size: 22
    property int iconSize: 11
    property bool danger: false
    property bool active: false
    property bool enabled: true

    signal clicked()

    implicitWidth: root.size
    implicitHeight: root.size
    width: root.size
    height: root.size
    radius: Theme.radiusSm
    color: {
        if (!root.enabled) return "transparent";
        if (hit.containsMouse) return root.danger ? Theme.dangerTintHover : Theme.glassPillHover;
        if (root.active) return Theme.accentTint;
        return "transparent";
    }
    opacity: root.enabled ? 1.0 : 0.4

    Behavior on color { ColorAnimation { duration: Theme.animFast } }

    Text {
        anchors.centerIn: parent
        text: root.glyph
        color: {
            if (root.danger && hit.containsMouse) return Theme.red;
            if (root.active) return Theme.accent;
            return hit.containsMouse ? Theme.textPrimary : Theme.textMuted;
        }
        font.family: Theme.fontIcon
        font.pixelSize: root.iconSize
    }

    MouseArea {
        id: hit
        anchors.fill: parent
        enabled: root.enabled
        hoverEnabled: true
        cursorShape: root.enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
        onClicked: root.clicked()
    }
}
