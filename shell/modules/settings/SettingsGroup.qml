import QtQuick
import QtQuick.Layouts
import "../../config"

// Clean single-level settings section with outside header and flush hairline-separated container.
ColumnLayout {
    id: group

    property string title: ""
    property string subtitle: ""
    property string icon: ""
    property color iconTint: Theme.textPrimary
    property string badgeText: ""
    property color badgeColor: Theme.textPrimary
    default property alias content: bodyCol.data
    property alias headerRight: headerRightSlot.data

    Layout.fillWidth: true
    spacing: 8

    // Outside section header
    ColumnLayout {
        visible: group.title.length > 0 || group.subtitle.length > 0 || group.badgeText.length > 0 || headerRightSlot.children.length > 0
        Layout.fillWidth: true
        spacing: 4

        RowLayout {
            Layout.fillWidth: true
            spacing: 8

            Rectangle {
                visible: group.icon.length > 0
                width: 22
                height: 22
                radius: 6
                color: Theme.alpha(group.iconTint, 0.15)

                Text {
                    anchors.centerIn: parent
                    text: group.icon
                    color: group.iconTint
                    font.family: Theme.fontIcon
                    font.pixelSize: 12
                }
            }

            Text {
                visible: group.title.length > 0
                text: group.title
                color: Theme.textPrimary
                font.family: Theme.fontUI
                font.pixelSize: 13
                font.weight: Font.DemiBold
                elide: Text.ElideRight
            }

            Rectangle {
                visible: group.badgeText.length > 0
                implicitWidth: badgeLbl.implicitWidth + 14
                implicitHeight: 20
                radius: 10
                color: Theme.alpha(group.badgeColor, 0.14)

                Text {
                    id: badgeLbl
                    anchors.centerIn: parent
                    text: group.badgeText
                    color: group.badgeColor
                    font.family: Theme.fontUI
                    font.pixelSize: 11
                    font.weight: Font.DemiBold
                }
            }

            Item { Layout.fillWidth: true }

            RowLayout {
                id: headerRightSlot
                Layout.alignment: Qt.AlignVCenter
                spacing: 6
            }
        }

        Text {
            visible: group.subtitle.length > 0
            Layout.fillWidth: true
            text: group.subtitle
            color: Theme.textFeedMuted
            font.family: Theme.fontUI
            font.pixelSize: 12
            wrapMode: Text.Wrap
            lineHeight: 1.35
        }
    }

    // Unified grouped list container
    Rectangle {
        Layout.fillWidth: true
        implicitHeight: bodyCol.implicitHeight
        radius: 12
        color: Theme.alpha(Theme.textPrimary, 0.04)
        border.width: 1
        border.color: Theme.alpha(Theme.textPrimary, 0.09)
        clip: true

        ColumnLayout {
            id: bodyCol
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            spacing: 0
        }
    }
}
