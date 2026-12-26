import QtQuick
import QtQuick.Layouts
import Quickshell
import "../../../config"
import "../../../services"

// Scrollable AGY conversation feed with detailed live process progress,
// end-of-turn summary cards with inline diffs & code undo, and interactive queue.
Item {
    id: feed

    property var session: null
    property bool showSteps: false
    property bool _pendingBottomSnap: true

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

    readonly property var normalizedTurns: {
        if (!feed.session) return [];
        const raw = NovaDaemon.asList(feed.session.turns);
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
            focusGroups: NovaDaemon.asList(feed.session.focusGroups),
            diffs: NovaDaemon.asList(feed.session.diffs),
            artifacts: NovaDaemon.asList(feed.session.artifacts),
            questionExchanges: NovaDaemon.asList(feed.session.questionExchanges),
            startedAt: feed.session.startedAt || null,
            completedAt: feed.isSessionLive ? null : (feed.session.updatedAt || null),
            isActive: feed.isSessionLive
        }];
    }

    readonly property var queuedMessages: feed.session ? NovaDaemon.asList(feed.session.queuedMessages) : []
    readonly property string conversationId: feed.session ? String(feed.session.conversationId || "") : ""
    readonly property string workspacePath: feed.session ? String(feed.session.workspacePath || NovaDaemon.effectiveWorkspacePath) : NovaDaemon.effectiveWorkspacePath

    function jumpToBottom() {
        const maxY = Math.max(0, flick.contentHeight - flick.height);
        if (flick.contentY !== maxY) flick.contentY = maxY;
    }

    function scrollToBottom() {
        feed._pendingBottomSnap = true;
        feed.jumpToBottom();
        scrollTimer.restart();
        snapWindowTimer.restart();
    }

    function scrollBy(deltaPx) {
        feed._pendingBottomSnap = false;
        snapWindowTimer.stop();
        scrollTimer.stop();
        const maxY = Math.max(0, flick.contentHeight - flick.height);
        flick.contentY = Math.max(0, Math.min(maxY, flick.contentY + deltaPx));
    }

    function scrollPage(direction) {
        const step = Math.max(120, Math.round(flick.height * 0.8));
        feed.scrollBy(direction * step);
    }

    function scrollToTop() {
        feed._pendingBottomSnap = false;
        snapWindowTimer.stop();
        scrollTimer.stop();
        flick.contentY = 0;
    }

    function copyText(text) {
        if (!text) return;
        Quickshell.execDetached(["sh", "-c", "printf '%s' \"$1\" | wl-copy", "_", String(text)]);
        feed.toastRequested("Copied");
    }

    Timer {
        id: scrollTimer
        interval: 40
        onTriggered: {
            if (feed._pendingBottomSnap) feed.jumpToBottom();
        }
    }

    Timer {
        id: snapWindowTimer
        interval: 420
        onTriggered: {
            if (feed._pendingBottomSnap) feed.jumpToBottom();
            feed._pendingBottomSnap = false;
        }
    }

    Component.onCompleted: feed.scrollToBottom()
    onVisibleChanged: if (visible) feed.scrollToBottom()
    onConversationIdChanged: feed.scrollToBottom()

    onNormalizedTurnsChanged: {
        if (feed._pendingBottomSnap || (flick.contentHeight - flick.height - flick.contentY) <= 48) {
            feed.scrollToBottom();
        }
    }

    Flickable {
        id: flick
        anchors.fill: parent
        clip: true
        contentWidth: width
        contentHeight: Math.max(height, feedCol.implicitHeight + 16)
        boundsBehavior: Flickable.StopAtBounds
        onContentHeightChanged: if (feed._pendingBottomSnap) feed.jumpToBottom()
        onHeightChanged: if (feed._pendingBottomSnap) feed.jumpToBottom()
        onMovementStarted: {
            feed._pendingBottomSnap = false;
            snapWindowTimer.stop();
            scrollTimer.stop();
        }

        ColumnLayout {
            id: feedCol
            width: flick.width - 28
            x: 14
            y: 8
            spacing: 16

            Repeater {
                model: feed.normalizedTurns
                delegate: ColumnLayout {
                    id: turnBlock
                    required property var modelData
                    required property int index
                    readonly property bool isLatest: index === feed.normalizedTurns.length - 1
                    readonly property bool isLiveTurn: isLatest && feed.isSessionLive
                    readonly property string promptText: String((modelData && modelData.userPrompt) || "").trim()
                    readonly property string assistantMd: {
                        if (modelData && modelData.assistantOutput) return String(modelData.assistantOutput).trim();
                        if (isLatest && feed.session && feed.session.latestOutput) return String(feed.session.latestOutput).trim();
                        return "";
                    }

                    Layout.fillWidth: true
                    spacing: 8

                    // 1. User prompt pill (right-aligned borderless soft frosted pill)
                    Item {
                        visible: turnBlock.promptText.length > 0
                        Layout.fillWidth: true
                        implicitHeight: userBubble.height

                        Rectangle {
                            id: userBubble
                            anchors.right: parent.right
                            width: Math.min(parent.width * 0.8, userTxt.implicitWidth + 24)
                            height: userTxt.implicitHeight + 14
                            radius: 10
                            color: "#3a313244"

                            Text {
                                id: userTxt
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.verticalCenter: parent.verticalCenter
                                anchors.leftMargin: 12
                                anchors.rightMargin: 12
                                text: turnBlock.promptText
                                color: "#bcc4de"
                                font.family: Theme.fontUI
                                font.pixelSize: 12
                                wrapMode: Text.WordWrap
                            }
                        }
                    }

                    // 2. Clean borderless AGY-style thinking & process block (ALWAYS ABOVE output)
                    AgentLiveProcessCard {
                        id: procBlock
                        visible: procBlock.hasContent
                        Layout.fillWidth: true
                        session: feed.session
                        turnData: turnBlock.modelData
                        isLive: turnBlock.isLiveTurn
                        isLatest: turnBlock.isLatest
                        showSteps: feed.showSteps
                        workspacePath: feed.workspacePath
                        fallbackFocusGroups: (turnBlock.isLatest && feed.session) ? NovaDaemon.asList(feed.session.focusGroups) : []
                        fallbackThinking: (turnBlock.isLatest && feed.session && feed.session.latestThinking) ? String(feed.session.latestThinking) : ""
                    }

                    // 3. Rich HTML Markdown assistant reply (soft prose, readable soft-blue links, borderless tables & code cards)
                    AgentMarkdownView {
                        visible: turnBlock.assistantMd.length > 0
                        Layout.fillWidth: true
                        markdownText: turnBlock.assistantMd
                        onCopied: msg => feed.toastRequested(msg)
                    }

                    // 4. Slim post-output footer (changed files with inline Diff & Undo, artifacts, quiet actions)
                    AgentTurnSummaryCard {
                        visible: !turnBlock.isLiveTurn && (turnBlock.assistantMd.length > 0 || (turnBlock.modelData && NovaDaemon.asList(turnBlock.modelData.diffs).length > 0) || (turnBlock.isLatest && feed.session && NovaDaemon.asList(feed.session.diffs).length > 0))
                        Layout.fillWidth: true
                        turnData: turnBlock.modelData
                        fallbackDiffs: (turnBlock.isLatest && feed.session) ? NovaDaemon.asList(feed.session.diffs) : []
                        fallbackModelName: (feed.session && feed.session.modelName) ? String(feed.session.modelName) : ""
                        assistantOutput: turnBlock.assistantMd
                        turnIndex: turnBlock.index
                        hasProcessAbove: procBlock.hasContent
                        workspacePath: feed.workspacePath
                        conversationId: feed.conversationId
                        onRewindRequested: idx => feed.rewindRequested(idx)
                        onArtifactRequested: art => feed.artifactRequested(art)
                        onRevertDiffRequested: fp => feed.revertDiffRequested(fp)
                        onCopyRequested: txt => feed.copyText(txt)
                    }
                }
            }

            // Interactive queued messages strip (borderless)
            ColumnLayout {
                visible: feed.queuedMessages.length > 0
                Layout.fillWidth: true
                spacing: 4

                Repeater {
                    model: feed.queuedMessages
                    delegate: Rectangle {
                        required property var modelData
                        required property int index
                        Layout.fillWidth: true
                        height: 26
                        radius: 7
                        color: "#1cf9e2af"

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
                                color: snMouse.containsMouse ? "#3889b4fa" : "#2289b4fa"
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
                                        NovaDaemon.mutateQueue(feed.conversationId, "send_now", index, null, res => {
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
                                        NovaDaemon.mutateQueue(feed.conversationId, "delete", index, null, null);
                                    }
                                }
                            }
                        }
                    }
                }
            }

            // Last error banner (borderless subtle tint + thin left accent bar)
            Rectangle {
                visible: !!(feed.session && feed.session.lastError && String(feed.session.lastError).length > 0)
                Layout.fillWidth: true
                radius: 7
                color: "#1ef38ba8"
                implicitHeight: errTxt.implicitHeight + 14

                Rectangle {
                    anchors.left: parent.left
                    anchors.top: parent.top
                    anchors.bottom: parent.bottom
                    anchors.margins: 4
                    width: 2
                    radius: 1
                    color: "#e68ba4"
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
                    color: "#e68ba4"
                    font.family: Theme.fontIcon
                    font.pixelSize: 10
                    wrapMode: Text.WordWrap
                }
            }
        }
    }
}
