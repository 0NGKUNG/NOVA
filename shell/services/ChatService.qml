pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import "../config"
import "."

// Daemon-backed Quick Chat threads, streaming state (with streamingThreadId), and shared memory.
// Uses native FileView on XDG_RUNTIME_DIR (tmpfs) so open tabs reset automatically on reboot
// while full conversation history remains saved in the daemon.
Singleton {
    id: root

    property var chatThreads: []
    property var openChatTabIds: ({})
    property string activeThreadId: ""
    property bool chatStreaming: false
    property string chatRunId: ""
    property string streamingThreadId: ""
    property string chatStreamBuffer: ""
    property string chatStreamReasoning: ""
    property string chatError: ""
    property string chatPersonaId: "general"
    property string chatProvider: "cli_agy"
    property string memoryNotice: ""
    property var pendingAttachments: []

    function addPendingAttachment(att) {
        if (!att || !att.dataUrl) return;
        const id = String(att.id || ("att-" + Date.now()));
        const cur = Array.isArray(root.pendingAttachments) ? root.pendingAttachments.slice() : [];
        for (let i = 0; i < cur.length; i++) {
            if (cur[i] && cur[i].id === id) return;
        }
        cur.push(att);
        root.pendingAttachments = cur;
    }

    function removePendingAttachment(id) {
        const cur = Array.isArray(root.pendingAttachments) ? root.pendingAttachments : [];
        root.pendingAttachments = cur.filter(a => a && String(a.id) !== String(id));
    }

    function clearPendingAttachments() {
        root.pendingAttachments = [];
    }

    readonly property string openTabsPath: (Quickshell.env("XDG_RUNTIME_DIR") || "/tmp") + "/nova-open-chat-tabs.json"

    Component.onCompleted: {
        if (DaemonClient.tokenReady) root.refreshChatThreads();
    }

    FileView {
        id: openChatTabsFile
        path: root.openTabsPath
        preload: true
        atomicWrites: true
        printErrors: false
        onLoaded: {
            const raw = String(openChatTabsFile.text() || "").trim();
            if (!raw) return;
            try {
                const parsed = JSON.parse(raw);
                if (parsed && typeof parsed === "object" && !Array.isArray(parsed)) {
                    const merged = Object.assign({}, parsed, root.openChatTabIds);
                    root.openChatTabIds = merged;
                    if (!root.activeThreadId && root.chatThreads.length > 0) {
                        for (let i = 0; i < root.chatThreads.length; i++) {
                            const th = root.chatThreads[i];
                            if (th && merged[th.id] === true) {
                                root.activeThreadId = th.id;
                                if (th.personaId) root.chatPersonaId = th.personaId;
                                break;
                            }
                        }
                    }
                }
            } catch (e) {}
        }
    }

    function _saveOpenChatTabIds() {
        try {
            openChatTabsFile.setText(JSON.stringify(root.openChatTabIds || ({})));
        } catch (e) {}
    }

    function _markTabOpen(id) {
        if (!id || id === "draft-thread") return;
        if (root.openChatTabIds && root.openChatTabIds[id] === true) return;
        const copy = Object.assign({}, root.openChatTabIds || ({}));
        copy[id] = true;
        root.openChatTabIds = copy;
        root._saveOpenChatTabIds();
    }

    readonly property var activeThread: {
        if (activeThreadId) {
            for (let i = 0; i < chatThreads.length; i++) {
                if (chatThreads[i] && chatThreads[i].id === activeThreadId) {
                    return chatThreads[i];
                }
            }
        }
        const open = openChatTabIds || ({});
        for (let i = 0; i < chatThreads.length; i++) {
            if (chatThreads[i] && open[chatThreads[i].id] === true) {
                return chatThreads[i];
            }
        }
        return {
            id: "draft-thread",
            title: "Quick Chat",
            provider: chatProvider,
            personaId: chatPersonaId,
            messages: []
        };
    }

    Connections {
        target: DaemonClient
        function onConnectionReady() {
            root.refreshChatThreads();
        }
        function onDisconnected() {
            root.chatStreaming = false;
            root.chatRunId = "";
            root.streamingThreadId = "";
            root.chatStreamBuffer = "";
            root.chatStreamReasoning = "";
        }
        function onChatStreamReceived(ev) {
            root._handleChatStream(ev);
        }
    }

    function _handleChatStream(ev) {
        const kind = ev.event || "";
        if (kind === "start") {
            root.chatStreaming = true;
            root.chatRunId = ev.runId || "";
            if (ev.threadId) root.streamingThreadId = String(ev.threadId);
            root.chatStreamBuffer = "";
            root.chatStreamReasoning = "";
            root.chatError = "";
        } else if (kind === "delta") {
            if (!root.chatStreaming) return;
            if (ev.runId && root.chatRunId && ev.runId !== root.chatRunId) return;
            root.chatStreamBuffer += (ev.delta || "");
        } else if (kind === "reasoning") {
            if (!root.chatStreaming) return;
            if (ev.runId && root.chatRunId && ev.runId !== root.chatRunId) return;
            if (root.chatStreamReasoning.length > 0) root.chatStreamReasoning += "\n";
            root.chatStreamReasoning += (ev.text || "");
        } else if (kind === "done") {
            if (!root.chatStreaming) return;
            if (ev.runId && root.chatRunId && ev.runId !== root.chatRunId) return;
            const finalContent = ev.content !== undefined && ev.content !== null
                ? String(ev.content)
                : root.chatStreamBuffer;
            const finalReasoning = ev.reasoning || (root.chatStreamReasoning.length > 0 ? root.chatStreamReasoning : null);
            const msg = {
                id: ev.messageId || ("chatmsg-" + Date.now()),
                role: "assistant",
                content: finalContent,
                reasoning: finalReasoning,
                attachments: [],
                provider: ev.provider || root.chatProvider,
                model: ev.model || null,
                createdAt: new Date().toISOString(),
                error: null
            };
            root.appendMessageToThread(ev.threadId || root.streamingThreadId || root.activeThreadId, msg, ev.cliConversationId || null);
            root.chatStreaming = false;
            root.chatRunId = "";
            root.streamingThreadId = "";
            root.chatStreamBuffer = "";
            root.chatStreamReasoning = "";
            root.saveChatThreads();
        } else if (kind === "error") {
            if (ev.runId && root.chatRunId && ev.runId !== root.chatRunId) return;
            root.chatStreaming = false;
            root.chatRunId = "";
            root.streamingThreadId = "";
            root.chatError = ev.error || "Chat request failed";
            root.chatStreamBuffer = "";
            root.chatStreamReasoning = "";
        }
    }

    function refreshChatThreads() {
        DaemonClient.apiRequest("GET", "/api/chat/threads", null, res => {
            if (res && Array.isArray(res.threads)) {
                root.chatThreads = res.threads;
                if (!root.activeThreadId && res.threads.length > 0) {
                    const open = root.openChatTabIds || ({});
                    for (let i = 0; i < res.threads.length; i++) {
                        const th = res.threads[i];
                        if (th && open[th.id] === true) {
                            root.activeThreadId = th.id;
                            if (th.personaId) root.chatPersonaId = th.personaId;
                            break;
                        }
                    }
                }
            }
        }, null);
    }

    function saveChatThreads() {
        DaemonClient.apiRequest("POST", "/api/chat/threads", { threads: root.chatThreads }, null, null);
    }

    function ensureChatThread() {
        let tid = root.activeThreadId;
        for (let i = 0; i < chatThreads.length; i++) {
            if (chatThreads[i] && chatThreads[i].id === tid) {
                root._markTabOpen(tid);
                return tid;
            }
        }
        return createNewThread();
    }

    function createLiveThread(title, modeId, modelName) {
        const now = new Date().toISOString();
        const tid = "live-" + Date.now() + "-" + Math.floor(Math.random() * 1000);
        const t = {
            id: tid,
            title: String(title || "Live Voice"),
            createdAt: now,
            updatedAt: now,
            pinned: false,
            ephemeral: false,
            provider: "gemini",
            model: modelName || "gemini-live-1",
            effort: null,
            personaId: String(modeId || "live"),
            cliConversationId: null,
            cliProvider: null,
            messages: []
        };
        root.chatThreads = [t].concat(root.chatThreads);
        root._markTabOpen(tid);
        root.activeThreadId = tid;
        root.chatError = "";
        saveChatThreads();
        return tid;
    }

    function appendLiveTurnMessage(threadId, role, text, modelName) {
        const clean = String(text || "").trim();
        if (!clean) return;
        const tid = (threadId && threadId.length > 0) ? threadId : root.ensureChatThread();
        const msg = {
            id: "livemsg-" + Date.now() + "-" + Math.floor(Math.random() * 1000),
            role: role,
            content: clean,
            reasoning: null,
            transcript: null,
            attachments: [],
            provider: "gemini",
            model: role === "assistant" ? (modelName || "gemini-live-1") : null,
            createdAt: new Date().toISOString(),
            error: null
        };
        root.appendMessageToThread(tid, msg, null);
        root.saveChatThreads();
    }

    function appendSystemNoteToChat(label, markdownText, transcriptText) {
        const tid = ensureChatThread();
        const msg = {
            id: "voicemsg-" + Date.now() + "-" + Math.floor(Math.random() * 1000),
            role: "assistant",
            content: String(markdownText || ""),
            reasoning: null,
            transcript: (transcriptText && String(transcriptText).trim().length > 0)
                ? String(transcriptText)
                : null,
            attachments: [],
            provider: "gemini",
            model: String(label || "voice"),
            createdAt: new Date().toISOString(),
            error: null
        };
        root.appendMessageToThread(tid, msg, null);
        root.saveChatThreads();
    }

    function createNewThread() {
        const now = new Date().toISOString();
        const tid = "thread-" + Date.now() + "-" + Math.floor(Math.random() * 1000);
        const t = {
            id: tid,
            title: "Quick Chat",
            createdAt: now,
            updatedAt: now,
            pinned: false,
            ephemeral: false,
            provider: root.chatProvider,
            model: null,
            effort: null,
            personaId: root.chatPersonaId,
            cliConversationId: null,
            cliProvider: null,
            messages: []
        };
        root.chatThreads = [t].concat(root.chatThreads);
        root._markTabOpen(tid);
        root.activeThreadId = tid;
        root.chatError = "";
        saveChatThreads();
        return tid;
    }

    function selectThread(id) {
        if (!id || id === "draft-thread") return;
        root._markTabOpen(id);
        root.activeThreadId = id;
        root.chatError = "";
        for (let i = 0; i < chatThreads.length; i++) {
            if (chatThreads[i] && chatThreads[i].id === id && chatThreads[i].personaId) {
                root.chatPersonaId = chatThreads[i].personaId;
                break;
            }
        }
    }

    function closeChatTab(id) {
        if (!id || id === "draft-thread") return;
        const copy = Object.assign({}, root.openChatTabIds || ({}));
        delete copy[id];
        root.openChatTabIds = copy;
        root._saveOpenChatTabIds();
        if (root.activeThreadId === id) {
            let nextId = "";
            for (let i = 0; i < chatThreads.length; i++) {
                const th = chatThreads[i];
                if (th && copy[th.id] === true) {
                    nextId = th.id;
                    break;
                }
            }
            root.activeThreadId = nextId;
        }
    }

    function deleteThread(id) {
        const next = [];
        for (let i = 0; i < chatThreads.length; i++) {
            if (chatThreads[i] && chatThreads[i].id !== id) next.push(chatThreads[i]);
        }
        root.chatThreads = next;
        if (root.openChatTabIds && root.openChatTabIds[id]) {
            const copy = Object.assign({}, root.openChatTabIds);
            delete copy[id];
            root.openChatTabIds = copy;
            root._saveOpenChatTabIds();
        }
        if (root.activeThreadId === id) {
            const open = root.openChatTabIds || ({});
            let nextId = "";
            for (let i = 0; i < next.length; i++) {
                if (next[i] && open[next[i].id] === true) {
                    nextId = next[i].id;
                    break;
                }
            }
            root.activeThreadId = nextId;
        }
        saveChatThreads();
    }

    function appendMessageToThread(threadId, msgObj, cliConvId) {
        const next = [];
        let found = false;
        const now = new Date().toISOString();
        for (let i = 0; i < chatThreads.length; i++) {
            const t = chatThreads[i];
            if (!t) continue;
            if (t.id === threadId) {
                found = true;
                const copy = Object.assign({}, t);
                const msgs = Array.isArray(t.messages) ? t.messages.slice() : [];
                msgs.push(msgObj);
                copy.messages = msgs;
                copy.updatedAt = now;
                if (msgObj.role === "user" && (!copy.title || copy.title === "Quick Chat")) {
                    copy.title = String(msgObj.content || "").slice(0, 40) || "Quick Chat";
                }
                if (cliConvId) {
                    copy.cliConversationId = cliConvId;
                    copy.cliProvider = root.chatProvider;
                }
                next.push(copy);
            } else {
                next.push(t);
            }
        }
        if (found) root.chatThreads = next;
    }

    function sendChatMessage(promptText) {
        const clean = (promptText || "").trim();
        if (!clean || root.chatStreaming) return;

        let tid = root.activeThreadId;
        let targetThread = null;
        for (let i = 0; i < chatThreads.length; i++) {
            if (chatThreads[i] && chatThreads[i].id === tid) {
                targetThread = chatThreads[i];
                break;
            }
        }
        if (!targetThread) {
            tid = createNewThread();
            targetThread = chatThreads[0];
        }

        const priorMessages = Array.isArray(targetThread.messages) ? targetThread.messages.slice() : [];
        const atts = Array.isArray(root.pendingAttachments) ? root.pendingAttachments.slice() : [];
        root.pendingAttachments = [];
        const userMsg = {
            id: "msg-" + Date.now() + "-" + Math.floor(Math.random() * 1000),
            role: "user",
            content: clean,
            reasoning: null,
            attachments: atts,
            provider: root.chatProvider,
            model: null,
            createdAt: new Date().toISOString(),
            error: null
        };

        root.chatError = "";
        root.chatStreaming = true;
        root.streamingThreadId = tid;
        root.chatStreamBuffer = "";
        root.chatStreamReasoning = "";
        appendMessageToThread(tid, userMsg, null);
        saveChatThreads();

        const sameProvider = !targetThread.provider || targetThread.provider === root.chatProvider;
        const isLiveModel = /^(gemini-4-live|gemini-live-)/.test(String(targetThread.model || ""));
        const sendModel = (sameProvider && !isLiveModel) ? (targetThread.model || null) : null;
        const sendEffort = sameProvider ? (targetThread.effort || null) : null;

        DaemonClient.apiRequest("POST", "/api/chat/send", {
            threadId: tid,
            provider: root.chatProvider,
            model: sendModel,
            effort: sendEffort,
            personaId: root.chatPersonaId,
            cliConversationId: targetThread.cliConversationId || null,
            cliProvider: targetThread.cliProvider || null,
            messages: priorMessages,
            prompt: clean,
            attachments: atts
        }, res => {
            if (res && res.runId) root.chatRunId = res.runId;
        }, err => {
            root.chatStreaming = false;
            root.streamingThreadId = "";
            root.chatError = err || "Failed to send chat prompt";
        });
    }

    function stopChat() {
        if (!root.chatRunId) {
            root.chatStreaming = false;
            root.streamingThreadId = "";
            return;
        }
        DaemonClient.apiRequest("POST", "/api/chat/stop", { runId: root.chatRunId }, () => {
            root.chatStreaming = false;
            root.chatRunId = "";
            root.streamingThreadId = "";
        }, null);
    }

    // ---- Shared Memory Helpers ----
    function formatMemoryNotice(res, header) {
        const facts = (res && Array.isArray(res.facts)) ? res.facts : [];
        const recent = (res && Array.isArray(res.recentSessions)) ? res.recentSessions : [];
        const lines = [];
        if (header) lines.push(header);
        if (facts.length === 0 && recent.length === 0) {
            lines.push("No shared memories saved yet.");
            lines.push("Try /remember <fact> or chat via Super + Space.");
        } else {
            if (facts.length > 0) {
                lines.push("Facts:");
                for (let i = 0; i < facts.length; i++) lines.push("• " + facts[i]);
            }
            if (recent.length > 0) {
                if (facts.length > 0) lines.push("");
                lines.push("Recent:");
                for (let j = 0; j < recent.length; j++) lines.push("• " + recent[j]);
            }
        }
        return lines.join("\n");
    }

    function showMemory() {
        root.chatError = "";
        DaemonClient.apiRequest("GET", "/api/chat/memory", null, res => {
            root.memoryNotice = root.formatMemoryNotice(res, "Shared memory (memory.md)");
        }, err => {
            root.chatError = err || "Failed to load memory";
        });
    }

    function rememberFact(fact) {
        const clean = String(fact || "").trim();
        if (!clean) {
            root.showMemory();
            return;
        }
        root.chatError = "";
        DaemonClient.apiRequest("POST", "/api/chat/memory/remember", { fact: clean }, res => {
            root.memoryNotice = root.formatMemoryNotice(res, "Saved to memory: " + clean);
        }, err => {
            root.chatError = err || "Failed to save memory";
        });
    }

    function forgetMemory(keyword) {
        const clean = String(keyword || "").trim();
        if (!clean) {
            root.showMemory();
            return;
        }
        root.chatError = "";
        DaemonClient.apiRequest("POST", "/api/chat/memory/forget", { keyword: clean }, res => {
            const removed = (res && res.removed !== undefined) ? Number(res.removed) : 0;
            const head = removed > 0
                ? ("Removed " + removed + " matching memory item" + (removed === 1 ? "" : "s") + ".")
                : ("No memory matched \"" + clean + "\".");
            root.memoryNotice = root.formatMemoryNotice(res, head);
        }, err => {
            root.chatError = err || "Failed to update memory";
        });
    }
}
