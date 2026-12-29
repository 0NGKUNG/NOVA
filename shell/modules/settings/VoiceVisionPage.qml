import QtQuick
import QtQuick.Layouts
import "../../config"
import "../../services"

// Voice & Vision page: Wake Word tuning, Live Voice barge-in RMS/frames, Computer Use & AT-SPI.
Flickable {
    id: page

    contentWidth: width
    contentHeight: col.implicitHeight + 36
    clip: true
    boundsBehavior: Flickable.StopAtBounds

    property real bargeInRms: 0.048
    property int bargeInFrames: 4
    property real wakeThreshold: 0.40
    property real wakeCooldown: 2.5
    property string wakeModel: ""
    property bool preferAtspi: false

    property bool cuArmed: true
    property int cuRemaining: 0
    property int cuMax: 0
    property var cuAudit: []
    property string toastText: ""
    property bool toastError: false

    Timer {
        id: toastTimer
        interval: 2600
        onTriggered: page.toastText = ""
    }

    function showToast(msg, isErr) {
        page.toastText = String(msg || "");
        page.toastError = !!isErr;
        if (page.toastText.length > 0) toastTimer.restart();
    }

    function applyConfig(cfg) {
        if (!cfg) return;
        if (cfg.bargeInRms !== undefined) page.bargeInRms = Number(cfg.bargeInRms);
        if (cfg.bargeInFrames !== undefined) page.bargeInFrames = Math.round(Number(cfg.bargeInFrames));
        if (cfg.wakeWordThreshold !== undefined) page.wakeThreshold = Number(cfg.wakeWordThreshold);
        if (cfg.wakeWordCooldownSec !== undefined) page.wakeCooldown = Number(cfg.wakeWordCooldownSec);
        if (cfg.wakeWordModel !== undefined) page.wakeModel = String(cfg.wakeWordModel || "");
        if (cfg.preferAtspiMarks !== undefined) page.preferAtspi = !!cfg.preferAtspiMarks;
    }

    function refreshAll() {
        DaemonClient.apiRequest("GET", "/api/settings/voice-config", null, res => {
            if (res && res.config) page.applyConfig(res.config);
        }, err => page.showToast(err || "Failed loading voice config", true));

        DaemonClient.apiRequest("GET", "/api/computer-use/status", null, res => {
            if (!res) return;
            page.cuArmed = !!res.armed;
            page.cuRemaining = Number(res.rateLimitRemaining || 0);
            page.cuMax = Number(res.rateLimitMaxPerMin || 0);
            page.cuAudit = Array.isArray(res.recentAudit) ? res.recentAudit.slice(-5).reverse() : [];
        }, null);
    }

    function saveConfig(restartWake) {
        const payload = {
            bargeInRms: Math.round(page.bargeInRms * 1000) / 1000,
            bargeInFrames: Math.round(page.bargeInFrames),
            wakeWordThreshold: Math.round(page.wakeThreshold * 100) / 100,
            wakeWordCooldownSec: Math.round(page.wakeCooldown * 10) / 10,
            wakeWordModel: page.wakeModel.trim(),
            preferAtspiMarks: !!page.preferAtspi
        };
        DaemonClient.apiRequest("POST", "/api/settings/voice-config", payload, res => {
            if (res && res.config) page.applyConfig(res.config);
            if (restartWake) VoiceService.restartWakeWordIfRunning();
            page.showToast(restartWake ? "Saved & applied to Wake Word" : "Saved — applies on next Live session", false);
        }, err => page.showToast(err || "Save failed", true));
    }

    function toggleComputerUse() {
        const endpoint = page.cuArmed ? "/api/computer-use/stop" : "/api/computer-use/resume";
        DaemonClient.apiRequest("POST", endpoint, {}, () => {
            page.refreshAll();
            page.showToast(page.cuArmed ? "Computer Use paused" : "Computer Use armed", false);
        }, err => page.showToast(err || "Toggle failed", true));
    }

    Component.onCompleted: page.refreshAll()

    ColumnLayout {
        id: col
        x: 24
        y: 18
        width: page.width - 48
        spacing: 16

        // Toast
        Rectangle {
            visible: page.toastText.length > 0
            Layout.fillWidth: true
            Layout.preferredHeight: 32
            radius: Theme.radiusSm
            color: page.toastError ? Theme.surfaceErrorBg : Theme.surfaceNoticeBg
            border.width: 1
            border.color: page.toastError ? Theme.alpha(Theme.red, 0.35) : Theme.alpha(Theme.accent, 0.35)

            Text {
                anchors.left: parent.left
                anchors.leftMargin: 12
                anchors.verticalCenter: parent.verticalCenter
                text: page.toastText
                color: page.toastError ? Theme.red : Theme.accent
                font.family: Theme.fontUI
                font.pixelSize: 11
                font.weight: Font.Medium
            }
        }

        // Card 1: Wake Word
        Rectangle {
            Layout.fillWidth: true
            implicitHeight: wwCol.implicitHeight + 32
            radius: Theme.radiusMd
            color: Theme.surfaceCard
            border.width: 1
            border.color: Theme.surfaceBorderSubtle

            ColumnLayout {
                id: wwCol
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: 16
                spacing: 12

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 10

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 2
                        Text {
                            text: "Offline Wake Word"
                            color: Theme.textPrimary
                            font.family: Theme.fontUI
                            font.pixelSize: 14
                            font.weight: Font.DemiBold
                        }
                        Text {
                            text: VoiceService.wakeWordError.length > 0
                                ? VoiceService.wakeWordError
                                : (VoiceService.wakeWordEnabled
                                    ? (VoiceService.wakeWordReady ? ("Listening · " + (VoiceService.wakeWordModel || "auto")) : "Starting listener…")
                                    : "Off — zero mic usage while disabled")
                            color: VoiceService.wakeWordError.length > 0
                                ? Theme.red
                                : (VoiceService.wakeWordEnabled ? Theme.green : Theme.textMuted)
                            font.family: Theme.fontUI
                            font.pixelSize: 11
                        }
                    }

                    Rectangle {
                        implicitWidth: 68
                        height: 28
                        radius: 14
                        color: VoiceService.wakeWordEnabled ? Theme.alpha(Theme.cyan, 0.25) : Theme.surfaceChip

                        Text {
                            anchors.centerIn: parent
                            text: VoiceService.wakeWordEnabled ? "ON" : "OFF"
                            color: VoiceService.wakeWordEnabled ? Theme.cyan : Theme.textMuted
                            font.family: Theme.fontUI
                            font.pixelSize: 11
                            font.weight: Font.Bold
                        }

                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: VoiceService.toggleWakeWord()
                        }
                    }
                }

                // Threshold control
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 12
                    Text {
                        Layout.preferredWidth: 145
                        text: "Threshold"
                        color: Theme.textSecondary
                        font.family: Theme.fontUI
                        font.pixelSize: 12
                    }
                    Rectangle {
                        width: 28; height: 24; radius: Theme.radiusXs; color: Theme.surfaceChip
                        Text { anchors.centerIn: parent; text: "−"; color: Theme.textPrimary; font.pixelSize: 14 }
                        MouseArea {
                            anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                            onClicked: page.wakeThreshold = Math.max(0.20, Math.round((page.wakeThreshold - 0.05) * 100) / 100)
                        }
                    }
                    Rectangle {
                        Layout.fillWidth: true; height: 6; radius: 3; color: Theme.trackBg
                        Rectangle {
                            width: parent.width * Math.max(0, Math.min(1, (page.wakeThreshold - 0.20) / 0.60))
                            height: parent.height; radius: 3; color: Theme.cyan
                        }
                    }
                    Rectangle {
                        width: 28; height: 24; radius: Theme.radiusXs; color: Theme.surfaceChip
                        Text { anchors.centerIn: parent; text: "+"; color: Theme.textPrimary; font.pixelSize: 14 }
                        MouseArea {
                            anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                            onClicked: page.wakeThreshold = Math.min(0.80, Math.round((page.wakeThreshold + 0.05) * 100) / 100)
                        }
                    }
                    Text {
                        Layout.preferredWidth: 44
                        horizontalAlignment: Text.AlignRight
                        text: page.wakeThreshold.toFixed(2)
                        color: Theme.textPrimary
                        font.family: Theme.fontMono
                        font.pixelSize: 11
                    }
                }

                // Cooldown control
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 12
                    Text {
                        Layout.preferredWidth: 145
                        text: "Cooldown (sec)"
                        color: Theme.textSecondary
                        font.family: Theme.fontUI
                        font.pixelSize: 12
                    }
                    Rectangle {
                        width: 28; height: 24; radius: Theme.radiusXs; color: Theme.surfaceChip
                        Text { anchors.centerIn: parent; text: "−"; color: Theme.textPrimary; font.pixelSize: 14 }
                        MouseArea {
                            anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                            onClicked: page.wakeCooldown = Math.max(1.0, Math.round((page.wakeCooldown - 0.5) * 10) / 10)
                        }
                    }
                    Rectangle {
                        Layout.fillWidth: true; height: 6; radius: 3; color: Theme.trackBg
                        Rectangle {
                            width: parent.width * Math.max(0, Math.min(1, (page.wakeCooldown - 1.0) / 4.0))
                            height: parent.height; radius: 3; color: Theme.cyan
                        }
                    }
                    Rectangle {
                        width: 28; height: 24; radius: Theme.radiusXs; color: Theme.surfaceChip
                        Text { anchors.centerIn: parent; text: "+"; color: Theme.textPrimary; font.pixelSize: 14 }
                        MouseArea {
                            anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                            onClicked: page.wakeCooldown = Math.min(5.0, Math.round((page.wakeCooldown + 0.5) * 10) / 10)
                        }
                    }
                    Text {
                        Layout.preferredWidth: 44
                        horizontalAlignment: Text.AlignRight
                        text: page.wakeCooldown.toFixed(1) + "s"
                        color: Theme.textPrimary
                        font.family: Theme.fontMono
                        font.pixelSize: 11
                    }
                }

                // Custom model path
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 10
                    Text {
                        Layout.preferredWidth: 145
                        text: "Custom .onnx path"
                        color: Theme.textSecondary
                        font.family: Theme.fontUI
                        font.pixelSize: 12
                    }
                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 30
                        radius: Theme.radiusSm
                        color: Theme.surfaceInset
                        border.width: 1
                        border.color: mdlIn.activeFocus ? Theme.alpha(Theme.accent, 0.55) : Theme.surfaceBorderSubtle
                        TextInput {
                            id: mdlIn
                            anchors.fill: parent
                            anchors.leftMargin: 10
                            anchors.rightMargin: 8
                            verticalAlignment: TextInput.AlignVCenter
                            color: Theme.textPrimary
                            font.family: Theme.fontMono
                            font.pixelSize: 11
                            clip: true
                            text: page.wakeModel
                            onTextChanged: page.wakeModel = text
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                visible: mdlIn.text.length === 0
                                text: "Auto (hey_nova.onnx → hey_jarvis)"
                                color: Theme.textDim
                                font.family: Theme.fontUI
                                font.pixelSize: 11
                            }
                        }
                    }
                    Rectangle {
                        implicitWidth: 72
                        Layout.preferredHeight: 30
                        radius: Theme.radiusSm
                        color: Theme.accent
                        Text {
                            anchors.centerIn: parent
                            text: "Apply"
                            color: Theme.textOnAccent
                            font.family: Theme.fontUI
                            font.pixelSize: 11
                            font.weight: Font.Bold
                        }
                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: page.saveConfig(true)
                        }
                    }
                }
            }
        }

        // Card 2: Live Voice Barge-In
        Rectangle {
            Layout.fillWidth: true
            implicitHeight: biCol.implicitHeight + 32
            radius: Theme.radiusMd
            color: Theme.surfaceCard
            border.width: 1
            border.color: Theme.surfaceBorderSubtle

            ColumnLayout {
                id: biCol
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: 16
                spacing: 12

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 2
                        Text {
                            text: "Live Voice Barge-In"
                            color: Theme.textPrimary
                            font.family: Theme.fontUI
                            font.pixelSize: 14
                            font.weight: Font.DemiBold
                        }
                        Text {
                            text: "Controls how loudly you must speak to interrupt NOVA mid-sentence (saved to voice_config.json)."
                            color: Theme.textMuted
                            font.family: Theme.fontUI
                            font.pixelSize: 11
                        }
                    }

                    // Presets
                    Repeater {
                        model: [
                            { label: "Quiet", rms: 0.032, frames: 3 },
                            { label: "Balanced", rms: 0.048, frames: 4 },
                            { label: "Fan/Noisy", rms: 0.062, frames: 5 }
                        ]
                        delegate: Rectangle {
                            required property var modelData
                            readonly property bool active: Math.abs(page.bargeInRms - modelData.rms) < 0.002 && page.bargeInFrames === modelData.frames
                            implicitWidth: prTxt.implicitWidth + 14
                            height: 24
                            radius: Theme.radiusXs
                            color: active ? Theme.alpha(Theme.accent, 0.24) : Theme.surfaceChip
                            Text {
                                id: prTxt
                                anchors.centerIn: parent
                                text: modelData.label
                                color: parent.active ? Theme.accent : Theme.textSecondary
                                font.family: Theme.fontUI
                                font.pixelSize: 10
                                font.weight: Font.Medium
                            }
                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    page.bargeInRms = modelData.rms;
                                    page.bargeInFrames = modelData.frames;
                                    page.saveConfig(false);
                                }
                            }
                        }
                    }
                }

                // RMS
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 12
                    Text {
                        Layout.preferredWidth: 145
                        text: "Barge-in RMS"
                        color: Theme.textSecondary
                        font.family: Theme.fontUI
                        font.pixelSize: 12
                    }
                    Rectangle {
                        width: 28; height: 24; radius: Theme.radiusXs; color: Theme.surfaceChip
                        Text { anchors.centerIn: parent; text: "−"; color: Theme.textPrimary; font.pixelSize: 14 }
                        MouseArea {
                            anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                            onClicked: page.bargeInRms = Math.max(0.020, Math.round((page.bargeInRms - 0.004) * 1000) / 1000)
                        }
                    }
                    Rectangle {
                        Layout.fillWidth: true; height: 6; radius: 3; color: Theme.trackBg
                        Rectangle {
                            width: parent.width * Math.max(0, Math.min(1, (page.bargeInRms - 0.020) / 0.060))
                            height: parent.height; radius: 3; color: Theme.accent
                        }
                    }
                    Rectangle {
                        width: 28; height: 24; radius: Theme.radiusXs; color: Theme.surfaceChip
                        Text { anchors.centerIn: parent; text: "+"; color: Theme.textPrimary; font.pixelSize: 14 }
                        MouseArea {
                            anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                            onClicked: page.bargeInRms = Math.min(0.080, Math.round((page.bargeInRms + 0.004) * 1000) / 1000)
                        }
                    }
                    Text {
                        Layout.preferredWidth: 48
                        horizontalAlignment: Text.AlignRight
                        text: page.bargeInRms.toFixed(3)
                        color: Theme.textPrimary
                        font.family: Theme.fontMono
                        font.pixelSize: 11
                    }
                }

                // Sustained frames
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 12
                    Text {
                        Layout.preferredWidth: 145
                        text: "Sustained frames"
                        color: Theme.textSecondary
                        font.family: Theme.fontUI
                        font.pixelSize: 12
                    }
                    Rectangle {
                        width: 28; height: 24; radius: Theme.radiusXs; color: Theme.surfaceChip
                        Text { anchors.centerIn: parent; text: "−"; color: Theme.textPrimary; font.pixelSize: 14 }
                        MouseArea {
                            anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                            onClicked: page.bargeInFrames = Math.max(2, page.bargeInFrames - 1)
                        }
                    }
                    Rectangle {
                        Layout.fillWidth: true; height: 6; radius: 3; color: Theme.trackBg
                        Rectangle {
                            width: parent.width * Math.max(0, Math.min(1, (page.bargeInFrames - 2) / 5.0))
                            height: parent.height; radius: 3; color: Theme.accent
                        }
                    }
                    Rectangle {
                        width: 28; height: 24; radius: Theme.radiusXs; color: Theme.surfaceChip
                        Text { anchors.centerIn: parent; text: "+"; color: Theme.textPrimary; font.pixelSize: 14 }
                        MouseArea {
                            anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                            onClicked: page.bargeInFrames = Math.min(7, page.bargeInFrames + 1)
                        }
                    }
                    Text {
                        Layout.preferredWidth: 48
                        horizontalAlignment: Text.AlignRight
                        text: page.bargeInFrames + " (" + (page.bargeInFrames * 20) + "ms)"
                        color: Theme.textPrimary
                        font.family: Theme.fontMono
                        font.pixelSize: 10
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    Item { Layout.fillWidth: true }
                    Rectangle {
                        implicitWidth: 88
                        height: 30
                        radius: Theme.radiusSm
                        color: Theme.accent
                        Text {
                            anchors.centerIn: parent
                            text: "Save Voice"
                            color: Theme.textOnAccent
                            font.family: Theme.fontUI
                            font.pixelSize: 11
                            font.weight: Font.Bold
                        }
                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: page.saveConfig(false)
                        }
                    }
                }
            }
        }

        // Card 3: Computer Use & Vision
        Rectangle {
            Layout.fillWidth: true
            implicitHeight: cuCol.implicitHeight + 32
            radius: Theme.radiusMd
            color: Theme.surfaceCard
            border.width: 1
            border.color: Theme.surfaceBorderSubtle

            ColumnLayout {
                id: cuCol
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: 16
                spacing: 10

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 10
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 2
                        Text {
                            text: "Computer Use & Vision"
                            color: Theme.textPrimary
                            font.family: Theme.fontUI
                            font.pixelSize: 14
                            font.weight: Font.DemiBold
                        }
                        Text {
                            text: "Rate budget: " + page.cuRemaining + " / " + page.cuMax + " actions left this minute"
                            color: Theme.textMuted
                            font.family: Theme.fontUI
                            font.pixelSize: 11
                        }
                    }

                    Rectangle {
                        implicitWidth: 84
                        height: 28
                        radius: 14
                        color: page.cuArmed ? Theme.alpha(Theme.green, 0.22) : Theme.alpha(Theme.red, 0.22)
                        Text {
                            anchors.centerIn: parent
                            text: page.cuArmed ? "ARMED" : "PAUSED"
                            color: page.cuArmed ? Theme.green : Theme.red
                            font.family: Theme.fontUI
                            font.pixelSize: 11
                            font.weight: Font.Bold
                        }
                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: page.toggleComputerUse()
                        }
                    }
                }

                // AT-SPI preference toggle
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 10
                    Text {
                        Layout.fillWidth: true
                        text: "Prefer AT-SPI Set-of-Mark element IDs (requires toolkit-accessibility)"
                        color: Theme.textSecondary
                        font.family: Theme.fontUI
                        font.pixelSize: 12
                    }
                    Rectangle {
                        implicitWidth: 62
                        height: 24
                        radius: 12
                        color: page.preferAtspi ? Theme.alpha(Theme.accent, 0.24) : Theme.surfaceChip
                        Text {
                            anchors.centerIn: parent
                            text: page.preferAtspi ? "ON" : "OFF"
                            color: page.preferAtspi ? Theme.accent : Theme.textMuted
                            font.family: Theme.fontUI
                            font.pixelSize: 10
                            font.weight: Font.Bold
                        }
                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                page.preferAtspi = !page.preferAtspi;
                                page.saveConfig(false);
                            }
                        }
                    }
                }

                // Recent audit
                Rectangle {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 1
                    color: Theme.surfaceDivider
                }

                Text {
                    text: "Recent Audit"
                    color: Theme.textMuted
                    font.family: Theme.fontUI
                    font.pixelSize: 10
                    font.weight: Font.DemiBold
                }

                Text {
                    visible: page.cuAudit.length === 0
                    text: "No recent computer-use actions."
                    color: Theme.textDim
                    font.family: Theme.fontUI
                    font.pixelSize: 11
                }

                Repeater {
                    model: page.cuAudit
                    delegate: RowLayout {
                        required property var modelData
                        Layout.fillWidth: true
                        spacing: 8
                        Text {
                            text: modelData.ok ? "✓" : "·"
                            color: modelData.ok ? Theme.green : Theme.textMuted
                            font.family: Theme.fontMono
                            font.pixelSize: 11
                        }
                        Text {
                            Layout.fillWidth: true
                            text: String(modelData.summary || modelData.action || "")
                            color: Theme.textSecondary
                            font.family: Theme.fontMono
                            font.pixelSize: 10
                            elide: Text.ElideRight
                        }
                    }
                }
            }
        }
    }
}
