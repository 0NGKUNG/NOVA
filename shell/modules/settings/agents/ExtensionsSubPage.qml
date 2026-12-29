import QtQuick
import QtQuick.Layouts
import "../../../config"
import "../../../services"
import ".."

// Agents & Sessions -> Extensions, Skills & MCP sub-page (lazy-loaded).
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
    property string skillFilter: ""

    Layout.fillWidth: true
    spacing: 24

    function _list(v) {
        return (v && typeof v.length === "number") ? v : [];
    }

    readonly property var pluginsList: sub._list(sub.overview ? sub.overview.plugins : [])
    readonly property var mcpList: sub._list(sub.overview ? sub.overview.mcpServers : [])
    readonly property var skillsList: sub._list(sub.overview ? sub.overview.skills : [])

    readonly property var filteredSkills: {
        const q = String(sub.skillFilter || "").trim().toLowerCase();
        const src = sub.skillsList;
        const out = [];
        for (let i = 0; i < src.length; i++) {
            const s = src[i];
            if (!s) continue;
            const name = String(s.name || "");
            const desc = String(s.description || "");
            if (!q || name.toLowerCase().indexOf(q) !== -1 || desc.toLowerCase().indexOf(q) !== -1) {
                out.push(s);
            }
        }
        return out;
    }

    function togglePlugin(name, enable) {
        DaemonClient.apiRequest("POST", "/api/agy/plugin/toggle", {
            name: String(name || ""),
            enable: !!enable
        }, res => {
            if (!sub) return;
            if (res && res.overview) sub.overviewUpdated(res.overview);
            sub.toastRequested((enable ? "Enabled " : "Disabled ") + name, false);
        }, err => {
            if (!sub) return;
            sub.toastRequested(err || "Plugin toggle failed", true);
        });
    }

    function removeMcp(name) {
        DaemonClient.apiRequest("POST", "/api/agy/mcp/manage", {
            action: "remove",
            name: String(name || "")
        }, res => {
            if (!sub) return;
            if (res && res.overview) sub.overviewUpdated(res.overview);
            sub.toastRequested("Removed MCP server " + name, false);
        }, err => {
            if (!sub) return;
            sub.toastRequested(err || "Remove failed", true);
        });
    }

    SettingsGroup {
        title: "Plugins"
        badgeText: sub.pluginsList.length + " installed"
        badgeColor: Theme.textSecondary

        Rectangle {
            visible: sub.pluginsList.length === 0
            Layout.fillWidth: true
            implicitHeight: 50
            color: "transparent"

            Text {
                anchors.centerIn: parent
                text: "No plugins installed."
                color: Theme.textFeedMuted
                font.family: Theme.fontUI
                font.pixelSize: 12
            }
        }

        Repeater {
            model: sub.pluginsList

            delegate: SettingsRow {
                required property var modelData
                required property int index
                readonly property var mcps: sub._list(modelData.mcpServers)
                readonly property var ags: sub._list(modelData.agents)
                showDivider: index > 0
                title: String(modelData.name || "plugin")
                subtitle: mcps.length + " MCP · " + ags.length + " agents" + (modelData.isBuiltin ? " · Built-in" : "")

                SettingsToggle {
                    checked: !!modelData.enabled
                    onToggled: sub.togglePlugin(modelData.name, !modelData.enabled)
                }
            }
        }
    }

    SettingsGroup {
        title: "MCP Servers"
        badgeText: sub.mcpList.length + " configured"
        badgeColor: Theme.textSecondary

        Rectangle {
            visible: sub.mcpList.length === 0
            Layout.fillWidth: true
            implicitHeight: 50
            color: "transparent"

            Text {
                anchors.centerIn: parent
                text: "No MCP servers configured."
                color: Theme.textFeedMuted
                font.family: Theme.fontUI
                font.pixelSize: 12
            }
        }

        Repeater {
            model: sub.mcpList

            delegate: SettingsRow {
                required property var modelData
                required property int index
                showDivider: index > 0
                title: String(modelData.name || "mcp")
                subtitle: String(modelData.source || (modelData.command ? modelData.command : "User config"))

                Row {
                    spacing: 8
                    Layout.alignment: Qt.AlignVCenter

                    Rectangle {
                        anchors.verticalCenter: parent.verticalCenter
                        implicitWidth: mcpStTxt.implicitWidth + 14
                        implicitHeight: 20
                        radius: 10
                        color: modelData.enabled ? Theme.alpha(Theme.green, 0.16) : Theme.alpha(Theme.textPrimary, 0.07)

                        Text {
                            id: mcpStTxt
                            anchors.centerIn: parent
                            text: modelData.enabled ? "Enabled" : "Disabled"
                            color: modelData.enabled ? Theme.green : Theme.textFeedMuted
                            font.family: Theme.fontUI
                            font.pixelSize: 10
                            font.weight: Font.DemiBold
                        }
                    }

                    SettingsButton {
                        visible: !modelData.managedByPlugin
                        icon: "󰆴"
                        variant: "danger"
                        compact: true
                        onClicked: sub.removeMcp(modelData.name)
                    }
                }
            }
        }
    }

    SettingsGroup {
        title: "Installed Skills"
        badgeText: sub.filteredSkills.length + " shown"
        badgeColor: Theme.textSecondary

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
                color: skillSearchIn.activeFocus
                    ? Theme.alpha(Theme.textPrimary, 0.11)
                    : Theme.alpha(Theme.textPrimary, 0.06)

                Behavior on color { ColorAnimation { duration: 120 } }

                TextInput {
                    id: skillSearchIn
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
                    text: sub.skillFilter
                    onTextChanged: sub.skillFilter = text

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        visible: skillSearchIn.text.length === 0
                        text: "Filter skills…"
                        color: Theme.textFeedMuted
                        font.family: Theme.fontUI
                        font.pixelSize: 12
                    }
                }
            }
        }

        Repeater {
            model: sub.filteredSkills

            delegate: SettingsRow {
                required property var modelData
                showDivider: true
                minHeight: 52
                title: String(modelData.name || "skill")
                subtitle: String(modelData.description || "")
            }
        }
    }

    SettingsGroup {
        title: "Related Settings"

        SettingsNavRow {
            showDivider: false
            icon: "󰚩"
            title: "Models & Policies"
            subtitle: "Default model, permission preset, telemetry, and hooks"
            onClicked: sub.selectSubTab("models")
        }

        SettingsNavRow {
            icon: "󰨇"
            title: "Diagnostics"
            subtitle: "Memory usage, PipeWire xruns, logs, and restarts"
            onClicked: sub.navigateRequested("diagnostics", "")
        }
    }
}
