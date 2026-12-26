import QtQuick
import QtQuick.Layouts
import "../config"

// Reusable '/' command palette drawer with caller-provided badge colors.
Rectangle {
    id: drawer

    property var items: []
    property int selectedIndex: 0
    property int rowHeight: 30
    property int maxListHeight: 210
    property var badgeToneMap: ({})

    signal activated(var item)

    readonly property int _itemCount: drawer.items && typeof drawer.items.length === "number" ? drawer.items.length : 0

    implicitHeight: Math.min(drawer.maxListHeight, Math.max(drawer.rowHeight, drawer._itemCount * drawer.rowHeight)) + 8
    radius: Theme.radiusMd
    color: Theme.surfaceRecessed
    clip: true

    onSelectedIndexChanged: {
        if (drawer.selectedIndex >= 0 && drawer.selectedIndex < list.count) {
            list.positionViewAtIndex(drawer.selectedIndex, ListView.Contain);
        }
    }

    ListView {
        id: list
        anchors.fill: parent
        anchors.margins: 4
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        model: drawer.items

        delegate: Rectangle {
            id: row
            required property var modelData
            required property int index
            readonly property bool isSelected: index === drawer.selectedIndex
            readonly property string badgeText: String(modelData && modelData.category ? modelData.category : "")
            readonly property string tone: (drawer.badgeToneMap && drawer.badgeToneMap[badgeText])
                ? String(drawer.badgeToneMap[badgeText])
                : "neutral"

            width: list.width
            height: drawer.rowHeight
            radius: Theme.radiusSm
            color: row.isSelected
                ? Theme.islandPill
                : (rowMouse.containsMouse ? Theme.glassPillHover : "transparent")

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 8
                anchors.rightMargin: 8
                spacing: 8

                Text {
                    text: String(row.modelData && row.modelData.label ? row.modelData.label : "")
                    color: row.isSelected ? Theme.textPrimary : Theme.accent
                    font.family: Theme.fontMono
                    font.pixelSize: 11
                    font.weight: Font.Medium
                }

                Text {
                    Layout.fillWidth: true
                    text: String(row.modelData && row.modelData.description ? row.modelData.description : "")
                    color: Theme.textSubtext0
                    font.family: Theme.fontUI
                    font.pixelSize: 10
                    elide: Text.ElideRight
                }

                BadgePill {
                    visible: row.badgeText.length > 0
                    text: row.badgeText
                    tone: row.tone
                }
            }

            MouseArea {
                id: rowMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: drawer.activated(row.modelData)
            }
        }
    }
}
