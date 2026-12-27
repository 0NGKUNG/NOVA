import QtQuick
import QtQuick.Layouts
import "../../../config"
import "../../../services"
import "AgentThemeUtils.js" as U

// Borderless AGY-style thinking & process block rendered above assistant output.
// Delegates thought rails to AgentProcessThoughtBlock and step rows to AgentProcessStepRow.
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

    function toggleStep(stepKey) {
        const next = Object.assign({}, card.expandedStepIds);
        next[stepKey] = !next[stepKey];
        card.expandedStepIds = next;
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
        if (s === "done") return Theme.greenSoft;
        if (s === "in_progress") return Theme.link;
        if (s === "failed") return Theme.redSoft;
        if (s === "skipped") return Theme.textFaint;
        return Theme.textFeedMuted;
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
        if (!card.isLive) card.stepsExpanded = card.showSteps;
    }

    readonly property var planSteps: {
        if (card.turnData && card.turnData.planSteps) {
            const tp = AgentService.asList(card.turnData.planSteps);
            if (tp.length > 0) return tp;
        }
        return (card.isLive && card.session) ? AgentService.asList(card.session.planSteps) : [];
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
        const tg = card.turnData ? AgentService.asList(card.turnData.focusGroups) : [];
        if (tg.length > 0) return tg;
        const fb = AgentService.asList(card.fallbackFocusGroups);
        if (fb.length > 0) return fb;
        return ((card.isLive || card.isLatest) && card.session) ? AgentService.asList(card.session.focusGroups) : [];
    }

    readonly property var displayGroups: {
        if (card.focusGroups.length > 0) return card.focusGroups;
        const raw = ((card.isLive || card.isLatest) && card.session) ? AgentService.asList(card.session.steps) : [];
        if (raw.length === 0) return [];
        return [{ id: "fallback", title: "", explicitFocus: false, steps: raw }];
    }

    readonly property int totalStepCount: {
        let total = 0;
        for (let g = 0; g < card.displayGroups.length; g++) {
            const grp = card.displayGroups[g];
            if (grp) total += AgentService.asList(grp.steps).length;
        }
        return total;
    }

    readonly property var subagents: (card.isLive && card.session) ? AgentService.asList(card.session.subagents) : []
    readonly property var qaList: card.turnData ? AgentService.asList(card.turnData.questionExchanges) : []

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
            if (card.thinkingLines[i].trim().length > 0) out.push(card.thinkingLines[i]);
        }
        return out;
    }
    readonly property bool isThinkingTruncatable: card.isLive
        ? (card.nonEmptyThinkingLines.length > 4 || card.thinkingText.length > 360)
        : (card.thinkingLines.length > 6 || card.thinkingText.length > 480)
    readonly property string thinkingDisplayText: {
        if (!card.thinkingText) return "";
        if (card.thinkingExpanded) return card.thinkingText;
        if (card.isLive) return card.nonEmptyThinkingLines.slice(-4).join("\n");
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
        card.totalStepCount,
        card.thinkingText.length > 0,
        card.elapsedLabel
    )

    Timer {
        interval: 1000
        repeat: true
        running: card.visible && card.isLive
        onTriggered: card.nowMs = Date.now()
    }

    spacing: 5

    // Clickable single-line header
    Item {
        id: headerRow
        Layout.fillWidth: true
        implicitHeight: 20

        RowLayout {
            anchors.fill: parent
            spacing: 7

            Rectangle {
                visible: card.isLive
                width: 6
                height: 6
                radius: 3
                color: card.session && card.session.phase === "waiting_approval" ? Theme.yellow : Theme.link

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
                color: Theme.greenSoft
                font.family: Theme.fontIcon
                font.pixelSize: 10
                font.weight: Font.Bold
            }

            Text {
                visible: card.isLive
                Layout.fillWidth: true
                text: card.statusText
                color: Theme.textStrong
                font.family: Theme.fontUI
                font.pixelSize: 11
                font.weight: Font.Medium
                elide: Text.ElideRight
            }

            RowLayout {
                visible: !card.isLive
                spacing: 5

                Text {
                    text: card.completedSummaryText
                    color: hdrMouse.containsMouse ? Theme.textBody : Theme.textReasonHdr
                    font.family: Theme.fontUI
                    font.pixelSize: 11
                    font.weight: Font.Medium
                }

                Text {
                    visible: card.hasDetails
                    text: card.stepsExpanded ? "▾" : "▸"
                    color: hdrMouse.containsMouse ? Theme.textBody : Theme.textFaint
                    font.family: Theme.fontUI
                    font.pixelSize: 10
                }
            }

            Item {
                visible: !card.isLive
                Layout.fillWidth: true
            }

            Text {
                visible: card.isLive && !!(card.session && card.session.bgRunning)
                text: "bg"
                color: Theme.textFeedMuted
                font.family: Theme.fontIcon
                font.pixelSize: 10
            }

            Text {
                visible: card.isLive && card.subagents.length > 0
                text: card.subagents.length + " sub"
                color: Theme.verbSearch
                font.family: Theme.fontIcon
                font.pixelSize: 10
            }

            Text {
                visible: card.isLive && card.totalStepCount > 0
                text: card.totalStepCount + (card.totalStepCount === 1 ? " step" : " steps")
                color: Theme.textFeedMuted
                font.family: Theme.fontIcon
                font.pixelSize: 10
            }

            Text {
                visible: card.isLive && card.elapsedLabel.length > 0
                text: card.elapsedLabel
                color: Theme.textMetaBlue
                font.family: Theme.fontIcon
                font.pixelSize: 10
            }

            Text {
                visible: card.isLive && card.hasDetails
                text: card.stepsExpanded ? "▴" : "▾"
                color: hdrMouse.containsMouse ? Theme.textBody : Theme.textFaint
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

    // Expanded vertical hair-rail body (lazy-loaded so collapsed turns cost zero RAM/layout)
    Loader {
        id: expandedBodyLoader
        active: card.stepsExpanded && card.hasDetails
        visible: active
        Layout.fillWidth: true
        Layout.preferredHeight: item ? item.implicitHeight : 0
        sourceComponent: expandedBodyComp
    }

    Component {
        id: expandedBodyComp
        RowLayout {
            spacing: 0

        Rectangle {
            Layout.fillHeight: true
            Layout.leftMargin: 2
            Layout.topMargin: 2
            Layout.bottomMargin: 2
            width: 2
            radius: 1
            color: card.isLive ? Theme.railAccent : Theme.rail
        }

        ColumnLayout {
            Layout.fillWidth: true
            Layout.leftMargin: 10
            spacing: 6

            AgentProcessThoughtBlock {
                visible: !card.hasGroupThinking && card.thinkingText.length > 0
                Layout.fillWidth: true
                mode: "top"
                headerText: card.isLive ? "Thinking" : "Thought"
                fullText: card.thinkingText
                previewText: card.thinkingDisplayText
                expanded: card.thinkingExpanded
                isLive: card.isLive
                truncatable: card.isThinkingTruncatable
                onToggleRequested: card.thinkingExpanded = !card.thinkingExpanded
            }

            // Plan checklist
            ColumnLayout {
                visible: card.planSteps.length > 0
                Layout.fillWidth: true
                spacing: 3

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 6

                    Text {
                        text: "Tasks"
                        color: Theme.textFeedMuted
                        font.family: Theme.fontUI
                        font.pixelSize: 10
                        font.weight: Font.Medium
                    }

                    Text {
                        text: card.planDoneCount + "/" + card.planSteps.length
                        color: Theme.greenSoft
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
                                ? Theme.textStrong
                                : (parent.st === "done" ? Theme.textFeedMuted : Theme.textSubtle)
                            font.family: Theme.fontUI
                            font.pixelSize: 11
                            font.weight: parent.st === "in_progress" ? Font.Medium : Font.Normal
                            font.strikeout: parent.st === "skipped"
                            elide: Text.ElideRight
                        }
                    }
                }
            }

            // Active subagents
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
                                ? Theme.greenSoft
                                : (parent.st === "error" ? Theme.redSoft : Theme.verbSearch)
                        }

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: String((parent.modelData && parent.modelData.role) || "Subagent")
                            color: Theme.verbSearch
                            font.family: Theme.fontUI
                            font.pixelSize: 10
                            font.weight: Font.Medium
                        }
                    }
                }
            }

            // Focus groups: thought -> commentary -> tool rows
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
                        readonly property var grpSteps: grpCol.modelData ? AgentService.asList(grpCol.modelData.steps) : []
                        readonly property string grpKey: String((grpCol.modelData && grpCol.modelData.id) || ("g-" + grpCol.index))
                        readonly property string grpThinking: (grpCol.modelData && grpCol.modelData.thinking) ? String(grpCol.modelData.thinking).trim() : ""
                        readonly property string grpPreText: (grpCol.modelData && grpCol.modelData.preText) ? String(grpCol.modelData.preText).trim() : ""
                        readonly property bool isLastGroup: grpCol.index === (card.displayGroups.length - 1)
                        readonly property bool isGroupThinkingLive: card.isLive && grpCol.isLastGroup && grpCol.grpSteps.length === 0 && grpCol.grpThinking.length > 0
                        readonly property bool thoughtOpen: !!card.expandedThoughtIds[grpCol.grpKey]
                        readonly property string thoughtFirstLine: grpCol.grpThinking ? (grpCol.grpThinking.split("\n").map(s => s.trim()).find(s => s.length > 0) || "") : ""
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

                        AgentProcessThoughtBlock {
                            visible: grpCol.grpThinking.length > 0
                            Layout.fillWidth: true
                            Layout.topMargin: grpCol.index > 0 ? 3 : 0
                            mode: "group"
                            headerText: U.thoughtMetaLabel(grpCol.grpThinkMs, grpCol.grpThinkTokens, grpCol.isGroupThinkingLive)
                            fullText: grpCol.grpThinking
                            previewText: grpCol.thoughtFirstLine
                            expanded: grpCol.thoughtOpen
                            isLive: grpCol.isGroupThinkingLive
                            onToggleRequested: card.toggleThoughtGroup(grpCol.grpKey)
                        }

                        Text {
                            visible: grpCol.grpPreText.length > 0
                            Layout.fillWidth: true
                            Layout.topMargin: 1
                            text: grpCol.grpPreText
                            color: Theme.textSubtle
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
                            color: Theme.textSubtle
                            font.family: Theme.fontUI
                            font.pixelSize: 10
                            font.weight: Font.DemiBold
                            elide: Text.ElideRight
                        }

                        Repeater {
                            model: grpCol.grpSteps
                            delegate: AgentProcessStepRow {
                                required property var modelData
                                required property int index
                                Layout.fillWidth: true
                                stepData: modelData
                                stepKey: String((modelData && (modelData.id || modelData.callId)) || (grpCol.index + "-" + index))
                                isCardLive: card.isLive
                                workspacePath: card.workspacePath
                                nowMs: card.nowMs
                                isOpen: !!card.expandedStepIds[stepKey]
                                onToggleRequested: key => card.toggleStep(key)
                            }
                        }
                    }
                }
            }

            // Q&A exchanges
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
                            const ans = modelData ? AgentService.asList(modelData.answers) : [];
                            if (modelData && modelData.skipped) return "Q&A: Question skipped";
                            return "Q&A: " + ans.join(", ");
                        }
                        color: Theme.textWarmNote
                        font.family: Theme.fontUI
                        font.pixelSize: 10
                        wrapMode: Text.WordWrap
                    }
                }
            }
        }
        }
    }
}
