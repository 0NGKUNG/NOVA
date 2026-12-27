import QtQuick
import QtQuick.Layouts
import "../../../config"
import "../../../components"
import "../../../services"

// Virtualized AGY conversation feed backed by an in-place synced ListModel + StickyScrollController.
// Streaming updates to the active turn update bindings in-place without tearing down delegates.
Item {
    id: feed

    property var session: null
    property bool showSteps: false
    property string _syncedConvId: ""
    property var _turnCache: []
    property var _turnSigs: []
    property bool _pendingBottomSnap: true
    property int _snapAttempts: 0

    signal rewindRequested(int turnIndex)
    signal artifactRequested(var artifact)
    signal revertDiffRequested(string filePath)
    signal toastRequested(string msg)

    readonly property bool isSessionLive: {
        if (!feed.session) return false;
        const st = String(feed.session.status || "").toLowerCase();
        const ph = String(feed.session.phase || "").toLowerCase();
        return st === "active" || st === "waiting_approval" || ph === "thinking" || ph === "working";
    }
    readonly property string sessionModelName: String((feed.session && feed.session.modelName) || "")
    readonly property string latestFallbackOutput: String((feed.session && feed.session.latestOutput) || "").trim()
    readonly property string latestFallbackThinking: String((feed.session && feed.session.latestThinking) || "").trim()

    readonly property var normalizedTurns: {
        if (!feed.session) return [];
        const raw = AgentService.asList(feed.session.turns);
        if (raw.length > 0) return raw;
        const u = String(feed.session.lastUserInput || "").trim();
        const o = String(feed.session.latestOutput || "").trim();
        const t = String(feed.session.latestThinking || "").trim();
        if (!u && !o && !t && !feed.isSessionLive) return [];
        return [{
            id: "fallback-turn",
            userPrompt: u,
            assistantOutput: o || null,
            thinking: t || null,
            modelName: feed.session.modelName || null,
            focusGroups: AgentService.asList(feed.session.focusGroups),
            diffs: AgentService.asList(feed.session.diffs),
            artifacts: AgentService.asList(feed.session.artifacts),
            questionExchanges: AgentService.asList(feed.session.questionExchanges),
            startedAt: feed.session.startedAt || null,
            completedAt: feed.isSessionLive ? null : (feed.session.updatedAt || null),
            isActive: feed.isSessionLive
        }];
    }

    readonly property var queuedMessages: feed.session ? AgentService.asList(feed.session.queuedMessages) : []
    readonly property string conversationId: feed.session ? String(feed.session.conversationId || "") : ""
    readonly property string workspacePath: feed.session ? String(feed.session.workspacePath || AgentService.effectiveWorkspacePath) : AgentService.effectiveWorkspacePath

    ListModel {
        id: turnModel
    }

    StickyScrollController {
        id: sticky
        flickable: turnList
        threshold: 48
    }

    function _turnSignature(t, cid, idx) {
        if (!t) return cid + ":" + idx + ":null";
        const diffs = AgentService.asList(t.diffs);
        let revertedCount = 0;
        for (let d = 0; d < diffs.length; d++) {
            if (diffs[d] && diffs[d].reverted) revertedCount++;
        }
        const fgs = AgentService.asList(t.focusGroups);
        let lastFgInfo = "0:0:0:0::0:0";
        if (fgs.length > 0) {
            const lg = fgs[fgs.length - 1];
            const steps = lg ? AgentService.asList(lg.steps) : [];
            const thLen = (lg && lg.thinking) ? String(lg.thinking).length : 0;
            const preLen = (lg && lg.preText) ? String(lg.preText).length : 0;
            let lsStatus = "";
            let lsDetLen = 0;
            let lsDiffLen = 0;
            if (steps.length > 0) {
                const ls = steps[steps.length - 1];
                lsStatus = ls ? String(ls.status || "") : "";
                lsDetLen = (ls && ls.detail) ? String(ls.detail).length : 0;
                lsDiffLen = (ls && ls.unifiedDiff) ? String(ls.unifiedDiff).length : 0;
            }
            lastFgInfo = steps.length + ":" + thLen + ":" + preLen + ":" + lsStatus + ":" + lsDetLen + ":" + lsDiffLen;
        }
        return [
            String(t.id || (cid + "-t-" + idx)),
            t.userPrompt ? String(t.userPrompt).length : 0,
            t.assistantOutput ? String(t.assistantOutput).length : 0,
            t.thinking ? String(t.thinking).length : 0,
            String(t.completedAt || ""),
            t.isActive ? "1" : "0",
            diffs.length,
            revertedCount,
            AgentService.asList(t.artifacts).length,
            AgentService.asList(t.questionExchanges).length,
            AgentService.asList(t.planSteps).length,
            fgs.length,
            lastFgInfo
        ].join("|");
    }

    function syncTurnModel() {
        const cid = feed.conversationId;
        const list = feed.normalizedTurns;
        if (cid !== feed._syncedConvId) {
            turnModel.clear();
            feed._turnCache = [];
            feed._turnSigs = [];
            feed._syncedConvId = cid;
        }
        const nextCache = feed._turnCache.slice();
        const nextSigs = feed._turnSigs.slice();
        const common = Math.min(turnModel.count, list.length);
        for (let i = 0; i < common; i++) {
            const t = list[i];
            const key = String((t && t.id) || (cid + "-t-" + i));
            const sig = feed._turnSignature(t, cid, i);
            const row = turnModel.get(i);
            if (row.turnKey !== key) turnModel.setProperty(i, "turnKey", key);
            if (row.turnIdx !== i) turnModel.setProperty(i, "turnIdx", i);
            if (sig !== nextSigs[i] || !nextCache[i]) {
                nextCache[i] = t;
                nextSigs[i] = sig;
                turnModel.setProperty(i, "turnRev", (row.turnRev || 0) + 1);
            }
        }
        for (let i = turnModel.count; i < list.length; i++) {
            const t = list[i];
            nextCache[i] = t;
            nextSigs[i] = feed._turnSignature(t, cid, i);
            turnModel.append({
                turnKey: String((t && t.id) || (cid + "-t-" + i)),
                turnIdx: i,
                turnRev: 1
            });
        }
        while (turnModel.count > list.length) {
            turnModel.remove(turnModel.count - 1);
        }
        if (nextCache.length > list.length) nextCache.length = list.length;
        if (nextSigs.length > list.length) nextSigs.length = list.length;
        feed._turnCache = nextCache;
        feed._turnSigs = nextSigs;
    }

    function cachedTurn(idx, rev) {
        void rev;
        return (idx >= 0 && idx < feed._turnCache.length) ? feed._turnCache[idx] : null;
    }

    function jumpToBottom() {
        sticky.jumpToBottom();
    }

    function scrollToBottom() {
        feed._pendingBottomSnap = true;
        feed._snapAttempts = 0;
        sticky.jumpToBottom();
        scrollTimer.restart();
        snapWindowTimer.restart();
    }

    function scrollBy(deltaPx) {
        feed._pendingBottomSnap = false;
        snapWindowTimer.stop();
        scrollTimer.stop();
        sticky.scrollBy(deltaPx);
    }

    function scrollPage(direction) {
        feed._pendingBottomSnap = false;
        snapWindowTimer.stop();
        scrollTimer.stop();
        sticky.scrollPage(direction);
    }

    function scrollToTop() {
        feed._pendingBottomSnap = false;
        snapWindowTimer.stop();
        scrollTimer.stop();
        sticky.scrollToTop();
    }

    function copyText(text) {
        if (!text) return;
        ClipboardService.copyText(String(text));
        feed.toastRequested("Copied");
    }

    Timer {
        id: scrollTimer
        interval: 16
        onTriggered: {
            if (!feed._pendingBottomSnap) return;
            if (feed._snapAttempts >= 4) {
                feed._pendingBottomSnap = false;
                return;
            }
            feed._snapAttempts += 1;
            sticky.jumpToBottom();
        }
    }

    Timer {
        id: snapWindowTimer
        interval: 420
        onTriggered: {
            if (feed._pendingBottomSnap) sticky.jumpToBottom();
            feed._pendingBottomSnap = false;
        }
    }

    Component.onCompleted: {
        feed.syncTurnModel();
        feed.scrollToBottom();
    }
    onVisibleChanged: if (visible) feed.scrollToBottom()
    onConversationIdChanged: {
        feed.syncTurnModel();
        feed.scrollToBottom();
    }

    onNormalizedTurnsChanged: {
        const shouldFollow = feed._pendingBottomSnap || sticky.isNearBottom();
        feed.syncTurnModel();
        if (shouldFollow) feed.scrollToBottom();
    }

    ListView {
        id: turnList
        anchors.fill: parent
        topMargin: 8
        bottomMargin: 8
        leftMargin: 14
        rightMargin: 14
        spacing: 16
        clip: true
        cacheBuffer: 480
        boundsBehavior: Flickable.StopAtBounds
        model: turnModel

        onContentHeightChanged: if (feed._pendingBottomSnap && feed._snapAttempts < 4 && !scrollTimer.running) scrollTimer.restart()
        onHeightChanged: if (feed._pendingBottomSnap && feed._snapAttempts < 4 && !scrollTimer.running) scrollTimer.restart()
        onMovementStarted: {
            feed._pendingBottomSnap = false;
            snapWindowTimer.stop();
            scrollTimer.stop();
            sticky.updatePinnedFromScroll();
        }
        onMovementEnded: sticky.updatePinnedFromScroll()

        delegate: ColumnLayout {
            id: turnBlock
            required property string turnKey
            required property int turnIdx
            required property int turnRev

            readonly property var turnData: feed.cachedTurn(turnBlock.turnIdx, turnBlock.turnRev)
            readonly property bool isLatest: turnBlock.turnIdx === (turnModel.count - 1)
            readonly property bool isLiveTurn: turnBlock.isLatest && feed.isSessionLive
            readonly property string promptText: String((turnBlock.turnData && turnBlock.turnData.userPrompt) || "").trim()
            readonly property string assistantMd: {
                if (turnBlock.turnData && turnBlock.turnData.assistantOutput) return String(turnBlock.turnData.assistantOutput).trim();
                if (turnBlock.isLatest && feed.latestFallbackOutput) return feed.latestFallbackOutput;
                return "";
            }

            width: turnList.width - turnList.leftMargin - turnList.rightMargin
            spacing: 8

            // 1. User prompt pill
            Item {
                visible: turnBlock.promptText.length > 0
                Layout.fillWidth: true
                implicitHeight: userBubble.height

                TextMetrics {
                    id: promptMeasure
                    font.family: Theme.fontUI
                    font.pixelSize: 12
                    text: turnBlock.promptText
                }

                Rectangle {
                    id: userBubble
                    anchors.right: parent.right
                    width: Math.min(Math.max(52, parent.width * 0.8), Math.max(52, Math.ceil(promptMeasure.advanceWidth) + 28))
                    height: userTxt.implicitHeight + 14
                    radius: 10
                    color: Theme.alpha(Theme.textStrong, 0.14)

                    Text {
                        id: userTxt
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.leftMargin: 12
                        anchors.rightMargin: 12
                        text: turnBlock.promptText
                        color: Theme.textStrong
                        font.family: Theme.fontUI
                        font.pixelSize: 12
                        wrapMode: Text.WordWrap
                    }
                }
            }

            // 2. Thinking & process block (always above output)
            AgentLiveProcessCard {
                id: procBlock
                visible: procBlock.hasContent
                Layout.fillWidth: true
                session: turnBlock.isLatest ? feed.session : null
                turnData: turnBlock.turnData
                isLive: turnBlock.isLiveTurn
                isLatest: turnBlock.isLatest
                showSteps: feed.showSteps
                workspacePath: feed.workspacePath
                fallbackFocusGroups: (turnBlock.isLatest && feed.session) ? AgentService.asList(feed.session.focusGroups) : []
                fallbackThinking: turnBlock.isLatest ? feed.latestFallbackThinking : ""
            }

            // 3. Rich Markdown assistant reply
            AgentMarkdownView {
                visible: turnBlock.assistantMd.length > 0
                width: turnBlock.width
                Layout.fillWidth: true
                markdownText: turnBlock.assistantMd
                onCopied: msg => feed.toastRequested(msg)
            }

            // 4. Slim post-output footer
            AgentTurnSummaryCard {
                visible: !turnBlock.isLiveTurn && (turnBlock.assistantMd.length > 0 || (turnBlock.turnData && AgentService.asList(turnBlock.turnData.diffs).length > 0) || (turnBlock.isLatest && feed.session && AgentService.asList(feed.session.diffs).length > 0))
                Layout.fillWidth: true
                turnData: turnBlock.turnData
                fallbackDiffs: (turnBlock.isLatest && feed.session) ? AgentService.asList(feed.session.diffs) : []
                fallbackModelName: feed.sessionModelName
                assistantOutput: turnBlock.assistantMd
                turnIndex: turnBlock.turnIdx
                hasProcessAbove: procBlock.hasContent
                workspacePath: feed.workspacePath
                conversationId: feed.conversationId
                onRewindRequested: idx => feed.rewindRequested(idx)
                onArtifactRequested: art => feed.artifactRequested(art)
                onRevertDiffRequested: fp => feed.revertDiffRequested(fp)
                onCopyRequested: txt => feed.copyText(txt)
            }
        }

        footer: ColumnLayout {
            width: turnList.width - turnList.leftMargin - turnList.rightMargin
            spacing: 8

            // Interactive queued messages strip
            ColumnLayout {
                visible: feed.queuedMessages.length > 0
                Layout.fillWidth: true
                Layout.topMargin: turnModel.count > 0 ? 12 : 0
                spacing: 4

                Repeater {
                    model: feed.queuedMessages
                    delegate: Rectangle {
                        required property var modelData
                        required property int index
                        Layout.fillWidth: true
                        height: 26
                        radius: 7
                        color: Theme.alpha(Theme.yellow, 0.11)

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 9
                            anchors.rightMargin: 6
                            spacing: 7

                            Text {
                                text: "Queued #" + (index + 1)
                                color: Theme.yellow
                                font.family: Theme.fontIcon
                                font.pixelSize: 9
                                font.weight: Font.DemiBold
                            }

                            Text {
                                Layout.fillWidth: true
                                text: String(modelData || "")
                                color: Theme.textSecondary
                                font.family: Theme.fontUI
                                font.pixelSize: 10
                                elide: Text.ElideRight
                            }

                            Rectangle {
                                height: 17
                                radius: 4
                                implicitWidth: snTxt.implicitWidth + 10
                                color: snMouse.containsMouse ? Theme.accentTintHover : Theme.accentTint

                                Text {
                                    id: snTxt
                                    anchors.centerIn: parent
                                    text: "Send now"
                                    color: Theme.accent
                                    font.family: Theme.fontUI
                                    font.pixelSize: 9
                                }

                                MouseArea {
                                    id: snMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        AgentService.mutateQueue(feed.conversationId, "send_now", index, null, res => {
                                            if (res && res.ok) feed.toastRequested("Sent queued prompt");
                                        });
                                    }
                                }
                            }

                            Text {
                                text: "×"
                                color: delQMouse.containsMouse ? Theme.red : Theme.textMuted
                                font.family: Theme.fontUI
                                font.pixelSize: 13
                                MouseArea {
                                    id: delQMouse
                                    anchors.fill: parent
                                    anchors.margins: -3
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        AgentService.mutateQueue(feed.conversationId, "delete", index, null, null);
                                    }
                                }
                            }
                        }
                    }
                }
            }

            // Last error banner
            Rectangle {
                visible: !!(feed.session && feed.session.lastError && String(feed.session.lastError).length > 0)
                Layout.fillWidth: true
                Layout.topMargin: (turnModel.count > 0 && feed.queuedMessages.length === 0) ? 12 : 0
                radius: 7
                color: Theme.surfaceErrorBg
                implicitHeight: errTxt.implicitHeight + 14

                Rectangle {
                    anchors.left: parent.left
                    anchors.top: parent.top
                    anchors.bottom: parent.bottom
                    anchors.margins: 4
                    width: 2
                    radius: 1
                    color: Theme.redSoft
                }

                Text {
                    id: errTxt
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.leftMargin: 12
                    anchors.rightMargin: 8
                    anchors.topMargin: 7
                    text: String((feed.session && feed.session.lastError) || "")
                    color: Theme.redSoft
                    font.family: Theme.fontIcon
                    font.pixelSize: 10
                    wrapMode: Text.WordWrap
                }
            }
        }
    }
}
