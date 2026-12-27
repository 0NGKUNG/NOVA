import QtQuick
import QtQuick.Layouts
import "../../../config"
import "../../../services"
import "../../bar"
import ".."

// All collapsed 26px stages of NOVA Island:
// idle clock/agent/focus, visualizer, live voice, recording pulse, audio status,
// workspace switcher, volume/brightness meters, and EN/TH layout pill.
Item {
    id: bar

    property bool expanded: false
    property bool keepContentAlive: false
    property real animSlowMo: 1.0
    property int foldedHeight: 26
    property int transientHeight: 26

    property bool showingIdle: false
    property bool showingVisualizer: false
    property bool showingLiveVoice: false
    property bool showingRecordingVoice: false
    property bool showingAudioStatus: false
    property bool showingWorkspace: false
    property bool showingVolume: false
    property bool showingBrightness: false
    property bool showingLayout: false

    property bool hasUrgentAgent: false
    property bool hasActiveAgent: false
    property bool showAgentSummary: false
    property bool showFocusBadge: false

    TextMetrics { id: refDateM; font.family: Theme.fontUI; font.pixelSize: Theme.fontSizeBar; font.weight: Font.Medium;   text: DesktopService.dateText }
    TextMetrics { id: refTimeM; font.family: Theme.fontUI; font.pixelSize: Theme.fontSizeBar; font.weight: Font.DemiBold; text: DesktopService.timeText }

    readonly property int restContentWidth: Math.round(refDateM.advanceWidth + clockRow.spacing + refTimeM.advanceWidth)
    readonly property int wsCount: wsMorphInner.wsCount
    readonly property real wsMorphImplicitWidth: wsMorphInner.implicitWidth
    readonly property int foldedWidth: Math.round(
        (bar.showingRecordingVoice
            ? Math.max(bar.restContentWidth, 136)
            : ((bar.showingLiveVoice || bar.showingVisualizer || bar.showingAudioStatus || bar.showingVolume || bar.showingBrightness || bar.showingWorkspace || bar.showingLayout)
                ? bar.restContentWidth
                : clockRow.implicitWidth))
        + (idleMouse.containsMouse ? 30 : 26)
    )

    height: bar.foldedHeight

    // 1a. Folded idle pill (clock / agent summary / focus countdown)
    RowLayout {
        id: clockRow
        anchors.top: parent.top
        anchors.horizontalCenter: parent.horizontalCenter
        height: bar.foldedHeight
        spacing: 8
        visible: opacity > 0.01

        Component.onCompleted: clockRow.opacity = bar.showingIdle ? 1.0 : 0.0

        SequentialAnimation {
            id: clockFadeInDelayed
            PauseAnimation { duration: Math.round(90 * bar.animSlowMo) }
            NumberAnimation { target: clockRow; property: "opacity"; to: 1.0; duration: Math.round(210 * bar.animSlowMo); easing.type: Easing.InOutSine }
        }
        NumberAnimation { id: clockFadeInFast; target: clockRow; property: "opacity"; to: 1.0; duration: 280; easing.type: Easing.InOutSine }
        NumberAnimation { id: clockFadeOut; target: clockRow; property: "opacity"; to: 0.0; duration: 190; easing.type: Easing.InOutSine }
        NumberAnimation { id: clockTuckOut; target: clockRow; property: "opacity"; to: 0.0; duration: Math.round(45 * bar.animSlowMo); easing.type: Easing.OutQuad }

        Connections {
            target: bar
            function onShowingIdleChanged() {
                clockFadeInDelayed.stop(); clockFadeInFast.stop(); clockFadeOut.stop(); clockTuckOut.stop();
                if (bar.showingIdle) {
                    if (bar.keepContentAlive) clockFadeInDelayed.start();
                    else clockFadeInFast.start();
                } else {
                    if (bar.expanded) clockTuckOut.start();
                    else clockFadeOut.start();
                }
            }
        }

        Text {
            Layout.alignment: Qt.AlignVCenter
            Layout.fillHeight: true
            verticalAlignment: Text.AlignVCenter
            text: {
                if (bar.showAgentSummary) return MissionControlService.statusSummary;
                if (bar.showFocusBadge) return "󱎫 " + FocusService.focusTimeText;
                return DesktopService.dateText;
            }
            color: {
                if (bar.hasUrgentAgent) return Theme.yellow;
                if (bar.hasActiveAgent) return Theme.accent;
                if (bar.showFocusBadge) return Theme.green;
                return Theme.textSecondary;
            }
            font.family: bar.showFocusBadge ? Theme.fontIcon : Theme.fontUI
            font.pixelSize: Theme.fontSizeBar
            font.weight: (bar.showAgentSummary || bar.showFocusBadge) ? Font.DemiBold : Font.Medium
        }

        Text {
            Layout.alignment: Qt.AlignVCenter
            Layout.fillHeight: true
            verticalAlignment: Text.AlignVCenter
            text: DesktopService.timeText
            color: Theme.textPrimary
            font.family: Theme.fontUI
            font.pixelSize: Theme.fontSizeBar
            font.weight: Font.DemiBold
        }

        Text {
            visible: !Config.enableTopBar && PowerDisplayService.hasBattery && !PowerDisplayService.batteryCharging && PowerDisplayService.batteryPercent <= 25
            Layout.alignment: Qt.AlignVCenter
            text: PowerDisplayService.batteryIcon + " " + PowerDisplayService.batteryPercent + "%"
            color: PowerDisplayService.batteryCritical ? Theme.red : Theme.yellow
            font.family: Theme.fontIcon
            font.pixelSize: 12
        }
    }

    // 1b. Folded music visualizer
    Item {
        id: vizWrap
        anchors.top: parent.top
        anchors.horizontalCenter: parent.horizontalCenter
        width: bar.restContentWidth
        height: bar.foldedHeight
        visible: opacity > 0.01

        Component.onCompleted: vizWrap.opacity = bar.showingVisualizer ? 1.0 : 0.0

        SequentialAnimation {
            id: vizFadeInDelayed
            PauseAnimation { duration: Math.round(90 * bar.animSlowMo) }
            NumberAnimation { target: vizWrap; property: "opacity"; to: 1.0; duration: Math.round(210 * bar.animSlowMo); easing.type: Easing.InOutSine }
        }
        NumberAnimation { id: vizFadeInFast; target: vizWrap; property: "opacity"; to: 1.0; duration: 280; easing.type: Easing.InOutSine }
        NumberAnimation { id: vizFadeOut; target: vizWrap; property: "opacity"; to: 0.0; duration: 190; easing.type: Easing.InOutSine }
        NumberAnimation { id: vizTuckOut; target: vizWrap; property: "opacity"; to: 0.0; duration: Math.round(45 * bar.animSlowMo); easing.type: Easing.OutQuad }

        Connections {
            target: bar
            function onShowingVisualizerChanged() {
                vizFadeInDelayed.stop(); vizFadeInFast.stop(); vizFadeOut.stop(); vizTuckOut.stop();
                if (bar.showingVisualizer) {
                    if (bar.keepContentAlive) vizFadeInDelayed.start();
                    else vizFadeInFast.start();
                } else {
                    if (bar.expanded) vizTuckOut.start();
                    else vizFadeOut.start();
                }
            }
        }

        NotchBars {
            anchors.centerIn: parent
            width: bar.restContentWidth
        }
    }

    // 1b1. Folded live voice visualizer
    Item {
        id: liveVoiceWrap
        anchors.top: parent.top
        anchors.horizontalCenter: parent.horizontalCenter
        width: bar.restContentWidth
        height: bar.foldedHeight
        visible: opacity > 0.01

        Component.onCompleted: liveVoiceWrap.opacity = bar.showingLiveVoice ? 1.0 : 0.0
        NumberAnimation { id: liveVoiceFadeIn; target: liveVoiceWrap; property: "opacity"; to: 1.0; duration: 220; easing.type: Easing.InOutSine }
        NumberAnimation { id: liveVoiceFadeOut; target: liveVoiceWrap; property: "opacity"; to: 0.0; duration: 180; easing.type: Easing.InOutSine }

        Connections {
            target: bar
            function onShowingLiveVoiceChanged() {
                liveVoiceFadeIn.stop(); liveVoiceFadeOut.stop();
                if (bar.showingLiveVoice) liveVoiceFadeIn.start();
                else liveVoiceFadeOut.start();
            }
        }

        LiveVoiceBars {
            anchors.centerIn: parent
            width: bar.restContentWidth
        }
    }

    // 1b1r. Folded recording indicator
    Item {
        id: recordingVoiceWrap
        anchors.top: parent.top
        anchors.horizontalCenter: parent.horizontalCenter
        width: Math.max(bar.restContentWidth, 136)
        height: bar.foldedHeight
        visible: opacity > 0.01

        Component.onCompleted: recordingVoiceWrap.opacity = bar.showingRecordingVoice ? 1.0 : 0.0
        NumberAnimation { id: recVoiceFadeIn; target: recordingVoiceWrap; property: "opacity"; to: 1.0; duration: 200; easing.type: Easing.InOutSine }
        NumberAnimation { id: recVoiceFadeOut; target: recordingVoiceWrap; property: "opacity"; to: 0.0; duration: 180; easing.type: Easing.InOutSine }

        Connections {
            target: bar
            function onShowingRecordingVoiceChanged() {
                recVoiceFadeIn.stop(); recVoiceFadeOut.stop();
                if (bar.showingRecordingVoice) recVoiceFadeIn.start();
                else recVoiceFadeOut.start();
            }
        }

        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: 2
            anchors.rightMargin: 2
            spacing: 7
            visible: VoiceService.voiceState === "recording"

            Rectangle {
                width: 7
                height: 7
                radius: 3.5
                color: Theme.red
                Layout.alignment: Qt.AlignVCenter

                SequentialAnimation on opacity {
                    running: bar.showingRecordingVoice && VoiceService.voiceState === "recording"
                    loops: Animation.Infinite
                    NumberAnimation { to: 0.35; duration: 650; easing.type: Easing.InOutSine }
                    NumberAnimation { to: 1.0; duration: 650; easing.type: Easing.InOutSine }
                }
            }

            LiveVoiceBars {
                Layout.fillWidth: true
                Layout.alignment: Qt.AlignVCenter
                barCount: 10
                implicitHeight: 16
                barColor: Theme.accent
            }

            Text {
                Layout.alignment: Qt.AlignVCenter
                text: VoiceService.voiceElapsedText
                color: Theme.textPrimary
                font.family: Theme.fontIcon
                font.pixelSize: Theme.fontSizeBar - 1
                font.weight: Font.DemiBold
            }
        }

        Text {
            anchors.centerIn: parent
            visible: VoiceService.voiceState === "transcribing"
            text: "Transcribing…"
            color: Theme.accent
            font.family: Theme.fontUI
            font.pixelSize: Theme.fontSizeBar - 1
            font.weight: Font.Medium
        }
    }

    // 1b2. Folded persistent audio mute / mic active status
    Item {
        id: audioStatusWrap
        anchors.top: parent.top
        anchors.horizontalCenter: parent.horizontalCenter
        width: bar.restContentWidth
        height: bar.foldedHeight
        visible: opacity > 0.01

        property bool _latchedMute: false
        property bool _latchedMic: false
        readonly property bool showBoth: _latchedMute && _latchedMic

        function syncLatched() {
            if (AudioService.audioMuted || AudioService.micActive) {
                _latchedMute = AudioService.audioMuted;
                _latchedMic = AudioService.micActive;
            }
        }

        Component.onCompleted: {
            syncLatched();
            audioStatusWrap.opacity = bar.showingAudioStatus ? 1.0 : 0.0;
        }

        Connections {
            target: AudioService
            function onAudioMutedChanged() { audioStatusWrap.syncLatched(); }
            function onMicActiveChanged() { audioStatusWrap.syncLatched(); }
        }

        SequentialAnimation {
            id: audioFadeInDelayed
            PauseAnimation { duration: Math.round(90 * bar.animSlowMo) }
            NumberAnimation { target: audioStatusWrap; property: "opacity"; to: 1.0; duration: Math.round(210 * bar.animSlowMo); easing.type: Easing.InOutSine }
        }
        NumberAnimation { id: audioFadeInFast; target: audioStatusWrap; property: "opacity"; to: 1.0; duration: 280; easing.type: Easing.InOutSine }
        NumberAnimation { id: audioFadeOut; target: audioStatusWrap; property: "opacity"; to: 0.0; duration: 190; easing.type: Easing.InOutSine }
        NumberAnimation { id: audioTuckOut; target: audioStatusWrap; property: "opacity"; to: 0.0; duration: Math.round(45 * bar.animSlowMo); easing.type: Easing.OutQuad }

        Connections {
            target: bar
            function onShowingAudioStatusChanged() {
                audioFadeInDelayed.stop(); audioFadeInFast.stop(); audioFadeOut.stop(); audioTuckOut.stop();
                if (bar.showingAudioStatus) {
                    audioStatusWrap.syncLatched();
                    if (bar.keepContentAlive) audioFadeInDelayed.start();
                    else audioFadeInFast.start();
                } else {
                    if (bar.expanded) audioTuckOut.start();
                    else audioFadeOut.start();
                }
            }
        }

        Row {
            anchors.centerIn: parent
            spacing: audioStatusWrap.showBoth ? 5 : 6

            Row {
                visible: audioStatusWrap._latchedMute
                anchors.verticalCenter: parent.verticalCenter
                spacing: audioStatusWrap.showBoth ? 4 : 6

                Text { anchors.verticalCenter: parent.verticalCenter; text: "󰖁"; color: Theme.yellow; font.family: Theme.fontIcon; font.pixelSize: 13 }
                Text { anchors.verticalCenter: parent.verticalCenter; text: audioStatusWrap.showBoth ? "Mute" : "Muted"; color: Theme.yellow; font.family: Theme.fontUI; font.pixelSize: audioStatusWrap.showBoth ? 11 : 12; font.weight: Font.DemiBold }
            }

            Text {
                visible: audioStatusWrap.showBoth
                anchors.verticalCenter: parent.verticalCenter
                text: "·"
                color: Theme.textMuted
                font.family: Theme.fontUI
                font.pixelSize: 11
                font.weight: Font.Bold
            }

            Row {
                visible: audioStatusWrap._latchedMic
                anchors.verticalCenter: parent.verticalCenter
                spacing: audioStatusWrap.showBoth ? 4 : 6

                Text { anchors.verticalCenter: parent.verticalCenter; text: "󰍬"; color: Theme.red; font.family: Theme.fontIcon; font.pixelSize: 13 }
                Text { anchors.verticalCenter: parent.verticalCenter; text: audioStatusWrap.showBoth ? "Mic" : "Mic On"; color: Theme.red; font.family: Theme.fontUI; font.pixelSize: audioStatusWrap.showBoth ? 11 : 12; font.weight: Font.DemiBold }
            }
        }
    }

    // Click folded pill to expand; wheel to step workspaces
    MouseArea {
        id: idleMouse
        anchors.fill: parent
        enabled: bar.showingIdle || bar.showingLiveVoice || bar.showingVisualizer || bar.showingAudioStatus
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: {
            if (bar.showingLiveVoice) IslandState.openMode("chat");
            else if (bar.hasUrgentAgent || bar.hasActiveAgent) IslandState.openMode("agents");
            else if (bar.showFocusBadge) IslandState.openMode("focus");
            else if (bar.showingVisualizer || bar.showingAudioStatus) IslandState.openMode("system");
            else IslandState.openMode("search");
        }
        onWheel: wheel => {
            if (wheel.angleDelta.y > 0) HyprlandService.dispatchWorkspaceStep("e-1");
            else if (wheel.angleDelta.y < 0) HyprlandService.dispatchWorkspaceStep("e+1");
        }
    }

    // 1c. Transient workspace switch morph
    Item {
        id: wsMorphWrap
        anchors.top: parent.top
        anchors.horizontalCenter: parent.horizontalCenter
        width: Math.max(bar.restContentWidth, wsMorphInner.implicitWidth) + 26
        height: bar.transientHeight
        visible: opacity > 0.01

        Component.onCompleted: wsMorphWrap.opacity = bar.showingWorkspace ? 1.0 : 0.0
        NumberAnimation { id: wsFadeIn; target: wsMorphWrap; property: "opacity"; to: 1.0; duration: Math.round(220 * bar.animSlowMo); easing.type: Easing.InOutSine }
        NumberAnimation { id: wsFadeOut; target: wsMorphWrap; property: "opacity"; to: 0.0; duration: Math.round(220 * bar.animSlowMo); easing.type: Easing.InOutSine }
        NumberAnimation { id: wsTuckOut; target: wsMorphWrap; property: "opacity"; to: 0.0; duration: Math.round(45 * bar.animSlowMo); easing.type: Easing.OutQuad }

        Connections {
            target: bar
            function onShowingWorkspaceChanged() {
                wsFadeIn.stop(); wsFadeOut.stop(); wsTuckOut.stop();
                if (bar.showingWorkspace) wsFadeIn.start();
                else if (bar.expanded) wsTuckOut.start();
                else wsFadeOut.start();
            }
            function onExpandedChanged() {
                if (bar.expanded && wsMorphWrap.opacity > 0.01) {
                    wsFadeIn.stop(); wsFadeOut.stop(); wsTuckOut.start();
                }
            }
        }

        HoverHandler {
            onHoveredChanged: IslandState.transientHovered = bar.showingWorkspace ? hovered : false
        }

        Workspaces {
            id: wsMorphInner
            anchors.centerIn: parent
            compact: false
            targetWidth: bar.restContentWidth
        }
    }

    // 1d. Transient volume meter morph
    RowLayout {
        id: volumeMorphRow
        anchors.top: parent.top
        anchors.horizontalCenter: parent.horizontalCenter
        width: bar.restContentWidth
        height: bar.transientHeight
        spacing: 8
        opacity: bar.showingVolume ? 1.0 : 0.0
        visible: opacity > 0.01

        Behavior on opacity {
            NumberAnimation { duration: bar.expanded ? Math.round(45 * bar.animSlowMo) : 220; easing.type: bar.expanded ? Easing.OutQuad : Easing.InOutSine }
        }

        readonly property int pct: AudioService.audioMuted ? 0 : AudioService.volumePercent

        Text {
            Layout.alignment: Qt.AlignVCenter
            Layout.minimumWidth: 16
            Layout.preferredWidth: 16
            Layout.maximumWidth: 16
            horizontalAlignment: Text.AlignHCenter
            text: AudioService.volumeIcon
            color: AudioService.audioMuted ? Theme.textMuted : Theme.accent
            font.family: Theme.fontIcon
            font.pixelSize: 13
            transform: Translate { x: AudioService.volumeIcon === "󰕿" ? -1.5 : 0 }
        }

        Rectangle {
            Layout.fillWidth: true
            Layout.alignment: Qt.AlignVCenter
            height: 6
            radius: 3
            color: Theme.alpha(Theme.textPrimary, 0.15)

            Rectangle {
                width: parent.width * Math.max(0.0, Math.min(1.0, volumeMorphRow.pct / 100.0))
                height: parent.height
                radius: 3
                color: Theme.accent
                Behavior on width {
                    enabled: volumeMorphRow.visible && volumeMorphRow.opacity > 0.95
                    NumberAnimation { duration: 90; easing.type: Easing.OutCubic }
                }
            }
        }
    }

    // 1e. Transient brightness meter morph
    RowLayout {
        id: brightnessMorphRow
        anchors.top: parent.top
        anchors.horizontalCenter: parent.horizontalCenter
        width: bar.restContentWidth
        height: bar.transientHeight
        spacing: 8
        opacity: bar.showingBrightness ? 1.0 : 0.0
        visible: opacity > 0.01

        Behavior on opacity {
            NumberAnimation { duration: bar.expanded ? Math.round(45 * bar.animSlowMo) : 220; easing.type: bar.expanded ? Easing.OutQuad : Easing.InOutSine }
        }

        Text {
            Layout.alignment: Qt.AlignVCenter
            Layout.minimumWidth: 16
            Layout.preferredWidth: 16
            Layout.maximumWidth: 16
            horizontalAlignment: Text.AlignHCenter
            text: "󰖨"
            color: Theme.yellow
            font.family: Theme.fontIcon
            font.pixelSize: 14
        }

        Rectangle {
            Layout.fillWidth: true
            Layout.alignment: Qt.AlignVCenter
            height: 6
            radius: 3
            color: Theme.alpha(Theme.textPrimary, 0.15)

            Rectangle {
                width: parent.width * Math.max(0.0, Math.min(1.0, PowerDisplayService.brightnessPercent / 100.0))
                height: parent.height
                radius: 3
                color: Theme.yellow
                Behavior on width {
                    enabled: brightnessMorphRow.visible && brightnessMorphRow.opacity > 0.95
                    NumberAnimation { duration: 90; easing.type: Easing.OutCubic }
                }
            }
        }
    }

    // 1f. Transient keyboard layout morph (EN <-> TH)
    Item {
        id: layoutMorphRow
        anchors.top: parent.top
        anchors.horizontalCenter: parent.horizontalCenter
        width: bar.restContentWidth
        height: bar.transientHeight
        opacity: bar.showingLayout ? 1.0 : 0.0
        visible: opacity > 0.01

        readonly property bool isThai: DesktopService.keyboardLayout === "TH"

        Behavior on opacity {
            NumberAnimation { duration: bar.expanded ? Math.round(45 * bar.animSlowMo) : 220; easing.type: bar.expanded ? Easing.OutQuad : Easing.InOutSine }
        }

        Row {
            anchors.centerIn: parent
            spacing: 7
            opacity: layoutMorphRow.isThai ? 1.0 : 0.0
            visible: opacity > 0.01
            Behavior on opacity {
                enabled: layoutMorphRow.opacity > 0.01
                NumberAnimation { duration: layoutMorphRow.isThai ? 110 : 65; easing.type: layoutMorphRow.isThai ? Easing.OutCubic : Easing.OutQuad }
            }
            Text { anchors.verticalCenter: parent.verticalCenter; text: "󰌌"; color: Theme.accent; font.family: Theme.fontIcon; font.pixelSize: 13 }
            Text { anchors.verticalCenter: parent.verticalCenter; text: "Thai (TH)"; color: Theme.accent; font.family: Theme.fontUI; font.pixelSize: 12; font.weight: Font.DemiBold }
        }

        Row {
            anchors.centerIn: parent
            spacing: 7
            opacity: !layoutMorphRow.isThai ? 1.0 : 0.0
            visible: opacity > 0.01
            Behavior on opacity {
                enabled: layoutMorphRow.opacity > 0.01
                NumberAnimation { duration: !layoutMorphRow.isThai ? 110 : 65; easing.type: !layoutMorphRow.isThai ? Easing.OutCubic : Easing.OutQuad }
            }
            Text { anchors.verticalCenter: parent.verticalCenter; text: "󰌌"; color: Theme.textSecondary; font.family: Theme.fontIcon; font.pixelSize: 13 }
            Text { anchors.verticalCenter: parent.verticalCenter; text: "English (EN)"; color: Theme.textPrimary; font.family: Theme.fontUI; font.pixelSize: 12; font.weight: Font.DemiBold }
        }
    }
}
