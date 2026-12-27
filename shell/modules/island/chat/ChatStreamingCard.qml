import QtQuick
import QtQuick.Layouts
import "../../../config"
import "../agents"
import "../agents/AgentThemeUtils.js" as U

// Live streaming assistant bubble shown in ChatFeedView footer only for the streaming thread.
// Uses plain Item/Column with explicit synchronous width so AgentMarkdownView never measures at width=0.
Item {
    id: streamRow

    property bool active: false
    property string bufferText: ""
    property string reasoningText: ""
    property double streamStartedAtMs: 0
    property double nowMs: Date.now()
    property int maxAssistW: 720

    signal toastRequested(string msg)

    readonly property bool expandedStream: streamRow.bufferText.length > 0
        || streamRow.reasoningText.trim().length > 0

    visible: streamRow.active
    implicitHeight: streamRow.active ? streamBubble.height : 0
    height: implicitHeight

    Rectangle {
        id: streamBubble
        readonly property int maxContentW: Math.max(180, streamRow.maxAssistW)
        x: 0
        y: 0
        width: streamRow.expandedStream
            ? maxContentW
            : Math.min(maxContentW, Math.max(132, streamHdrRow.implicitWidth + 28))
        height: streamInner.implicitHeight + 18
        radius: 12
        color: Theme.surfaceCard

        Column {
            id: streamInner
            x: 14
            y: 9
            width: Math.max(1, streamBubble.width - 28)
            spacing: 7

            RowLayout {
                id: streamHdrRow
                width: streamInner.width
                spacing: 7

                Rectangle {
                    width: 6
                    height: 6
                    radius: 3
                    color: Theme.accent

                    SequentialAnimation on opacity {
                        running: streamRow.visible && streamRow.active
                        loops: Animation.Infinite
                        onRunningChanged: if (!running && parent) parent.opacity = 1.0
                        NumberAnimation { from: 1.0; to: 0.28; duration: 680; easing.type: Easing.InOutSine }
                        NumberAnimation { from: 0.28; to: 1.0; duration: 680; easing.type: Easing.InOutSine }
                    }
                }

                Text {
                    text: streamRow.bufferText.length > 0 ? "Responding…" : "Thinking…"
                    color: Theme.textStrong
                    font.family: Theme.fontUI
                    font.pixelSize: 11
                    font.weight: Font.Medium
                }

                Text {
                    text: streamRow.streamStartedAtMs > 0 ? U.formatDurationMs(streamRow.nowMs - streamRow.streamStartedAtMs) : ""
                    color: Theme.textMetaBlue
                    font.family: Theme.fontIcon
                    font.pixelSize: 10
                }

                Item { Layout.fillWidth: true }
            }

            RowLayout {
                visible: streamRow.reasoningText.trim().length > 0
                width: streamInner.width
                spacing: 0

                Rectangle {
                    Layout.fillHeight: true
                    Layout.leftMargin: 2
                    Layout.topMargin: 2
                    Layout.bottomMargin: 2
                    width: 2
                    radius: 1
                    color: Theme.railAccent
                }

                Text {
                    Layout.fillWidth: true
                    Layout.leftMargin: 10
                    text: streamRow.reasoningText.trim().split("\n").slice(-4).join("\n")
                    textFormat: Text.PlainText
                    color: Theme.textReasoning
                    font.family: Theme.fontUI
                    font.pixelSize: 11
                    font.italic: true
                    lineHeight: 1.42
                    wrapMode: Text.WordWrap
                    maximumLineCount: 4
                    elide: Text.ElideRight
                }
            }

            AgentMarkdownView {
                visible: streamRow.bufferText.length > 0
                width: streamInner.width
                markdownText: streamRow.bufferText
                bodyColor: Theme.textBody
                strongColor: Theme.textStrong
                bodyPixelSize: 12
                bodyLineHeight: 1.42
                onCopied: msg => streamRow.toastRequested(msg)
            }
        }
    }
}
