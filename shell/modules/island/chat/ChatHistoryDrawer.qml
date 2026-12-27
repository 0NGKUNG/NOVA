import QtQuick
import QtQuick.Layouts
import "../../../config"
import "../../../components"

// Searchable Chat history drawer built on the shared SearchableDrawer component.
SearchableDrawer {
    id: drawer

    property var allThreads: []
    property string activeThreadId: ""
    property string queryText: ""

    signal threadSelected(string threadId)
    signal threadDeleted(string threadId)

    readonly property var filteredThreads: {
        const list = Array.isArray(drawer.allThreads) ? drawer.allThreads : [];
        const q = String(drawer.queryText || "").trim().toLowerCase();
        if (!q) return list;
        const out = [];
        for (let i = 0; i < list.length; i++) {
            const t = list[i];
            if (!t) continue;
            let hay = String(t.title || "") + " " + String(t.personaId || "") + " " + String(t.model || "");
            if (Array.isArray(t.messages)) {
                for (let m = 0; m < t.messages.length && m < 12; m++) {
                    if (t.messages[m] && t.messages[m].content) hay += " " + String(t.messages[m].content);
                }
            }
            if (hay.toLowerCase().indexOf(q) !== -1) out.push(t);
        }
        return out;
    }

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

    function formatRelativeTime(isoStr) {
        const raw = String(isoStr || "").trim();
        if (!raw) return "";
        const ts = Date.parse(raw);
        if (isNaN(ts)) return "";
        const diffSec = Math.max(0, Math.floor((Date.now() - ts) / 1000));
        if (diffSec < 60) return "now";
        if (diffSec < 3600) return Math.floor(diffSec / 60) + "m";
        if (diffSec < 86400) return Math.floor(diffSec / 3600) + "h";
        const days = Math.floor(diffSec / 86400);
        if (days < 7) return days + "d";
        const d = new Date(ts);
        const months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];
        return months[d.getMonth()] + " " + d.getDate();
    }

    title: drawer.allThreads.length > 0 ? ("Chat History · " + drawer.allThreads.length) : "Chat History"
    hintText: "↑↓ · ↵ open · Esc"
    placeholder: "Search chats…"
    empty: drawer.filteredThreads.length === 0
    emptyText: drawer.allThreads.length === 0 ? "No saved chats yet" : "No matching chats"
    model: drawer.filteredThreads
    rowHeight: 38
    maxListHeight: 200

    onFilterChanged: value => {
        drawer.queryText = value;
    }

    onActivated: idx => {
        const list = drawer.filteredThreads;
        if (idx >= 0 && idx < list.length && list[idx] && list[idx].id) {
            drawer.threadSelected(String(list[idx].id));
        }
    }

    delegate: Item {
        id: hWrap
        required property var modelData
        required property int index

        width: ListView.view ? ListView.view.width : 0
        height: 38

        Rectangle {
            id: hRow
            readonly property bool kbSelected: hWrap.index === drawer.selectedIndex
            readonly property bool isActive: !!(hWrap.modelData && hWrap.modelData.id === drawer.activeThreadId)
            readonly property bool isLive: drawer.isLiveThread(hWrap.modelData)
            readonly property bool isPinned: !!(hWrap.modelData && hWrap.modelData.pinned)
            readonly property int msgCount: (hWrap.modelData && Array.isArray(hWrap.modelData.messages))
                ? hWrap.modelData.messages.length
                : 0
            readonly property string relTime: drawer.formatRelativeTime(
                hWrap.modelData ? (hWrap.modelData.updatedAt || hWrap.modelData.createdAt) : ""
            )
            readonly property string metaLine: {
                const parts = [hRow.isLive ? "Live voice" : "Chat"];
                if (hRow.msgCount > 0) parts.push(hRow.msgCount + (hRow.msgCount === 1 ? " msg" : " msgs"));
                if (hRow.relTime.length > 0) parts.push(hRow.relTime);
                if (hRow.isActive) parts.push("active");
                return parts.join(" · ");
            }

            anchors.fill: parent
            anchors.bottomMargin: 2
            radius: 7
            color: (hRow.kbSelected || hRow.isActive)
                ? Theme.islandPill
                : (hMouse.containsMouse ? Theme.glassPillHover : "transparent")

            MouseArea {
                id: hMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: if (hWrap.modelData && hWrap.modelData.id) drawer.threadSelected(String(hWrap.modelData.id))
            }

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 10
                anchors.rightMargin: 8
                spacing: 8

                Text {
                    text: hRow.isPinned ? "󰐃" : (hRow.isLive ? "󰍬" : "󰭹")
                    color: hRow.isPinned
                        ? Theme.yellow
                        : (hRow.isLive
                            ? Theme.mauve
                            : ((hRow.kbSelected || hRow.isActive) ? Theme.accent : Theme.textMuted))
                    font.family: Theme.fontIcon
                    font.pixelSize: 12
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 0

                    Text {
                        Layout.fillWidth: true
                        text: drawer.displayTitle(hWrap.modelData)
                        color: (hRow.kbSelected || hRow.isActive) ? Theme.textPrimary : Theme.textSecondary
                        font.family: Theme.fontUI
                        font.pixelSize: 11
                        font.weight: (hRow.kbSelected || hRow.isActive) ? Font.DemiBold : Font.Normal
                        elide: Text.ElideRight
                    }

                    Text {
                        Layout.fillWidth: true
                        text: hRow.metaLine
                        color: Theme.textDim
                        font.family: Theme.fontIcon
                        font.pixelSize: 9
                        elide: Text.ElideRight
                    }
                }

                Rectangle {
                    width: 22
                    height: 22
                    radius: 5
                    opacity: (hMouse.containsMouse || hDelMouse.containsMouse) ? 1.0 : 0.0
                    visible: opacity > 0.01
                    color: hDelMouse.containsMouse ? Theme.dangerTint : "transparent"

                    Text {
                        anchors.centerIn: parent
                        text: "󰆴"
                        color: hDelMouse.containsMouse ? Theme.red : Theme.textDim
                        font.family: Theme.fontIcon
                        font.pixelSize: 11
                    }

                    MouseArea {
                        id: hDelMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: mouse => {
                            mouse.accepted = true;
                            if (hWrap.modelData && hWrap.modelData.id) {
                                drawer.threadDeleted(String(hWrap.modelData.id));
                            }
                        }
                    }
                }
            }
        }
    }
}
