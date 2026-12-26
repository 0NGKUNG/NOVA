import QtQuick
import QtQuick.Layouts
import Quickshell
import "../../config"
import "../../services"
import "agents"
import "agents/AgentThemeUtils.js" as U

// Chat tab aligned with Agent (Obsidian Instrument) & System (Frosted Glass) visuals:
//   - Flush 36px top bar: Mode badge | Chat Thread Tabs (1..9 + active underline) | + | Toast | History icon
//   - Full-width borderless conversation feed (muted user pill, rail thinking block, rich Markdown + code cards, slim footer)
//   - Flush inline History (searchable) & "/" Command drawers separated by a hairline divider
//   - Flush bottom composer dock: auto-growing TextEdit + quiet monochrome toolbar (Voice, Memory, Send/Stop)
Item {
    id: root

    // ── State ──
    property bool historyOpen: false
    property int historySelectedIndex: 0
    property bool slashMenuOpen: false
    property string slashFilter: ""
    property int slashSelectedIndex: 0
    property int barFocusIndex: 0
    property string toastText: ""
    property double streamStartedAtMs: 0
    property double nowMs: Date.now()
    property bool _suppressSlash: false
    property bool _pendingBottomSnap: true

    readonly property var allThreadsList: NovaDaemon.chatThreads || []
    readonly property var threadsList: {
        const all = root.allThreadsList;
        const hidden = NovaDaemon.hiddenChatTabIds || ({});
        const out = [];
        for (let i = 0; i < all.length; i++) {
            const t = all[i];
            if (t && !hidden[t.id]) out.push(t);
        }
        return out;
    }
    readonly property string activeThreadId: (NovaDaemon.activeThread && NovaDaemon.activeThread.id)
        ? String(NovaDaemon.activeThread.id)
        : ""
    readonly property bool isActiveLiveThread: root.isLiveThread(NovaDaemon.activeThread)
    readonly property string activeThreadModel: {
        const msgs = root.threadMessages;
        for (let i = msgs.length - 1; i >= 0; i--) {
            if (msgs[i] && msgs[i].role === "assistant" && msgs[i].model) {
                return String(msgs[i].model);
            }
        }
        return (NovaDaemon.activeThread && NovaDaemon.activeThread.model)
            ? String(NovaDaemon.activeThread.model)
            : "";
    }
    readonly property var threadMessages: (NovaDaemon.activeThread && Array.isArray(NovaDaemon.activeThread.messages))
        ? NovaDaemon.activeThread.messages
        : []
    readonly property bool hasMessagesOrState: root.threadMessages.length > 0
        || NovaDaemon.chatStreaming
        || NovaDaemon.chatError.length > 0
        || NovaDaemon.memoryNotice.length > 0
        || NovaDaemon.voiceState === "recording"
        || NovaDaemon.voiceState === "transcribing"

    readonly property int slotNew: root.threadsList.length
    readonly property int slotHistory: root.threadsList.length + 1
    readonly property int totalBarSlots: root.threadsList.length + 2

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

    readonly property var filteredHistoryThreads: {
        const list = root.allThreadsList;
        const q = historySearchInput.text.trim().toLowerCase();
        if (!q) return list;
        const out = [];
        for (let i = 0; i < list.length; i++) {
            const t = list[i];
            if (!t) continue;
            let hay = String(t.title || "") + " " + String(t.personaId || "") + " " + String(t.model || "");
            if (Array.isArray(t.messages)) {
                for (let m = 0; m < t.messages.length && m < 12; m++) {
                    if (t.messages[m] && t.messages[m].content) hay += " " + String(t.messages[m].content);
                }
            }
            if (hay.toLowerCase().indexOf(q) !== -1) out.push(t);
        }
        return out;
    }

    readonly property bool anyDrawerOpen: root.historyOpen || root.slashMenuOpen

    readonly property int preferredWidth: 920
    readonly property int preferredHeight: {
        const chrome = topBar.height + composerDock.implicitHeight
            + (root.anyDrawerOpen ? inlineDrawer.implicitHeight : 0);
        if (!root.hasMessagesOrState) return Math.min(460, chrome);
        const fitFeed = Math.max(68, feedCol.implicitHeight + 24);
        return Math.min(460, chrome + fitFeed);
    }

    implicitWidth: root.preferredWidth
    implicitHeight: root.preferredHeight

    // ── Helpers ──
    function isLiveThread(t) {
        if (!t) return false;
        const id = String(t.id || "");
        const persona = String(t.personaId || "").toLowerCase();
        return id.indexOf("live-") === 0 || persona === "live" || persona === "translate";
    }

    function hasRichMarkdown(raw) {
        const s = String(raw || "");
        if (!s) return false;
        return s.indexOf("```") !== -1
            || s.indexOf("|") !== -1
            || /(^|\n)\s*(#{1,4}\s|[-*+]\s|\d+\.\s|>\s?)/.test(s);
    }

    function longestLineOf(raw) {
        const lines = String(raw || "").replace(/\r\n/g, "\n").split("\n");
        let best = "";
        for (let i = 0; i < lines.length; i++) {
            if (lines[i].length > best.length) best = lines[i];
        }
        return best;
    }

    function threadDisplayTitle(t) {
        if (!t) return "Quick Chat";
        const raw = String(t.title || "Quick Chat").replace(/\s+/g, " ").trim();
        return raw || "Quick Chat";
    }

    function formatRelativeTime(isoStr) {
        const raw = String(isoStr || "").trim();
        if (!raw) return "";
        const ts = Date.parse(raw);
        if (isNaN(ts)) return "";
        const diffSec = Math.max(0, Math.floor((Date.now() - ts) / 1000));
        if (diffSec < 60) return "now";
        if (diffSec < 3600) return Math.floor(diffSec / 60) + "m";
        if (diffSec < 86400) return Math.floor(diffSec / 3600) + "h";
        const days = Math.floor(diffSec / 86400);
        if (days < 7) return days + "d";
        const d = new Date(ts);
        const months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];
        return months[d.getMonth()] + " " + d.getDate();
    }

    function showToast(msg) {
        root.toastText = String(msg || "");
        if (root.toastText.length > 0) toastTimer.restart();
    }

    function copyText(str, label) {
        const s = String(str || "");
        if (!s) return;
        Quickshell.execDetached(["sh", "-c", "printf '%s' \"$1\" | wl-copy", "_", s]);
        root.showToast(label || "Copied");
    }

    function ensureVisibleBarSlot(slotIdx) {
        if (slotIdx < 0 || slotIdx >= root.threadsList.length) return;
        const item = topTabsRepeater.itemAt(slotIdx);
        if (!item) return;
        const left = item.x;
        const right = item.x + item.width;
        if (left < tabsFlick.contentX) {
            tabsFlick.contentX = left;
        } else if (right > tabsFlick.contentX + tabsFlick.width) {
            tabsFlick.contentX = Math.max(0, right - tabsFlick.width);
        }
    }

    function syncBarFocusToActive() {
        for (let i = 0; i < root.threadsList.length; i++) {
            if (root.threadsList[i] && root.threadsList[i].id === root.activeThreadId) {
                root.barFocusIndex = i;
                root.ensureVisibleBarSlot(i);
                return;
            }
        }
        root.barFocusIndex = root.slotNew;
    }

    function openHistoryDrawer() {
        root.slashMenuOpen = false;
        root.slashFilter = "";
        root.historyOpen = true;
        root.historySelectedIndex = 0;
        historySearchInput.text = "";
        IslandState.navZone = "content";
        Qt.callLater(() => historySearchInput.forceActiveFocus());
    }

    function closeHistoryDrawer() {
        root.historyOpen = false;
        historySearchInput.text = "";
        Qt.callLater(() => chatInput.forceActiveFocus());
    }

    function toggleHistoryDrawer() {
        if (root.historyOpen) root.closeHistoryDrawer();
        else root.openHistoryDrawer();
    }

    function selectChatThread(id) {
        if (!id) return;
        NovaDaemon.selectThread(id);
        root.historyOpen = false;
        root.slashMenuOpen = false;
        root.syncBarFocusToActive();
        Qt.callLater(() => {
            root.scrollToBottom();
            chatInput.forceActiveFocus();
        });
    }

    function startNewChatThread() {
        root.historyOpen = false;
        root.slashMenuOpen = false;
        root.slashFilter = "";
        NovaDaemon.memoryNotice = "";
        NovaDaemon.createNewThread();
        root.showToast("New chat");
        Qt.callLater(() => {
            root.syncBarFocusToActive();
            chatInput.forceActiveFocus();
        });
    }

    // ── Smart Sticky Scroll (matches AgentFeedView) ──
    function jumpToBottom() {
        const maxY = Math.max(0, feedFlick.contentHeight - feedFlick.height);
        if (feedFlick.contentY !== maxY) feedFlick.contentY = maxY;
    }

    function scrollToBottom() {
        root._pendingBottomSnap = true;
        root.jumpToBottom();
        scrollTimer.restart();
        snapWindowTimer.restart();
    }

    function scrollToEnd() {
        root.scrollToBottom();
    }

    function scrollBy(deltaPx) {
        root._pendingBottomSnap = false;
        snapWindowTimer.stop();
        scrollTimer.stop();
        const maxY = Math.max(0, feedFlick.contentHeight - feedFlick.height);
        feedFlick.contentY = Math.max(0, Math.min(maxY, feedFlick.contentY + deltaPx));
    }

    function scrollPage(direction) {
        const step = Math.max(120, Math.round(feedFlick.height * 0.8));
        root.scrollBy(direction * step);
    }

    function scrollToTop() {
        root._pendingBottomSnap = false;
        snapWindowTimer.stop();
        scrollTimer.stop();
        feedFlick.contentY = 0;
    }

    function isNearBottom() {
        return (feedFlick.contentHeight - feedFlick.height - feedFlick.contentY) <= 48;
    }

    // ── External Island Contracts ──
    function focusContent(ch) {
        if (IslandState.navZone === "sub" && (!ch || ch.length === 0)) {
            const idx = root.barFocusIndex;
            if (idx === root.slotNew) { root.startNewChatThread(); return; }
            if (idx === root.slotHistory) { root.toggleHistoryDrawer(); return; }
            if (idx >= 0 && idx < root.threadsList.length && root.threadsList[idx]) {
                root.selectChatThread(root.threadsList[idx].id);
                return;
            }
        }
        if (root.historyOpen && (!ch || ch.length === 0)) {
            historySearchInput.forceActiveFocus();
            return;
        }
        if (ch && ch.length > 0) {
            chatInput.text += ch;
        }
        chatInput.cursorPosition = chatInput.text.length;
        chatInput.forceActiveFocus();
    }

    function handleEscape() {
        if (root.slashMenuOpen) {
            root.slashMenuOpen = false;
            root.slashFilter = "";
            Qt.callLater(() => chatInput.forceActiveFocus());
            return true;
        }
        if (root.historyOpen) {
            root.closeHistoryDrawer();
            return true;
        }
        if (NovaDaemon.memoryNotice.length > 0) {
            NovaDaemon.memoryNotice = "";
            Qt.callLater(() => chatInput.forceActiveFocus());
            return true;
        }
        return false;
    }

    function stepSubTab(delta) {
        const total = root.totalBarSlots;
        if (total <= 0) return;
        const next = Math.max(0, Math.min(total - 1, root.barFocusIndex + delta));
        root.barFocusIndex = next;
        root.ensureVisibleBarSlot(next);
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
            chatInput.text = "/" + cmdId + " ";
            chatInput.cursorPosition = chatInput.text.length;
            root._suppressSlash = false;
            Qt.callLater(() => chatInput.forceActiveFocus());
            return;
        }

        root._suppressSlash = true;
        chatInput.text = "";
        root._suppressSlash = false;

        if (cmdId === "record") {
            NovaDaemon.toggleVoiceDictation();
        } else if (cmdId === "stop") {
            if (NovaDaemon.voiceState === "recording") NovaDaemon.toggleVoiceDictation();
            else if (NovaDaemon.chatStreaming) NovaDaemon.stopChat();
        } else if (cmdId === "cancel") {
            NovaDaemon.cancelVoiceActive();
        } else if (cmdId === "memory") {
            NovaDaemon.showMemory();
            Qt.callLater(() => root.scrollToBottom());
        } else if (cmdId === "remember") {
            NovaDaemon.rememberFact(cleanArg);
            root.showToast("Saved memory");
            Qt.callLater(() => root.scrollToBottom());
        } else if (cmdId === "forget") {
            NovaDaemon.forgetMemory(cleanArg);
            root.showToast("Updated memory");
            Qt.callLater(() => root.scrollToBottom());
        } else if (cmdId === "new") {
            root.startNewChatThread();
            return;
        } else if (cmdId === "history") {
            root.toggleHistoryDrawer();
            return;
        } else if (cmdId === "delete") {
            if (NovaDaemon.activeThread && NovaDaemon.activeThread.id !== "draft-thread") {
                NovaDaemon.deleteThread(NovaDaemon.activeThread.id);
                root.showToast("Deleted chat");
            }
        }
        Qt.callLater(() => chatInput.forceActiveFocus());
    }

    function sendCurrentPrompt() {
        const txt = chatInput.text.trim();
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

        if (NovaDaemon.chatStreaming) return;
        root.historyOpen = false;
        root.slashMenuOpen = false;
        root.slashFilter = "";
        NovaDaemon.memoryNotice = "";
        NovaDaemon.chatPersonaId = "general";
        NovaDaemon.sendChatMessage(txt);
        root._suppressSlash = true;
        chatInput.text = "";
        root._suppressSlash = false;
        root.scrollToBottom();
    }

    function handleComposerKey(event) {
        // Alt+1..7 switches main Island tabs
        if ((event.modifiers & Qt.AltModifier) && !(event.modifiers & Qt.ControlModifier)) {
            const num = event.key - Qt.Key_1;
            if (num >= 0 && num < 7 && typeof IslandState !== "undefined") {
                IslandState.selectTabIndex(num);
                event.accepted = true;
                return;
            }
        }

        // Ctrl shortcuts matching Agent tab
        if ((event.modifiers & Qt.ControlModifier) && !(event.modifiers & Qt.AltModifier)) {
            const tIdx = event.key - Qt.Key_1;
            if (tIdx >= 0 && tIdx < 9 && tIdx < root.threadsList.length) {
                root.selectChatThread(root.threadsList[tIdx].id);
                event.accepted = true;
                return;
            }
            if (event.key === Qt.Key_N) {
                root.startNewChatThread();
                event.accepted = true;
                return;
            }
            if (event.key === Qt.Key_Left) {
                root.stepThreadRelative(-1);
                event.accepted = true;
                return;
            }
            if (event.key === Qt.Key_Right) {
                root.stepThreadRelative(1);
                event.accepted = true;
                return;
            }
            if (event.key === Qt.Key_Up) {
                root.scrollBy(-96);
                event.accepted = true;
                return;
            }
            if (event.key === Qt.Key_Down) {
                root.scrollBy(96);
                event.accepted = true;
                return;
            }
            if (event.key === Qt.Key_PageUp) {
                root.scrollPage(-1);
                event.accepted = true;
                return;
            }
            if (event.key === Qt.Key_PageDown) {
                root.scrollPage(1);
                event.accepted = true;
                return;
            }
            if (event.key === Qt.Key_Home) {
                root.scrollToTop();
                event.accepted = true;
                return;
            }
            if (event.key === Qt.Key_End) {
                root.scrollToBottom();
                event.accepted = true;
                return;
            }
        }

        if (event.key === Qt.Key_Escape) {
            if (root.handleEscape()) {
                event.accepted = true;
                return;
            }
        }

        // Slash menu keyboard navigation (matches Agent tab: Tab autocompletes, Enter runs)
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
                chatInput.text = "/" + root.filteredSlashItems[root.slashSelectedIndex].id + " ";
                chatInput.cursorPosition = chatInput.text.length;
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

        // Enter sends (Shift+Enter inserts newline)
        if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
            if (event.modifiers & Qt.ShiftModifier) return;
            root.sendCurrentPrompt();
            event.accepted = true;
            return;
        }

        // Empty-input Left/Right steps main island tabs; Up at pos 0 jumps to thread tab bar
        if (event.key === Qt.Key_Left && chatInput.text.length === 0) {
            IslandState.stepMainTab(-1);
            event.accepted = true;
            return;
        }
        if (event.key === Qt.Key_Right && chatInput.text.length === 0) {
            IslandState.stepMainTab(1);
            event.accepted = true;
            return;
        }
        if (event.key === Qt.Key_Up && chatInput.cursorPosition === 0) {
            root.syncBarFocusToActive();
            IslandState.navZone = "sub";
            event.accepted = true;
            return;
        }
    }

    // ── Timers & Reactive Connections ──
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
                if (root.historyOpen) historySearchInput.forceActiveFocus();
                else chatInput.forceActiveFocus();
                root.scrollToBottom();
            }
        }
    }

    Timer {
        id: scrollTimer
        interval: 40
        onTriggered: {
            if (root._pendingBottomSnap) root.jumpToBottom();
        }
    }

    Timer {
        id: snapWindowTimer
        interval: 650
        onTriggered: {
            if (root._pendingBottomSnap) root.jumpToBottom();
            root._pendingBottomSnap = false;
        }
    }

    Timer {
        id: liveClockTimer
        interval: 250
        repeat: true
        running: root.visible && NovaDaemon.chatStreaming
        onTriggered: root.nowMs = Date.now()
    }

    Component.onCompleted: {
        focusTimer.restart();
        root.syncBarFocusToActive();
        root.scrollToBottom();
        if (NovaDaemon.chatStreaming) {
            root.streamStartedAtMs = Date.now();
            root.nowMs = root.streamStartedAtMs;
        }
        if (NovaDaemon.pendingVoiceDraft.length > 0) {
            const draft = NovaDaemon.pendingVoiceDraft;
            NovaDaemon.pendingVoiceDraft = "";
            root._suppressSlash = true;
            const cur = chatInput.text.trim();
            chatInput.text = cur.length > 0 ? (cur + " " + draft) : draft;
            chatInput.cursorPosition = chatInput.text.length;
            root._suppressSlash = false;
            Qt.callLater(() => chatInput.forceActiveFocus());
        }
    }

    onActiveThreadIdChanged: {
        root.syncBarFocusToActive();
        root.scrollToBottom();
    }

    onThreadMessagesChanged: {
        if (root._pendingBottomSnap || root.isNearBottom()) root.scrollToBottom();
    }

    Connections {
        target: IslandState
        function onOpenSerialChanged() {
            if (IslandState.activeTab === "chat") focusTimer.restart();
        }
    }

    Connections {
        target: NovaDaemon
        function onChatStreamBufferChanged() {
            if (root._pendingBottomSnap || root.isNearBottom()) root.scrollToBottom();
        }
        function onChatStreamReasoningChanged() {
            if (root._pendingBottomSnap || root.isNearBottom()) root.scrollToBottom();
        }
        function onChatStreamingChanged() {
            if (NovaDaemon.chatStreaming) {
                root.streamStartedAtMs = Date.now();
                root.nowMs = root.streamStartedAtMs;
            }
            root.scrollToBottom();
        }
        function onChatErrorChanged() {
            if (NovaDaemon.chatError.length > 0) root.scrollToBottom();
        }
        function onMemoryNoticeChanged() {
            if (NovaDaemon.memoryNotice.length > 0) root.scrollToBottom();
        }
        function onVoiceTranscriptReady(text) {
            const clean = String(text || "").trim();
            if (!clean) return;
            NovaDaemon.pendingVoiceDraft = "";
            root._suppressSlash = true;
            const cur = chatInput.text.trim();
            chatInput.text = cur.length > 0 ? (cur + " " + clean) : clean;
            chatInput.cursorPosition = chatInput.text.length;
            root._suppressSlash = false;
            chatInput.forceActiveFocus();
        }
    }

    // ── Layout Root (mirrors AgentsTab ColumnLayout) ──
    ColumnLayout {
        anchors.fill: parent
        spacing: 0

        // ── 1. Flush 36px Top Bar (mirrors AgentContextBar) ──
        Rectangle {
            id: topBar
            Layout.fillWidth: true
            Layout.preferredHeight: 36
            height: 36
            color: "transparent"

            Rectangle {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                height: 1
                color: "#18ffffff"
            }

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 12
                anchors.rightMargin: 12
                spacing: 6

                // Left context badge (Chat / Live)
                Item {
                    Layout.alignment: Qt.AlignVCenter
                    implicitWidth: modeRow.implicitWidth + 14
                    height: 26

                    RowLayout {
                        id: modeRow
                        anchors.centerIn: parent
                        spacing: 5

                        Text {
                            text: root.isActiveLiveThread ? "󰍬" : "󰭹"
                            color: root.isActiveLiveThread ? "#cba6f7" : Theme.textSubtext0
                            font.family: Theme.fontIcon
                            font.pixelSize: 11
                        }

                        Text {
                            text: root.isActiveLiveThread ? "Live" : "Chat"
                            color: Theme.textPrimary
                            font.family: Theme.fontUI
                            font.pixelSize: 12
                            font.weight: Font.Medium
                        }
                    }
                }

                Rectangle {
                    Layout.alignment: Qt.AlignVCenter
                    width: 1
                    height: 14
                    color: "#18ffffff"
                }

                // Scrollable Chat Thread Tabs (with trailing edge fade when overflowing)
                Item {
                    Layout.fillWidth: true
                    Layout.fillHeight: true

                    Flickable {
                        id: tabsFlick
                        anchors.fill: parent
                        clip: true
                        contentWidth: tabsRow.implicitWidth
                        contentHeight: height
                        boundsBehavior: Flickable.StopAtBounds

                        Row {
                            id: tabsRow
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 3

                            Repeater {
                                id: topTabsRepeater
                                model: root.threadsList

                                delegate: Rectangle {
                                    id: chatTab
                                    required property var modelData
                                    required property int index

                                    readonly property bool isSelected: !!(chatTab.modelData && chatTab.modelData.id === root.activeThreadId)
                                    readonly property bool isLive: root.isLiveThread(chatTab.modelData)
                                    readonly property bool isStreamingThis: chatTab.isSelected && NovaDaemon.chatStreaming
                                    readonly property bool kbFocused: IslandState.navZone === "sub" && root.barFocusIndex === chatTab.index

                                    width: Math.min(168, Math.max(64, tabInner.implicitWidth + 14))
                                    height: 24
                                    radius: 7
                                    clip: true
                                    color: chatTab.kbFocused
                                        ? "#2effffff"
                                        : (chatTab.isSelected
                                            ? Theme.islandPill
                                            : (tabMouse.containsMouse ? Theme.glassPillHover : "transparent"))

                                    // Bottom accent underline (matches AgentContextBar)
                                    Rectangle {
                                        visible: chatTab.isSelected || chatTab.kbFocused
                                        anchors.bottom: parent.bottom
                                        anchors.bottomMargin: 1
                                        anchors.horizontalCenter: parent.horizontalCenter
                                        width: Math.max(14, parent.width * 0.42)
                                        height: 2
                                        radius: 1
                                        color: chatTab.isLive ? "#cba6f7" : Theme.accent
                                    }

                                    MouseArea {
                                        id: tabMouse
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: root.selectChatThread(chatTab.modelData.id)
                                    }

                                    RowLayout {
                                        id: tabInner
                                        anchors.fill: parent
                                        anchors.leftMargin: 7
                                        anchors.rightMargin: 4
                                        spacing: 5

                                        Rectangle {
                                            Layout.alignment: Qt.AlignVCenter
                                            width: 5
                                            height: 5
                                            radius: 2.5
                                            color: chatTab.isStreamingThis
                                                ? Theme.accent
                                                : (chatTab.isLive ? "#cba6f7" : (chatTab.isSelected ? Theme.green : Theme.textMuted))

                                            SequentialAnimation on opacity {
                                                running: chatTab.visible && chatTab.isStreamingThis
                                                loops: Animation.Infinite
                                                NumberAnimation { from: 1.0; to: 0.25; duration: 640; easing.type: Easing.InOutSine }
                                                NumberAnimation { from: 0.25; to: 1.0; duration: 640; easing.type: Easing.InOutSine }
                                            }
                                        }

                                        Text {
                                            Layout.fillWidth: true
                                            Layout.alignment: Qt.AlignVCenter
                                            text: root.threadDisplayTitle(chatTab.modelData)
                                            color: chatTab.isSelected ? Theme.textPrimary : Theme.textSecondary
                                            font.family: Theme.fontUI
                                            font.pixelSize: 11
                                            font.weight: chatTab.isSelected ? Font.DemiBold : Font.Normal
                                            maximumLineCount: 1
                                            elide: Text.ElideRight
                                        }

                                        Text {
                                            visible: chatTab.index < 9 && !(tabMouse.containsMouse || closeTabMouse.containsMouse)
                                            Layout.alignment: Qt.AlignVCenter
                                            text: String(chatTab.index + 1)
                                            color: chatTab.isSelected ? Theme.textSubtext0 : Theme.textDim
                                            font.family: Theme.fontIcon
                                            font.pixelSize: 9
                                        }

                                        Rectangle {
                                            Layout.alignment: Qt.AlignVCenter
                                            implicitWidth: 15
                                            implicitHeight: 15
                                            radius: 4
                                            visible: tabMouse.containsMouse || closeTabMouse.containsMouse
                                            color: closeTabMouse.containsMouse ? "#35f38ba8" : "transparent"

                                            Text {
                                                anchors.centerIn: parent
                                                text: "×"
                                                color: closeTabMouse.containsMouse ? Theme.red : Theme.textMuted
                                                font.family: Theme.fontUI
                                                font.pixelSize: 11
                                            }

                                            MouseArea {
                                                id: closeTabMouse
                                                anchors.fill: parent
                                                hoverEnabled: true
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: mouse => {
                                                    mouse.accepted = true;
                                                    const tid = chatTab.modelData.id;
                                                    NovaDaemon.closeChatTab(tid);
                                                    root.showToast("Closed tab · saved in History");
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // Soft leading fade when scrolled horizontally
                    Rectangle {
                        visible: tabsFlick.contentX > 2
                        anchors.left: parent.left
                        anchors.top: parent.top
                        anchors.bottom: parent.bottom
                        anchors.bottomMargin: 1
                        width: 18
                        gradient: Gradient {
                            orientation: Gradient.Horizontal
                            GradientStop { position: 0.0; color: "#f50b0b12" }
                            GradientStop { position: 1.0; color: "#000b0b12" }
                        }
                    }

                    // Soft trailing fade when more tabs sit past the right edge
                    Rectangle {
                        visible: tabsFlick.contentWidth > (tabsFlick.width + tabsFlick.contentX + 2)
                        anchors.right: parent.right
                        anchors.top: parent.top
                        anchors.bottom: parent.bottom
                        anchors.bottomMargin: 1
                        width: 24
                        gradient: Gradient {
                            orientation: Gradient.Horizontal
                            GradientStop { position: 0.0; color: "#000b0b12" }
                            GradientStop { position: 1.0; color: "#f50b0b12" }
                        }
                    }
                }

                // Pinned + New Chat button (always visible even when tab strip overflows)
                Rectangle {
                    id: newChatBtn
                    readonly property bool kbFocused: IslandState.navZone === "sub" && root.barFocusIndex === root.slotNew
                    Layout.alignment: Qt.AlignVCenter
                    width: 26
                    height: 26
                    radius: 7
                    color: newChatBtn.kbFocused
                        ? "#2effffff"
                        : (newChatMouse.containsMouse ? Theme.glassPillHover : "transparent")

                    Rectangle {
                        visible: newChatBtn.kbFocused
                        anchors.bottom: parent.bottom
                        anchors.bottomMargin: 1
                        anchors.horizontalCenter: parent.horizontalCenter
                        width: 12
                        height: 2
                        radius: 1
                        color: Theme.accent
                    }

                    Text {
                        anchors.centerIn: parent
                        text: "+"
                        color: (newChatBtn.kbFocused || newChatMouse.containsMouse) ? Theme.accent : Theme.textSubtext0
                        font.family: Theme.fontUI
                        font.pixelSize: 15
                        font.weight: Font.Medium
                    }

                    MouseArea {
                        id: newChatMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.startNewChatThread()
                    }
                }

                // Subtle non-blocking toast pill (matches AgentContextBar)
                Rectangle {
                    visible: root.toastText.length > 0
                    Layout.alignment: Qt.AlignVCenter
                    height: 20
                    radius: 10
                    implicitWidth: toastTxt.implicitWidth + 14
                    color: "#2a89b4fa"

                    Text {
                        id: toastTxt
                        anchors.centerIn: parent
                        text: root.toastText
                        color: Theme.textPrimary
                        font.family: Theme.fontUI
                        font.pixelSize: 10
                        font.weight: Font.Medium
                    }
                }

                // History icon button (matches AgentContextBar)
                Rectangle {
                    id: histBtn
                    readonly property bool kbFocused: IslandState.navZone === "sub" && root.barFocusIndex === root.slotHistory
                    Layout.alignment: Qt.AlignVCenter
                    width: 26
                    height: 26
                    radius: 7
                    color: histBtn.kbFocused
                        ? "#2effffff"
                        : (root.historyOpen
                            ? Theme.islandPill
                            : (histMouse.containsMouse ? Theme.glassPillHover : "transparent"))

                    Rectangle {
                        visible: histBtn.kbFocused
                        anchors.bottom: parent.bottom
                        anchors.bottomMargin: 1
                        anchors.horizontalCenter: parent.horizontalCenter
                        width: 12
                        height: 2
                        radius: 1
                        color: Theme.accent
                    }

                    Text {
                        anchors.centerIn: parent
                        text: "󰋚"
                        color: (root.historyOpen || histBtn.kbFocused) ? Theme.accent : Theme.textSubtext0
                        font.family: Theme.fontIcon
                        font.pixelSize: 12
                    }

                    MouseArea {
                        id: histMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.toggleHistoryDrawer()
                    }
                }
            }
        }

        // ── 2. Centered Comfortable Reading Feed (frosted chat bubbles echoing System + Agent craft) ──
        Item {
            id: msgFeed
            visible: root.hasMessagesOrState
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true

            Flickable {
                id: feedFlick
                anchors.fill: parent
                clip: true
                contentWidth: width
                contentHeight: Math.max(height, feedCol.implicitHeight + 24)
                boundsBehavior: Flickable.StopAtBounds
                onContentHeightChanged: if (root._pendingBottomSnap) root.jumpToBottom()
                onHeightChanged: if (root._pendingBottomSnap) root.jumpToBottom()
                onWidthChanged: if (root._pendingBottomSnap) root.jumpToBottom()
                onMovementStarted: {
                    root._pendingBottomSnap = false;
                    snapWindowTimer.stop();
                    scrollTimer.stop();
                }

                ColumnLayout {
                    id: feedCol
                    readonly property int colWidth: Math.max(240, feedFlick.width - 28)
                    readonly property int maxUserW: Math.round(colWidth * 0.72)
                    readonly property int maxAssistW: Math.max(220, colWidth - 32)
                    width: colWidth
                    x: 14
                    y: 12
                    spacing: 12

                    // Messages
                    Repeater {
                        model: root.threadMessages

                        delegate: Item {
                            id: msgBlock
                            required property var modelData
                            required property int index

                            readonly property bool isUser: msgBlock.modelData && msgBlock.modelData.role === "user"
                            readonly property bool sameAsPrev: msgBlock.index > 0
                                && root.threadMessages[msgBlock.index - 1]
                                && root.threadMessages[msgBlock.index - 1].role === (msgBlock.isUser ? "user" : "assistant")
                            readonly property string bodyText: msgBlock.modelData ? String(msgBlock.modelData.content || "") : ""
                            readonly property string reasoningText: (msgBlock.modelData && msgBlock.modelData.reasoning)
                                ? String(msgBlock.modelData.reasoning).trim()
                                : ""
                            readonly property string rawTranscript: (msgBlock.modelData && msgBlock.modelData.transcript && String(msgBlock.modelData.transcript).trim().length > 0)
                                ? String(msgBlock.modelData.transcript)
                                : ""
                            readonly property bool hasTranscript: !msgBlock.isUser && msgBlock.rawTranscript.length > 0
                            readonly property bool isRich: root.hasRichMarkdown(msgBlock.bodyText)

                            property bool reasoningExpanded: false
                            property bool thinkingFull: false
                            property bool showTranscript: false
                            property bool justCopied: false

                            readonly property var reasoningLines: msgBlock.reasoningText ? msgBlock.reasoningText.split("\n") : []
                            readonly property bool isReasoningTruncatable: msgBlock.reasoningLines.length > 6 || msgBlock.reasoningText.length > 480
                            readonly property string reasoningDisplay: msgBlock.thinkingFull
                                ? msgBlock.reasoningText
                                : msgBlock.reasoningLines.slice(0, 6).join("\n")

                            Layout.fillWidth: true
                            Layout.topMargin: msgBlock.sameAsPrev ? -8 : 0
                            implicitHeight: msgBlock.isUser ? userBubble.height : assistRow.implicitHeight

                            TextMetrics {
                                id: lineMeasure
                                font.family: Theme.fontUI
                                font.pixelSize: 12
                                text: root.longestLineOf(msgBlock.bodyText)
                            }

                            Timer {
                                id: msgCopyResetTimer
                                interval: 1500
                                onTriggered: msgBlock.justCopied = false
                            }

                            // ── User Bubble (right-aligned soft Mocha Blue frosted glass) ──
                            Rectangle {
                                id: userBubble
                                visible: msgBlock.isUser
                                anchors.right: parent.right
                                width: Math.min(feedCol.maxUserW, Math.max(52, Math.ceil(userTxt.implicitWidth) + 28))
                                height: userTxt.implicitHeight + 18
                                radius: 12
                                color: "#2989b4fa"

                                Text {
                                    id: userTxt
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    anchors.verticalCenter: parent.verticalCenter
                                    anchors.leftMargin: 14
                                    anchors.rightMargin: 14
                                    text: msgBlock.bodyText
                                    textFormat: Text.PlainText
                                    color: U.C.textStrong
                                    font.family: Theme.fontUI
                                    font.pixelSize: 12
                                    lineHeight: 1.42
                                    wrapMode: Text.WordWrap
                                }
                            }

                            // ── Assistant Message (clean frosted card + quiet hover actions, no avatar badge) ──
                            RowLayout {
                                id: assistRow
                                visible: !msgBlock.isUser
                                width: parent.width
                                spacing: 8

                                HoverHandler { id: assistHover }

                                // Frosted assistant bubble (hugs short replies, expands for code/tables/long text)
                                Rectangle {
                                    id: assistBubble
                                    readonly property bool expandFull: msgBlock.isRich
                                        || msgBlock.reasoningExpanded
                                        || (msgBlock.hasTranscript && msgBlock.showTranscript)
                                    readonly property int naturalW: Math.max(72, Math.ceil(lineMeasure.advanceWidth) + 34)
                                    readonly property int maxContentW: Math.max(180, feedCol.maxAssistW)

                                    Layout.alignment: Qt.AlignTop
                                    Layout.preferredWidth: assistBubble.expandFull
                                        ? assistBubble.maxContentW
                                        : Math.min(assistBubble.maxContentW, assistBubble.naturalW)
                                    implicitHeight: assistInner.implicitHeight + 18
                                    radius: 12
                                    color: Theme.surfaceCard

                                    ColumnLayout {
                                        id: assistInner
                                        anchors.left: parent.left
                                        anchors.right: parent.right
                                        anchors.top: parent.top
                                        anchors.topMargin: 9
                                        anchors.leftMargin: 14
                                        anchors.rightMargin: 14
                                        spacing: 8

                                        // Optional reasoning rail inside bubble
                                        ColumnLayout {
                                            visible: msgBlock.reasoningText.length > 0
                                            Layout.fillWidth: true
                                            spacing: 4

                                            Item {
                                                Layout.fillWidth: true
                                                implicitHeight: 18

                                                RowLayout {
                                                    anchors.fill: parent
                                                    spacing: 6

                                                    Text {
                                                        text: "✓"
                                                        color: "#8fd492"
                                                        font.family: Theme.fontIcon
                                                        font.pixelSize: 10
                                                        font.weight: Font.Bold
                                                    }

                                                    Text {
                                                        text: "Thought"
                                                        color: reasonHdrMouse.containsMouse ? U.C.textBody : "#8891b0"
                                                        font.family: Theme.fontUI
                                                        font.pixelSize: 11
                                                        font.weight: Font.Medium
                                                    }

                                                    Text {
                                                        text: msgBlock.reasoningExpanded ? "▾" : "▸"
                                                        color: reasonHdrMouse.containsMouse ? U.C.textBody : U.C.textFaint
                                                        font.family: Theme.fontUI
                                                        font.pixelSize: 10
                                                    }

                                                    Item { Layout.fillWidth: true }
                                                }

                                                MouseArea {
                                                    id: reasonHdrMouse
                                                    anchors.fill: parent
                                                    hoverEnabled: true
                                                    cursorShape: Qt.PointingHandCursor
                                                    onClicked: msgBlock.reasoningExpanded = !msgBlock.reasoningExpanded
                                                }
                                            }

                                            RowLayout {
                                                visible: msgBlock.reasoningExpanded
                                                Layout.fillWidth: true
                                                spacing: 0

                                                Rectangle {
                                                    Layout.fillHeight: true
                                                    Layout.leftMargin: 2
                                                    Layout.topMargin: 2
                                                    Layout.bottomMargin: 2
                                                    width: 2
                                                    radius: 1
                                                    color: U.C.railThink
                                                }

                                                ColumnLayout {
                                                    Layout.fillWidth: true
                                                    Layout.leftMargin: 10
                                                    spacing: 3

                                                    Text {
                                                        Layout.fillWidth: true
                                                        text: msgBlock.reasoningDisplay
                                                        textFormat: Text.PlainText
                                                        color: "#868fac"
                                                        font.family: Theme.fontUI
                                                        font.pixelSize: 11
                                                        font.italic: true
                                                        lineHeight: 1.42
                                                        wrapMode: Text.WordWrap
                                                        maximumLineCount: msgBlock.thinkingFull ? 0 : 6
                                                        elide: Text.ElideRight
                                                    }

                                                    Text {
                                                        visible: msgBlock.isReasoningTruncatable
                                                        text: msgBlock.thinkingFull ? "Show less" : "Show full thought"
                                                        color: fullThoughtMouse.containsMouse ? U.C.link : U.C.textFaint
                                                        font.family: Theme.fontUI
                                                        font.pixelSize: 10

                                                        MouseArea {
                                                            id: fullThoughtMouse
                                                            anchors.fill: parent
                                                            anchors.margins: -3
                                                            hoverEnabled: true
                                                            cursorShape: Qt.PointingHandCursor
                                                            onClicked: msgBlock.thinkingFull = !msgBlock.thinkingFull
                                                        }
                                                    }
                                                }
                                            }
                                        }

                                        // Agent-matched Markdown output style inside Chat's frosted bubble
                                        AgentMarkdownView {
                                            visible: msgBlock.bodyText.length > 0
                                            Layout.fillWidth: true
                                            markdownText: msgBlock.bodyText
                                            bodyColor: U.C.textBody
                                            strongColor: U.C.textStrong
                                            bodyPixelSize: 12
                                            bodyLineHeight: 1.42
                                            onCopied: msg => root.showToast(msg)
                                        }

                                        // Expandable Original Transcript (hair-rail quote inside bubble)
                                        RowLayout {
                                            visible: msgBlock.hasTranscript && msgBlock.showTranscript
                                            Layout.fillWidth: true
                                            spacing: 0

                                            Rectangle {
                                                Layout.fillHeight: true
                                                Layout.leftMargin: 2
                                                Layout.topMargin: 2
                                                Layout.bottomMargin: 2
                                                width: 2
                                                radius: 1
                                                color: U.C.railAccent
                                            }

                                            ColumnLayout {
                                                Layout.fillWidth: true
                                                Layout.leftMargin: 10
                                                spacing: 3

                                                Text {
                                                    text: "Original transcript"
                                                    color: U.C.textMuted
                                                    font.family: Theme.fontUI
                                                    font.pixelSize: 10
                                                    font.weight: Font.Medium
                                                }

                                                TextEdit {
                                                    Layout.fillWidth: true
                                                    readOnly: true
                                                    selectByMouse: true
                                                    wrapMode: TextEdit.WordWrap
                                                    textFormat: TextEdit.PlainText
                                                    text: msgBlock.rawTranscript
                                                    color: U.C.textSubtle
                                                    selectionColor: "#4489b4fa"
                                                    selectedTextColor: U.C.textStrong
                                                    font.family: Theme.fontUI
                                                    font.pixelSize: 11
                                                }
                                            }
                                        }
                                    }
                                }

                                // Quiet hover actions tucked right beside the bubble (zero stray footer row!)
                                ColumnLayout {
                                    Layout.alignment: Qt.AlignBottom
                                    spacing: 3
                                    opacity: (assistHover.hovered || copyMouse.containsMouse || origMouse.containsMouse || msgBlock.justCopied || msgBlock.showTranscript)
                                        ? 1.0
                                        : (msgBlock.hasTranscript ? 0.55 : 0.0)

                                    Behavior on opacity { NumberAnimation { duration: 120 } }

                                    Rectangle {
                                        visible: msgBlock.hasTranscript
                                        width: 24
                                        height: 22
                                        radius: 6
                                        color: msgBlock.showTranscript
                                            ? "#2689b4fa"
                                            : (origMouse.containsMouse ? Theme.glassPillHover : "transparent")

                                        Text {
                                            anchors.centerIn: parent
                                            text: "󰈙"
                                            color: msgBlock.showTranscript || origMouse.containsMouse ? Theme.accent : Theme.textMuted
                                            font.family: Theme.fontIcon
                                            font.pixelSize: 11
                                        }

                                        MouseArea {
                                            id: origMouse
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: msgBlock.showTranscript = !msgBlock.showTranscript
                                        }
                                    }

                                    Rectangle {
                                        visible: msgBlock.bodyText.length > 0
                                        width: 24
                                        height: 22
                                        radius: 6
                                        color: msgBlock.justCopied
                                            ? "#26a6e3a1"
                                            : (copyMouse.containsMouse ? Theme.glassPillHover : "transparent")

                                        Text {
                                            anchors.centerIn: parent
                                            text: msgBlock.justCopied ? "✓" : "󰆏"
                                            color: msgBlock.justCopied
                                                ? Theme.green
                                                : (copyMouse.containsMouse ? Theme.textPrimary : Theme.textMuted)
                                            font.family: Theme.fontIcon
                                            font.pixelSize: 11
                                        }

                                        MouseArea {
                                            id: copyMouse
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: {
                                                root.copyText(msgBlock.bodyText, "Copied reply");
                                                msgBlock.justCopied = true;
                                                msgCopyResetTimer.restart();
                                            }
                                        }
                                    }
                                }

                                Item { Layout.fillWidth: true }
                            }
                        }
                    }

                    // ── Live Streaming Bubble ──
                    RowLayout {
                        visible: NovaDaemon.chatStreaming
                        Layout.fillWidth: true
                        spacing: 8

                        Rectangle {
                            readonly property int maxContentW: Math.max(180, feedCol.maxAssistW)
                            readonly property bool expandedStream: NovaDaemon.chatStreamBuffer.length > 0
                                || NovaDaemon.chatStreamReasoning.trim().length > 0
                            Layout.alignment: Qt.AlignTop
                            Layout.preferredWidth: expandedStream
                                ? maxContentW
                                : Math.min(maxContentW, Math.max(132, streamHdrRow.implicitWidth + 28))
                            implicitHeight: streamInner.implicitHeight + 18
                            radius: 12
                            color: Theme.surfaceCard

                            ColumnLayout {
                                id: streamInner
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.top: parent.top
                                anchors.topMargin: 9
                                anchors.leftMargin: 14
                                anchors.rightMargin: 14
                                spacing: 7

                                RowLayout {
                                    id: streamHdrRow
                                    Layout.fillWidth: true
                                    spacing: 7

                                    Rectangle {
                                        width: 6
                                        height: 6
                                        radius: 3
                                        color: Theme.accent

                                        SequentialAnimation on opacity {
                                            running: root.visible && NovaDaemon.chatStreaming
                                            loops: Animation.Infinite
                                            NumberAnimation { from: 1.0; to: 0.28; duration: 680; easing.type: Easing.InOutSine }
                                            NumberAnimation { from: 0.28; to: 1.0; duration: 680; easing.type: Easing.InOutSine }
                                        }
                                    }

                                    Text {
                                        text: NovaDaemon.chatStreamBuffer.length > 0 ? "Responding…" : "Thinking…"
                                        color: U.C.textStrong
                                        font.family: Theme.fontUI
                                        font.pixelSize: 11
                                        font.weight: Font.Medium
                                    }

                                    Text {
                                        text: root.streamStartedAtMs > 0 ? U.formatDurationMs(root.nowMs - root.streamStartedAtMs) : ""
                                        color: "#8faae0"
                                        font.family: Theme.fontIcon
                                        font.pixelSize: 10
                                    }
                                }

                                RowLayout {
                                    visible: NovaDaemon.chatStreamReasoning.trim().length > 0
                                    Layout.fillWidth: true
                                    spacing: 0

                                    Rectangle {
                                        Layout.fillHeight: true
                                        Layout.leftMargin: 2
                                        Layout.topMargin: 2
                                        Layout.bottomMargin: 2
                                        width: 2
                                        radius: 1
                                        color: U.C.railAccent
                                    }

                                    Text {
                                        Layout.fillWidth: true
                                        Layout.leftMargin: 10
                                        text: NovaDaemon.chatStreamReasoning.trim().split("\n").slice(-4).join("\n")
                                        textFormat: Text.PlainText
                                        color: "#868fac"
                                        font.family: Theme.fontUI
                                        font.pixelSize: 11
                                        font.italic: true
                                        lineHeight: 1.42
                                        wrapMode: Text.WordWrap
                                        maximumLineCount: 4
                                        elide: Text.ElideRight
                                    }
                                }

                                AgentMarkdownView {
                                    visible: NovaDaemon.chatStreamBuffer.length > 0
                                    Layout.fillWidth: true
                                    markdownText: NovaDaemon.chatStreamBuffer
                                    bodyColor: U.C.textBody
                                    strongColor: U.C.textStrong
                                    bodyPixelSize: 12
                                    bodyLineHeight: 1.42
                                    onCopied: msg => root.showToast(msg)
                                }
                            }
                        }

                        Item { Layout.fillWidth: true }
                    }

                    // ── Shared Memory Notice Card (SystemTab notification card + left accent bar) ──
                    Rectangle {
                        visible: NovaDaemon.memoryNotice.length > 0
                        Layout.fillWidth: true
                        radius: 10
                        color: "#1889b4fa"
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
                                color: "#2489b4fa"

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
                                    color: "#f2f5ff"
                                    font.family: Theme.fontUI
                                    font.pixelSize: 12
                                    font.weight: Font.DemiBold
                                }

                                Text {
                                    Layout.fillWidth: true
                                    text: NovaDaemon.memoryNotice
                                    textFormat: Text.PlainText
                                    color: "#dce3f5"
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
                                    color: memCopyMouse.containsMouse ? "#16ffffff" : "transparent"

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
                                        onClicked: root.copyText(NovaDaemon.memoryNotice, "Copied memory")
                                    }
                                }

                                Rectangle {
                                    width: 22
                                    height: 22
                                    radius: 5
                                    color: memCloseMouse.containsMouse ? "#16ffffff" : "transparent"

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
                                        onClicked: NovaDaemon.memoryNotice = ""
                                    }
                                }
                            }
                        }
                    }

                    // ── Error Banner (thin left accent bar, height-capped & copyable) ──
                    Rectangle {
                        visible: NovaDaemon.chatError.length > 0
                        Layout.fillWidth: true
                        radius: 10
                        color: "#1ef38ba8"
                        implicitHeight: errCol.implicitHeight + 16

                        Rectangle {
                            anchors.left: parent.left
                            anchors.top: parent.top
                            anchors.bottom: parent.bottom
                            anchors.margins: 4
                            width: 2
                            radius: 1
                            color: "#e68ba4"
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
                                    color: "#f29cb4"
                                    font.family: Theme.fontUI
                                    font.pixelSize: 11
                                    font.weight: Font.DemiBold
                                }

                                Item { Layout.fillWidth: true }

                                Rectangle {
                                    height: 18
                                    radius: 5
                                    implicitWidth: errCopyLbl.implicitWidth + 10
                                    color: errCopyMouse.containsMouse ? "#28f38ba8" : "transparent"

                                    Text {
                                        id: errCopyLbl
                                        anchors.centerIn: parent
                                        text: "Copy"
                                        color: errCopyMouse.containsMouse ? Theme.textPrimary : "#d694a8"
                                        font.family: Theme.fontUI
                                        font.pixelSize: 10
                                        font.weight: Font.Medium
                                    }

                                    MouseArea {
                                        id: errCopyMouse
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: root.copyText(NovaDaemon.chatError, "Copied error")
                                    }
                                }

                                Rectangle {
                                    width: 18
                                    height: 18
                                    radius: 5
                                    color: errDismissMouse.containsMouse ? "#28f38ba8" : "transparent"

                                    Text {
                                        anchors.centerIn: parent
                                        text: "×"
                                        color: errDismissMouse.containsMouse ? Theme.textPrimary : "#d694a8"
                                        font.family: Theme.fontUI
                                        font.pixelSize: 12
                                    }

                                    MouseArea {
                                        id: errDismissMouse
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: NovaDaemon.chatError = ""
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
                                    text: NovaDaemon.chatError
                                    color: "#f0a4b9"
                                    selectionColor: "#45f38ba8"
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

        // ── 3. Flush Inline Drawers (mirrors AgentPopovers + AgentSearchDrawer + AgentSlashDrawer) ──
        Item {
            id: inlineDrawer
            visible: root.anyDrawerOpen
            Layout.fillWidth: true
            clip: true
            implicitHeight: {
                if (root.historyOpen) return Math.max(48, histCol.implicitHeight + 12);
                if (root.slashMenuOpen) return Math.max(48, slashDrawer.implicitHeight + 12);
                return 0;
            }

            Rectangle {
                anchors.top: parent.top
                anchors.left: parent.left
                anchors.right: parent.right
                height: 1
                color: "#18cdd6f4"
            }

            // 3a. Searchable History Drawer (mirrors AgentResumeDrawer / AgentSearchDrawer)
            ColumnLayout {
                id: histCol
                visible: root.historyOpen
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.topMargin: 6
                anchors.leftMargin: 12
                anchors.rightMargin: 12
                spacing: 6

                RowLayout {
                    Layout.fillWidth: true
                    Layout.leftMargin: 4
                    Layout.rightMargin: 4
                    spacing: 6

                    Text {
                        text: root.allThreadsList.length > 0
                            ? ("Chat History · " + root.allThreadsList.length)
                            : "Chat History"
                        color: Theme.textMuted
                        font.family: Theme.fontUI
                        font.pixelSize: 10
                        font.weight: Font.DemiBold
                    }

                    Item { Layout.fillWidth: true }

                    Text {
                        text: "↑↓ · ↵ open · Esc"
                        color: Theme.textDim
                        font.family: Theme.fontIcon
                        font.pixelSize: 9
                    }
                }

                // Recessed dark search bar (exact match to AgentSearchDrawer)
                Rectangle {
                    Layout.fillWidth: true
                    height: 30
                    radius: 8
                    color: "#4d080810"

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 10
                        anchors.rightMargin: 10
                        spacing: 8

                        Text {
                            text: "󰍉"
                            color: Theme.textMuted
                            font.family: Theme.fontIcon
                            font.pixelSize: 12
                        }

                        Item {
                            Layout.fillWidth: true
                            height: 20

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                visible: historySearchInput.text.length === 0
                                text: "Search chats…"
                                color: Theme.textDim
                                font.family: Theme.fontUI
                                font.pixelSize: 11
                            }

                            TextInput {
                                id: historySearchInput
                                anchors.fill: parent
                                verticalAlignment: TextInput.AlignVCenter
                                color: Theme.textPrimary
                                selectionColor: "#4089b4fa"
                                selectedTextColor: Theme.textPrimary
                                font.family: Theme.fontUI
                                font.pixelSize: 11
                                clip: true

                                onTextChanged: root.historySelectedIndex = 0
                                Keys.onPressed: event => {
                                    if ((event.modifiers & Qt.AltModifier) && !(event.modifiers & Qt.ControlModifier)) {
                                        const num = event.key - Qt.Key_1;
                                        if (num >= 0 && num < 7 && typeof IslandState !== "undefined") {
                                            IslandState.selectTabIndex(num);
                                            event.accepted = true;
                                            return;
                                        }
                                    }
                                    if (event.key === Qt.Key_Down) {
                                        const cnt = root.filteredHistoryThreads.length;
                                        if (cnt > 0 && root.historySelectedIndex < cnt - 1) {
                                            root.historySelectedIndex++;
                                            histList.positionViewAtIndex(root.historySelectedIndex, ListView.Contain);
                                        }
                                        event.accepted = true;
                                        return;
                                    }
                                    if (event.key === Qt.Key_Up) {
                                        if (root.historySelectedIndex > 0) {
                                            root.historySelectedIndex--;
                                            histList.positionViewAtIndex(root.historySelectedIndex, ListView.Contain);
                                        }
                                        event.accepted = true;
                                        return;
                                    }
                                    if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                                        const list = root.filteredHistoryThreads;
                                        if (list.length > 0) {
                                            const pick = list[Math.max(0, Math.min(list.length - 1, root.historySelectedIndex))];
                                            if (pick && pick.id) root.selectChatThread(pick.id);
                                        }
                                        event.accepted = true;
                                        return;
                                    }
                                    if (event.key === Qt.Key_Escape) {
                                        root.closeHistoryDrawer();
                                        event.accepted = true;
                                        return;
                                    }
                                }
                            }
                        }

                        Text {
                            visible: historySearchInput.text.length > 0
                            text: "×"
                            color: histClearMouse.containsMouse ? Theme.textPrimary : Theme.textDim
                            font.family: Theme.fontUI
                            font.pixelSize: 13

                            MouseArea {
                                id: histClearMouse
                                anchors.fill: parent
                                anchors.margins: -4
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    historySearchInput.text = "";
                                    historySearchInput.forceActiveFocus();
                                }
                            }
                        }
                    }
                }

                Text {
                    visible: root.filteredHistoryThreads.length === 0
                    Layout.fillWidth: true
                    Layout.topMargin: 8
                    Layout.bottomMargin: 8
                    horizontalAlignment: Text.AlignHCenter
                    text: root.allThreadsList.length === 0 ? "No saved chats yet" : "No matching chats"
                    color: Theme.textDim
                    font.family: Theme.fontUI
                    font.pixelSize: 11
                }

                ListView {
                    id: histList
                    visible: root.filteredHistoryThreads.length > 0
                    Layout.fillWidth: true
                    Layout.preferredHeight: Math.min(200, Math.max(36, root.filteredHistoryThreads.length * 38 - 2))
                    spacing: 2
                    clip: true
                    boundsBehavior: Flickable.StopAtBounds
                    model: root.filteredHistoryThreads

                    delegate: Rectangle {
                        id: hRow
                        required property var modelData
                        required property int index

                        readonly property bool kbSelected: hRow.index === root.historySelectedIndex
                        readonly property bool isActive: !!(hRow.modelData && hRow.modelData.id === root.activeThreadId)
                        readonly property bool isLive: root.isLiveThread(hRow.modelData)
                        readonly property bool isPinned: !!(hRow.modelData && hRow.modelData.pinned)
                        readonly property int msgCount: (hRow.modelData && Array.isArray(hRow.modelData.messages))
                            ? hRow.modelData.messages.length
                            : 0
                        readonly property string relTime: root.formatRelativeTime(hRow.modelData ? (hRow.modelData.updatedAt || hRow.modelData.createdAt) : "")
                        readonly property string metaLine: {
                            const parts = [];
                            if (hRow.isLive) parts.push("Live voice");
                            else parts.push("Chat");
                            if (hRow.msgCount > 0) parts.push(hRow.msgCount + (hRow.msgCount === 1 ? " msg" : " msgs"));
                            if (hRow.relTime.length > 0) parts.push(hRow.relTime);
                            if (hRow.isActive) parts.push("active");
                            return parts.join(" · ");
                        }

                        width: histList.width
                        height: 36
                        radius: 7
                        color: (hRow.kbSelected || hRow.isActive)
                            ? Theme.islandPill
                            : (hMouse.containsMouse ? Theme.glassPillHover : "transparent")

                        MouseArea {
                            id: hMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.selectChatThread(hRow.modelData.id)
                        }

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 10
                            anchors.rightMargin: 8
                            spacing: 8

                            Text {
                                text: hRow.isPinned ? "󰐃" : (hRow.isLive ? "󰍬" : "󰭹")
                                color: hRow.isPinned
                                    ? Theme.yellow
                                    : (hRow.isLive
                                        ? "#cba6f7"
                                        : ((hRow.kbSelected || hRow.isActive) ? Theme.accent : Theme.textMuted))
                                font.family: Theme.fontIcon
                                font.pixelSize: 12
                            }

                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 0

                                Text {
                                    Layout.fillWidth: true
                                    text: root.threadDisplayTitle(hRow.modelData)
                                    color: (hRow.kbSelected || hRow.isActive) ? Theme.textPrimary : Theme.textSecondary
                                    font.family: Theme.fontUI
                                    font.pixelSize: 11
                                    font.weight: (hRow.kbSelected || hRow.isActive) ? Font.DemiBold : Font.Normal
                                    elide: Text.ElideRight
                                }

                                Text {
                                    Layout.fillWidth: true
                                    text: hRow.metaLine
                                    color: Theme.textDim
                                    font.family: Theme.fontIcon
                                    font.pixelSize: 9
                                    elide: Text.ElideRight
                                }
                            }

                            Rectangle {
                                width: 22
                                height: 22
                                radius: 5
                                opacity: (hMouse.containsMouse || hDelMouse.containsMouse) ? 1.0 : 0.0
                                visible: opacity > 0.01
                                color: hDelMouse.containsMouse ? "#28f38ba8" : "transparent"

                                Text {
                                    anchors.centerIn: parent
                                    text: "󰆴"
                                    color: hDelMouse.containsMouse ? Theme.red : Theme.textDim
                                    font.family: Theme.fontIcon
                                    font.pixelSize: 11
                                }

                                MouseArea {
                                    id: hDelMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: mouse => {
                                        mouse.accepted = true;
                                        const tid = hRow.modelData.id;
                                        root.showToast("Deleted chat");
                                        NovaDaemon.deleteThread(tid);
                                    }
                                }
                            }
                        }
                    }
                }
            }

            // 3b. "/" Command Drawer (reuses AgentSlashDrawer directly)
            AgentSlashDrawer {
                id: slashDrawer
                visible: root.slashMenuOpen && !root.historyOpen
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.topMargin: 6
                anchors.leftMargin: 12
                anchors.rightMargin: 12
                controller: root
                title: "Commands"
                maxListHeight: 188
                items: root.filteredSlashItems
                selectedIndex: root.slashSelectedIndex
            }
        }

        // ── 4. Flush Bottom Composer Dock (mirrors AgentComposerDock) ──
        Item {
            id: composerDock
            readonly property bool showTopDivider: msgFeed.visible || inlineDrawer.visible
            Layout.fillWidth: true
            implicitHeight: dockCol.implicitHeight + 14

            Rectangle {
                visible: composerDock.showTopDivider
                anchors.top: parent.top
                anchors.left: parent.left
                anchors.right: parent.right
                height: 1
                color: "#18ffffff"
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

                // Quiet voice recording / transcribing status strip
                RowLayout {
                    visible: NovaDaemon.voiceState === "recording" || NovaDaemon.voiceState === "transcribing"
                    Layout.fillWidth: true
                    spacing: 7

                    Rectangle {
                        width: 6
                        height: 6
                        radius: 3
                        color: NovaDaemon.voiceState === "recording" ? Theme.red : U.C.link

                        SequentialAnimation on opacity {
                            running: root.visible && (NovaDaemon.voiceState === "recording" || NovaDaemon.voiceState === "transcribing")
                            loops: Animation.Infinite
                            NumberAnimation { from: 1.0; to: 0.25; duration: 640; easing.type: Easing.InOutSine }
                            NumberAnimation { from: 0.25; to: 1.0; duration: 640; easing.type: Easing.InOutSine }
                        }
                    }

                    Text {
                        text: NovaDaemon.voiceState === "recording"
                            ? ("Listening · " + NovaDaemon.voiceElapsedText + " — click Voice to finish")
                            : "Transcribing speech to text…"
                        color: NovaDaemon.voiceState === "recording" ? Theme.red : U.C.link
                        font.family: Theme.fontUI
                        font.pixelSize: 11
                        font.weight: Font.Medium
                    }

                    Item { Layout.fillWidth: true }

                    Rectangle {
                        visible: NovaDaemon.voiceState === "recording"
                        height: 18
                        radius: 5
                        implicitWidth: cancelLbl.implicitWidth + 10
                        color: cancelTxtMouse.containsMouse ? "#30f38ba8" : "transparent"

                        Text {
                            id: cancelLbl
                            anchors.centerIn: parent
                            text: "Cancel"
                            color: cancelTxtMouse.containsMouse ? Theme.red : Theme.textMuted
                            font.family: Theme.fontUI
                            font.pixelSize: 10
                            font.weight: Font.Medium
                        }

                        MouseArea {
                            id: cancelTxtMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: NovaDaemon.cancelVoiceActive()
                        }
                    }
                }

                // Auto-growing borderless multiline TextEdit
                Flickable {
                    id: inputFlick
                    Layout.fillWidth: true
                    Layout.preferredHeight: Math.min(96, Math.max(34, chatInput.contentHeight + 10))
                    contentWidth: width
                    contentHeight: chatInput.contentHeight + 10
                    clip: true
                    boundsBehavior: Flickable.StopAtBounds

                    TextEdit {
                        id: chatInput
                        width: inputFlick.width
                        y: 4
                        wrapMode: TextEdit.Wrap
                        color: Theme.textPrimary
                        selectionColor: "#5589b4fa"
                        selectedTextColor: Theme.textPrimary
                        font.family: Theme.fontUI
                        font.pixelSize: 13

                        onActiveFocusChanged: {
                            if (activeFocus) IslandState.navZone = "content";
                        }

                        onTextChanged: {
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

                        Keys.onPressed: event => root.handleComposerKey(event)
                    }

                    Text {
                        anchors.left: parent.left
                        anchors.right: parent.right
                        y: 4
                        visible: chatInput.text.length === 0
                        text: "Ask NOVA… (/ commands · ⇧↵ newline)"
                        color: Theme.textMuted
                        font.family: Theme.fontUI
                        font.pixelSize: 12
                        elide: Text.ElideRight
                    }
                }

                // Monochrome Instrument Toolbar (matches AgentComposerDock)
                RowLayout {
                    Layout.fillWidth: true
                    height: 26
                    spacing: 4

                    // Voice dictation chip
                    Rectangle {
                        readonly property bool isRec: NovaDaemon.voiceState === "recording"
                        readonly property bool isTrans: NovaDaemon.voiceState === "transcribing"

                        Layout.alignment: Qt.AlignVCenter
                        implicitWidth: micRow.implicitWidth + 12
                        height: 24
                        radius: 6
                        color: isRec
                            ? (micMouse.containsMouse ? "#45f38ba8" : "#28f38ba8")
                            : (isTrans
                                ? "#2289b4fa"
                                : (micMouse.containsMouse ? Theme.glassPillHover : "transparent"))

                        RowLayout {
                            id: micRow
                            anchors.centerIn: parent
                            spacing: 5

                            Text {
                                text: parent.parent.isRec ? "■" : "󰍬"
                                color: parent.parent.isRec
                                    ? Theme.red
                                    : (parent.parent.isTrans ? U.C.link : Theme.textSubtext0)
                                font.family: Theme.fontIcon
                                font.pixelSize: 11
                            }

                            Text {
                                text: parent.parent.isRec
                                    ? NovaDaemon.voiceElapsedText
                                    : (parent.parent.isTrans ? "Transcribing" : "Voice")
                                color: parent.parent.isRec
                                    ? Theme.red
                                    : (parent.parent.isTrans
                                        ? U.C.link
                                        : (micMouse.containsMouse ? Theme.textPrimary : Theme.textSecondary))
                                font.family: parent.parent.isRec ? Theme.fontIcon : Theme.fontUI
                                font.pixelSize: 11
                                font.weight: parent.parent.isRec ? Font.DemiBold : Font.Medium
                            }
                        }

                        MouseArea {
                            id: micMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            enabled: NovaDaemon.voiceState !== "transcribing"
                            cursorShape: Qt.PointingHandCursor
                            onClicked: NovaDaemon.toggleVoiceDictation()
                        }
                    }

                    // Shared Memory quick toggle
                    Rectangle {
                        Layout.alignment: Qt.AlignVCenter
                        implicitWidth: memChipRow.implicitWidth + 12
                        height: 24
                        radius: 6
                        color: NovaDaemon.memoryNotice.length > 0
                            ? Theme.islandPill
                            : (memChipMouse.containsMouse ? Theme.glassPillHover : "transparent")

                        RowLayout {
                            id: memChipRow
                            anchors.centerIn: parent
                            spacing: 5

                            Text {
                                text: "󰍩"
                                color: NovaDaemon.memoryNotice.length > 0 ? Theme.accent : Theme.textSubtext0
                                font.family: Theme.fontIcon
                                font.pixelSize: 11
                            }

                            Text {
                                text: "Memory"
                                color: NovaDaemon.memoryNotice.length > 0
                                    ? Theme.textPrimary
                                    : (memChipMouse.containsMouse ? Theme.textPrimary : Theme.textSecondary)
                                font.family: Theme.fontUI
                                font.pixelSize: 11
                            }
                        }

                        MouseArea {
                            id: memChipMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                if (NovaDaemon.memoryNotice.length > 0) {
                                    NovaDaemon.memoryNotice = "";
                                } else {
                                    NovaDaemon.showMemory();
                                    Qt.callLater(() => root.scrollToBottom());
                                }
                                chatInput.forceActiveFocus();
                            }
                        }
                    }

                    // Quiet active model label (shown once here instead of repeating under every bubble)
                    Text {
                        visible: root.activeThreadModel.length > 0
                        Layout.alignment: Qt.AlignVCenter
                        Layout.leftMargin: 6
                        text: root.activeThreadModel
                        color: Theme.textMuted
                        font.family: Theme.fontIcon
                        font.pixelSize: 10
                        elide: Text.ElideRight
                        Layout.maximumWidth: 160
                    }

                    Item { Layout.fillWidth: true }

                    // Quiet whisper key hint (matches AgentComposerDock)
                    Text {
                        visible: !NovaDaemon.chatStreaming && NovaDaemon.voiceState !== "recording" && NovaDaemon.voiceState !== "transcribing"
                        Layout.alignment: Qt.AlignVCenter
                        Layout.rightMargin: 6
                        text: "/ commands · ^N new · ↑ bar"
                        color: Theme.textDim
                        font.family: Theme.fontUI
                        font.pixelSize: 10
                    }

                    // Adaptive Send / Stop button (matches AgentComposerDock actionBtn)
                    Rectangle {
                        id: actionBtn
                        readonly property bool showStop: NovaDaemon.chatStreaming
                        readonly property bool canSend: chatInput.text.trim().length > 0

                        Layout.alignment: Qt.AlignVCenter
                        implicitWidth: actionLbl.implicitWidth + 16
                        height: 24
                        radius: 7
                        color: actionBtn.showStop
                            ? (actionMouse.containsMouse ? "#45f38ba8" : "#28f38ba8")
                            : (actionBtn.canSend
                                ? (actionMouse.containsMouse ? Theme.islandPillHover : Theme.islandPill)
                                : (actionMouse.containsMouse ? Theme.glassPillHover : "transparent"))

                        Text {
                            id: actionLbl
                            anchors.centerIn: parent
                            text: actionBtn.showStop ? "Stop" : "Send"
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
                                if (actionBtn.showStop) NovaDaemon.stopChat();
                                else root.sendCurrentPrompt();
                            }
                        }
                    }
                }
            }
        }
    }
}
