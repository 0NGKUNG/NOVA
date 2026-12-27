import QtQuick
import QtQuick.Layouts
import "../config"

// Selectable pill chip with optional count badge and keyboard focus underline.
Rectangle {
    id: chip

    property string label: ""
    property string icon: ""
    property int count: -1
    property bool selected: false
    property bool navFocused: false
    property color accentColor: Theme.accent

    signal clicked()

    implicitWidth: row.implicitWidth + 16
    implicitHeight: 24
    radius: Theme.radiusSm
    color: chip.selected
        ? Theme.alpha(chip.accentColor, 0.18)
        : (hit.containsMouse ? Theme.glassPillHover : "transparent")

    Behavior on color { ColorAnimation { duration: Theme.animFast } }

    RowLayout {
        id: row
        anchors.centerIn: parent
        spacing: 5

        Text {
            visible: chip.icon.length > 0
            text: chip.icon
            color: chip.selected ? chip.accentColor : Theme.textMuted
            font.family: Theme.fontIcon
            font.pixelSize: 11
        }

        Text {
            text: chip.label
            color: chip.selected ? Theme.textPrimary : (hit.containsMouse ? Theme.textSecondary : Theme.textSubtext0)
            font.family: Theme.fontUI
            font.pixelSize: 11
            font.weight: chip.selected ? Font.DemiBold : Font.Medium
        }

        Text {
            visible: chip.count >= 0
            text: String(chip.count)
            color: chip.selected ? chip.accentColor : Theme.textDim
            font.family: Theme.fontMono
            font.pixelSize: 9
        }
    }

    Rectangle {
        visible: chip.navFocused
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.leftMargin: 6
        anchors.rightMargin: 6
        height: 2
        radius: 1
        color: chip.accentColor
    }

    MouseArea {
        id: hit
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: chip.clicked()
    }
}
