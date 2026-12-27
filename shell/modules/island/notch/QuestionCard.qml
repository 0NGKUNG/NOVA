import QtQuick
import QtQuick.Layouts
import Quickshell.Hyprland
import "../../../config"
import "../../../services"

// Interactive Option Selector Card for live CLI/App `ask_question` prompts.
// Owns its own keyboard focus host and kick timer so NovaIsland stays decoupled.
Item {
    id: card

    property bool shown: false
    property var panelWindow: null

    readonly property var req: MissionControlService.urgentQuestion
    readonly property var qList: (req && Array.isArray(req.questions)) ? req.questions : []
    readonly property int queueCount: MissionControlService.pendingQuestions ? MissionControlService.pendingQuestions.length : 0

    property string trackedReqId: ""
    property int currentStep: 0
    property int selectedIdx: 0
    property bool keyboardArmed: false
    property var collectedAnswers: []
    property var multiSelected: ({})

    readonly property string gotoLabel: {
        const _e = Hyprland.toplevels.values.length;
        return "Go to " + (SearchService.approvalSourceLabel(req) || "CLI");
    }
    readonly property var currentQ: (qList.length > 0 && currentStep < qList.length) ? qList[currentStep] : null
    readonly property var currentOptions: (currentQ && Array.isArray(currentQ.options)) ? currentQ.options : []
    readonly property bool isMulti: !!(currentQ && currentQ.isMultiSelect)
    readonly property int otherIdx: currentOptions.length
    readonly property int totalOptionCount: currentOptions.length + 1
    readonly property bool isOtherSelected: selectedIdx === otherIdx || currentOptions.length === 0
    readonly property bool hasCustomText: qCustomInput.text.trim().length > 0
    readonly property int selectedCount: {
        let n = 0;
        const keys = Object.keys(multiSelected);
        for (let i = 0; i < keys.length; i++) if (multiSelected[keys[i]]) n += 1;
        if (hasCustomText) n += 1;
        return n;
    }
    readonly property bool canSubmitMulti: selectedCount > 0
    readonly property real cardHeight: Math.max(150, Math.min(410, Math.round(questionLayout.implicitHeight + 24)))

    function focusHost() {
        Qt.callLater(() => {
            if (!card.shown || !IslandState.questionFocused) return;
            if (card.isOtherSelected) qCustomInput.forceActiveFocus();
            else questionKeyHost.forceActiveFocus();
        });
        focusKickTimer.restart();
    }

    Timer {
        id: focusKickTimer
        interval: 45
        repeat: false
        onTriggered: {
            if (!card.shown || !IslandState.questionFocused) return;
            if (card.isOtherSelected) qCustomInput.forceActiveFocus();
            else questionKeyHost.forceActiveFocus();
        }
    }

    Timer {
        id: armTimer
        interval: 120
        repeat: false
        onTriggered: card.keyboardArmed = true
    }

    function armKeyboard() {
        card.keyboardArmed = false;
        armTimer.restart();
        if (card.shown && IslandState.questionFocused) card.focusHost();
    }

    function armForStep() {
        card.selectedIdx = 0;
        optFlick.contentY = 0;
        if (IslandState.questionFocused) {
            card.armKeyboard();
        } else {
            armTimer.stop();
            card.keyboardArmed = false;
        }
    }

    function goBackStep() {
        if (card.currentStep <= 0) return;
        card.currentStep -= 1;
        card.multiSelected = ({});
        qCustomInput.text = "";
        card.armForStep();
    }

    function ensureOptionVisible(idx) {
        Qt.callLater(() => {
            const it = (idx === card.otherIdx)
                ? otherOptRow
                : ((idx >= 0 && idx < optRepeater.count) ? optRepeater.itemAt(idx) : null);
            if (!it) return;
            const top = it.y;
            const bot = it.y + it.height;
            const viewTop = optFlick.contentY;
            const viewBot = viewTop + optFlick.height;
            const maxY = Math.max(0, optCol.implicitHeight - optFlick.height);
            if (top < viewTop) optFlick.contentY = Math.max(0, top - 4);
            else if (bot > viewBot) optFlick.contentY = Math.min(maxY, bot - optFlick.height + 4);
        });
    }

    function commitAnswer(answerText) {
        if (!card.req) return;
        const next = card.collectedAnswers.slice();
        next[card.currentStep] = String(answerText || "").trim();
        if (card.currentStep + 1 < card.qList.length) {
            card.collectedAnswers = next;
            card.currentStep += 1;
            card.multiSelected = ({});
            qCustomInput.text = "";
            card.armForStep();
        } else {
            SearchService.submitQuestionAnswers(card.req, next);
        }
    }

    function toggleMultiOption(idx) {
        const copy = Object.assign({}, card.multiSelected);
        copy[idx] = !copy[idx];
        card.multiSelected = copy;
    }

    function submitMulti() {
        const picked = [];
        for (let i = 0; i < card.currentOptions.length; i++) {
            if (card.multiSelected[i]) picked.push(String(card.currentOptions[i] || ""));
        }
        const extra = qCustomInput.text.trim();
        if (extra.length > 0) picked.push(extra);
        if (picked.length === 0) return;
        card.commitAnswer(picked.join(", "));
    }

    onReqChanged: {
        const nextId = req ? String(req.id || "") : "";
        if (nextId !== trackedReqId) {
            trackedReqId = nextId;
            currentStep = 0;
            collectedAnswers = [];
            multiSelected = ({});
            qCustomInput.text = "";
            if (nextId.length > 0) armForStep();
            else { armTimer.stop(); keyboardArmed = false; }
        }
    }

    onShownChanged: {
        if (card.shown && card.req && IslandState.questionFocused) card.armKeyboard();
    }

    Connections {
        target: card.panelWindow
        ignoreUnknownSignals: true
        function onActiveChanged() {
            if (card.panelWindow && card.panelWindow.active && IslandState.questionFocused && card.shown) {
                card.focusHost();
            }
        }
    }

    Connections {
        target: IslandState
        function onQuestionFocusedChanged() {
            if (IslandState.questionFocused && card.shown) card.armKeyboard();
        }
        function onQuestionFocusSerialChanged() {
            if (IslandState.questionFocused && card.shown) card.focusHost();
        }
    }

    Item {
        id: questionKeyHost
        focus: card.shown && IslandState.questionFocused && !card.isOtherSelected
        Keys.onPressed: event => {
            if (event.modifiers & Qt.MetaModifier) return;
            if (!card.shown || !card.req) return;
            const total = card.totalOptionCount;
            if (event.key === Qt.Key_Up || event.key === Qt.Key_Backtab) {
                event.accepted = true;
                if (total > 0) {
                    card.selectedIdx = (card.selectedIdx - 1 + total) % total;
                    card.ensureOptionVisible(card.selectedIdx);
                    if (card.isOtherSelected) card.focusHost();
                }
            } else if (event.key === Qt.Key_Down || event.key === Qt.Key_Tab) {
                event.accepted = true;
                if (total > 0) {
                    card.selectedIdx = (card.selectedIdx + 1) % total;
                    card.ensureOptionVisible(card.selectedIdx);
                    if (card.isOtherSelected) card.focusHost();
                }
            } else if (event.key === Qt.Key_Left) {
                if (card.currentStep > 0) { event.accepted = true; card.goBackStep(); }
            } else if (event.key === Qt.Key_Space) {
                if (card.isMulti && card.selectedIdx < card.currentOptions.length) {
                    event.accepted = true;
                    card.toggleMultiOption(card.selectedIdx);
                }
            } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                event.accepted = true;
                if (!card.keyboardArmed || card.selectedIdx >= card.currentOptions.length) return;
                if (!card.isMulti) card.commitAnswer(String(card.currentOptions[card.selectedIdx] || ""));
                else if (card.canSubmitMulti) card.submitMulti();
                else card.toggleMultiOption(card.selectedIdx);
            } else if (event.key >= Qt.Key_1 && event.key <= Qt.Key_9) {
                const numIdx = event.key - Qt.Key_1;
                if (numIdx < total) {
                    event.accepted = true;
                    card.selectedIdx = numIdx;
                    card.ensureOptionVisible(numIdx);
                    if (numIdx === card.otherIdx) card.focusHost();
                    else if (card.isMulti) card.toggleMultiOption(numIdx);
                }
            } else if (event.key === Qt.Key_Escape) {
                event.accepted = true;
                SearchService.yieldQuestionFocus();
            }
        }
    }

    height: questionLayout.implicitHeight + 24
    opacity: card.shown ? 1.0 : 0.0
    visible: opacity > 0.01
    enabled: card.shown
    Behavior on opacity { NumberAnimation { duration: 140 } }

    MouseArea {
        anchors.fill: parent
        onClicked: mouse => mouse.accepted = true
    }

    ColumnLayout {
        id: questionLayout
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.margins: 12
        spacing: 8

        // Row 1: Header
        RowLayout {
            Layout.fillWidth: true
            Layout.fillHeight: false
            spacing: Theme.spaceSm

            Rectangle {
                Layout.alignment: Qt.AlignVCenter
                width: 8
                height: 8
                radius: 4
                color: Theme.accent
                SequentialAnimation on opacity {
                    running: card.shown
                    loops: Animation.Infinite
                    alwaysRunToEnd: false
                    NumberAnimation { to: 0.35; duration: 650; easing.type: Easing.InOutSine }
                    NumberAnimation { to: 1.0; duration: 650; easing.type: Easing.InOutSine }
                }
            }

            Text {
                text: card.req ? ("Question · " + (card.req.workspaceName || "CLI")) : ""
                color: Theme.textPrimary
                font.family: Theme.fontUI
                font.pixelSize: 13
                font.weight: Font.DemiBold
                maximumLineCount: 1
                elide: Text.ElideRight
                Layout.maximumWidth: 230
            }

            Rectangle {
                visible: !!(card.req && card.req.gitBranch)
                implicitWidth: Math.min(100, qBranchTxt.implicitWidth + 10)
                implicitHeight: 18
                radius: 5
                clip: true
                color: Theme.surfaceCard
                Text {
                    id: qBranchTxt
                    anchors.centerIn: parent
                    width: Math.min(implicitWidth, 90)
                    horizontalAlignment: Text.AlignHCenter
                    text: card.req && card.req.gitBranch ? String(card.req.gitBranch) : ""
                    color: Theme.textMuted
                    font.family: Theme.fontUI
                    font.pixelSize: 9
                    font.weight: Font.Medium
                    elide: Text.ElideRight
                }
            }

            Rectangle {
                visible: card.qList.length > 1
                implicitWidth: qStepTxt.implicitWidth + 10
                implicitHeight: 18
                radius: 5
                color: Theme.alpha(Theme.textPrimary, 0.13)
                Text {
                    id: qStepTxt
                    anchors.centerIn: parent
                    text: "Q " + (card.currentStep + 1) + "/" + card.qList.length
                    color: Theme.accent
                    font.family: Theme.fontUI
                    font.pixelSize: 9
                    font.weight: Font.Bold
                }
            }

            Rectangle {
                visible: card.queueCount > 1
                implicitWidth: qQueueTxt.implicitWidth + 10
                implicitHeight: 18
                radius: 5
                color: Theme.alpha(Theme.yellow, 0.16)
                Text {
                    id: qQueueTxt
                    anchors.centerIn: parent
                    text: "1/" + card.queueCount
                    color: Theme.yellow
                    font.family: Theme.fontUI
                    font.pixelSize: 9
                    font.weight: Font.Bold
                }
            }

            Item { Layout.fillWidth: true }

            Rectangle {
                visible: card.isMulti
                implicitWidth: qMultiTxt.implicitWidth + 10
                implicitHeight: 18
                radius: 5
                color: Theme.surfaceCard
                Text {
                    id: qMultiTxt
                    anchors.centerIn: parent
                    text: "MULTI"
                    color: Theme.cyan
                    font.family: Theme.fontUI
                    font.pixelSize: 9
                    font.weight: Font.Bold
                }
            }

            Rectangle {
                implicitWidth: qHintTxt.implicitWidth + 12
                implicitHeight: 18
                radius: 5
                color: IslandState.questionFocused
                    ? Theme.alpha(Theme.accent, qHintMouse.containsMouse ? 0.22 : 0.14)
                    : (qHintMouse.containsMouse ? Theme.islandPillHover : Theme.alpha(Theme.textPrimary, 0.13))

                Text {
                    id: qHintTxt
                    anchors.centerIn: parent
                    text: !IslandState.questionFocused
                        ? "Super+↵ to answer"
                        : (card.isOtherSelected
                            ? (card.currentOptions.length > 0 ? "↑↓ · ↵ · Esc" : "↵ · Esc")
                            : (card.isMulti ? "↑↓ · Space · ↵ · Esc" : "↑↓ · ↵ · Esc"))
                    color: IslandState.questionFocused ? Theme.accent : Theme.textPrimary
                    font.family: Theme.fontUI
                    font.pixelSize: 9
                    font.weight: Font.Medium
                }

                MouseArea {
                    id: qHintMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        if (IslandState.questionFocused) SearchService.yieldQuestionFocus();
                        else SearchService.focusQuestionCard();
                    }
                }
            }
        }

        // Row 2: Question prompt
        Text {
            Layout.fillWidth: true
            text: card.currentQ ? String(card.currentQ.question || "Agent question") : ""
            color: Theme.textPrimary
            font.family: Theme.fontUI
            font.pixelSize: 12
            font.weight: Font.Medium
            wrapMode: Text.WordWrap
            maximumLineCount: 3
            elide: Text.ElideRight
        }

        // Row 3: Scrollable options + inline Other write-in
        Flickable {
            id: optFlick
            visible: card.currentQ !== null
            Layout.fillWidth: true
            Layout.preferredHeight: Math.min(240, optCol.implicitHeight)
            contentWidth: width
            contentHeight: optCol.implicitHeight
            boundsBehavior: Flickable.StopAtBounds
            clip: true

            Column {
                id: optCol
                width: optFlick.width
                spacing: 5

                Repeater {
                    id: optRepeater
                    model: card.currentOptions

                    delegate: Rectangle {
                        id: optRow
                        required property var modelData
                        required property int index
                        readonly property string labelText: String(optRow.modelData || "")
                        readonly property bool isRecommended: optRow.labelText.indexOf("(Recommended)") !== -1
                        readonly property bool isPicked: card.isMulti && !!card.multiSelected[optRow.index]
                        readonly property bool isFocused: card.selectedIdx === optRow.index && IslandState.questionFocused

                        width: optCol.width
                        implicitHeight: optRowInner.implicitHeight + 14
                        radius: Theme.radiusMd
                        color: optRow.isFocused
                            ? Theme.alpha(Theme.textPrimary, optRow.isPicked ? 0.21 : 0.15)
                            : (optRow.isPicked
                                ? Theme.alpha(Theme.textPrimary, 0.16)
                                : (optRowMouse.containsMouse ? Theme.islandPillHover : Theme.surfaceCard))
                        border.width: optRow.isFocused ? 1.5 : (optRow.isPicked ? 1 : 0)
                        border.color: optRow.isFocused
                            ? Theme.alpha(Theme.accent, 0.80)
                            : (optRow.isPicked ? Theme.alpha(Theme.textPrimary, 0.28) : "transparent")

                        Behavior on color { ColorAnimation { duration: 110 } }
                        Behavior on border.color { ColorAnimation { duration: 110 } }

                        MouseArea {
                            id: optRowMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onEntered: if (!card.isOtherSelected) card.selectedIdx = optRow.index
                            onClicked: {
                                card.selectedIdx = optRow.index;
                                if (card.isMulti) card.toggleMultiOption(optRow.index);
                                else card.commitAnswer(optRow.labelText);
                            }
                        }

                        RowLayout {
                            id: optRowInner
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            anchors.leftMargin: 9
                            anchors.rightMargin: 10
                            spacing: 8

                            Rectangle {
                                Layout.alignment: Qt.AlignVCenter
                                width: 20
                                height: 20
                                radius: card.isMulti ? 5 : 10
                                color: optRow.isPicked ? Theme.accent : Theme.alpha(Theme.textPrimary, optRow.isRecommended ? 0.13 : 0.11)
                                border.width: (card.isMulti && !optRow.isPicked) ? 1 : 0
                                border.color: Theme.alpha(Theme.textSecondary, 0.27)

                                Text {
                                    anchors.centerIn: parent
                                    text: card.isMulti ? (optRow.isPicked ? "✓" : "") : String(optRow.index + 1)
                                    color: optRow.isPicked ? Theme.textOnAccent : (optRow.isRecommended ? Theme.accent : Theme.textSecondary)
                                    font.family: Theme.fontUI
                                    font.pixelSize: 10
                                    font.weight: Font.Bold
                                }
                            }

                            Text {
                                Layout.fillWidth: true
                                Layout.alignment: Qt.AlignVCenter
                                text: optRow.labelText
                                color: (optRow.isPicked || optRow.isRecommended) ? Theme.accent : Theme.textPrimary
                                font.family: Theme.fontUI
                                font.pixelSize: 11
                                font.weight: (optRow.isPicked || optRow.isRecommended || optRow.isFocused) ? Font.DemiBold : Font.Normal
                                wrapMode: Text.WordWrap
                                maximumLineCount: 2
                                elide: Text.ElideRight
                            }

                            Text {
                                visible: optRow.isFocused
                                Layout.alignment: Qt.AlignVCenter
                                text: card.isMulti ? "Space" : "↵"
                                color: Theme.accent
                                font.family: Theme.fontUI
                                font.pixelSize: 10
                                font.weight: Font.DemiBold
                            }
                        }
                    }
                }

                // Inline "Other" write-in option
                Rectangle {
                    id: otherOptRow
                    readonly property bool isPicked: card.isMulti && card.hasCustomText
                    readonly property bool isFocused: card.isOtherSelected && IslandState.questionFocused

                    width: optCol.width
                    implicitHeight: Math.max(34, otherRowInner.implicitHeight + 14)
                    radius: Theme.radiusMd
                    color: otherOptRow.isFocused
                        ? Theme.alpha(Theme.textPrimary, otherOptRow.isPicked ? 0.21 : 0.15)
                        : (otherOptRow.isPicked
                            ? Theme.alpha(Theme.textPrimary, 0.16)
                            : (otherRowMouse.containsMouse ? Theme.islandPillHover : Theme.surfaceCard))
                    border.width: otherOptRow.isFocused ? 1.5 : (otherOptRow.isPicked ? 1 : 0)
                    border.color: otherOptRow.isFocused
                        ? Theme.alpha(Theme.accent, 0.80)
                        : (otherOptRow.isPicked ? Theme.alpha(Theme.textPrimary, 0.28) : "transparent")

                    Behavior on color { ColorAnimation { duration: 110 } }
                    Behavior on border.color { ColorAnimation { duration: 110 } }

                    MouseArea {
                        id: otherRowMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.IBeamCursor
                        onClicked: {
                            card.selectedIdx = card.otherIdx;
                            SearchService.focusQuestionCard();
                            Qt.callLater(() => qCustomInput.forceActiveFocus());
                        }
                    }

                    RowLayout {
                        id: otherRowInner
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.leftMargin: 9
                        anchors.rightMargin: 10
                        spacing: 8

                        Rectangle {
                            Layout.alignment: Qt.AlignVCenter
                            width: 20
                            height: 20
                            radius: card.isMulti ? 5 : 10
                            color: otherOptRow.isPicked ? Theme.accent : Theme.alpha(Theme.textPrimary, 0.11)
                            border.width: (card.isMulti && !otherOptRow.isPicked) ? 1 : 0
                            border.color: Theme.alpha(Theme.textSecondary, 0.27)

                            Text {
                                anchors.centerIn: parent
                                text: card.isMulti
                                    ? (otherOptRow.isPicked ? "✓" : "")
                                    : (card.currentOptions.length > 0 ? String(card.otherIdx + 1) : "✎")
                                color: otherOptRow.isPicked
                                    ? Theme.textOnAccent
                                    : ((otherOptRow.isFocused || card.hasCustomText) ? Theme.accent : Theme.textSecondary)
                                font.family: Theme.fontUI
                                font.pixelSize: 10
                                font.weight: Font.Bold
                            }
                        }

                        Item {
                            Layout.fillWidth: true
                            Layout.alignment: Qt.AlignVCenter
                            implicitHeight: 20

                            TextInput {
                                id: qCustomInput
                                anchors.fill: parent
                                verticalAlignment: TextInput.AlignVCenter
                                color: Theme.textPrimary
                                selectionColor: Theme.selectionBg
                                selectedTextColor: Theme.textPrimary
                                font.family: Theme.fontUI
                                font.pixelSize: 11
                                clip: true

                                onAccepted: {
                                    if (!card.keyboardArmed) return;
                                    if (card.isMulti) card.submitMulti();
                                    else if (qCustomInput.text.trim().length > 0) card.commitAnswer(qCustomInput.text.trim());
                                }

                                TapHandler {
                                    onPressedChanged: {
                                        if (pressed) {
                                            card.selectedIdx = card.otherIdx;
                                            SearchService.focusQuestionCard();
                                            Qt.callLater(() => qCustomInput.forceActiveFocus());
                                        }
                                    }
                                }

                                Keys.onPressed: event => {
                                    if (event.modifiers & Qt.MetaModifier) return;
                                    if ((event.key === Qt.Key_Up || event.key === Qt.Key_Backtab) && card.currentOptions.length > 0) {
                                        event.accepted = true;
                                        card.selectedIdx = (card.selectedIdx - 1 + card.totalOptionCount) % card.totalOptionCount;
                                        card.ensureOptionVisible(card.selectedIdx);
                                        card.focusHost();
                                    } else if ((event.key === Qt.Key_Down || event.key === Qt.Key_Tab) && card.currentOptions.length > 0) {
                                        event.accepted = true;
                                        card.selectedIdx = (card.selectedIdx + 1) % card.totalOptionCount;
                                        card.ensureOptionVisible(card.selectedIdx);
                                        card.focusHost();
                                    } else if (event.key === Qt.Key_Escape) {
                                        event.accepted = true;
                                        SearchService.yieldQuestionFocus();
                                    }
                                }
                            }

                            Text {
                                visible: qCustomInput.text.length === 0
                                anchors.verticalCenter: parent.verticalCenter
                                anchors.left: parent.left
                                anchors.right: parent.right
                                text: card.currentOptions.length === 0
                                    ? "Type your answer…"
                                    : (card.isMulti ? "Other — type custom answer…" : "Other — type your answer…")
                                color: Theme.textMuted
                                font.family: Theme.fontUI
                                font.pixelSize: 11
                                elide: Text.ElideRight
                            }
                        }

                        Rectangle {
                            visible: !card.isMulti && card.hasCustomText
                            Layout.alignment: Qt.AlignVCenter
                            implicitWidth: qSendTxt.implicitWidth + 12
                            implicitHeight: 22
                            radius: Theme.radiusSm
                            color: Theme.alpha(Theme.green, qSendMouse.containsMouse ? 0.27 : 0.16)

                            Text {
                                id: qSendTxt
                                anchors.centerIn: parent
                                text: "Send"
                                color: Theme.green
                                font.family: Theme.fontUI
                                font.pixelSize: 10
                                font.weight: Font.DemiBold
                            }

                            MouseArea {
                                id: qSendMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: if (qCustomInput.text.trim().length > 0) card.commitAnswer(qCustomInput.text.trim())
                            }
                        }

                        Text {
                            visible: otherOptRow.isFocused && (card.isMulti || !card.hasCustomText)
                            Layout.alignment: Qt.AlignVCenter
                            text: "↵"
                            color: Theme.accent
                            font.family: Theme.fontUI
                            font.pixelSize: 10
                            font.weight: Font.DemiBold
                        }
                    }
                }
            }
        }

        // Row 4: Footer actions
        RowLayout {
            Layout.fillWidth: true
            Layout.fillHeight: false
            spacing: Theme.spaceSm

            Rectangle {
                visible: card.qList.length > 1 && card.currentStep > 0
                implicitWidth: qBackTxt.implicitWidth + 12
                implicitHeight: 26
                radius: 7
                color: qBackMouse.containsMouse ? Theme.glassPillHover : Theme.surfaceCard
                Text { id: qBackTxt; anchors.centerIn: parent; text: "← Back"; color: Theme.textSecondary; font.family: Theme.fontUI; font.pixelSize: 11 }
                MouseArea { id: qBackMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: card.goBackStep() }
            }

            Rectangle {
                visible: card.isMulti
                implicitWidth: qSubmitTxt.implicitWidth + 14
                implicitHeight: 26
                radius: 7
                color: card.canSubmitMulti
                    ? Theme.alpha(Theme.green, qSubmitMouse.containsMouse ? 0.27 : 0.16)
                    : Theme.surfaceCard
                Text {
                    id: qSubmitTxt
                    anchors.centerIn: parent
                    text: ((card.currentStep + 1 < card.qList.length) ? "Next" : "Submit")
                        + (card.selectedCount > 0 ? (" (" + card.selectedCount + ")") : "")
                    color: card.canSubmitMulti ? Theme.green : Theme.textMuted
                    font.family: Theme.fontUI
                    font.pixelSize: 11
                    font.weight: Font.DemiBold
                }
                MouseArea {
                    id: qSubmitMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: card.canSubmitMulti ? Qt.PointingHandCursor : Qt.ArrowCursor
                    onClicked: if (card.canSubmitMulti) card.submitMulti()
                }
            }

            Rectangle {
                implicitWidth: qCliRow.implicitWidth + 14
                implicitHeight: 26
                radius: 7
                color: qCliMouse.containsMouse ? Theme.glassPillHover : Theme.surfaceCard
                RowLayout {
                    id: qCliRow
                    anchors.centerIn: parent
                    spacing: 5
                    Text { text: "↗ " + card.gotoLabel; color: Theme.textSecondary; font.family: Theme.fontUI; font.pixelSize: 11; font.weight: Font.Medium }
                    Text { text: "Super+\\"; color: Theme.textMuted; font.family: Theme.fontUI; font.pixelSize: 9; font.weight: Font.Medium }
                }
                MouseArea { id: qCliMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: if (card.req) SearchService.goToQuestionSource(card.req) }
            }

            Item { Layout.fillWidth: true }

            Rectangle {
                implicitWidth: qSkipRow.implicitWidth + 14
                implicitHeight: 26
                radius: 7
                color: qSkipMouse.containsMouse ? Theme.alpha(Theme.yellow, 0.21) : Theme.surfaceCard
                RowLayout {
                    id: qSkipRow
                    anchors.centerIn: parent
                    spacing: 5
                    Text { text: "Skip"; color: qSkipMouse.containsMouse ? Theme.yellow : Theme.textMuted; font.family: Theme.fontUI; font.pixelSize: 11; font.weight: Font.Medium }
                    Text { text: "Super+⌫"; color: Theme.textMuted; font.family: Theme.fontUI; font.pixelSize: 9; font.weight: Font.Medium }
                }
                MouseArea { id: qSkipMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: if (card.req) SearchService.skipQuestion(card.req) }
            }
        }
    }
}
