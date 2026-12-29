import QtQuick
import "../../../config"
import "../../../services"

// State 1: Content-hugging rounded-square Screen Capture & Recording picker bar.
// Zero hardcoded hex, zero Process calls.
Item {
    id: pickerBar

    property bool showingPicker: false
    property real animSlowMo: 1.0

    readonly property bool isRecord: CaptureService.mode === "record"
    // Exact sum of pickerRow children + 20px horizontal padding so NovaIsland runs one uninterrupted 220ms curve
    readonly property int contentWidth: Math.ceil(
        modeContainer.width + 17 + tgtContainer.width
        + (pickerBar.isRecord ? audioInner.implicitWidth : 0)
        + 17
        + (pickerBar.isRecord && CaptureService.recordingNotice.length > 0 ? noticeInner.implicitWidth : 0)
        + actionGroup.implicitWidth
        + 20
    )

    anchors.fill: parent
    opacity: 0.0
    scale: 0.94
    transformOrigin: Item.Top
    visible: opacity > 0.01
    enabled: pickerBar.showingPicker

    ParallelAnimation {
        id: pickerEnterAnim
        SequentialAnimation {
            PauseAnimation { duration: Math.round(15 * pickerBar.animSlowMo) }
            NumberAnimation {
                target: pickerBar
                property: "opacity"
                to: 1.0
                duration: Math.round(180 * pickerBar.animSlowMo)
                easing.type: Easing.BezierSpline
                easing.bezierCurve: [0.38, 0.0, 0.22, 1.0, 1.0, 1.0]
            }
        }
        NumberAnimation {
            target: pickerBar
            property: "scale"
            to: 1.0
            duration: Math.round(200 * pickerBar.animSlowMo)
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
            duration: Math.round(90 * pickerBar.animSlowMo)
            easing.type: Easing.OutQuad
        }
        NumberAnimation {
            target: pickerBar
            property: "scale"
            to: 0.94
            duration: Math.round(120 * pickerBar.animSlowMo)
            easing.type: Easing.OutQuad
        }
    }

    Connections {
        target: pickerBar
        function onShowingPickerChanged() {
            pickerEnterAnim.stop();
            pickerExitAnim.stop();
            if (pickerBar.showingPicker) pickerEnterAnim.start();
            else pickerExitAnim.start();
        }
    }

    Component.onCompleted: {
        pickerBar.opacity = pickerBar.showingPicker ? 1.0 : 0.0;
        pickerBar.scale = pickerBar.showingPicker ? 1.0 : 0.94;
    }

    Row {
        id: pickerRow
        anchors.centerIn: parent
        spacing: 0

        // Section 1: Flat icon-only [ 󰄀 | 󰕧 ] (with sliding highlight pill directly on notch glass)
        Item {
            id: modeContainer
            anchors.verticalCenter: parent.verticalCenter
            height: 26
            width: modeRow.implicitWidth

            readonly property Item activeBtn: pickerBar.isRecord ? recBtn : shotBtn
            readonly property bool sliderReady: pickerBar.showingPicker && modeContainer.activeBtn.width > 0

            Rectangle {
                id: modeSlider
                z: 0
                y: 0
                height: 26
                radius: Theme.radiusSm
                color: Theme.islandPillHover
                x: modeContainer.activeBtn.x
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
                    readonly property bool active: !pickerBar.isRecord
                    height: 26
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
                    readonly property bool active: pickerBar.isRecord
                    height: 26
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

        // Static divider 1 (exact 17px: 8 + 1 + 8)
        Item { width: 8; height: 1 }
        Rectangle {
            anchors.verticalCenter: parent.verticalCenter
            width: 1
            height: 14
            color: Theme.alpha(Theme.textPrimary, 0.14)
        }
        Item { width: 8; height: 1 }

        // Section 2: Flat icon-only [ 󰩭 | 󱂬 | 󰍹 ] (with sliding highlight pill directly on notch glass)
        Item {
            id: tgtContainer
            anchors.verticalCenter: parent.verticalCenter
            height: 26
            width: tgtGroupRow.implicitWidth

            readonly property int activeTargetIdx: CaptureService.target === "window" ? 1 : (CaptureService.target === "screen" ? 2 : 0)
            readonly property Item activeTargetItem: tgtRepeater.count > activeTargetIdx ? tgtRepeater.itemAt(activeTargetIdx) : null
            readonly property bool sliderReady: pickerBar.showingPicker && activeTargetItem !== null && tgtSlider.width > 0

            Rectangle {
                id: tgtSlider
                z: 0
                y: 0
                height: 26
                radius: Theme.radiusSm
                color: Theme.islandPillHover
                x: tgtContainer.activeTargetItem ? tgtContainer.activeTargetItem.x : 0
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
                        height: 26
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
            height: 26
            width: pickerBar.isRecord ? audioInner.implicitWidth : 0
            opacity: pickerBar.isRecord ? 1.0 : 0.0
            visible: true
            clip: true

            Behavior on width {
                enabled: pickerBar.showingPicker
                NumberAnimation {
                    duration: Math.round(220 * pickerBar.animSlowMo)
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: [0.18, 0.96, 0.24, 1.0, 1.0, 1.0]
                }
            }
            Behavior on opacity {
                enabled: pickerBar.showingPicker
                NumberAnimation {
                    duration: Math.round(160 * pickerBar.animSlowMo)
                    easing.type: Easing.OutCubic
                }
            }

            Row {
                id: audioInner
                anchors.verticalCenter: parent.verticalCenter
                anchors.left: parent.left
                spacing: 0

                Item { width: 8; height: 1 }
                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    width: 1
                    height: 14
                    color: Theme.alpha(Theme.textPrimary, 0.14)
                }
                Item { width: 8; height: 1 }

                Row {
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 2

                    Rectangle {
                        width: 28
                        height: 26
                        radius: Theme.radiusSm
                        color: CaptureService.recordAudioOut
                            ? Theme.islandPillHover
                            : (sysAudMa.containsMouse ? Theme.glassPillHover : "transparent")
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
                        height: 26
                        radius: Theme.radiusSm
                        color: CaptureService.recordAudioMic
                            ? Theme.islandPillHover
                            : (micAudMa.containsMouse ? Theme.glassPillHover : "transparent")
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

        // Static divider 2 (exact 17px: 8 + 1 + 8)
        Item { width: 8; height: 1 }
        Rectangle {
            anchors.verticalCenter: parent.verticalCenter
            width: 1
            height: 14
            color: Theme.alpha(Theme.textPrimary, 0.14)
        }
        Item { width: 8; height: 1 }

        // Optional recorder-missing hint (collapsible, always visible to prevent Row snap)
        Item {
            id: noticeSection
            anchors.verticalCenter: parent.verticalCenter
            height: 26
            width: (pickerBar.isRecord && CaptureService.recordingNotice.length > 0) ? noticeInner.implicitWidth : 0
            opacity: (pickerBar.isRecord && CaptureService.recordingNotice.length > 0) ? 1.0 : 0.0
            visible: true
            clip: true

            Behavior on width {
                enabled: pickerBar.showingPicker
                NumberAnimation {
                    duration: Math.round(220 * pickerBar.animSlowMo)
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: [0.18, 0.96, 0.24, 1.0, 1.0, 1.0]
                }
            }
            Behavior on opacity {
                enabled: pickerBar.showingPicker
                NumberAnimation {
                    duration: Math.round(160 * pickerBar.animSlowMo)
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
                Item { width: 8; height: 1 }
            }
        }

        // Section 4: Constant-width primary CTA (78px) + minimal close ×
        Row {
            id: actionGroup
            anchors.verticalCenter: parent.verticalCenter
            spacing: 5

            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                height: 26
                width: 78
                radius: Theme.radiusSm
                opacity: (pickerBar.isRecord && !CaptureService.hasRecorder) ? 0.55 : 1.0
                scale: goMa.pressed ? 0.96 : 1.0
                color: pickerBar.isRecord
                    ? (goMa.containsMouse ? Theme.dangerTintHover : Theme.dangerTint)
                    : (goMa.containsMouse ? Theme.textPrimary : Theme.alpha(Theme.textPrimary, 0.90))
                Behavior on color { ColorAnimation { duration: 110 } }
                Behavior on opacity { NumberAnimation { duration: 100 } }
                Behavior on scale { NumberAnimation { duration: 80; easing.type: Easing.OutQuad } }

                Row {
                    id: goRow
                    anchors.centerIn: parent
                    spacing: 5

                    Text {
                        visible: !pickerBar.isRecord
                        anchors.verticalCenter: parent.verticalCenter
                        text: "󰄄"
                        color: Theme.textOnAccent
                        font.family: Theme.fontIcon
                        font.pixelSize: 11
                    }

                    Rectangle {
                        visible: pickerBar.isRecord
                        anchors.verticalCenter: parent.verticalCenter
                        width: 6
                        height: 6
                        radius: 3
                        color: Theme.red
                    }

                    Text {
                        id: goLbl
                        anchors.verticalCenter: parent.verticalCenter
                        text: pickerBar.isRecord ? "Rec" : "Capture"
                        color: pickerBar.isRecord ? Theme.red : Theme.textOnAccent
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
                    font.pixelSize: 14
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
