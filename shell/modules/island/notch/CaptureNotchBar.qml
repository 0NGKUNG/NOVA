import QtQuick
import QtQuick.Layouts
import "../../../config"
import "../../../services"

// Notch-native Screen Capture & Recording UI matching NOVA's rounded-square control style:
//   - Picking state (46px flush bar): [󰄀 | 󰕧] | [󰩭 | 󱂬 | 󰍹] | (audio in Record) | [Capture/● Rec] ×
//   - Preview state (66px card): thumbnail + Saved & Copied + [Annotate] [Folder] [Ask] × + inset 7s bar
// Strictly content-hugging width (zero dead space in Screenshot mode), zero hardcoded hex, zero Process calls.
Item {
    id: cap

    property bool showingPicker: false
    property bool showingPreview: false
    property real animSlowMo: 1.0

    readonly property bool isRecord: CaptureService.mode === "record"
    // Exact sum of pickerRow children + 28px horizontal padding so NovaIsland runs one uninterrupted 220ms curve
    readonly property int pickerWidth: Math.ceil(
        modeContainer.width + 21 + tgtContainer.width
        + (cap.isRecord ? audioInner.implicitWidth : 0)
        + 21
        + (cap.isRecord && CaptureService.recordingNotice.length > 0 ? noticeInner.implicitWidth : 0)
        + actionGroup.implicitWidth
        + 28
    )
    readonly property int pickerHeight: 46
    readonly property int previewWidth: 476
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
            spacing: 0

            // Section 1: Icon-only [ 󰄀 | 󰕧 ] (with sliding highlight pill)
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
                    border.width: 1
                    border.color: Theme.alpha(Theme.textPrimary, 0.08)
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
                        width: 28
                        radius: Theme.radiusSm
                        color: (!active && shotMa.containsMouse) ? Theme.glassPillHover : "transparent"
                        Behavior on color { ColorAnimation { duration: 110 } }

                        Text {
                            anchors.centerIn: parent
                            text: "󰄀"
                            color: shotBtn.active ? Theme.textPrimary : Theme.textSecondary
                            font.family: Theme.fontIcon
                            font.pixelSize: 13
                            Behavior on color { ColorAnimation { duration: 140 } }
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
                        width: 28
                        radius: Theme.radiusSm
                        color: (!active && recMa.containsMouse) ? Theme.glassPillHover : "transparent"
                        Behavior on color { ColorAnimation { duration: 110 } }

                        Text {
                            anchors.centerIn: parent
                            text: "󰕧"
                            color: recBtn.active ? Theme.textPrimary : Theme.textSecondary
                            font.family: Theme.fontIcon
                            font.pixelSize: 13
                            Behavior on color { ColorAnimation { duration: 140 } }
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

            // Static divider 1 (exact 21px: 10 + 1 + 10)
            Item { width: 10; height: 1 }
            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: 1
                height: 16
                color: Theme.alpha(Theme.textPrimary, 0.14)
            }
            Item { width: 10; height: 1 }

            // Section 2: Icon-only [ 󰩭 | 󱂬 | 󰍹 ] (with sliding highlight pill)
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
                    border.width: 1
                    border.color: Theme.alpha(Theme.textPrimary, 0.08)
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
                            { id: "region", icon: "󰩭" },
                            { id: "window", icon: "󱂬" },
                            { id: "screen", icon: "󰍹" }
                        ]

                        delegate: Rectangle {
                            id: tgtBtn
                            required property var modelData
                            readonly property bool active: CaptureService.target === tgtBtn.modelData.id
                            height: 24
                            width: 28
                            radius: Theme.radiusSm
                            color: (!active && tgtMa.containsMouse) ? Theme.glassPillHover : "transparent"
                            Behavior on color { ColorAnimation { duration: 110 } }

                            Text {
                                anchors.centerIn: parent
                                text: tgtBtn.modelData.icon
                                color: tgtBtn.active ? Theme.textPrimary : Theme.textSecondary
                                font.family: Theme.fontIcon
                                font.pixelSize: 13
                                Behavior on color { ColorAnimation { duration: 140 } }
                            }

                            MouseArea {
                                id: tgtMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: CaptureService.setTarget(tgtBtn.modelData.id)
                            }
                        }
                    }
                }
            }

            // Collapsible Audio Section (ALWAYS visible: true so Row never drops spacing on last frame)
            Item {
                id: audioSection
                anchors.verticalCenter: parent.verticalCenter
                height: 30
                width: cap.isRecord ? audioInner.implicitWidth : 0
                opacity: cap.isRecord ? 1.0 : 0.0
                visible: true
                clip: true

                Behavior on width {
                    enabled: cap.showingPicker
                    NumberAnimation {
                        duration: Math.round(220 * cap.animSlowMo)
                        easing.type: Easing.BezierSpline
                        easing.bezierCurve: [0.18, 0.96, 0.24, 1.0, 1.0, 1.0]
                    }
                }
                Behavior on opacity {
                    enabled: cap.showingPicker
                    NumberAnimation {
                        duration: Math.round(160 * cap.animSlowMo)
                        easing.type: Easing.OutCubic
                    }
                }

                Row {
                    id: audioInner
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.left: parent.left
                    spacing: 0

                    Item { width: 10; height: 1 }
                    Rectangle {
                        anchors.verticalCenter: parent.verticalCenter
                        width: 1
                        height: 16
                        color: Theme.alpha(Theme.textPrimary, 0.14)
                    }
                    Item { width: 10; height: 1 }

                    Rectangle {
                        anchors.verticalCenter: parent.verticalCenter
                        width: 64
                        height: 30
                        radius: Theme.radiusMd
                        color: Theme.surfaceCard

                        Row {
                            anchors.centerIn: parent
                            spacing: 2

                            Rectangle {
                                width: 28
                                height: 24
                                radius: Theme.radiusSm
                                color: CaptureService.recordAudioOut
                                    ? Theme.islandPillHover
                                    : (sysAudMa.containsMouse ? Theme.glassPillHover : "transparent")
                                border.width: CaptureService.recordAudioOut ? 1 : 0
                                border.color: Theme.alpha(Theme.textPrimary, 0.08)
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
                                height: 24
                                radius: Theme.radiusSm
                                color: CaptureService.recordAudioMic
                                    ? Theme.islandPillHover
                                    : (micAudMa.containsMouse ? Theme.glassPillHover : "transparent")
                                border.width: CaptureService.recordAudioMic ? 1 : 0
                                border.color: Theme.alpha(Theme.textPrimary, 0.08)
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
            }

            // Static divider 2 (exact 21px: 10 + 1 + 10)
            Item { width: 10; height: 1 }
            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: 1
                height: 16
                color: Theme.alpha(Theme.textPrimary, 0.14)
            }
            Item { width: 10; height: 1 }

            // Optional recorder-missing hint (collapsible, always visible to prevent Row snap)
            Item {
                id: noticeSection
                anchors.verticalCenter: parent.verticalCenter
                height: 30
                width: (cap.isRecord && CaptureService.recordingNotice.length > 0) ? noticeInner.implicitWidth : 0
                opacity: (cap.isRecord && CaptureService.recordingNotice.length > 0) ? 1.0 : 0.0
                visible: true
                clip: true

                Behavior on width {
                    enabled: cap.showingPicker
                    NumberAnimation {
                        duration: Math.round(220 * cap.animSlowMo)
                        easing.type: Easing.BezierSpline
                        easing.bezierCurve: [0.18, 0.96, 0.24, 1.0, 1.0, 1.0]
                    }
                }
                Behavior on opacity {
                    enabled: cap.showingPicker
                    NumberAnimation {
                        duration: Math.round(160 * cap.animSlowMo)
                        easing.type: Easing.OutCubic
                    }
                }

                Row {
                    id: noticeInner
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.left: parent.left
                    spacing: 0

                    Text {
                        id: noticeTxt
                        anchors.verticalCenter: parent.verticalCenter
                        text: CaptureService.recordingNotice
                        color: Theme.yellow
                        font.family: Theme.fontUI
                        font.pixelSize: 11
                    }
                    Item { width: 10; height: 1 }
                }
            }

            // Section 4: Constant-width primary CTA (74px) + minimal close ×
            Row {
                id: actionGroup
                anchors.verticalCenter: parent.verticalCenter
                spacing: 6

                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    height: 30
                    width: 74
                    radius: Theme.radiusMd
                    opacity: (cap.isRecord && !CaptureService.hasRecorder) ? 0.55 : 1.0
                    scale: goMa.pressed ? 0.96 : 1.0
                    color: cap.isRecord
                        ? (goMa.containsMouse ? Theme.dangerTintHover : Theme.dangerTint)
                        : (goMa.containsMouse ? Theme.textPrimary : Theme.alpha(Theme.textPrimary, 0.90))
                    border.width: cap.isRecord ? 1 : 0
                    border.color: Theme.alpha(Theme.red, 0.42)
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
                            text: cap.isRecord ? "Rec" : "Capture"
                            color: cap.isRecord ? Theme.red : Theme.textOnAccent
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
                    width: 26
                    height: 26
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
            spacing: 10

            // Clickable thumbnail tile with subtle hover zoom
            Rectangle {
                Layout.alignment: Qt.AlignVCenter
                Layout.preferredWidth: 64
                Layout.preferredHeight: 42
                radius: Theme.radiusSm
                color: Theme.surfaceCard
                border.width: 1
                border.color: Theme.alpha(Theme.textPrimary, 0.14)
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
                    scale: thumbMa.containsMouse ? 1.04 : 1.0
                    Behavior on scale { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }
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
                    id: thumbMa
                    anchors.fill: parent
                    hoverEnabled: true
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

            // Edit (Annotate) button
            Rectangle {
                visible: CaptureService.previewKind === "image"
                Layout.alignment: Qt.AlignVCenter
                Layout.preferredHeight: 28
                Layout.preferredWidth: annRow.implicitWidth + 16
                radius: Theme.radiusSm
                color: annMa.containsMouse ? Theme.islandPill : Theme.surfaceCard
                border.width: 1
                border.color: Theme.hairline
                scale: annMa.pressed ? 0.96 : 1.0
                Behavior on color { ColorAnimation { duration: 110 } }
                Behavior on scale { NumberAnimation { duration: 80; easing.type: Easing.OutQuad } }

                Row {
                    id: annRow
                    anchors.centerIn: parent
                    spacing: 5
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "󰏫"
                        color: Theme.textSecondary
                        font.family: Theme.fontIcon
                        font.pixelSize: 11
                    }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "Edit"
                        color: Theme.textPrimary
                        font.family: Theme.fontUI
                        font.pixelSize: 11
                        font.weight: Font.Medium
                    }
                }
                MouseArea {
                    id: annMa
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: CaptureService.annotatePreview()
                }
            }

            // Icon-only Folder button
            Rectangle {
                Layout.alignment: Qt.AlignVCenter
                Layout.preferredWidth: 28
                Layout.preferredHeight: 28
                radius: Theme.radiusSm
                color: dirMa.containsMouse ? Theme.islandPill : Theme.surfaceCard
                border.width: 1
                border.color: Theme.hairline
                scale: dirMa.pressed ? 0.96 : 1.0
                Behavior on color { ColorAnimation { duration: 110 } }
                Behavior on scale { NumberAnimation { duration: 80; easing.type: Easing.OutQuad } }

                Text {
                    anchors.centerIn: parent
                    text: "󰉋"
                    color: dirMa.containsMouse ? Theme.textPrimary : Theme.textSecondary
                    font.family: Theme.fontIcon
                    font.pixelSize: 13
                }
                MouseArea {
                    id: dirMa
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: CaptureService.openPreviewFolder()
                }
            }

            // Primary soft-white Ask button
            Rectangle {
                visible: CaptureService.previewKind === "image"
                Layout.alignment: Qt.AlignVCenter
                Layout.preferredHeight: 28
                Layout.preferredWidth: askRow.implicitWidth + 18
                radius: Theme.radiusSm
                color: askMa.containsMouse ? Theme.textPrimary : Theme.alpha(Theme.textPrimary, 0.90)
                scale: askMa.pressed ? 0.96 : 1.0
                Behavior on color { ColorAnimation { duration: 110 } }
                Behavior on scale { NumberAnimation { duration: 80; easing.type: Easing.OutQuad } }

                Row {
                    id: askRow
                    anchors.centerIn: parent
                    spacing: 5
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "󰭹"
                        color: Theme.textOnAccent
                        font.family: Theme.fontIcon
                        font.pixelSize: 11
                    }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "Ask"
                        color: Theme.textOnAccent
                        font.family: Theme.fontUI
                        font.pixelSize: 11
                        font.weight: Font.DemiBold
                    }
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
                Layout.preferredWidth: 26
                Layout.preferredHeight: 26
                radius: Theme.radiusSm
                color: dismissMa.containsMouse ? Theme.glassPillHover : "transparent"
                Behavior on color { ColorAnimation { duration: 110 } }

                Text {
                    anchors.centerIn: parent
                    text: "×"
                    color: dismissMa.containsMouse ? Theme.textPrimary : Theme.textSecondary
                    font.family: Theme.fontUI
                    font.pixelSize: 15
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
