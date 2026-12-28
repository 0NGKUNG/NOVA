import QtQuick
import QtQuick.Layouts
import "../../../config"

// Flush 36px top thread tab bar for ChatTab.
// Shows the pulsing live dot strictly on the thread matching streamingThreadId.
Rectangle {
    id: bar

    property var threads: []
    property string activeThreadId: ""
    property bool activeIsLive: false
    property bool streaming: false
    property string streamingThreadId: ""
    property bool barFocused: false
    property int barFocusIndex: 0
    property bool historyOpen: false
    property string toastText: ""

    readonly property int slotNew: bar.threads.length
    readonly property int slotHistory: bar.threads.length + 1
    readonly property int totalSlots: bar.threads.length + 2

    signal threadSelected(string threadId)
    signal threadClosed(string threadId)
    signal newClicked()
    signal historyToggled()

    Layout.fillWidth: true
    Layout.preferredHeight: 40
    implicitHeight: 40
    height: 40
    color: "transparent"

    function isLiveThread(t) {
        if (!t) return false;
        const id = String(t.id || "");
        const persona = String(t.personaId || "").toLowerCase();
        return id.indexOf("live-") === 0 || persona === "live" || persona === "translate";
    }

    function displayTitle(t) {
        if (!t) return "Quick Chat";
        const raw = String(t.title || "Quick Chat").replace(/\s+/g, " ").trim();
        return raw || "Quick Chat";
    }

    function ensureVisibleBarSlot(slotIdx) {
        if (slotIdx < 0 || slotIdx >= bar.threads.length) return;
        const item = topTabsRepeater.itemAt(slotIdx);
        if (!item) return;
        const left = item.x;
        const right = item.x + item.width;
        if (left < tabsFlick.contentX) {
            tabsFlick.contentX = left;
        } else if (right > tabsFlick.contentX + tabsFlick.width) {
            tabsFlick.contentX = Math.max(0, right - tabsFlick.width);
        }
    }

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

        // Left mode badge (Chat / Live)
        Item {
            Layout.alignment: Qt.AlignVCenter
            implicitWidth: modeRow.implicitWidth + 14
            height: 26

            RowLayout {
                id: modeRow
                anchors.centerIn: parent
                spacing: 5

                Text {
                    text: bar.activeIsLive ? "󰍬" : "󰭹"
                    color: bar.activeIsLive ? Theme.mauve : Theme.textSubtext0
                    font.family: Theme.fontIcon
                    font.pixelSize: 11
                }

                Text {
                    text: bar.activeIsLive ? "Live" : "Chat"
                    color: Theme.textPrimary
                    font.family: Theme.fontUI
                    font.pixelSize: 12
                    font.weight: Font.Medium
                }
            }
        }

        Rectangle {
            Layout.alignment: Qt.AlignVCenter
            width: 1
            height: 14
            color: Theme.surfaceChip
        }

        // Scrollable Chat Thread Tabs with soft leading/trailing fades
        Item {
            Layout.fillWidth: true
            Layout.fillHeight: true

            Flickable {
                id: tabsFlick
                anchors.fill: parent
                clip: true
                contentWidth: tabsRow.implicitWidth
                contentHeight: height
                flickableDirection: Flickable.HorizontalFlick
                boundsBehavior: Flickable.StopAtBounds

                WheelHandler {
                    onWheel: event => {
                        const delta = event.angleDelta.x !== 0 ? event.angleDelta.x : event.angleDelta.y;
                        const maxX = Math.max(0, tabsFlick.contentWidth - tabsFlick.width);
                        tabsFlick.contentX = Math.max(0, Math.min(maxX, tabsFlick.contentX - delta * 0.5));
                        event.accepted = true;
                    }
                }

                Row {
                    id: tabsRow
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 3

                    Repeater {
                        id: topTabsRepeater
                        model: bar.threads

                        delegate: Rectangle {
                            id: chatTab
                            required property var modelData
                            required property int index

                            readonly property string tid: (chatTab.modelData && chatTab.modelData.id) ? String(chatTab.modelData.id) : ""
                            readonly property bool isSelected: chatTab.tid.length > 0 && chatTab.tid === bar.activeThreadId
                            readonly property bool isLive: bar.isLiveThread(chatTab.modelData)
                            readonly property bool isStreamingThis: bar.streaming
                                && chatTab.tid.length > 0
                                && bar.streamingThreadId === chatTab.tid
                            readonly property bool kbFocused: bar.barFocused && bar.barFocusIndex === chatTab.index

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
                                color: chatTab.isLive ? Theme.mauve : Theme.accent
                            }

                            MouseArea {
                                id: tabMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: if (chatTab.tid) bar.threadSelected(chatTab.tid)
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
                                    radius: 3
                                    color: chatTab.isStreamingThis
                                        ? Theme.accent
                                        : (chatTab.isLive ? Theme.mauve : (chatTab.isSelected ? Theme.green : Theme.textMuted))

                                    SequentialAnimation on opacity {
                                        running: chatTab.visible && chatTab.isStreamingThis
                                        loops: Animation.Infinite
                                        onRunningChanged: if (!running && parent) parent.opacity = 1.0
                                        NumberAnimation { from: 1.0; to: 0.25; duration: 640; easing.type: Easing.InOutSine }
                                        NumberAnimation { from: 0.25; to: 1.0; duration: 640; easing.type: Easing.InOutSine }
                                    }
                                }

                                Text {
                                    Layout.fillWidth: true
                                    Layout.alignment: Qt.AlignVCenter
                                    text: bar.displayTitle(chatTab.modelData)
                                    color: chatTab.isSelected ? Theme.textPrimary : Theme.textSecondary
                                    font.family: Theme.fontUI
                                    font.pixelSize: 11
                                    font.weight: chatTab.isSelected ? Font.DemiBold : Font.Normal
                                    maximumLineCount: 1
                                    elide: Text.ElideRight
                                }

                                // Fixed slot width avoids jitter swapping index <-> close button
                                Item {
                                    Layout.alignment: Qt.AlignVCenter
                                    Layout.preferredWidth: 15
                                    Layout.preferredHeight: 15

                                    Text {
                                        visible: chatTab.index < 9 && !(tabMouse.containsMouse || closeTabMouse.containsMouse)
                                        anchors.centerIn: parent
                                        text: String(chatTab.index + 1)
                                        color: chatTab.isSelected ? Theme.textSubtext0 : Theme.textDim
                                        font.family: Theme.fontIcon
                                        font.pixelSize: 9
                                    }

                                    Rectangle {
                                        anchors.fill: parent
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
                                                if (chatTab.tid) bar.threadClosed(chatTab.tid);
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // Pinned right after tabs (matches AgentContextBar)
                    Rectangle {
                        id: newChatBtn
                        readonly property bool kbFocused: bar.barFocused && bar.barFocusIndex === bar.slotNew
                        width: 24
                        height: 24
                        radius: 6
                        color: newChatBtn.kbFocused
                            ? Theme.surfacePanelHover
                            : (newChatMouse.containsMouse ? Theme.glassPillHover : "transparent")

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
                            color: (newChatBtn.kbFocused || newChatMouse.containsMouse) ? Theme.accent : Theme.textSubtext0
                            font.family: Theme.fontUI
                            font.pixelSize: 14
                            font.weight: Font.Medium
                        }

                        MouseArea {
                            id: newChatMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: bar.newClicked()
                        }
                    }
                }
            }

            Rectangle {
                visible: tabsFlick.contentX > 2
                anchors.left: parent.left
                anchors.top: parent.top
                anchors.bottom: parent.bottom
                anchors.bottomMargin: 1
                width: 18
                gradient: Gradient {
                    orientation: Gradient.Horizontal
                    GradientStop { position: 0.0; color: Theme.glassPanel }
                    GradientStop { position: 1.0; color: Theme.alpha(Theme.glassPanel, 0.0) }
                }
            }

            Rectangle {
                visible: tabsFlick.contentWidth > (tabsFlick.width + tabsFlick.contentX + 2)
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.bottom: parent.bottom
                anchors.bottomMargin: 1
                width: 24
                gradient: Gradient {
                    orientation: Gradient.Horizontal
                    GradientStop { position: 0.0; color: Theme.alpha(Theme.glassPanel, 0.0) }
                    GradientStop { position: 1.0; color: Theme.glassPanel }
                }
            }
        }

        // Subtle non-blocking toast pill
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

        // History icon button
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
                onClicked: bar.historyToggled()
            }
        }
    }
}
