import QtQuick
import QtQuick.Layouts
import "../../config"

// Borderless clickable navigation row for Settings Hub overview and Related Settings links.
Rectangle {
    id: navItem

    property string title: ""
    property string subtitle: ""
    property string icon: ""
    property color iconColor: Theme.textSubtext0
    property string statusText: ""
    property color statusColor: Theme.textSubtle
    property bool showDivider: true
    property int minHeight: 60

    signal clicked()

    Layout.fillWidth: true
    implicitHeight: Math.max(navItem.minHeight, navRowLayout.implicitHeight + 24)
    color: navArea.pressed
        ? Theme.alpha(Theme.textPrimary, 0.08)
        : (navArea.containsMouse ? Theme.alpha(Theme.textPrimary, 0.04) : "transparent")

    Behavior on color { ColorAnimation { duration: 120; easing.type: Easing.OutCubic } }

    // Top inset hairline divider
    Rectangle {
        visible: navItem.showDivider
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.leftMargin: 16
        anchors.rightMargin: 16
        height: 1
        color: Theme.hairline
    }

    RowLayout {
        id: navRowLayout
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        anchors.leftMargin: 16
        anchors.rightMargin: 16
        spacing: 14

        // Left borderless tonal icon badge
        Rectangle {
            visible: navItem.icon.length > 0
            Layout.preferredWidth: 32
            Layout.preferredHeight: 32
            Layout.alignment: Qt.AlignVCenter
            radius: 8
            color: Theme.alpha(Theme.textPrimary, navArea.containsMouse ? 0.10 : 0.06)

            Behavior on color { ColorAnimation { duration: 120; easing.type: Easing.OutCubic } }

            Text {
                anchors.centerIn: parent
                text: navItem.icon
                color: navArea.containsMouse ? Theme.textPrimary : navItem.iconColor
                font.family: Theme.fontIcon
                font.pixelSize: 15
            }
        }

        ColumnLayout {
            Layout.fillWidth: true
            spacing: 2

            Text {
                Layout.fillWidth: true
                text: navItem.title
                color: Theme.textPrimary
                font.family: Theme.fontUI
                font.pixelSize: 13
                font.weight: Font.DemiBold
                elide: Text.ElideRight
            }

            Text {
                visible: navItem.subtitle.length > 0
                Layout.fillWidth: true
                text: navItem.subtitle
                color: Theme.textSubtle
                font.family: Theme.fontUI
                font.pixelSize: 12
                elide: Text.ElideRight
            }
        }

        Row {
            Layout.alignment: Qt.AlignVCenter
            spacing: 10

            Text {
                visible: navItem.statusText.length > 0
                anchors.verticalCenter: parent.verticalCenter
                text: navItem.statusText
                color: navItem.statusColor
                font.family: Theme.fontUI
                font.pixelSize: 12
                font.weight: Font.Medium
            }

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: "›"
                color: navArea.containsMouse ? Theme.textPrimary : Theme.textFeedMuted
                font.family: Theme.fontUI
                font.pixelSize: 17
                font.weight: Font.Normal
            }
        }
    }

    MouseArea {
        id: navArea
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: navItem.clicked()
    }
}
