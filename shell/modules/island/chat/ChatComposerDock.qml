import QtQuick
import QtQuick.Layouts
import "../../../config"
import "../../../components"

// Flush bottom composer dock for ChatTab built on IslandComposerFrame.
Item {
    id: dock

    property bool showTopDivider: false
    property bool streaming: false
    property string voiceState: "idle"
    property string voiceElapsedText: ""
    property bool memoryActive: false
    property string activeThreadModel: ""

    property alias inputText: composerFrame.text
    property alias inputItem: composerFrame.inputItem

    signal sendClicked()
    signal stopClicked()
    signal voiceToggled()
    signal voiceCancelled()
    signal memoryToggled()
    signal textEdited(string text)
    signal keyPressed(var event)
    signal editorFocused()

    implicitHeight: dockCol.implicitHeight + 14

    function focusInput(appendCh) {
        if (appendCh && appendCh.length > 0) {
            composerFrame.text += appendCh;
        }
        composerFrame.inputItem.cursorPosition = composerFrame.text.length;
        composerFrame.focusInput();
    }

    function setInputText(str) {
        composerFrame.text = String(str || "");
        composerFrame.inputItem.cursorPosition = composerFrame.text.length;
    }

    Rectangle {
        visible: dock.showTopDivider
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        height: 1
        color: Theme.surfaceChip
    }

    ColumnLayout {
        id: dockCol
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.topMargin: 8
        anchors.leftMargin: 14
        anchors.rightMargin: 14
        spacing: 6

        // Quiet voice recording / transcribing status strip
        RowLayout {
            visible: dock.voiceState === "recording" || dock.voiceState === "transcribing"
            Layout.fillWidth: true
            spacing: 7

            Rectangle {
                width: 6
                height: 6
                radius: 3
                color: dock.voiceState === "recording" ? Theme.red : Theme.link

                SequentialAnimation on opacity {
                    running: dock.visible && (dock.voiceState === "recording" || dock.voiceState === "transcribing")
                    loops: Animation.Infinite
                    onRunningChanged: if (!running && parent) parent.opacity = 1.0
                    NumberAnimation { from: 1.0; to: 0.25; duration: 640; easing.type: Easing.InOutSine }
                    NumberAnimation { from: 0.25; to: 1.0; duration: 640; easing.type: Easing.InOutSine }
                }
            }

            Text {
                text: dock.voiceState === "recording"
                    ? ("Listening · " + dock.voiceElapsedText + " — click Voice to finish")
                    : "Transcribing speech to text…"
                color: dock.voiceState === "recording" ? Theme.red : Theme.link
                font.family: Theme.fontUI
                font.pixelSize: 11
                font.weight: Font.Medium
            }

            Item { Layout.fillWidth: true }

            Rectangle {
                visible: dock.voiceState === "recording"
                height: 18
                radius: 5
                implicitWidth: cancelLbl.implicitWidth + 10
                color: cancelTxtMouse.containsMouse ? Theme.dangerTintHover : "transparent"

                Text {
                    id: cancelLbl
                    anchors.centerIn: parent
                    text: "Cancel"
                    color: cancelTxtMouse.containsMouse ? Theme.red : Theme.textMuted
                    font.family: Theme.fontUI
                    font.pixelSize: 10
                    font.weight: Font.Medium
                }

                MouseArea {
                    id: cancelTxtMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: dock.voiceCancelled()
                }
            }
        }

        // Auto-growing borderless multiline composer
        IslandComposerFrame {
            id: composerFrame
            Layout.fillWidth: true
            placeholder: "Ask NOVA… (/ commands · ⇧↵ newline)"
            minHeight: 34
            maxHeight: 96
            onKeyPressed: event => dock.keyPressed(event)

            Connections {
                target: composerFrame.inputItem
                function onActiveFocusChanged() {
                    if (composerFrame.inputItem.activeFocus) dock.editorFocused();
                }
                function onTextChanged() {
                    dock.textEdited(composerFrame.text);
                }
            }
        }

        // Monochrome instrument toolbar
        RowLayout {
            Layout.fillWidth: true
            height: 26
            spacing: 4

            // Voice dictation chip
            Rectangle {
                readonly property bool isRec: dock.voiceState === "recording"
                readonly property bool isTrans: dock.voiceState === "transcribing"

                Layout.alignment: Qt.AlignVCenter
                implicitWidth: micRow.implicitWidth + 12
                height: 24
                radius: 6
                color: isRec
                    ? (micMouse.containsMouse ? Theme.dangerTintHover : Theme.dangerTint)
                    : (isTrans
                        ? Theme.accentTint
                        : (micMouse.containsMouse ? Theme.glassPillHover : "transparent"))

                RowLayout {
                    id: micRow
                    anchors.centerIn: parent
                    spacing: 5

                    Text {
                        text: parent.parent.isRec ? "■" : "󰍬"
                        color: parent.parent.isRec
                            ? Theme.red
                            : (parent.parent.isTrans ? Theme.link : Theme.textSubtext0)
                        font.family: Theme.fontIcon
                        font.pixelSize: 11
                    }

                    Text {
                        text: parent.parent.isRec
                            ? dock.voiceElapsedText
                            : (parent.parent.isTrans ? "Transcribing" : "Voice")
                        color: parent.parent.isRec
                            ? Theme.red
                            : (parent.parent.isTrans
                                ? Theme.link
                                : (micMouse.containsMouse ? Theme.textPrimary : Theme.textSecondary))
                        font.family: parent.parent.isRec ? Theme.fontIcon : Theme.fontUI
                        font.pixelSize: 11
                        font.weight: parent.parent.isRec ? Font.DemiBold : Font.Medium
                    }
                }

                MouseArea {
                    id: micMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    enabled: dock.voiceState !== "transcribing"
                    cursorShape: Qt.PointingHandCursor
                    onClicked: dock.voiceToggled()
                }
            }

            // Shared Memory quick toggle
            Rectangle {
                Layout.alignment: Qt.AlignVCenter
                implicitWidth: memChipRow.implicitWidth + 12
                height: 24
                radius: 6
                color: dock.memoryActive
                    ? Theme.islandPill
                    : (memChipMouse.containsMouse ? Theme.glassPillHover : "transparent")

                RowLayout {
                    id: memChipRow
                    anchors.centerIn: parent
                    spacing: 5

                    Text {
                        text: "󰍩"
                        color: dock.memoryActive ? Theme.accent : Theme.textSubtext0
                        font.family: Theme.fontIcon
                        font.pixelSize: 11
                    }

                    Text {
                        text: "Memory"
                        color: dock.memoryActive
                            ? Theme.textPrimary
                            : (memChipMouse.containsMouse ? Theme.textPrimary : Theme.textSecondary)
                        font.family: Theme.fontUI
                        font.pixelSize: 11
                    }
                }

                MouseArea {
                    id: memChipMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: dock.memoryToggled()
                }
            }

            // Active model label
            Text {
                visible: dock.activeThreadModel.length > 0
                Layout.alignment: Qt.AlignVCenter
                Layout.leftMargin: 6
                text: dock.activeThreadModel
                color: Theme.textMuted
                font.family: Theme.fontIcon
                font.pixelSize: 10
                elide: Text.ElideRight
                Layout.maximumWidth: 160
            }

            Item { Layout.fillWidth: true }

            // Whisper key hint
            Text {
                visible: !dock.streaming && dock.voiceState !== "recording" && dock.voiceState !== "transcribing"
                Layout.alignment: Qt.AlignVCenter
                Layout.rightMargin: 6
                text: "/ commands · ^N new · ↑ bar"
                color: Theme.textDim
                font.family: Theme.fontUI
                font.pixelSize: 10
            }

            // Send / Stop button
            Rectangle {
                id: actionBtn
                readonly property bool showStop: dock.streaming
                readonly property bool canSend: composerFrame.text.trim().length > 0

                Layout.alignment: Qt.AlignVCenter
                implicitWidth: actionLbl.implicitWidth + 16
                height: 24
                radius: 7
                color: actionBtn.showStop
                    ? (actionMouse.containsMouse ? Theme.dangerTintHover : Theme.dangerTint)
                    : (actionBtn.canSend
                        ? (actionMouse.containsMouse ? Theme.islandPillHover : Theme.islandPill)
                        : (actionMouse.containsMouse ? Theme.glassPillHover : "transparent"))

                Text {
                    id: actionLbl
                    anchors.centerIn: parent
                    text: actionBtn.showStop ? "Stop" : "Send"
                    color: actionBtn.showStop
                        ? Theme.red
                        : (actionBtn.canSend ? Theme.textPrimary : Theme.textMuted)
                    font.family: Theme.fontUI
                    font.pixelSize: 11
                    font.weight: Font.DemiBold
                }

                MouseArea {
                    id: actionMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        if (actionBtn.showStop) dock.stopClicked();
                        else dock.sendClicked();
                    }
                }
            }
        }
    }
}
