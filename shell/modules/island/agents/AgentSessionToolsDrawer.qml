import QtQuick
import QtQuick.Layouts
import "../../../config"
import "../../../components"
import "../../../services"
import "AgentThemeUtils.js" as U

// Compact multi-mode inline drawer for: rename | add_dir | agents | artifact | tasks
DrawerShell {
    id: toolsDrawer

    required property var controller
    property string mode: "tasks"
    property var session: null
    property var selectedArtifact: null
    property string artifactContent: ""
    property bool artifactLoading: false
    property int selectedIndex: 0
    property bool _alive: true
    property string _loadedArtifactPath: ""

    Component.onDestruction: toolsDrawer._alive = false

    readonly property var sessionArtifacts: {
        const out = [];
        if (!toolsDrawer.session) return out;
        const top = AgentService.asList(toolsDrawer.session.artifacts);
        for (let i = 0; i < top.length; i++) if (top[i]) out.push(top[i]);
        const turns = AgentService.asList(toolsDrawer.session.turns);
        for (let t = turns.length - 1; t >= 0; t--) {
            const ta = turns[t] ? AgentService.asList(turns[t].artifacts) : [];
            for (let j = 0; j < ta.length; j++) if (ta[j]) out.push(ta[j]);
        }
        return out;
    }

    readonly property var queuedList: toolsDrawer.session ? AgentService.asList(toolsDrawer.session.queuedMessages) : []
    readonly property var subagentsList: toolsDrawer.session ? AgentService.asList(toolsDrawer.session.subagents) : []
    readonly property var agentOptions: {
        const out = [{ id: "", label: "Default AGY Agent" }];
        const list = AgentService.asList(AgentService.agyCustomAgents);
        for (let i = 0; i < list.length; i++) {
            const name = String(list[i] || "").trim();
            if (name) out.push({ id: name, label: name });
        }
        return out;
    }

    title: {
        if (toolsDrawer.mode === "rename") return "Rename Conversation";
        if (toolsDrawer.mode === "add_dir") return "Extra Session Directories";
        if (toolsDrawer.mode === "agents") return "Custom Agent Profile";
        if (toolsDrawer.mode === "artifact") return toolsDrawer.selectedArtifact ? ("Artifact · " + String(toolsDrawer.selectedArtifact.fileName || U.basename(toolsDrawer.selectedArtifact.path))) : "Session Artifacts";
        return "Tasks, Queue & Subagents";
    }
    hintText: toolsDrawer.mode === "rename" || toolsDrawer.mode === "add_dir" ? "↵ save · Esc" : "Esc"
    implicitHeight: {
        if (toolsDrawer.mode === "rename") return 82;
        if (toolsDrawer.mode === "add_dir") return 196;
        if (toolsDrawer.mode === "artifact" && toolsDrawer.artifactContent.length > 0) return 300;
        return 216;
    }

    function focusModal() {
        if (toolsDrawer.mode === "rename") renameInput.forceActiveFocus();
        else if (toolsDrawer.mode === "add_dir") dirInput.forceActiveFocus();
        else toolsDrawer.focusDrawer();
    }

    function openArtifact(art) {
        if (!art) return;
        const p = String(art.path || "");
        // Guard against double IPC from Component.onCompleted + onSelectedArtifactChanged
        if (p && p === toolsDrawer._loadedArtifactPath && (toolsDrawer.artifactLoading || toolsDrawer.artifactContent.length > 0)) {
            return;
        }
        toolsDrawer._loadedArtifactPath = p;
        toolsDrawer.selectedArtifact = art;
        toolsDrawer.artifactLoading = true;
        toolsDrawer.artifactContent = "";
        const convId = toolsDrawer.session ? String(toolsDrawer.session.conversationId || "") : "";
        AgentService.readArtifact(convId, p, res => {
            if (!toolsDrawer || !toolsDrawer._alive) return;
            toolsDrawer.artifactLoading = false;
            if (res && res.ok) toolsDrawer.artifactContent = String(res.content || "");
            else toolsDrawer.artifactContent = "Failed to load artifact: " + String((res && res.error) || "unknown error");
        });
    }

    Component.onCompleted: {
        if (toolsDrawer.mode === "rename" && toolsDrawer.session) {
            renameInput.text = String(toolsDrawer.session.customTitle || toolsDrawer.session.lastUserInput || "").slice(0, 80);
            renameInput.selectAll();
        }
        if (toolsDrawer.mode === "artifact" && toolsDrawer.selectedArtifact) {
            toolsDrawer.openArtifact(toolsDrawer.selectedArtifact);
        }
    }

    onSelectedArtifactChanged: {
        if (toolsDrawer.mode === "artifact" && toolsDrawer.selectedArtifact) {
            toolsDrawer.openArtifact(toolsDrawer.selectedArtifact);
        }
    }

    onCloseRequested: toolsDrawer.controller.closePopover()
    onTabSwitchRequested: index => {
        if (typeof IslandState !== "undefined") IslandState.selectTabIndex(index);
    }
    onKeyPressed: event => {
        if (toolsDrawer.mode === "agents") {
            const n = toolsDrawer.agentOptions.length;
            if (event.key === Qt.Key_Down || event.key === Qt.Key_Up) {
                toolsDrawer.selectedIndex = Math.max(0, Math.min(n - 1, toolsDrawer.selectedIndex + (event.key === Qt.Key_Down ? 1 : -1)));
                event.accepted = true;
                return;
            }
            if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                const opt = toolsDrawer.agentOptions[toolsDrawer.selectedIndex];
                if (opt) {
                    AgentService.setCustomAgent(opt.id);
                    toolsDrawer.controller.showCliToast("Agent: " + opt.label);
                }
                toolsDrawer.controller.closePopover();
                event.accepted = true;
                return;
            }
        }
        if (U.isNavKey(event.key)) event.accepted = true;
    }

    // ---- RENAME MODE ----
    Rectangle {
        visible: toolsDrawer.mode === "rename"
        Layout.fillWidth: true
        height: 32
        radius: 8
        color: Theme.surfaceRecessed

        TextInput {
            id: renameInput
            anchors.fill: parent
            anchors.leftMargin: 10
            anchors.rightMargin: 10
            verticalAlignment: TextInput.AlignVCenter
            color: Theme.textPrimary
            font.family: Theme.fontUI
            font.pixelSize: 12
            Keys.onPressed: event => {
                if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                    const convId = toolsDrawer.session ? String(toolsDrawer.session.cliConversationId || toolsDrawer.session.conversationId || "") : "";
                    const ctrl = toolsDrawer.controller;
                    if (convId) {
                        AgentService.updateSessionMeta(convId, renameInput.text.trim(), null, res => {
                            if (ctrl && typeof ctrl.showCliToast === "function") {
                                ctrl.showCliToast((res && res.ok) ? "Conversation renamed" : ((res && res.error) ? String(res.error) : "Rename failed"));
                            }
                        });
                    }
                    ctrl.closePopover();
                    event.accepted = true;
                } else if (event.key === Qt.Key_Escape) {
                    toolsDrawer.controller.closePopover();
                    event.accepted = true;
                }
            }
        }
    }

        // ---- ADD_DIR MODE ----
        ColumnLayout {
            visible: toolsDrawer.mode === "add_dir"
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: 6

            Rectangle {
                Layout.fillWidth: true
                height: 30
                radius: 8
                color: Theme.surfaceRecessed

                TextInput {
                    id: dirInput
                    anchors.fill: parent
                    anchors.leftMargin: 10
                    anchors.rightMargin: 10
                    verticalAlignment: TextInput.AlignVCenter
                    color: Theme.textPrimary
                    font.family: Theme.fontIcon
                    font.pixelSize: 11
                    Keys.onPressed: event => {
                        if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                            const raw = U.expandHome(dirInput.text.trim(), Config.homeDir);
                            if (raw && AgentService.addExtraDir(raw)) {
                                toolsDrawer.controller.showCliToast("Added dir: " + U.basename(raw));
                            }
                            dirInput.text = "";
                            event.accepted = true;
                        } else if (event.key === Qt.Key_Escape) {
                            toolsDrawer.controller.closePopover();
                            event.accepted = true;
                        }
                    }
                }

                Text {
                    anchors.left: parent.left
                    anchors.leftMargin: 10
                    anchors.verticalCenter: parent.verticalCenter
                    visible: dirInput.text.length === 0
                    text: "Type /path/to/dir and press Enter..."
                    color: Theme.textDim
                    font.family: Theme.fontUI
                    font.pixelSize: 11
                }
            }

            ListView {
                Layout.fillWidth: true
                Layout.fillHeight: true
                clip: true
                spacing: 2
                model: AgentService.asList(AgentService.extraDirs)

                delegate: Rectangle {
                    required property var modelData
                    width: parent ? parent.width : 0
                    height: 26
                    radius: 6
                    color: Theme.islandPill

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 9
                        anchors.rightMargin: 8
                        spacing: 6
                        Text { text: "󰉋"; color: Theme.accent; font.family: Theme.fontIcon; font.pixelSize: 11 }
                        Text { Layout.fillWidth: true; text: String(modelData || ""); color: Theme.textPrimary; font.family: Theme.fontIcon; font.pixelSize: 10; elide: Text.ElideLeft }
                        Text {
                            text: "×"
                            color: rmMouse.containsMouse ? Theme.red : Theme.textMuted
                            font.family: Theme.fontUI
                            font.pixelSize: 13
                            MouseArea {
                                id: rmMouse
                                anchors.fill: parent
                                anchors.margins: -3
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: AgentService.removeExtraDir(String(modelData || ""))
                            }
                        }
                    }
                }
            }
        }

        // ---- AGENTS MODE ----
        ListView {
            visible: toolsDrawer.mode === "agents"
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            spacing: 2
            model: toolsDrawer.agentOptions

            delegate: Rectangle {
                required property var modelData
                required property int index
                readonly property bool isActive: AgentService.selectedCustomAgent === String(modelData.id || "")
                readonly property bool kbSelected: index === toolsDrawer.selectedIndex
                width: parent ? parent.width : 0
                height: 30
                radius: 7
                color: kbSelected ? Theme.islandPill : (agMouse.containsMouse ? Theme.glassPillHover : "transparent")

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 10
                    anchors.rightMargin: 10
                    spacing: 8
                    Rectangle { width: 6; height: 6; radius: 3; color: parent.parent.isActive ? Theme.green : "transparent" }
                    Text { Layout.fillWidth: true; text: String(modelData.label || ""); color: Theme.textPrimary; font.family: Theme.fontUI; font.pixelSize: 11 }
                }

                MouseArea {
                    id: agMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        AgentService.setCustomAgent(modelData.id);
                        toolsDrawer.controller.showCliToast("Agent: " + modelData.label);
                        toolsDrawer.controller.closePopover();
                    }
                }
            }
        }

        // ---- ARTIFACT MODE ----
        ColumnLayout {
            visible: toolsDrawer.mode === "artifact"
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: 6

            Text {
                visible: toolsDrawer.sessionArtifacts.length === 0 && !toolsDrawer.selectedArtifact
                text: "No artifacts generated in this session yet"
                color: Theme.textDim
                font.family: Theme.fontUI
                font.pixelSize: 11
            }

            Flow {
                visible: toolsDrawer.sessionArtifacts.length > 0
                Layout.fillWidth: true
                spacing: 5
                Repeater {
                    model: toolsDrawer.sessionArtifacts
                    delegate: Rectangle {
                        required property var modelData
                        height: 22
                        radius: 6
                        implicitWidth: aTxt.implicitWidth + 12
                        color: (toolsDrawer.selectedArtifact && toolsDrawer.selectedArtifact.path === modelData.path) ? Theme.accentTintHover : Theme.accentTint
                        Text {
                            id: aTxt
                            anchors.centerIn: parent
                            text: String(modelData.fileName || U.basename(modelData.path))
                            color: Theme.accent
                            font.family: Theme.fontUI
                            font.pixelSize: 10
                        }
                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: toolsDrawer.openArtifact(modelData)
                        }
                    }
                }
            }

            Rectangle {
                visible: toolsDrawer.artifactLoading || toolsDrawer.artifactContent.length > 0
                Layout.fillWidth: true
                Layout.fillHeight: true
                radius: 7
                color: Theme.surfaceInset
                clip: true

                Flickable {
                    anchors.fill: parent
                    anchors.margins: 8
                    contentHeight: artBody.implicitHeight
                    boundsBehavior: Flickable.StopAtBounds

                    Text {
                        id: artBody
                        width: parent ? parent.width : 0
                        text: toolsDrawer.artifactLoading ? "Loading artifact..." : toolsDrawer.artifactContent
                        textFormat: Text.MarkdownText
                        color: Theme.textPrimary
                        font.family: Theme.fontUI
                        font.pixelSize: 11
                        wrapMode: Text.WordWrap
                    }
                }
            }
        }

        // ---- TASKS MODE (queue + subagents) ----
        Flickable {
            visible: toolsDrawer.mode === "tasks"
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            contentHeight: tkCol.implicitHeight
            boundsBehavior: Flickable.StopAtBounds

            ColumnLayout {
                id: tkCol
                width: parent ? parent.width : 0
                spacing: 6

                Text {
                    visible: toolsDrawer.queuedList.length === 0 && toolsDrawer.subagentsList.length === 0
                    text: "No queued prompts or active subagents"
                    color: Theme.textDim
                    font.family: Theme.fontUI
                    font.pixelSize: 11
                }

                Repeater {
                    model: toolsDrawer.subagentsList
                    delegate: Rectangle {
                        required property var modelData
                        Layout.fillWidth: true
                        height: 26
                        radius: 6
                        color: Theme.mauveTint
                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 9
                            anchors.rightMargin: 9
                            Text { Layout.fillWidth: true; text: String((modelData && modelData.role) || "Subagent"); color: Theme.mauve; font.family: Theme.fontUI; font.pixelSize: 10; font.weight: Font.Medium }
                            Text { text: String((modelData && modelData.status) || "running"); color: Theme.textMuted; font.family: Theme.fontIcon; font.pixelSize: 9 }
                        }
                    }
                }

                Repeater {
                    model: toolsDrawer.queuedList
                    delegate: Rectangle {
                        required property var modelData
                        required property int index
                        Layout.fillWidth: true
                        height: 26
                        radius: 6
                        color: Theme.warnTint
                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 9
                            anchors.rightMargin: 6
                            spacing: 6
                            Text { text: "#" + (index + 1); color: Theme.yellow; font.family: Theme.fontIcon; font.pixelSize: 9; font.weight: Font.DemiBold }
                            Text { Layout.fillWidth: true; text: String(modelData || ""); color: Theme.textSecondary; font.family: Theme.fontUI; font.pixelSize: 10; elide: Text.ElideRight }
                            Text {
                                text: "Send"
                                color: Theme.accent
                                font.family: Theme.fontUI
                                font.pixelSize: 9
                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: AgentService.mutateQueue(toolsDrawer.session.conversationId, "send_now", index, null, null)
                                }
                            }
                            Text {
                                text: "×"
                                color: Theme.red
                                font.family: Theme.fontUI
                                font.pixelSize: 12
                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: AgentService.mutateQueue(toolsDrawer.session.conversationId, "delete", index, null, null)
                                }
                            }
                        }
                    }
                }
            }
        }
}
