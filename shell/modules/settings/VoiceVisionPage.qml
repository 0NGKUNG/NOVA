import QtQuick
import QtQuick.Layouts
import "../../config"
import "../../services"

// Voice & Vision page: Wake Word tuning, Live Voice barge-in sliders, Computer Use & AT-SPI.
Flickable {
    id: page

    contentWidth: width
    contentHeight: col.implicitHeight + 48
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

    readonly property real cuRatio: page.cuMax > 0 ? Math.max(0, Math.min(1, page.cuRemaining / page.cuMax)) : 0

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
        width: Math.min(page.width - 56, 720)
        x: Math.round((page.width - width) / 2)
        y: 24
        spacing: 18

        // Toast banner
        Rectangle {
            visible: page.toastText.length > 0
            Layout.fillWidth: true
            Layout.preferredHeight: 36
            radius: 10
            color: page.toastError ? Theme.surfaceErrorBg : Theme.surfaceNoticeBg
            border.width: 1
            border.color: page.toastError ? Theme.alpha(Theme.red, 0.35) : Theme.alpha(Theme.accent, 0.35)

            Text {
                anchors.left: parent.left
                anchors.leftMargin: 14
                anchors.verticalCenter: parent.verticalCenter
                text: page.toastText
                color: page.toastError ? Theme.red : Theme.accent
                font.family: Theme.fontUI
                font.pixelSize: 12
                font.weight: Font.Medium
            }
        }

        // Card 1: Offline Wake Word
        SettingsCard {
            title: "Offline Wake Word"
            subtitle: VoiceService.wakeWordError.length > 0
                ? VoiceService.wakeWordError
                : (VoiceService.wakeWordEnabled
                    ? (VoiceService.wakeWordReady ? ("Listening locally · " + (VoiceService.wakeWordModel || "auto")) : "Starting PipeWire listener…")
                    : "Off — zero mic usage and zero API calls while disabled.")

            headerRight: [
                Rectangle {
                    implicitWidth: wwStRow.implicitWidth + 14
                    implicitHeight: 22
                    radius: 11
                    color: VoiceService.wakeWordError.length > 0
                        ? Theme.alpha(Theme.red, 0.18)
                        : (VoiceService.wakeWordEnabled ? Theme.alpha(Theme.green, 0.18) : Theme.surfaceChip)

                    Row {
                        id: wwStRow
                        anchors.centerIn: parent
                        spacing: 5
                        Rectangle {
                            width: 6
                            height: 6
                            radius: 3
                            anchors.verticalCenter: parent.verticalCenter
                            color: VoiceService.wakeWordError.length > 0
                                ? Theme.red
                                : (VoiceService.wakeWordEnabled ? Theme.green : Theme.textMuted)
                        }
                        Text {
                            text: VoiceService.wakeWordEnabled ? "Listening" : "Off"
                            color: VoiceService.wakeWordError.length > 0
                                ? Theme.red
                                : (VoiceService.wakeWordEnabled ? Theme.green : Theme.textMuted)
                            font.family: Theme.fontUI
                            font.pixelSize: 10
                            font.weight: Font.DemiBold
                        }
                    }
                },
                SettingsToggle {
                    checked: VoiceService.wakeWordEnabled
                    accentColor: Theme.cyan
                    onToggled: VoiceService.toggleWakeWord()
                }
            ]

            SettingsSlider {
                label: "Detection Threshold"
                hint: "Lower triggers more easily; higher avoids false wakes."
                from: 0.20
                to: 0.80
                stepSize: 0.05
                value: page.wakeThreshold
                valueText: page.wakeThreshold.toFixed(2)
                accentColor: Theme.cyan
                onValueEdited: v => page.wakeThreshold = v
            }

            Rectangle { Layout.fillWidth: true; Layout.preferredHeight: 1; color: Theme.hairline }

            SettingsSlider {
                label: "Trigger Cooldown"
                hint: "Minimum pause before the wake word can fire again."
                from: 1.0
                to: 5.0
                stepSize: 0.5
                value: page.wakeCooldown
                valueText: page.wakeCooldown.toFixed(1) + " s"
                accentColor: Theme.cyan
                onValueEdited: v => page.wakeCooldown = v
            }

            Rectangle { Layout.fillWidth: true; Layout.preferredHeight: 1; color: Theme.hairline }

            RowLayout {
                Layout.fillWidth: true
                spacing: 12

                Text {
                    Layout.preferredWidth: 145
                    text: "Custom .onnx model"
                    color: Theme.textPrimary
                    font.family: Theme.fontUI
                    font.pixelSize: 12
                    font.weight: Font.Medium
                }

                Rectangle {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 34
                    radius: 9
                    color: Theme.surfaceInset
                    border.width: 1
                    border.color: mdlIn.activeFocus
                        ? Theme.alpha(Theme.cyan, 0.55)
                        : Theme.alpha(Theme.textPrimary, 0.06)

                    TextInput {
                        id: mdlIn
                        anchors.fill: parent
                        anchors.leftMargin: 12
                        anchors.rightMargin: 10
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

                SettingsButton {
                    text: "Apply & Restart"
                    variant: "primary"
                    onClicked: page.saveConfig(true)
                }
            }
        }

        // Card 2: Live Voice Barge-In
        SettingsCard {
            title: "Live Voice Barge-In"
            subtitle: "Controls how loudly you must speak to interrupt NOVA mid-sentence (saved to voice_config.json)."

            headerRight: [
                Rectangle {
                    implicitWidth: presetRow.implicitWidth + 6
                    implicitHeight: 28
                    radius: 8
                    color: Theme.surfaceInset
                    border.width: 1
                    border.color: Theme.alpha(Theme.textPrimary, 0.06)

                    Row {
                        id: presetRow
                        anchors.centerIn: parent
                        spacing: 2

                        Repeater {
                            model: [
                                { label: "Quiet",       rms: 0.032, frames: 3 },
                                { label: "Balanced",    rms: 0.048, frames: 4 },
                                { label: "Fan / Noisy", rms: 0.062, frames: 5 }
                            ]

                            delegate: Rectangle {
                                required property var modelData
                                readonly property bool active: Math.abs(page.bargeInRms - modelData.rms) < 0.002 && page.bargeInFrames === modelData.frames
                                implicitWidth: prTxt.implicitWidth + 14
                                height: 22
                                radius: 6
                                color: active ? Theme.alpha(Theme.accent, 0.22) : "transparent"
                                Behavior on color { ColorAnimation { duration: 120 } }

                                Text {
                                    id: prTxt
                                    anchors.centerIn: parent
                                    text: modelData.label
                                    color: parent.active ? Theme.accent : Theme.textMuted
                                    font.family: Theme.fontUI
                                    font.pixelSize: 10
                                    font.weight: parent.active ? Font.DemiBold : Font.Medium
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
                }
            ]

            SettingsSlider {
                label: "Speech Threshold (RMS)"
                hint: "Raise this if a fan or keyboard interrupts NOVA."
                from: 0.020
                to: 0.080
                stepSize: 0.002
                value: page.bargeInRms
                valueText: page.bargeInRms.toFixed(3)
                accentColor: Theme.accent
                onValueEdited: v => page.bargeInRms = v
            }

            Rectangle { Layout.fillWidth: true; Layout.preferredHeight: 1; color: Theme.hairline }

            SettingsSlider {
                label: "Sustained Speech"
                hint: "How long voice must stay above threshold before interrupting."
                from: 2
                to: 7
                stepSize: 1
                value: page.bargeInFrames
                valueText: (page.bargeInFrames * 20) + " ms (" + page.bargeInFrames + "f)"
                accentColor: Theme.accent
                onValueEdited: v => page.bargeInFrames = Math.round(v)
            }

            RowLayout {
                Layout.fillWidth: true
                Layout.topMargin: 2

                Text {
                    Layout.fillWidth: true
                    text: "Applies automatically on your next Live Voice session."
                    color: Theme.textDim
                    font.family: Theme.fontUI
                    font.pixelSize: 10
                }

                SettingsButton {
                    text: "Save Voice"
                    variant: "primary"
                    onClicked: page.saveConfig(false)
                }
            }
        }

        // Card 3: Computer Use & Vision
        SettingsCard {
            title: "Computer Use & Vision"
            subtitle: "Guardrails, rate budget, and Set-of-Mark accessibility preference."

            headerRight: [
                Rectangle {
                    implicitWidth: cuStRow.implicitWidth + 14
                    implicitHeight: 22
                    radius: 11
                    color: page.cuArmed ? Theme.alpha(Theme.green, 0.18) : Theme.alpha(Theme.red, 0.18)

                    Row {
                        id: cuStRow
                        anchors.centerIn: parent
                        spacing: 5
                        Rectangle {
                            width: 6
                            height: 6
                            radius: 3
                            anchors.verticalCenter: parent.verticalCenter
                            color: page.cuArmed ? Theme.green : Theme.red
                        }
                        Text {
                            text: page.cuArmed ? "Armed" : "Paused"
                            color: page.cuArmed ? Theme.green : Theme.red
                            font.family: Theme.fontUI
                            font.pixelSize: 10
                            font.weight: Font.DemiBold
                        }
                    }
                },
                SettingsToggle {
                    checked: page.cuArmed
                    accentColor: Theme.green
                    onToggled: page.toggleComputerUse()
                }
            ]

            // Rate budget slim bar
            ColumnLayout {
                Layout.fillWidth: true
                spacing: 6

                RowLayout {
                    Layout.fillWidth: true
                    Text {
                        Layout.fillWidth: true
                        text: "Action Rate Budget"
                        color: Theme.textSecondary
                        font.family: Theme.fontUI
                        font.pixelSize: 11
                        font.weight: Font.Medium
                    }
                    Text {
                        text: page.cuRemaining + " / " + page.cuMax + " remaining"
                        color: Theme.textMuted
                        font.family: Theme.fontMono
                        font.pixelSize: 10
                    }
                }

                Rectangle {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 6
                    radius: 3
                    color: Theme.trackBg

                    Rectangle {
                        height: parent.height
                        radius: 3
                        width: parent.width * page.cuRatio
                        color: page.cuRatio > 0.3 ? Theme.green : Theme.peach
                        Behavior on width { NumberAnimation { duration: 200; easing.type: Easing.OutCubic } }
                    }
                }
            }

            Rectangle { Layout.fillWidth: true; Layout.preferredHeight: 1; color: Theme.hairline }

            // AT-SPI Set-of-Mark toggle
            RowLayout {
                Layout.fillWidth: true
                spacing: 12

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 2
                    Text {
                        text: "Prefer AT-SPI Set-of-Mark element IDs"
                        color: Theme.textPrimary
                        font.family: Theme.fontUI
                        font.pixelSize: 12
                        font.weight: Font.Medium
                    }
                    Text {
                        text: "Uses numbered UI tags when toolkit-accessibility is enabled; falls back to zoom + fine grid."
                        color: Theme.textMuted
                        font.family: Theme.fontUI
                        font.pixelSize: 10
                        wrapMode: Text.Wrap
                        Layout.fillWidth: true
                    }
                }

                SettingsToggle {
                    checked: page.preferAtspi
                    accentColor: Theme.accent
                    onToggled: {
                        page.preferAtspi = !page.preferAtspi;
                        page.saveConfig(false);
                    }
                }
            }

            // Recessed Recent Audit box
            Rectangle {
                Layout.fillWidth: true
                implicitHeight: auditCol.implicitHeight + 24
                radius: 10
                color: Theme.surfaceInset
                border.width: 1
                border.color: Theme.alpha(Theme.textPrimary, 0.05)

                ColumnLayout {
                    id: auditCol
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.margins: 12
                    spacing: 6

                    Text {
                        text: "RECENT AUDIT"
                        color: Theme.textDim
                        font.family: Theme.fontUI
                        font.pixelSize: 9
                        font.weight: Font.Bold
                        font.letterSpacing: 0.7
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

                            Rectangle {
                                width: 6
                                height: 6
                                radius: 3
                                color: modelData.ok ? Theme.green : Theme.textMuted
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
}
