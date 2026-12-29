import QtQuick
import QtQuick.Layouts
import "../../config"
import "../../services"

// Memory & Privacy page (Phase C): shared memory.md CRUD, Chat/Live thread cleanup, and CU audit log.
Flickable {
    id: page

    contentWidth: width
    contentHeight: col.implicitHeight + 48
    clip: true
    boundsBehavior: Flickable.StopAtBounds

    signal navigateRequested(string pageId, string subId)

    property var facts: []
    property var recentSessions: []
    property var cuAudit: []
    property string factFilter: ""
    property bool composerOpen: false
    property string newFact: ""
    property bool confirmClear: false
    property string toastText: ""
    property bool toastError: false

    function _list(v) {
        return (v && typeof v.length === "number") ? v : [];
    }

    readonly property var filteredFacts: {
        const q = String(page.factFilter || "").trim().toLowerCase();
        const src = page._list(page.facts);
        const out = [];
        for (let i = 0; i < src.length; i++) {
            const f = String(src[i] || "");
            if (!q || f.toLowerCase().indexOf(q) !== -1) out.push(f);
        }
        return out;
    }

    Timer {
        id: toastTimer
        interval: 2800
        onTriggered: page.toastText = ""
    }

    Timer {
        id: clearConfirmTimer
        interval: 4000
        onTriggered: page.confirmClear = false
    }

    function showToast(msg, isErr) {
        page.toastText = String(msg || "");
        page.toastError = !!isErr;
        if (page.toastText.length > 0) toastTimer.restart();
    }

    function applyMemoryResponse(res) {
        if (!res) return;
        page.facts = page._list(res.facts);
        page.recentSessions = page._list(res.recentSessions);
    }

    function refreshAll() {
        DaemonClient.apiRequest("GET", "/api/chat/memory", null, res => {
            if (!page) return;
            page.applyMemoryResponse(res);
        }, err => {
            if (!page) return;
            page.showToast(err || "Failed loading memory", true);
        });

        DaemonClient.apiRequest("GET", "/api/computer-use/status", null, res => {
            if (!page) return;
            if (res) page.cuAudit = page._list(res.recentAudit).slice().reverse();
        }, null);

        ChatService.refreshChatThreads();
    }

    function addFact() {
        const clean = page.newFact.trim();
        if (!clean) return;
        DaemonClient.apiRequest("POST", "/api/chat/memory/remember", { fact: clean }, res => {
            page.applyMemoryResponse(res);
            page.newFact = "";
            page.composerOpen = false;
            page.showToast("Saved fact to memory.md", false);
        }, err => page.showToast(err || "Save failed", true));
    }

    function forgetFact(factText) {
        DaemonClient.apiRequest("POST", "/api/chat/memory/forget", { keyword: String(factText || "") }, res => {
            page.applyMemoryResponse(res);
            page.showToast("Removed memory entry", false);
        }, err => page.showToast(err || "Remove failed", true));
    }

    function clearAllFacts() {
        if (!page.confirmClear) {
            page.confirmClear = true;
            clearConfirmTimer.restart();
            return;
        }
        page.confirmClear = false;
        clearConfirmTimer.stop();
        DaemonClient.apiRequest("POST", "/api/chat/memory/clear", {}, res => {
            page.applyMemoryResponse(res);
            page.showToast("Cleared shared memory", false);
        }, err => page.showToast(err || "Clear failed", true));
    }

    Component.onCompleted: page.refreshAll()

    ColumnLayout {
        id: col
        width: Math.max(320, page.width - 64)
        x: 32
        y: 24
        spacing: 24

        // Toast banner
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

        // Group 1: Shared Memory (memory.md)
        SettingsGroup {
            title: "Shared Memory (memory.md)"
            badgeText: page._list(page.facts).length + " facts"
            badgeColor: Theme.textSecondary
            subtitle: "Facts remembered across Chat and Live Voice sessions."

            headerRight: [
                SettingsButton {
                    icon: "󰑓"
                    variant: "ghost"
                    compact: true
                    onClicked: page.refreshAll()
                },
                SettingsButton {
                    visible: page._list(page.facts).length > 0
                    text: page.confirmClear ? "Confirm clear" : "Clear all"
                    variant: "danger"
                    compact: true
                    onClicked: page.clearAllFacts()
                },
                SettingsButton {
                    text: page.composerOpen ? "Cancel" : "+ Remember"
                    variant: page.composerOpen ? "subtle" : "primary"
                    compact: true
                    onClicked: {
                        page.composerOpen = !page.composerOpen;
                        if (!page.composerOpen) page.newFact = "";
                    }
                }
            ]

            // Collapsible inline Remember drawer
            Rectangle {
                visible: page.composerOpen
                Layout.fillWidth: true
                implicitHeight: 58
                color: Theme.alpha(Theme.textPrimary, 0.03)

                RowLayout {
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.leftMargin: 16
                    anchors.rightMargin: 16
                    spacing: 10

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 34
                        radius: 8
                        color: newFactIn.activeFocus
                            ? Theme.alpha(Theme.textPrimary, 0.11)
                            : Theme.alpha(Theme.textPrimary, 0.06)

                        Behavior on color { ColorAnimation { duration: 120 } }

                        TextInput {
                            id: newFactIn
                            anchors.fill: parent
                            anchors.leftMargin: 12
                            anchors.rightMargin: 12
                            verticalAlignment: TextInput.AlignVCenter
                            color: Theme.textPrimary
                            font.family: Theme.fontUI
                            font.pixelSize: 12
                            selectByMouse: true
                            selectionColor: Theme.selectionBg
                            selectedTextColor: Theme.textPrimary
                            clip: true
                            text: page.newFact
                            onTextChanged: page.newFact = text
                            Keys.onReturnPressed: page.addFact()

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                visible: newFactIn.text.length === 0
                                text: "Write a fact for NOVA to remember…"
                                color: Theme.textFeedMuted
                                font.family: Theme.fontUI
                                font.pixelSize: 12
                            }
                        }
                    }

                    SettingsButton {
                        text: "Save"
                        variant: "primary"
                        compact: true
                        enabled: page.newFact.trim().length > 0
                        onClicked: page.addFact()
                    }
                }
            }

            // Filter bar
            Rectangle {
                visible: page._list(page.facts).length > 0
                Layout.fillWidth: true
                implicitHeight: 54
                color: "transparent"

                Rectangle {
                    visible: page.composerOpen
                    anchors.top: parent.top
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.leftMargin: 16
                    anchors.rightMargin: 16
                    height: 1
                    color: Theme.hairline
                }

                Rectangle {
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.leftMargin: 16
                    anchors.rightMargin: 16
                    height: 34
                    radius: 8
                    color: factSearchIn.activeFocus
                        ? Theme.alpha(Theme.textPrimary, 0.11)
                        : Theme.alpha(Theme.textPrimary, 0.06)

                    Behavior on color { ColorAnimation { duration: 120 } }

                    TextInput {
                        id: factSearchIn
                        anchors.fill: parent
                        anchors.leftMargin: 12
                        anchors.rightMargin: 12
                        verticalAlignment: TextInput.AlignVCenter
                        color: Theme.textPrimary
                        font.family: Theme.fontUI
                        font.pixelSize: 12
                        selectByMouse: true
                        selectionColor: Theme.selectionBg
                        selectedTextColor: Theme.textPrimary
                        clip: true
                        text: page.factFilter
                        onTextChanged: page.factFilter = text

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            visible: factSearchIn.text.length === 0
                            text: "Filter saved facts…"
                            color: Theme.textFeedMuted
                            font.family: Theme.fontUI
                            font.pixelSize: 12
                        }
                    }
                }
            }

            Rectangle {
                visible: page.filteredFacts.length === 0
                Layout.fillWidth: true
                implicitHeight: 52
                color: "transparent"

                Text {
                    anchors.centerIn: parent
                    text: page._list(page.facts).length === 0
                        ? "No shared facts saved yet."
                        : "No facts match your filter."
                    color: Theme.textFeedMuted
                    font.family: Theme.fontUI
                    font.pixelSize: 12
                }
            }

            Repeater {
                model: page.filteredFacts

                delegate: SettingsRow {
                    required property string modelData
                    showDivider: true
                    minHeight: 46
                    interactive: true
                    title: modelData

                    SettingsButton {
                        icon: "󰆴"
                        variant: "danger"
                        compact: true
                        onClicked: page.forgetFact(modelData)
                    }
                }
            }

            // Recent session recaps block
            Rectangle {
                visible: page._list(page.recentSessions).length > 0
                Layout.fillWidth: true
                implicitHeight: recapCol.implicitHeight + 26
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
                    id: recapCol
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.leftMargin: 16
                    anchors.rightMargin: 16
                    anchors.topMargin: 13
                    spacing: 6

                    Text {
                        text: "RECENT SESSION RECAPS"
                        color: Theme.textFeedMuted
                        font.family: Theme.fontUI
                        font.pixelSize: 10
                        font.weight: Font.Bold
                        font.letterSpacing: 0.8
                    }

                    Repeater {
                        model: page._list(page.recentSessions)
                        delegate: Text {
                            required property string modelData
                            Layout.fillWidth: true
                            text: modelData
                            color: Theme.textSubtext0
                            font.family: Theme.fontUI
                            font.pixelSize: 12
                            wrapMode: Text.Wrap
                        }
                    }
                }
            }
        }

        // Group 2: Chat & Live Voice Threads
        SettingsGroup {
            title: "Chat & Live Voice Threads"
            badgeText: page._list(ChatService.chatThreads).length + " threads"
            badgeColor: Theme.textSecondary

            Rectangle {
                visible: page._list(ChatService.chatThreads).length === 0
                Layout.fillWidth: true
                implicitHeight: 52
                color: "transparent"

                Text {
                    anchors.centerIn: parent
                    text: "No saved Chat or Live Voice threads."
                    color: Theme.textFeedMuted
                    font.family: Theme.fontUI
                    font.pixelSize: 12
                }
            }

            Repeater {
                model: page._list(ChatService.chatThreads).slice(0, 15)

                delegate: SettingsRow {
                    required property var modelData
                    required property int index
                    readonly property bool isLive: String(modelData.id || "").indexOf("live-") === 0
                    readonly property int msgCount: page._list(modelData.messages).length
                    showDivider: index > 0
                    minHeight: 52
                    interactive: true
                    title: String(modelData.title || "Quick Chat")
                    subtitle: msgCount + (msgCount === 1 ? " message" : " messages") + (modelData.model ? (" · " + modelData.model) : "")

                    titleRight: [
                        Rectangle {
                            implicitWidth: thKindTxt.implicitWidth + 12
                            implicitHeight: 18
                            radius: 9
                            color: Theme.alpha(Theme.textPrimary, isLive ? 0.14 : 0.07)

                            Text {
                                id: thKindTxt
                                anchors.centerIn: parent
                                text: isLive ? "Live" : "Chat"
                                color: isLive ? Theme.textPrimary : Theme.textSubtext0
                                font.family: Theme.fontUI
                                font.pixelSize: 10
                                font.weight: Font.DemiBold
                            }
                        }
                    ]

                    SettingsButton {
                        icon: "󰆴"
                        variant: "danger"
                        compact: true
                        onClicked: {
                            ChatService.deleteThread(modelData.id);
                            page.showToast("Deleted thread", false);
                        }
                    }
                }
            }
        }

        // Group 3: Computer Use Audit Log
        SettingsGroup {
            title: "Computer Use Audit Log"
            badgeText: page._list(page.cuAudit).length + " recent"
            badgeColor: Theme.textSecondary

            headerRight: [
                SettingsButton {
                    text: "Guardrails"
                    variant: "subtle"
                    compact: true
                    onClicked: page.navigateRequested("voice", "")
                }
            ]

            Rectangle {
                visible: page._list(page.cuAudit).length === 0
                Layout.fillWidth: true
                implicitHeight: 52
                color: "transparent"

                Text {
                    anchors.centerIn: parent
                    text: "No recent computer-use actions recorded."
                    color: Theme.textFeedMuted
                    font.family: Theme.fontUI
                    font.pixelSize: 12
                }
            }

            Repeater {
                model: page._list(page.cuAudit)

                delegate: SettingsRow {
                    required property var modelData
                    required property int index
                    showDivider: index > 0
                    minHeight: 50
                    title: String(modelData.action || "action") + (modelData.targetClass ? (" · " + modelData.targetClass) : "")
                    subtitle: String(modelData.summary || "")

                    Rectangle {
                        implicitWidth: audStTxt.implicitWidth + 14
                        implicitHeight: 20
                        radius: 10
                        color: modelData.ok ? Theme.alpha(Theme.green, 0.16) : Theme.alpha(Theme.textPrimary, 0.08)

                        Text {
                            id: audStTxt
                            anchors.centerIn: parent
                            text: modelData.ok ? "OK" : "Blocked"
                            color: modelData.ok ? Theme.green : Theme.textFeedMuted
                            font.family: Theme.fontUI
                            font.pixelSize: 10
                            font.weight: Font.DemiBold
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
                icon: "󰍬"
                title: "Voice & Vision"
                subtitle: "Offline wake word, barge-in RMS, and Computer Use guardrails"
                onClicked: page.navigateRequested("voice", "")
            }

            SettingsNavRow {
                icon: "󰚩"
                title: "Agents & Sessions"
                subtitle: "Models, accounts, hooks, skills, and saved CLI sessions"
                onClicked: page.navigateRequested("agents", "")
            }
        }
    }

    SettingsScrollBar { flickable: page }
}
