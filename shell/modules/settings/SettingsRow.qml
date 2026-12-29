import QtQuick
import QtQuick.Layouts
import "../../config"

// Flush horizontal settings row with optional top inset hairline divider.
Rectangle {
    id: row

    property string title: ""
    property string subtitle: ""
    property string icon: ""
    property color iconColor: Theme.textSubtext0
    property bool showDivider: true
    property bool interactive: false
    property int minHeight: 56
    default property alias control: controlSlot.data
    property alias titleRight: titleRightSlot.data

    Layout.fillWidth: true
    implicitHeight: Math.max(row.minHeight, rowLayout.implicitHeight + 24)
    color: (row.interactive && rowHover.hovered)
        ? Theme.alpha(Theme.textPrimary, 0.03)
        : "transparent"

    Behavior on color { ColorAnimation { duration: 120; easing.type: Easing.OutCubic } }

    HoverHandler { id: rowHover }

    // Top inset hairline divider
    Rectangle {
        visible: row.showDivider
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.leftMargin: 16
        anchors.rightMargin: 16
        height: 1
        color: Theme.hairline
    }

    RowLayout {
        id: rowLayout
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        anchors.leftMargin: 16
        anchors.rightMargin: 16
        spacing: 14

        // Optional borderless left icon badge (consistent across Sound/Network/Bluetooth rows)
        Rectangle {
            visible: row.icon.length > 0
            Layout.preferredWidth: 30
            Layout.preferredHeight: 30
            Layout.alignment: Qt.AlignVCenter
            radius: 8
            color: Theme.alpha(Theme.textPrimary, 0.06)

            Text {
                anchors.centerIn: parent
                text: row.icon
                color: row.iconColor
                font.family: Theme.fontIcon
                font.pixelSize: 14
            }
        }

        ColumnLayout {
            Layout.fillWidth: true
            spacing: 2

            RowLayout {
                Layout.fillWidth: true
                Layout.minimumHeight: 20
                spacing: 8

                Text {
                    Layout.alignment: Qt.AlignVCenter
                    text: row.title
                    color: Theme.textPrimary
                    font.family: Theme.fontUI
                    font.pixelSize: 13
                    font.weight: Font.Medium
                    elide: Text.ElideRight
                    Layout.maximumWidth: Math.max(120, rowLayout.width * 0.6)
                }

                RowLayout {
                    id: titleRightSlot
                    Layout.alignment: Qt.AlignVCenter
                    spacing: 6
                }

                Item { Layout.fillWidth: true }
            }

            Text {
                visible: row.subtitle.length > 0
                Layout.fillWidth: true
                text: row.subtitle
                color: Theme.textSubtle
                font.family: Theme.fontUI
                font.pixelSize: 12
                wrapMode: Text.Wrap
                lineHeight: 1.3
            }
        }

        RowLayout {
            id: controlSlot
            Layout.alignment: Qt.AlignVCenter
            spacing: 8
        }
    }
}
