import QtQuick
import QtQuick.Layouts
import "../../config"
import "../../services"

// Agents & Sessions hub page (Phase C): provider-aware Installed Agents registry + lazy sub-pages in agents/*.qml.
SettingsPageShell {
    id: page

    signal selectSubTab(string subId)
    signal navigateRequested(string pageId, string subId)

    property string activeSubTab: ""
    property string activeProviderId: "agy"
    property var overview: ({})
    property var sessions: []

    readonly property var registeredAgents: {
        const raw = page.asList(MissionControlService.agents);
        if (raw.length > 0) return raw;
        return [{
            id: "agy",
            displayName: "Antigravity CLI",
            shortName: "AGY",
            available: true,
            cliVersion: page.overview.cliVersion || "",
            accountTier: page.overview.accountTier || "",
            models: [],
            permissionPresets: [],
            capabilities: ({})
        }];
    }

    readonly property var activeProviderObj: {
        const list = page.registeredAgents;
        for (let i = 0; i < list.length; i++) {
            if (list[i] && String(list[i].id || "") === page.activeProviderId) return list[i];
        }
        return list.length > 0 ? list[0] : ({ id: "agy", displayName: "Antigravity CLI" });
    }

    function _subSource(id) {
        if (id === "account") return Qt.resolvedUrl("agents/AccountSubPage.qml");
        if (id === "models") return Qt.resolvedUrl("agents/ModelsSubPage.qml");
        if (id === "extensions") return Qt.resolvedUrl("agents/ExtensionsSubPage.qml");
        if (id === "sessions") return Qt.resolvedUrl("agents/SessionsSubPage.qml");
        return "";
    }

    function _capSummary(agent) {
        const caps = (agent && agent.capabilities) ? agent.capabilities : ({});
        const names = [];
        if (caps.modelSelection) names.push("Models");
        if (caps.effortSelection) names.push("Effort");
        if (caps.persistentStream) names.push("Stream");
        if (caps.resume) names.push("Resume");
        if (caps.imageAttachments) names.push("Images");
        return names.length > 0 ? names.join(" · ") : "Adapter ready";
    }

    function refreshAdmin() {
        DaemonClient.apiRequest("GET", "/api/agy/admin", null, res => {
            if (!page) return;
            if (res && res.overview) page.overview = res.overview;
        }, err => {
            if (!page) return;
            page.showToast(err || "Failed loading agent overview", true);
        });
    }

    function refreshSessions() {
        const qs = "?provider=" + encodeURIComponent(page.activeProviderId || "agy");
        DaemonClient.apiRequest("GET", "/api/agent/sessions" + qs, null, res => {
            if (!page) return;
            if (res && res.sessions) page.sessions = page.asList(res.sessions);
        }, err => {
            if (!page) return;
            page.showToast(err || "Failed loading sessions", true);
        });
    }

    function refreshAll() {
        page.refreshAdmin();
        page.refreshSessions();
        AgyAuthUsageService.refreshAgyAccount();
        AgyAuthUsageService.refreshAgyUsage(false);
    }

    onActiveSubTabChanged: page.scrollToTopAndFade()
    onActiveProviderIdChanged: page.refreshSessions()

    Component.onCompleted: page.refreshAll()

    // Hub Overview
    ColumnLayout {
        visible: page.activeSubTab === ""
        Layout.fillWidth: true
        spacing: 24

        // Dynamic Installed Agents registry (auto-lists future Claude/Codex/custom adapters)
        SettingsGroup {
            title: "Installed Agents"
            badgeText: page.registeredAgents.length + (page.registeredAgents.length === 1 ? " adapter" : " adapters")
            badgeColor: Theme.textSecondary

            Repeater {
                model: page.registeredAgents

                delegate: SettingsRow {
                    required property var modelData
                    required property int index
                    readonly property bool isSelected: String(modelData.id || "") === page.activeProviderId
                    readonly property bool isAvail: modelData.available !== false
                    readonly property int mdlCount: page.asList(modelData.models).length

                    showDivider: index > 0
                    icon: "󰚩"
                    iconColor: isAvail ? Theme.green : Theme.textFeedMuted
                    title: String(modelData.displayName || modelData.id || "Agent")
                    subtitle: {
                        const parts = [];
                        if (modelData.cliVersion) parts.push("CLI v" + modelData.cliVersion);
                        if (mdlCount > 0) parts.push(mdlCount + " models");
                        parts.push(page._capSummary(modelData));
                        return parts.join(" · ");
                    }

                    Row {
                        spacing: 8
                        Layout.alignment: Qt.AlignVCenter

                        Rectangle {
                            anchors.verticalCenter: parent.verticalCenter
                            implicitWidth: agStTxt.implicitWidth + 14
                            implicitHeight: 20
                            radius: 10
                            color: isAvail ? Theme.alpha(Theme.green, 0.16) : Theme.alpha(Theme.textPrimary, 0.07)

                            Text {
                                id: agStTxt
                                anchors.centerIn: parent
                                text: isAvail ? "Available" : "Unavailable"
                                color: isAvail ? Theme.green : Theme.textFeedMuted
                                font.family: Theme.fontUI
                                font.pixelSize: 10
                                font.weight: Font.DemiBold
                            }
                        }

                        SettingsButton {
                            visible: page.registeredAgents.length > 1 && !isSelected
                            text: "Select"
                            variant: "subtle"
                            compact: true
                            onClicked: page.activeProviderId = String(modelData.id || "agy")
                        }
                    }
                }
            }
        }

        // Control Hub Drill-Downs
        SettingsGroup {
            title: "Agent Control Hub"

            SettingsNavRow {
                showDivider: false
                icon: "󰀄"
                iconColor: AgyAuthUsageService.agyAccountEmail.length > 0 ? Theme.green : Theme.textSubtext0
                title: "Account & Quota"
                subtitle: AgyAuthUsageService.agyAccountEmail.length > 0
                    ? AgyAuthUsageService.agyAccountEmail
                    : "Sign in to manage account and monitor quotas"
                statusText: page.overview.accountTier
                    ? String(page.overview.accountTier)
                    : (AgyAuthUsageService.agyAccountEmail.length > 0 ? "Signed in" : "Signed out")
                statusColor: AgyAuthUsageService.agyAccountEmail.length > 0 ? Theme.green : Theme.textSubtle
                onClicked: page.selectSubTab("account")
            }

            SettingsNavRow {
                icon: "󰚩"
                title: "Models & Policies"
                subtitle: "Default model, permission preset, telemetry, and hook groups"
                statusText: page.overview.cliVersion ? ("CLI v" + page.overview.cliVersion) : String(AgentService.selectedPermission || "auto")
                onClicked: page.selectSubTab("models")
            }

            SettingsNavRow {
                icon: "󰐱"
                title: "Extensions, Skills & MCP"
                subtitle: "Toggle plugins, inspect MCP servers, and browse installed skills"
                statusText: page.asList(page.overview.plugins).length + "p · "
                    + page.asList(page.overview.mcpServers).length + " mcp · "
                    + page.asList(page.overview.skills).length + " skills"
                onClicked: page.selectSubTab("extensions")
            }

            SettingsNavRow {
                icon: "󰋚"
                title: "Session History"
                subtitle: "Search and clean up saved CLI conversations"
                statusText: page.asList(page.sessions).length + " sessions"
                onClicked: page.selectSubTab("sessions")
            }
        }

        SettingsGroup {
            title: "Related Settings"

            SettingsNavRow {
                showDivider: false
                icon: "󰌆"
                title: "API & Providers"
                subtitle: "Gemini failover pool and optional chat provider keys"
                onClicked: page.navigateRequested("api", "")
            }

            SettingsNavRow {
                icon: "󰋚"
                title: "Memory & Privacy"
                subtitle: "Shared memory, thread cleanup, and Computer Use audit log"
                onClicked: page.navigateRequested("memory", "")
            }
        }
    }

    // Lazy Sub-Page Loader
    Loader {
        id: subLoader
        visible: page.activeSubTab !== ""
        active: page.activeSubTab !== ""
        Layout.fillWidth: true
        source: page._subSource(page.activeSubTab)
    }

    Binding { target: subLoader.item; property: "providerId"; value: page.activeProviderId; when: !!subLoader.item }
    Binding { target: subLoader.item; property: "providerObj"; value: page.activeProviderObj; when: !!subLoader.item }
    Binding { target: subLoader.item; property: "overview"; value: page.overview; when: !!subLoader.item }
    Binding { target: subLoader.item; property: "sessions"; value: page.sessions; when: !!subLoader.item }

    Connections {
        target: subLoader.item
        ignoreUnknownSignals: true
        function onToastRequested(msg, isErr) {
            page.showToast(msg, isErr);
        }
        function onSelectSubTab(id) {
            page.selectSubTab(String(id || ""));
        }
        function onNavigateRequested(pageId, subId) {
            page.navigateRequested(pageId, subId);
        }
        function onRefreshAdminRequested() {
            page.refreshAdmin();
        }
        function onRefreshSessionsRequested() {
            page.refreshSessions();
        }
        function onOverviewUpdated(nextOverview) {
            page.overview = nextOverview;
        }
    }
}
