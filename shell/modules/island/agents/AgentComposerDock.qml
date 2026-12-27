import QtQuick
import QtQuick.Layouts
import "../../../config"
import "../../../services"
import "AgentThemeUtils.js" as U

// Flush borderless composer dock (Obsidian Instrument anatomy: top hairline divider, no box-in-box input border)
Item {
    id: dock

    required property var controller
    required property var session
    required property bool isSessionLive
    required property string activeModelLabel
    required property var activeModelEfforts
    required property bool isOrchestratorActive
    required property string activePermissionLabel
    property var pendingImages: []
    property bool showTopDivider: true

    property alias inputText: composerInput.text
    property alias inputItem: composerInput
    readonly property int ctxUsed: (dock.session && dock.session.contextUsedTokens) ? Number(dock.session.contextUsedTokens) : 0
    readonly property int ctxWindow: (dock.session && dock.session.contextWindowTokens) ? Number(dock.session.contextWindowTokens) : 0
    readonly property int ctxPct: ctxWindow > 0 ? Math.min(100, Math.max(0, Math.round((ctxUsed / ctxWindow) * 100))) : 0

    readonly property string currentEffort: AgentService.selectedEffort || "medium"
    readonly property var extraDirsList: AgentService.asList(AgentService.extraDirs)
    readonly property bool hasChipsStrip: AgentService.asList(dock.pendingImages).length > 0
        || AgentService.sandboxEnabled
        || AgentService.selectedCustomAgent.length > 0
        || dock.extraDirsList.length > 0

    implicitHeight: dockCol.implicitHeight + 14

    function effortLabel(eff) { return U.effortLabel(eff); }
    function effortColor(eff) { return Theme.effortColor(eff); }
    function quotaColor(pct) { return Theme.quotaColor(pct); }
    function quotaGradStart(pct) { return Theme.quotaGradStart(pct); }
    function quotaGradEnd(pct) { return Theme.quotaGradEnd(pct); }
    function formatCompactTokens(n) { return U.formatCompactTokens(n); }

    function parseRoleSlug(slug) {
        const s = String(slug || "");
        if (!s) return { name: "", effort: "high" };
        const m = s.toLowerCase().match(/-(low|medium|high|xhigh|max)$/);
        const effort = m ? m[1] : "high";
        const name = s
            .replace(/^gemini-4-|^gemini-|^claude-/i, "")
            .replace(/-(low|medium|high|xhigh|max)$/i, "")
            .replace(/-/g, " ")
            .replace(/\b\w/g, c => c.toUpperCase());
        return { name: name, effort: effort };
    }

    readonly property var orchPlannerInfo: dock.parseRoleSlug(AgentService.selectedPlanner)
    readonly property var orchExecutorInfo: dock.parseRoleSlug(AgentService.selectedExecutor)

    readonly property var quotaPillData: {
        const raw = AgyAuthUsageService.agyUsage ? AgentService.asList(AgyAuthUsageService.agyUsage.windows) : [];
        if (raw.length === 0) return null;
        const isClaude = String(AgentService.selectedModelId || "").toLowerCase().indexOf("claude") === 0;
        const id5 = isClaude ? "3p-5h" : "gemini-5h";
        const idw = isClaude ? "3p-weekly" : "gemini-weekly";
        let w5 = null;
        let ww = null;
        let fallback5 = null;
        let fallbackw = null;
        for (let i = 0; i < raw.length; i++) {
            const w = raw[i];
            if (!w) continue;
            const wid = String(w.id || "");
            const wkind = String(w.window || "").toLowerCase();
            if (wid === id5) w5 = w;
            else if (wid === idw) ww = w;
            if (!fallback5 && wkind === "5h") fallback5 = w;
            if (!fallbackw && wkind === "weekly") fallbackw = w;
        }
        const pick5 = w5 || fallback5;
        const pickw = ww || fallbackw;
        if (!pick5 && !pickw) return null;
        const p5 = pick5 ? Math.max(0, Math.min(100, Math.round(Number(pick5.remainingPercent || 0)))) : -1;
        const pw = pickw ? Math.max(0, Math.min(100, Math.round(Number(pickw.remainingPercent || 0)))) : -1;
        return { p5: p5 >= 0 ? p5 : pw, pw: pw };
    }

    function focusInput(appendCh) {
        if (appendCh && appendCh.length > 0) {
            composerInput.text += appendCh;
        }
        composerInput.cursorPosition = composerInput.text.length;
        composerInput.forceActiveFocus();
    }

    function setInputText(str) {
        composerInput.text = String(str || "");
        composerInput.cursorPosition = composerInput.text.length;
    }

    function replaceTrailingAtToken(relPath) {
        const t = composerInput.text;
        const pos = composerInput.cursorPosition;
        const before = t.slice(0, pos);
        const after = t.slice(pos);
        const atIdx = before.lastIndexOf("@");
        if (atIdx >= 0) {
            const nextBefore = before.slice(0, atIdx) + "@" + relPath + " ";
            composerInput.text = nextBefore + after;
            composerInput.cursorPosition = nextBefore.length;
        } else {
            composerInput.text = t + "@" + relPath + " ";
            composerInput.cursorPosition = composerInput.text.length;
        }
        composerInput.forceActiveFocus();
    }

    function insertText(str) {
        composerInput.text = (composerInput.text ? (composerInput.text + "\n") : "") + String(str || "");
        composerInput.cursorPosition = composerInput.text.length;
        composerInput.forceActiveFocus();
    }

    onCtxPctChanged: ctxRing.requestPaint()
    onCtxWindowChanged: ctxRing.requestPaint()

    // Top hairline divider only (no double-bordered wrapper)
    Rectangle {
        visible: dock.showTopDivider
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        height: 1
        color: Theme.surfaceChip
    }

    ColumnLayout {
        id: dockCol
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.topMargin: 8
        anchors.leftMargin: 14
        anchors.rightMargin: 14
        spacing: 6

        // Inline daemon error strip (if any)
        Text {
            visible: AgentService.agentError.length > 0
            Layout.fillWidth: true
            text: AgentService.agentError
            color: Theme.red
            font.family: Theme.fontUI
            font.pixelSize: 11
            elide: Text.ElideRight
        }

        // Conditional attachments & runtime chips (only visible when non-empty)
        Flow {
            visible: dock.hasChipsStrip
            Layout.fillWidth: true
            spacing: 5

            Repeater {
                model: AgentService.asList(dock.pendingImages)
                delegate: Rectangle {
                    required property var modelData
                    required property int index
                    height: 22
                    radius: 6
                    implicitWidth: imgChipRow.implicitWidth + 10
                    color: Theme.accentTint

                    Row {
                        id: imgChipRow
                        anchors.centerIn: parent
                        spacing: 5
                        Image {
                            width: 14
                            height: 14
                            fillMode: Image.PreserveAspectCrop
                            source: String((modelData && modelData.dataUrl) || "")
                            anchors.verticalCenter: parent.verticalCenter
                        }
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: String((modelData && modelData.name) || "image.png")
                            color: Theme.textPrimary
                            font.family: Theme.fontIcon
                            font.pixelSize: 9
                        }
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: "×"
                            color: rmImgMouse.containsMouse ? Theme.red : Theme.textMuted
                            font.family: Theme.fontUI
                            font.pixelSize: 12
                            MouseArea {
                                id: rmImgMouse
                                anchors.fill: parent
                                anchors.margins: -3
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: dock.controller.removePendingImage(index)
                            }
                        }
                    }
                }
            }

            Rectangle {
                visible: AgentService.sandboxEnabled
                height: 20
                radius: 5
                implicitWidth: sbTxt.implicitWidth + 12
                color: Theme.successTint
                Text {
                    id: sbTxt
                    anchors.centerIn: parent
                    text: "󰒃 Sandbox"
                    color: Theme.green
                    font.family: Theme.fontIcon
                    font.pixelSize: 9
                }
                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        const on = AgentService.toggleSandbox();
                        dock.controller.showCliToast("Sandbox " + (on ? "ON" : "OFF"));
                    }
                }
            }

            Rectangle {
                visible: AgentService.selectedCustomAgent.length > 0
                height: 20
                radius: 5
                implicitWidth: caTxt.implicitWidth + 12
                color: Theme.mauveTint
                Text {
                    id: caTxt
                    anchors.centerIn: parent
                    text: "Agent: " + AgentService.selectedCustomAgent
                    color: Theme.mauve
                    font.family: Theme.fontUI
                    font.pixelSize: 9
                }
                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: dock.controller.togglePopover("agents")
                }
            }

            Rectangle {
                visible: dock.extraDirsList.length > 0
                height: 20
                radius: 5
                implicitWidth: edTxt.implicitWidth + 12
                color: Theme.warnTint
                Text {
                    id: edTxt
                    anchors.centerIn: parent
                    text: "+" + dock.extraDirsList.length + (dock.extraDirsList.length === 1 ? " dir" : " dirs")
                    color: Theme.yellow
                    font.family: Theme.fontIcon
                    font.pixelSize: 9
                }
                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: dock.controller.togglePopover("add_dir")
                }
            }
        }

        // Flush borderless auto-growing TextEdit
        Flickable {
            id: inputFlick
            Layout.fillWidth: true
            Layout.preferredHeight: Math.min(96, Math.max(34, composerInput.contentHeight + 10))
            contentWidth: width
            contentHeight: composerInput.contentHeight + 10
            clip: true
            boundsBehavior: Flickable.StopAtBounds

            TextEdit {
                id: composerInput
                width: inputFlick.width
                y: 4
                wrapMode: TextEdit.Wrap
                color: composerInput.text.indexOf("!") === 0 ? Theme.peach : Theme.textPrimary
                selectionColor: Theme.selectionBg
                selectedTextColor: Theme.textPrimary
                font.family: composerInput.text.indexOf("!") === 0 ? Theme.fontIcon : Theme.fontUI
                font.pixelSize: 13

                onActiveFocusChanged: {
                    if (activeFocus) IslandState.navZone = "content";
                }

                onTextChanged: dock.controller.onComposerTextChanged(text)

                Keys.onPressed: event => dock.controller.handleComposerKey(event, composerInput)
            }

            Text {
                anchors.left: parent.left
                anchors.right: parent.right
                y: 4
                visible: composerInput.text.length === 0
                text: dock.isSessionLive
                    ? "Queue follow-up… (Enter queue · Ctrl+C stop)"
                    : ("Message AGY in " + U.basename(AgentService.effectiveWorkspacePath) + "… (/ cmd · @ file · ! shell)")
                color: Theme.textMuted
                font.family: Theme.fontUI
                font.pixelSize: 12
                elide: Text.ElideRight
            }
        }

        // Monochrome Instrument Toolbar
        RowLayout {
            Layout.fillWidth: true
            height: 26
            spacing: 4

            // Model trigger
            Rectangle {
                Layout.alignment: Qt.AlignVCenter
                implicitWidth: Math.min(184, modelRow.implicitWidth + 12)
                height: 24
                radius: 6
                color: dock.controller.activePopover === "model"
                    ? Theme.islandPill
                    : (modelMouse.containsMouse ? Theme.glassPillHover : "transparent")

                RowLayout {
                    id: modelRow
                    anchors.centerIn: parent
                    spacing: 5

                    Text { text: "✦"; color: Theme.textSubtext0; font.family: Theme.fontUI; font.pixelSize: 10 }
                    Text {
                        text: dock.activeModelLabel
                        color: dock.controller.activePopover === "model" ? Theme.textPrimary : Theme.textSecondary
                        font.family: Theme.fontUI
                        font.pixelSize: 11
                        font.weight: Font.Medium
                        elide: Text.ElideRight
                        Layout.maximumWidth: 140
                    }
                    Text { text: "▾"; color: Theme.textMuted; font.family: Theme.fontUI; font.pixelSize: 9 }
                }

                MouseArea {
                    id: modelMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: dock.controller.togglePopover("model")
                }
            }

            // Effort chip (fixed 92px width, simple color bar with "|" level ticks)
            Rectangle {
                visible: !dock.isOrchestratorActive && dock.activeModelEfforts.length > 0
                Layout.alignment: Qt.AlignVCenter
                width: 92
                implicitWidth: 92
                height: 24
                radius: 6
                color: dock.controller.activePopover === "effort"
                    ? Theme.islandPill
                    : (effMouse.containsMouse ? Theme.glassPillHover : "transparent")

                RowLayout {
                    id: effChipRow
                    anchors.centerIn: parent
                    spacing: 6

                    AgentEffortGauge {
                        variant: "mini"
                        Layout.alignment: Qt.AlignVCenter
                        effort: dock.currentEffort
                        segments: 4
                        barWidth: 36
                        barHeight: 6
                    }

                    Text {
                        Layout.preferredWidth: 36
                        horizontalAlignment: Text.AlignLeft
                        text: dock.effortLabel(dock.currentEffort)
                        color: dock.effortColor(dock.currentEffort)
                        font.family: Theme.fontUI
                        font.pixelSize: 11
                        font.weight: Font.Medium

                        Behavior on color { ColorAnimation { duration: 150 } }
                    }
                }

                MouseArea {
                    id: effMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: dock.controller.togglePopover("effort")
                }
            }

            // Orchestrator 2-bar role indicator (model mention + simple color bar with "|" ticks)
            Rectangle {
                visible: dock.isOrchestratorActive && (dock.orchPlannerInfo.name.length > 0 || dock.orchExecutorInfo.name.length > 0)
                Layout.alignment: Qt.AlignVCenter
                implicitWidth: orchRow.implicitWidth + 14
                height: 24
                radius: 6
                color: dock.controller.activePopover === "model"
                    ? Theme.islandPill
                    : (orchMouse.containsMouse ? Theme.glassPillHover : "transparent")

                RowLayout {
                    id: orchRow
                    anchors.centerIn: parent
                    spacing: 6

                    // Planner name + simple "|" bar
                    RowLayout {
                        visible: dock.orchPlannerInfo.name.length > 0
                        spacing: 5

                        Text {
                            text: dock.orchPlannerInfo.name
                            color: Theme.textSecondary
                            font.family: Theme.fontUI
                            font.pixelSize: 10
                            font.weight: Font.Medium
                        }

                        AgentEffortGauge {
                        variant: "mini"
                            Layout.alignment: Qt.AlignVCenter
                            effort: dock.orchPlannerInfo.effort
                            segments: 4
                            barWidth: 32
                            barHeight: 6
                        }
                    }

                    Text {
                        visible: dock.orchPlannerInfo.name.length > 0 && dock.orchExecutorInfo.name.length > 0
                        text: "·"
                        color: Theme.textDim
                        font.family: Theme.fontUI
                        font.pixelSize: 10
                    }

                    // Executor name + simple "|" bar
                    RowLayout {
                        visible: dock.orchExecutorInfo.name.length > 0
                        spacing: 5

                        Text {
                            text: dock.orchExecutorInfo.name
                            color: Theme.textSecondary
                            font.family: Theme.fontUI
                            font.pixelSize: 10
                            font.weight: Font.Medium
                        }

                        AgentEffortGauge {
                        variant: "mini"
                            Layout.alignment: Qt.AlignVCenter
                            effort: dock.orchExecutorInfo.effort
                            segments: 4
                            barWidth: 32
                            barHeight: 6
                        }
                    }
                }

                MouseArea {
                    id: orchMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: dock.controller.togglePopover("model")
                }
            }

            // Permission mode trigger
            Rectangle {
                Layout.alignment: Qt.AlignVCenter
                implicitWidth: permRow.implicitWidth + 12
                height: 24
                radius: 6
                color: permMouse.containsMouse ? Theme.glassPillHover : "transparent"

                RowLayout {
                    id: permRow
                    anchors.centerIn: parent
                    spacing: 4

                    Text {
                        text: "󰒃"
                        color: AgentService.selectedPermission === "full_access" ? Theme.yellow : Theme.textSubtext0
                        font.family: Theme.fontIcon
                        font.pixelSize: 11
                    }
                    Text {
                        text: dock.activePermissionLabel
                        color: AgentService.selectedPermission === "full_access" ? Theme.yellow : Theme.textSecondary
                        font.family: Theme.fontUI
                        font.pixelSize: 11
                    }
                }

                MouseArea {
                    id: permMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        AgentService.cyclePermission();
                        dock.controller.showCliToast("Mode → " + dock.activePermissionLabel);
                    }
                }
            }

            Item { Layout.fillWidth: true }

            // Realtime model-aware Quota pill (always visible — click to open full /usage drawer)
            Rectangle {
                visible: dock.quotaPillData !== null
                Layout.alignment: Qt.AlignVCenter
                Layout.rightMargin: 2
                implicitWidth: quotaPillRow.implicitWidth + 12
                height: 22
                radius: 6
                opacity: AgyAuthUsageService.agyUsageLoading ? 0.72 : 1.0
                color: dock.controller.activePopover === "usage"
                    ? Theme.islandPill
                    : (quotaMouse.containsMouse ? Theme.glassPillHover : "transparent")

                Behavior on opacity { NumberAnimation { duration: 150 } }

                RowLayout {
                    id: quotaPillRow
                    anchors.centerIn: parent
                    spacing: 5

                    Item {
                        Layout.alignment: Qt.AlignVCenter
                        width: 22
                        height: 10

                        Rectangle {
                            anchors.verticalCenter: parent.verticalCenter
                            x: -1
                            width: Math.min(24, qPillFill.width + 2)
                            height: 8
                            radius: 4
                            color: dock.quotaColor(dock.quotaPillData ? dock.quotaPillData.p5 : 100)
                            opacity: 0.20

                            Behavior on color { ColorAnimation { duration: 200 } }
                        }

                        Rectangle {
                            anchors.verticalCenter: parent.verticalCenter
                            width: parent.width
                            height: 5
                            radius: 3
                            color: Theme.surfaceEffortDarkTrack
                        }

                        Rectangle {
                            id: qPillFill
                            anchors.verticalCenter: parent.verticalCenter
                            width: dock.quotaPillData && dock.quotaPillData.p5 > 0
                                ? Math.max(5, 22 * (dock.quotaPillData.p5 / 100.0))
                                : 0
                            height: 5
                            radius: 3

                            Behavior on width { NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }

                            gradient: Gradient {
                                orientation: Gradient.Horizontal
                                GradientStop {
                                    position: 0.0
                                    color: dock.quotaGradStart(dock.quotaPillData ? dock.quotaPillData.p5 : 100)
                                    Behavior on color { ColorAnimation { duration: 200 } }
                                }
                                GradientStop {
                                    position: 1.0
                                    color: dock.quotaGradEnd(dock.quotaPillData ? dock.quotaPillData.p5 : 100)
                                    Behavior on color { ColorAnimation { duration: 200 } }
                                }
                            }
                        }
                    }

                    Text {
                        text: dock.quotaPillData ? (dock.quotaPillData.p5 + "%") : ""
                        color: dock.quotaColor(dock.quotaPillData ? dock.quotaPillData.p5 : 100)
                        font.family: Theme.fontIcon
                        font.pixelSize: 10
                        font.weight: Font.DemiBold
                    }

                    Text {
                        visible: !!(dock.quotaPillData && dock.quotaPillData.pw >= 0)
                        text: "·"
                        color: Theme.textDim
                        font.family: Theme.fontUI
                        font.pixelSize: 10
                    }

                    Text {
                        visible: !!(dock.quotaPillData && dock.quotaPillData.pw >= 0)
                        text: (dock.quotaPillData && dock.quotaPillData.pw >= 0) ? (dock.quotaPillData.pw + "%w") : ""
                        color: Theme.textMuted
                        font.family: Theme.fontIcon
                        font.pixelSize: 10
                    }
                }

                MouseArea {
                    id: quotaMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: dock.controller.togglePopover("usage")
                }
            }

            // Context window ring meter (always visible — click to open visual /usage drawer)
            Rectangle {
                visible: dock.ctxWindow > 0
                Layout.alignment: Qt.AlignVCenter
                Layout.rightMargin: 4
                implicitWidth: ctxRow.implicitWidth + 10
                height: 22
                radius: 6
                color: dock.controller.activePopover === "usage"
                    ? Theme.islandPill
                    : (ctxMouse.containsMouse ? Theme.glassPillHover : "transparent")

                RowLayout {
                    id: ctxRow
                    anchors.centerIn: parent
                    spacing: 5

                    Canvas {
                        id: ctxRing
                        width: 12
                        height: 12
                        onPaint: {
                            const ctx = getContext("2d");
                            ctx.clearRect(0, 0, width, height);
                            const cx = width / 2;
                            const cy = height / 2;
                            const r = 4.6;
                            ctx.lineWidth = 1.5;
                            ctx.beginPath();
                            ctx.strokeStyle = Theme.toCanvasRgba(Theme.textSecondary, 0.19);
                            ctx.arc(cx, cy, r, 0, Math.PI * 2, false);
                            ctx.stroke();

                            if (dock.ctxUsed > 0) {
                                const frac = Math.max(0.08, dock.ctxPct / 100.0);
                                ctx.beginPath();
                                ctx.strokeStyle = dock.ctxPct >= 88
                                    ? Theme.toCanvasRgba(Theme.red, 1.0)
                                    : (dock.ctxPct >= 70 ? Theme.toCanvasRgba(Theme.yellow, 1.0) : Theme.toCanvasRgba(Theme.accent, 1.0));
                                ctx.lineCap = "round";
                                ctx.arc(cx, cy, r, -Math.PI / 2, -Math.PI / 2 + Math.PI * 2 * frac, false);
                                ctx.stroke();
                            }
                        }
                    }

                    Text {
                        text: dock.ctxPct + "% · " + dock.formatCompactTokens(dock.ctxUsed)
                        color: dock.ctxPct >= 88 ? Theme.red : (dock.ctxPct >= 70 ? Theme.yellow : Theme.textMuted)
                        font.family: Theme.fontIcon
                        font.pixelSize: 10
                    }
                }

                MouseArea {
                    id: ctxMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: dock.controller.togglePopover("usage")
                }
            }

            // Whisper key hint (shown when no context meter and no quota pill)
            Text {
                visible: dock.ctxWindow <= 0 && dock.quotaPillData === null
                Layout.alignment: Qt.AlignVCenter
                Layout.rightMargin: 6
                text: "/ commands · ⇧Tab mode · ↑ bar"
                color: Theme.textDim
                font.family: Theme.fontUI
                font.pixelSize: 10
            }

            // Send / Queue / Stop button
            Rectangle {
                id: actionBtn
                readonly property bool hasPayload: composerInput.text.trim().length > 0 || AgentService.asList(dock.pendingImages).length > 0
                readonly property bool showStop: dock.isSessionLive && !actionBtn.hasPayload
                readonly property bool canSend: actionBtn.hasPayload

                Layout.alignment: Qt.AlignVCenter
                implicitWidth: actionLbl.implicitWidth + 16
                height: 24
                radius: 7
                color: actionBtn.showStop
                    ? (actionMouse.containsMouse ? Theme.dangerTintHover : Theme.dangerTint)
                    : (actionBtn.canSend
                        ? (actionMouse.containsMouse ? Theme.islandPillHover : Theme.islandPill)
                        : (actionMouse.containsMouse ? Theme.glassPillHover : "transparent"))

                Text {
                    id: actionLbl
                    anchors.centerIn: parent
                    text: actionBtn.showStop ? "Stop" : (dock.isSessionLive ? "Queue" : "Send")
                    color: actionBtn.showStop
                        ? Theme.red
                        : (actionBtn.canSend ? Theme.textPrimary : Theme.textMuted)
                    font.family: Theme.fontUI
                    font.pixelSize: 11
                    font.weight: Font.DemiBold
                }

                MouseArea {
                    id: actionMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        if (actionBtn.showStop && dock.session) {
                            AgentService.stopSession(dock.session.conversationId);
                            dock.controller.showCliToast("Stopping agent…");
                        } else {
                            dock.controller.submitComposer();
                        }
                    }
                }
            }
        }
    }
}
