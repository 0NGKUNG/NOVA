import QtQuick
import QtQuick.Layouts
import "../../../config"
import "../../../services"

// Minimal notch-native UI for Screen Capture & Recording:
//   - Picking state (46px single-row flush bar inside NOVA's top notch)
//   - Preview state (64px rounded thumbnail + Saved & Copied + Annotate / Folder / Ask / ×)
// Soft frosted-white hierarchy, zero hardcoded hex colors, zero Process calls.
Item {
    id: cap

    property bool showingPicker: false
    property bool showingPreview: false
    property real animSlowMo: 1.0

    readonly property bool isRecord: CaptureService.mode === "record"
    readonly property int pickerWidth: isRecord ? 632 : 548
    readonly property int pickerHeight: 46
    readonly property int previewWidth: 468
    readonly property int previewHeight: 64

    readonly property color softTrack: Theme.alpha(Theme.textPrimary, 0.06)
    readonly property color softActive: Theme.alpha(Theme.textPrimary, 0.16)
    readonly property color softActiveSubtle: Theme.alpha(Theme.textPrimary, 0.13)
    readonly property color softHover: Theme.alpha(Theme.textPrimary, 0.09)
    readonly property color softDivider: Theme.alpha(Theme.textPrimary, 0.08)
    readonly property color softBtn: Theme.alpha(Theme.textPrimary, 0.08)
    readonly property color softBtnHover: Theme.alpha(Theme.textPrimary, 0.15)
    readonly property color softCta: Theme.alpha(Theme.textPrimary, 0.82)
    readonly property color softCtaHover: Theme.alpha(Theme.textPrimary, 0.92)
    readonly property color softRecCta: Theme.alpha(Theme.red, 0.88)

    anchors.top: parent.top
    anchors.horizontalCenter: parent.horizontalCenter
    width: showingPreview ? previewWidth : pickerWidth
    height: showingPreview ? previewHeight : pickerHeight
    visible: showingPicker || showingPreview || opacity > 0.01
    opacity: (showingPicker || showingPreview) ? 1.0 : 0.0

    Behavior on opacity {
        NumberAnimation { duration: Math.round(140 * cap.animSlowMo); easing.type: Easing.OutCubic }
    }

    // ---- State 1: Compact Single-Row Picking Bar ----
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

            // Mode switch: Shot | Record (soft frosted glass, no harsh white block)
            Rectangle {
                Layout.alignment: Qt.AlignVCenter
                height: 28
                implicitWidth: modeRow.implicitWidth + 6
                radius: Theme.radiusPill
                color: cap.softTrack

                Row {
                    id: modeRow
                    anchors.centerIn: parent
                    spacing: 2

                    Rectangle {
                        readonly property bool active: !cap.isRecord
                        height: 22
                        implicitWidth: shotLbl.implicitWidth + 16
                        radius: Theme.radiusPill
                        color: active ? cap.softActive : (shotMa.containsMouse ? cap.softHover : "transparent")
                        Behavior on color { ColorAnimation { duration: 110 } }

                        Row {
                            id: shotLbl
                            anchors.centerIn: parent
                            spacing: 5
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: "󰄀"
                                color: parent.parent.active ? Theme.textSecondary : Theme.textSubtle
                                font.family: Theme.fontIcon
                                font.pixelSize: 12
                            }
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: "Shot"
                                color: parent.parent.active ? Theme.textSecondary : Theme.textSubtle
                                font.family: Theme.fontUI
                                font.pixelSize: 11
                                font.weight: parent.parent.active ? Font.DemiBold : Font.Normal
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
                        height: 22
                        implicitWidth: recLbl.implicitWidth + 16
                        radius: Theme.radiusPill
                        color: active ? cap.softActive : (recMa.containsMouse ? cap.softHover : "transparent")
                        Behavior on color { ColorAnimation { duration: 110 } }

                        Row {
                            id: recLbl
                            anchors.centerIn: parent
                            spacing: 5
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: "󰕧"
                                color: parent.parent.active ? Theme.textSecondary : Theme.textSubtle
                                font.family: Theme.fontIcon
                                font.pixelSize: 12
                            }
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: "Record"
                                color: parent.parent.active ? Theme.textSecondary : Theme.textSubtle
                                font.family: Theme.fontUI
                                font.pixelSize: 11
                                font.weight: parent.parent.active ? Font.DemiBold : Font.Normal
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

            Rectangle {
                Layout.alignment: Qt.AlignVCenter
                width: 1
                height: 14
                color: cap.softDivider
            }

            // Target selector: Region | Window | Screen
            Row {
                Layout.alignment: Qt.AlignVCenter
                spacing: 3

                Repeater {
                    model: [
                        { id: "region", icon: "󰩭", label: "Region" },
                        { id: "window", icon: "󱂬", label: "Window" },
                        { id: "screen", icon: "󰍹", label: "Screen" }
                    ]

                    delegate: Rectangle {
                        required property var modelData
                        readonly property bool active: CaptureService.target === modelData.id
                        height: 26
                        implicitWidth: tgtRow.implicitWidth + 14
                        radius: Theme.radiusMd
                        color: active ? cap.softActiveSubtle : (tgtMa.containsMouse ? cap.softHover : "transparent")
                        Behavior on color { ColorAnimation { duration: 110 } }

                        Row {
                            id: tgtRow
                            anchors.centerIn: parent
                            spacing: 5
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: modelData.icon
                                color: parent.parent.active ? Theme.textSecondary : Theme.textSubtle
                                font.family: Theme.fontIcon
                                font.pixelSize: 12
                            }
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: modelData.label
                                color: parent.parent.active ? Theme.textSecondary : Theme.textSubtle
                                font.family: Theme.fontUI
                                font.pixelSize: 11
                                font.weight: parent.parent.active ? Font.DemiBold : Font.Normal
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

            // Record-only audio toggles
            Rectangle {
                visible: cap.isRecord
                Layout.alignment: Qt.AlignVCenter
                width: 1
                height: 14
                color: cap.softDivider
            }

            Row {
                visible: cap.isRecord
                Layout.alignment: Qt.AlignVCenter
                spacing: 4

                Rectangle {
                    width: 26
                    height: 26
                    radius: 13
                    color: CaptureService.recordAudioOut
                        ? Theme.alpha(Theme.textPrimary, 0.14)
                        : (sysAudMa.containsMouse ? cap.softHover : "transparent")
                    Behavior on color { ColorAnimation { duration: 110 } }
                    Text {
                        anchors.centerIn: parent
                        text: CaptureService.recordAudioOut ? "󰕾" : "󰖁"
                        color: CaptureService.recordAudioOut ? Theme.textSecondary : Theme.textFaint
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
                    width: 26
                    height: 26
                    radius: 13
                    color: CaptureService.recordAudioMic
                        ? Theme.alpha(Theme.textPrimary, 0.14)
                        : (micAudMa.containsMouse ? cap.softHover : "transparent")
                    Behavior on color { ColorAnimation { duration: 110 } }
                    Text {
                        anchors.centerIn: parent
                        text: CaptureService.recordAudioMic ? "󰍬" : "󰍭"
                        color: CaptureService.recordAudioMic ? Theme.textSecondary : Theme.textFaint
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
                color: Theme.yellowSoft
                font.family: Theme.fontUI
                font.pixelSize: 11
                maximumLineCount: 1
                elide: Text.ElideRight
            }

            // Single clear primary CTA: soft off-white Capture or soft coral Record
            Rectangle {
                Layout.alignment: Qt.AlignVCenter
                height: 26
                implicitWidth: goLbl.implicitWidth + 20
                radius: Theme.radiusPill
                opacity: (cap.isRecord && !CaptureService.hasRecorder) ? 0.50 : 1.0
                color: cap.isRecord
                    ? (goMa.containsMouse ? Theme.red : cap.softRecCta)
                    : (goMa.containsMouse ? cap.softCtaHover : cap.softCta)
                Behavior on color { ColorAnimation { duration: 110 } }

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
                width: 24
                height: 24
                radius: 12
                color: closePickMa.containsMouse ? cap.softHover : "transparent"
                Behavior on color { ColorAnimation { duration: 110 } }

                Text {
                    anchors.centerIn: parent
                    text: "×"
                    color: closePickMa.containsMouse ? Theme.textSecondary : Theme.textFaint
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

    // ---- State 3: After-Capture / Recording Preview Card ----
    Item {
        id: previewBar
        anchors.fill: parent
        visible: cap.showingPreview
        enabled: cap.showingPreview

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
            spacing: 12

            // Thumbnail tile
            Rectangle {
                Layout.alignment: Qt.AlignVCenter
                width: 62
                height: 42
                radius: Theme.radiusMd
                color: cap.softTrack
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
                    color: Theme.textSubtle
                    font.family: Theme.fontIcon
                    font.pixelSize: 18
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
                    color: Theme.textSecondary
                    font.family: Theme.fontUI
                    font.pixelSize: 12
                    font.weight: Font.DemiBold
                    elide: Text.ElideRight
                    maximumLineCount: 1
                }

                Text {
                    Layout.fillWidth: true
                    text: CaptureService.previewMeta
                    color: Theme.textSubtle
                    font.family: Theme.fontMono
                    font.pixelSize: 10
                    elide: Text.ElideRight
                    maximumLineCount: 1
                }
            }

            // Optional Annotate button (only when satty/swappy detected)
            Rectangle {
                visible: CaptureService.hasAnnotator && CaptureService.previewKind === "image"
                Layout.alignment: Qt.AlignVCenter
                height: 24
                implicitWidth: annLbl.implicitWidth + 14
                radius: Theme.radiusMd
                color: annMa.containsMouse ? cap.softBtnHover : cap.softBtn
                Behavior on color { ColorAnimation { duration: 110 } }

                Text {
                    id: annLbl
                    anchors.centerIn: parent
                    text: "Annotate"
                    color: Theme.textBody
                    font.family: Theme.fontUI
                    font.pixelSize: 11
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
                height: 24
                implicitWidth: dirLbl.implicitWidth + 14
                radius: Theme.radiusMd
                color: dirMa.containsMouse ? cap.softBtnHover : cap.softBtn
                Behavior on color { ColorAnimation { duration: 110 } }

                Text {
                    id: dirLbl
                    anchors.centerIn: parent
                    text: "Folder"
                    color: Theme.textBody
                    font.family: Theme.fontUI
                    font.pixelSize: 11
                }
                MouseArea {
                    id: dirMa
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: CaptureService.openPreviewFolder()
                }
            }

            // Soft off-white Ask button (attaches screenshot to NOVA Chat)
            Rectangle {
                visible: CaptureService.previewKind === "image"
                Layout.alignment: Qt.AlignVCenter
                height: 24
                implicitWidth: askLbl.implicitWidth + 16
                radius: Theme.radiusPill
                color: askMa.containsMouse ? cap.softCtaHover : cap.softCta
                Behavior on color { ColorAnimation { duration: 110 } }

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
                width: 22
                height: 22
                radius: 11
                color: dismissMa.containsMouse ? cap.softHover : "transparent"
                Behavior on color { ColorAnimation { duration: 110 } }

                Text {
                    anchors.centerIn: parent
                    text: "×"
                    color: dismissMa.containsMouse ? Theme.textSecondary : Theme.textFaint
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
    }
}
