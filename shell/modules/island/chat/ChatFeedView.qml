import QtQuick
import QtQuick.Layouts
import "../../../config"
import "../../../components"

// Virtualized Chat feed backed by an in-place synced ListModel + StickyScrollController.
// Hosts live streaming bubble, shared memory notice card, and error banner inside the ListView footer.
Item {
    id: feed

    property string threadId: ""
    property var messages: []
    property bool streamingForThisThread: false
    property string streamBuffer: ""
    property string streamReasoning: ""
    property double streamStartedAtMs: 0
    property double nowMs: Date.now()
    property string memoryNotice: ""
    property string errorText: ""

    property string _syncedThreadId: ""
    property bool _syncPending: false
    property bool _pendingBottomSnap: true
    property int _snapAttempts: 0

    signal copyRequested(string text, string toastMsg)
    signal toastRequested(string msg)
    signal memoryDismissed()
    signal errorDismissed()

    readonly property int colWidth: Math.max(240, msgList.width - 28)
    readonly property int maxUserW: Math.round(feed.colWidth * 0.72)
    readonly property int maxAssistW: Math.max(220, feed.colWidth - 32)
    readonly property int estimatedContentHeight: {
        const ch = Math.ceil(msgList.contentHeight);
        if (ch > 0) return ch + msgList.topMargin + msgList.bottomMargin;
        const fh = msgList.footerItem ? Math.ceil(msgList.footerItem.implicitHeight) : 0;
        return fh > 0 ? fh + msgList.topMargin + msgList.bottomMargin : 0;
    }

    ListModel {
        id: msgModel
    }

    StickyScrollController {
        id: sticky
        flickable: msgList
        threshold: 48
    }

    function syncMessagesModel() {
        const tid = String(feed.threadId || "");
        const list = Array.isArray(feed.messages) ? feed.messages : [];
        if (tid !== feed._syncedThreadId) {
            msgModel.clear();
            feed._syncedThreadId = tid;
        }
        const common = Math.min(msgModel.count, list.length);
        for (let i = 0; i < common; i++) {
            const m = list[i];
            const key = String((m && m.id) || (tid + "-m-" + i));
            const role = m ? String(m.role || "") : "";
            const content = m ? String(m.content || "") : "";
            const reasoning = (m && m.reasoning) ? String(m.reasoning) : "";
            const transcript = (m && m.transcript) ? String(m.transcript) : "";
            const samePrev = feed.sameRoleAsPrev(i);
            const row = msgModel.get(i);
            if (row.msgKey !== key) msgModel.setProperty(i, "msgKey", key);
            if (row.msgIdx !== i) msgModel.setProperty(i, "msgIdx", i);
            if (row.msgRole !== role) msgModel.setProperty(i, "msgRole", role);
            if (row.msgContent !== content) msgModel.setProperty(i, "msgContent", content);
            if (row.msgReasoning !== reasoning) msgModel.setProperty(i, "msgReasoning", reasoning);
            if (row.msgTranscript !== transcript) msgModel.setProperty(i, "msgTranscript", transcript);
            if (row.sameAsPrev !== samePrev) msgModel.setProperty(i, "sameAsPrev", samePrev);
        }
        for (let i = msgModel.count; i < list.length; i++) {
            const m = list[i];
            msgModel.append({
                msgKey: String((m && m.id) || (tid + "-m-" + i)),
                msgIdx: i,
                msgRole: m ? String(m.role || "") : "",
                msgContent: m ? String(m.content || "") : "",
                msgReasoning: (m && m.reasoning) ? String(m.reasoning) : "",
                msgTranscript: (m && m.transcript) ? String(m.transcript) : "",
                sameAsPrev: feed.sameRoleAsPrev(i)
            });
        }
        while (msgModel.count > list.length) {
            msgModel.remove(msgModel.count - 1);
        }
    }

    function msgByIndex(idx) {
        const list = Array.isArray(feed.messages) ? feed.messages : [];
        return (idx >= 0 && idx < list.length) ? list[idx] : null;
    }

    function sameRoleAsPrev(idx) {
        const list = Array.isArray(feed.messages) ? feed.messages : [];
        if (idx <= 0 || idx >= list.length) return false;
        const cur = list[idx];
        const prev = list[idx - 1];
        if (!cur || !prev) return false;
        return (cur.role === "user") === (prev.role === "user");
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

    function followIfPinned() {
        if (feed._pendingBottomSnap || sticky.isNearBottom()) {
            feed.scrollToBottom();
        }
    }

    function scrollBy(dy) {
        feed._pendingBottomSnap = false;
        snapWindowTimer.stop();
        scrollTimer.stop();
        sticky.scrollBy(dy);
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

    function _scheduleSyncAndSnap() {
        if (feed._syncPending) return;
        feed._syncPending = true;
        Qt.callLater(() => {
            if (!feed._syncPending) return;
            feed._syncPending = false;
            feed.syncMessagesModel();
            feed.scrollToBottom();
        });
    }

    onThreadIdChanged: {
        const tid = String(feed.threadId || "");
        if (tid !== feed._syncedThreadId) {
            msgModel.clear();
            feed._syncedThreadId = tid;
        }
        feed._pendingBottomSnap = true;
        feed._snapAttempts = 0;
        feed._scheduleSyncAndSnap();
    }

    onMessagesChanged: {
        feed._syncPending = false;
        const shouldFollow = feed._pendingBottomSnap || sticky.isNearBottom();
        feed.syncMessagesModel();
        if (shouldFollow) feed.scrollToBottom();
    }

    onStreamBufferChanged: feed.followIfPinned()
    onStreamReasoningChanged: feed.followIfPinned()
    onStreamingForThisThreadChanged: feed.scrollToBottom()
    function scrollToMemoryTop() {
        feed._pendingBottomSnap = false;
        snapWindowTimer.stop();
        scrollTimer.stop();
        Qt.callLater(() => {
            if (msgModel.count === 0) {
                sticky.scrollToTop();
                return;
            }
            const fy = msgList.footerItem ? msgList.footerItem.y : 0;
            const maxY = Math.max(0, msgList.contentHeight - msgList.height);
            msgList.contentY = Math.max(0, Math.min(maxY, fy - msgList.topMargin));
        });
    }

    onMemoryNoticeChanged: if (feed.memoryNotice.length > 0) feed.scrollToMemoryTop()
    onErrorTextChanged: if (feed.errorText.length > 0) feed.scrollToBottom()

    Component.onCompleted: {
        feed.syncMessagesModel();
        Qt.callLater(() => feed.scrollToBottom());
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
        interval: 650
        onTriggered: {
            if (feed._pendingBottomSnap) sticky.jumpToBottom();
            feed._pendingBottomSnap = false;
        }
    }

    clip: true

    ListView {
        id: msgList
        anchors.fill: parent
        topMargin: 12
        bottomMargin: 12
        leftMargin: 14
        rightMargin: 14
        spacing: 12
        clip: true
        cacheBuffer: 240
        boundsBehavior: Flickable.StopAtBounds
        model: msgModel

        onContentHeightChanged: if (feed._pendingBottomSnap && feed._snapAttempts < 4 && !scrollTimer.running) scrollTimer.restart()
        onHeightChanged: if (feed._pendingBottomSnap && feed._snapAttempts < 4 && !scrollTimer.running) scrollTimer.restart()
        onWidthChanged: if (feed._pendingBottomSnap && feed._snapAttempts < 4 && !scrollTimer.running) scrollTimer.restart()
        onMovementStarted: {
            feed._pendingBottomSnap = false;
            snapWindowTimer.stop();
            scrollTimer.stop();
            sticky.updatePinnedFromScroll();
        }
        onMovementEnded: sticky.updatePinnedFromScroll()

        delegate: Item {
            id: rowWrap
            required property string msgKey
            required property int msgIdx
            required property string msgRole
            required property string msgContent
            required property string msgReasoning
            required property string msgTranscript
            required property bool sameAsPrev

            width: msgList.width - msgList.leftMargin - msgList.rightMargin
            implicitHeight: msgItem.implicitHeight + (rowWrap.sameAsPrev ? -8 : 0)
            height: Math.max(16, implicitHeight)

            ChatMessageDelegate {
                id: msgItem
                anchors.left: parent.left
                anchors.right: parent.right
                y: rowWrap.sameAsPrev ? -8 : 0
                msgRole: rowWrap.msgRole
                msgContent: rowWrap.msgContent
                msgReasoning: rowWrap.msgReasoning
                msgTranscript: rowWrap.msgTranscript
                sameAsPrev: rowWrap.sameAsPrev
                maxUserW: feed.maxUserW
                maxAssistW: feed.maxAssistW
                onCopyRequested: (text, toastMsg) => feed.copyRequested(text, toastMsg)
                onToastRequested: msg => feed.toastRequested(msg)
            }
        }

        footer: ColumnLayout {
            readonly property bool hasFooterItems: feed.streamingForThisThread
                || feed.memoryNotice.length > 0
                || feed.errorText.length > 0
            width: msgList.width - msgList.leftMargin - msgList.rightMargin
            spacing: 12

            Item {
                visible: parent.hasFooterItems && msgModel.count > 0
                Layout.preferredHeight: 0
            }

            ChatStreamingCard {
                Layout.fillWidth: true
                Layout.topMargin: msgModel.count > 0 ? 12 : 0
                active: feed.streamingForThisThread
                bufferText: feed.streamBuffer
                reasoningText: feed.streamReasoning
                streamStartedAtMs: feed.streamStartedAtMs
                nowMs: feed.nowMs
                maxAssistW: feed.maxAssistW
                onToastRequested: msg => feed.toastRequested(msg)
            }

            // Shared Memory Notice Card
            Rectangle {
                visible: feed.memoryNotice.length > 0
                Layout.fillWidth: true
                Layout.topMargin: (msgModel.count > 0 && !feed.streamingForThisThread) ? 12 : 0
                radius: 10
                color: Theme.surfaceNoticeBg
                implicitHeight: memRow.implicitHeight + 18

                Rectangle {
                    anchors.left: parent.left
                    anchors.top: parent.top
                    anchors.bottom: parent.bottom
                    anchors.margins: 4
                    width: 2
                    radius: 1
                    color: Theme.accent
                }

                RowLayout {
                    id: memRow
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.topMargin: 9
                    anchors.leftMargin: 13
                    anchors.rightMargin: 9
                    spacing: 10

                    Rectangle {
                        Layout.alignment: Qt.AlignTop
                        width: 24
                        height: 24
                        radius: 7
                        color: Theme.accentTint

                        Text {
                            anchors.centerIn: parent
                            text: "󰍩"
                            color: Theme.accent
                            font.family: Theme.fontIcon
                            font.pixelSize: 11
                        }
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 3

                        Text {
                            text: "Shared Memory"
                            color: Theme.textNoticeTitle
                            font.family: Theme.fontUI
                            font.pixelSize: 12
                            font.weight: Font.DemiBold
                        }

                        Text {
                            Layout.fillWidth: true
                            text: feed.memoryNotice
                            textFormat: Text.PlainText
                            color: Theme.textNoticeBody
                            wrapMode: Text.WordWrap
                            font.family: Theme.fontUI
                            font.pixelSize: 12
                            lineHeight: 1.42
                        }
                    }

                    RowLayout {
                        Layout.alignment: Qt.AlignTop
                        spacing: 2

                        Rectangle {
                            width: 22
                            height: 22
                            radius: 5
                            color: memCopyMouse.containsMouse ? Theme.surfaceChip : "transparent"

                            Text {
                                anchors.centerIn: parent
                                text: "󰆏"
                                color: memCopyMouse.containsMouse ? Theme.textPrimary : Theme.textMuted
                                font.family: Theme.fontIcon
                                font.pixelSize: 11
                            }

                            MouseArea {
                                id: memCopyMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: feed.copyRequested(feed.memoryNotice, "Copied memory")
                            }
                        }

                        Rectangle {
                            width: 22
                            height: 22
                            radius: 5
                            color: memCloseMouse.containsMouse ? Theme.surfaceChip : "transparent"

                            Text {
                                anchors.centerIn: parent
                                text: "×"
                                color: memCloseMouse.containsMouse ? Theme.textPrimary : Theme.textMuted
                                font.family: Theme.fontUI
                                font.pixelSize: 13
                            }

                            MouseArea {
                                id: memCloseMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: feed.memoryDismissed()
                            }
                        }
                    }
                }
            }

            // Error Banner (height-capped & copyable)
            Rectangle {
                visible: feed.errorText.length > 0
                Layout.fillWidth: true
                Layout.topMargin: (msgModel.count > 0 && !feed.streamingForThisThread && feed.memoryNotice.length === 0) ? 12 : 0
                radius: 10
                color: Theme.surfaceErrorBg
                implicitHeight: errCol.implicitHeight + 16

                Rectangle {
                    anchors.left: parent.left
                    anchors.top: parent.top
                    anchors.bottom: parent.bottom
                    anchors.margins: 4
                    width: 2
                    radius: 1
                    color: Theme.redSoft
                }

                ColumnLayout {
                    id: errCol
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.topMargin: 8
                    anchors.leftMargin: 13
                    anchors.rightMargin: 9
                    spacing: 4

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 6

                        Text {
                            text: "Request failed"
                            color: Theme.textErrorTitle
                            font.family: Theme.fontUI
                            font.pixelSize: 11
                            font.weight: Font.DemiBold
                        }

                        Item { Layout.fillWidth: true }

                        Rectangle {
                            height: 18
                            radius: 5
                            implicitWidth: errCopyLbl.implicitWidth + 10
                            color: errCopyMouse.containsMouse ? Theme.dangerTint : "transparent"

                            Text {
                                id: errCopyLbl
                                anchors.centerIn: parent
                                text: "Copy"
                                color: errCopyMouse.containsMouse ? Theme.textPrimary : Theme.textErrorAction
                                font.family: Theme.fontUI
                                font.pixelSize: 10
                                font.weight: Font.Medium
                            }

                            MouseArea {
                                id: errCopyMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: feed.copyRequested(feed.errorText, "Copied error")
                            }
                        }

                        Rectangle {
                            width: 18
                            height: 18
                            radius: 5
                            color: errDismissMouse.containsMouse ? Theme.dangerTint : "transparent"

                            Text {
                                anchors.centerIn: parent
                                text: "×"
                                color: errDismissMouse.containsMouse ? Theme.textPrimary : Theme.textErrorAction
                                font.family: Theme.fontUI
                                font.pixelSize: 12
                            }

                            MouseArea {
                                id: errDismissMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: feed.errorDismissed()
                            }
                        }
                    }

                    Flickable {
                        id: errFlick
                        Layout.fillWidth: true
                        Layout.preferredHeight: Math.min(160, Math.max(16, errTxt.contentHeight))
                        contentWidth: width
                        contentHeight: errTxt.contentHeight
                        clip: true
                        boundsBehavior: Flickable.StopAtBounds

                        TextEdit {
                            id: errTxt
                            width: errFlick.width
                            readOnly: true
                            selectByMouse: true
                            wrapMode: TextEdit.Wrap
                            textFormat: TextEdit.PlainText
                            text: feed.errorText
                            color: Theme.textErrorBody
                            selectionColor: Theme.dangerTintHover
                            selectedTextColor: Theme.textPrimary
                            font.family: Theme.fontIcon
                            font.pixelSize: 10
                        }
                    }
                }
            }
        }
    }
}
