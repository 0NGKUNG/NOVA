import QtQuick
import QtQuick.Layouts
import "../../config"
import "../../services"

// API & Providers page: summary strip, multi-key Gemini failover pool, and other chat providers.
Flickable {
    id: page

    contentWidth: width
    contentHeight: col.implicitHeight + 48
    clip: true
    boundsBehavior: Flickable.StopAtBounds

    property var poolKeys: []
    property var providersStatus: ({ configured: ({}), masked: ({}) })
    property var testResults: ({})
    property string newLabel: ""
    property string newTier: "free"
    property string newKey: ""
    property bool showNewKey: false
    property string toastText: ""
    property bool toastError: false
    property bool loading: false

    readonly property int readyCount: {
        let n = 0;
        for (let i = 0; i < page.poolKeys.length; i++) {
            const k = page.poolKeys[i];
            if (k && k.enabled && Number(k.cooldownRemainingSec || 0) <= 0) n += 1;
        }
        return n;
    }

    readonly property var otherProviders: [
        { id: "openai",     label: "OpenAI" },
        { id: "anthropic",  label: "Anthropic" },
        { id: "groq",       label: "Groq" },
        { id: "openrouter", label: "OpenRouter" }
    ]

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

    function applyPoolResponse(res) {
        if (!res) return;
        page.poolKeys = Array.isArray(res.keys) ? res.keys : [];
        if (res.providers) page.providersStatus = res.providers;
    }

    function refreshPool() {
        page.loading = true;
        DaemonClient.apiRequest("GET", "/api/settings/gemini-pool", null, res => {
            page.loading = false;
            page.applyPoolResponse(res);
        }, err => {
            page.loading = false;
            page.showToast(err || "Failed loading Gemini pool", true);
        });
    }

    function mutatePool(payload, okMsg) {
        DaemonClient.apiRequest("POST", "/api/settings/gemini-pool", payload, res => {
            if (res && res.ok === false) {
                page.showToast(res.error || "Action failed", true);
                return;
            }
            page.applyPoolResponse(res);
            if (okMsg) page.showToast(okMsg, false);
        }, err => {
            page.showToast(err || "Request failed", true);
        });
    }

    function testKey(id) {
        const next = Object.assign({}, page.testResults);
        next[id] = { testing: true, ok: false, text: "Testing…" };
        page.testResults = next;
        DaemonClient.apiRequest("POST", "/api/settings/gemini-pool", { action: "test", id: id }, res => {
            const upd = Object.assign({}, page.testResults);
            if (res && res.ok) {
                upd[id] = { testing: false, ok: true, text: "✓ " + (res.latencyMs || 0) + " ms" };
            } else {
                upd[id] = { testing: false, ok: false, text: "✗ " + ((res && res.error) ? String(res.error).slice(0, 40) : "Failed") };
                page.refreshPool();
            }
            page.testResults = upd;
        }, err => {
            const upd = Object.assign({}, page.testResults);
            upd[id] = { testing: false, ok: false, text: "✗ " + String(err || "Error").slice(0, 40) };
            page.testResults = upd;
        });
    }

    function saveOtherSecret(providerId, secretVal) {
        DaemonClient.apiRequest("POST", "/api/chat/secrets", { provider: providerId, apiKey: secretVal }, res => {
            if (res) page.providersStatus = res;
            page.showToast(secretVal ? ("Saved " + providerId) : ("Cleared " + providerId), false);
        }, err => {
            page.showToast(err || "Failed saving key", true);
        });
    }

    function fmtCooldown(sec) {
        const s = Number(sec || 0);
        if (s <= 0) return "";
        return "Cooldown " + Math.ceil(s / 60) + "m";
    }

    Component.onCompleted: page.refreshPool()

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

        // Top 3-pill Summary Strip
        RowLayout {
            Layout.fillWidth: true
            spacing: 10

            Repeater {
                model: [
                    { dot: Theme.green, label: "Ready Keys",     value: page.readyCount + " / " + page.poolKeys.length },
                    { dot: Theme.cyan,  label: "Failover Policy", value: "Priority Order" },
                    { dot: Theme.peach, label: "Quota Cooldown",  value: "15 min auto-skip" }
                ]

                delegate: Rectangle {
                    required property var modelData
                    Layout.fillWidth: true
                    implicitHeight: 54
                    radius: 12
                    color: Theme.surfaceCard
                    border.width: 1
                    border.color: Theme.alpha(Theme.textPrimary, 0.06)

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 14
                        anchors.rightMargin: 14
                        spacing: 10

                        Rectangle {
                            width: 8
                            height: 8
                            radius: 4
                            color: modelData.dot
                        }

                        ColumnLayout {
                            spacing: 1
                            Text {
                                text: modelData.label
                                color: Theme.textMuted
                                font.family: Theme.fontUI
                                font.pixelSize: 10
                                font.weight: Font.Medium
                            }
                            Text {
                                text: modelData.value
                                color: Theme.textPrimary
                                font.family: Theme.fontUI
                                font.pixelSize: 12
                                font.weight: Font.DemiBold
                            }
                        }

                        Item { Layout.fillWidth: true }
                    }
                }
            }
        }

        // Card 1: Gemini Failover Pool
        SettingsCard {
            title: "Gemini API Failover Pool"
            subtitle: "Tried in priority order across Live Voice, Chat, Memory & Transcribe. Keys hitting 429 quota cool down automatically."

            headerRight: [
                SettingsButton {
                    text: "Reset Cooldowns"
                    compact: true
                    onClicked: page.mutatePool({ action: "reset_cooldowns" }, "Cooldowns reset")
                },
                SettingsButton {
                    icon: "󰑓"
                    compact: true
                    onClicked: page.refreshPool()
                }
            ]

            // Empty state
            Text {
                visible: page.poolKeys.length === 0 && !page.loading
                Layout.topMargin: 4
                Layout.bottomMargin: 4
                text: "No Gemini API keys in pool yet. Add a Free or Paid key below."
                color: Theme.textMuted
                font.family: Theme.fontUI
                font.pixelSize: 12
            }

            // Key rows
            Repeater {
                model: page.poolKeys

                delegate: Rectangle {
                    id: keyRow
                    required property var modelData
                    required property int index
                    readonly property var tr: page.testResults[modelData.id] || null
                    readonly property bool cooled: Number(modelData.cooldownRemainingSec || 0) > 0

                    Layout.fillWidth: true
                    implicitHeight: 62
                    radius: 11
                    color: rowHover.hovered ? Theme.surfaceSubtleCard : Theme.surfaceRecessed
                    border.width: 1
                    border.color: Theme.alpha(Theme.textPrimary, rowHover.hovered ? 0.10 : 0.05)
                    opacity: modelData.enabled ? 1.0 : 0.58
                    Behavior on color { ColorAnimation { duration: 120 } }

                    HoverHandler { id: rowHover }

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 12
                        anchors.rightMargin: 12
                        spacing: 10

                        // Circular priority badge
                        Rectangle {
                            width: 24
                            height: 24
                            radius: 12
                            color: keyRow.modelData.enabled
                                ? Theme.alpha(Theme.accent, 0.16)
                                : Theme.surfaceChip

                            Text {
                                anchors.centerIn: parent
                                text: String(keyRow.index + 1)
                                color: keyRow.modelData.enabled ? Theme.accent : Theme.textMuted
                                font.family: Theme.fontMono
                                font.pixelSize: 11
                                font.weight: Font.Bold
                            }
                        }

                        // 2-line info stack
                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 3

                            RowLayout {
                                spacing: 6

                                Text {
                                    text: keyRow.modelData.label
                                    color: Theme.textPrimary
                                    font.family: Theme.fontUI
                                    font.pixelSize: 12
                                    font.weight: Font.DemiBold
                                }

                                Rectangle {
                                    implicitWidth: tierLbl.implicitWidth + 10
                                    implicitHeight: 16
                                    radius: 8
                                    color: keyRow.modelData.tier === "paid"
                                        ? Theme.alpha(Theme.yellow, 0.18)
                                        : Theme.alpha(Theme.cyan, 0.18)

                                    Text {
                                        id: tierLbl
                                        anchors.centerIn: parent
                                        text: keyRow.modelData.tier === "paid" ? "Paid" : "Free"
                                        color: keyRow.modelData.tier === "paid" ? Theme.yellow : Theme.cyan
                                        font.family: Theme.fontUI
                                        font.pixelSize: 9
                                        font.weight: Font.Bold
                                    }
                                }

                                // Status dot pill
                                Rectangle {
                                    implicitWidth: stRow.implicitWidth + 12
                                    implicitHeight: 16
                                    radius: 8
                                    color: !keyRow.modelData.enabled
                                        ? Theme.surfaceChip
                                        : (keyRow.cooled ? Theme.alpha(Theme.peach, 0.20) : Theme.alpha(Theme.green, 0.16))

                                    Row {
                                        id: stRow
                                        anchors.centerIn: parent
                                        spacing: 4

                                        Rectangle {
                                            width: 5
                                            height: 5
                                            radius: 2.5
                                            anchors.verticalCenter: parent.verticalCenter
                                            color: !keyRow.modelData.enabled
                                                ? Theme.textMuted
                                                : (keyRow.cooled ? Theme.peach : Theme.green)
                                        }

                                        Text {
                                            text: !keyRow.modelData.enabled
                                                ? "Disabled"
                                                : (keyRow.cooled ? page.fmtCooldown(keyRow.modelData.cooldownRemainingSec) : "Ready")
                                            color: !keyRow.modelData.enabled
                                                ? Theme.textMuted
                                                : (keyRow.cooled ? Theme.peach : Theme.green)
                                            font.family: Theme.fontUI
                                            font.pixelSize: 9
                                            font.weight: Font.DemiBold
                                        }
                                    }
                                }
                            }

                            RowLayout {
                                spacing: 10
                                Text {
                                    text: keyRow.modelData.masked
                                    color: Theme.textMuted
                                    font.family: Theme.fontMono
                                    font.pixelSize: 10
                                }
                                Text {
                                    visible: keyRow.tr !== null
                                    text: keyRow.tr ? keyRow.tr.text : ""
                                    color: (keyRow.tr && keyRow.tr.ok)
                                        ? Theme.green
                                        : ((keyRow.tr && keyRow.tr.testing) ? Theme.textMuted : Theme.red)
                                    font.family: Theme.fontMono
                                    font.pixelSize: 10
                                    font.weight: Font.Medium
                                }
                            }
                        }

                        // Actions
                        SettingsButton {
                            text: "Test"
                            compact: true
                            onClicked: page.testKey(keyRow.modelData.id)
                        }

                        Row {
                            spacing: 3
                            SettingsButton {
                                text: "↑"
                                compact: true
                                enabled: keyRow.index > 0
                                onClicked: page.mutatePool({ action: "move", id: keyRow.modelData.id, delta: -1 }, "")
                            }
                            SettingsButton {
                                text: "↓"
                                compact: true
                                enabled: keyRow.index + 1 < page.poolKeys.length
                                onClicked: page.mutatePool({ action: "move", id: keyRow.modelData.id, delta: 1 }, "")
                            }
                        }

                        SettingsToggle {
                            checked: !!keyRow.modelData.enabled
                            accentColor: Theme.accent
                            onToggled: page.mutatePool({
                                action: "update",
                                id: keyRow.modelData.id,
                                enabled: !keyRow.modelData.enabled
                            }, "")
                        }

                        SettingsButton {
                            text: "×"
                            variant: "danger"
                            compact: true
                            onClicked: page.mutatePool({ action: "delete", id: keyRow.modelData.id }, "Removed key")
                        }
                    }
                }
            }

            // Clean 2-row "Add Gemini Key" sub-card
            Rectangle {
                Layout.fillWidth: true
                Layout.topMargin: 2
                implicitHeight: addCol.implicitHeight + 28
                radius: 11
                color: Theme.surfaceInset
                border.width: 1
                border.color: Theme.alpha(Theme.textPrimary, 0.06)

                ColumnLayout {
                    id: addCol
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.margins: 14
                    spacing: 10

                    Text {
                        text: "Add Gemini Key"
                        color: Theme.textSecondary
                        font.family: Theme.fontUI
                        font.pixelSize: 11
                        font.weight: Font.DemiBold
                    }

                    // Row 1: Label + Segmented Free/Paid selector
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 10

                        Rectangle {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 34
                            radius: 9
                            color: Theme.surfaceRecessed
                            border.width: 1
                            border.color: lblIn.activeFocus
                                ? Theme.alpha(Theme.accent, 0.55)
                                : Theme.alpha(Theme.textPrimary, 0.06)

                            TextInput {
                                id: lblIn
                                anchors.fill: parent
                                anchors.leftMargin: 12
                                anchors.rightMargin: 10
                                verticalAlignment: TextInput.AlignVCenter
                                color: Theme.textPrimary
                                font.family: Theme.fontUI
                                font.pixelSize: 12
                                clip: true
                                text: page.newLabel
                                onTextChanged: page.newLabel = text
                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    visible: lblIn.text.length === 0
                                    text: "Label (e.g. Personal Free #2)"
                                    color: Theme.textDim
                                    font.family: Theme.fontUI
                                    font.pixelSize: 12
                                }
                            }
                        }

                        // Segmented Free / Paid pills
                        Rectangle {
                            implicitWidth: 132
                            Layout.preferredHeight: 34
                            radius: 9
                            color: Theme.surfaceRecessed
                            border.width: 1
                            border.color: Theme.alpha(Theme.textPrimary, 0.06)

                            Row {
                                anchors.fill: parent
                                anchors.margins: 3
                                spacing: 2

                                Repeater {
                                    model: [
                                        { id: "free", label: "Free", col: Theme.cyan },
                                        { id: "paid", label: "Paid", col: Theme.yellow }
                                    ]
                                    delegate: Rectangle {
                                        required property var modelData
                                        readonly property bool sel: page.newTier === modelData.id
                                        width: 62
                                        height: 28
                                        radius: 7
                                        color: sel ? Theme.alpha(modelData.col, 0.22) : "transparent"
                                        Behavior on color { ColorAnimation { duration: 120 } }

                                        Text {
                                            anchors.centerIn: parent
                                            text: modelData.label
                                            color: parent.sel ? modelData.col : Theme.textMuted
                                            font.family: Theme.fontUI
                                            font.pixelSize: 11
                                            font.weight: parent.sel ? Font.Bold : Font.Medium
                                        }

                                        MouseArea {
                                            anchors.fill: parent
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: page.newTier = modelData.id
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // Row 2: Masked API key input + Primary Add Key button
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 10

                        Rectangle {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 34
                            radius: 9
                            color: Theme.surfaceRecessed
                            border.width: 1
                            border.color: keyIn.activeFocus
                                ? Theme.alpha(Theme.accent, 0.55)
                                : Theme.alpha(Theme.textPrimary, 0.06)

                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 12
                                anchors.rightMargin: 10
                                spacing: 8

                                TextInput {
                                    id: keyIn
                                    Layout.fillWidth: true
                                    color: Theme.textPrimary
                                    font.family: Theme.fontMono
                                    font.pixelSize: 11
                                    echoMode: page.showNewKey ? TextInput.Normal : TextInput.Password
                                    clip: true
                                    text: page.newKey
                                    onTextChanged: page.newKey = text
                                    Text {
                                        anchors.verticalCenter: parent.verticalCenter
                                        visible: keyIn.text.length === 0
                                        text: "Paste AIza… or AQ.… Gemini API key"
                                        color: Theme.textDim
                                        font.family: Theme.fontUI
                                        font.pixelSize: 11
                                    }
                                }

                                Text {
                                    text: page.showNewKey ? "󰈉" : "󰈈"
                                    color: eyeMouse.containsMouse ? Theme.textPrimary : Theme.textMuted
                                    font.family: Theme.fontIcon
                                    font.pixelSize: 14
                                    MouseArea {
                                        id: eyeMouse
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: page.showNewKey = !page.showNewKey
                                    }
                                }
                            }
                        }

                        SettingsButton {
                            text: "+ Add Key"
                            variant: "primary"
                            enabled: page.newKey.trim().length >= 8
                            onClicked: {
                                page.mutatePool({
                                    action: "add",
                                    label: page.newLabel.trim(),
                                    tier: page.newTier,
                                    key: page.newKey.trim()
                                }, "Added Gemini key");
                                page.newLabel = "";
                                page.newKey = "";
                            }
                        }
                    }
                }
            }
        }

        // Card 2: Other Chat Providers
        SettingsCard {
            title: "Other Chat Providers"
            subtitle: "Optional keys for Chat tab switching (keys stay masked and are never logged)."

            Repeater {
                model: page.otherProviders

                delegate: ColumnLayout {
                    id: provWrap
                    required property var modelData
                    required property int index
                    readonly property bool isSet: !!(page.providersStatus.configured && page.providersStatus.configured[modelData.id])
                    readonly property string maskedVal: (page.providersStatus.masked && page.providersStatus.masked[modelData.id])
                        ? String(page.providersStatus.masked[modelData.id])
                        : "Not set"

                    Layout.fillWidth: true
                    spacing: 0

                    Rectangle {
                        visible: provWrap.index > 0
                        Layout.fillWidth: true
                        Layout.preferredHeight: 1
                        color: Theme.hairline
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 48
                        spacing: 12

                        ColumnLayout {
                            Layout.preferredWidth: 148
                            spacing: 2

                            Text {
                                text: provWrap.modelData.label
                                color: Theme.textPrimary
                                font.family: Theme.fontUI
                                font.pixelSize: 12
                                font.weight: Font.DemiBold
                            }

                            RowLayout {
                                spacing: 5
                                Rectangle {
                                    width: 6
                                    height: 6
                                    radius: 3
                                    color: provWrap.isSet ? Theme.green : Theme.textDim
                                }
                                Text {
                                    text: provWrap.isSet ? provWrap.maskedVal : "Not configured"
                                    color: provWrap.isSet ? Theme.green : Theme.textDim
                                    font.family: Theme.fontMono
                                    font.pixelSize: 10
                                }
                            }
                        }

                        Rectangle {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 32
                            radius: 8
                            color: Theme.surfaceInset
                            border.width: 1
                            border.color: provInput.activeFocus
                                ? Theme.alpha(Theme.accent, 0.55)
                                : Theme.alpha(Theme.textPrimary, 0.06)

                            TextInput {
                                id: provInput
                                anchors.fill: parent
                                anchors.leftMargin: 11
                                anchors.rightMargin: 8
                                verticalAlignment: TextInput.AlignVCenter
                                echoMode: TextInput.Password
                                color: Theme.textPrimary
                                font.family: Theme.fontMono
                                font.pixelSize: 11
                                clip: true

                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    visible: provInput.text.length === 0
                                    text: "Enter new key…"
                                    color: Theme.textDim
                                    font.family: Theme.fontUI
                                    font.pixelSize: 11
                                }
                            }
                        }

                        SettingsButton {
                            text: "Save"
                            variant: "primary"
                            compact: true
                            enabled: provInput.text.trim().length > 0
                            onClicked: {
                                page.saveOtherSecret(provWrap.modelData.id, provInput.text.trim());
                                provInput.text = "";
                            }
                        }

                        SettingsButton {
                            visible: provWrap.isSet
                            text: "Clear"
                            variant: "danger"
                            compact: true
                            onClicked: page.saveOtherSecret(provWrap.modelData.id, "")
                        }
                    }
                }
            }
        }
    }
}
