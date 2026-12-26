import QtQuick
import QtQuick.Layouts
import Quickshell
import "../../../config"
import "../../../services"
import "AgentThemeUtils.js" as U

// Clean borderless AGY-style thinking & process block rendered ABOVE assistant output
// for both live and completed turns. Uses a single hair-thin vertical rail instead of boxes.
ColumnLayout {
    id: card

    property var session: null
    property var turnData: null
    property bool isLive: false
    property bool isLatest: false
    property bool showSteps: false
    property string workspacePath: ""
    property var fallbackFocusGroups: []
    property string fallbackThinking: ""

    property double nowMs: Date.now()
    property bool stepsExpanded: isLive || showSteps
    property bool thinkingExpanded: false
    property var expandedStepIds: ({})
    property var expandedThoughtIds: ({})

    readonly property bool hasGroupThinking: {
        for (let i = 0; i < card.displayGroups.length; i++) {
            const g = card.displayGroups[i];
            if (g && g.thinking && String(g.thinking).trim().length > 0) return true;
        }
        return false;
    }

    function toggleThoughtGroup(gKey) {
        const next = Object.assign({}, card.expandedThoughtIds);
        next[gKey] = !next[gKey];
        card.expandedThoughtIds = next;
    }

    onIsLiveChanged: {
        if (card.isLive) {
            card.stepsExpanded = true;
        } else {
            card.stepsExpanded = card.showSteps;
            card.thinkingExpanded = false;
        }
    }

    onShowStepsChanged: {
        if (!card.isLive) {
            card.stepsExpanded = card.showSteps;
        }
    }

    readonly property var planSteps: {
        if (card.turnData && card.turnData.planSteps) {
            const tp = NovaDaemon.asList(card.turnData.planSteps);
            if (tp.length > 0) return tp;
        }
        return (card.isLive && card.session) ? NovaDaemon.asList(card.session.planSteps) : [];
    }
    readonly property int planDoneCount: {
        let n = 0;
        for (let i = 0; i < card.planSteps.length; i++) {
            const st = String((card.planSteps[i] && card.planSteps[i].status) || "");
            if (st === "done" || st === "skipped") n++;
        }
        return n;
    }

    readonly property var focusGroups: {
        const tg = card.turnData ? NovaDaemon.asList(card.turnData.focusGroups) : [];
        if (tg.length > 0) return tg;
        const fb = NovaDaemon.asList(card.fallbackFocusGroups);
        if (fb.length > 0) return fb;
        return ((card.isLive || card.isLatest) && card.session) ? NovaDaemon.asList(card.session.focusGroups) : [];
    }

    readonly property var displayGroups: {
        if (card.focusGroups.length > 0) return card.focusGroups;
        const raw = ((card.isLive || card.isLatest) && card.session) ? NovaDaemon.asList(card.session.steps) : [];
        if (raw.length === 0) return [];
        return [{ id: "fallback", title: "", explicitFocus: false, steps: raw }];
    }

    readonly property var flatSteps: {
        const out = [];
        for (let g = 0; g < card.displayGroups.length; g++) {
            const grp = card.displayGroups[g];
            const gs = grp ? NovaDaemon.asList(grp.steps) : [];
            for (let s = 0; s < gs.length; s++) {
                if (gs[s]) out.push(gs[s]);
            }
        }
        return out;
    }

    readonly property var subagents: (card.isLive && card.session) ? NovaDaemon.asList(card.session.subagents) : []
    readonly property var qaList: card.turnData ? NovaDaemon.asList(card.turnData.questionExchanges) : []

    readonly property string thinkingText: {
        if (card.turnData && card.turnData.thinking) return String(card.turnData.thinking).trim();
        if (card.fallbackThinking && String(card.fallbackThinking).trim().length > 0) return String(card.fallbackThinking).trim();
        if ((card.isLive || card.isLatest) && card.session && card.session.latestThinking) return String(card.session.latestThinking).trim();
        return "";
    }

    readonly property var thinkingLines: card.thinkingText ? card.thinkingText.split("\n") : []
    readonly property var nonEmptyThinkingLines: {
        const out = [];
        for (let i = 0; i < card.thinkingLines.length; i++) {
            const l = card.thinkingLines[i];
            if (l.trim().length > 0) out.push(l);
        }
        return out;
    }
    readonly property bool isThinkingTruncatable: card.isLive
        ? (card.nonEmptyThinkingLines.length > 4 || card.thinkingText.length > 360)
        : (card.thinkingLines.length > 6 || card.thinkingText.length > 480)
    readonly property string thinkingDisplayText: {
        if (!card.thinkingText) return "";
        if (card.thinkingExpanded) return card.thinkingText;
        if (card.isLive) {
            return card.nonEmptyThinkingLines.slice(-4).join("\n");
        }
        return card.thinkingLines.slice(0, 6).join("\n");
    }

    readonly property string statusText: {
        if (!card.session) return "Working...";
        const focus = String(card.session.currentFocus || "").trim();
        if (focus) return focus;
        const note = String(card.session.midProcessNote || "").trim();
        if (note) return note;
        const tool = String(card.session.activeTool || "").trim();
        if (tool) return "Running " + tool;
        const ph = String(card.session.phase || "").toLowerCase();
        if (ph === "thinking") return "Thinking...";
        if (ph === "waiting_approval") return "Waiting for approval";
        return "Working...";
    }

    readonly property string startedAt: (card.turnData && card.turnData.startedAt)
        ? String(card.turnData.startedAt)
        : ((card.isLive || card.isLatest) && card.session && card.session.startedAt ? String(card.session.startedAt) : "")
    readonly property string completedAt: (card.turnData && card.turnData.completedAt)
        ? String(card.turnData.completedAt)
        : ""
    readonly property string elapsedLabel: card.isLive
        ? U.formatElapsed(card.startedAt, "", card.nowMs)
        : U.formatElapsed(card.startedAt, card.completedAt, 0)

    readonly property bool hasDetails: card.planSteps.length > 0
        || card.subagents.length > 0
        || card.thinkingText.length > 0
        || card.displayGroups.length > 0
        || card.qaList.length > 0
    readonly property bool hasContent: card.isLive || card.hasDetails
    readonly property string completedSummaryText: U.processSummaryLabel(
        card.flatSteps.length,
        card.thinkingText.length > 0,
        card.elapsedLabel
    )

    function toggleStep(stepKey) {
        const next = Object.assign({}, card.expandedStepIds);
        next[stepKey] = !next[stepKey];
        card.expandedStepIds = next;
    }

    function stepStatusGlyph(st) {
        const s = String(st || "").toLowerCase();
        if (s === "done") return "✓";
        if (s === "error" || s === "failed") return "✗";
        if (s === "waiting") return "◐";
        return "●";
    }

    function stepStatusColor(st) {
        const s = String(st || "").toLowerCase();
        if (s === "done") return "#8fd492";
        if (s === "error" || s === "failed") return "#e68ba4";
        if (s === "waiting") return "#f0d494";
        return U.C.link;
    }

    function planGlyph(st) {
        const s = String(st || "").toLowerCase();
        if (s === "done") return "✓";
        if (s === "in_progress") return "●";
        if (s === "failed") return "✗";
        if (s === "skipped") return "–";
        return "○";
    }

    function planColor(st) {
        const s = String(st || "").toLowerCase();
        if (s === "done") return "#8fd492";
        if (s === "in_progress") return U.C.link;
        if (s === "failed") return "#e68ba4";
        if (s === "skipped") return U.C.textFaint;
        return U.C.textMuted;
    }

    // Only ticks while live & visible (zero CPU when idle).
    Timer {
        interval: 1000
        repeat: true
        running: card.visible && card.isLive
        onTriggered: card.nowMs = Date.now()
    }

    spacing: 5

    // Quiet single-line clickable header (zero box, zero border)
    Item {
        id: headerRow
        Layout.fillWidth: true
        implicitHeight: 20

        RowLayout {
            anchors.fill: parent
            spacing: 7

            // Live pulsing dot OR completed soft check
            Rectangle {
                visible: card.isLive
                width: 6
                height: 6
                radius: 3
                color: card.session && card.session.phase === "waiting_approval" ? Theme.yellow : U.C.link
                SequentialAnimation on opacity {
                    running: card.visible && card.isLive
                    loops: Animation.Infinite
                    onRunningChanged: if (!running && parent) parent.opacity = 1.0
                    NumberAnimation { from: 1.0; to: 0.30; duration: 680; easing.type: Easing.InOutSine }
                    NumberAnimation { from: 0.30; to: 1.0; duration: 680; easing.type: Easing.InOutSine }
                }
            }

            Text {
                visible: !card.isLive
                text: "✓"
                color: "#8fd492"
                font.family: Theme.fontIcon
                font.pixelSize: 10
                font.weight: Font.Bold
            }

            // Live header title
            Text {
                visible: card.isLive
                Layout.fillWidth: true
                text: card.statusText
                color: U.C.textStrong
                font.family: Theme.fontUI
                font.pixelSize: 11
                font.weight: Font.Medium
                elide: Text.ElideRight
            }

            // Completed AGY-style concise summary + inline chevron
            RowLayout {
                visible: !card.isLive
                spacing: 5

                Text {
                    text: card.completedSummaryText
                    color: hdrMouse.containsMouse ? U.C.textBody : "#8891b0"
                    font.family: Theme.fontUI
                    font.pixelSize: 11
                    font.weight: Font.Medium
                }

                Text {
                    visible: card.hasDetails
                    text: card.stepsExpanded ? "▾" : "▸"
                    color: hdrMouse.containsMouse ? U.C.textBody : U.C.textFaint
                    font.family: Theme.fontUI
                    font.pixelSize: 10
                }
            }

            Item {
                visible: !card.isLive
                Layout.fillWidth: true
            }

            // Live right-side quiet metadata (no pill boxes)
            Text {
                visible: card.isLive && !!(card.session && card.session.bgRunning)
                text: "bg"
                color: U.C.textMuted
                font.family: Theme.fontIcon
                font.pixelSize: 10
            }

            Text {
                visible: card.isLive && card.subagents.length > 0
                text: card.subagents.length + " sub"
                color: "#bfa0eb"
                font.family: Theme.fontIcon
                font.pixelSize: 10
            }

            Text {
                visible: card.isLive && card.flatSteps.length > 0
                text: card.flatSteps.length + (card.flatSteps.length === 1 ? " step" : " steps")
                color: U.C.textMuted
                font.family: Theme.fontIcon
                font.pixelSize: 10
            }

            Text {
                visible: card.isLive && card.elapsedLabel.length > 0
                text: card.elapsedLabel
                color: "#8faae0"
                font.family: Theme.fontIcon
                font.pixelSize: 10
            }

            Text {
                visible: card.isLive && card.hasDetails
                text: card.stepsExpanded ? "▴" : "▾"
                color: hdrMouse.containsMouse ? U.C.textBody : U.C.textFaint
                font.family: Theme.fontUI
                font.pixelSize: 10
            }
        }

        MouseArea {
            id: hdrMouse
            anchors.fill: parent
            hoverEnabled: card.hasDetails
            enabled: card.hasDetails
            cursorShape: card.hasDetails ? Qt.PointingHandCursor : Qt.ArrowCursor
            onClicked: card.stepsExpanded = !card.stepsExpanded
        }
    }

    // Expanded body: hair-thin left vertical rail + clean borderless content
    RowLayout {
        visible: card.stepsExpanded && card.hasDetails
        Layout.fillWidth: true
        spacing: 0

        Rectangle {
            Layout.fillHeight: true
            Layout.leftMargin: 2
            Layout.topMargin: 2
            Layout.bottomMargin: 2
            width: 2
            radius: 1
            color: card.isLive ? U.C.railAccent : U.C.rail
        }

        ColumnLayout {
            Layout.fillWidth: true
            Layout.leftMargin: 10
            spacing: 6

            // Fallback top-level thinking section (only when groups lack interleaved thought blocks)
            ColumnLayout {
                visible: !card.hasGroupThinking && card.thinkingText.length > 0
                Layout.fillWidth: true
                spacing: 2

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8

                    Text {
                        text: card.isLive ? "Thinking" : "Thought"
                        color: U.C.textMuted
                        font.family: Theme.fontUI
                        font.pixelSize: 10
                        font.weight: Font.Medium
                    }

                    Text {
                        visible: card.isThinkingTruncatable
                        text: card.thinkingExpanded ? "Show less" : (card.isLive ? "Show more" : "Show full thought")
                        color: thinkToggleMouse.containsMouse ? U.C.link : U.C.textFaint
                        font.family: Theme.fontUI
                        font.pixelSize: 10

                        MouseArea {
                            id: thinkToggleMouse
                            anchors.fill: parent
                            anchors.margins: -3
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: card.thinkingExpanded = !card.thinkingExpanded
                        }
                    }

                    Item { Layout.fillWidth: true }
                }

                Text {
                    Layout.fillWidth: true
                    text: card.thinkingDisplayText
                    color: "#868fac"
                    font.family: Theme.fontUI
                    font.pixelSize: 11
                    font.italic: true
                    lineHeight: 1.42
                    wrapMode: Text.WordWrap
                    maximumLineCount: card.thinkingExpanded ? 1000000 : (card.isLive ? 4 : 6)
                    elide: card.thinkingExpanded ? Text.ElideNone : Text.ElideRight
                }
            }

            // Tasks / Plan Checklist (borderless)
            ColumnLayout {
                visible: card.planSteps.length > 0
                Layout.fillWidth: true
                spacing: 3

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 6

                    Text {
                        text: "Tasks"
                        color: U.C.textMuted
                        font.family: Theme.fontUI
                        font.pixelSize: 10
                        font.weight: Font.Medium
                    }

                    Text {
                        text: card.planDoneCount + "/" + card.planSteps.length
                        color: "#8fd492"
                        font.family: Theme.fontIcon
                        font.pixelSize: 10
                    }

                    Item { Layout.fillWidth: true }
                }

                Repeater {
                    model: card.planSteps
                    delegate: RowLayout {
                        required property var modelData
                        readonly property string st: String((modelData && modelData.status) || "pending")
                        Layout.fillWidth: true
                        Layout.leftMargin: 4
                        spacing: 6

                        Text {
                            text: card.planGlyph(parent.st)
                            color: card.planColor(parent.st)
                            font.family: Theme.fontIcon
                            font.pixelSize: 10
                            font.weight: Font.Bold
                        }

                        Text {
                            Layout.fillWidth: true
                            text: String((parent.modelData && parent.modelData.title) || "")
                            color: parent.st === "in_progress"
                                ? U.C.textStrong
                                : (parent.st === "done" ? U.C.textMuted : U.C.textSubtle)
                            font.family: Theme.fontUI
                            font.pixelSize: 11
                            font.weight: parent.st === "in_progress" ? Font.Medium : Font.Normal
                            font.strikeout: parent.st === "skipped"
                            elide: Text.ElideRight
                        }
                    }
                }
            }

            // Active Subagents (borderless inline items)
            Flow {
                visible: card.subagents.length > 0
                Layout.fillWidth: true
                spacing: 10

                Repeater {
                    model: card.subagents
                    delegate: Row {
                        required property var modelData
                        readonly property string st: String((modelData && modelData.status) || "running").toLowerCase()
                        spacing: 5

                        Rectangle {
                            anchors.verticalCenter: parent.verticalCenter
                            width: 5
                            height: 5
                            radius: 3
                            color: parent.st === "done" || parent.st === "completed"
                                ? "#8fd492"
                                : (parent.st === "error" ? "#e68ba4" : "#bfa0eb")
                        }

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: String((parent.modelData && parent.modelData.role) || "Subagent")
                            color: "#bfa0eb"
                            font.family: Theme.fontUI
                            font.pixelSize: 10
                            font.weight: Font.Medium
                        }
                    }
                }
            }

            // Interleaved AGY-style Focus Groups: Thought -> preText -> Bash(...)/Read(...)/Edit(...) -> live status
            ColumnLayout {
                visible: card.displayGroups.length > 0
                Layout.fillWidth: true
                spacing: 6

                Repeater {
                    model: card.displayGroups
                    delegate: ColumnLayout {
                        id: grpCol
                        required property var modelData
                        required property int index
                        readonly property var grpSteps: grpCol.modelData ? NovaDaemon.asList(grpCol.modelData.steps) : []
                        readonly property string grpKey: String((grpCol.modelData && grpCol.modelData.id) || ("g-" + grpCol.index))
                        readonly property string grpThinking: (grpCol.modelData && grpCol.modelData.thinking) ? String(grpCol.modelData.thinking).trim() : ""
                        readonly property string grpPreText: (grpCol.modelData && grpCol.modelData.preText) ? String(grpCol.modelData.preText).trim() : ""
                        readonly property bool isLastGroup: grpCol.index === (card.displayGroups.length - 1)
                        readonly property bool isGroupThinkingLive: card.isLive && grpCol.isLastGroup && grpCol.grpSteps.length === 0 && grpCol.grpThinking.length > 0
                        readonly property bool thoughtOpen: !!card.expandedThoughtIds[grpCol.grpKey]
                        readonly property string thoughtFirstLine: grpCol.grpThinking ? grpCol.grpThinking.split("\n").map(s => s.trim()).find(s => s.length > 0) || "" : ""
                        readonly property double grpThinkMs: {
                            const fixed = Number((grpCol.modelData && grpCol.modelData.thinkingDurationMs) || 0);
                            if (fixed > 0) return fixed;
                            if (grpCol.isGroupThinkingLive && grpCol.modelData && grpCol.modelData.startedAt) {
                                const t0 = Date.parse(String(grpCol.modelData.startedAt));
                                if (!isNaN(t0) && card.nowMs > t0) return card.nowMs - t0;
                            }
                            return 0;
                        }
                        readonly property int grpThinkTokens: Number((grpCol.modelData && grpCol.modelData.thinkingTokens) || 0)
                        readonly property bool hasTitle: !!(grpCol.modelData && grpCol.modelData.explicitFocus && String(grpCol.modelData.title || "").trim().length > 0)

                        Layout.fillWidth: true
                        spacing: 3

                        // Interleaved collapsible Thought block (always shows 1-line preview, like real AGY CLI)
                        ColumnLayout {
                            visible: grpCol.grpThinking.length > 0
                            Layout.fillWidth: true
                            Layout.topMargin: grpCol.index > 0 ? 3 : 0
                            spacing: 2

                            Item {
                                Layout.fillWidth: true
                                implicitHeight: 18

                                RowLayout {
                                    anchors.fill: parent
                                    spacing: 5

                                    Text {
                                        text: grpCol.thoughtOpen ? "▾" : "▸"
                                        color: grpThMouse.containsMouse ? U.C.textBody : U.C.textFaint
                                        font.family: Theme.fontUI
                                        font.pixelSize: 10
                                    }

                                    Text {
                                        text: U.thoughtMetaLabel(grpCol.grpThinkMs, grpCol.grpThinkTokens, grpCol.isGroupThinkingLive)
                                        color: grpThMouse.containsMouse ? U.C.textBody : U.C.textMuted
                                        font.family: Theme.fontUI
                                        font.pixelSize: 11
                                        font.weight: Font.Medium
                                    }

                                    Item { Layout.fillWidth: true }
                                }

                                MouseArea {
                                    id: grpThMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: card.toggleThoughtGroup(grpCol.grpKey)
                                }
                            }

                            Text {
                                Layout.fillWidth: true
                                Layout.leftMargin: 13
                                text: grpCol.thoughtOpen ? grpCol.grpThinking : grpCol.thoughtFirstLine
                                color: "#868fac"
                                font.family: Theme.fontUI
                                font.pixelSize: 11
                                font.italic: true
                                lineHeight: 1.38
                                wrapMode: grpCol.thoughtOpen ? Text.WordWrap : Text.NoWrap
                                elide: grpCol.thoughtOpen ? Text.ElideNone : Text.ElideRight
                            }
                        }

                        // Mid-turn commentary note above tool calls
                        Text {
                            visible: grpCol.grpPreText.length > 0
                            Layout.fillWidth: true
                            Layout.topMargin: 1
                            text: grpCol.grpPreText
                            color: U.C.textSubtle
                            font.family: Theme.fontUI
                            font.pixelSize: 11
                            lineHeight: 1.38
                            wrapMode: Text.WordWrap
                        }

                        Text {
                            visible: grpCol.hasTitle
                            Layout.fillWidth: true
                            Layout.topMargin: 2
                            text: String((grpCol.modelData && grpCol.modelData.title) || "")
                            color: U.C.textSubtle
                            font.family: Theme.fontUI
                            font.pixelSize: 10
                            font.weight: Font.DemiBold
                            elide: Text.ElideRight
                        }

                        Repeater {
                            model: grpCol.grpSteps
                            delegate: ColumnLayout {
                                id: stepItem
                                required property var modelData
                                required property int index
                                readonly property string sKey: String((modelData && (modelData.id || modelData.callId)) || (grpCol.index + "-" + index))
                                readonly property string stStatus: String((modelData && modelData.status) || (card.isLive ? "running" : "done")).toLowerCase()
                                readonly property bool isStepRunning: card.isLive && (stStatus === "running" || stStatus === "waiting")
                                readonly property string cmdLine: (modelData && modelData.commandLine) ? String(modelData.commandLine).trim() : ""
                                readonly property string rawDetail: (modelData && modelData.detail) ? String(modelData.detail).trim() : ""
                                readonly property string rawDiff: (modelData && modelData.unifiedDiff) ? String(modelData.unifiedDiff) : ""
                                readonly property bool hasDetail: cmdLine.length > 0 || rawDetail.length > 0 || rawDiff.length > 0
                                readonly property bool isOpen: !!card.expandedStepIds[stepItem.sKey]
                                readonly property string verb: String((modelData && (modelData.verb || modelData.toolName)) || "Tool")
                                readonly property string toolLbl: U.toolDisplayName(modelData ? modelData.toolName : "", stepItem.verb)
                                readonly property string fullPath: (modelData && modelData.filePath) ? String(modelData.filePath) : ""
                                readonly property string shortPath: U.shortDisplayPath(stepItem.fullPath, card.workspacePath)
                                readonly property string lineSuffix: (modelData && modelData.lineRange) ? (":" + String(modelData.lineRange).replace(/^#?L/i, "")) : ""
                                readonly property string argPreview: {
                                    if (stepItem.cmdLine.length > 0) {
                                        return stepItem.cmdLine.replace(/\s+/g, " ");
                                    }
                                    if (stepItem.shortPath.length > 0) {
                                        return stepItem.shortPath + stepItem.lineSuffix;
                                    }
                                    return String((modelData && (modelData.summary || modelData.toolName)) || "");
                                }
                                readonly property int added: Number((modelData && modelData.addedLines) || 0)
                                readonly property int removed: Number((modelData && modelData.removedLines) || 0)
                                readonly property bool hasExitCode: !!(modelData && modelData.exitCode !== undefined && modelData.exitCode !== null)
                                readonly property int exitCodeVal: hasExitCode ? Number(modelData.exitCode) : 0
                                readonly property string stepDurLabel: {
                                    if (!modelData) return "";
                                    const s0 = modelData.startedAt ? String(modelData.startedAt) : "";
                                    const s1 = modelData.completedAt ? String(modelData.completedAt) : "";
                                    if (!s0) return "";
                                    return U.formatElapsed(s0, s1, stepItem.isStepRunning ? card.nowMs : 0);
                                }

                                Layout.fillWidth: true
                                spacing: 2

                                Rectangle {
                                    Layout.fillWidth: true
                                    height: 21
                                    radius: 4
                                    color: (stepMouse.containsMouse && stepItem.hasDetail) ? "#10ffffff" : "transparent"

                                    RowLayout {
                                        anchors.fill: parent
                                        anchors.leftMargin: 2
                                        anchors.rightMargin: 2
                                        spacing: 5

                                        // Crisp dot indicator (matches AGY CLI)
                                        Text {
                                            text: stepItem.stStatus === "error" || stepItem.stStatus === "failed"
                                                ? "✗"
                                                : (stepItem.stStatus === "waiting" ? "◐" : "●")
                                            color: card.stepStatusColor(stepItem.stStatus)
                                            font.family: Theme.fontIcon
                                            font.pixelSize: 9

                                            SequentialAnimation on opacity {
                                                running: stepItem.visible && stepItem.isStepRunning
                                                loops: Animation.Infinite
                                                onRunningChanged: if (!running && parent) parent.opacity = 1.0
                                                NumberAnimation { from: 1.0; to: 0.25; duration: 600; easing.type: Easing.InOutSine }
                                                NumberAnimation { from: 0.25; to: 1.0; duration: 600; easing.type: Easing.InOutSine }
                                            }
                                        }

                                        // AGY-style Tool(exact command or path)
                                        Text {
                                            Layout.fillWidth: true
                                            textFormat: Text.StyledText
                                            text: "<font color=\"" + U.verbColor(stepItem.verb) + "\"><b>"
                                                + String(stepItem.toolLbl || "").replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;")
                                                + "</b></font><font color=\"#5d6582\">(</font><font color=\"#a8b0cb\">"
                                                + stepItem.argPreview.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;")
                                                + "</font><font color=\"#5d6582\">)</font>"
                                            font.family: Theme.fontIcon
                                            font.pixelSize: 10
                                            elide: Text.ElideRight
                                        }

                                        Text {
                                            visible: stepItem.hasExitCode && stepItem.exitCodeVal !== 0
                                            text: "exit " + stepItem.exitCodeVal
                                            color: "#e68ba4"
                                            font.family: Theme.fontIcon
                                            font.pixelSize: 9
                                        }

                                        Text {
                                            visible: stepItem.added > 0 || stepItem.removed > 0
                                            text: (stepItem.added > 0 ? ("+" + stepItem.added) : "") + (stepItem.added > 0 && stepItem.removed > 0 ? " " : "") + (stepItem.removed > 0 ? ("-" + stepItem.removed) : "")
                                            color: stepItem.removed > stepItem.added ? "#e68ba4" : "#8fd492"
                                            font.family: Theme.fontIcon
                                            font.pixelSize: 9
                                        }

                                        Text {
                                            visible: stepItem.stepDurLabel.length > 0
                                            text: stepItem.stepDurLabel
                                            color: stepItem.isStepRunning ? "#8faae0" : "#6a7390"
                                            font.family: Theme.fontIcon
                                            font.pixelSize: 9
                                        }

                                        Text {
                                            visible: stepItem.hasDetail
                                            text: stepItem.isOpen ? "▾" : "▸"
                                            color: stepMouse.containsMouse ? U.C.textBody : U.C.textFaint
                                            font.family: Theme.fontUI
                                            font.pixelSize: 9
                                        }
                                    }

                                    MouseArea {
                                        id: stepMouse
                                        anchors.fill: parent
                                        hoverEnabled: stepItem.hasDetail
                                        enabled: stepItem.hasDetail
                                        cursorShape: stepItem.hasDetail ? Qt.PointingHandCursor : Qt.ArrowCursor
                                        onClicked: card.toggleStep(stepItem.sKey)
                                    }
                                }

                                // Live sub-line directly beneath the active step (exact match to AGY CLI)
                                Text {
                                    visible: stepItem.isStepRunning
                                    Layout.leftMargin: 15
                                    text: U.runningActivityLabel(stepItem.modelData ? stepItem.modelData.toolName : "", stepItem.verb)
                                    color: "#7da8f0"
                                    font.family: Theme.fontUI
                                    font.pixelSize: 10
                                }

                                // Expandable command + scrollable output + diff
                                ColumnLayout {
                                    visible: stepItem.isOpen && stepItem.hasDetail
                                    Layout.fillWidth: true
                                    Layout.leftMargin: 14
                                    spacing: 4

                                    // Full command block with Copy button
                                    Rectangle {
                                        visible: stepItem.cmdLine.length > 0
                                        Layout.fillWidth: true
                                        radius: 5
                                        color: "#3d0a0a14"
                                        implicitHeight: cmdRow.implicitHeight + 10

                                        RowLayout {
                                            id: cmdRow
                                            anchors.left: parent.left
                                            anchors.right: parent.right
                                            anchors.top: parent.top
                                            anchors.margins: 6
                                            spacing: 6

                                            TextEdit {
                                                Layout.fillWidth: true
                                                readOnly: true
                                                selectByMouse: true
                                                wrapMode: TextEdit.WrapAnywhere
                                                textFormat: TextEdit.PlainText
                                                text: stepItem.cmdLine
                                                color: "#e8ab82"
                                                selectionColor: "#4489b4fa"
                                                selectedTextColor: Theme.textPrimary
                                                font.family: Theme.fontIcon
                                                font.pixelSize: 10
                                            }

                                            Rectangle {
                                                Layout.alignment: Qt.AlignTop
                                                height: 16
                                                radius: 4
                                                implicitWidth: cmdCopyTxt.implicitWidth + 8
                                                color: cmdCopyMouse.containsMouse ? Theme.glassPillHover : "transparent"

                                                Text {
                                                    id: cmdCopyTxt
                                                    anchors.centerIn: parent
                                                    text: "Copy"
                                                    color: cmdCopyMouse.containsMouse ? Theme.textPrimary : U.C.textFaint
                                                    font.family: Theme.fontUI
                                                    font.pixelSize: 9
                                                }

                                                MouseArea {
                                                    id: cmdCopyMouse
                                                    anchors.fill: parent
                                                    hoverEnabled: true
                                                    cursorShape: Qt.PointingHandCursor
                                                    onClicked: Quickshell.execDetached(["sh", "-c", "printf '%s' \"$1\" | wl-copy", "_", stepItem.cmdLine])
                                                }
                                            }
                                        }
                                    }

                                    // Scrollable output block (no silent clipping!)
                                    Rectangle {
                                        visible: stepItem.rawDetail.length > 0
                                        Layout.fillWidth: true
                                        radius: 5
                                        color: "#300a0a14"
                                        implicitHeight: Math.min(160, Math.max(22, detailTxt.contentHeight + 12))
                                        clip: true

                                        Flickable {
                                            anchors.fill: parent
                                            anchors.margins: 6
                                            contentWidth: width
                                            contentHeight: detailTxt.contentHeight
                                            boundsBehavior: Flickable.StopAtBounds
                                            clip: true

                                            TextEdit {
                                                id: detailTxt
                                                width: parent.width
                                                readOnly: true
                                                selectByMouse: true
                                                wrapMode: TextEdit.WrapAnywhere
                                                textFormat: TextEdit.PlainText
                                                text: stepItem.rawDetail
                                                color: U.C.textSubtle
                                                selectionColor: "#4489b4fa"
                                                selectedTextColor: Theme.textPrimary
                                                font.family: Theme.fontIcon
                                                font.pixelSize: 10
                                            }
                                        }
                                    }

                                    AgentDiffViewer {
                                        visible: stepItem.rawDiff.length > 0
                                        Layout.fillWidth: true
                                        unifiedDiff: stepItem.rawDiff
                                        maxHeight: 160
                                    }
                                }
                            }
                        }
                    }
                }
            }

            // Q&A exchanges (borderless muted-yellow line)
            ColumnLayout {
                visible: card.qaList.length > 0
                Layout.fillWidth: true
                spacing: 2

                Repeater {
                    model: card.qaList
                    delegate: Text {
                        required property var modelData
                        Layout.fillWidth: true
                        text: {
                            const ans = modelData ? NovaDaemon.asList(modelData.answers) : [];
                            if (modelData && modelData.skipped) return "Q&A: Question skipped";
                            return "Q&A: " + ans.join(", ");
                        }
                        color: "#e6cd93"
                        font.family: Theme.fontUI
                        font.pixelSize: 10
                        wrapMode: Text.WordWrap
                    }
                }
            }
        }
    }
}
