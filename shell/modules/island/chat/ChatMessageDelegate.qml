import QtQuick
import QtQuick.Layouts
import "../../../config"
import "../agents"

// Renders a single Chat message row (right-aligned user bubble or frosted assistant card).
Item {
    id: msgBlock

    property var msgObj: null
    property string msgRole: ""
    property string msgContent: ""
    property string msgReasoning: ""
    property string msgTranscript: ""
    property bool sameAsPrev: false
    property int maxUserW: 480
    property int maxAssistW: 720

    signal copyRequested(string text, string toastMsg)
    signal toastRequested(string msg)

    readonly property bool isUser: msgBlock.msgObj
        ? (msgBlock.msgObj.role === "user")
        : (msgBlock.msgRole === "user")
    readonly property string bodyText: msgBlock.msgObj
        ? String(msgBlock.msgObj.content || "")
        : String(msgBlock.msgContent || "")
    readonly property string reasoningText: msgBlock.msgObj
        ? (msgBlock.msgObj.reasoning ? String(msgBlock.msgObj.reasoning).trim() : "")
        : String(msgBlock.msgReasoning || "").trim()
    readonly property string rawTranscript: msgBlock.msgObj
        ? ((msgBlock.msgObj.transcript && String(msgBlock.msgObj.transcript).trim().length > 0)
            ? String(msgBlock.msgObj.transcript)
            : "")
        : (String(msgBlock.msgTranscript || "").trim().length > 0 ? String(msgBlock.msgTranscript) : "")
    readonly property bool hasTranscript: !msgBlock.isUser && msgBlock.rawTranscript.length > 0
    readonly property bool isRich: {
        const s = msgBlock.bodyText;
        if (!s) return false;
        return s.indexOf("```") !== -1
            || s.indexOf("|") !== -1
            || /(^|\n)\s*(#{1,4}\s|[-*+]\s|\d+\.\s|>\s?)/.test(s);
    }

    property bool reasoningExpanded: false
    property bool thinkingFull: false
    property bool showTranscript: false
    property bool justCopied: false

    readonly property var reasoningLines: msgBlock.reasoningText ? msgBlock.reasoningText.split("\n") : []
    readonly property bool isReasoningTruncatable: msgBlock.reasoningLines.length > 6 || msgBlock.reasoningText.length > 480
    readonly property string reasoningDisplay: msgBlock.thinkingFull
        ? msgBlock.reasoningText
        : msgBlock.reasoningLines.slice(0, 6).join("\n")

    function longestLineOf(raw) {
        const lines = String(raw || "").replace(/\r\n/g, "\n").split("\n");
        let best = "";
        for (let i = 0; i < lines.length; i++) {
            if (lines[i].length > best.length) best = lines[i];
        }
        return best;
    }

    implicitHeight: msgBlock.isUser ? userBubble.height : assistBubble.height
    height: implicitHeight

    TextMetrics {
        id: lineMeasure
        font.family: Theme.fontUI
        font.pixelSize: 12
        text: msgBlock.longestLineOf(msgBlock.bodyText)
    }

    Timer {
        id: msgCopyResetTimer
        interval: 1500
        onTriggered: msgBlock.justCopied = false
    }

    // User Bubble (right-aligned soft accent frosted glass)
    Rectangle {
        id: userBubble
        visible: msgBlock.isUser
        anchors.right: parent.right
        width: Math.min(msgBlock.maxUserW, Math.max(52, Math.ceil(lineMeasure.advanceWidth) + 32))
        height: userTxt.implicitHeight + 18
        radius: 12
        color: Theme.surfaceUserBubble

        Text {
            id: userTxt
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            anchors.leftMargin: 14
            anchors.rightMargin: 14
            text: msgBlock.bodyText
            textFormat: Text.PlainText
            color: Theme.textStrong
            font.family: Theme.fontUI
            font.pixelSize: 12
            lineHeight: 1.42
            wrapMode: Text.WordWrap
        }
    }

    // Assistant Message (frosted card + quiet hover actions).
    // Uses plain Item/Column with explicit synchronous width so ListView delegates
    // never create Text at width=0 and collapse height during polishItems().
    Item {
        id: assistRow
        visible: !msgBlock.isUser
        width: parent.width
        implicitHeight: assistBubble.height
        height: implicitHeight

        HoverHandler { id: assistHover }

        Rectangle {
            id: assistBubble
            readonly property bool expandFull: msgBlock.isRich
                || msgBlock.reasoningExpanded
                || (msgBlock.hasTranscript && msgBlock.showTranscript)
            readonly property int naturalW: Math.max(72, Math.ceil(lineMeasure.advanceWidth) + 34)
            readonly property int maxContentW: Math.max(180, msgBlock.maxAssistW)
            readonly property int targetWidth: assistBubble.expandFull
                ? assistBubble.maxContentW
                : Math.min(assistBubble.maxContentW, assistBubble.naturalW)

            x: 0
            y: 0
            width: Math.max(72, assistBubble.targetWidth)
            height: assistInner.implicitHeight + 18
            radius: 12
            color: Theme.surfaceCard

            Column {
                id: assistInner
                x: 14
                y: 9
                width: Math.max(1, assistBubble.width - 28)
                spacing: 8

                // Optional reasoning rail inside bubble
                Column {
                    visible: msgBlock.reasoningText.length > 0
                    width: assistInner.width
                    spacing: 4

                    Item {
                        width: parent.width
                        height: 18

                        RowLayout {
                            anchors.fill: parent
                            spacing: 6

                            Text {
                                text: "✓"
                                color: Theme.greenSoft
                                font.family: Theme.fontIcon
                                font.pixelSize: 10
                                font.weight: Font.Bold
                            }

                            Text {
                                text: "Thought"
                                color: reasonHdrMouse.containsMouse ? Theme.textBody : Theme.textReasonHdr
                                font.family: Theme.fontUI
                                font.pixelSize: 11
                                font.weight: Font.Medium
                            }

                            Text {
                                text: msgBlock.reasoningExpanded ? "▾" : "▸"
                                color: reasonHdrMouse.containsMouse ? Theme.textBody : Theme.textFaint
                                font.family: Theme.fontUI
                                font.pixelSize: 10
                            }

                            Item { Layout.fillWidth: true }
                        }

                        MouseArea {
                            id: reasonHdrMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: msgBlock.reasoningExpanded = !msgBlock.reasoningExpanded
                        }
                    }

                    Loader {
                        id: reasonBodyLoader
                        active: msgBlock.reasoningText.length > 0 && msgBlock.reasoningExpanded
                        visible: active
                        width: parent.width
                        height: item ? item.implicitHeight : 0

                        sourceComponent: Component {
                            RowLayout {
                                width: reasonBodyLoader.width
                                spacing: 0

                                Rectangle {
                                    Layout.fillHeight: true
                                    Layout.leftMargin: 2
                                    Layout.topMargin: 2
                                    Layout.bottomMargin: 2
                                    width: 2
                                    radius: 1
                                    color: Theme.railThink
                                }

                                ColumnLayout {
                                    Layout.fillWidth: true
                                    Layout.leftMargin: 10
                                    spacing: 3

                                    Text {
                                        Layout.fillWidth: true
                                        text: msgBlock.reasoningDisplay
                                        textFormat: Text.PlainText
                                        color: Theme.textReasoning
                                        font.family: Theme.fontUI
                                        font.pixelSize: 11
                                        font.italic: true
                                        lineHeight: 1.42
                                        wrapMode: Text.WordWrap
                                        maximumLineCount: msgBlock.thinkingFull ? 0 : 6
                                        elide: Text.ElideRight
                                    }

                                    Text {
                                        visible: msgBlock.isReasoningTruncatable
                                        text: msgBlock.thinkingFull ? "Show less" : "Show full thought"
                                        color: fullThoughtMouse.containsMouse ? Theme.link : Theme.textFaint
                                        font.family: Theme.fontUI
                                        font.pixelSize: 10

                                        MouseArea {
                                            id: fullThoughtMouse
                                            anchors.fill: parent
                                            anchors.margins: -3
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: msgBlock.thinkingFull = !msgBlock.thinkingFull
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                AgentMarkdownView {
                    visible: msgBlock.bodyText.length > 0
                    width: assistInner.width
                    markdownText: msgBlock.bodyText
                    bodyColor: Theme.textBody
                    strongColor: Theme.textStrong
                    bodyPixelSize: 12
                    bodyLineHeight: 1.42
                    onCopied: msg => msgBlock.toastRequested(msg)
                }

                // Expandable original transcript rail (lazy-loaded so plain messages skip TextEdit)
                Loader {
                    id: transcriptLoader
                    active: msgBlock.hasTranscript && msgBlock.showTranscript
                    visible: active
                    width: assistInner.width
                    height: item ? item.implicitHeight : 0

                    sourceComponent: Component {
                        RowLayout {
                            width: transcriptLoader.width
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

                            ColumnLayout {
                                Layout.fillWidth: true
                                Layout.leftMargin: 10
                                spacing: 3

                                Text {
                                    text: "Original transcript"
                                    color: Theme.textFeedMuted
                                    font.family: Theme.fontUI
                                    font.pixelSize: 10
                                    font.weight: Font.Medium
                                }

                                TextEdit {
                                    Layout.fillWidth: true
                                    readOnly: true
                                    selectByMouse: true
                                    wrapMode: TextEdit.WordWrap
                                    textFormat: TextEdit.PlainText
                                    text: msgBlock.rawTranscript
                                    color: Theme.textSubtle
                                    selectionColor: Theme.selectionBg
                                    selectedTextColor: Theme.textStrong
                                    font.family: Theme.fontUI
                                    font.pixelSize: 11
                                }
                            }
                        }
                    }
                }
            }
        }

        // Quiet hover actions tucked beside bubble
        Column {
            anchors.left: assistBubble.right
            anchors.leftMargin: 8
            anchors.bottom: assistBubble.bottom
            spacing: 3
            opacity: (assistHover.hovered || copyMouse.containsMouse || origMouse.containsMouse || msgBlock.justCopied || msgBlock.showTranscript)
                ? 1.0
                : (msgBlock.hasTranscript ? 0.55 : 0.0)

            Behavior on opacity { NumberAnimation { duration: 120 } }

            Rectangle {
                visible: msgBlock.hasTranscript
                width: 24
                height: 22
                radius: 6
                color: msgBlock.showTranscript
                    ? Theme.accentTint
                    : (origMouse.containsMouse ? Theme.glassPillHover : "transparent")

                Text {
                    anchors.centerIn: parent
                    text: "󰈙"
                    color: msgBlock.showTranscript || origMouse.containsMouse ? Theme.accent : Theme.textMuted
                    font.family: Theme.fontIcon
                    font.pixelSize: 11
                }

                MouseArea {
                    id: origMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: msgBlock.showTranscript = !msgBlock.showTranscript
                }
            }

            Rectangle {
                visible: msgBlock.bodyText.length > 0
                width: 24
                height: 22
                radius: 6
                color: msgBlock.justCopied
                    ? Theme.successTint
                    : (copyMouse.containsMouse ? Theme.glassPillHover : "transparent")

                Text {
                    anchors.centerIn: parent
                    text: msgBlock.justCopied ? "✓" : "󰆏"
                    color: msgBlock.justCopied
                        ? Theme.green
                        : (copyMouse.containsMouse ? Theme.textPrimary : Theme.textMuted)
                    font.family: Theme.fontIcon
                    font.pixelSize: 11
                }

                MouseArea {
                    id: copyMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        msgBlock.copyRequested(msgBlock.bodyText, "Copied reply");
                        msgBlock.justCopied = true;
                        msgCopyResetTimer.restart();
                    }
                }
            }
        }
    }
}
