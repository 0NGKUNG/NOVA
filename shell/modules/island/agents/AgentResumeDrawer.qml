import QtQuick
import QtQuick.Layouts
import "../../../config"
import "../../../services"

// Flush inline /resume conversation history picker with Fork, Pin, Rename, Delete actions.
Item {
    id: resumeDrawer

    required property var controller
    readonly property var filteredSessions: {
        const q = searchShell.filterText.trim().toLowerCase();
        const all = AgentService.asList(AgentService.pastAgySessions);
        if (!q) return all;
        const out = [];
        for (let i = 0; i < all.length; i++) {
            const s = all[i];
            if (!s) continue;
            const hay = (String(s.title || "") + " " + String(s.customTitle || "") + " " + String(s.workspaceName || "") + " " + String(s.cwd || "")).toLowerCase();
            if (hay.indexOf(q) !== -1) out.push(s);
        }
        return out;
    }

    implicitHeight: Math.min(286, searchShell.implicitHeight)

    Component.onCompleted: AgentService.refreshPastAgySessions()

    function focusModal() {
        searchShell.focusInput();
    }

    function openItem(idx) {
        if (idx < 0 || idx >= resumeDrawer.filteredSessions.length) return;
        const s = resumeDrawer.filteredSessions[idx];
        const ctrl = resumeDrawer.controller;
        ctrl.showCliToast("Resuming…");
        AgentService.openPastAgySession(s.sessionId, s.cwd || AgentService.effectiveWorkspacePath, s.title || "", res => {
            if (res && res.ok) ctrl.showCliToast("Resumed chat");
            else ctrl.showCliToast((res && res.error) ? String(res.error) : "Could not resume chat");
        });
        ctrl.closePopover();
    }

    AgentSearchDrawer {
        id: searchShell
        anchors.fill: parent
        title: "Resume Conversation"
        hintText: AgentService.pastSessionsLoading ? "Loading..." : "↑↓ · ↵ resume · Esc"
        placeholderText: "Search past AGY chats..."
        emptyText: AgentService.pastSessionsLoading ? "Loading conversations..." : "No matching conversations"
        model: resumeDrawer.filteredSessions
        rowHeight: 36
        maxListHeight: 202
        onAccepted: idx => resumeDrawer.openItem(idx)
        onEscaped: resumeDrawer.controller.closePopover()

        delegate: Rectangle {
            id: hRow
            required property var modelData
            required property int index
            readonly property bool kbSelected: index === searchShell.selectedIndex
            readonly property bool isPinned: !!(modelData && modelData.pinned)
            readonly property string displayTitle: String((modelData && (modelData.customTitle || modelData.title)) || "Untitled")

            width: searchShell.listView.width
            height: 36
            radius: 7
            color: hRow.kbSelected
                ? Theme.islandPill
                : (rMouse.containsMouse ? Theme.glassPillHover : "transparent")

            MouseArea {
                id: rMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: resumeDrawer.openItem(hRow.index)
            }

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 10
                anchors.rightMargin: 8
                spacing: 8

                Text {
                    text: hRow.isPinned ? "󰐃" : "󰭹"
                    color: hRow.isPinned ? Theme.yellow : (hRow.kbSelected ? Theme.accent : Theme.textMuted)
                    font.family: Theme.fontIcon
                    font.pixelSize: 12
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 0

                    Text {
                        Layout.fillWidth: true
                        text: hRow.displayTitle
                        color: hRow.kbSelected ? Theme.textPrimary : Theme.textSecondary
                        font.family: Theme.fontUI
                        font.pixelSize: 11
                        font.weight: hRow.kbSelected ? Font.DemiBold : Font.Normal
                        elide: Text.ElideRight
                    }

                    Text {
                        Layout.fillWidth: true
                        text: String((hRow.modelData && hRow.modelData.workspaceName) || "") + (hRow.modelData && hRow.modelData.alreadyOpen ? " · open" : "")
                        color: Theme.textDim
                        font.family: Theme.fontIcon
                        font.pixelSize: 9
                        elide: Text.ElideRight
                    }
                }

                // Pin / Unpin
                Rectangle {
                    width: 22
                    height: 22
                    radius: 5
                    color: pinMouse.containsMouse ? Theme.glassPillHover : "transparent"
                    Text {
                        anchors.centerIn: parent
                        text: "󰐃"
                        color: hRow.isPinned ? Theme.yellow : Theme.textDim
                        font.family: Theme.fontIcon
                        font.pixelSize: 11
                    }
                    MouseArea {
                        id: pinMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            AgentService.updateSessionMeta(hRow.modelData.sessionId, null, !hRow.isPinned, () => {
                                AgentService.refreshPastAgySessions();
                            });
                        }
                    }
                }

                // Fork
                Rectangle {
                    width: 22
                    height: 22
                    radius: 5
                    color: forkMouse.containsMouse ? Theme.glassPillHover : "transparent"
                    Text {
                        anchors.centerIn: parent
                        text: "󰘬"
                        color: forkMouse.containsMouse ? Theme.accent : Theme.textDim
                        font.family: Theme.fontIcon
                        font.pixelSize: 11
                    }
                    MouseArea {
                        id: forkMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            AgentService.forkPastAgySession(hRow.modelData.sessionId, hRow.modelData.cwd || AgentService.effectiveWorkspacePath);
                            resumeDrawer.controller.showCliToast("Forked chat");
                            resumeDrawer.controller.closePopover();
                        }
                    }
                }

                // Delete
                Rectangle {
                    width: 22
                    height: 22
                    radius: 5
                    color: delMouse.containsMouse ? Theme.dangerTint : "transparent"
                    Text {
                        anchors.centerIn: parent
                        text: "󰆴"
                        color: delMouse.containsMouse ? Theme.red : Theme.textDim
                        font.family: Theme.fontIcon
                        font.pixelSize: 11
                    }
                    MouseArea {
                        id: delMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            AgentService.deletePastAgySession(hRow.modelData.sessionId);
                            resumeDrawer.controller.showCliToast("Deleted chat");
                        }
                    }
                }
            }
        }
    }
}
