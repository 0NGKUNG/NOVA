import QtQuick
import QtQuick.Layouts
import "../../../config"
import "../../../services"
import "AgentThemeUtils.js" as U

// Minimal flush 36px top bar: Project ▾ | Multi-Session Chat Tabs | + | History
Rectangle {
    id: bar

    required property var controller
    property bool barFocused: false
    property int barFocusIndex: 0
    property bool historyOpen: false
    property bool projectOpen: false
    property string toastText: ""

    readonly property var sessionsList: AgentService.asList(AgentService.workspaceSessions)
    readonly property int sessionCount: sessionsList.length
    readonly property int slotNew: 1 + sessionCount
    readonly property int slotHistory: 2 + sessionCount
    readonly property int totalSlots: 3 + sessionCount

    function statusDotColor(status) {
        if (status === "active") return Theme.accent;
        if (status === "waiting_approval") return Theme.yellow;
        if (status === "error") return Theme.red;
        if (status === "completed") return Theme.green;
        return Theme.textMuted;
    }

    function ensureVisibleTab(slotIdx) {
        if (slotIdx < 1 || slotIdx > sessionCount) return;
        const item = tabsRepeater.itemAt(slotIdx - 1);
        if (!item) return;
        const left = item.x;
        const right = item.x + item.width;
        if (left < tabsFlick.contentX) {
            tabsFlick.contentX = left;
        } else if (right > tabsFlick.contentX + tabsFlick.width) {
            tabsFlick.contentX = Math.max(0, right - tabsFlick.width);
        }
    }

    onBarFocusIndexChanged: ensureVisibleTab(barFocusIndex)

    height: 40
    color: "transparent"

    Rectangle {
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        height: 1
        color: Theme.surfaceChip
    }

    RowLayout {
        anchors.top: parent.top
        anchors.topMargin: 8
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.leftMargin: 12
        anchors.rightMargin: 12
        height: 26
        spacing: 6

        // Slot 0: Project Switcher
        Rectangle {
            id: projTrigger
            readonly property bool kbFocused: bar.barFocused && bar.barFocusIndex === 0
            Layout.alignment: Qt.AlignVCenter
            implicitWidth: Math.min(210, projInner.implicitWidth + 14)
            height: 26
            radius: 7
            color: projTrigger.kbFocused
                ? Theme.surfacePanelHover
                : (bar.projectOpen
                    ? Theme.islandPill
                    : (projMouse.containsMouse ? Theme.glassPillHover : "transparent"))

            Rectangle {
                visible: projTrigger.kbFocused
                anchors.bottom: parent.bottom
                anchors.bottomMargin: 1
                anchors.horizontalCenter: parent.horizontalCenter
                width: Math.max(16, parent.width * 0.42)
                height: 2
                radius: 1
                color: Theme.accent
            }

            RowLayout {
                id: projInner
                anchors.centerIn: parent
                width: Math.min(implicitWidth, 196)
                spacing: 5

                Text {
                    text: "󰉋"
                    color: (bar.projectOpen || projTrigger.kbFocused) ? Theme.accent : Theme.textSubtext0
                    font.family: Theme.fontIcon
                    font.pixelSize: 11
                }

                Text {
                    text: U.basename(AgentService.effectiveWorkspacePath)
                    color: Theme.textPrimary
                    font.family: Theme.fontUI
                    font.pixelSize: 12
                    font.weight: Font.Medium
                    elide: Text.ElideRight
                    Layout.maximumWidth: 124
                }

                Text {
                    visible: !!(bar.controller.session && bar.controller.session.gitBranch)
                    text: (bar.controller.session && bar.controller.session.gitBranch)
                        ? ("· " + bar.controller.session.gitBranch)
                        : ""
                    color: Theme.textMuted
                    font.family: Theme.fontIcon
                    font.pixelSize: 9
                    elide: Text.ElideRight
                    Layout.maximumWidth: 64
                }

                Text {
                    text: "▾"
                    color: Theme.textMuted
                    font.family: Theme.fontUI
                    font.pixelSize: 9
                }
            }

            MouseArea {
                id: projMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: bar.controller.togglePopover("project")
            }
        }

        Rectangle {
            Layout.alignment: Qt.AlignVCenter
            width: 1
            height: 14
            color: Theme.surfaceChip
        }

        // Slots 1..N: Chat Tabs
        Flickable {
            id: tabsFlick
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            contentWidth: tabsRow.implicitWidth
            contentHeight: height
            boundsBehavior: Flickable.StopAtBounds

            Row {
                id: tabsRow
                anchors.verticalCenter: parent.verticalCenter
                spacing: 3

                Repeater {
                    id: tabsRepeater
                    model: bar.sessionsList

                    delegate: Rectangle {
                        id: chatTab
                        required property var modelData
                        required property int index

                        readonly property bool isSelected: !AgentService.isNewAgentChat
                            && !!bar.controller.session
                            && bar.controller.session.conversationId === chatTab.modelData.conversationId
                        readonly property bool kbFocused: bar.barFocused && bar.barFocusIndex === (1 + chatTab.index)
                        readonly property string tabLabel: {
                            const raw = chatTab.modelData.customTitle || chatTab.modelData.lastUserInput || "Chat";
                            return String(raw).replace(/\s+/g, " ").trim() || "Chat";
                        }

                        width: Math.min(168, Math.max(64, tabInner.implicitWidth + 14))
                        height: 24
                        radius: 7
                        clip: true
                        color: chatTab.kbFocused
                            ? Theme.surfacePanelHover
                            : (chatTab.isSelected
                                ? Theme.islandPill
                                : (tabMouse.containsMouse ? Theme.glassPillHover : "transparent"))

                        Rectangle {
                            visible: chatTab.isSelected || chatTab.kbFocused
                            anchors.bottom: parent.bottom
                            anchors.bottomMargin: 1
                            anchors.horizontalCenter: parent.horizontalCenter
                            width: Math.max(14, parent.width * 0.42)
                            height: 2
                            radius: 1
                            color: Theme.accent
                        }

                        MouseArea {
                            id: tabMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: bar.controller.selectChatById(chatTab.modelData.conversationId)
                        }

                        RowLayout {
                            id: tabInner
                            anchors.fill: parent
                            anchors.leftMargin: 7
                            anchors.rightMargin: 4
                            spacing: 5

                            Rectangle {
                                Layout.alignment: Qt.AlignVCenter
                                width: 5
                                height: 5
                                radius: 2.5
                                color: bar.statusDotColor(chatTab.modelData.status || "")
                            }

                            Text {
                                Layout.fillWidth: true
                                Layout.alignment: Qt.AlignVCenter
                                text: chatTab.tabLabel
                                color: chatTab.isSelected ? Theme.textPrimary : Theme.textSecondary
                                font.family: Theme.fontUI
                                font.pixelSize: 11
                                font.weight: chatTab.isSelected ? Font.DemiBold : Font.Normal
                                maximumLineCount: 1
                                elide: Text.ElideRight
                            }

                            Text {
                                visible: chatTab.index < 9 && !(tabMouse.containsMouse || closeTabMouse.containsMouse)
                                Layout.alignment: Qt.AlignVCenter
                                text: String(chatTab.index + 1)
                                color: chatTab.isSelected ? Theme.textSubtext0 : Theme.textDim
                                font.family: Theme.fontIcon
                                font.pixelSize: 9
                            }

                            Rectangle {
                                Layout.alignment: Qt.AlignVCenter
                                implicitWidth: 15
                                implicitHeight: 15
                                radius: 4
                                visible: tabMouse.containsMouse || closeTabMouse.containsMouse
                                color: closeTabMouse.containsMouse ? Theme.dangerTintHover : "transparent"

                                Text {
                                    anchors.centerIn: parent
                                    text: "×"
                                    color: closeTabMouse.containsMouse ? Theme.red : Theme.textMuted
                                    font.family: Theme.fontUI
                                    font.pixelSize: 11
                                }

                                MouseArea {
                                    id: closeTabMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: mouse => {
                                        mouse.accepted = true;
                                        AgentService.closeAgentSessionTab(chatTab.modelData.conversationId);
                                    }
                                }
                            }
                        }
                    }
                }

                // Slot N+1: + New Chat
                Rectangle {
                    id: newChatBtn
                    readonly property bool kbFocused: bar.barFocused && bar.barFocusIndex === bar.slotNew
                    readonly property bool isNewActive: AgentService.isNewAgentChat || !bar.controller.session
                    width: 24
                    height: 24
                    radius: 6
                    color: newChatBtn.kbFocused
                        ? Theme.surfacePanelHover
                        : (newChatBtn.isNewActive && bar.sessionCount > 0
                            ? Theme.islandPill
                            : (newChatMouse.containsMouse ? Theme.glassPillHover : "transparent"))

                    Rectangle {
                        visible: newChatBtn.kbFocused
                        anchors.bottom: parent.bottom
                        anchors.bottomMargin: 1
                        anchors.horizontalCenter: parent.horizontalCenter
                        width: 12
                        height: 2
                        radius: 1
                        color: Theme.accent
                    }

                    Text {
                        anchors.centerIn: parent
                        text: "+"
                        color: (newChatBtn.kbFocused || newChatMouse.containsMouse || (newChatBtn.isNewActive && bar.sessionCount > 0))
                            ? Theme.accent
                            : Theme.textSubtext0
                        font.family: Theme.fontUI
                        font.pixelSize: 14
                        font.weight: Font.Medium
                    }

                    MouseArea {
                        id: newChatMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: bar.controller.startNewChat()
                    }
                }
            }
        }

        // Subtle non-blocking toast pill before History icon
        Rectangle {
            visible: bar.toastText.length > 0
            Layout.alignment: Qt.AlignVCenter
            height: 20
            radius: 10
            implicitWidth: toastTxt.implicitWidth + 14
            color: Theme.accentTint

            Text {
                id: toastTxt
                anchors.centerIn: parent
                text: bar.toastText
                color: Theme.textPrimary
                font.family: Theme.fontUI
                font.pixelSize: 10
                font.weight: Font.Medium
            }
        }

        // Slot N+2: History
        Rectangle {
            id: histBtn
            readonly property bool kbFocused: bar.barFocused && bar.barFocusIndex === bar.slotHistory
            Layout.alignment: Qt.AlignVCenter
            width: 26
            height: 26
            radius: 7
            color: histBtn.kbFocused
                ? Theme.surfacePanelHover
                : (bar.historyOpen
                    ? Theme.islandPill
                    : (histMouse.containsMouse ? Theme.glassPillHover : "transparent"))

            Rectangle {
                visible: histBtn.kbFocused
                anchors.bottom: parent.bottom
                anchors.bottomMargin: 1
                anchors.horizontalCenter: parent.horizontalCenter
                width: 12
                height: 2
                radius: 1
                color: Theme.accent
            }

            Text {
                anchors.centerIn: parent
                text: "󰋚"
                color: (bar.historyOpen || histBtn.kbFocused) ? Theme.accent : Theme.textSubtext0
                font.family: Theme.fontIcon
                font.pixelSize: 12
            }

            MouseArea {
                id: histMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: bar.controller.togglePopover("resume")
            }
        }
    }
}
