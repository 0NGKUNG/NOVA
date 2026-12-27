import QtQuick
import QtQuick.Layouts
import "../../../config"

// Reusable 62px icon-only quick toggle tile (Night, Awake, Cap, Saver, Rotate, DND, Mic, Mute).
Rectangle {
    id: tile

    property string icon: ""
    property bool active: false
    property color accentColor: Theme.accent
    property color activeIconColor: Theme.alpha(Theme.textPrimary, 0.90)
    property int iconSize: 17
    property bool hoverBoostWhenActive: false

    signal clicked()
    signal wheelStep(int dir)

    Layout.fillWidth: true
    Layout.preferredWidth: 1
    Layout.minimumHeight: 62
    Layout.preferredHeight: 62
    Layout.maximumHeight: 62
    radius: 13
    color: tile.active
        ? Theme.alpha(tile.accentColor, (tile.hoverBoostWhenActive && tileMouse.containsMouse) ? 0.23 : 0.18)
        : (tileMouse.containsMouse ? Theme.glassPillHover : Theme.surfaceCard)
    scale: tileMouse.pressed ? 0.95 : 1.0

    Behavior on color { ColorAnimation { duration: 130 } }
    Behavior on scale { NumberAnimation { duration: 100; easing.type: Easing.OutCubic } }

    Rectangle {
        anchors.centerIn: parent
        width: 34
        height: 34
        radius: 17
        color: tile.active
            ? Theme.alpha(tile.accentColor, 0.28)
            : Theme.alpha(Theme.textPrimary, 0.09)

        Text {
            anchors.centerIn: parent
            text: tile.icon
            color: tile.active ? tile.activeIconColor : Theme.textSecondary
            font.family: Theme.fontIcon
            font.pixelSize: tile.iconSize
        }
    }

    MouseArea {
        id: tileMouse
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: tile.clicked()
        onWheel: wheel => tile.wheelStep(wheel.angleDelta.y > 0 ? -1 : 1)
    }
}
