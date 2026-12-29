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
    // Deterministic final target width so NovaIsland runs one uninterrupted 220ms bezier curve
    readonly property int pickerWidth: Math.ceil(
        modeContainer.width + tgtContainer.width + actionGroup.implicitWidth
        + 2 // two 1px dividers (div1 + div2)
        + (cap.isRecord ? (audioInner.implicitWidth + 50) : 40)
        + (cap.isRecord && CaptureService.recordingNotice.length > 0 ? (noticeTxt.implicitWidth + 10) : 0)
        + 28
    )
    readonly property int pickerHeight: 46
    readonly property int previewWidth: 468
    readonly property int previewHeight: 66

    anchors.top: parent.top
    anchors.horizontalCenter: parent.horizontalCenter
    width: parent.width
    height: parent.height
    clip: true
    visible: showingPicker || showingPreview || pickerBar.opacity > 0.01 || previewBar.opacity > 0.01

    // ---- State 1: Content-Hugging Rounded-Square Picking Bar ----
    Item {
        id: pickerBar
        anchors.fill: parent
        opacity: 0.0
        scale: 0.94
        transformOrigin: Item.Top
        visible: opacity > 0.01
        enabled: cap.showingPicker

        ParallelAnimation {
            id: pickerEnterAnim
            SequentialAnimation {
                PauseAnimation { duration: Math.round(15 * cap.animSlowMo) }
                NumberAnimation {
                    target: pickerBar
                    property: "opacity"
                    to: 1.0
                    duration: Math.round(180 * cap.animSlowMo)
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: [0.38, 0.0, 0.22, 1.0, 1.0, 1.0]
                }
            }
            NumberAnimation {
                target: pickerBar
                property: "scale"
                to: 1.0
                duration: Math.round(200 * cap.animSlowMo)
                easing.type: Easing.BezierSpline
                easing.bezierCurve: [0.18, 0.96, 0.24, 1.0, 1.0, 1.0]
            }
        }
        ParallelAnimation {
            id: pickerExitAnim
            NumberAnimation {
                target: pickerBar
                property: "opacity"
                to: 0.0
                duration: Math.round(90 * cap.animSlowMo)
                easing.type: Easing.OutQuad
            }
            NumberAnimation {
                target: pickerBar
                property: "scale"
                to: 0.94
                duration: Math.round(120 * cap.animSlowMo)
                easing.type: Easing.OutQuad
            }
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
            pickerBar.scale = cap.showingPicker ? 1.0 : 0.94;
        }

        Row {
            id: pickerRow
            anchors.centerIn: parent
            spacing: 10

            // Section 1: [ Screenshot | Record ] (matches middle frosted-glass style with sliding pill)
            Rectangle {
                id: modeContainer
                anchors.verticalCenter: parent.verticalCenter
                height: 30
                width: modeRow.implicitWidth + 6
                radius: Theme.radiusMd
                color: Theme.surfaceCard

                readonly property Item activeBtn: cap.isRecord ? recBtn : shotBtn
                readonly property bool sliderReady: cap.showingPicker && modeContainer.activeBtn.width > 0

                Rectangle {
                    id: modeSlider
                    z: 0
                    y: 3
                    height: 24
                    radius: Theme.radiusSm
                    color: Theme.islandPillHover
                    x: 3 + modeContainer.activeBtn.x
                    width: modeContainer.activeBtn.width
                    visible: width > 0

                    Behavior on x {
                        enabled: modeContainer.sliderReady
                        NumberAnimation {
                            duration: 190
                            easing.type: Easing.BezierSpline
                            easing.bezierCurve: [0.22, 1.0, 0.36, 1.0, 1.0, 1.0]
                        }
                    }
                    Behavior on width {
                        enabled: modeContainer.sliderReady
                        NumberAnimation {
                            duration: 190
                            easing.type: Easing.BezierSpline
                            easing.bezierCurve: [0.22, 1.0, 0.36, 1.0, 1.0, 1.0]
                        }
                    }
                }

                Row {
                    id: modeRow
                    z: 1
                    anchors.centerIn: parent
                    spacing: 2

                    Rectangle {
                        id: shotBtn
                        readonly property bool active: !cap.isRecord
                        height: 24
                        width: shotLbl.implicitWidth + 16
                        radius: Theme.radiusSm
                        color: (!active && shotMa.containsMouse) ? Theme.glassPillHover : "transparent"
                        Behavior on color { ColorAnimation { duration: 110 } }

                        Row {
                            id: shotLbl
                            anchors.centerIn: parent
                            spacing: 5
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: "󰄀"
                                color: shotBtn.active ? Theme.textPrimary : Theme.textSecondary
                                font.family: Theme.fontIcon
                                font.pixelSize: 12
                                Behavior on color { ColorAnimation { duration: 140 } }
                            }
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: "Screenshot"
                                color: shotBtn.active ? Theme.textPrimary : Theme.textSecondary
                                font.family: Theme.fontUI
                                font.pixelSize: 11
                                font.weight: shotBtn.active ? Font.DemiBold : Font.Medium
                                Behavior on color { ColorAnimation { duration: 140 } }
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
                        id: recBtn
                        readonly property bool active: cap.isRecord
                        height: 24
                        width: recLbl.implicitWidth + 16
                        radius: Theme.radiusSm
                        color: (!active && recMa.containsMouse) ? Theme.glassPillHover : "transparent"
                        Behavior on color { ColorAnimation { duration: 110 } }

                        Row {
                            id: recLbl
                            anchors.centerIn: parent
                            spacing: 5
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: "󰕧"
                                color: recBtn.active ? Theme.textPrimary : Theme.textSecondary
                                font.family: Theme.fontIcon
                                font.pixelSize: 12
                                Behavior on color { ColorAnimation { duration: 140 } }
                            }
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: "Record"
                                color: recBtn.active ? Theme.textPrimary : Theme.textSecondary
                                font.family: Theme.fontUI
                                font.pixelSize: 11
                                font.weight: recBtn.active ? Font.DemiBold : Font.Medium
                                Behavior on color { ColorAnimation { duration: 140 } }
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

            // Section 2: [ Region  Window  Screen ] (with sliding highlight pill)
            Rectangle {
                id: tgtContainer
                anchors.verticalCenter: parent.verticalCenter
                height: 30
                width: tgtGroupRow.implicitWidth + 6
                radius: Theme.radiusMd
                color: Theme.surfaceCard

                readonly property int activeTargetIdx: CaptureService.target === "window" ? 1 : (CaptureService.target === "screen" ? 2 : 0)
                readonly property Item activeTargetItem: tgtRepeater.count > activeTargetIdx ? tgtRepeater.itemAt(activeTargetIdx) : null
                readonly property bool sliderReady: cap.showingPicker && activeTargetItem !== null && tgtSlider.width > 0

                Rectangle {
                    id: tgtSlider
                    z: 0
                    y: 3
                    height: 24
                    radius: Theme.radiusSm
                    color: Theme.islandPillHover
                    x: 3 + (tgtContainer.activeTargetItem ? tgtContainer.activeTargetItem.x : 0)
                    width: tgtContainer.activeTargetItem ? tgtContainer.activeTargetItem.width : 0
                    visible: width > 0

                    Behavior on x {
                        enabled: tgtContainer.sliderReady
                        NumberAnimation {
                            duration: 190
                            easing.type: Easing.BezierSpline
                            easing.bezierCurve: [0.22, 1.0, 0.36, 1.0, 1.0, 1.0]
                        }
                    }
                    Behavior on width {
                        enabled: tgtContainer.sliderReady
                        NumberAnimation {
                            duration: 190
                            easing.type: Easing.BezierSpline
                            easing.bezierCurve: [0.22, 1.0, 0.36, 1.0, 1.0, 1.0]
                        }
                    }
                }

                Row {
                    id: tgtGroupRow
                    z: 1
                    anchors.centerIn: parent
                    spacing: 2

                    Repeater {
                        id: tgtRepeater
                        model: [
                            { id: "region", icon: "󰩭", label: "Region" },
                            { id: "window", icon: "󱂬", label: "Window" },
                            { id: "screen", icon: "󰍹", label: "Screen" }
                        ]

                        delegate: Rectangle {
                            id: tgtBtn
                            required property var modelData
                            readonly property bool active: CaptureService.target === modelData.id
                            height: 24
                            width: tgtRow.implicitWidth + 14
                            radius: Theme.radiusSm
                            color: (!active && tgtMa.containsMouse) ? Theme.glassPillHover : "transparent"
                            Behavior on color { ColorAnimation { duration: 110 } }

                            Row {
                                id: tgtRow
                                anchors.centerIn: parent
                                spacing: 5
                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: modelData.icon
                                    color: tgtBtn.active ? Theme.textPrimary : Theme.textSecondary
                                    font.family: Theme.fontIcon
                                    font.pixelSize: 12
                                    Behavior on color { ColorAnimation { duration: 140 } }
                                }
                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: modelData.label
                                    color: tgtBtn.active ? Theme.textPrimary : Theme.textSecondary
                                    font.family: Theme.fontUI
                                    font.pixelSize: 11
                                    font.weight: tgtBtn.active ? Font.DemiBold : Font.Medium
                                    Behavior on color { ColorAnimation { duration: 140 } }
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

            // Collapsible Audio Section (smoothly expands in Record mode; 0px in Screenshot mode)
            Item {
                id: audioSection
                anchors.verticalCenter: parent.verticalCenter
                height: 30
                width: cap.isRecord ? audioInner.implicitWidth : 0
                opacity: cap.isRecord ? 1.0 : 0.0
                visible: width > 1
                clip: true

                Behavior on width {
                    NumberAnimation {
                        duration: Math.round((cap.isRecord ? 220 : 200) * cap.animSlowMo)
                        easing.type: Easing.BezierSpline
                        easing.bezierCurve: cap.isRecord
                            ? [0.18, 0.96, 0.24, 1.0, 1.0, 1.0]
                            : [0.30, 0.82, 0.26, 1.0, 1.0, 1.0]
                    }
                }
                Behavior on opacity {
                    NumberAnimation { duration: Math.round(160 * cap.animSlowMo); easing.type: Easing.OutCubic }
                }

                Row {
                    id: audioInner
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.left: parent.left
                    spacing: 10

                    Rectangle {
                        anchors.verticalCenter: parent.verticalCenter
                        width: 1
                        height: 16
                        color: Theme.alpha(Theme.textPrimary, 0.14)
                    }

                    Row {
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 4

                        Rectangle {
                            width: 28
                            height: 28
                            radius: Theme.radiusSm
                            color: CaptureService.recordAudioOut
                                ? Theme.islandPillHover
                                : (sysAudMa.containsMouse ? Theme.islandPill : Theme.surfaceCard)
                            scale: sysAudMa.pressed ? 0.94 : 1.0
                            Behavior on color { ColorAnimation { duration: 110 } }
                            Behavior on scale { NumberAnimation { duration: 80; easing.type: Easing.OutQuad } }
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
                            scale: micAudMa.pressed ? 0.94 : 1.0
                            Behavior on color { ColorAnimation { duration: 110 } }
                            Behavior on scale { NumberAnimation { duration: 80; easing.type: Easing.OutQuad } }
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
                id: noticeTxt
                visible: cap.isRecord && CaptureService.recordingNotice.length > 0
                anchors.verticalCenter: parent.verticalCenter
                text: CaptureService.recordingNotice
                color: Theme.yellow
                font.family: Theme.fontUI
                font.pixelSize: 11
            }

            // Section 4: Primary rounded-square CTA + minimal close ×
            Row {
                id: actionGroup
                anchors.verticalCenter: parent.verticalCenter
                spacing: 6

                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    height: 30
                    width: goRow.implicitWidth + 20
                    radius: Theme.radiusSm
                    opacity: (cap.isRecord && !CaptureService.hasRecorder) ? 0.55 : 1.0
                    scale: goMa.pressed ? 0.96 : 1.0
                    color: cap.isRecord
                        ? (goMa.containsMouse ? Theme.dangerTintHover : Theme.dangerTint)
                        : (goMa.containsMouse ? Theme.surfacePanelHover : Theme.islandPillHover)
                    border.width: 1
                    border.color: cap.isRecord
                        ? Theme.alpha(Theme.red, 0.35)
                        : Theme.alpha(Theme.textPrimary, 0.16)
                    Behavior on color { ColorAnimation { duration: 110 } }
                    Behavior on border.color { ColorAnimation { duration: 110 } }
                    Behavior on opacity { NumberAnimation { duration: 100 } }
                    Behavior on scale { NumberAnimation { duration: 80; easing.type: Easing.OutQuad } }

                    Row {
                        id: goRow
                        anchors.centerIn: parent
                        spacing: 6

                        Rectangle {
                            visible: cap.isRecord
                            anchors.verticalCenter: parent.verticalCenter
                            width: 6
                            height: 6
                            radius: 3
                            color: Theme.red
                        }

                        Text {
                            id: goLbl
                            anchors.verticalCenter: parent.verticalCenter
                            text: cap.isRecord ? "Record" : "Capture"
                            color: cap.isRecord ? Theme.red : Theme.textPrimary
                            font.family: Theme.fontUI
                            font.pixelSize: 11
                            font.weight: Font.DemiBold
                            Behavior on color { ColorAnimation { duration: 110 } }
                        }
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
        scale: 0.94
        transformOrigin: Item.Top
        visible: opacity > 0.01
        enabled: cap.showingPreview

        property real progress: 1.0

        ParallelAnimation {
            id: previewEnterAnim
            SequentialAnimation {
                PauseAnimation { duration: Math.round(15 * cap.animSlowMo) }
                NumberAnimation {
                    target: previewBar
                    property: "opacity"
                    to: 1.0
                    duration: Math.round(180 * cap.animSlowMo)
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: [0.38, 0.0, 0.22, 1.0, 1.0, 1.0]
                }
            }
            NumberAnimation {
                target: previewBar
                property: "scale"
                to: 1.0
                duration: Math.round(200 * cap.animSlowMo)
                easing.type: Easing.BezierSpline
                easing.bezierCurve: [0.18, 0.96, 0.24, 1.0, 1.0, 1.0]
            }
        }
        ParallelAnimation {
            id: previewExitAnim
            NumberAnimation {
                target: previewBar
                property: "opacity"
                to: 0.0
                duration: Math.round(90 * cap.animSlowMo)
                easing.type: Easing.OutQuad
            }
            NumberAnimation {
                target: previewBar
                property: "scale"
                to: 0.94
                duration: Math.round(120 * cap.animSlowMo)
                easing.type: Easing.OutQuad
            }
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
            previewBar.scale = cap.showingPreview ? 1.0 : 0.94;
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

            // Built-in NOVA Annotate button (always ready for images — zero external package required)
            Rectangle {
                visible: CaptureService.previewKind === "image"
                Layout.alignment: Qt.AlignVCenter
                height: 26
                implicitWidth: annLbl.implicitWidth + 14
                radius: Theme.radiusSm
                color: annMa.containsMouse ? Theme.islandPillHover : Theme.islandPill
                scale: annMa.pressed ? 0.96 : 1.0
                Behavior on color { ColorAnimation { duration: 110 } }
                Behavior on scale { NumberAnimation { duration: 80; easing.type: Easing.OutQuad } }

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

            // Frosted-glass Ask button (matches other buttons)
            Rectangle {
                visible: CaptureService.previewKind === "image"
                Layout.alignment: Qt.AlignVCenter
                height: 26
                implicitWidth: askLbl.implicitWidth + 16
                radius: Theme.radiusSm
                color: askMa.containsMouse ? Theme.surfacePanelHover : Theme.islandPillHover
                Behavior on color { ColorAnimation { duration: 110 } }

                Text {
                    id: askLbl
                    anchors.centerIn: parent
                    text: "Ask"
                    color: Theme.textPrimary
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
