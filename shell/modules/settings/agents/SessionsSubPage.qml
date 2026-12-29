import QtQuick
import QtQuick.Layouts
import "../../../config"
import "../../../services"
import ".."

// Agents & Sessions -> Session History sub-page (lazy-loaded, provider-scoped).
ColumnLayout {
    id: sub

    signal toastRequested(string msg, bool isErr)
    signal selectSubTab(string subId)
    signal navigateRequested(string pageId, string subId)
    signal refreshAdminRequested()
    signal refreshSessionsRequested()
    signal overviewUpdated(var nextOverview)

    property string providerId: "agy"
    property var providerObj: ({})
    property var overview: ({})
    property var sessions: []
    property string sessionFilter: ""

    Layout.fillWidth: true
    spacing: 24

    function _list(v) {
        return (v && typeof v.length === "number") ? v : [];
    }

    function _basename(p) {
        const clean = String(p || "").replace(/[\/\\]+$/, "");
        if (!clean) return "";
        const idx = clean.lastIndexOf("/");
        return idx >= 0 ? clean.slice(idx + 1) : clean;
    }

    readonly property var filteredSessions: {
        const q = String(sub.sessionFilter || "").trim().toLowerCase();
        const src = sub._list(sub.sessions);
        const out = [];
        for (let i = 0; i < src.length; i++) {
            const s = src[i];
            if (!s) continue;
            const t = String(s.title || s.originalTitle || "");
            const c = String(s.cwd || "");
            if (!q || t.toLowerCase().indexOf(q) !== -1 || c.toLowerCase().indexOf(q) !== -1) {
                out.push(s);
            }
        }
        return out;
    }

    function deleteSession(sessionId) {
        DaemonClient.apiRequest("POST", "/api/agent/sessions/delete", {
            provider: sub.providerId || "agy",
            sessionIds: [String(sessionId || "")]
        }, () => {
            if (!sub) return;
            sub.refreshSessionsRequested();
            sub.toastRequested("Deleted session", false);
        }, err => {
            if (!sub) return;
            sub.toastRequested(err || "Delete failed", true);
        });
    }

    SettingsGroup {
        title: "Saved CLI Sessions"
        badgeText: sub._list(sub.sessions).length + " total"
        badgeColor: Theme.textSecondary

        headerRight: [
            SettingsButton {
                icon: "󰑓"
                variant: "ghost"
                compact: true
                onClicked: sub.refreshSessionsRequested()
            }
        ]

        Rectangle {
            Layout.fillWidth: true
            implicitHeight: 54
            color: "transparent"

            Rectangle {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                anchors.leftMargin: 16
                anchors.rightMargin: 16
                height: 34
                radius: 8
                color: sessSearchIn.activeFocus
                    ? Theme.alpha(Theme.textPrimary, 0.11)
                    : Theme.alpha(Theme.textPrimary, 0.06)

                Behavior on color { ColorAnimation { duration: 120 } }

                TextInput {
                    id: sessSearchIn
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
                    text: sub.sessionFilter
                    onTextChanged: sub.sessionFilter = text

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        visible: sessSearchIn.text.length === 0
                        text: "Filter sessions by title or workspace…"
                        color: Theme.textFeedMuted
                        font.family: Theme.fontUI
                        font.pixelSize: 12
                    }
                }
            }
        }

        Rectangle {
            visible: sub.filteredSessions.length === 0
            Layout.fillWidth: true
            implicitHeight: 50
            color: "transparent"

            Text {
                anchors.centerIn: parent
                text: "No matching sessions."
                color: Theme.textFeedMuted
                font.family: Theme.fontUI
                font.pixelSize: 12
            }
        }

        Repeater {
            model: sub.filteredSessions.slice(0, 40)

            delegate: SettingsRow {
                required property var modelData
                showDivider: true
                minHeight: 52
                interactive: true
                title: String(modelData.title || modelData.originalTitle || "Untitled session")
                subtitle: sub._basename(modelData.cwd) || String(modelData.cwd || "")

                titleRight: [
                    Rectangle {
                        visible: !!modelData.pinned
                        implicitWidth: pinTxt.implicitWidth + 12
                        implicitHeight: 18
                        radius: 9
                        color: Theme.alpha(Theme.textPrimary, 0.12)

                        Text {
                            id: pinTxt
                            anchors.centerIn: parent
                            text: "Pinned"
                            color: Theme.textPrimary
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
                    onClicked: sub.deleteSession(modelData.sessionId)
                }
            }
        }

        Rectangle {
            visible: sub.filteredSessions.length > 40
            Layout.fillWidth: true
            implicitHeight: 40
            color: "transparent"

            Text {
                anchors.centerIn: parent
                text: "Showing first 40 of " + sub.filteredSessions.length + " sessions — narrow with search."
                color: Theme.textFeedMuted
                font.family: Theme.fontUI
                font.pixelSize: 11
            }
        }
    }

    SettingsGroup {
        title: "Related Settings"

        SettingsNavRow {
            showDivider: false
            icon: "󰋚"
            title: "Memory & Privacy"
            subtitle: "Shared memory, chat threads, and Computer Use audit log"
            onClicked: sub.navigateRequested("memory", "")
        }

        SettingsNavRow {
            icon: "󰀄"
            title: "Account & Quota"
            subtitle: "Sign-in status and usage quota windows"
            onClicked: sub.selectSubTab("account")
        }
    }
}
