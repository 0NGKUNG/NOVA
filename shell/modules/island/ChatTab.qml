import QtQuick
import QtQuick.Layouts
import "../../config"
import "../../services"
import "chat"
import "agents"

// Slim Chat tab coordinator delegating UI to modular chat/ components:
//   - ChatTopBar (thread-scoped streaming dot via ChatService.streamingThreadId)
//   - ChatFeedView (virtualized ListView + in-place diffed ListModel + StickyScrollController)
//   - ChatHistoryDrawer (SearchableDrawer) + AgentSlashDrawer
//   - ChatComposerDock (IslandComposerFrame)
Item {
    id: root

    property bool historyOpen: false
    property bool slashMenuOpen: false
    property string slashFilter: ""
    property int slashSelectedIndex: 0
    property int barFocusIndex: 0
    property string toastText: ""
    property double streamStartedAtMs: 0
    property double nowMs: Date.now()
    property bool _suppressSlash: false

    readonly property var allThreadsList: ChatService.chatThreads || []
    readonly property var threadsList: {
        const all = root.allThreadsList;
        const open = ChatService.openChatTabIds || ({});
        const out = [];
        for (let i = 0; i < all.length; i++) {
            const t = all[i];
            if (t && open[t.id] === true) out.push(t);
        }
        return out;
    }
    readonly property string activeThreadId: (ChatService.activeThread && ChatService.activeThread.id)
        ? String(ChatService.activeThread.id)
        : ""
    readonly property bool isActiveLiveThread: topBar.isLiveThread(ChatService.activeThread)
    readonly property bool streamingForActiveThread: ChatService.chatStreaming
        && (ChatService.streamingThreadId === "" || ChatService.streamingThreadId === root.activeThreadId)
    readonly property string activeThreadModel: {
        const msgs = root.threadMessages;
        for (let i = msgs.length - 1; i >= 0; i--) {
            if (msgs[i] && msgs[i].role === "assistant" && msgs[i].model) {
                return String(msgs[i].model);
            }
        }
        return (ChatService.activeThread && ChatService.activeThread.model)
            ? String(ChatService.activeThread.model)
            : "";
    }
    readonly property var threadMessages: (ChatService.activeThread && Array.isArray(ChatService.activeThread.messages))
        ? ChatService.activeThread.messages
        : []
    readonly property bool hasMessagesOrState: root.threadMessages.length > 0
        || root.streamingForActiveThread
        || ChatService.chatError.length > 0
        || ChatService.memoryNotice.length > 0
        || VoiceService.voiceState === "recording"
        || VoiceService.voiceState === "transcribing"

    readonly property var slashCatalog: [
        { id: "record",   badge: "Voice",  desc: "Toggle voice recording (speech to text)" },
        { id: "stop",     badge: "Voice",  desc: "Stop active recording or reply stream" },
        { id: "cancel",   badge: "Voice",  desc: "Cancel recording without transcribing" },
        { id: "memory",   badge: "Memory", desc: "Show shared memory across Chat & Live" },
        { id: "remember", badge: "Memory", desc: "Save a fact: /remember <fact>" },
        { id: "forget",   badge: "Memory", desc: "Remove matching memory: /forget <word>" },
        { id: "new",      badge: "Chat",   desc: "Start a new chat" },
        { id: "history",  badge: "Chat",   desc: "Open or close chat history" },
        { id: "delete",   badge: "Chat",   desc: "Delete current chat" }
    ]

    readonly property var filteredSlashItems: {
        const q = String(root.slashFilter || "").trim().toLowerCase();
        if (!q) return root.slashCatalog;
        const out = [];
        for (let i = 0; i < root.slashCatalog.length; i++) {
            const item = root.slashCatalog[i];
            if (item.id.indexOf(q) !== -1 || item.desc.toLowerCase().indexOf(q) !== -1 || item.badge.toLowerCase().indexOf(q) !== -1) {
                out.push(item);
            }
        }
        return out;
    }

    readonly property bool anyDrawerOpen: root.historyOpen || root.slashMenuOpen

    readonly property int maxHeight: 460
    readonly property bool chatStarted: root.threadMessages.length > 0 || root.streamingForActiveThread
    readonly property int preferredWidth: 920
    readonly property int preferredHeight: {
        const chrome = topBar.height + composerDock.implicitHeight
            + (pendingAttBar.visible ? pendingAttBar.implicitHeight : 0)
            + (root.anyDrawerOpen ? inlineDrawer.implicitHeight : 0);
        if (root.chatStarted) return root.maxHeight;
        if (!root.hasMessagesOrState) return Math.min(root.maxHeight, chrome);
        return Math.min(root.maxHeight, chrome + feedView.estimatedContentHeight);
    }

    implicitWidth: root.preferredWidth
    implicitHeight: root.preferredHeight

    function showToast(msg) {
        root.toastText = String(msg || "");
        if (root.toastText.length > 0) toastTimer.restart();
    }

    function copyText(str, label) {
        const s = String(str || "");
        if (!s) return;
        ClipboardService.copyText(s);
        root.showToast(label || "Copied");
    }

    function syncBarFocusToActive() {
        for (let i = 0; i < root.threadsList.length; i++) {
            if (root.threadsList[i] && root.threadsList[i].id === root.activeThreadId) {
                root.barFocusIndex = i;
                topBar.ensureVisibleBarSlot(i);
                return;
            }
        }
        root.barFocusIndex = topBar.slotNew;
    }

    function openHistoryDrawer() {
        root.slashMenuOpen = false;
        root.slashFilter = "";
        root.historyOpen = true;
        IslandState.navZone = "content";
        Qt.callLater(() => historyDrawer.focusDrawer());
    }

    function closeHistoryDrawer() {
        root.historyOpen = false;
        Qt.callLater(() => composerDock.focusInput(""));
    }

    function toggleHistoryDrawer() {
        if (root.historyOpen) root.closeHistoryDrawer();
        else root.openHistoryDrawer();
    }

    function selectChatThread(id) {
        if (!id) return;
        ChatService.selectThread(id);
        root.historyOpen = false;
        root.slashMenuOpen = false;
        root.syncBarFocusToActive();
        Qt.callLater(() => {
            feedView.scrollToBottom();
            composerDock.focusInput("");
        });
    }

    function startNewChatThread() {
        root.historyOpen = false;
        root.slashMenuOpen = false;
        root.slashFilter = "";
        ChatService.memoryNotice = "";
        ChatService.createNewThread();
        root.showToast("New chat");
        Qt.callLater(() => {
            root.syncBarFocusToActive();
            composerDock.focusInput("");
        });
    }

    function stepThreadRelative(delta) {
        const list = root.threadsList;
        if (list.length === 0) return;
        let idx = 0;
        for (let i = 0; i < list.length; i++) {
            if (list[i] && list[i].id === root.activeThreadId) {
                idx = i;
                break;
            }
        }
        const nextIdx = (idx + delta + list.length) % list.length;
        if (list[nextIdx] && list[nextIdx].id !== undefined) {
            root.selectChatThread(list[nextIdx].id);
        }
    }

    // ── External Island Contracts ──
    function activateSubTab() {
        const idx = root.barFocusIndex;
        if (idx === topBar.slotNew) { root.startNewChatThread(); return true; }
        if (idx === topBar.slotHistory) { root.toggleHistoryDrawer(); return true; }
        if (idx >= 0 && idx < root.threadsList.length && root.threadsList[idx]) {
            root.selectChatThread(root.threadsList[idx].id);
            return true;
        }
        return false;
    }

    function focusContent(ch) {
        if (IslandState.navZone === "sub" && (!ch || ch.length === 0)) {
            if (root.activateSubTab()) return;
        }
        if (root.historyOpen && (!ch || ch.length === 0)) {
            historyDrawer.focusDrawer();
            return;
        }
        composerDock.focusInput(ch || "");
    }

    function handleEscape() {
        if (root.slashMenuOpen) {
            root.slashMenuOpen = false;
            root.slashFilter = "";
            Qt.callLater(() => composerDock.focusInput(""));
            return true;
        }
        if (root.historyOpen) {
            root.closeHistoryDrawer();
            return true;
        }
        if (ChatService.memoryNotice.length > 0) {
            ChatService.memoryNotice = "";
            Qt.callLater(() => composerDock.focusInput(""));
            return true;
        }
        return false;
    }

    function stepSubTab(delta) {
        const total = topBar.totalSlots;
        if (total <= 0) return;
        const next = Math.max(0, Math.min(total - 1, root.barFocusIndex + delta));
        root.barFocusIndex = next;
        topBar.ensureVisibleBarSlot(next);
    }

    // ── Prompt & Slash Command Execution ──
    function executeSlashItem(item) {
        if (item && item.id) root.runSlashCommand(String(item.id));
    }

    function runSlashCommand(cmdId, arg) {
        const cleanArg = String(arg || "").trim();
        root.slashMenuOpen = false;
        root.slashFilter = "";

        if ((cmdId === "remember" || cmdId === "forget") && !cleanArg) {
            root._suppressSlash = true;
            composerDock.setInputText("/" + cmdId + " ");
            root._suppressSlash = false;
            Qt.callLater(() => composerDock.focusInput(""));
            return;
        }

        root._suppressSlash = true;
        composerDock.setInputText("");
        root._suppressSlash = false;

        if (cmdId === "record") {
            VoiceService.toggleVoiceDictation();
        } else if (cmdId === "stop") {
            if (VoiceService.voiceState === "recording") VoiceService.toggleVoiceDictation();
            else if (ChatService.chatStreaming) ChatService.stopChat();
        } else if (cmdId === "cancel") {
            VoiceService.cancelVoiceActive();
        } else if (cmdId === "memory") {
            ChatService.showMemory();
            Qt.callLater(() => feedView.scrollToMemoryTop());
        } else if (cmdId === "remember") {
            ChatService.rememberFact(cleanArg);
            root.showToast("Saved memory");
            Qt.callLater(() => feedView.scrollToBottom());
        } else if (cmdId === "forget") {
            ChatService.forgetMemory(cleanArg);
            root.showToast("Updated memory");
            Qt.callLater(() => feedView.scrollToBottom());
        } else if (cmdId === "new") {
            root.startNewChatThread();
            return;
        } else if (cmdId === "history") {
            root.toggleHistoryDrawer();
            return;
        } else if (cmdId === "delete") {
            if (ChatService.activeThread && ChatService.activeThread.id !== "draft-thread") {
                ChatService.deleteThread(ChatService.activeThread.id);
                root.showToast("Deleted chat");
            }
        }
        Qt.callLater(() => composerDock.focusInput(""));
    }

    function sendCurrentPrompt() {
        const txt = composerDock.inputText.trim();
        if (!txt) return;

        if (txt.indexOf("/") === 0) {
            const firstSpace = txt.indexOf(" ");
            const cmd = (firstSpace === -1 ? txt.slice(1) : txt.slice(1, firstSpace)).toLowerCase();
            const arg = firstSpace === -1 ? "" : txt.slice(firstSpace + 1).trim();
            for (let i = 0; i < root.slashCatalog.length; i++) {
                if (root.slashCatalog[i].id === cmd) {
                    root.runSlashCommand(cmd, arg);
                    return;
                }
            }
        }

        if (ChatService.chatStreaming) return;
        root.historyOpen = false;
        root.slashMenuOpen = false;
        root.slashFilter = "";
        ChatService.memoryNotice = "";
        // Preserve active custom/live thread persona; only default when empty.
        if (!ChatService.chatPersonaId || ChatService.chatPersonaId.trim().length === 0) {
            ChatService.chatPersonaId = "general";
        }
        ChatService.sendChatMessage(txt);
        root._suppressSlash = true;
        composerDock.setInputText("");
        root._suppressSlash = false;
        feedView.scrollToBottom();
    }

    function handleComposerTextEdited(text) {
        if (root._suppressSlash) return;
        if (text.indexOf("/") === 0 && text.indexOf(" ") === -1 && text.indexOf("\n") === -1) {
            root.historyOpen = false;
            root.slashFilter = text.slice(1);
            root.slashMenuOpen = true;
            root.slashSelectedIndex = 0;
        } else {
            root.slashMenuOpen = false;
            root.slashFilter = "";
        }
    }

    function handleComposerKey(event) {
        // Ctrl shortcuts (Alt+1..7 handled globally by NovaIsland Shortcut router)
        if ((event.modifiers & Qt.ControlModifier) && !(event.modifiers & Qt.AltModifier)) {
            const tIdx = event.key - Qt.Key_1;
            if (tIdx >= 0 && tIdx < 9 && tIdx < root.threadsList.length) {
                root.selectChatThread(root.threadsList[tIdx].id);
                event.accepted = true;
                return;
            }
            if (event.key === Qt.Key_N) { root.startNewChatThread(); event.accepted = true; return; }
            if (event.key === Qt.Key_W) {
                if (root.activeThreadId) {
                    ChatService.closeChatTab(root.activeThreadId);
                    root.showToast("Closed tab · saved in History");
                }
                event.accepted = true;
                return;
            }
            if (event.key === Qt.Key_Left) { root.stepThreadRelative(-1); event.accepted = true; return; }
            if (event.key === Qt.Key_Right) { root.stepThreadRelative(1); event.accepted = true; return; }
            if (event.key === Qt.Key_Up) { feedView.scrollBy(-96); event.accepted = true; return; }
            if (event.key === Qt.Key_Down) { feedView.scrollBy(96); event.accepted = true; return; }
            if (event.key === Qt.Key_PageUp) { feedView.scrollPage(-1); event.accepted = true; return; }
            if (event.key === Qt.Key_PageDown) { feedView.scrollPage(1); event.accepted = true; return; }
            if (event.key === Qt.Key_Home) { feedView.scrollToTop(); event.accepted = true; return; }
            if (event.key === Qt.Key_End) { feedView.scrollToBottom(); event.accepted = true; return; }
        }

        if (event.key === Qt.Key_Escape && root.handleEscape()) {
            event.accepted = true;
            return;
        }

        // Slash menu keyboard navigation
        if (root.slashMenuOpen && root.filteredSlashItems.length > 0) {
            if (event.key === Qt.Key_Up) {
                root.slashSelectedIndex = (root.slashSelectedIndex - 1 + root.filteredSlashItems.length) % root.filteredSlashItems.length;
                event.accepted = true;
                return;
            }
            if (event.key === Qt.Key_Down) {
                root.slashSelectedIndex = (root.slashSelectedIndex + 1) % root.filteredSlashItems.length;
                event.accepted = true;
                return;
            }
            if (event.key === Qt.Key_Tab) {
                root._suppressSlash = true;
                composerDock.setInputText("/" + root.filteredSlashItems[root.slashSelectedIndex].id + " ");
                root._suppressSlash = false;
                root.slashMenuOpen = false;
                root.slashFilter = "";
                event.accepted = true;
                return;
            }
            if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                root.runSlashCommand(root.filteredSlashItems[root.slashSelectedIndex].id);
                event.accepted = true;
                return;
            }
        }

        if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
            if (event.modifiers & Qt.ShiftModifier) return;
            root.sendCurrentPrompt();
            event.accepted = true;
            return;
        }

        if (event.key === Qt.Key_Left && composerDock.inputText.length === 0) {
            IslandState.stepMainTab(-1);
            event.accepted = true;
            return;
        }
        if (event.key === Qt.Key_Right && composerDock.inputText.length === 0) {
            IslandState.stepMainTab(1);
            event.accepted = true;
            return;
        }
        if (event.key === Qt.Key_Up && composerDock.inputItem.cursorPosition === 0) {
            root.syncBarFocusToActive();
            IslandState.navZone = "sub";
            event.accepted = true;
            return;
        }
    }

    Timer {
        id: toastTimer
        interval: 2200
        onTriggered: root.toastText = ""
    }

    Timer {
        id: focusTimer
        interval: 20
        onTriggered: {
            if (IslandState.open && IslandState.activeTab === "chat" && IslandState.navZone === "content") {
                if (root.historyOpen) historyDrawer.focusDrawer();
                else composerDock.focusInput("");
                feedView.scrollToBottom();
            }
        }
    }

    Timer {
        id: liveClockTimer
        interval: 250
        repeat: true
        running: root.visible && ChatService.chatStreaming
        onTriggered: root.nowMs = Date.now()
    }

    Component.onCompleted: {
        focusTimer.restart();
        root.syncBarFocusToActive();
        feedView.scrollToBottom();
        if (ChatService.chatStreaming) {
            root.streamStartedAtMs = Date.now();
            root.nowMs = root.streamStartedAtMs;
        }
        if (VoiceService.pendingVoiceDraft.length > 0) {
            const draft = VoiceService.pendingVoiceDraft;
            VoiceService.pendingVoiceDraft = "";
            root._suppressSlash = true;
            const cur = composerDock.inputText.trim();
            composerDock.setInputText(cur.length > 0 ? (cur + " " + draft) : draft);
            root._suppressSlash = false;
            if (IslandState.open && IslandState.activeTab === "chat") {
                Qt.callLater(() => composerDock.focusInput(""));
            }
        }
    }

    onActiveThreadIdChanged: {
        root.syncBarFocusToActive();
        feedView.scrollToBottom();
    }

    Connections {
        target: IslandState
        function onOpenSerialChanged() {
            if (IslandState.activeTab === "chat") focusTimer.restart();
        }
    }

    Connections {
        target: ChatService
        function onChatStreamingChanged() {
            if (ChatService.chatStreaming) {
                root.streamStartedAtMs = Date.now();
                root.nowMs = root.streamStartedAtMs;
            }
        }
    }

    Connections {
        target: VoiceService
        function onVoiceTranscriptReady(text) {
            const clean = String(text || "").trim();
            if (!clean) return;
            VoiceService.pendingVoiceDraft = "";
            root._suppressSlash = true;
            const cur = composerDock.inputText.trim();
            composerDock.setInputText(cur.length > 0 ? (cur + " " + clean) : clean);
            root._suppressSlash = false;
            // Only claim keyboard focus when the Chat tab is actively open.
            if (IslandState.open && IslandState.activeTab === "chat") {
                composerDock.focusInput("");
            }
        }
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: 0

        ChatTopBar {
            id: topBar
            threads: root.threadsList
            activeThreadId: root.activeThreadId
            activeIsLive: root.isActiveLiveThread
            streaming: ChatService.chatStreaming
            streamingThreadId: ChatService.streamingThreadId
            barFocused: IslandState.navZone === "sub"
            barFocusIndex: root.barFocusIndex
            historyOpen: root.historyOpen
            toastText: root.toastText
            onThreadSelected: id => root.selectChatThread(id)
            onThreadClosed: id => {
                ChatService.closeChatTab(id);
                root.showToast("Closed tab · saved in History");
            }
            onNewClicked: root.startNewChatThread()
            onHistoryToggled: root.toggleHistoryDrawer()
        }

        ChatFeedView {
            id: feedView
            visible: root.hasMessagesOrState
            Layout.fillWidth: true
            Layout.fillHeight: true
            threadId: root.activeThreadId
            messages: root.threadMessages
            streamingForThisThread: root.streamingForActiveThread
            streamBuffer: ChatService.chatStreamBuffer
            streamReasoning: ChatService.chatStreamReasoning
            streamStartedAtMs: root.streamStartedAtMs
            nowMs: root.nowMs
            memoryNotice: ChatService.memoryNotice
            errorText: ChatService.chatError
            onCopyRequested: (text, toastMsg) => root.copyText(text, toastMsg)
            onToastRequested: msg => root.showToast(msg)
            onMemoryDismissed: ChatService.memoryNotice = ""
            onErrorDismissed: ChatService.chatError = ""
        }

        // Flush Inline Drawers
        Item {
            id: inlineDrawer
            visible: root.anyDrawerOpen
            Layout.fillWidth: true
            Layout.preferredHeight: inlineDrawer.implicitHeight
            Layout.maximumHeight: 260
            clip: true
            implicitHeight: {
                if (root.historyOpen) return Math.max(48, historyDrawer.implicitHeight + 12);
                if (root.slashMenuOpen) return Math.max(48, slashDrawer.implicitHeight + 12);
                return 0;
            }

            Rectangle {
                anchors.top: parent.top
                anchors.left: parent.left
                anchors.right: parent.right
                height: 1
                color: Theme.surfaceDivider
            }

            ChatHistoryDrawer {
                id: historyDrawer
                visible: root.historyOpen
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.bottom: parent.bottom
                anchors.topMargin: 6
                anchors.bottomMargin: 6
                anchors.leftMargin: 8
                anchors.rightMargin: 8
                allThreads: root.allThreadsList
                activeThreadId: root.activeThreadId
                onThreadSelected: id => root.selectChatThread(id)
                onThreadDeleted: id => {
                    root.showToast("Deleted chat");
                    ChatService.deleteThread(id);
                }
                onCloseRequested: root.closeHistoryDrawer()
            }

            AgentSlashDrawer {
                id: slashDrawer
                visible: root.slashMenuOpen && !root.historyOpen
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.bottom: parent.bottom
                anchors.topMargin: 6
                anchors.bottomMargin: 6
                anchors.leftMargin: 8
                anchors.rightMargin: 8
                controller: root
                title: "Commands"
                maxListHeight: 178
                items: root.filteredSlashItems
                selectedIndex: root.slashSelectedIndex
            }
        }

        // Pending screenshot / image attachments queued from Capture HUD
        Item {
            id: pendingAttBar
            visible: Array.isArray(ChatService.pendingAttachments) && ChatService.pendingAttachments.length > 0
            Layout.fillWidth: true
            implicitHeight: visible ? 38 : 0

            Rectangle {
                anchors.top: parent.top
                anchors.left: parent.left
                anchors.right: parent.right
                height: 1
                color: Theme.surfaceDivider
            }

            Row {
                anchors.left: parent.left
                anchors.leftMargin: 12
                anchors.verticalCenter: parent.verticalCenter
                spacing: 6

                Repeater {
                    model: ChatService.pendingAttachments

                    delegate: Rectangle {
                        required property var modelData
                        height: 26
                        width: attRow.implicitWidth + 14
                        radius: Theme.radiusMd
                        color: Theme.surfaceCard

                        Row {
                            id: attRow
                            anchors.centerIn: parent
                            spacing: 6

                            Rectangle {
                                width: 18
                                height: 18
                                radius: 4
                                color: Theme.surfaceRecessed
                                clip: true
                                anchors.verticalCenter: parent.verticalCenter

                                Image {
                                    anchors.fill: parent
                                    source: String(modelData.dataUrl || "")
                                    fillMode: Image.PreserveAspectCrop
                                    asynchronous: true
                                }
                            }

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: String(modelData.name || "image")
                                color: Theme.textSecondary
                                font.family: Theme.fontUI
                                font.pixelSize: 11
                                elide: Text.ElideMiddle
                                maximumLineCount: 1
                            }

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: "×"
                                color: attCloseMa.containsMouse ? Theme.red : Theme.textMuted
                                font.family: Theme.fontUI
                                font.pixelSize: 13

                                MouseArea {
                                    id: attCloseMa
                                    anchors.fill: parent
                                    anchors.margins: -4
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: ChatService.removePendingAttachment(modelData.id)
                                }
                            }
                        }
                    }
                }
            }
        }

        ChatComposerDock {
            id: composerDock
            Layout.fillWidth: true
            showTopDivider: feedView.visible || inlineDrawer.visible
            streaming: ChatService.chatStreaming
            voiceState: VoiceService.voiceState
            voiceElapsedText: VoiceService.voiceElapsedText
            memoryActive: ChatService.memoryNotice.length > 0
            activeThreadModel: root.activeThreadModel
            onSendClicked: root.sendCurrentPrompt()
            onStopClicked: ChatService.stopChat()
            onVoiceToggled: VoiceService.toggleVoiceDictation()
            onVoiceCancelled: VoiceService.cancelVoiceActive()
            onMemoryToggled: {
                if (ChatService.memoryNotice.length > 0) {
                    ChatService.memoryNotice = "";
                } else {
                    ChatService.showMemory();
                    Qt.callLater(() => feedView.scrollToMemoryTop());
                }
                composerDock.focusInput("");
            }
            onTextEdited: text => root.handleComposerTextEdited(text)
            onKeyPressed: event => root.handleComposerKey(event)
            onEditorFocused: IslandState.navZone = "content"
        }
    }
}
