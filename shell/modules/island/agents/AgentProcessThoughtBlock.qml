import QtQuick
import QtQuick.Layouts
import "../../../config"

// Collapsible thinking block used inside AgentLiveProcessCard (top-level fallback and per-group).
ColumnLayout {
    id: block

    property string mode: "group" // "top" | "group"
    property string headerText: "Thought"
    property string fullText: ""
    property string previewText: ""
    property bool expanded: false
    property bool isLive: false
    property bool truncatable: false

    signal toggleRequested()

    spacing: 2

    // Top-level header (non-clickable title + Show more/less toggle)
    RowLayout {
        visible: block.mode === "top"
        Layout.fillWidth: true
        spacing: 8

        Text {
            text: block.headerText
            color: Theme.textFeedMuted
            font.family: Theme.fontUI
            font.pixelSize: 10
            font.weight: Font.Medium
        }

        Text {
            visible: block.truncatable
            text: block.expanded ? "Show less" : (block.isLive ? "Show more" : "Show full thought")
            color: thinkToggleMouse.containsMouse ? Theme.link : Theme.textFaint
            font.family: Theme.fontUI
            font.pixelSize: 10

            MouseArea {
                id: thinkToggleMouse
                anchors.fill: parent
                anchors.margins: -3
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: block.toggleRequested()
            }
        }

        Item { Layout.fillWidth: true }
    }

    // Interleaved focus-group clickable header
    Item {
        visible: block.mode === "group"
        Layout.fillWidth: true
        implicitHeight: 18

        RowLayout {
            anchors.fill: parent
            spacing: 5

            Text {
                text: block.expanded ? "▾" : "▸"
                color: grpThMouse.containsMouse ? Theme.textBody : Theme.textFaint
                font.family: Theme.fontUI
                font.pixelSize: 10
            }

            Text {
                text: block.headerText
                color: grpThMouse.containsMouse ? Theme.textBody : Theme.textFeedMuted
                font.family: Theme.fontUI
                font.pixelSize: 11
                font.weight: Font.Medium
            }

            Item { Layout.fillWidth: true }
        }

        MouseArea {
            id: grpThMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: block.toggleRequested()
        }
    }

    Text {
        Layout.fillWidth: true
        Layout.leftMargin: block.mode === "group" ? 13 : 0
        text: block.expanded ? block.fullText : block.previewText
        textFormat: Text.PlainText
        color: Theme.textReasoning
        font.family: Theme.fontUI
        font.pixelSize: 11
        font.italic: true
        lineHeight: block.mode === "group" ? 1.38 : 1.42
        wrapMode: (block.mode === "group" && !block.expanded) ? Text.NoWrap : Text.WordWrap
        maximumLineCount: block.expanded ? 1000000 : (block.mode === "group" ? 1 : (block.isLive ? 4 : 6))
        elide: block.expanded ? Text.ElideNone : Text.ElideRight
    }
}
