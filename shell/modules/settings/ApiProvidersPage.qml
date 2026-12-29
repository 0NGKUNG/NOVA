import QtQuick
import QtQuick.Layouts
import "../../config"
import "../../services"

// API & Providers page: Ordered multi-key Gemini failover pool + other provider keys.
Flickable {
    id: page

    contentWidth: width
    contentHeight: col.implicitHeight + 36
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
                upd[id] = { testing: false, ok: true, text: "OK · " + (res.latencyMs || 0) + " ms" };
            } else {
                upd[id] = { testing: false, ok: false, text: (res && res.error) ? String(res.error).slice(0, 42) : "Failed" };
                page.refreshPool();
            }
            page.testResults = upd;
        }, err => {
            const upd = Object.assign({}, page.testResults);
            upd[id] = { testing: false, ok: false, text: String(err || "Error").slice(0, 42) };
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
        const m = Math.ceil(s / 60);
        return "Cooldown " + m + "m";
    }

    Component.onCompleted: page.refreshPool()

    ColumnLayout {
        id: col
        x: 24
        y: 18
        width: page.width - 48
        spacing: 16

        // Toast banner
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

        // Card 1: Gemini Failover Pool
        Rectangle {
            Layout.fillWidth: true
            implicitHeight: poolCol.implicitHeight + 32
            radius: Theme.radiusMd
            color: Theme.surfaceCard
            border.width: 1
            border.color: Theme.surfaceBorderSubtle

            ColumnLayout {
                id: poolCol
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
                            text: "Gemini API Failover Pool"
                            color: Theme.textPrimary
                            font.family: Theme.fontUI
                            font.pixelSize: 14
                            font.weight: Font.DemiBold
                        }
                        Text {
                            text: "Ordered priority across Live Voice, Chat, Memory & Transcribe. 429 quota hits auto-cooldown for 15m."
                            color: Theme.textMuted
                            font.family: Theme.fontUI
                            font.pixelSize: 11
                            wrapMode: Text.Wrap
                            Layout.fillWidth: true
                        }
                    }

                    Rectangle {
                        implicitWidth: resetTxt.implicitWidth + 18
                        implicitHeight: 28
                        radius: Theme.radiusSm
                        color: resetMouse.containsMouse ? Theme.islandPillHover : Theme.surfaceChip

                        Text {
                            id: resetTxt
                            anchors.centerIn: parent
                            text: "Reset Cooldowns"
                            color: Theme.textSecondary
                            font.family: Theme.fontUI
                            font.pixelSize: 11
                            font.weight: Font.Medium
                        }

                        MouseArea {
                            id: resetMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: page.mutatePool({ action: "reset_cooldowns" }, "Cooldowns reset")
                        }
                    }

                    Rectangle {
                        width: 28
                        height: 28
                        radius: Theme.radiusSm
                        color: refMouse.containsMouse ? Theme.islandPillHover : Theme.surfaceChip

                        Text {
                            anchors.centerIn: parent
                            text: "󰑓"
                            color: Theme.textSecondary
                            font.family: Theme.fontIcon
                            font.pixelSize: 13
                        }

                        MouseArea {
                            id: refMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: page.refreshPool()
                        }
                    }
                }

                // Empty state
                Text {
                    visible: page.poolKeys.length === 0 && !page.loading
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
                        implicitHeight: 48
                        radius: Theme.radiusSm
                        color: Theme.surfaceRecessed
                        border.width: 1
                        border.color: Theme.surfaceBorderSubtle
                        opacity: modelData.enabled ? 1.0 : 0.55

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 10
                            anchors.rightMargin: 10
                            spacing: 8

                            // Priority badge
                            Rectangle {
                                width: 24
                                height: 22
                                radius: Theme.radiusXs
                                color: Theme.surfaceChip

                                Text {
                                    anchors.centerIn: parent
                                    text: "#" + (keyRow.index + 1)
                                    color: Theme.textSecondary
                                    font.family: Theme.fontMono
                                    font.pixelSize: 10
                                    font.weight: Font.Bold
                                }
                            }

                            // Label + masked key
                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 1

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
                                        radius: 4
                                        color: keyRow.modelData.tier === "paid"
                                            ? Theme.alpha(Theme.yellow, 0.20)
                                            : Theme.alpha(Theme.cyan, 0.20)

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
                                }

                                RowLayout {
                                    spacing: 8
                                    Text {
                                        text: keyRow.modelData.masked
                                        color: Theme.textMuted
                                        font.family: Theme.fontMono
                                        font.pixelSize: 10
                                    }
                                    Text {
                                        visible: keyRow.tr !== null
                                        text: keyRow.tr ? keyRow.tr.text : ""
                                        color: (keyRow.tr && keyRow.tr.ok) ? Theme.green : ((keyRow.tr && keyRow.tr.testing) ? Theme.textMuted : Theme.red)
                                        font.family: Theme.fontUI
                                        font.pixelSize: 10
                                        font.weight: Font.Medium
                                    }
                                }
                            }

                            // Status pill
                            Rectangle {
                                implicitWidth: stTxt.implicitWidth + 12
                                implicitHeight: 20
                                radius: 10
                                color: !keyRow.modelData.enabled
                                    ? Theme.surfaceChip
                                    : (keyRow.cooled ? Theme.alpha(Theme.peach, 0.22) : Theme.alpha(Theme.green, 0.18))

                                Text {
                                    id: stTxt
                                    anchors.centerIn: parent
                                    text: !keyRow.modelData.enabled
                                        ? "Disabled"
                                        : (keyRow.cooled ? page.fmtCooldown(keyRow.modelData.cooldownRemainingSec) : "Ready")
                                    color: !keyRow.modelData.enabled
                                        ? Theme.textMuted
                                        : (keyRow.cooled ? Theme.peach : Theme.green)
                                    font.family: Theme.fontUI
                                    font.pixelSize: 10
                                    font.weight: Font.DemiBold
                                }
                            }

                            // Test
                            Rectangle {
                                implicitWidth: testTxt.implicitWidth + 14
                                height: 24
                                radius: Theme.radiusXs
                                color: testMouse.containsMouse ? Theme.islandPillHover : Theme.surfaceChip

                                Text {
                                    id: testTxt
                                    anchors.centerIn: parent
                                    text: "Test"
                                    color: Theme.textPrimary
                                    font.family: Theme.fontUI
                                    font.pixelSize: 10
                                    font.weight: Font.Medium
                                }

                                MouseArea {
                                    id: testMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: page.testKey(keyRow.modelData.id)
                                }
                            }

                            // Reorder up/down
                            Rectangle {
                                width: 22
                                height: 24
                                radius: Theme.radiusXs
                                color: upMouse.containsMouse ? Theme.islandPillHover : Theme.surfaceChip
                                opacity: keyRow.index > 0 ? 1.0 : 0.35

                                Text { anchors.centerIn: parent; text: "↑"; color: Theme.textSecondary; font.pixelSize: 11 }
                                MouseArea {
                                    id: upMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    enabled: keyRow.index > 0
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: page.mutatePool({ action: "move", id: keyRow.modelData.id, delta: -1 }, "")
                                }
                            }

                            Rectangle {
                                width: 22
                                height: 24
                                radius: Theme.radiusXs
                                color: dnMouse.containsMouse ? Theme.islandPillHover : Theme.surfaceChip
                                opacity: keyRow.index + 1 < page.poolKeys.length ? 1.0 : 0.35

                                Text { anchors.centerIn: parent; text: "↓"; color: Theme.textSecondary; font.pixelSize: 11 }
                                MouseArea {
                                    id: dnMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    enabled: keyRow.index + 1 < page.poolKeys.length
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: page.mutatePool({ action: "move", id: keyRow.modelData.id, delta: 1 }, "")
                                }
                            }

                            // Enable/disable toggle
                            Rectangle {
                                implicitWidth: enTxt.implicitWidth + 12
                                height: 24
                                radius: Theme.radiusXs
                                color: enMouse.containsMouse ? Theme.islandPillHover : Theme.surfaceChip

                                Text {
                                    id: enTxt
                                    anchors.centerIn: parent
                                    text: keyRow.modelData.enabled ? "On" : "Off"
                                    color: keyRow.modelData.enabled ? Theme.accent : Theme.textMuted
                                    font.family: Theme.fontUI
                                    font.pixelSize: 10
                                    font.weight: Font.DemiBold
                                }

                                MouseArea {
                                    id: enMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: page.mutatePool({
                                        action: "update",
                                        id: keyRow.modelData.id,
                                        enabled: !keyRow.modelData.enabled
                                    }, "")
                                }
                            }

                            // Delete
                            Rectangle {
                                width: 24
                                height: 24
                                radius: Theme.radiusXs
                                color: delMouse.containsMouse ? Theme.alpha(Theme.red, 0.25) : Theme.surfaceChip

                                Text {
                                    anchors.centerIn: parent
                                    text: "×"
                                    color: delMouse.containsMouse ? Theme.red : Theme.textMuted
                                    font.pixelSize: 14
                                }

                                MouseArea {
                                    id: delMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: page.mutatePool({ action: "delete", id: keyRow.modelData.id }, "Removed key")
                                }
                            }
                        }
                    }
                }

                // Divider
                Rectangle {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 1
                    color: Theme.surfaceDivider
                }

                // Add key form
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8

                    Rectangle {
                        Layout.preferredWidth: 140
                        Layout.preferredHeight: 32
                        radius: Theme.radiusSm
                        color: Theme.surfaceInset
                        border.width: 1
                        border.color: lblIn.activeFocus ? Theme.alpha(Theme.accent, 0.55) : Theme.surfaceBorderSubtle

                        TextInput {
                            id: lblIn
                            anchors.fill: parent
                            anchors.leftMargin: 10
                            anchors.rightMargin: 8
                            verticalAlignment: TextInput.AlignVCenter
                            color: Theme.textPrimary
                            font.family: Theme.fontUI
                            font.pixelSize: 11
                            clip: true
                            text: page.newLabel
                            onTextChanged: page.newLabel = text
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                visible: lblIn.text.length === 0
                                text: "Label (e.g. Free #2)"
                                color: Theme.textDim
                                font.family: Theme.fontUI
                                font.pixelSize: 11
                            }
                        }
                    }

                    // Tier pill
                    Rectangle {
                        implicitWidth: 66
                        Layout.preferredHeight: 32
                        radius: Theme.radiusSm
                        color: page.newTier === "paid"
                            ? Theme.alpha(Theme.yellow, 0.20)
                            : Theme.alpha(Theme.cyan, 0.20)

                        Text {
                            anchors.centerIn: parent
                            text: page.newTier === "paid" ? "Paid ▾" : "Free ▾"
                            color: page.newTier === "paid" ? Theme.yellow : Theme.cyan
                            font.family: Theme.fontUI
                            font.pixelSize: 11
                            font.weight: Font.DemiBold
                        }

                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: page.newTier = (page.newTier === "free" ? "paid" : "free")
                        }
                    }

                    // Key input
                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 32
                        radius: Theme.radiusSm
                        color: Theme.surfaceInset
                        border.width: 1
                        border.color: keyIn.activeFocus ? Theme.alpha(Theme.accent, 0.55) : Theme.surfaceBorderSubtle

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 10
                            anchors.rightMargin: 8
                            spacing: 6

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
                                    text: "Paste AIza… Gemini API key"
                                    color: Theme.textDim
                                    font.family: Theme.fontUI
                                    font.pixelSize: 11
                                }
                            }

                            Text {
                                text: page.showNewKey ? "󰈉" : "󰈈"
                                color: Theme.textMuted
                                font.family: Theme.fontIcon
                                font.pixelSize: 13
                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: page.showNewKey = !page.showNewKey
                                }
                            }
                        }
                    }

                    // Add button
                    Rectangle {
                        implicitWidth: 82
                        Layout.preferredHeight: 32
                        radius: Theme.radiusSm
                        color: page.newKey.trim().length >= 8 ? Theme.accent : Theme.surfaceChip

                        Text {
                            anchors.centerIn: parent
                            text: "Add Key"
                            color: page.newKey.trim().length >= 8 ? Theme.textOnAccent : Theme.textMuted
                            font.family: Theme.fontUI
                            font.pixelSize: 11
                            font.weight: Font.Bold
                        }

                        MouseArea {
                            anchors.fill: parent
                            enabled: page.newKey.trim().length >= 8
                            cursorShape: Qt.PointingHandCursor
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
        Rectangle {
            Layout.fillWidth: true
            implicitHeight: otherCol.implicitHeight + 32
            radius: Theme.radiusMd
            color: Theme.surfaceCard
            border.width: 1
            border.color: Theme.surfaceBorderSubtle

            ColumnLayout {
                id: otherCol
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: 16
                spacing: 10

                Text {
                    text: "Other Chat Providers"
                    color: Theme.textPrimary
                    font.family: Theme.fontUI
                    font.pixelSize: 14
                    font.weight: Font.DemiBold
                }

                Repeater {
                    model: page.otherProviders

                    delegate: RowLayout {
                        id: provRow
                        required property var modelData
                        readonly property bool isSet: !!(page.providersStatus.configured && page.providersStatus.configured[modelData.id])
                        readonly property string maskedVal: (page.providersStatus.masked && page.providersStatus.masked[modelData.id])
                            ? String(page.providersStatus.masked[modelData.id])
                            : "Not set"

                        Layout.fillWidth: true
                        spacing: 10

                        Text {
                            Layout.preferredWidth: 96
                            text: provRow.modelData.label
                            color: Theme.textPrimary
                            font.family: Theme.fontUI
                            font.pixelSize: 12
                            font.weight: Font.Medium
                        }

                        Text {
                            Layout.preferredWidth: 110
                            text: provRow.isSet ? provRow.maskedVal : "Not set"
                            color: provRow.isSet ? Theme.green : Theme.textDim
                            font.family: Theme.fontMono
                            font.pixelSize: 10
                        }

                        Rectangle {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 30
                            radius: Theme.radiusSm
                            color: Theme.surfaceInset
                            border.width: 1
                            border.color: provInput.activeFocus ? Theme.alpha(Theme.accent, 0.55) : Theme.surfaceBorderSubtle

                            TextInput {
                                id: provInput
                                anchors.fill: parent
                                anchors.leftMargin: 10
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

                        Rectangle {
                            implicitWidth: 56
                            Layout.preferredHeight: 30
                            radius: Theme.radiusSm
                            color: provInput.text.trim().length > 0 ? Theme.accent : Theme.surfaceChip

                            Text {
                                anchors.centerIn: parent
                                text: "Save"
                                color: provInput.text.trim().length > 0 ? Theme.textOnAccent : Theme.textMuted
                                font.family: Theme.fontUI
                                font.pixelSize: 11
                                font.weight: Font.Bold
                            }

                            MouseArea {
                                anchors.fill: parent
                                enabled: provInput.text.trim().length > 0
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    page.saveOtherSecret(provRow.modelData.id, provInput.text.trim());
                                    provInput.text = "";
                                }
                            }
                        }

                        Rectangle {
                            visible: provRow.isSet
                            implicitWidth: 52
                            Layout.preferredHeight: 30
                            radius: Theme.radiusSm
                            color: clrMouse.containsMouse ? Theme.alpha(Theme.red, 0.22) : Theme.surfaceChip

                            Text {
                                anchors.centerIn: parent
                                text: "Clear"
                                color: clrMouse.containsMouse ? Theme.red : Theme.textSecondary
                                font.family: Theme.fontUI
                                font.pixelSize: 11
                            }

                            MouseArea {
                                id: clrMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: page.saveOtherSecret(provRow.modelData.id, "")
                            }
                        }
                    }
                }
            }
        }
    }
}
