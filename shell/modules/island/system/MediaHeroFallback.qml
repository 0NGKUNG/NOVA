import QtQuick
import Quickshell.Widgets
import "../../../config"
import "../../../services"

// Hero cover fallback when no synced lyrics exist, plus subtle loading state during fetch (no blank void).
Item {
    id: root

    property bool showFullLyrics: false
    property string artUrl: ""
    property bool hasArt: false
    property string title: "Unknown title"
    property string artist: "Unknown artist"

    readonly property bool isFetching: LyricsService.fetching
    readonly property bool showHero: !root.isFetching && LyricsService.syncedLyrics.length === 0

    // Subtle loading indicator while lrclib.net fetch is in flight
    Column {
        anchors.centerIn: parent
        spacing: 6
        opacity: root.isFetching ? 1.0 : 0.0
        visible: opacity > 0.01
        Behavior on opacity { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            text: "󰝚"
            color: Theme.alpha(Theme.textSecondary, 0.40)
            font.family: Theme.fontIcon
            font.pixelSize: 22
        }

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            text: "Loading lyrics…"
            color: Theme.textMuted
            font.family: Theme.fontUI
            font.pixelSize: 10
        }
    }

    // 1-cover Hero Now Playing layout when no synced lyrics exist
    Column {
        anchors.centerIn: parent
        width: parent.width - 16
        spacing: root.showFullLyrics ? 10 : 4
        opacity: root.showHero ? 1.0 : 0.0
        visible: opacity > 0.01
        Behavior on opacity { NumberAnimation { duration: 280; easing.type: Easing.OutCubic } }

        ClippingRectangle {
            visible: root.showFullLyrics
            anchors.horizontalCenter: parent.horizontalCenter
            width: 124
            height: 124
            radius: Theme.radiusXl
            color: Theme.alpha(Theme.textPrimary, 0.13)

            Image {
                anchors.fill: parent
                visible: opacity > 0.01
                source: root.artUrl
                sourceSize.width: 248
                sourceSize.height: 248
                fillMode: Image.PreserveAspectCrop
                asynchronous: true
                opacity: (root.hasArt && status === Image.Ready) ? 1.0 : 0.0
                Behavior on opacity { NumberAnimation { duration: 280; easing.type: Easing.OutCubic } }
            }

            Text {
                anchors.centerIn: parent
                visible: !root.hasArt
                text: "󰝚"
                color: Theme.textMuted
                font.family: Theme.fontIcon
                font.pixelSize: 40
            }
        }

        Column {
            visible: root.showFullLyrics
            width: parent.width
            spacing: 2

            Text {
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                elide: Text.ElideRight
                text: root.title
                color: Theme.textPrimary
                font.family: Theme.fontUI
                font.pixelSize: 14
                font.weight: Font.Bold
            }

            Text {
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                elide: Text.ElideRight
                text: root.artist
                color: Theme.textSecondary
                font.family: Theme.fontUI
                font.pixelSize: 11
            }
        }

        Text {
            visible: !root.showFullLyrics
            anchors.horizontalCenter: parent.horizontalCenter
            text: "󰝚"
            color: Theme.alpha(Theme.textSecondary, 0.27)
            font.family: Theme.fontIcon
            font.pixelSize: 22
        }
    }
}
