import QtQuick
import QtQuick.Layouts
import Quickshell
import "../../../config"
import "AgentThemeUtils.js" as U

// Dismissible inline card above the composer for /btw side-questions and !cmd shell output.
Rectangle {
    id: utilCard

    // data: { kind: "btw"|"shell", title: string, loading: bool, text: string, stderr: string, exitCode: int, durationMs: int, timedOut: bool }
    property var payload: null

    signal dismissed()
    signal attachRequested(string text)
    signal toastRequested(string msg)

    readonly property bool isShell: !!(utilCard.payload && utilCard.payload.kind === "shell")
    readonly property string mainText: utilCard.payload ? String(utilCard.payload.text || "") : ""
    readonly property string errText: utilCard.payload ? String(utilCard.payload.stderr || "") : ""
    readonly property bool isLoading: !!(utilCard.payload && utilCard.payload.loading)
    readonly property int exitCode: utilCard.payload && utilCard.payload.exitCode !== undefined ? Number(utilCard.payload.exitCode) : 0

    visible: !!utilCard.payload
    radius: 10
    color: Theme.alpha(Theme.glassPanel, 0.85)
    border.width: 1
    border.color: utilCard.isShell
        ? (utilCard.isLoading ? Theme.accentTint : (utilCard.exitCode === 0 ? Theme.successTint : Theme.dangerTintHover))
        : Theme.alpha(Theme.mauve, 0.18)
    implicitHeight: Math.min(220, utilCol.implicitHeight + 16)

    ColumnLayout {
        id: utilCol
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.margins: 8
        spacing: 6

        RowLayout {
            Layout.fillWidth: true
            spacing: 7

            Rectangle {
                height: 17
                radius: 4
                implicitWidth: kindTxt.implicitWidth + 10
                color: utilCard.isShell ? Theme.alpha(Theme.peach, 0.14) : Theme.mauveTint
                Text {
                    id: kindTxt
                    anchors.centerIn: parent
                    text: utilCard.isShell ? "!shell" : "/btw"
                    color: utilCard.isShell ? Theme.peach : Theme.mauve
                    font.family: Theme.fontIcon
                    font.pixelSize: 9
                    font.weight: Font.DemiBold
                }
            }

            Text {
                Layout.fillWidth: true
                text: utilCard.payload ? String(utilCard.payload.title || "") : ""
                textFormat: Text.PlainText
                color: Theme.textPrimary
                font.family: utilCard.isShell ? Theme.fontIcon : Theme.fontUI
                font.pixelSize: 10
                elide: Text.ElideRight
            }

            Text {
                visible: utilCard.isShell && !utilCard.isLoading
                text: (utilCard.payload && utilCard.payload.timedOut ? "TIMEOUT" : ("exit " + utilCard.exitCode))
                    + (utilCard.payload && utilCard.payload.durationMs ? (" · " + U.formatDurationMs(utilCard.payload.durationMs)) : "")
                color: utilCard.exitCode === 0 ? Theme.green : Theme.red
                font.family: Theme.fontIcon
                font.pixelSize: 9
            }

            Text {
                visible: !utilCard.isLoading && (utilCard.mainText.length > 0 || utilCard.errText.length > 0)
                text: "Copy"
                color: cpyMouse.containsMouse ? Theme.textPrimary : Theme.textMuted
                font.family: Theme.fontUI
                font.pixelSize: 9
                MouseArea {
                    id: cpyMouse
                    anchors.fill: parent
                    anchors.margins: -3
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        const out = (utilCard.mainText + (utilCard.errText ? ("\n" + utilCard.errText) : "")).trim();
                        Quickshell.execDetached(["sh", "-c", "printf '%s' \"$1\" | wl-copy", "_", out]);
                        utilCard.toastRequested("Copied output");
                    }
                }
            }

            Text {
                visible: utilCard.isShell && !utilCard.isLoading && (utilCard.mainText.length > 0 || utilCard.errText.length > 0)
                text: "Attach"
                color: attMouse.containsMouse ? Theme.accent : Theme.textMuted
                font.family: Theme.fontUI
                font.pixelSize: 9
                MouseArea {
                    id: attMouse
                    anchors.fill: parent
                    anchors.margins: -3
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        const cmd = utilCard.payload ? String(utilCard.payload.title || "") : "";
                        const out = (utilCard.mainText + (utilCard.errText ? ("\n" + utilCard.errText) : "")).trim().slice(0, 2000);
                        utilCard.attachRequested("Command `" + cmd + "` output:\n```\n" + out + "\n```\n");
                    }
                }
            }

            Text {
                text: "×"
                color: closeUtilMouse.containsMouse ? Theme.textPrimary : Theme.textDim
                font.family: Theme.fontUI
                font.pixelSize: 13
                MouseArea {
                    id: closeUtilMouse
                    anchors.fill: parent
                    anchors.margins: -4
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: utilCard.dismissed()
                }
            }
        }

        Flickable {
            Layout.fillWidth: true
            Layout.preferredHeight: Math.min(168, Math.max(20, outCol.implicitHeight))
            clip: true
            contentHeight: outCol.implicitHeight
            boundsBehavior: Flickable.StopAtBounds

            ColumnLayout {
                id: outCol
                width: parent ? parent.width : 0
                spacing: 4

                Text {
                    visible: utilCard.isLoading
                    text: utilCard.isShell ? "Running command..." : "Thinking on the side..."
                    color: Theme.textMuted
                    font.family: Theme.fontUI
                    font.pixelSize: 10
                    font.italic: true
                }

                Text {
                    visible: !utilCard.isLoading && utilCard.mainText.length > 0
                    Layout.fillWidth: true
                    text: utilCard.mainText
                    textFormat: utilCard.isShell ? Text.PlainText : Text.MarkdownText
                    color: Theme.textPrimary
                    font.family: utilCard.isShell ? Theme.fontIcon : Theme.fontUI
                    font.pixelSize: 10
                    wrapMode: utilCard.isShell ? Text.WrapAnywhere : Text.WordWrap
                }

                Text {
                    visible: !utilCard.isLoading && utilCard.errText.length > 0
                    Layout.fillWidth: true
                    text: utilCard.errText
                    textFormat: Text.PlainText
                    color: Theme.red
                    font.family: Theme.fontIcon
                    font.pixelSize: 10
                    wrapMode: Text.WrapAnywhere
                }
            }
        }
    }
}
