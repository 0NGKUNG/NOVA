import QtQuick
import QtQuick.Layouts
import "../../config"
import "../../services"

// Agents & Sessions page (Phase C): Hub -> Breadcrumb Drill-Down + Related Settings.
// Manages AGY account/quotas, models/policies/hooks, plugins/MCP/skills, and saved CLI sessions.
Flickable {
    id: page

    contentWidth: width
    contentHeight: col.implicitHeight + 48
    clip: true
    boundsBehavior: Flickable.StopAtBounds

    signal selectSubTab(string subId)
    signal navigateRequested(string pageId, string subId)

    property string activeSubTab: ""
    property bool _barReady: false
    property var overview: ({})
    property var sessions: []
    property string skillFilter: ""
    property string sessionFilter: ""
    property bool loading: false
    property string toastText: ""
    property bool toastError: false

    function _list(v) {
        return (v && typeof v.length === "number") ? v : [];
    }

    function _basename(p) {
        const clean = String(p || "").replace(/[\/\\]+$/, "");
        if (!clean) return "";
        const idx = clean.lastIndexOf("/");
        return idx >= 0 ? clean.slice(idx + 1) : clean;
    }

    readonly property var pluginsList: page._list(page.overview.plugins)
    readonly property var mcpList: page._list(page.overview.mcpServers)
    readonly property var skillsList: page._list(page.overview.skills)
    readonly property var hookGroupsList: page._list(page.overview.hookGroups)
    readonly property var permsObj: (page.overview && page.overview.permissions) ? page.overview.permissions : ({})

    readonly property var filteredSkills: {
        const q = String(page.skillFilter || "").trim().toLowerCase();
        const src = page.skillsList;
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

    readonly property var filteredSessions: {
        const q = String(page.sessionFilter || "").trim().toLowerCase();
        const src = page._list(page.sessions);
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

    readonly property var quotaWindows: {
        const usage = AgyAuthUsageService.agyUsage;
        if (!usage || !usage.windows) return [];
        const raw = usage.windows;
        if (typeof raw.length === "number") {
            const out = [];
            for (let i = 0; i < raw.length; i++) {
                const w = raw[i];
                if (!w) continue;
                const pct = w.remainingPercent !== undefined
                    ? Number(w.remainingPercent)
                    : (w.remainingPct !== undefined
                        ? Number(w.remainingPct)
                        : (w.percent !== undefined ? Number(w.percent) : (w.usedPct !== undefined ? (100 - Number(w.usedPct)) : 0)));
                out.push({
                    label: String(w.label || w.name || w.id || "Quota"),
                    detail: String(w.resetLabel || w.resetsAt || w.window || ""),
                    pct: Math.max(0, Math.min(100, Math.round(isNaN(pct) ? 0 : pct)))
                });
            }
            return out;
        }
        const keys = Object.keys(raw);
        const mapped = [];
        for (let k = 0; k < keys.length; k++) {
            const key = keys[k];
            const w = raw[key];
            if (!w || typeof w !== "object") continue;
            const pct = w.remainingPercent !== undefined
                ? Number(w.remainingPercent)
                : (w.remainingPct !== undefined
                    ? Number(w.remainingPct)
                    : (w.percent !== undefined ? Number(w.percent) : 0));
            mapped.push({
                label: String(w.label || key),
                detail: String(w.resetLabel || w.resetsAt || ""),
                pct: Math.max(0, Math.min(100, Math.round(isNaN(pct) ? 0 : pct)))
            });
        }
        return mapped;
    }

    Timer {
        id: toastTimer
        interval: 2800
        onTriggered: page.toastText = ""
    }

    function showToast(msg, isErr) {
        page.toastText = String(msg || "");
        page.toastError = !!isErr;
        if (page.toastText.length > 0) toastTimer.restart();
    }

    function refreshAdmin() {
        page.loading = true;
        DaemonClient.apiRequest("GET", "/api/agy/admin", null, res => {
            if (!page) return;
            page.loading = false;
            if (res && res.overview) page.overview = res.overview;
        }, err => {
            if (!page) return;
            page.loading = false;
            page.showToast(err || "Failed loading AGY overview", true);
        });
    }

    function refreshSessions() {
        DaemonClient.apiRequest("GET", "/api/agent/sessions", null, res => {
            if (!page) return;
            if (res && res.sessions) page.sessions = page._list(res.sessions);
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

    function setTelemetry(enabled) {
        DaemonClient.apiRequest("POST", "/api/agy/cli-settings", {
            action: "set_telemetry",
            enabled: !!enabled
        }, res => {
            if (res && res.permissions) {
                const next = Object.assign({}, page.overview);
                next.permissions = res.permissions;
                page.overview = next;
            }
            page.showToast(enabled ? "Telemetry enabled" : "Telemetry disabled", false);
        }, err => page.showToast(err || "Update failed", true));
    }

    function setPermissionPreset(preset) {
        if (typeof AgentService.setPermission === "function") {
            AgentService.setPermission(preset);
        } else {
            AgentService.selectedPermission = preset;
            DaemonClient.apiRequest("POST", "/api/session/permission", { permission: preset }, null, null);
        }
        page.showToast("Default permission set to " + preset, false);
    }

    function toggleHookGroup(name, enabled) {
        DaemonClient.apiRequest("POST", "/api/agy/hooks/toggle", {
            name: String(name || ""),
            enabled: !!enabled
        }, res => {
            if (res && res.hookGroups) {
                const next = Object.assign({}, page.overview);
                next.hookGroups = res.hookGroups;
                page.overview = next;
            }
            page.showToast((enabled ? "Enabled " : "Disabled ") + name + " hooks", false);
        }, err => page.showToast(err || "Hook toggle failed", true));
    }

    function togglePlugin(name, enable) {
        DaemonClient.apiRequest("POST", "/api/agy/plugin/toggle", {
            name: String(name || ""),
            enable: !!enable
        }, res => {
            if (res && res.overview) page.overview = res.overview;
            page.showToast((enable ? "Enabled " : "Disabled ") + name, false);
        }, err => page.showToast(err || "Plugin toggle failed", true));
    }

    function removeMcp(name) {
        DaemonClient.apiRequest("POST", "/api/agy/mcp/manage", {
            action: "remove",
            name: String(name || "")
        }, res => {
            if (res && res.overview) page.overview = res.overview;
            page.showToast("Removed MCP server " + name, false);
        }, err => page.showToast(err || "Remove failed", true));
    }

    function deleteSession(sessionId) {
        DaemonClient.apiRequest("POST", "/api/agent/sessions/delete", {
            provider: "agy",
            sessionIds: [String(sessionId || "")]
        }, () => {
            page.refreshSessions();
            page.showToast("Deleted session", false);
        }, err => page.showToast(err || "Delete failed", true));
    }

    function resetWorkers() {
        DaemonClient.apiRequest("POST", "/api/agy/workers/reset", {}, () => {
            page.showToast("Reset AGY workers", false);
            page.refreshAdmin();
        }, err => page.showToast(err || "Reset failed", true));
    }

    NumberAnimation {
        id: subTabFade
        target: col
        property: "opacity"
        from: 0.0
        to: 1.0
        duration: 130
        easing.type: Easing.OutCubic
    }

    onActiveSubTabChanged: {
        page.contentY = 0;
        subTabFade.restart();
    }

    Component.onCompleted: {
        page.refreshAll();
        Qt.callLater(() => page._barReady = true);
    }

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

        // ============================================================
        // HUB OVERVIEW
        // ============================================================
        ColumnLayout {
            visible: page.activeSubTab === ""
            Layout.fillWidth: true
            spacing: 24

            SettingsGroup {
                title: "Agent Control Hub"

                SettingsNavRow {
                    showDivider: false
                    icon: "󰀄"
                    iconColor: AgyAuthUsageService.agyAccountEmail.length > 0 ? Theme.green : Theme.textSubtext0
                    title: "Account & Quota"
                    subtitle: AgyAuthUsageService.agyAccountEmail.length > 0
                        ? AgyAuthUsageService.agyAccountEmail
                        : "Sign in to manage AGY account and monitor quotas"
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
                    statusText: page.pluginsList.length + "p · " + page.mcpList.length + " mcp · " + page.skillsList.length + " skills"
                    onClicked: page.selectSubTab("extensions")
                }

                SettingsNavRow {
                    icon: "󰋚"
                    title: "Session History"
                    subtitle: "Search and clean up saved AGY CLI conversations"
                    statusText: page._list(page.sessions).length + " sessions"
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

        // ============================================================
        // SUB-PAGE: ACCOUNT & QUOTA
        // ============================================================
        ColumnLayout {
            visible: page.activeSubTab === "account"
            Layout.fillWidth: true
            spacing: 24

            SettingsGroup {
                title: "AGY Account"
                badgeText: AgyAuthUsageService.agyAccountEmail.length > 0 ? "Signed in" : "Signed out"
                badgeColor: AgyAuthUsageService.agyAccountEmail.length > 0 ? Theme.green : Theme.textFeedMuted

                headerRight: [
                    SettingsButton {
                        icon: "󰑓"
                        variant: "ghost"
                        compact: true
                        onClicked: page.refreshAll()
                    }
                ]

                SettingsRow {
                    showDivider: false
                    title: AgyAuthUsageService.agyAccountEmail.length > 0
                        ? AgyAuthUsageService.agyAccountEmail
                        : "Not signed in"
                    subtitle: {
                        if (AgyAuthUsageService.agyAuthError.length > 0) return AgyAuthUsageService.agyAuthError;
                        if (AgyAuthUsageService.agyAuthStatus.length > 0) return AgyAuthUsageService.agyAuthStatus;
                        const tier = page.overview.accountTier ? String(page.overview.accountTier) : "Standard";
                        const ver = page.overview.cliVersion ? (" · CLI v" + page.overview.cliVersion) : "";
                        return tier + ver;
                    }

                    Row {
                        spacing: 8
                        Layout.alignment: Qt.AlignVCenter

                        SettingsButton {
                            visible: AgyAuthUsageService.agyAuthLoggingIn
                            text: "Cancel"
                            variant: "ghost"
                            compact: true
                            onClicked: AgyAuthUsageService.cancelAgyLogin()
                        }

                        SettingsButton {
                            visible: !AgyAuthUsageService.agyAuthLoggingIn && AgyAuthUsageService.agyAccountEmail.length === 0
                            text: "Sign in"
                            variant: "primary"
                            compact: true
                            onClicked: AgyAuthUsageService.startAgyLogin()
                        }

                        SettingsButton {
                            visible: !AgyAuthUsageService.agyAuthLoggingIn && AgyAuthUsageService.agyAccountEmail.length > 0
                            text: "Sign out"
                            variant: "subtle"
                            compact: true
                            onClicked: AgyAuthUsageService.logoutAgyAccount()
                        }
                    }
                }

                SettingsRow {
                    title: "Reset Background Workers"
                    subtitle: "Clears cached AGY worker state if account or quota looks stale."

                    SettingsButton {
                        text: "Reset workers"
                        variant: "subtle"
                        compact: true
                        onClicked: page.resetWorkers()
                    }
                }
            }

            SettingsGroup {
                title: "Usage Quotas"
                headerRight: [
                    SettingsButton {
                        text: AgyAuthUsageService.agyUsageLoading ? "Refreshing…" : "Refresh"
                        variant: "subtle"
                        compact: true
                        enabled: !AgyAuthUsageService.agyUsageLoading
                        onClicked: AgyAuthUsageService.refreshAgyUsage(true)
                    }
                ]

                Rectangle {
                    visible: page.quotaWindows.length === 0
                    Layout.fillWidth: true
                    implicitHeight: 54
                    color: "transparent"

                    Text {
                        anchors.centerIn: parent
                        text: AgyAuthUsageService.agyUsageError.length > 0
                            ? AgyAuthUsageService.agyUsageError
                            : (AgyAuthUsageService.agyUsageLoading ? "Loading quota windows…" : "No quota data available yet.")
                        color: Theme.textFeedMuted
                        font.family: Theme.fontUI
                        font.pixelSize: 12
                    }
                }

                Repeater {
                    model: page.quotaWindows

                    delegate: SettingsRow {
                        required property var modelData
                        required property int index
                        showDivider: index > 0
                        title: modelData.label
                        subtitle: modelData.detail

                        RowLayout {
                            spacing: 12

                            Rectangle {
                                Layout.preferredWidth: 164
                                Layout.preferredHeight: 6
                                radius: 3
                                color: Theme.alpha(Theme.textPrimary, 0.14)

                                Rectangle {
                                    height: parent.height
                                    radius: 3
                                    width: parent.width * (modelData.pct / 100)
                                    color: modelData.pct <= 15
                                        ? Theme.red
                                        : (modelData.pct <= 35 ? Theme.peach : Theme.textPrimary)
                                    Behavior on width {
                                        enabled: page._barReady
                                        NumberAnimation { duration: 200; easing.type: Easing.OutCubic }
                                    }
                                }
                            }

                            Rectangle {
                                Layout.preferredWidth: 74
                                implicitHeight: 26
                                radius: 6
                                color: Theme.alpha(Theme.textPrimary, 0.07)

                                Text {
                                    anchors.centerIn: parent
                                    text: modelData.pct + "%"
                                    color: Theme.textPrimary
                                    font.family: Theme.fontMono
                                    font.pixelSize: 11
                                    font.weight: Font.DemiBold
                                }
                            }
                        }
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
                    onClicked: page.selectSubTab("models")
                }

                SettingsNavRow {
                    icon: "󰌆"
                    title: "API & Providers"
                    subtitle: "Gemini failover pool and optional chat provider keys"
                    onClicked: page.navigateRequested("api", "")
                }
            }
        }

        // ============================================================
        // SUB-PAGE: MODELS & POLICIES
        // ============================================================
        ColumnLayout {
            visible: page.activeSubTab === "models"
            Layout.fillWidth: true
            spacing: 24

            SettingsGroup {
                title: "Defaults & Telemetry"
                headerRight: [
                    SettingsButton {
                        icon: "󰑓"
                        variant: "ghost"
                        compact: true
                        onClicked: page.refreshAdmin()
                    }
                ]

                SettingsRow {
                    showDivider: false
                    title: "Active CLI Model"
                    subtitle: {
                        const pl = page.permsObj.orchestratorPlanner ? ("Planner: " + page.permsObj.orchestratorPlanner) : "";
                        const ex = page.permsObj.orchestratorExecutor ? (" · Executor: " + page.permsObj.orchestratorExecutor) : "";
                        return (pl + ex).trim() || "Configured in Antigravity CLI settings.json";
                    }

                    Rectangle {
                        implicitWidth: mdlTxt.implicitWidth + 16
                        implicitHeight: 26
                        radius: 6
                        color: Theme.alpha(Theme.textPrimary, 0.07)

                        Text {
                            id: mdlTxt
                            anchors.centerIn: parent
                            text: String(page.permsObj.cliModel || "Default")
                            color: Theme.textPrimary
                            font.family: Theme.fontMono
                            font.pixelSize: 11
                            font.weight: Font.DemiBold
                        }
                    }
                }

                SettingsRow {
                    title: "Default Permission Preset"
                    subtitle: "Controls how AGY sessions request approval before acting."

                    SettingsSegmented {
                        compact: true
                        currentValue: String(AgentService.selectedPermission || "auto")
                        model: [
                            { id: "auto", label: "Auto" },
                            { id: "ask",  label: "Ask" },
                            { id: "plan", label: "Plan" }
                        ]
                        onSelected: id => page.setPermissionPreset(id)
                    }
                }

                SettingsRow {
                    title: "CLI Telemetry"
                    subtitle: "Share anonymous usage diagnostics with Antigravity CLI."

                    SettingsToggle {
                        checked: !!page.permsObj.enableTelemetry
                        onToggled: page.setTelemetry(!page.permsObj.enableTelemetry)
                    }
                }
            }

            SettingsGroup {
                title: "Hook Groups"
                badgeText: page.hookGroupsList.length + " groups"
                badgeColor: Theme.textSecondary

                Rectangle {
                    visible: page.hookGroupsList.length === 0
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
                    model: page.hookGroupsList

                    delegate: SettingsRow {
                        required property var modelData
                        required property int index
                        readonly property var evList: page._list(modelData.events)
                        showDivider: index > 0
                        title: String(modelData.name || "hooks")
                        subtitle: evList.length > 0 ? evList.join(" · ") : "No events"

                        SettingsToggle {
                            checked: !!modelData.enabled
                            onToggled: page.toggleHookGroup(modelData.name, !modelData.enabled)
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
                    onClicked: page.selectSubTab("extensions")
                }

                SettingsNavRow {
                    icon: "󰍬"
                    title: "Voice & Vision"
                    subtitle: "Offline wake word, barge-in RMS, and Computer Use"
                    onClicked: page.navigateRequested("voice", "")
                }
            }
        }

        // ============================================================
        // SUB-PAGE: EXTENSIONS, SKILLS & MCP
        // ============================================================
        ColumnLayout {
            visible: page.activeSubTab === "extensions"
            Layout.fillWidth: true
            spacing: 24

            SettingsGroup {
                title: "Plugins"
                badgeText: page.pluginsList.length + " installed"
                badgeColor: Theme.textSecondary

                Rectangle {
                    visible: page.pluginsList.length === 0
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
                    model: page.pluginsList

                    delegate: SettingsRow {
                        required property var modelData
                        required property int index
                        readonly property var mcps: page._list(modelData.mcpServers)
                        readonly property var ags: page._list(modelData.agents)
                        showDivider: index > 0
                        title: String(modelData.name || "plugin")
                        subtitle: mcps.length + " MCP · " + ags.length + " agents" + (modelData.isBuiltin ? " · Built-in" : "")

                        SettingsToggle {
                            checked: !!modelData.enabled
                            onToggled: page.togglePlugin(modelData.name, !modelData.enabled)
                        }
                    }
                }
            }

            SettingsGroup {
                title: "MCP Servers"
                badgeText: page.mcpList.length + " configured"
                badgeColor: Theme.textSecondary

                Rectangle {
                    visible: page.mcpList.length === 0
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
                    model: page.mcpList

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
                                onClicked: page.removeMcp(modelData.name)
                            }
                        }
                    }
                }
            }

            SettingsGroup {
                title: "Installed Skills"
                badgeText: page.filteredSkills.length + " shown"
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
                            text: page.skillFilter
                            onTextChanged: page.skillFilter = text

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
                    model: page.filteredSkills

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
                    onClicked: page.selectSubTab("models")
                }

                SettingsNavRow {
                    icon: "󰨇"
                    title: "Diagnostics"
                    subtitle: "Memory usage, PipeWire xruns, logs, and restarts"
                    onClicked: page.navigateRequested("diagnostics", "")
                }
            }
        }

        // ============================================================
        // SUB-PAGE: SESSION HISTORY
        // ============================================================
        ColumnLayout {
            visible: page.activeSubTab === "sessions"
            Layout.fillWidth: true
            spacing: 24

            SettingsGroup {
                title: "Saved CLI Sessions"
                badgeText: page._list(page.sessions).length + " total"
                badgeColor: Theme.textSecondary

                headerRight: [
                    SettingsButton {
                        icon: "󰑓"
                        variant: "ghost"
                        compact: true
                        onClicked: page.refreshSessions()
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
                            text: page.sessionFilter
                            onTextChanged: page.sessionFilter = text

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
                    visible: page.filteredSessions.length === 0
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
                    model: page.filteredSessions.slice(0, 40)

                    delegate: SettingsRow {
                        required property var modelData
                        showDivider: true
                        minHeight: 52
                        interactive: true
                        title: String(modelData.title || modelData.originalTitle || "Untitled session")
                        subtitle: page._basename(modelData.cwd) || String(modelData.cwd || "")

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
                            onClicked: page.deleteSession(modelData.sessionId)
                        }
                    }
                }

                Rectangle {
                    visible: page.filteredSessions.length > 40
                    Layout.fillWidth: true
                    implicitHeight: 40
                    color: "transparent"

                    Text {
                        anchors.centerIn: parent
                        text: "Showing first 40 of " + page.filteredSessions.length + " sessions — narrow with search."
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
                    onClicked: page.navigateRequested("memory", "")
                }

                SettingsNavRow {
                    icon: "󰀄"
                    title: "Account & Quota"
                    subtitle: "AGY sign-in status and usage quota windows"
                    onClicked: page.selectSubTab("account")
                }
            }
        }
    }

    SettingsScrollBar { flickable: page }
}
