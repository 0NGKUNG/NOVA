import QtQuick
import "."

// Clipboard, Search, and Agent/Chat domain IPC action dispatcher for IslandIpc.
QtObject {
    id: root

    property var snapshots: null

    function _findClipItem(args) {
        const list = ClipboardService.items || [];
        if (args.id !== undefined && args.id !== null && String(args.id).length > 0) {
            const idStr = String(args.id);
            for (let i = 0; i < list.length; i++) {
                if (list[i] && String(list[i].id) === idStr) return list[i];
            }
            return null;
        }
        if (args.index !== undefined && args.index !== null && !isNaN(Number(args.index))) {
            const idx = Math.floor(Number(args.index));
            return (idx >= 0 && idx < list.length) ? list[idx] : null;
        }
        const q = String(args.query || "").trim().toLowerCase();
        if (q.length > 0) {
            for (let i = 0; i < list.length; i++) {
                const it = list[i];
                if (it && !it.isImage && String(it.preview || "").toLowerCase().indexOf(q) !== -1) {
                    return it;
                }
            }
        }
        return null;
    }

    function dispatchClip(action, args) {
        if (action === "list" || action === "search") {
            const q = String(args.query || "").trim().toLowerCase();
            const rawFilter = String(args.filter || "").trim().toLowerCase();
            let f = rawFilter || "all";
            if (f === "image") f = "images";
            else if (f === "pin") f = "pinned";
            else if (f === "txt") f = "text";
            const limit = Math.max(1, Math.min(25, Math.floor(Number(args.limit || 10))));
            const list = ClipboardService.items || [];
            const out = [];
            for (let i = 0; i < list.length && out.length < limit; i++) {
                const it = list[i];
                if (!it) continue;
                if (f === "pinned" && !it.pinned) continue;
                if (f === "images" && !it.isImage) continue;
                if (f === "text" && it.isImage) continue;
                if (q && (it.isImage || String(it.preview || "").toLowerCase().indexOf(q) === -1)) continue;
                out.push({
                    index: i,
                    id: String(it.id || ""),
                    isImage: !!it.isImage,
                    pinned: !!it.pinned,
                    preview: root.snapshots.clipText(it.preview || "", 120)
                });
            }
            if (args.open === true || IslandState.activeTab === "clip" || rawFilter.length > 0) {
                IslandState.clipFilterTarget = f;
                IslandState.clipQueryTarget = String(args.query || "").trim();
                IslandState.clipCommandSerial += 1;
            }
            if (args.open === true) {
                IslandState.openMode("clip");
            }
            return root.snapshots.ok("clip", action, out.length + " clipboard items", { items: out, filter: f });
        }
        if (action === "copy") {
            const it = root._findClipItem(args);
            if (!it) return root.snapshots.err("Clipboard item not found.");
            ClipboardService.copyItem(it);
            return root.snapshots.ok("clip", action, "Copied item to clipboard", { id: String(it.id || "") });
        }
        if (action === "pin" || action === "toggle_pin") {
            const it = root._findClipItem(args);
            if (!it) return root.snapshots.err("Clipboard item not found.");
            ClipboardService.togglePin(it);
            return root.snapshots.ok("clip", action, "Toggled pin on clipboard item", { id: String(it.id || "") });
        }
        if (action === "delete") {
            const it = root._findClipItem(args);
            if (!it) return root.snapshots.err("Clipboard item not found.");
            ClipboardService.deleteItem(it);
            return root.snapshots.ok("clip", action, "Deleted clipboard item", { id: String(it.id || "") });
        }
        if (action === "clear") {
            if (args.confirm !== true) {
                return root.snapshots.err("Pass confirm=true after asking the user before clearing clipboard history.", { requiresConfirmation: true });
            }
            ClipboardService.clearHistory();
            return root.snapshots.ok("clip", action, "Clipboard history cleared", { count: 0 });
        }
        return root.snapshots.err("Unknown clip action '" + action + "'.");
    }

    function dispatchSearch(action, args) {
        if (action === "calc") {
            const expr = String(args.expression || "").trim();
            if (!expr) return root.snapshots.err("Provide a math expression.");
            const arr = SearchService.evalCalc(expr);
            const first = (arr && arr.length > 0) ? arr[0] : null;
            const val = first && first.payload ? String(first.payload) : "";
            if (!val) return root.snapshots.err("Invalid math expression.");
            return root.snapshots.ok("search", action, expr + " = " + val, { expression: expr, result: val });
        }
        if (action === "query") {
            const q = String(args.query || "").trim();
            const hits = SearchService.queryResults(q).slice(0, 6).map(it => ({
                kind: String(it.kind || ""),
                title: root.snapshots.clipText(it.title || "", 80),
                subtitle: root.snapshots.clipText(it.subtitle || "", 80)
            }));
            if (args.open === true) {
                IslandState.openMode("search");
                IslandState.initialQuery = q;
            }
            return root.snapshots.ok("search", action, hits.length + " search results", { query: q, results: hits });
        }
        if (action === "run") {
            const q = String(args.query || "").trim();
            if (!q) return root.snapshots.err("Provide a search query to run.");
            const hits = SearchService.queryResults(q);
            if (!hits || hits.length === 0) return root.snapshots.err("No match found for '" + q + "'.");
            SearchService.executeItem(hits[0]);
            return root.snapshots.ok("search", action, "Executed: " + String(hits[0].title || q), { title: String(hits[0].title || "") });
        }
        return root.snapshots.err("Unknown search action '" + action + "'.");
    }

    function dispatchAgentChat(action, args) {
        if (action === "approve") {
            const res = PromptController.handlePromptAction("accept");
            return root.snapshots.ok("agent_chat", action, "Approval accepted", { result: res });
        }
        if (action === "deny") {
            const res = PromptController.handlePromptAction("deny");
            return root.snapshots.ok("agent_chat", action, "Approval denied", { result: res });
        }
        if (action === "skip_question") {
            if (!MissionControlService.urgentQuestion) return root.snapshots.err("No pending agent question.");
            PromptController.skipQuestion(MissionControlService.urgentQuestion);
            return root.snapshots.ok("agent_chat", action, "Skipped agent question", {});
        }
        if (action === "new_chat") {
            ChatService.createNewThread();
            if (args.open === true) IslandState.openMode("chat");
            return root.snapshots.ok("agent_chat", action, "Started new chat thread", {});
        }
        if (action === "new_agent") {
            AgentService.startNewAgentChat();
            if (args.open === true) IslandState.openMode("agents");
            return root.snapshots.ok("agent_chat", action, "Started new agent session", {});
        }
        if (action === "switch_chat") {
            const id = String(args.id || "").trim();
            const titleQ = String(args.title || "").trim().toLowerCase();
            const threads = ChatService.chatThreads || [];
            let target = null;
            for (let i = 0; i < threads.length; i++) {
                const th = threads[i];
                if (!th) continue;
                if (id && String(th.id) === id) { target = th; break; }
                if (titleQ && String(th.title || "").toLowerCase().indexOf(titleQ) !== -1) { target = th; break; }
            }
            if (!target) return root.snapshots.err("No matching chat thread found.");
            ChatService.selectThread(String(target.id));
            if (args.open === true) IslandState.openMode("chat");
            return root.snapshots.ok("agent_chat", action, "Switched chat to " + String(target.title || target.id), { id: String(target.id) });
        }
        if (action === "set_agent_model") {
            const qRaw = String(args.model || "").trim();
            const qLow = qRaw.toLowerCase();
            if (!qLow) return root.snapshots.err("Provide a model name or id (e.g. helium, neon, carbon, orchestrator).");
            const models = AgentService.agyModels || [];
            let match = null;
            for (let i = 0; i < models.length; i++) {
                const m = models[i];
                if (!m || !m.id) continue;
                const mid = String(m.id).toLowerCase();
                const mlbl = String(m.label || m.name || "").toLowerCase();
                if (mid === qLow) { match = m; break; }
                if (!match && (mid.indexOf(qLow) !== -1 || mlbl.indexOf(qLow) !== -1)) match = m;
            }
            if (!match) {
                const avail = models.slice(0, 12).map(m => ({ id: String(m.id || ""), label: String(m.label || m.name || m.id || "") }));
                return root.snapshots.err("No matching agent model for '" + qRaw + "'.", { availableModels: avail });
            }
            AgentService.selectModel(String(match.id));
            if (args.open === true) IslandState.openMode("agents");
            return root.snapshots.ok(
                "agent_chat",
                action,
                "Agent model: " + String(match.label || match.id),
                { id: String(match.id), label: String(match.label || match.name || match.id) }
            );
        }
        if (action === "close_chat_tab") {
            const threads = ChatService.chatThreads || [];
            if (args.all === true) {
                const open = ChatService.openChatTabIds || ({});
                let closed = 0;
                for (let i = 0; i < threads.length; i++) {
                    const th = threads[i];
                    if (th && th.id && open[th.id] === true) {
                        ChatService.closeChatTab(String(th.id));
                        closed += 1;
                    }
                }
                return root.snapshots.ok("agent_chat", action, "Closed " + closed + " chat tab(s) (saved in History)", { closedCount: closed });
            }
            const id = String(args.id || "").trim();
            const titleQ = String(args.title || "").trim().toLowerCase();
            let target = null;
            if (id || titleQ) {
                for (let i = 0; i < threads.length; i++) {
                    const th = threads[i];
                    if (!th) continue;
                    if (id && String(th.id) === id) { target = th; break; }
                    if (titleQ && String(th.title || "").toLowerCase().indexOf(titleQ) !== -1) { target = th; break; }
                }
                if (!target) return root.snapshots.err("No matching chat tab found.");
            } else {
                target = ChatService.activeThread;
            }
            if (!target || !target.id || target.id === "draft-thread") {
                return root.snapshots.err("No active chat tab to close.");
            }
            ChatService.closeChatTab(String(target.id));
            return root.snapshots.ok("agent_chat", action, "Closed chat tab: " + String(target.title || target.id), { id: String(target.id) });
        }
        if (action === "delete_chat") {
            if (args.confirm !== true) {
                return root.snapshots.err("Pass confirm=true after asking the user before deleting a chat.", { requiresConfirmation: true });
            }
            const id = String(args.id || "").trim();
            const titleQ = String(args.title || "").trim().toLowerCase();
            const threads = ChatService.chatThreads || [];
            let target = null;
            if (id || titleQ) {
                for (let i = 0; i < threads.length; i++) {
                    const th = threads[i];
                    if (!th) continue;
                    if (id && String(th.id) === id) { target = th; break; }
                    if (titleQ && String(th.title || "").toLowerCase().indexOf(titleQ) !== -1) { target = th; break; }
                }
                if (!target) return root.snapshots.err("No matching chat thread found.");
            } else {
                target = ChatService.activeThread;
            }
            if (!target || !target.id || target.id === "draft-thread") {
                return root.snapshots.err("No active chat thread to delete.");
            }
            ChatService.deleteThread(String(target.id));
            return root.snapshots.ok("agent_chat", action, "Deleted chat: " + String(target.title || target.id), { id: String(target.id) });
        }
        return root.snapshots.err("Unknown agent_chat action '" + action + "'.");
    }
}
