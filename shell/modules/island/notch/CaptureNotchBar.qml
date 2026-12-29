import QtQuick
import QtQuick.Layouts
import "../../../config"
import "../../../services"

// Notch-native Screen Capture & Recording UI matching NOVA's rounded-square control style:
//   - Picking state (46px flush bar): [Screenshot | Record] | [Region Window Screen] | (audio in Record) | [Capture] ×
//   - Preview state (66px card): thumbnail + Saved & Copied + [Annotate] [Folder] [Ask] × + inset 7s bar
// Strictly content-hugging width (zero dead space in Screenshot mode), zero hardcoded hex, zero Process calls.
Item {
    id: cap

    property bool showingPicker: false
    property bool showingPreview: false
    property real animSlowMo: 1.0

    readonly property bool isRecord: CaptureService.mode === "record"
    readonly property int pickerWidth: Math.ceil(pickerRow.implicitWidth + 28)
    readonly property int pickerHeight: 46
    readonly property int previewWidth: 468
    readonly property int previewHeight: 66

    anchors.top: parent.top
    anchors.horizontalCenter: parent.horizontalCenter
    width: showingPreview ? previewWidth : pickerWidth
    height: showingPreview ? previewHeight : pickerHeight
    visible: showingPicker || showingPreview || pickerBar.opacity > 0.01 || previewBar.opacity > 0.01

    // ---- State 1: Content-Hugging Rounded-Square Picking Bar ----
    Item {
        id: pickerBar
        anchors.fill: parent
        opacity: 0.0
        visible: opacity > 0.01
        enabled: cap.showingPicker

        SequentialAnimation {
            id: pickerEnterAnim
            PauseAnimation { duration: Math.round(30 * cap.animSlowMo) }
            NumberAnimation {
                target: pickerBar
                property: "opacity"
                to: 1.0
                duration: Math.round(195 * cap.animSlowMo)
                easing.type: Easing.BezierSpline
                easing.bezierCurve: [0.38, 0.0, 0.22, 1.0, 1.0, 1.0]
            }
        }
        NumberAnimation {
            id: pickerExitAnim
            target: pickerBar
            property: "opacity"
            to: 0.0
            duration: Math.round(80 * cap.animSlowMo)
            easing.type: Easing.OutQuad
        }

        Connections {
            target: cap
            function onShowingPickerChanged() {
                pickerEnterAnim.stop();
                pickerExitAnim.stop();
                if (cap.showingPicker) pickerEnterAnim.start();
                else pickerExitAnim.start();
            }
        }

        Component.onCompleted: {
            pickerBar.opacity = cap.showingPicker ? 1.0 : 0.0;
        }

        Row {
            id: pickerRow
            anchors.centerIn: parent
            spacing: 10

            // Section 1: [ Screenshot | Record ]
            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                height: 30
                width: modeRow.implicitWidth + 6
                radius: Theme.radiusMd
                color: Theme.surfaceCard

                Row {
                    id: modeRow
                    anchors.centerIn: parent
                    spacing: 2

                    Rectangle {
                        readonly property bool active: !cap.isRecord
                        height: 24
                        width: shotLbl.implicitWidth + 16
                        radius: Theme.radiusSm
                        color: active ? Theme.textPrimary : (shotMa.containsMouse ? Theme.glassPillHover : "transparent")
                        Behavior on color { ColorAnimation { duration: 110 } }

                        Row {
                            id: shotLbl
                            anchors.centerIn: parent
                            spacing: 5
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: "󰄀"
                                color: parent.parent.active ? Theme.textOnAccent : Theme.textSecondary
                                font.family: Theme.fontIcon
                                font.pixelSize: 12
                            }
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: "Screenshot"
                                color: parent.parent.active ? Theme.textOnAccent : Theme.textSecondary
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
                        width: recLbl.implicitWidth + 16
                        radius: Theme.radiusSm
                        color: active ? Theme.textPrimary : (recMa.containsMouse ? Theme.glassPillHover : "transparent")
                        Behavior on color { ColorAnimation { duration: 110 } }

                        Row {
                            id: recLbl
                            anchors.centerIn: parent
                            spacing: 5
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: "󰕧"
                                color: parent.parent.active ? Theme.textOnAccent : Theme.textSecondary
                                font.family: Theme.fontIcon
                                font.pixelSize: 12
                            }
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: "Record"
                                color: parent.parent.active ? Theme.textOnAccent : Theme.textSecondary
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

            // Divider |
            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: 1
                height: 16
                color: Theme.alpha(Theme.textPrimary, 0.14)
            }

            // Section 2: [ Region  Window  Screen ]
            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                height: 30
                width: tgtGroupRow.implicitWidth + 6
                radius: Theme.radiusMd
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
                            width: tgtRow.implicitWidth + 14
                            radius: Theme.radiusSm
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

            // Divider | (Record mode only)
            Rectangle {
                visible: cap.isRecord
                anchors.verticalCenter: parent.verticalCenter
                width: 1
                height: 16
                color: Theme.alpha(Theme.textPrimary, 0.14)
            }

            // Section 3: Audio toggles (Record mode only — zero space taken in Screenshot mode)
            Row {
                visible: cap.isRecord
                anchors.verticalCenter: parent.verticalCenter
                spacing: 4

                Rectangle {
                    width: 28
                    height: 28
                    radius: Theme.radiusSm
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
                    width: 28
                    height: 28
                    radius: Theme.radiusSm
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

            // Divider |
            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: 1
                height: 16
                color: Theme.alpha(Theme.textPrimary, 0.14)
            }

            // Optional recorder-missing hint (Record mode only)
            Text {
                visible: cap.isRecord && CaptureService.recordingNotice.length > 0
                anchors.verticalCenter: parent.verticalCenter
                text: CaptureService.recordingNotice
                color: Theme.yellow
                font.family: Theme.fontUI
                font.pixelSize: 11
            }

            // Section 4: Primary rounded-square CTA + minimal close ×
            Row {
                anchors.verticalCenter: parent.verticalCenter
                spacing: 6

                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    height: 30
                    width: goLbl.implicitWidth + 20
                    radius: Theme.radiusSm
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

                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    width: 24
                    height: 24
                    radius: Theme.radiusSm
                    color: closePickMa.containsMouse ? Theme.glassPillHover : "transparent"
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
    }

    // ---- State 3: Bright After-Capture / Recording Preview Card ----
    Item {
        id: previewBar
        anchors.fill: parent
        opacity: 0.0
        visible: opacity > 0.01
        enabled: cap.showingPreview

        property real progress: 1.0

        SequentialAnimation {
            id: previewEnterAnim
            PauseAnimation { duration: Math.round(30 * cap.animSlowMo) }
            NumberAnimation {
                target: previewBar
                property: "opacity"
                to: 1.0
                duration: Math.round(195 * cap.animSlowMo)
                easing.type: Easing.BezierSpline
                easing.bezierCurve: [0.38, 0.0, 0.22, 1.0, 1.0, 1.0]
            }
        }
        NumberAnimation {
            id: previewExitAnim
            target: previewBar
            property: "opacity"
            to: 0.0
            duration: Math.round(80 * cap.animSlowMo)
            easing.type: Easing.OutQuad
        }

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
            duration: 7000
            easing.type: Easing.Linear
        }

        Connections {
            target: cap
            function onShowingPreviewChanged() {
                previewEnterAnim.stop();
                previewExitAnim.stop();
                if (cap.showingPreview) {
                    previewEnterAnim.start();
                    previewBar.restartProgress();
                } else {
                    previewExitAnim.start();
                    progressAnim.stop();
                }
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

        Component.onCompleted: {
            previewBar.opacity = cap.showingPreview ? 1.0 : 0.0;
            if (cap.showingPreview) previewBar.restartProgress();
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
            anchors.bottomMargin: 6
            spacing: 12

            // Clickable thumbnail tile
            Rectangle {
                Layout.alignment: Qt.AlignVCenter
                width: 64
                height: 42
                radius: Theme.radiusSm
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
                height: 26
                implicitWidth: annLbl.implicitWidth + 14
                radius: Theme.radiusSm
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
                height: 26
                implicitWidth: dirLbl.implicitWidth + 14
                radius: Theme.radiusSm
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

            // Bright Ask button (rounded-square)
            Rectangle {
                visible: CaptureService.previewKind === "image"
                Layout.alignment: Qt.AlignVCenter
                height: 26
                implicitWidth: askLbl.implicitWidth + 16
                radius: Theme.radiusSm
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
                width: 24
                height: 24
                radius: Theme.radiusSm
                color: dismissMa.containsMouse ? Theme.glassPillHover : "transparent"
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

        // Inset rounded countdown track aligned strictly inside the flat bottom edge (> 18px curve radius)
        Rectangle {
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.leftMargin: 22
            anchors.rightMargin: 22
            anchors.bottom: parent.bottom
            anchors.bottomMargin: 5
            height: 2
            radius: 1
            color: Theme.alpha(Theme.textPrimary, 0.10)

            Rectangle {
                anchors.left: parent.left
                anchors.top: parent.top
                anchors.bottom: parent.bottom
                radius: 1
                width: Math.max(0, parent.width * previewBar.progress)
                color: Theme.alpha(Theme.textPrimary, 0.42)
            }
        }
    }
}
