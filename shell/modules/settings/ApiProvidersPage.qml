import QtQuick
import QtQuick.Layouts
import "../../config"
import "../../services"

// API & Providers page: grouped Gemini failover pool and expandable chat provider rows.
Flickable {
    id: page

    contentWidth: width
    contentHeight: col.implicitHeight + 48
    clip: true
    boundsBehavior: Flickable.StopAtBounds

    property var poolKeys: []
    property var providersStatus: ({ configured: ({}), masked: ({}) })
    property var testResults: ({})
    property bool composerOpen: false
    property string newLabel: ""
    property string newTier: "free"
    property string newKey: ""
    property bool showNewKey: false
    property string editingProvider: ""
    property bool showProvKey: false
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
        { id: "openai",     label: "OpenAI",     tag: "OA", tint: Theme.teal },
        { id: "anthropic",  label: "Anthropic",  tag: "AN", tint: Theme.peach },
        { id: "groq",       label: "Groq",       tag: "GQ", tint: Theme.yellow },
        { id: "openrouter", label: "OpenRouter", tag: "OR", tint: Theme.lavender }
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

    function mutatePool(payload, okMsg, closeComposer) {
        DaemonClient.apiRequest("POST", "/api/settings/gemini-pool", payload, res => {
            if (res && res.ok === false) {
                page.showToast(res.error || "Action failed", true);
                return;
            }
            page.applyPoolResponse(res);
            if (closeComposer) {
                page.composerOpen = false;
                page.newLabel = "";
                page.newKey = "";
                page.showNewKey = false;
            }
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
                upd[id] = { testing: false, ok: false, text: "✗ " + ((res && res.error) ? String(res.error).slice(0, 42) : "Failed") };
                page.refreshPool();
            }
            page.testResults = upd;
        }, err => {
            const upd = Object.assign({}, page.testResults);
            upd[id] = { testing: false, ok: false, text: "✗ " + String(err || "Error").slice(0, 42) };
            page.testResults = upd;
        });
    }

    function saveOtherSecret(providerId, secretVal) {
        DaemonClient.apiRequest("POST", "/api/chat/secrets", { provider: providerId, apiKey: secretVal }, res => {
            if (res) page.providersStatus = res;
            page.editingProvider = "";
            page.showProvKey = false;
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
        width: Math.max(320, Math.min(page.width - 64, 880))
        x: 32
        y: 24
        spacing: 24

        // Toast pill banner
        Rectangle {
            visible: page.toastText.length > 0
            Layout.fillWidth: true
            Layout.preferredHeight: 38
            radius: 10
            color: page.toastError ? Theme.surfaceErrorBg : Theme.alpha(Theme.textPrimary, 0.08)
            border.width: 1
            border.color: page.toastError ? Theme.alpha(Theme.red, 0.35) : Theme.alpha(Theme.textPrimary, 0.22)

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

        // Section 1: Gemini Failover Pool
        SettingsGroup {
            title: "Gemini API Failover Pool"
            icon: "󰌆"
            iconTint: Theme.yellow
            badgeText: page.readyCount + " / " + page.poolKeys.length + " ready"
            badgeColor: page.readyCount > 0 ? Theme.green : Theme.peach
            subtitle: "Tried in priority order across Live Voice, Chat, Memory & Transcribe. Keys hitting 429 quota cool down automatically for 15 min."

            headerRight: [
                SettingsButton {
                    text: "Reset cooldowns"
                    variant: "ghost"
                    compact: true
                    visible: page.poolKeys.length > 0
                    onClicked: page.mutatePool({ action: "reset_cooldowns" }, "Cooldowns reset", false)
                },
                SettingsButton {
                    icon: "󰑓"
                    variant: "ghost"
                    compact: true
                    onClicked: page.refreshPool()
                },
                SettingsButton {
                    text: page.composerOpen ? "Cancel" : "+ Add key"
                    variant: page.composerOpen ? "subtle" : "primary"
                    compact: true
                    onClicked: {
                        page.composerOpen = !page.composerOpen;
                        if (!page.composerOpen) {
                            page.newLabel = "";
                            page.newKey = "";
                            page.showNewKey = false;
                        }
                    }
                }
            ]

            // Empty state row
            Rectangle {
                visible: page.poolKeys.length === 0 && !page.loading
                Layout.fillWidth: true
                implicitHeight: 58
                color: "transparent"

                Text {
                    anchors.centerIn: parent
                    text: "No Gemini keys configured yet. Add a Free or Paid key below to enable failover."
                    color: Theme.textSubtle
                    font.family: Theme.fontUI
                    font.pixelSize: 12
                }
            }

            // Pool key rows
            Repeater {
                model: page.poolKeys

                delegate: Rectangle {
                    id: keyRow
                    required property var modelData
                    required property int index
                    readonly property var tr: page.testResults[modelData.id] || null
                    readonly property bool cooled: Number(modelData.cooldownRemainingSec || 0) > 0

                    Layout.fillWidth: true
                    implicitHeight: 64
                    color: rowHover.hovered ? Theme.alpha(Theme.textPrimary, 0.03) : "transparent"
                    opacity: modelData.enabled ? 1.0 : 0.52

                    Behavior on color { ColorAnimation { duration: 120; easing.type: Easing.OutCubic } }

                    HoverHandler { id: rowHover }

                    // Top inset hairline divider
                    Rectangle {
                        visible: keyRow.index > 0
                        anchors.top: parent.top
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.leftMargin: 16
                        anchors.rightMargin: 16
                        height: 1
                        color: Theme.hairline
                    }

                    RowLayout {
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.leftMargin: 16
                        anchors.rightMargin: 16
                        spacing: 12

                        // Circular priority badge
                        Rectangle {
                            width: 24
                            height: 24
                            radius: 12
                            color: keyRow.modelData.enabled
                                ? Theme.alpha(Theme.textPrimary, 0.11)
                                : Theme.alpha(Theme.textPrimary, 0.05)

                            Text {
                                anchors.centerIn: parent
                                text: String(keyRow.index + 1)
                                color: keyRow.modelData.enabled ? Theme.textPrimary : Theme.textFeedMuted
                                font.family: Theme.fontMono
                                font.pixelSize: 11
                                font.weight: Font.Bold
                            }
                        }

                        // 2-line key info stack
                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 3

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 8

                                Text {
                                    text: String(keyRow.modelData.label || "Untitled Key")
                                    color: Theme.textPrimary
                                    font.family: Theme.fontUI
                                    font.pixelSize: 13
                                    font.weight: Font.DemiBold
                                    elide: Text.ElideRight
                                    Layout.maximumWidth: 260
                                }

                                // Tier pill (System-tab pastel tint)
                                Rectangle {
                                    readonly property bool isPaid: keyRow.modelData.tier === "paid"
                                    implicitWidth: tierLbl.implicitWidth + 12
                                    implicitHeight: 18
                                    radius: 9
                                    color: isPaid
                                        ? Theme.alpha(Theme.yellow, 0.15)
                                        : Theme.alpha(Theme.cyan, 0.14)

                                    Text {
                                        id: tierLbl
                                        anchors.centerIn: parent
                                        text: parent.isPaid ? "Paid" : "Free"
                                        color: parent.isPaid ? Theme.yellow : Theme.cyan
                                        font.family: Theme.fontUI
                                        font.pixelSize: 10
                                        font.weight: Font.DemiBold
                                    }
                                }

                                // Status dot + label
                                RowLayout {
                                    spacing: 5

                                    Rectangle {
                                        width: 6
                                        height: 6
                                        radius: 3
                                        color: !keyRow.modelData.enabled
                                            ? Theme.textFeedMuted
                                            : (keyRow.cooled ? Theme.peach : Theme.green)
                                    }

                                    Text {
                                        text: !keyRow.modelData.enabled
                                            ? "Disabled"
                                            : (keyRow.cooled ? page.fmtCooldown(keyRow.modelData.cooldownRemainingSec) : "Ready")
                                        color: !keyRow.modelData.enabled
                                            ? Theme.textFeedMuted
                                            : (keyRow.cooled ? Theme.peach : Theme.green)
                                        font.family: Theme.fontUI
                                        font.pixelSize: 11
                                        font.weight: Font.Medium
                                    }
                                }

                                Item { Layout.fillWidth: true }
                            }

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 10

                                Text {
                                    text: String(keyRow.modelData.masked || "")
                                    color: Theme.textFeedMuted
                                    font.family: Theme.fontMono
                                    font.pixelSize: 11
                                }

                                Text {
                                    visible: keyRow.tr !== null
                                    text: keyRow.tr ? keyRow.tr.text : ""
                                    color: (keyRow.tr && keyRow.tr.ok)
                                        ? Theme.green
                                        : ((keyRow.tr && keyRow.tr.testing) ? Theme.textSubtle : Theme.red)
                                    font.family: Theme.fontMono
                                    font.pixelSize: 11
                                    font.weight: Font.Medium
                                    elide: Text.ElideRight
                                }

                                Item { Layout.fillWidth: true }
                            }
                        }

                        // Sleek right control cluster
                        RowLayout {
                            Layout.alignment: Qt.AlignVCenter
                            spacing: 8

                            SettingsButton {
                                text: "Test"
                                variant: "subtle"
                                compact: true
                                onClicked: page.testKey(keyRow.modelData.id)
                            }

                            // Unified reorder stepper pill (▲│▼)
                            Rectangle {
                                implicitWidth: 50
                                implicitHeight: 28
                                radius: 7
                                color: Theme.alpha(Theme.textPrimary, 0.06)
                                border.width: 1
                                border.color: Theme.alpha(Theme.textPrimary, 0.08)

                                Row {
                                    anchors.fill: parent

                                    Item {
                                        width: 24
                                        height: parent.height
                                        readonly property bool canUp: keyRow.index > 0

                                        Rectangle {
                                            anchors.fill: parent
                                            anchors.margins: 2
                                            radius: 5
                                            color: (parent.canUp && upMouse.containsMouse)
                                                ? Theme.alpha(Theme.textPrimary, 0.10)
                                                : "transparent"
                                        }

                                        Text {
                                            anchors.centerIn: parent
                                            text: "▲"
                                            color: parent.canUp
                                                ? (upMouse.containsMouse ? Theme.textPrimary : Theme.textSubtext0)
                                                : Theme.textDim
                                            font.family: Theme.fontUI
                                            font.pixelSize: 8
                                        }

                                        MouseArea {
                                            id: upMouse
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            enabled: parent.canUp
                                            cursorShape: parent.canUp ? Qt.PointingHandCursor : Qt.ArrowCursor
                                            onClicked: page.mutatePool({ action: "move", id: keyRow.modelData.id, delta: -1 }, "", false)
                                        }
                                    }

                                    Rectangle {
                                        width: 1
                                        height: 14
                                        anchors.verticalCenter: parent.verticalCenter
                                        color: Theme.hairline
                                    }

                                    Item {
                                        width: 25
                                        height: parent.height
                                        readonly property bool canDown: keyRow.index + 1 < page.poolKeys.length

                                        Rectangle {
                                            anchors.fill: parent
                                            anchors.margins: 2
                                            radius: 5
                                            color: (parent.canDown && downMouse.containsMouse)
                                                ? Theme.alpha(Theme.textPrimary, 0.10)
                                                : "transparent"
                                        }

                                        Text {
                                            anchors.centerIn: parent
                                            text: "▼"
                                            color: parent.canDown
                                                ? (downMouse.containsMouse ? Theme.textPrimary : Theme.textSubtext0)
                                                : Theme.textDim
                                            font.family: Theme.fontUI
                                            font.pixelSize: 8
                                        }

                                        MouseArea {
                                            id: downMouse
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            enabled: parent.canDown
                                            cursorShape: parent.canDown ? Qt.PointingHandCursor : Qt.ArrowCursor
                                            onClicked: page.mutatePool({ action: "move", id: keyRow.modelData.id, delta: 1 }, "", false)
                                        }
                                    }
                                }
                            }

                            SettingsToggle {
                                checked: !!keyRow.modelData.enabled
                                onToggled: page.mutatePool({
                                    action: "update",
                                    id: keyRow.modelData.id,
                                    enabled: !keyRow.modelData.enabled
                                }, "", false)
                            }

                            SettingsButton {
                                icon: "󰆴"
                                variant: "danger"
                                compact: true
                                onClicked: page.mutatePool({ action: "delete", id: keyRow.modelData.id }, "Removed key", false)
                            }
                        }
                    }
                }
            }

            // Collapsible inline Add Key drawer (flush inside group, zero nested card)
            Rectangle {
                visible: page.composerOpen || (page.poolKeys.length === 0 && !page.loading)
                Layout.fillWidth: true
                implicitHeight: addCol.implicitHeight + 28
                color: Theme.alpha(Theme.textPrimary, 0.025)

                Rectangle {
                    visible: page.poolKeys.length > 0
                    anchors.top: parent.top
                    anchors.left: parent.left
                    anchors.right: parent.right
                    height: 1
                    color: Theme.hairline
                }

                ColumnLayout {
                    id: addCol
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.leftMargin: 16
                    anchors.rightMargin: 16
                    anchors.topMargin: 14
                    spacing: 10

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 10

                        // Label input
                        Rectangle {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 34
                            radius: 8
                            color: Theme.alpha(Theme.textPrimary, 0.05)
                            border.width: 1
                            border.color: lblIn.activeFocus
                                ? Theme.alpha(Theme.textPrimary, 0.36)
                                : Theme.alpha(Theme.textPrimary, 0.09)

                            TextInput {
                                id: lblIn
                                anchors.fill: parent
                                anchors.leftMargin: 12
                                anchors.rightMargin: 10
                                verticalAlignment: TextInput.AlignVCenter
                                color: Theme.textPrimary
                                font.family: Theme.fontUI
                                font.pixelSize: 12
                                selectByMouse: true
                                selectionColor: Theme.selectionBg
                                selectedTextColor: Theme.textPrimary
                                clip: true
                                text: page.newLabel
                                onTextChanged: page.newLabel = text

                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    visible: lblIn.text.length === 0
                                    text: "Label (e.g. Personal Free #2)"
                                    color: Theme.textFeedMuted
                                    font.family: Theme.fontUI
                                    font.pixelSize: 12
                                }
                            }
                        }

                        // Segmented Free / Paid tier control (System-tab pastel tint)
                        SettingsSegmented {
                            currentValue: page.newTier
                            model: [
                                { id: "free", label: "Free", accent: Theme.cyan },
                                { id: "paid", label: "Paid", accent: Theme.yellow }
                            ]
                            onSelected: id => page.newTier = id
                        }
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 10

                        // Masked API key input
                        Rectangle {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 34
                            radius: 8
                            color: Theme.alpha(Theme.textPrimary, 0.05)
                            border.width: 1
                            border.color: keyIn.activeFocus
                                ? Theme.alpha(Theme.textPrimary, 0.36)
                                : Theme.alpha(Theme.textPrimary, 0.09)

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
                                    font.pixelSize: 12
                                    echoMode: page.showNewKey ? TextInput.Normal : TextInput.Password
                                    selectByMouse: true
                                    selectionColor: Theme.selectionBg
                                    selectedTextColor: Theme.textPrimary
                                    clip: true
                                    text: page.newKey
                                    onTextChanged: page.newKey = text

                                    Text {
                                        anchors.verticalCenter: parent.verticalCenter
                                        visible: keyIn.text.length === 0
                                        text: "Paste AIza… or AQ.… Gemini API key"
                                        color: Theme.textFeedMuted
                                        font.family: Theme.fontUI
                                        font.pixelSize: 12
                                    }
                                }

                                Text {
                                    text: page.showNewKey ? "󰈉" : "󰈈"
                                    color: eyeMouse.containsMouse ? Theme.textPrimary : Theme.textSubtle
                                    font.family: Theme.fontIcon
                                    font.pixelSize: 15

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
                            text: "Save key"
                            variant: "primary"
                            enabled: page.newKey.trim().length >= 8
                            onClicked: page.mutatePool({
                                action: "add",
                                label: page.newLabel.trim(),
                                tier: page.newTier,
                                key: page.newKey.trim()
                            }, "Added Gemini key", true)
                        }
                    }
                }
            }
        }

        // Section 2: Other Chat Providers
        SettingsGroup {
            title: "Other Chat Providers"
            icon: "󰒋"
            iconTint: Theme.teal
            subtitle: "Optional API keys for switching models in the Chat tab. Keys are stored masked and never logged."

            Repeater {
                model: page.otherProviders

                delegate: ColumnLayout {
                    id: provWrap
                    required property var modelData
                    required property int index
                    readonly property bool isSet: !!(page.providersStatus.configured && page.providersStatus.configured[modelData.id])
                    readonly property string maskedVal: (page.providersStatus.masked && page.providersStatus.masked[modelData.id])
                        ? String(page.providersStatus.masked[modelData.id])
                        : ""
                    readonly property bool isEditing: page.editingProvider === modelData.id

                    Layout.fillWidth: true
                    spacing: 0

                    Rectangle {
                        id: provMainRow
                        Layout.fillWidth: true
                        implicitHeight: 58
                        color: provHover.hovered ? Theme.alpha(Theme.textPrimary, 0.03) : "transparent"

                        Behavior on color { ColorAnimation { duration: 120; easing.type: Easing.OutCubic } }

                        HoverHandler { id: provHover }

                        Rectangle {
                            visible: provWrap.index > 0
                            anchors.top: parent.top
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.leftMargin: 16
                            anchors.rightMargin: 16
                            height: 1
                            color: Theme.hairline
                        }

                        RowLayout {
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            anchors.leftMargin: 16
                            anchors.rightMargin: 16
                            spacing: 12

                            // Tinted provider monogram badge
                            Rectangle {
                                width: 28
                                height: 28
                                radius: 7
                                color: Theme.alpha(provWrap.modelData.tint, 0.14)
                                border.width: 1
                                border.color: Theme.alpha(provWrap.modelData.tint, 0.22)

                                Text {
                                    anchors.centerIn: parent
                                    text: provWrap.modelData.tag
                                    color: provWrap.modelData.tint
                                    font.family: Theme.fontMono
                                    font.pixelSize: 10
                                    font.weight: Font.Bold
                                }
                            }

                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 2

                                Text {
                                    Layout.fillWidth: true
                                    text: provWrap.modelData.label
                                    color: Theme.textPrimary
                                    font.family: Theme.fontUI
                                    font.pixelSize: 13
                                    font.weight: Font.Medium
                                    elide: Text.ElideRight
                                }

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 6

                                    Rectangle {
                                        width: 6
                                        height: 6
                                        radius: 3
                                        color: provWrap.isSet ? Theme.green : Theme.textFeedMuted
                                    }

                                    Text {
                                        text: provWrap.isSet ? ("Configured · " + provWrap.maskedVal) : "Not configured"
                                        color: provWrap.isSet ? Theme.green : Theme.textFeedMuted
                                        font.family: provWrap.isSet ? Theme.fontMono : Theme.fontUI
                                        font.pixelSize: 11
                                    }

                                    Item { Layout.fillWidth: true }
                                }
                            }

                            Row {
                                Layout.alignment: Qt.AlignVCenter
                                spacing: 6

                                SettingsButton {
                                    text: provWrap.isEditing ? "Cancel" : (provWrap.isSet ? "Update" : "Configure")
                                    variant: provWrap.isEditing ? "ghost" : "subtle"
                                    compact: true
                                    onClicked: {
                                        if (provWrap.isEditing) {
                                            page.editingProvider = "";
                                            page.showProvKey = false;
                                        } else {
                                            page.editingProvider = provWrap.modelData.id;
                                            page.showProvKey = false;
                                        }
                                    }
                                }

                                SettingsButton {
                                    visible: provWrap.isSet && !provWrap.isEditing
                                    icon: "󰆴"
                                    variant: "danger"
                                    compact: true
                                    onClicked: page.saveOtherSecret(provWrap.modelData.id, "")
                                }
                            }
                        }
                    }

                    // Expandable inline editor row
                    Item {
                        visible: provWrap.isEditing
                        Layout.fillWidth: true
                        implicitHeight: 50

                        RowLayout {
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.top: parent.top
                            anchors.leftMargin: 16
                            anchors.rightMargin: 16
                            anchors.topMargin: 2
                            spacing: 10

                            Rectangle {
                                Layout.fillWidth: true
                                Layout.preferredHeight: 34
                                radius: 8
                                color: Theme.alpha(Theme.textPrimary, 0.05)
                                border.width: 1
                                border.color: provInput.activeFocus
                                    ? Theme.alpha(Theme.textPrimary, 0.36)
                                    : Theme.alpha(Theme.textPrimary, 0.09)

                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: 12
                                    anchors.rightMargin: 10
                                    spacing: 8

                                    TextInput {
                                        id: provInput
                                        Layout.fillWidth: true
                                        color: Theme.textPrimary
                                        font.family: Theme.fontMono
                                        font.pixelSize: 12
                                        echoMode: page.showProvKey ? TextInput.Normal : TextInput.Password
                                        selectByMouse: true
                                        selectionColor: Theme.selectionBg
                                        selectedTextColor: Theme.textPrimary
                                        clip: true
                                        onVisibleChanged: {
                                            if (!visible) text = "";
                                        }

                                        Text {
                                            anchors.verticalCenter: parent.verticalCenter
                                            visible: provInput.text.length === 0
                                            text: "Paste " + provWrap.modelData.label + " API key…"
                                            color: Theme.textFeedMuted
                                            font.family: Theme.fontUI
                                            font.pixelSize: 12
                                        }
                                    }

                                    Text {
                                        text: page.showProvKey ? "󰈉" : "󰈈"
                                        color: provEyeMouse.containsMouse ? Theme.textPrimary : Theme.textSubtle
                                        font.family: Theme.fontIcon
                                        font.pixelSize: 15

                                        MouseArea {
                                            id: provEyeMouse
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: page.showProvKey = !page.showProvKey
                                        }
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
                        }
                    }
                }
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
