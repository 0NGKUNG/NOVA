import QtQuick
import QtQuick.Layouts
import "../../../config"
import "../../../services"
import "AgentThemeUtils.js" as U

// Keyboard-first inline Approval & Question card strip matching Agent (Obsidian Instrument)
// & System (Frosted Glass + left accent bar) visual language.
Rectangle {
    id: strip

    required property var controller
    required property var sessionApproval
    required property var sessionQuestion

    readonly property bool isApproval: !!strip.sessionApproval
    readonly property bool isQuestion: !strip.isApproval && !!strip.sessionQuestion

    property string resolvingId: ""
    property int questionIndex: 0
    property var collectedAnswers: []

    readonly property string _currentApprovalId: strip.sessionApproval ? String(strip.sessionApproval.id || "") : ""
    readonly property string _currentQuestionId: strip.sessionQuestion ? String(strip.sessionQuestion.id || "") : ""

    on_CurrentApprovalIdChanged: strip.resolvingId = ""
    on_CurrentQuestionIdChanged: {
        strip.resolvingId = "";
        strip.questionIndex = 0;
        strip.collectedAnswers = [];
        if (qAnswerInput) qAnswerInput.text = "";
    }

    function _resolveApprovalOnce(decision, scope) {
        if (!strip.sessionApproval) return;
        const aid = String(strip.sessionApproval.id || "");
        if (!aid || strip.resolvingId === aid) return;
        strip.resolvingId = aid;
        MissionControlService.resolveApproval(aid, decision, scope);
    }

    function _submitQuestionAnswer(answerText) {
        if (!strip.sessionQuestion) return;
        const qid = String(strip.sessionQuestion.id || "");
        if (!qid || strip.resolvingId === qid) return;
        const qs = qCol.questionsList;
        const nextAnswers = strip.collectedAnswers.slice();
        nextAnswers.push(String(answerText || ""));
        if (strip.questionIndex + 1 < qs.length) {
            strip.collectedAnswers = nextAnswers;
            strip.questionIndex += 1;
            qAnswerInput.text = "";
            return;
        }
        strip.resolvingId = qid;
        MissionControlService.resolveQuestion(qid, nextAnswers, false);
        qAnswerInput.text = "";
        strip.controller.focusComposer("");
    }

    function _skipQuestionOnce() {
        if (!strip.sessionQuestion) return;
        const qid = String(strip.sessionQuestion.id || "");
        if (!qid || strip.resolvingId === qid) return;
        strip.resolvingId = qid;
        MissionControlService.resolveQuestion(qid, [], true);
        qAnswerInput.text = "";
        strip.controller.focusComposer("");
    }

    visible: strip.isApproval || strip.isQuestion
    implicitHeight: !strip.visible
        ? 0
        : (strip.isApproval ? (approvalCol.implicitHeight + 18) : (qCol.implicitHeight + 18))
    radius: 10
    clip: true
    color: strip.isApproval ? Theme.alpha(Theme.yellow, 0.09) : Theme.alpha(Theme.accent, 0.09)

    function riskColor(level) {
        const l = String(level || "").toLowerCase();
        if (l === "critical" || l === "high") return Theme.red;
        if (l === "medium") return Theme.yellow;
        if (l === "low" || l === "safe") return Theme.green;
        return Theme.accent;
    }

    function parseOption(raw) {
        const s = String(raw || "").trim();
        const m = s.match(/^\(recommended\)\s*(.+)$/i);
        if (m) return { text: m[1].trim(), recommended: true, raw: s };
        return { text: s, recommended: false, raw: s };
    }

    // Thin left semantic accent bar (matches SystemTab notifications & AgentFeedView)
    Rectangle {
        anchors.left: parent.left
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        anchors.leftMargin: 5
        anchors.topMargin: 6
        anchors.bottomMargin: 6
        width: 2
        radius: 1
        color: strip.isApproval
            ? strip.riskColor(strip.sessionApproval && strip.sessionApproval.risk ? strip.sessionApproval.risk.level : "medium")
            : Theme.accent
    }

    // ── 1. Approval UI ──
    ColumnLayout {
        id: approvalCol
        visible: strip.isApproval
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.topMargin: 9
        anchors.leftMargin: 15
        anchors.rightMargin: 10
        spacing: 7

        RowLayout {
            Layout.fillWidth: true
            spacing: 8

            Rectangle {
                width: 20
                height: 20
                radius: 6
                color: Theme.warnTint

                Text {
                    anchors.centerIn: parent
                    text: "󰒃"
                    color: strip.sessionApproval && strip.sessionApproval.risk
                        ? strip.riskColor(strip.sessionApproval.risk.level)
                        : Theme.yellow
                    font.family: Theme.fontIcon
                    font.pixelSize: 11
                }
            }

            Text {
                Layout.fillWidth: true
                text: strip.sessionApproval
                    ? ((strip.sessionApproval.toolName || "Tool") + " · " + (strip.sessionApproval.workspaceName || "workspace"))
                    : ""
                color: Theme.textNoticeTitle
                font.family: Theme.fontUI
                font.pixelSize: 12
                font.weight: Font.DemiBold
                elide: Text.ElideRight
            }

            Rectangle {
                implicitWidth: riskTxt.implicitWidth + 10
                implicitHeight: 18
                radius: 5
                color: Theme.alpha(Theme.surfaceRecessed, 0.5)

                Text {
                    id: riskTxt
                    anchors.centerIn: parent
                    text: strip.sessionApproval && strip.sessionApproval.risk
                        ? String(strip.sessionApproval.risk.level || "medium").toUpperCase()
                        : "RISK"
                    color: strip.sessionApproval && strip.sessionApproval.risk
                        ? strip.riskColor(strip.sessionApproval.risk.level)
                        : Theme.yellow
                    font.family: Theme.fontIcon
                    font.pixelSize: 9
                    font.weight: Font.DemiBold
                }
            }
        }

        Rectangle {
            Layout.fillWidth: true
            radius: 7
            color: Theme.surfaceRecessed
            implicitHeight: Math.min(110, Math.max(26, apprCmdTxt.implicitHeight + 10))
            clip: true

            Flickable {
                anchors.fill: parent
                anchors.leftMargin: 9
                anchors.rightMargin: 9
                anchors.topMargin: 5
                anchors.bottomMargin: 5
                contentWidth: width
                contentHeight: apprCmdTxt.implicitHeight
                clip: true
                boundsBehavior: Flickable.StopAtBounds

                Text {
                    id: apprCmdTxt
                    width: parent.width
                    text: strip.sessionApproval
                        ? String(strip.sessionApproval.commandLine || strip.sessionApproval.targetFile || "Requires confirmation")
                        : ""
                    textFormat: Text.PlainText
                    color: Theme.textBody
                    font.family: Theme.fontIcon
                    font.pixelSize: 10
                    wrapMode: Text.WrapAnywhere
                }
            }
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: 6

            Rectangle {
                implicitWidth: a1Txt.implicitWidth + 14
                implicitHeight: 24
                radius: 7
                color: a1Mouse.containsMouse ? Theme.successTintHover : Theme.successTint
                Text {
                    id: a1Txt
                    anchors.centerIn: parent
                    text: "Allow [y]"
                    color: Theme.green
                    font.family: Theme.fontUI
                    font.pixelSize: 11
                    font.weight: Font.DemiBold
                }
                MouseArea {
                    id: a1Mouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    enabled: strip.resolvingId !== strip._currentApprovalId
                    onClicked: strip._resolveApprovalOnce("allow", null)
                }
            }

            Rectangle {
                implicitWidth: a2Txt.implicitWidth + 14
                implicitHeight: 24
                radius: 7
                color: a2Mouse.containsMouse ? Theme.islandPillHover : Theme.surfaceCard
                Text {
                    id: a2Txt
                    anchors.centerIn: parent
                    text: "Session [a]"
                    color: Theme.accent
                    font.family: Theme.fontUI
                    font.pixelSize: 11
                    font.weight: Font.Medium
                }
                MouseArea {
                    id: a2Mouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    enabled: strip.resolvingId !== strip._currentApprovalId
                    onClicked: strip._resolveApprovalOnce("allow", "session")
                }
            }

            Rectangle {
                implicitWidth: cliBtnTxt.implicitWidth + 14
                implicitHeight: 24
                radius: 7
                color: cliBtnMouse.containsMouse ? Theme.glassPillHover : "transparent"
                Text {
                    id: cliBtnTxt
                    anchors.centerIn: parent
                    text: "In CLI"
                    color: cliBtnMouse.containsMouse ? Theme.textPrimary : Theme.textSubtext0
                    font.family: Theme.fontUI
                    font.pixelSize: 11
                    font.weight: Font.Medium
                }
                MouseArea {
                    id: cliBtnMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    enabled: strip.resolvingId !== strip._currentApprovalId
                    onClicked: strip._resolveApprovalOnce("ask", null)
                }
            }

            Item { Layout.fillWidth: true }

            Rectangle {
                implicitWidth: dTxt.implicitWidth + 14
                implicitHeight: 24
                radius: 7
                color: dMouse.containsMouse ? Theme.dangerTintHover : Theme.dangerTint
                Text {
                    id: dTxt
                    anchors.centerIn: parent
                    text: "Deny [n]"
                    color: Theme.red
                    font.family: Theme.fontUI
                    font.pixelSize: 11
                    font.weight: Font.DemiBold
                }
                MouseArea {
                    id: dMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    enabled: strip.resolvingId !== strip._currentApprovalId
                    onClicked: strip._resolveApprovalOnce("deny", null)
                }
            }
        }
    }

    // ── 2. Question UI (stacked options, zero horizontal clipping) ──
    ColumnLayout {
        id: qCol
        visible: strip.isQuestion
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.topMargin: 9
        anchors.leftMargin: 15
        anchors.rightMargin: 10
        spacing: 7

        readonly property var questionsList: (strip.sessionQuestion && strip.sessionQuestion.questions)
            ? AgentService.asList(strip.sessionQuestion.questions)
            : []
        readonly property int safeQIndex: qCol.questionsList.length > 0
            ? Math.max(0, Math.min(qCol.questionsList.length - 1, strip.questionIndex))
            : 0
        readonly property var firstQ: qCol.questionsList.length > 0 ? qCol.questionsList[qCol.safeQIndex] : null
        readonly property var optionsList: (qCol.firstQ && qCol.firstQ.options)
            ? AgentService.asList(qCol.firstQ.options).slice(0, 6)
            : []

        // Header: icon badge + wrapped question + subtle shortcut hint
        RowLayout {
            Layout.fillWidth: true
            spacing: 8

            Rectangle {
                Layout.alignment: Qt.AlignTop
                width: 20
                height: 20
                radius: 6
                color: Theme.accentTint

                Text {
                    anchors.centerIn: parent
                    text: "󰘥"
                    color: Theme.accent
                    font.family: Theme.fontIcon
                    font.pixelSize: 11
                }
            }

            Text {
                Layout.fillWidth: true
                Layout.alignment: Qt.AlignVCenter
                text: qCol.firstQ ? String(qCol.firstQ.question || "Agent question") : "Agent question"
                color: Theme.textNoticeTitle
                font.family: Theme.fontUI
                font.pixelSize: 12
                font.weight: Font.Medium
                lineHeight: 1.36
                wrapMode: Text.WordWrap
            }

            Rectangle {
                visible: qCol.questionsList.length > 1
                Layout.alignment: Qt.AlignTop
                height: 18
                radius: 5
                implicitWidth: qCountTxt.implicitWidth + 10
                color: Theme.alpha(Theme.surfaceRecessed, 0.5)

                Text {
                    id: qCountTxt
                    anchors.centerIn: parent
                    text: (qCol.safeQIndex + 1) + "/" + qCol.questionsList.length
                    color: Theme.textSubtext0
                    font.family: Theme.fontIcon
                    font.pixelSize: 9
                }
            }

            Text {
                visible: qCol.optionsList.length > 0
                Layout.alignment: Qt.AlignTop
                Layout.topMargin: 3
                text: "click or type"
                color: Theme.textDim
                font.family: Theme.fontIcon
                font.pixelSize: 9
            }
        }

        // Stacked vertical option rows (full width, word-wrapped, zero clipping)
        ColumnLayout {
            visible: qCol.optionsList.length > 0
            Layout.fillWidth: true
            spacing: 4

            Repeater {
                model: qCol.optionsList
                delegate: Rectangle {
                    id: optRow
                    required property var modelData
                    required property int index
                    readonly property var parsed: strip.parseOption(optRow.modelData)

                    Layout.fillWidth: true
                    implicitHeight: Math.max(28, optRowInner.implicitHeight + 10)
                    radius: 7
                    color: optMouse.containsMouse
                        ? Theme.alpha(Theme.accent, 0.17)
                        : (optRow.parsed.recommended ? Theme.alpha(Theme.accent, 0.12) : Theme.alpha(Theme.textWhite, 0.07))

                    Behavior on color { ColorAnimation { duration: 110 } }

                    RowLayout {
                        id: optRowInner
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.leftMargin: 6
                        anchors.rightMargin: 10
                        spacing: 8

                        // Keycap index chip
                        Rectangle {
                            Layout.alignment: Qt.AlignTop
                            width: 19
                            height: 19
                            radius: 5
                            color: optMouse.containsMouse ? Theme.accentTintHover : Theme.accentTint

                            Text {
                                anchors.centerIn: parent
                                text: String(optRow.index + 1)
                                color: optMouse.containsMouse ? Theme.textNoticeTitle : Theme.accent
                                font.family: Theme.fontIcon
                                font.pixelSize: 10
                                font.weight: Font.DemiBold
                            }
                        }

                        // Clean wrapped option label
                        Text {
                            Layout.fillWidth: true
                            Layout.alignment: Qt.AlignVCenter
                            text: optRow.parsed.text
                            color: optMouse.containsMouse ? Theme.textNoticeTitle : Theme.textNoticeBody
                            font.family: Theme.fontUI
                            font.pixelSize: 11
                            lineHeight: 1.32
                            wrapMode: Text.WordWrap
                        }

                        // Subtle Recommended pill
                        Rectangle {
                            visible: optRow.parsed.recommended
                            Layout.alignment: Qt.AlignVCenter
                            height: 17
                            radius: 4
                            implicitWidth: recTxt.implicitWidth + 10
                            color: Theme.successTint

                            Text {
                                id: recTxt
                                anchors.centerIn: parent
                                text: "Recommended"
                                color: Theme.greenSoft
                                font.family: Theme.fontUI
                                font.pixelSize: 9
                                font.weight: Font.Medium
                            }
                        }
                    }

                    MouseArea {
                        id: optMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        enabled: strip.resolvingId !== strip._currentQuestionId
                        onClicked: strip._submitQuestionAnswer(optRow.parsed.raw)
                    }
                }
            }
        }

        // Custom answer row (mirrors AgentSearchDrawer / AgentComposerDock)
        RowLayout {
            Layout.fillWidth: true
            spacing: 6

            Rectangle {
                Layout.fillWidth: true
                height: 28
                radius: 7
                color: Theme.surfaceRecessed

                TextInput {
                    id: qAnswerInput
                    anchors.fill: parent
                    anchors.leftMargin: 10
                    anchors.rightMargin: 10
                    verticalAlignment: TextInput.AlignVCenter
                    color: Theme.textPrimary
                    selectionColor: Theme.selectionBg
                    selectedTextColor: Theme.textPrimary
                    font.family: Theme.fontUI
                    font.pixelSize: 11
                    clip: true

                    Keys.onEscapePressed: event => {
                        event.accepted = true;
                        strip.controller.focusComposer("");
                    }
                    Keys.onReturnPressed: event => {
                        event.accepted = true;
                        if (strip.sessionQuestion && text.trim().length > 0) {
                            strip._submitQuestionAnswer(text.trim());
                        }
                    }
                }

                Text {
                    anchors.fill: parent
                    anchors.leftMargin: 10
                    verticalAlignment: Text.AlignVCenter
                    visible: qAnswerInput.text.length === 0
                    text: qCol.optionsList.length > 0
                        ? "Other answer… (↵ send)"
                        : "Type answer… (↵ send)"
                    color: Theme.textDim
                    font.family: Theme.fontUI
                    font.pixelSize: 11
                }
            }

            // Adaptive Send button (ghost when empty, frosted pill when ready)
            Rectangle {
                readonly property bool canSend: qAnswerInput.text.trim().length > 0
                implicitWidth: qSnd.implicitWidth + 16
                implicitHeight: 28
                radius: 7
                color: canSend
                    ? (qSndMouse.containsMouse ? Theme.islandPillHover : Theme.islandPill)
                    : (qSndMouse.containsMouse ? Theme.glassPillHover : "transparent")

                Text {
                    id: qSnd
                    anchors.centerIn: parent
                    text: "Send"
                    color: parent.canSend ? Theme.textPrimary : Theme.textMuted
                    font.family: Theme.fontUI
                    font.pixelSize: 11
                    font.weight: Font.DemiBold
                }

                MouseArea {
                    id: qSndMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    enabled: strip.resolvingId !== strip._currentQuestionId
                    onClicked: {
                        if (strip.sessionQuestion && qAnswerInput.text.trim().length > 0) {
                            strip._submitQuestionAnswer(qAnswerInput.text.trim());
                        }
                    }
                }
            }

            // Quiet Skip button
            Rectangle {
                implicitWidth: qSkp.implicitWidth + 14
                implicitHeight: 28
                radius: 7
                color: qSkpMouse.containsMouse ? Theme.glassPillHover : "transparent"

                Text {
                    id: qSkp
                    anchors.centerIn: parent
                    text: "Skip"
                    color: qSkpMouse.containsMouse ? Theme.textPrimary : Theme.textMuted
                    font.family: Theme.fontUI
                    font.pixelSize: 11
                }

                MouseArea {
                    id: qSkpMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    enabled: strip.resolvingId !== strip._currentQuestionId
                    onClicked: strip._skipQuestionOnce()
                }
            }
        }
    }
}
