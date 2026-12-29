import QtQuick
import QtQuick.Layouts
import "../../config"
import "../../services"

// Voice & Vision page: grouped Wake Word, Live Voice Barge-In, and Computer Use controls.
Flickable {
    id: page

    contentWidth: width
    contentHeight: col.implicitHeight + 48
    clip: true
    boundsBehavior: Flickable.StopAtBounds

    signal navigateRequested(string pageId, string subId)

    property bool _barReady: false
    property real bargeInRms: 0.048
    property int bargeInFrames: 4
    property real wakeThreshold: 0.40
    property real wakeCooldown: 2.5
    property string wakeModel: ""
    property bool preferAtspi: false

    property bool wakeDirty: false
    property bool voiceDirty: false
    property bool loadingConfig: false

    property bool cuArmed: true
    property int cuRemaining: 0
    property int cuMax: 0
    property var cuAudit: []
    property string toastText: ""
    property bool toastError: false

    readonly property real cuRatio: page.cuMax > 0 ? Math.max(0, Math.min(1, page.cuRemaining / page.cuMax)) : 0

    readonly property string activePresetId: {
        if (Math.abs(page.bargeInRms - 0.032) < 0.001 && page.bargeInFrames === 3) return "quiet";
        if (Math.abs(page.bargeInRms - 0.048) < 0.001 && page.bargeInFrames === 4) return "balanced";
        if (Math.abs(page.bargeInRms - 0.062) < 0.001 && page.bargeInFrames === 5) return "noisy";
        return "";
    }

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
        page.loadingConfig = true;
        if (cfg.bargeInRms !== undefined) page.bargeInRms = Number(cfg.bargeInRms);
        if (cfg.bargeInFrames !== undefined) page.bargeInFrames = Math.round(Number(cfg.bargeInFrames));
        if (cfg.wakeWordThreshold !== undefined) page.wakeThreshold = Number(cfg.wakeWordThreshold);
        if (cfg.wakeWordCooldownSec !== undefined) page.wakeCooldown = Number(cfg.wakeWordCooldownSec);
        if (cfg.wakeWordModel !== undefined) page.wakeModel = String(cfg.wakeWordModel || "");
        if (cfg.preferAtspiMarks !== undefined) page.preferAtspi = !!cfg.preferAtspiMarks;
        page.wakeDirty = false;
        page.voiceDirty = false;
        page.loadingConfig = false;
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
            else {
                page.wakeDirty = false;
                page.voiceDirty = false;
            }
            if (restartWake) VoiceService.restartWakeWordIfRunning();
            page.showToast(restartWake ? "Saved & applied to Wake Word" : "Saved — applies on next Live session", false);
        }, err => page.showToast(err || "Save failed", true));
    }

    function applyPreset(presetId) {
        if (presetId === "quiet") {
            page.bargeInRms = 0.032;
            page.bargeInFrames = 3;
        } else if (presetId === "balanced") {
            page.bargeInRms = 0.048;
            page.bargeInFrames = 4;
        } else if (presetId === "noisy") {
            page.bargeInRms = 0.062;
            page.bargeInFrames = 5;
        } else {
            return;
        }
        page.saveConfig(false);
    }

    function toggleComputerUse() {
        const endpoint = page.cuArmed ? "/api/computer-use/stop" : "/api/computer-use/resume";
        DaemonClient.apiRequest("POST", endpoint, {}, () => {
            page.refreshAll();
            page.showToast(page.cuArmed ? "Computer Use paused" : "Computer Use armed", false);
        }, err => page.showToast(err || "Toggle failed", true));
    }

    Component.onCompleted: {
        page.refreshAll();
        Qt.callLater(() => page._barReady = true);
    }

    ColumnLayout {
        id: col
        width: Math.max(320, page.width - 64)
        x: 32
        y: 24
        spacing: 24

        // Toast pill banner
        Rectangle {
            visible: page.toastText.length > 0
            Layout.fillWidth: true
            Layout.preferredHeight: 38
            radius: 10
            color: page.toastError ? Theme.surfaceErrorBg : Theme.alpha(Theme.textPrimary, 0.09)

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 14
                anchors.rightMargin: 14
                spacing: 8

                Text {
                    text: page.toastError ? "󰅙" : "󰄬"
                    color: page.toastError ? Theme.red : Theme.textPrimary
                    font.family: Theme.fontIcon
                    font.pixelSize: 14
                }

                Text {
                    Layout.fillWidth: true
                    text: page.toastText
                    color: page.toastError ? Theme.red : Theme.textPrimary
                    font.family: Theme.fontUI
                    font.pixelSize: 12
                    font.weight: Font.Medium
                    elide: Text.ElideRight
                }
            }
        }

        // Section 1: Offline Wake Word
        SettingsGroup {
            title: "Offline Wake Word"
            badgeText: VoiceService.wakeWordError.length > 0
                ? "Error"
                : (VoiceService.wakeWordEnabled ? "Listening" : "Off")
            badgeColor: VoiceService.wakeWordError.length > 0
                ? Theme.red
                : (VoiceService.wakeWordEnabled ? Theme.green : Theme.textFeedMuted)

            SettingsRow {
                showDivider: false
                title: "Enable Offline Wake Word"
                subtitle: {
                    if (VoiceService.wakeWordError.length > 0) return VoiceService.wakeWordError;
                    if (!VoiceService.wakeWordEnabled) return "Off — zero mic usage and zero API calls while disabled.";
                    if (!VoiceService.wakeWordReady) return "Starting PipeWire listener…";
                    const m = String(VoiceService.wakeWordModel || "auto");
                    const label = m.indexOf("/") !== -1 ? m.split("/").pop() : m;
                    return "Listening locally via PipeWire · " + label;
                }

                SettingsToggle {
                    checked: VoiceService.wakeWordEnabled
                    onToggled: VoiceService.toggleWakeWord()
                }
            }

            SettingsSlider {
                label: "Detection Threshold"
                hint: "Lower triggers more easily; higher avoids false wakes."
                from: 0.20
                to: 0.80
                stepSize: 0.05
                value: page.wakeThreshold
                valueText: page.wakeThreshold.toFixed(2)
                onValueEdited: v => {
                    page.wakeThreshold = v;
                    page.wakeDirty = true;
                }
            }

            SettingsSlider {
                label: "Trigger Cooldown"
                hint: "Minimum pause before the wake word can fire again."
                from: 1.0
                to: 5.0
                stepSize: 0.5
                value: page.wakeCooldown
                valueText: page.wakeCooldown.toFixed(1) + " s"
                onValueEdited: v => {
                    page.wakeCooldown = v;
                    page.wakeDirty = true;
                }
            }

            SettingsRow {
                title: "Custom .onnx Model"
                subtitle: "Leave blank for auto (hey_nova.onnx → hey_jarvis)."

                Rectangle {
                    Layout.preferredWidth: 250
                    Layout.preferredHeight: 34
                    radius: 8
                    color: mdlIn.activeFocus
                        ? Theme.alpha(Theme.textPrimary, 0.11)
                        : Theme.alpha(Theme.textPrimary, 0.06)

                    Behavior on color { ColorAnimation { duration: 120 } }

                    TextInput {
                        id: mdlIn
                        anchors.fill: parent
                        anchors.leftMargin: 11
                        anchors.rightMargin: 10
                        verticalAlignment: TextInput.AlignVCenter
                        color: Theme.textPrimary
                        font.family: Theme.fontMono
                        font.pixelSize: 12
                        selectByMouse: true
                        selectionColor: Theme.selectionBg
                        selectedTextColor: Theme.textPrimary
                        clip: true
                        text: page.wakeModel
                        onTextChanged: {
                            if (!page.loadingConfig && text !== page.wakeModel) {
                                page.wakeModel = text;
                                page.wakeDirty = true;
                            }
                        }

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            visible: mdlIn.text.length === 0
                            text: "Auto-detect model"
                            color: Theme.textFeedMuted
                            font.family: Theme.fontUI
                            font.pixelSize: 12
                        }
                    }
                }
            }

            // Footer action bar
            Rectangle {
                Layout.fillWidth: true
                implicitHeight: 50
                color: "transparent"

                Rectangle {
                    anchors.top: parent.top
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.leftMargin: 16
                    anchors.rightMargin: 16
                    height: 1
                    color: Theme.hairline
                }

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 16
                    anchors.rightMargin: 16
                    spacing: 12

                    Text {
                        Layout.fillWidth: true
                        text: "Restarts the local wake-word listener if currently running."
                        color: Theme.textFeedMuted
                        font.family: Theme.fontUI
                        font.pixelSize: 11
                    }

                    SettingsButton {
                        text: "Apply & Restart"
                        variant: page.wakeDirty ? "primary" : "subtle"
                        compact: true
                        onClicked: page.saveConfig(true)
                    }
                }
            }
        }

        // Section 2: Live Voice Barge-In
        SettingsGroup {
            title: "Live Voice Barge-In"
            subtitle: "Controls how loudly you must speak to interrupt NOVA mid-sentence (persisted to voice_config.json)."

            SettingsRow {
                showDivider: false
                title: "Environment Preset"
                subtitle: "Quick acoustic profile for quiet rooms or fan/keyboard noise."

                SettingsSegmented {
                    compact: true
                    currentValue: page.activePresetId
                    model: [
                        { id: "quiet",    label: "Quiet" },
                        { id: "balanced", label: "Balanced" },
                        { id: "noisy",    label: "Fan / Noisy" }
                    ]
                    onSelected: id => page.applyPreset(id)
                }
            }

            SettingsSlider {
                label: "Speech Threshold (RMS)"
                hint: "Raise this if a fan or keyboard interrupts NOVA."
                from: 0.020
                to: 0.080
                stepSize: 0.002
                value: page.bargeInRms
                valueText: page.bargeInRms.toFixed(3)
                onValueEdited: v => {
                    page.bargeInRms = v;
                    page.voiceDirty = true;
                }
            }

            SettingsSlider {
                label: "Sustained Speech"
                hint: "How long voice must stay above threshold before interrupting."
                from: 2
                to: 7
                stepSize: 1
                value: page.bargeInFrames
                valueText: (page.bargeInFrames * 20) + " ms"
                onValueEdited: v => {
                    page.bargeInFrames = Math.round(v);
                    page.voiceDirty = true;
                }
            }

            // Footer action bar
            Rectangle {
                Layout.fillWidth: true
                implicitHeight: 50
                color: "transparent"

                Rectangle {
                    anchors.top: parent.top
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.leftMargin: 16
                    anchors.rightMargin: 16
                    height: 1
                    color: Theme.hairline
                }

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 16
                    anchors.rightMargin: 16
                    spacing: 12

                    Text {
                        Layout.fillWidth: true
                        text: "Applies automatically on your next Live Voice session."
                        color: Theme.textFeedMuted
                        font.family: Theme.fontUI
                        font.pixelSize: 11
                    }

                    SettingsButton {
                        text: "Save Changes"
                        variant: page.voiceDirty ? "primary" : "subtle"
                        compact: true
                        onClicked: page.saveConfig(false)
                    }
                }
            }
        }

        // Section 3: Computer Use & Vision
        SettingsGroup {
            title: "Computer Use & Vision"
            badgeText: page.cuArmed ? "Armed" : "Paused"
            badgeColor: page.cuArmed ? Theme.green : Theme.red

            SettingsRow {
                showDivider: false
                title: "Arm Computer Use"
                subtitle: "Allow NOVA to click, type, and navigate on screen with guardrails active."

                SettingsToggle {
                    checked: page.cuArmed
                    onToggled: page.toggleComputerUse()
                }
            }

            // Action Rate Budget aligned cleanly with the 164px slider + 74px readout rail
            SettingsRow {
                title: "Action Rate Budget"
                subtitle: "Sliding per-minute action safety limit."

                RowLayout {
                    spacing: 12

                    Rectangle {
                        Layout.preferredWidth: 164
                        Layout.preferredHeight: 6
                        radius: 3
                        color: Theme.alpha(Theme.textPrimary, 0.14)

                        Rectangle {
                            height: parent.height
                            radius: 3
                            width: parent.width * page.cuRatio
                            color: page.cuRatio > 0.3 ? Theme.textPrimary : Theme.peach
                            Behavior on width {
                                enabled: page._barReady
                                NumberAnimation { duration: 200; easing.type: Easing.OutCubic }
                            }
                        }
                    }

                    Rectangle {
                        Layout.preferredWidth: 74
                        implicitHeight: 26
                        radius: 6
                        color: Theme.alpha(Theme.textPrimary, 0.07)

                        Text {
                            anchors.centerIn: parent
                            text: page.cuRemaining + " / " + page.cuMax
                            color: Theme.textPrimary
                            font.family: Theme.fontMono
                            font.pixelSize: 11
                            font.weight: Font.DemiBold
                        }
                    }
                }
            }

            SettingsRow {
                title: "Prefer AT-SPI Set-of-Mark IDs"
                subtitle: "Uses numbered accessibility tags when toolkit-accessibility is on; falls back to zoom + fine grid."

                SettingsToggle {
                    checked: page.preferAtspi
                    onToggled: {
                        page.preferAtspi = !page.preferAtspi;
                        page.saveConfig(false);
                    }
                }
            }

            // Flush Recent Activity block inside group (no nested inset box)
            Rectangle {
                Layout.fillWidth: true
                implicitHeight: auditCol.implicitHeight + 26
                color: "transparent"

                Rectangle {
                    anchors.top: parent.top
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.leftMargin: 16
                    anchors.rightMargin: 16
                    height: 1
                    color: Theme.hairline
                }

                ColumnLayout {
                    id: auditCol
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.leftMargin: 16
                    anchors.rightMargin: 16
                    anchors.topMargin: 13
                    spacing: 7

                    Text {
                        text: "RECENT ACTIVITY"
                        color: Theme.textFeedMuted
                        font.family: Theme.fontUI
                        font.pixelSize: 10
                        font.weight: Font.Bold
                        font.letterSpacing: 0.8
                    }

                    Text {
                        visible: page.cuAudit.length === 0
                        text: "No recent computer-use actions."
                        color: Theme.textFeedMuted
                        font.family: Theme.fontUI
                        font.pixelSize: 12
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
                                color: modelData.ok ? Theme.green : Theme.textFeedMuted
                            }

                            Text {
                                Layout.fillWidth: true
                                text: String(modelData.summary || modelData.action || "")
                                color: Theme.textSubtext0
                                font.family: Theme.fontMono
                                font.pixelSize: 11
                                elide: Text.ElideRight
                            }
                        }
                    }
                }
            }
        }

        // Related Settings
        SettingsGroup {
            title: "Related Settings"

            SettingsNavRow {
                showDivider: false
                icon: "󰕾"
                title: "Sound"
                subtitle: "Default speaker, microphone, and echo cancel routing"
                onClicked: page.navigateRequested("system", "sound")
            }

            SettingsNavRow {
                icon: "󰌆"
                title: "API & Providers"
                subtitle: "Gemini failover pool and optional chat provider keys"
                onClicked: page.navigateRequested("api", "")
            }
        }
    }

    // Slim right-edge scroll indicator
    Rectangle {
        visible: page.contentHeight > page.height
        width: 4
        radius: 2
        color: Theme.alpha(Theme.textPrimary, 0.16)
        anchors.right: parent.right
        anchors.rightMargin: 4
        height: Math.max(28, page.height * (page.height / Math.max(1, page.contentHeight)))
        y: (page.contentY / Math.max(1, page.contentHeight - page.height)) * (page.height - height)
    }
}
