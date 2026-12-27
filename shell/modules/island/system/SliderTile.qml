import QtQuick
import QtQuick.Layouts
import Quickshell.Widgets
import "../../../config"

// Reusable 41px frosted horizontal slider card (Brightness / Volume).
Rectangle {
    id: tile

    property string icon: ""
    property real iconOffsetX: 0
    property bool iconClickable: false
    property color accentColor: Theme.accent
    property real fraction: 0.0
    property bool muted: false

    signal setValueFraction(real frac)
    signal stepDelta(real delta)
    signal iconClicked()

    readonly property real _clampedFrac: tile.muted ? 0.0 : Math.max(0.0, Math.min(1.0, tile.fraction))

    Layout.fillWidth: true
    Layout.minimumHeight: 41
    Layout.preferredHeight: 41
    Layout.maximumHeight: 41
    radius: 13
    color: Theme.surfaceCard

    MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.NoButton
        onWheel: wheel => tile.stepDelta(wheel.angleDelta.y > 0 ? 5 : -5)
    }

    RowLayout {
        anchors.fill: parent
        anchors.leftMargin: 8
        anchors.rightMargin: 10
        spacing: 8

        Rectangle {
            Layout.minimumWidth: 26
            Layout.preferredWidth: 26
            Layout.maximumWidth: 26
            Layout.minimumHeight: 26
            Layout.preferredHeight: 26
            Layout.maximumHeight: 26
            radius: 13
            color: (tile.iconClickable && iconMouse.containsMouse)
                ? Theme.alpha(Theme.textPrimary, 0.16)
                : Theme.alpha(Theme.textPrimary, 0.09)

            Text {
                anchors.centerIn: parent
                text: tile.icon
                color: tile.muted ? Theme.textMuted : Theme.alpha(tile.accentColor, 0.90)
                font.family: Theme.fontIcon
                font.pixelSize: 13
                transform: Translate { x: tile.iconOffsetX }
            }

            MouseArea {
                id: iconMouse
                anchors.fill: parent
                visible: tile.iconClickable
                hoverEnabled: tile.iconClickable
                cursorShape: Qt.PointingHandCursor
                onClicked: tile.iconClicked()
            }
        }

        Item {
            Layout.fillWidth: true
            Layout.fillHeight: true

            ClippingRectangle {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                height: 10
                radius: 5
                color: Theme.alpha(Theme.textPrimary, 0.09)

                Rectangle {
                    anchors.left: parent.left
                    anchors.top: parent.top
                    anchors.bottom: parent.bottom
                    width: tile._clampedFrac > 0.01 ? Math.max(10, Math.round(parent.width * tile._clampedFrac)) : 0
                    radius: 5
                    color: tile.muted
                        ? Theme.alpha(Theme.textPrimary, 0.15)
                        : Theme.alpha(tile.accentColor, 0.80)

                    Behavior on width {
                        enabled: !dragArea.pressed
                        NumberAnimation { duration: 110; easing.type: Easing.OutCubic }
                    }
                }
            }

            MouseArea {
                id: dragArea
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onPressed: mouse => tile.setValueFraction(mouse.x / Math.max(1, width))
                onPositionChanged: mouse => {
                    if (pressed) tile.setValueFraction(mouse.x / Math.max(1, width));
                }
                onWheel: wheel => tile.stepDelta(wheel.angleDelta.y > 0 ? 5 : -5)
            }
        }
    }
}
