import QtQuick
import QtQuick.Layouts
import "../../../config"
import "../../../services"
import "../../bar"
import ".."

// All collapsed 26px stages of NOVA Island:
// idle clock/agent/focus (with compact mute/mic/low-battery icons), visualizer,
// live voice, recording pulse, workspace switcher, volume/brightness meters, and EN/TH layout pill.
Item {
    id: bar

    property bool expanded: false
    property bool keepContentAlive: false
    property bool captureCollapsing: false
    property bool wallpaperCollapsing: false
    readonly property bool tuckFast: bar.expanded || CaptureService.phase === "picking" || CaptureService.phase === "preview" || WallpaperService.pickerOpen
    readonly property bool delayReturn: bar.keepContentAlive || bar.captureCollapsing || bar.wallpaperCollapsing
    property real animSlowMo: 1.0
    property int foldedHeight: 26
    property int transientHeight: 26

    property bool showingIdle: false
    property bool showingVisualizer: false
    property bool showingLiveVoice: false
    property bool showingRecordingVoice: false
    property bool showingScreenRecording: false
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

    readonly property int restContentWidth: Math.round(refDateM.advanceWidth + 8 + refTimeM.advanceWidth)
    readonly property int barContentWidth: Math.round(Math.max(bar.restContentWidth, clockRow.targetContentW))
    readonly property int wsCount: wsMorphInner.wsCount
    readonly property real wsMorphImplicitWidth: wsMorphInner.implicitWidth
    readonly property int foldedWidth: Math.round(
        ((bar.showingRecordingVoice || bar.showingScreenRecording)
            ? Math.max(bar.barContentWidth, 148)
            : ((bar.showingLiveVoice || bar.showingVisualizer || bar.showingVolume || bar.showingBrightness || bar.showingWorkspace || bar.showingLayout)
                ? bar.barContentWidth
                : clockRow.targetContentW))
        + (idleMouse.containsMouse ? 30 : 26)
    )

    height: bar.foldedHeight

    // 1a. Folded idle pill (clock / agent summary / focus countdown + compact status icons)
    Item {
        id: clockRow
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        height: bar.foldedHeight
        visible: opacity > 0.01

        readonly property int spacing: 8
        readonly property bool lowBatOn: !Config.enableTopBar && PowerDisplayService.hasBattery && !PowerDisplayService.batteryCharging && PowerDisplayService.batteryPercent <= 25
        readonly property bool micMutedOn: AudioService.micMuted
        readonly property bool notifOn: NotifService.count > 0
        readonly property string notifLabel: NotifService.count > 9 ? "9+" : String(NotifService.count)
        readonly property real notifW: notifOn ? (12 + 3 + notifMetrics.advanceWidth) : 0
        readonly property int smallIconsCount: (AudioService.audioMuted ? 1 : 0) + (micMutedOn ? 1 : 0) + (lowBatOn ? 1 : 0)
        readonly property int iconsCount: smallIconsCount + (notifOn ? 1 : 0)
        readonly property real iconsTotalW: {
            let w = smallIconsCount * 16 + (notifOn ? notifW : 0);
            if (iconsCount > 1) w += (iconsCount - 1) * 3;
            return w;
        }
        readonly property real targetContentW: dateTimeRow.implicitWidth + (iconsCount > 0 ? (6 + iconsTotalW) : 0)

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
                    if (bar.delayReturn) clockFadeInDelayed.start();
                    else clockFadeInFast.start();
                } else {
                    if (bar.tuckFast) clockTuckOut.start();
                    else clockFadeOut.start();
                }
            }
            function onTuckFastChanged() {
                if (bar.tuckFast && !bar.showingIdle && clockRow.opacity > 0.01) {
                    clockFadeInDelayed.stop(); clockFadeInFast.stop(); clockFadeOut.stop();
                    clockTuckOut.start();
                }
            }
        }

        TextMetrics {
            id: notifMetrics
            font.family: Theme.fontUI
            font.pixelSize: 11
            font.weight: Font.DemiBold
            text: clockRow.notifLabel
        }

        // Centered independently of NovaIsland.width so expand/collapse never restarts or bounces it
        Item {
            id: contentGroup
            anchors.centerIn: parent
            height: parent.height
            width: clockRow.targetContentW

            Behavior on width {
                enabled: clockRow.opacity > 0.01 && !bar.tuckFast && !bar.delayReturn
                NumberAnimation { duration: 190; easing.type: Easing.BezierSpline; easing.bezierCurve: [0.20, 0.92, 0.26, 1.0, 1.0, 1.0] }
            }

            Row {
                id: dateTimeRow
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                spacing: 8

                Text {
                    anchors.verticalCenter: parent.verticalCenter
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
                    anchors.verticalCenter: parent.verticalCenter
                    verticalAlignment: Text.AlignVCenter
                    text: DesktopService.timeText
                    color: Theme.textPrimary
                    font.family: Theme.fontUI
                    font.pixelSize: Theme.fontSizeBar
                    font.weight: Font.DemiBold
                }
            }

            // Compact status icons locked to the right edge of dateTimeRow (in-place fade/scale)
            Row {
                id: statusIconsRow
                anchors.left: dateTimeRow.right
                anchors.leftMargin: 6
                anchors.verticalCenter: parent.verticalCenter
                visible: clockRow.iconsCount > 0 || muteSlot.opacity > 0.01 || micSlot.opacity > 0.01 || batSlot.opacity > 0.01 || notifSlot.opacity > 0.01
                spacing: 3

            Item {
                id: muteSlot
                readonly property bool on: AudioService.audioMuted
                anchors.verticalCenter: parent.verticalCenter
                width: on ? 16 : 0
                height: 16
                opacity: 0.0
                scale: 0.78
                visible: on || opacity > 0.01

                Component.onCompleted: { opacity = on ? 1.0 : 0.0; scale = on ? 1.0 : 0.78; }
                onOnChanged: {
                    muteFadeIn.stop(); muteFadeOut.stop();
                    if (on) muteFadeIn.start(); else muteFadeOut.start();
                }
                SequentialAnimation {
                    id: muteFadeIn
                    PauseAnimation { duration: 40 }
                    ParallelAnimation {
                        NumberAnimation { target: muteSlot; property: "opacity"; to: 1.0; duration: 110; easing.type: Easing.OutCubic }
                        NumberAnimation { target: muteSlot; property: "scale";   to: 1.0; duration: 110; easing.type: Easing.OutCubic }
                    }
                }
                ParallelAnimation {
                    id: muteFadeOut
                    NumberAnimation { target: muteSlot; property: "opacity"; to: 0.0; duration: 70; easing.type: Easing.OutQuad }
                    NumberAnimation { target: muteSlot; property: "scale";   to: 0.78; duration: 70; easing.type: Easing.OutQuad }
                }

                Text {
                    anchors.centerIn: parent
                    text: "󰖁"
                    color: Theme.yellow
                    font.family: Theme.fontIcon
                    font.pixelSize: 12
                }
            }

            Item {
                id: micSlot
                readonly property bool on: clockRow.micMutedOn
                anchors.verticalCenter: parent.verticalCenter
                width: on ? 16 : 0
                height: 16
                opacity: 0.0
                scale: 0.78
                visible: on || opacity > 0.01

                Component.onCompleted: { opacity = on ? 1.0 : 0.0; scale = on ? 1.0 : 0.78; }
                onOnChanged: {
                    micFadeIn.stop(); micFadeOut.stop();
                    if (on) micFadeIn.start(); else micFadeOut.start();
                }
                SequentialAnimation {
                    id: micFadeIn
                    PauseAnimation { duration: 40 }
                    ParallelAnimation {
                        NumberAnimation { target: micSlot; property: "opacity"; to: 1.0; duration: 110; easing.type: Easing.OutCubic }
                        NumberAnimation { target: micSlot; property: "scale";   to: 1.0; duration: 110; easing.type: Easing.OutCubic }
                    }
                }
                ParallelAnimation {
                    id: micFadeOut
                    NumberAnimation { target: micSlot; property: "opacity"; to: 0.0; duration: 70; easing.type: Easing.OutQuad }
                    NumberAnimation { target: micSlot; property: "scale";   to: 0.78; duration: 70; easing.type: Easing.OutQuad }
                }

                Text {
                    anchors.centerIn: parent
                    text: "󰍭"
                    color: Theme.red
                    font.family: Theme.fontIcon
                    font.pixelSize: 12
                }
            }

            Item {
                id: batSlot
                readonly property bool on: clockRow.lowBatOn
                anchors.verticalCenter: parent.verticalCenter
                width: on ? 16 : 0
                height: 16
                opacity: 0.0
                scale: 0.78
                visible: on || opacity > 0.01

                Component.onCompleted: { opacity = on ? 1.0 : 0.0; scale = on ? 1.0 : 0.78; }
                onOnChanged: {
                    batFadeIn.stop(); batFadeOut.stop();
                    if (on) batFadeIn.start(); else batFadeOut.start();
                }
                SequentialAnimation {
                    id: batFadeIn
                    PauseAnimation { duration: 40 }
                    ParallelAnimation {
                        NumberAnimation { target: batSlot; property: "opacity"; to: 1.0; duration: 110; easing.type: Easing.OutCubic }
                        NumberAnimation { target: batSlot; property: "scale";   to: 1.0; duration: 110; easing.type: Easing.OutCubic }
                    }
                }
                ParallelAnimation {
                    id: batFadeOut
                    NumberAnimation { target: batSlot; property: "opacity"; to: 0.0; duration: 70; easing.type: Easing.OutQuad }
                    NumberAnimation { target: batSlot; property: "scale";   to: 0.78; duration: 70; easing.type: Easing.OutQuad }
                }

                Text {
                    anchors.centerIn: parent
                    text: PowerDisplayService.batteryIcon
                    color: PowerDisplayService.batteryCritical ? Theme.red : Theme.yellow
                    font.family: Theme.fontIcon
                    font.pixelSize: 12
                }
            }

            Item {
                id: notifSlot
                readonly property bool on: clockRow.notifOn
                anchors.verticalCenter: parent.verticalCenter
                width: on ? Math.ceil(clockRow.notifW) : 0
                height: 16
                opacity: 0.0
                scale: 0.78
                visible: on || opacity > 0.01

                Component.onCompleted: { opacity = on ? 1.0 : 0.0; scale = on ? 1.0 : 0.78; }
                onOnChanged: {
                    notifFadeIn.stop(); notifFadeOut.stop();
                    if (on) notifFadeIn.start(); else notifFadeOut.start();
                }
                SequentialAnimation {
                    id: notifFadeIn
                    PauseAnimation { duration: 40 }
                    ParallelAnimation {
                        NumberAnimation { target: notifSlot; property: "opacity"; to: 1.0; duration: 110; easing.type: Easing.OutCubic }
                        NumberAnimation { target: notifSlot; property: "scale";   to: 1.0; duration: 110; easing.type: Easing.OutCubic }
                    }
                }
                ParallelAnimation {
                    id: notifFadeOut
                    NumberAnimation { target: notifSlot; property: "opacity"; to: 0.0; duration: 70; easing.type: Easing.OutQuad }
                    NumberAnimation { target: notifSlot; property: "scale";   to: 0.78; duration: 70; easing.type: Easing.OutQuad }
                }

                Row {
                    anchors.centerIn: parent
                    spacing: 3

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "󰂚"
                        color: Theme.accent
                        font.family: Theme.fontIcon
                        font.pixelSize: 12
                    }

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: clockRow.notifLabel
                        color: Theme.accent
                        font.family: Theme.fontUI
                        font.pixelSize: 11
                        font.weight: Font.DemiBold
                    }
                }
            }
        }
        }
    }

    // 1b. Folded music visualizer
    Item {
        id: vizWrap
        anchors.top: parent.top
        anchors.horizontalCenter: parent.horizontalCenter
        width: bar.barContentWidth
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
                    if (bar.delayReturn) vizFadeInDelayed.start();
                    else vizFadeInFast.start();
                } else {
                    if (bar.tuckFast) vizTuckOut.start();
                    else vizFadeOut.start();
                }
            }
            function onTuckFastChanged() {
                if (bar.tuckFast && !bar.showingVisualizer && vizWrap.opacity > 0.01) {
                    vizFadeInDelayed.stop(); vizFadeInFast.stop(); vizFadeOut.stop();
                    vizTuckOut.start();
                }
            }
        }

        NotchBars {
            anchors.centerIn: parent
            width: bar.barContentWidth
        }
    }

    // 1b1. Folded live voice visualizer
    Item {
        id: liveVoiceWrap
        anchors.top: parent.top
        anchors.horizontalCenter: parent.horizontalCenter
        width: bar.barContentWidth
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
            width: bar.barContentWidth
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

    // 1b1s. Folded screen recording pill (pulsing red dot + REC MM:SS + one-click Stop)
    Item {
        id: screenRecordingWrap
        anchors.top: parent.top
        anchors.horizontalCenter: parent.horizontalCenter
        width: Math.max(bar.barContentWidth, 144)
        height: bar.foldedHeight
        visible: bar.showingScreenRecording || opacity > 0.01
        opacity: bar.showingScreenRecording ? 1.0 : 0.0

        Behavior on opacity {
            NumberAnimation { duration: 180; easing.type: Easing.InOutSine }
        }

        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: 4
            anchors.rightMargin: 2
            spacing: 7

            Rectangle {
                width: 7
                height: 7
                radius: 3.5
                color: Theme.red
                Layout.alignment: Qt.AlignVCenter

                SequentialAnimation on opacity {
                    running: bar.showingScreenRecording
                    loops: Animation.Infinite
                    NumberAnimation { to: 0.30; duration: 600; easing.type: Easing.InOutSine }
                    NumberAnimation { to: 1.0; duration: 600; easing.type: Easing.InOutSine }
                }
            }

            Text {
                Layout.alignment: Qt.AlignVCenter
                text: "REC " + CaptureService.recordingElapsedText
                color: Theme.textSecondary
                font.family: Theme.fontMono
                font.pixelSize: Theme.fontSizeBar - 1
                font.weight: Font.DemiBold
            }

            Item { Layout.fillWidth: true }

            Rectangle {
                Layout.alignment: Qt.AlignVCenter
                width: 18
                height: 18
                radius: 9
                color: stopScrMa.containsMouse ? Theme.islandPillHover : Theme.islandPill

                Rectangle {
                    anchors.centerIn: parent
                    width: 6
                    height: 6
                    radius: 1.5
                    color: Theme.alpha(Theme.textPrimary, 0.85)
                }

                MouseArea {
                    id: stopScrMa
                    anchors.fill: parent
                    anchors.margins: -3
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: CaptureService.stopRecording()
                }
            }
        }
    }

    // Click folded pill to expand; wheel to step workspaces
    MouseArea {
        id: idleMouse
        anchors.fill: parent
        enabled: bar.showingIdle || bar.showingLiveVoice || bar.showingVisualizer
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: {
            if (bar.showingLiveVoice) IslandState.openMode("chat");
            else if (bar.hasUrgentAgent || bar.hasActiveAgent) IslandState.openMode("agents");
            else if (bar.showFocusBadge) IslandState.openMode("focus");
            else if (bar.showingVisualizer) IslandState.openMode("system");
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
        width: Math.max(bar.barContentWidth, wsMorphInner.implicitWidth) + 26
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
                else if (bar.tuckFast) wsTuckOut.start();
                else wsFadeOut.start();
            }
            function onTuckFastChanged() {
                if (bar.tuckFast && wsMorphWrap.opacity > 0.01) {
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
            minSlots: Config.persistentWorkspaces + clockRow.iconsCount
            targetWidth: bar.barContentWidth
        }
    }

    // 1d. Transient volume meter morph
    RowLayout {
        id: volumeMorphRow
        anchors.top: parent.top
        anchors.horizontalCenter: parent.horizontalCenter
        width: bar.barContentWidth
        height: bar.transientHeight
        spacing: 8
        opacity: bar.showingVolume ? 1.0 : 0.0
        visible: opacity > 0.01

        Behavior on opacity {
            NumberAnimation { duration: bar.tuckFast ? Math.round(45 * bar.animSlowMo) : 220; easing.type: bar.tuckFast ? Easing.OutQuad : Easing.InOutSine }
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
        width: bar.barContentWidth
        height: bar.transientHeight
        spacing: 8
        opacity: bar.showingBrightness ? 1.0 : 0.0
        visible: opacity > 0.01

        Behavior on opacity {
            NumberAnimation { duration: bar.tuckFast ? Math.round(45 * bar.animSlowMo) : 220; easing.type: bar.tuckFast ? Easing.OutQuad : Easing.InOutSine }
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
            NumberAnimation { duration: bar.tuckFast ? Math.round(45 * bar.animSlowMo) : 220; easing.type: bar.tuckFast ? Easing.OutQuad : Easing.InOutSine }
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
