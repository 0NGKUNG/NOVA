import QtQuick
import QtQuick.Layouts
import "../../../config"
import "../../../services"
import ".."

// Agents & Sessions -> Models & Policies sub-page (lazy-loaded, provider-driven permission presets).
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

    Layout.fillWidth: true
    spacing: 24

    function _list(v) {
        return (v && typeof v.length === "number") ? v : [];
    }

    readonly property var permsObj: (sub.overview && sub.overview.permissions) ? sub.overview.permissions : ({})
    readonly property var hookGroupsList: sub._list(sub.overview ? sub.overview.hookGroups : [])

    readonly property var permissionOptions: {
        const raw = sub._list(sub.providerObj ? sub.providerObj.permissionPresets : []);
        if (raw.length > 0) {
            const out = [];
            for (let i = 0; i < raw.length && i < 4; i++) {
                const p = raw[i];
                if (!p) continue;
                const pid = String(p.id || p.value || p || "").trim();
                const plabel = String(p.label || p.name || pid);
                if (pid) out.push({ id: pid, label: plabel });
            }
            if (out.length > 0) return out;
        }
        return [
            { id: "auto", label: "Auto" },
            { id: "ask",  label: "Ask" },
            { id: "plan", label: "Plan" }
        ];
    }

    function setTelemetry(enabled) {
        DaemonClient.apiRequest("POST", "/api/agy/cli-settings", {
            action: "set_telemetry",
            enabled: !!enabled
        }, res => {
            if (!sub) return;
            if (res && res.permissions) {
                const next = Object.assign({}, sub.overview);
                next.permissions = res.permissions;
                sub.overviewUpdated(next);
            }
            sub.toastRequested(enabled ? "Telemetry enabled" : "Telemetry disabled", false);
        }, err => {
            if (!sub) return;
            sub.toastRequested(err || "Update failed", true);
        });
    }

    function setPermissionPreset(preset) {
        if (typeof AgentService.setPermission === "function") {
            AgentService.setPermission(preset);
        } else {
            AgentService.selectedPermission = preset;
            DaemonClient.apiRequest("POST", "/api/session/permission", { permission: preset }, null, null);
        }
        sub.toastRequested("Default permission set to " + preset, false);
    }

    function toggleHookGroup(name, enabled) {
        DaemonClient.apiRequest("POST", "/api/agy/hooks/toggle", {
            name: String(name || ""),
            enabled: !!enabled
        }, res => {
            if (!sub) return;
            if (res && res.hookGroups) {
                const next = Object.assign({}, sub.overview);
                next.hookGroups = res.hookGroups;
                sub.overviewUpdated(next);
            }
            sub.toastRequested((enabled ? "Enabled " : "Disabled ") + name + " hooks", false);
        }, err => {
            if (!sub) return;
            sub.toastRequested(err || "Hook toggle failed", true);
        });
    }

    SettingsGroup {
        title: "Defaults & Telemetry"
        headerRight: [
            SettingsButton {
                icon: "󰑓"
                variant: "ghost"
                compact: true
                onClicked: sub.refreshAdminRequested()
            }
        ]

        SettingsRow {
            showDivider: false
            title: "Active CLI Model"
            subtitle: {
                const pl = sub.permsObj.orchestratorPlanner ? ("Planner: " + sub.permsObj.orchestratorPlanner) : "";
                const ex = sub.permsObj.orchestratorExecutor ? (" · Executor: " + sub.permsObj.orchestratorExecutor) : "";
                return (pl + ex).trim() || ("Configured for " + String((sub.providerObj && sub.providerObj.displayName) || "agent"));
            }

            Rectangle {
                implicitWidth: mdlTxt.implicitWidth + 16
                implicitHeight: 26
                radius: 6
                color: Theme.alpha(Theme.textPrimary, 0.07)

                Text {
                    id: mdlTxt
                    anchors.centerIn: parent
                    text: String(sub.permsObj.cliModel || "Default")
                    color: Theme.textPrimary
                    font.family: Theme.fontMono
                    font.pixelSize: 11
                    font.weight: Font.DemiBold
                }
            }
        }

        SettingsRow {
            title: "Default Permission Preset"
            subtitle: "Controls how sessions request approval before acting."

            SettingsSegmented {
                compact: true
                currentValue: String(AgentService.selectedPermission || (sub.providerObj && sub.providerObj.defaultPermissionPreset) || "auto")
                model: sub.permissionOptions
                onSelected: id => sub.setPermissionPreset(id)
            }
        }

        SettingsRow {
            title: "CLI Telemetry"
            subtitle: "Share anonymous usage diagnostics with the CLI."

            SettingsToggle {
                checked: !!sub.permsObj.enableTelemetry
                onToggled: sub.setTelemetry(!sub.permsObj.enableTelemetry)
            }
        }
    }

    SettingsGroup {
        title: "Hook Groups"
        badgeText: sub.hookGroupsList.length + " groups"
        badgeColor: Theme.textSecondary

        Rectangle {
            visible: sub.hookGroupsList.length === 0
            Layout.fillWidth: true
            implicitHeight: 54
            color: "transparent"

            Text {
                anchors.centerIn: parent
                text: "No hook groups configured."
                color: Theme.textFeedMuted
                font.family: Theme.fontUI
                font.pixelSize: 12
            }
        }

        Repeater {
            model: sub.hookGroupsList

            delegate: SettingsRow {
                required property var modelData
                required property int index
                readonly property var evList: sub._list(modelData.events)
                showDivider: index > 0
                title: String(modelData.name || "hooks")
                subtitle: evList.length > 0 ? evList.join(" · ") : "No events"

                SettingsToggle {
                    checked: !!modelData.enabled
                    onToggled: sub.toggleHookGroup(modelData.name, !modelData.enabled)
                }
            }
        }
    }

    SettingsGroup {
        title: "Related Settings"

        SettingsNavRow {
            showDivider: false
            icon: "󰐱"
            title: "Extensions, Skills & MCP"
            subtitle: "Toggle plugins, inspect MCP servers, and browse skills"
            onClicked: sub.selectSubTab("extensions")
        }

        SettingsNavRow {
            icon: "󰍬"
            title: "Voice & Vision"
            subtitle: "Offline wake word, barge-in RMS, and Computer Use"
            onClicked: sub.navigateRequested("voice", "")
        }
    }
}
