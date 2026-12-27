import QtQuick
import QtQuick.Layouts
import "../../../config"
import "../../../services"
import "AgentThemeUtils.js" as U

// Flush inline /projects workspace switcher & add-path drawer built on AgentSearchDrawer.
Item {
    id: projDrawer

    required property var controller
    readonly property var filteredWorkspaces: {
        const q = searchShell.filterText.trim().toLowerCase();
        const all = AgentService.asList(AgentService.allWorkspaces);
        if (!q) return all;
        const out = [];
        for (let i = 0; i < all.length; i++) {
            const ws = all[i];
            if (!ws) continue;
            if (String(ws.name || "").toLowerCase().indexOf(q) !== -1 || String(ws.path || "").toLowerCase().indexOf(q) !== -1) {
                out.push(ws);
            }
        }
        return out;
    }

    implicitHeight: Math.min(286, searchShell.implicitHeight)

    function focusModal() {
        searchShell.focusInput();
    }

    function activateSelection(idx) {
        const raw = searchShell.filterText.trim();
        if (idx >= 0 && idx < projDrawer.filteredWorkspaces.length) {
            const ws = projDrawer.filteredWorkspaces[idx];
            AgentService.selectWorkspace(ws.path);
            projDrawer.controller.showCliToast("Project: " + ws.name);
            projDrawer.controller.closePopover();
            return;
        }
        if (raw.indexOf("/") === 0 || raw.indexOf("~") === 0) {
            const expanded = U.expandHome(raw, Config.homeDir);
            AgentService.addWorkspace(expanded);
            projDrawer.controller.showCliToast("Added: " + expanded);
            projDrawer.controller.closePopover();
        }
    }

    AgentSearchDrawer {
        id: searchShell
        anchors.fill: parent
        title: "Projects"
        hintText: "↑↓ · ↵ open or add /path · Esc"
        placeholderText: "Filter projects or enter /absolute/path..."
        emptyText: searchShell.filterText.indexOf("/") === 0 || searchShell.filterText.indexOf("~") === 0
            ? "Press Enter to add this path"
            : "No matching projects"
        model: projDrawer.filteredWorkspaces
        rowHeight: 32
        maxListHeight: 210
        onAccepted: idx => projDrawer.activateSelection(idx)
        onEscaped: projDrawer.controller.closePopover()

        delegate: Rectangle {
            required property var modelData
            required property int index
            readonly property bool kbSelected: index === searchShell.selectedIndex
            readonly property bool isActive: AgentService.effectiveWorkspacePath.toLowerCase() === String((modelData && modelData.path) || "").toLowerCase()

            width: searchShell.listView.width
            height: 32
            radius: 7
            color: kbSelected
                ? Theme.islandPill
                : (pMouse.containsMouse ? Theme.glassPillHover : "transparent")

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 10
                anchors.rightMargin: 10
                spacing: 8

                Text {
                    text: "󰉋"
                    color: parent.parent.isActive ? Theme.green : Theme.accent
                    font.family: Theme.fontIcon
                    font.pixelSize: 12
                }

                Text {
                    text: String((modelData && modelData.name) || "")
                    color: parent.parent.kbSelected || parent.parent.isActive ? Theme.textPrimary : Theme.textSecondary
                    font.family: Theme.fontUI
                    font.pixelSize: 11
                    font.weight: parent.parent.isActive ? Font.DemiBold : Font.Normal
                }

                Text {
                    Layout.fillWidth: true
                    text: String((modelData && modelData.path) || "")
                    color: Theme.textDim
                    font.family: Theme.fontIcon
                    font.pixelSize: 10
                    elide: Text.ElideLeft
                }

                Text {
                    visible: parent.parent.isActive
                    text: "active"
                    color: Theme.green
                    font.family: Theme.fontIcon
                    font.pixelSize: 9
                }
            }

            MouseArea {
                id: pMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: projDrawer.activateSelection(index)
            }
        }
    }
}
