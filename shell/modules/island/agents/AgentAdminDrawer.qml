import QtQuick
import QtQuick.Layouts
import "../../../config"
import "../../../components"
import "../../../services"
import "AgentThemeUtils.js" as U

// Unified flush inline AGY Admin drawer: MCP | Plugins | Skills | Hooks | Config | Remote
DrawerShell {
    id: adminDrawer

    required property var controller
    property string initialSection: "mcp"
    property string activeSection: "mcp"
    property var overview: null
    property bool loading: false
    property string errorText: ""
    property int selectedIndex: 0
    property bool _alive: true

    Component.onDestruction: adminDrawer._alive = false

    readonly property var sections: [
        { id: "mcp",     label: "MCP" },
        { id: "plugins", label: "Plugins" },
        { id: "skills",  label: "Skills" },
        { id: "hooks",   label: "Hooks" },
        { id: "config",  label: "Config" },
        { id: "remote",  label: "Remote" }
    ]

    readonly property var currentItems: {
        const ov = adminDrawer.overview;
        if (!ov) return [];
        if (adminDrawer.activeSection === "mcp") return AgentService.asList(ov.mcpServers);
        if (adminDrawer.activeSection === "plugins") return AgentService.asList(ov.plugins);
        if (adminDrawer.activeSection === "skills") return AgentService.asList(ov.skills);
        if (adminDrawer.activeSection === "hooks") return AgentService.asList(ov.hookGroups);
        if (adminDrawer.activeSection === "config") {
            const p = ov.permissions || {};
            const ws = AgentService.effectiveWorkspacePath;
            const trusted = AgentService.asList(p.trustedWorkspaces);
            let isTrusted = false;
            for (let i = 0; i < trusted.length; i++) {
                if (String(trusted[i]).toLowerCase() === ws.toLowerCase()) isTrusted = true;
            }
            return [
                { id: "telemetry", title: "Telemetry", subtitle: p.enableTelemetry ? "Enabled" : "Disabled", enabled: !!p.enableTelemetry },
                { id: "trust_ws", title: "Trust current workspace", subtitle: ws, enabled: isTrusted },
                { id: "sandbox", title: "Session Sandbox mode", subtitle: AgentService.sandboxEnabled ? "Enabled for prompts" : "Disabled", enabled: AgentService.sandboxEnabled },
                { id: "cli_model", title: "CLI default model", subtitle: String(p.cliModel || "auto"), infoOnly: true },
                { id: "settings_path", title: "Settings file", subtitle: String(p.settingsPath || ""), infoOnly: true }
            ];
        }
        if (adminDrawer.activeSection === "remote") {
            const rc = ov.remoteControl || {};
            return [
                {
                    id: "remote_toggle",
                    title: rc.running ? "Stop Remote Control" : "Start Remote Control",
                    subtitle: String(rc.statusText || (rc.running ? "Running" : "Stopped")),
                    enabled: !!rc.running
                }
            ];
        }
        return [];
    }

    title: ""
    hintText: ""
    implicitHeight: 296

    function focusModal() {
        adminDrawer.focusDrawer();
    }

    function loadAdmin() {
        adminDrawer.loading = true;
        adminDrawer.errorText = "";
        AgentService.fetchAgyAdmin(res => {
            if (!adminDrawer || !adminDrawer._alive) return;
            adminDrawer.loading = false;
            if (res && res.ok && res.overview) {
                adminDrawer.overview = res.overview;
            } else {
                adminDrawer.errorText = (res && res.error) ? String(res.error) : "Could not load AGY admin overview";
            }
        });
    }

    function stepSection(delta) {
        let idx = 0;
        for (let i = 0; i < adminDrawer.sections.length; i++) {
            if (adminDrawer.sections[i].id === adminDrawer.activeSection) { idx = i; break; }
        }
        const nextIdx = Math.max(0, Math.min(adminDrawer.sections.length - 1, idx + delta));
        if (nextIdx !== idx) {
            adminDrawer.activeSection = adminDrawer.sections[nextIdx].id;
            adminDrawer.selectedIndex = 0;
        }
    }

    function activateItem(idx) {
        const items = adminDrawer.currentItems;
        if (idx < 0 || idx >= items.length) return;
        const item = items[idx];
        const sec = adminDrawer.activeSection;

        if (sec === "mcp") {
            const action = item.enabled ? "disable" : "enable";
            const name = String(item.name || "");
            AgentService.manageAgyMcp({ action: action, name: name, workspacePath: AgentService.effectiveWorkspacePath }, res => {
                if (!adminDrawer || !adminDrawer._alive) return;
                if (res && res.ok) {
                    if (res.overview) adminDrawer.overview = res.overview;
                    adminDrawer.controller.showCliToast("MCP " + name + " " + action + "d");
                } else {
                    adminDrawer.controller.showCliToast((res && res.error) ? String(res.error) : ("Failed to " + action + " MCP " + name));
                }
            });
        } else if (sec === "plugins") {
            const nextEn = !item.enabled;
            const name = String(item.name || "");
            AgentService.toggleAgyPlugin(name, nextEn, res => {
                if (!adminDrawer || !adminDrawer._alive) return;
                if (res && res.ok) {
                    if (res.overview) adminDrawer.overview = res.overview;
                    adminDrawer.controller.showCliToast("Plugin " + name + (nextEn ? " enabled" : " disabled"));
                } else {
                    adminDrawer.controller.showCliToast((res && res.error) ? String(res.error) : ("Failed to update plugin " + name));
                }
            });
        } else if (sec === "hooks") {
            const nextEn = !item.enabled;
            const name = String(item.name || "");
            AgentService.toggleAgyHookGroup(name, nextEn, res => {
                if (!adminDrawer || !adminDrawer._alive) return;
                if (res && res.ok) {
                    if (res.hookGroups) {
                        const copy = Object.assign({}, adminDrawer.overview);
                        copy.hookGroups = res.hookGroups;
                        adminDrawer.overview = copy;
                    }
                    adminDrawer.controller.showCliToast("Hook " + name + (nextEn ? " on" : " off"));
                } else {
                    adminDrawer.controller.showCliToast((res && res.error) ? String(res.error) : ("Failed to toggle hook " + name));
                }
            });
        } else if (sec === "config") {
            if (item.infoOnly) return;
            if (item.id === "telemetry") {
                const nextEn = !item.enabled;
                AgentService.updateAgyCliSettings({ action: "set_telemetry", enabled: nextEn }, res => {
                    if (!adminDrawer || !adminDrawer._alive) return;
                    if (res && res.ok) {
                        adminDrawer.loadAdmin();
                        adminDrawer.controller.showCliToast("Telemetry " + (nextEn ? "on" : "off"));
                    } else {
                        adminDrawer.controller.showCliToast((res && res.error) ? String(res.error) : "Failed to update telemetry");
                    }
                });
            } else if (item.id === "trust_ws") {
                const nextTrust = !item.enabled;
                const act = nextTrust ? "add_trusted" : "remove_trusted";
                AgentService.updateAgyCliSettings({ action: act, path: AgentService.effectiveWorkspacePath }, res => {
                    if (!adminDrawer || !adminDrawer._alive) return;
                    if (res && res.ok) {
                        adminDrawer.loadAdmin();
                        adminDrawer.controller.showCliToast(nextTrust ? "Workspace trusted" : "Trust removed");
                    } else {
                        adminDrawer.controller.showCliToast((res && res.error) ? String(res.error) : "Failed to update workspace trust");
                    }
                });
            } else if (item.id === "sandbox") {
                const on = AgentService.toggleSandbox();
                adminDrawer.controller.showCliToast("Sandbox " + (on ? "ON" : "OFF"));
            }
        } else if (sec === "remote") {
            const act = item.enabled ? "stop" : "start";
            AgentService.controlAgyRemote(act, "", false, res => {
                if (!adminDrawer || !adminDrawer._alive) return;
                if (res && res.ok) {
                    adminDrawer.loadAdmin();
                    adminDrawer.controller.showCliToast("Remote control: " + act);
                } else {
                    adminDrawer.controller.showCliToast((res && res.error) ? String(res.error) : ("Remote control " + act + " failed"));
                }
            });
        } else if (sec === "skills" && item.name) {
            adminDrawer.controller.setComposerText("/" + String(item.name) + " ");
            adminDrawer.controller.closePopover();
        }
    }

    Component.onCompleted: {
        adminDrawer.activeSection = adminDrawer.initialSection || "mcp";
        adminDrawer.loadAdmin();
    }

    onInitialSectionChanged: {
        if (adminDrawer.initialSection) {
            adminDrawer.activeSection = adminDrawer.initialSection;
            adminDrawer.selectedIndex = 0;
        }
    }

    onCloseRequested: adminDrawer.controller.closePopover()
    onTabSwitchRequested: index => {
        if (typeof IslandState !== "undefined") IslandState.selectTabIndex(index);
    }
    onKeyPressed: event => {
        if (event.key === Qt.Key_Left || event.key === Qt.Key_Right) {
            adminDrawer.stepSection(event.key === Qt.Key_Right ? 1 : -1);
            event.accepted = true;
            return;
        }
        if (event.key === Qt.Key_Tab || event.key === Qt.Key_Backtab) {
            const back = (event.key === Qt.Key_Backtab) || !!(event.modifiers & Qt.ShiftModifier);
            adminDrawer.stepSection(back ? -1 : 1);
            event.accepted = true;
            return;
        }
        if (event.key === Qt.Key_Down || event.key === Qt.Key_Up) {
            const n = adminDrawer.currentItems.length;
            if (n > 0) {
                adminDrawer.selectedIndex = Math.max(0, Math.min(n - 1, adminDrawer.selectedIndex + (event.key === Qt.Key_Down ? 1 : -1)));
            }
            event.accepted = true;
            return;
        }
        if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
            adminDrawer.activateItem(adminDrawer.selectedIndex);
            event.accepted = true;
            return;
        }
        if (event.key === Qt.Key_R) {
            adminDrawer.loadAdmin();
            event.accepted = true;
            return;
        }
        if (U.isNavKey(event.key)) event.accepted = true;
    }

    ColumnLayout {
        Layout.fillWidth: true
        Layout.fillHeight: true
        Layout.leftMargin: 4
        Layout.rightMargin: 4
        spacing: 8

        // Section tabs header
        RowLayout {
            Layout.fillWidth: true
            spacing: 4

            Repeater {
                model: adminDrawer.sections
                delegate: Rectangle {
                    required property var modelData
                    readonly property bool isCur: modelData.id === adminDrawer.activeSection
                    height: 24
                    radius: 6
                    implicitWidth: secTxt.implicitWidth + 16
                    color: isCur ? Theme.islandPillHover : (secMouse.containsMouse ? Theme.glassPillHover : "transparent")

                    Text {
                        id: secTxt
                        anchors.centerIn: parent
                        text: modelData.label
                        color: parent.isCur ? Theme.accent : Theme.textMuted
                        font.family: Theme.fontUI
                        font.pixelSize: 10
                        font.weight: parent.isCur ? Font.DemiBold : Font.Normal
                    }

                    Rectangle {
                        visible: parent.isCur
                        anchors.bottom: parent.bottom
                        anchors.horizontalCenter: parent.horizontalCenter
                        width: Math.max(16, parent.width - 12)
                        height: 2
                        radius: 1
                        color: Theme.accent
                    }

                    MouseArea {
                        id: secMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            adminDrawer.activeSection = modelData.id;
                            adminDrawer.selectedIndex = 0;
                            adminDrawer.focusDrawer();
                        }
                    }
                }
            }

            Item { Layout.fillWidth: true }

            Text {
                text: adminDrawer.loading ? "Loading..." : "←→ tab · ↑↓ · Space/↵ toggle · R · Esc"
                color: Theme.textDim
                font.family: Theme.fontIcon
                font.pixelSize: 9
            }
        }

        Text {
            visible: adminDrawer.errorText.length > 0
            Layout.fillWidth: true
            text: adminDrawer.errorText
            color: Theme.red
            font.family: Theme.fontIcon
            font.pixelSize: 10
        }

        Text {
            visible: !adminDrawer.loading && adminDrawer.currentItems.length === 0 && adminDrawer.errorText.length === 0
            Layout.fillWidth: true
            Layout.topMargin: 14
            horizontalAlignment: Text.AlignHCenter
            text: "No items in " + adminDrawer.activeSection
            color: Theme.textDim
            font.family: Theme.fontUI
            font.pixelSize: 11
        }

        ListView {
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            spacing: 2
            boundsBehavior: Flickable.StopAtBounds
            model: adminDrawer.currentItems

            delegate: Rectangle {
                required property var modelData
                required property int index
                readonly property bool kbSelected: index === adminDrawer.selectedIndex
                readonly property string rowTitle: String((modelData && (modelData.title || modelData.name)) || "")
                readonly property string rowSub: String((modelData && (modelData.subtitle || modelData.description || modelData.command || modelData.url || (modelData.events ? AgentService.asList(modelData.events).join(", ") : ""))) || "")
                readonly property bool hasToggle: adminDrawer.activeSection !== "skills" && !(modelData && modelData.infoOnly)
                readonly property bool isOn: !!(modelData && modelData.enabled)

                width: parent ? parent.width : 0
                height: 36
                radius: 7
                color: kbSelected ? Theme.islandPill : (admMouse.containsMouse ? Theme.glassPillHover : "transparent")

                MouseArea {
                    id: admMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        adminDrawer.selectedIndex = index;
                        adminDrawer.activateItem(index);
                        adminDrawer.focusDrawer();
                    }
                }

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 10
                    anchors.rightMargin: 10
                    spacing: 8

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 0

                        Text {
                            Layout.fillWidth: true
                            text: parent.parent.parent.rowTitle
                            color: parent.parent.parent.kbSelected ? Theme.textPrimary : Theme.textSecondary
                            font.family: Theme.fontUI
                            font.pixelSize: 11
                            font.weight: parent.parent.parent.kbSelected ? Font.DemiBold : Font.Normal
                            elide: Text.ElideRight
                        }

                        Text {
                            visible: parent.parent.parent.rowSub.length > 0
                            Layout.fillWidth: true
                            text: parent.parent.parent.rowSub
                            color: Theme.textDim
                            font.family: Theme.fontIcon
                            font.pixelSize: 9
                            elide: Text.ElideRight
                        }
                    }

                    Rectangle {
                        visible: parent.parent.hasToggle
                        height: 18
                        radius: 9
                        implicitWidth: stTxt.implicitWidth + 12
                        color: parent.parent.isOn ? Theme.successTint : Theme.alpha(Theme.textSecondary, 0.14)

                        Text {
                            id: stTxt
                            anchors.centerIn: parent
                            text: parent.parent.parent.isOn ? "ON" : "OFF"
                            color: parent.parent.parent.isOn ? Theme.green : Theme.textMuted
                            font.family: Theme.fontIcon
                            font.pixelSize: 9
                            font.weight: Font.DemiBold
                        }
                    }

                    Text {
                        visible: adminDrawer.activeSection === "skills"
                        text: "Use ↵"
                        color: Theme.accent
                        font.family: Theme.fontIcon
                        font.pixelSize: 9
                    }
                }
            }
        }
    }
}
