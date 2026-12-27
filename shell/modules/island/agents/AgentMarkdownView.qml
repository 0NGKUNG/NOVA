import QtQuick
import QtQuick.Layouts
import Quickshell
import "../../../config"
import "AgentMarkdownHtml.js" as MdHtml

// Rich Markdown renderer that splits fenced code blocks into dark frosted cards
// with language badge, line count, selectable monospace code, and one-click Copy.
// Uses plain Column + explicit synchronous width (never ColumnLayout) so ListView
// delegates never measure Text at width=0 during createItem().
Column {
    id: mdView

    property string markdownText: ""
    property color bodyColor: Theme.textBody
    property color strongColor: Theme.textStrong
    property int bodyPixelSize: 12
    property real bodyLineHeight: 1.42

    signal copied(string msg)

    readonly property var blocks: {
        const raw = String(mdView.markdownText || "").replace(/\r\n/g, "\n");
        if (!raw) return [];
        const lines = raw.split("\n");
        const out = [];
        let mode = "text";
        let lang = "";
        let buf = [];

        const flushText = () => {
            const joined = buf.join("\n").replace(/^\n+|\n+$/g, "");
            if (joined.length > 0) out.push({ kind: "text", text: joined, lang: "" });
            buf = [];
        };
        const flushCode = () => {
            out.push({ kind: "code", text: buf.join("\n"), lang: lang });
            buf = [];
            lang = "";
        };

        for (let i = 0; i < lines.length; i++) {
            const line = lines[i];
            const fence = line.match(/^\s*```([A-Za-z0-9_+#.\-]*)\s*$/);
            if (fence) {
                if (mode === "text") {
                    flushText();
                    mode = "code";
                    lang = String(fence[1] || "").trim();
                } else {
                    flushCode();
                    mode = "text";
                }
            } else {
                buf.push(line);
            }
        }
        if (buf.length > 0) {
            if (mode === "code") flushCode();
            else flushText();
        }
        return out;
    }

    spacing: 8

    Repeater {
        model: mdView.blocks

        delegate: Item {
            id: blk
            required property var modelData
            readonly property bool isCode: blk.modelData && blk.modelData.kind === "code"
            readonly property string bodyText: blk.modelData ? String(blk.modelData.text || "") : ""
            readonly property string langLabel: (blk.modelData && blk.modelData.lang) ? String(blk.modelData.lang) : "code"
            readonly property int lineCount: blk.bodyText ? blk.bodyText.split("\n").length : 0

            width: Math.max(1, mdView.width)
            implicitHeight: blk.isCode
                ? (codeCardLoader.item ? codeCardLoader.item.implicitHeight : 44)
                : txtBlock.implicitHeight
            height: implicitHeight

            Text {
                id: txtBlock
                visible: !blk.isCode
                width: blk.width
                text: blk.isCode ? "" : MdHtml.toRichHtml(blk.bodyText, Theme.mdHtmlColors(mdView.strongColor, mdView.bodyColor))
                textFormat: Text.RichText
                color: mdView.bodyColor
                font.family: Theme.fontUI
                font.pixelSize: mdView.bodyPixelSize
                lineHeight: mdView.bodyLineHeight
                wrapMode: Text.WordWrap
                linkColor: Theme.link
                onLinkActivated: link => {
                    if (/^(https?:\/\/|mailto:)/i.test(String(link || "").trim())) {
                        Quickshell.execDetached(["xdg-open", String(link).trim()]);
                    }
                }

                HoverHandler {
                    cursorShape: txtBlock.hoveredLink.length > 0 ? Qt.PointingHandCursor : Qt.ArrowCursor
                }
            }

            Loader {
                id: codeCardLoader
                active: blk.isCode
                visible: blk.isCode
                width: blk.width
                height: item ? item.implicitHeight : 0

                sourceComponent: Component {
                    Rectangle {
                        id: codeCard
                        width: codeCardLoader.width
                        radius: 8
                        color: Theme.surfaceCodeCard
                        implicitHeight: codeHdr.height + codeFlick.height + 10
                        clip: true

                        property bool justCopied: false

                        Timer {
                            id: copyResetTimer
                            interval: 1500
                            onTriggered: codeCard.justCopied = false
                        }

                        // Header bar
                        Rectangle {
                            id: codeHdr
                            anchors.top: parent.top
                            anchors.left: parent.left
                            anchors.right: parent.right
                            height: 24
                            color: Theme.surfaceCodeHeader

                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 10
                                anchors.rightMargin: 8
                                spacing: 8

                                Text {
                                    text: blk.langLabel
                                    color: Theme.accent
                                    font.family: Theme.fontIcon
                                    font.pixelSize: 10
                                    font.weight: Font.DemiBold
                                }

                                Text {
                                    text: blk.lineCount + (blk.lineCount === 1 ? " line" : " lines")
                                    color: Theme.textDim
                                    font.family: Theme.fontIcon
                                    font.pixelSize: 9
                                }

                                Item { Layout.fillWidth: true }

                                Rectangle {
                                    height: 17
                                    radius: 4
                                    implicitWidth: cpyLbl.implicitWidth + 10
                                    color: codeCard.justCopied ? Theme.successTint : (cpyMouse.containsMouse ? Theme.glassPillHover : "transparent")

                                    Text {
                                        id: cpyLbl
                                        anchors.centerIn: parent
                                        text: codeCard.justCopied ? "Copied ✓" : "Copy"
                                        color: codeCard.justCopied ? Theme.green : (cpyMouse.containsMouse ? Theme.textPrimary : Theme.textMuted)
                                        font.family: Theme.fontUI
                                        font.pixelSize: 9
                                        font.weight: Font.Medium
                                    }

                                    MouseArea {
                                        id: cpyMouse
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            Quickshell.execDetached(["sh", "-c", "printf '%s' \"$1\" | wl-copy", "_", blk.bodyText]);
                                            codeCard.justCopied = true;
                                            copyResetTimer.restart();
                                            mdView.copied("Copied code");
                                        }
                                    }
                                }
                            }
                        }

                        // Selectable horizontally-scrollable code body
                        Flickable {
                            id: codeFlick
                            anchors.top: codeHdr.bottom
                            anchors.topMargin: 5
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.leftMargin: 10
                            anchors.rightMargin: 10
                            height: Math.min(260, Math.max(18, codeEdit.contentHeight))
                            contentWidth: Math.max(width, codeEdit.contentWidth)
                            contentHeight: codeEdit.contentHeight
                            boundsBehavior: Flickable.StopAtBounds
                            clip: true

                            WheelHandler {
                                enabled: codeFlick.contentHeight > codeFlick.height || codeFlick.contentWidth > codeFlick.width
                                acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                                onWheel: event => {
                                    const dy = event.pixelDelta.y !== 0 ? event.pixelDelta.y : event.angleDelta.y * 0.45;
                                    const dx = event.pixelDelta.x !== 0 ? event.pixelDelta.x : event.angleDelta.x * 0.45;
                                    const maxX = Math.max(0, codeFlick.contentWidth - codeFlick.width);
                                    const maxY = Math.max(0, codeFlick.contentHeight - codeFlick.height);
                                    if (event.modifiers & Qt.ShiftModifier) {
                                        const step = dx !== 0 ? dx : dy;
                                        codeFlick.contentX = Math.max(0, Math.min(maxX, codeFlick.contentX - step));
                                    } else {
                                        if (dy !== 0) codeFlick.contentY = Math.max(0, Math.min(maxY, codeFlick.contentY - dy));
                                        if (dx !== 0) codeFlick.contentX = Math.max(0, Math.min(maxX, codeFlick.contentX - dx));
                                    }
                                    event.accepted = true;
                                }
                            }

                            TextEdit {
                                id: codeEdit
                                width: Math.max(codeFlick.width, implicitWidth)
                                readOnly: true
                                selectByMouse: true
                                text: blk.bodyText
                                color: Theme.textBody
                                selectionColor: Theme.selectionBg
                                selectedTextColor: Theme.textStrong
                                font.family: Theme.fontIcon
                                font.pixelSize: 11
                            }
                        }
                    }
                }
            }
        }
    }
}
