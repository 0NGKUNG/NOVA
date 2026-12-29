import QtQuick
import QtQuick.Layouts
import "../../../config"
import "../../../services"

// Bright, crisp notch-native UI for Screen Capture & Recording:
//   - Picking state (48px single-row flush bar inside NOVA's top notch)
//   - Preview state (68px rounded thumbnail + Saved & Copied + Annotate / Folder / Ask / × + 10s progress)
// Zero hardcoded hex colors, zero Process calls, zero bottom toolbar clutter.
Item {
    id: cap

    property bool showingPicker: false
    property bool showingPreview: false
    property real animSlowMo: 1.0

    readonly property bool isRecord: CaptureService.mode === "record"
    readonly property int pickerWidth: isRecord ? 656 : 566
    readonly property int pickerHeight: 48
    readonly property int previewWidth: 492
    readonly property int previewHeight: 68

    anchors.top: parent.top
    anchors.horizontalCenter: parent.horizontalCenter
    width: showingPreview ? previewWidth : pickerWidth
    height: showingPreview ? previewHeight : pickerHeight
    visible: showingPicker || showingPreview || opacity > 0.01
    opacity: (showingPicker || showingPreview) ? 1.0 : 0.0

    Behavior on opacity {
        NumberAnimation { duration: Math.round(140 * cap.animSlowMo); easing.type: Easing.OutCubic }
    }

    // ---- State 1: Crisp Single-Row Picking Bar ----
    Item {
        id: pickerBar
        anchors.fill: parent
        visible: cap.showingPicker
        enabled: cap.showingPicker

        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: 16
            anchors.rightMargin: 16
            spacing: 10

            // Mode switch: Shot | Record
            Rectangle {
                Layout.alignment: Qt.AlignVCenter
                height: 30
                implicitWidth: modeRow.implicitWidth + 6
                radius: Theme.radiusPill
                color: Theme.surfaceCard

                Row {
                    id: modeRow
                    anchors.centerIn: parent
                    spacing: 2

                    Rectangle {
                        readonly property bool active: !cap.isRecord
                        height: 24
                        implicitWidth: shotLbl.implicitWidth + 16
                        radius: Theme.radiusPill
                        color: active ? Theme.islandPillHover : (shotMa.containsMouse ? Theme.glassPillHover : "transparent")
                        Behavior on color { ColorAnimation { duration: 110 } }

                        Row {
                            id: shotLbl
                            anchors.centerIn: parent
                            spacing: 5
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: "󰄀"
                                color: parent.parent.active ? Theme.textPrimary : Theme.textSecondary
                                font.family: Theme.fontIcon
                                font.pixelSize: 12
                            }
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: "Shot"
                                color: parent.parent.active ? Theme.textPrimary : Theme.textSecondary
                                font.family: Theme.fontUI
                                font.pixelSize: 11
                                font.weight: parent.parent.active ? Font.DemiBold : Font.Medium
                            }
                        }

                        MouseArea {
                            id: shotMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: CaptureService.setMode("screenshot")
                        }
                    }

                    Rectangle {
                        readonly property bool active: cap.isRecord
                        height: 24
                        implicitWidth: recLbl.implicitWidth + 16
                        radius: Theme.radiusPill
                        color: active ? Theme.islandPillHover : (recMa.containsMouse ? Theme.glassPillHover : "transparent")
                        Behavior on color { ColorAnimation { duration: 110 } }

                        Row {
                            id: recLbl
                            anchors.centerIn: parent
                            spacing: 5
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: "󰕧"
                                color: parent.parent.active ? Theme.textPrimary : Theme.textSecondary
                                font.family: Theme.fontIcon
                                font.pixelSize: 12
                            }
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: "Record"
                                color: parent.parent.active ? Theme.textPrimary : Theme.textSecondary
                                font.family: Theme.fontUI
                                font.pixelSize: 11
                                font.weight: parent.parent.active ? Font.DemiBold : Font.Medium
                            }
                        }

                        MouseArea {
                            id: recMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: CaptureService.setMode("record")
                        }
                    }
                }
            }

            // Target selector: Region | Window | Screen
            Rectangle {
                Layout.alignment: Qt.AlignVCenter
                height: 30
                implicitWidth: tgtGroupRow.implicitWidth + 6
                radius: Theme.radiusLg
                color: Theme.surfaceCard

                Row {
                    id: tgtGroupRow
                    anchors.centerIn: parent
                    spacing: 2

                    Repeater {
                        model: [
                            { id: "region", icon: "󰩭", label: "Region" },
                            { id: "window", icon: "󱂬", label: "Window" },
                            { id: "screen", icon: "󰍹", label: "Screen" }
                        ]

                        delegate: Rectangle {
                            required property var modelData
                            readonly property bool active: CaptureService.target === modelData.id
                            height: 24
                            implicitWidth: tgtRow.implicitWidth + 14
                            radius: Theme.radiusMd
                            color: active ? Theme.islandPillHover : (tgtMa.containsMouse ? Theme.glassPillHover : "transparent")
                            Behavior on color { ColorAnimation { duration: 110 } }

                            Row {
                                id: tgtRow
                                anchors.centerIn: parent
                                spacing: 5
                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: modelData.icon
                                    color: parent.parent.active ? Theme.textPrimary : Theme.textSecondary
                                    font.family: Theme.fontIcon
                                    font.pixelSize: 12
                                }
                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: modelData.label
                                    color: parent.parent.active ? Theme.textPrimary : Theme.textSecondary
                                    font.family: Theme.fontUI
                                    font.pixelSize: 11
                                    font.weight: parent.parent.active ? Font.DemiBold : Font.Medium
                                }
                            }

                            MouseArea {
                                id: tgtMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: CaptureService.setTarget(modelData.id)
                            }
                        }
                    }
                }
            }

            // Record-only audio toggles
            Row {
                visible: cap.isRecord
                Layout.alignment: Qt.AlignVCenter
                spacing: 5

                Rectangle {
                    width: 30
                    height: 30
                    radius: 15
                    color: CaptureService.recordAudioOut
                        ? Theme.islandPillHover
                        : (sysAudMa.containsMouse ? Theme.islandPill : Theme.surfaceCard)
                    Behavior on color { ColorAnimation { duration: 110 } }
                    Text {
                        anchors.centerIn: parent
                        text: CaptureService.recordAudioOut ? "󰕾" : "󰖁"
                        color: CaptureService.recordAudioOut ? Theme.textPrimary : Theme.textSubtext0
                        font.family: Theme.fontIcon
                        font.pixelSize: 13
                    }
                    MouseArea {
                        id: sysAudMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: CaptureService.recordAudioOut = !CaptureService.recordAudioOut
                    }
                }

                Rectangle {
                    width: 30
                    height: 30
                    radius: 15
                    color: CaptureService.recordAudioMic
                        ? Theme.islandPillHover
                        : (micAudMa.containsMouse ? Theme.islandPill : Theme.surfaceCard)
                    Behavior on color { ColorAnimation { duration: 110 } }
                    Text {
                        anchors.centerIn: parent
                        text: CaptureService.recordAudioMic ? "󰍬" : "󰍭"
                        color: CaptureService.recordAudioMic ? Theme.textPrimary : Theme.textSubtext0
                        font.family: Theme.fontIcon
                        font.pixelSize: 13
                    }
                    MouseArea {
                        id: micAudMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: CaptureService.recordAudioMic = !CaptureService.recordAudioMic
                    }
                }
            }

            Item { Layout.fillWidth: true }

            // Inline hint when no recorder installed
            Text {
                visible: CaptureService.recordingNotice.length > 0
                Layout.alignment: Qt.AlignVCenter
                text: CaptureService.recordingNotice
                color: Theme.yellow
                font.family: Theme.fontUI
                font.pixelSize: 11
                maximumLineCount: 1
                elide: Text.ElideRight
            }

            // Primary CTA: crisp bright Capture or coral Record
            Rectangle {
                Layout.alignment: Qt.AlignVCenter
                height: 30
                implicitWidth: goLbl.implicitWidth + 22
                radius: Theme.radiusPill
                opacity: (cap.isRecord && !CaptureService.hasRecorder) ? 0.55 : (goMa.containsMouse ? 0.90 : 1.0)
                color: cap.isRecord ? Theme.red : Theme.textPrimary
                Behavior on opacity { NumberAnimation { duration: 100 } }

                Text {
                    id: goLbl
                    anchors.centerIn: parent
                    text: cap.isRecord ? "Record" : "Capture"
                    color: Theme.textOnAccent
                    font.family: Theme.fontUI
                    font.pixelSize: 11
                    font.weight: Font.DemiBold
                }

                MouseArea {
                    id: goMa
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: CaptureService.triggerCapture()
                }
            }

            // Close button
            Rectangle {
                Layout.alignment: Qt.AlignVCenter
                width: 28
                height: 28
                radius: 14
                color: closePickMa.containsMouse ? Theme.islandPillHover : Theme.surfaceCard
                Behavior on color { ColorAnimation { duration: 110 } }

                Text {
                    anchors.centerIn: parent
                    text: "×"
                    color: closePickMa.containsMouse ? Theme.textPrimary : Theme.textSecondary
                    font.family: Theme.fontUI
                    font.pixelSize: 15
                }

                MouseArea {
                    id: closePickMa
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: CaptureService.cancel()
                }
            }
        }
    }

    // ---- State 3: Bright After-Capture / Recording Preview Card ----
    Item {
        id: previewBar
        anchors.fill: parent
        visible: cap.showingPreview
        enabled: cap.showingPreview

        property real progress: 1.0

        function restartProgress() {
            progressAnim.stop();
            previewBar.progress = 1.0;
            if (cap.showingPreview && !CaptureService.previewHovered) {
                progressAnim.start();
            }
        }

        NumberAnimation {
            id: progressAnim
            target: previewBar
            property: "progress"
            from: 1.0
            to: 0.0
            duration: 10000
            easing.type: Easing.Linear
        }

        Connections {
            target: cap
            function onShowingPreviewChanged() {
                if (cap.showingPreview) previewBar.restartProgress();
                else progressAnim.stop();
            }
        }

        Connections {
            target: CaptureService
            function onPreviewSerialChanged() {
                if (cap.showingPreview) previewBar.restartProgress();
            }
            function onPreviewHoveredChanged() {
                if (!cap.showingPreview) return;
                if (CaptureService.previewHovered) {
                    progressAnim.stop();
                    previewBar.progress = 1.0;
                } else {
                    previewBar.restartProgress();
                }
            }
        }

        HoverHandler {
            onHoveredChanged: {
                if (cap.showingPreview) CaptureService.previewHovered = hovered;
                else CaptureService.previewHovered = false;
            }
        }

        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: 16
            anchors.rightMargin: 16
            anchors.bottomMargin: 2
            spacing: 12

            // Clickable thumbnail tile
            Rectangle {
                Layout.alignment: Qt.AlignVCenter
                width: 68
                height: 46
                radius: Theme.radiusMd
                color: Theme.surfaceCard
                border.width: 1
                border.color: Theme.hairline
                clip: true

                Image {
                    anchors.fill: parent
                    visible: CaptureService.previewKind === "image" && CaptureService.previewPath.length > 0
                    source: CaptureService.previewPath.length > 0
                        ? ("file://" + CaptureService.previewPath + "?v=" + CaptureService.previewSerial)
                        : ""
                    fillMode: Image.PreserveAspectCrop
                    cache: false
                    asynchronous: true
                }

                Text {
                    anchors.centerIn: parent
                    visible: CaptureService.previewKind !== "image"
                    text: "󰕧"
                    color: Theme.textPrimary
                    font.family: Theme.fontIcon
                    font.pixelSize: 18
                }

                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: CaptureService.openPreviewFile()
                }
            }

            // Title & meta
            ColumnLayout {
                Layout.fillWidth: true
                Layout.alignment: Qt.AlignVCenter
                spacing: 2

                Text {
                    Layout.fillWidth: true
                    text: CaptureService.previewTitle
                    color: Theme.textPrimary
                    font.family: Theme.fontUI
                    font.pixelSize: 13
                    font.weight: Font.DemiBold
                    elide: Text.ElideRight
                    maximumLineCount: 1
                }

                Text {
                    Layout.fillWidth: true
                    text: CaptureService.previewMeta
                    color: Theme.textSecondary
                    font.family: Theme.fontMono
                    font.pixelSize: 11
                    elide: Text.ElideRight
                    maximumLineCount: 1
                }
            }

            // Optional Annotate button (only when satty/swappy detected)
            Rectangle {
                visible: CaptureService.hasAnnotator && CaptureService.previewKind === "image"
                Layout.alignment: Qt.AlignVCenter
                height: 28
                implicitWidth: annLbl.implicitWidth + 16
                radius: Theme.radiusMd
                color: annMa.containsMouse ? Theme.islandPillHover : Theme.islandPill
                Behavior on color { ColorAnimation { duration: 110 } }

                Text {
                    id: annLbl
                    anchors.centerIn: parent
                    text: "Annotate"
                    color: Theme.textPrimary
                    font.family: Theme.fontUI
                    font.pixelSize: 11
                    font.weight: Font.Medium
                }
                MouseArea {
                    id: annMa
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: CaptureService.annotatePreview()
                }
            }

            // Folder button
            Rectangle {
                Layout.alignment: Qt.AlignVCenter
                height: 28
                implicitWidth: dirLbl.implicitWidth + 16
                radius: Theme.radiusMd
                color: dirMa.containsMouse ? Theme.islandPillHover : Theme.islandPill
                Behavior on color { ColorAnimation { duration: 110 } }

                Text {
                    id: dirLbl
                    anchors.centerIn: parent
                    text: "Folder"
                    color: Theme.textPrimary
                    font.family: Theme.fontUI
                    font.pixelSize: 11
                    font.weight: Font.Medium
                }
                MouseArea {
                    id: dirMa
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: CaptureService.openPreviewFolder()
                }
            }

            // Bright Ask button (attaches screenshot to NOVA Chat)
            Rectangle {
                visible: CaptureService.previewKind === "image"
                Layout.alignment: Qt.AlignVCenter
                height: 28
                implicitWidth: askLbl.implicitWidth + 18
                radius: Theme.radiusPill
                color: Theme.textPrimary
                opacity: askMa.containsMouse ? 0.88 : 1.0
                Behavior on opacity { NumberAnimation { duration: 100 } }

                Text {
                    id: askLbl
                    anchors.centerIn: parent
                    text: "Ask"
                    color: Theme.textOnAccent
                    font.family: Theme.fontUI
                    font.pixelSize: 11
                    font.weight: Font.DemiBold
                }
                MouseArea {
                    id: askMa
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: CaptureService.askNovaPreview()
                }
            }

            // Dismiss button
            Rectangle {
                Layout.alignment: Qt.AlignVCenter
                width: 26
                height: 26
                radius: 13
                color: dismissMa.containsMouse ? Theme.islandPillHover : Theme.surfaceCard
                Behavior on color { ColorAnimation { duration: 110 } }

                Text {
                    anchors.centerIn: parent
                    text: "×"
                    color: dismissMa.containsMouse ? Theme.textPrimary : Theme.textSecondary
                    font.family: Theme.fontUI
                    font.pixelSize: 14
                }
                MouseArea {
                    id: dismissMa
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: CaptureService.dismissPreview()
                }
            }
        }

        // Subtle 2px auto-dismiss progress bar along the bottom edge
        Rectangle {
            anchors.left: parent.left
            anchors.bottom: parent.bottom
            height: 2
            width: Math.max(0, parent.width * previewBar.progress)
            color: Theme.alpha(Theme.textPrimary, 0.35)
        }
    }
}
