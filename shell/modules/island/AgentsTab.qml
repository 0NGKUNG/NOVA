import QtQuick
import QtQuick.Layouts
import Quickshell
import "../../config"
import "../../services"
import "agents"
import "agents/AgentSlashCatalog.js" as SlashCatalog
import "agents/AgentThemeUtils.js" as U

// Modular AGY Agent Cockpit coordinator:
//   - Slim controller (~500L) delegating UI to lazy-loaded drawers & pure JS helpers.
//   - Full keyboard control; normal Esc never closes the notch.
//   - External contracts preserved: preferredWidth, preferredHeight, focusContent,
//     stepSubTab, handleEscape, debug_agent_panel IPC tokens.
Item {
    id: root

    property var session: AgentService.selectedSession
    property bool showSteps: false
    property int barFocusIndex: 0
    property string activePopover: ""
    property int modelSelectedIndex: 0
    property int modelFocusZone: 0 // 0 = model list, 1 = planner model, 2 = planner effort, 3 = executor model, 4 = executor effort
    property int slashSelectedIndex: 0
    property string slashFilter: ""
    property bool slashMenuOpen: false
    property bool fileMenuOpen: false
    property string fileQuery: ""
    property int fileSelectedIndex: 0
    property int rewindInitialTurnIndex: -1
    property string adminInitialSection: "mcp"
    property var selectedArtifact: null
    property var pendingImages: []
    property var utilityPayload: null
    property string cliToast: ""
    property int historyCursor: -1
    property string historyDraft: ""
    property bool _suppressTextTriggers: false

    readonly property int preferredWidth: 920
    readonly property bool hasContentBelowBar: !!root.session || popovers.isOpen || approvalStrip.visible || utilityCard.visible
    readonly property int preferredHeight: {
        const baseChrome = 36 + composerDock.implicitHeight;
        if (!root.session) {
            if (popovers.isOpen || approvalStrip.visible || utilityCard.visible) {
                const extra = popovers.implicitHeight
                    + (approvalStrip.visible ? approvalStrip.implicitHeight + 6 : 0)
                    + (utilityCard.visible ? utilityCard.implicitHeight + 6 : 0);
                return Math.min(460, baseChrome + extra);
            }
            return baseChrome;
        }
        return 460;
    }

    readonly property bool isSessionLive: {
        if (!root.session) return false;
        const st = String(root.session.status || "").toLowerCase();
        const ph = String(root.session.phase || "").toLowerCase();
        return st === "active" || st === "waiting_approval" || ph === "thinking" || ph === "working";
    }

    readonly property var sessionApproval: {
        const list = AgentService.asList(MissionControlService.pendingApprovals);
        if (list.length === 0) return null;
        if (!root.session) return null;
        for (let i = 0; i < list.length; i++) {
            const a = list[i];
            if (a && (a.conversationId === root.session.conversationId || a.conversationId === root.session.cliConversationId)) return a;
        }
        return null;
    }

    readonly property var sessionQuestion: {
        if (root.sessionApproval) return null;
        const list = AgentService.asList(MissionControlService.pendingQuestions);
        if (list.length === 0) return null;
        if (!root.session) return null;
        for (let i = 0; i < list.length; i++) {
            const q = list[i];
            if (q && (q.conversationId === root.session.conversationId || q.conversationId === root.session.cliConversationId)) return q;
        }
        return null;
    }

    readonly property var activeModelObj: AgentService.activeModelObject()
    readonly property string activeModelLabel: root.activeModelObj
        ? String(root.activeModelObj.name || root.activeModelObj.id || "Model")
        : (AgentService.selectedModelId || "Model")
    readonly property var activeModelEfforts: root.activeModelObj ? AgentService.asList(root.activeModelObj.supportedEfforts) : []
    readonly property bool isOrchestratorActive: !!(root.activeModelObj && root.activeModelObj.orchestrator)

    readonly property string activePermissionLabel: {
        const perms = AgentService.asList(AgentService.agyPermissions);
        for (let i = 0; i < perms.length; i++) {
            if (perms[i] && perms[i].id === AgentService.selectedPermission) {
                return String(perms[i].label || perms[i].id);
            }
        }
        return "Auto";
    }

    readonly property var allSlashItems: SlashCatalog.buildSlashItems(AgentService.agyCommands)
    readonly property var filteredSlashItems: SlashCatalog.filterSlashItems(root.allSlashItems, root.slashFilter)

    implicitWidth: root.preferredWidth
    implicitHeight: root.preferredHeight

    Timer {
        id: toastTimer
        interval: 2200
        onTriggered: root.cliToast = ""
    }

    function effectivePromptHistory() {
        const out = [];
        const add = (raw) => {
            const s = String(raw || "").trim();
            if (!s) return;
            if (out.length > 0 && out[out.length - 1] === s) return;
            out.push(s);
        };
        if (root.session) {
            const turns = AgentService.asList(root.session.turns);
            for (let i = 0; i < turns.length; i++) {
                if (turns[i] && turns[i].userPrompt) add(turns[i].userPrompt);
            }
        }
        const saved = AgentService.asList(AgentService.promptHistory);
        for (let i = 0; i < saved.length; i++) add(saved[i]);
        return out;
    }

    function showCliToast(msg) {
        root.cliToast = String(msg || "");
        if (root.cliToast.length > 0) toastTimer.restart();
    }

    function closePopover() {
        root.activePopover = "";
        root.slashMenuOpen = false;
        root.fileMenuOpen = false;
        root.selectedArtifact = null;
        root.rewindInitialTurnIndex = -1;
        Qt.callLater(() => root.focusComposer(""));
    }

    function togglePopover(kind) {
        if (root.activePopover === kind) {
            root.closePopover();
            return;
        }
        root.openPopover(kind);
    }

    function openPopover(kind) {
        root.slashMenuOpen = false;
        root.fileMenuOpen = false;
        if (kind === "model") {
            const list = AgentService.agyModels;
            let idx = 0;
            for (let i = 0; i < list.length; i++) {
                if (list[i] && list[i].id === AgentService.selectedModelId) { idx = i; break; }
            }
            root.modelSelectedIndex = idx;
            root.modelFocusZone = (list[idx] && list[idx].orchestrator) ? 1 : 0;
        } else if (kind === "usage") {
            AgyAuthUsageService.refreshAgyUsage(false);
        }
        root.activePopover = kind;
        IslandState.navZone = "content";
        Qt.callLater(() => popovers.focusActiveModal());
    }

    function openAdmin(section) {
        root.adminInitialSection = String(section || "mcp");
        root.openPopover("admin");
    }

    function openRewind(turnIdx) {
        root.rewindInitialTurnIndex = (turnIdx !== undefined && turnIdx !== null) ? Number(turnIdx) : -1;
        root.openPopover("rewind");
    }

    function openArtifact(art) {
        root.selectedArtifact = art || null;
        root.openPopover("artifact");
    }

    function focusComposer(appendCh) {
        IslandState.navZone = "content";
        composerDock.focusInput(appendCh || "");
    }

    function setComposerText(text) {
        root._suppressTextTriggers = true;
        composerDock.setInputText(text);
        root._suppressTextTriggers = false;
        root.slashMenuOpen = false;
        root.fileMenuOpen = false;
    }

    function startNewChat() {
        AgentService.startNewAgentChat();
        root.closePopover();
        root.utilityPayload = null;
        root.pendingImages = [];
        root.setComposerText("");
        root.focusComposer("");
    }

    function selectChatById(convId) {
        AgentService.selectAgentSession(convId);
        root.closePopover();
        Qt.callLater(() => {
            feedView.scrollToBottom();
            root.focusComposer("");
        });
    }

    function removePendingImage(idx) {
        const cur = AgentService.asList(root.pendingImages);
        const next = [];
        for (let i = 0; i < cur.length; i++) {
            if (i !== idx) next.push(cur[i]);
        }
        root.pendingImages = next;
    }

    function handlePaste(inputItem) {
        AgentService.pasteClipboardImage(res => {
            if (res && res.ok && res.dataUrl) {
                const cur = AgentService.asList(root.pendingImages);
                if (cur.length >= 8) {
                    root.showCliToast("Max 8 images attached");
                    return;
                }
                const next = cur.slice();
                next.push({ dataUrl: String(res.dataUrl), name: String(res.name || ("paste-" + (cur.length + 1) + ".png")) });
                root.pendingImages = next;
                root.showCliToast("Image attached");
            } else if (inputItem) {
                inputItem.paste();
            }
        });
    }

    function insertFileMention(relPath) {
        root._suppressTextTriggers = true;
        composerDock.replaceTrailingAtToken(String(relPath || ""));
        root._suppressTextTriggers = false;
        root.fileMenuOpen = false;
        root.fileQuery = "";
    }

    function revertDiff(filePath) {
        if (!root.session || !filePath) return;
        AgentService.revertSessionDiff(String(root.session.conversationId || ""), String(filePath), res => {
            if (res && res.ok) root.showCliToast(res.message || ("Reverted " + U.basename(filePath)));
            else root.showCliToast((res && res.error) ? String(res.error) : "Could not revert file");
        });
    }

    function runInlineShell(cmd) {
        const clean = String(cmd || "").trim();
        if (!clean) return;
        root.utilityPayload = { kind: "shell", title: clean, loading: true, text: "", stderr: "", exitCode: 0, durationMs: 0, timedOut: false };
        AgentService.execWorkspaceCommand(clean, res => {
            if (res && res.ok && res.result) {
                const r = res.result;
                root.utilityPayload = {
                    kind: "shell",
                    title: clean,
                    loading: false,
                    text: String(r.stdout || ""),
                    stderr: String(r.stderr || ""),
                    exitCode: Number(r.exitCode || 0),
                    durationMs: Number(r.durationMs || 0),
                    timedOut: !!r.timedOut
                };
            } else {
                root.utilityPayload = {
                    kind: "shell",
                    title: clean,
                    loading: false,
                    text: "",
                    stderr: String((res && res.error) || "Shell command failed"),
                    exitCode: 1,
                    durationMs: 0,
                    timedOut: false
                };
            }
        });
    }

    function runBtw(question) {
        const clean = String(question || "").trim();
        if (!clean) return;
        root.utilityPayload = { kind: "btw", title: clean, loading: true, text: "", stderr: "" };
        AgentService.askBtw(clean, res => {
            if (res && res.ok) {
                root.utilityPayload = { kind: "btw", title: clean, loading: false, text: String(res.answer || ""), stderr: "" };
            } else {
                root.utilityPayload = { kind: "btw", title: clean, loading: false, text: "", stderr: String((res && res.error) || "Failed to ask side-question") };
            }
        });
    }

    function executeSlashItem(item, argText) {
        if (!item) return;
        const id = SlashCatalog.resolveAlias(String(item.id || ""));
        const arg = String(argText || "").trim();
        root.slashMenuOpen = false;
        root.setComposerText("");

        if (id === "model") { root.openPopover("model"); return; }
        if (id === "effort") {
            if (arg) {
                const norm = arg.toLowerCase() === "med" ? "medium" : arg.toLowerCase();
                AgentService.setEffort(norm);
                root.showCliToast("Effort: " + U.effortLabel(norm));
                root.focusComposer("");
                return;
            }
            root.openPopover("effort");
            return;
        }
        if (id === "usage") { root.openPopover("usage"); return; }
        if (id === "logout") {
            root.openPopover("usage");
            AgyAuthUsageService.logoutAgyAccount(res => {
                root.showCliToast(res && res.ok ? "Signed out of AGY" : ((res && res.error) || "Logout failed"));
            });
            return;
        }
        if (id === "login") {
            AgyAuthUsageService.startAgyLogin(res => {
                if (res && res.status === "completed") root.showCliToast("Signed in");
                else if (res && res.error) root.showCliToast(String(res.error));
            });
            return;
        }
        if (id === "projects") {
            if (arg && (arg.indexOf("/") === 0 || arg.indexOf("~") === 0)) {
                const expanded = arg.replace(/^~(?=$|\/)/, Quickshell.env("HOME") || "/tmp");
                AgentService.addWorkspace(expanded);
                root.showCliToast("Project: " + U.basename(expanded));
                root.focusComposer("");
                return;
            }
            root.openPopover("project");
            return;
        }
        if (id === "resume") { root.openPopover("resume"); return; }
        if (id === "diff") { root.openPopover("diff"); return; }
        if (id === "rewind") { root.openRewind(-1); return; }
        if (id === "btw") {
            if (arg) root.runBtw(arg);
            else {
                root.setComposerText("/btw ");
                root.focusComposer("");
            }
            return;
        }
        if (id === "rename") {
            if (arg && root.session) {
                const cid = String(root.session.cliConversationId || root.session.conversationId || "");
                AgentService.updateSessionMeta(cid, arg, null, () => root.showCliToast("Renamed"));
                root.focusComposer("");
                return;
            }
            root.openPopover("rename");
            return;
        }
        if (id === "add-dir") {
            if (arg) {
                const expanded = arg.replace(/^~(?=$|\/)/, Quickshell.env("HOME") || "/tmp");
                if (AgentService.addExtraDir(expanded)) root.showCliToast("Added dir: " + U.basename(expanded));
                root.focusComposer("");
                return;
            }
            root.openPopover("add_dir");
            return;
        }
        if (id === "agents") { root.openPopover("agents"); return; }
        if (id === "sandbox") {
            const on = AgentService.toggleSandbox();
            root.showCliToast("Sandbox " + (on ? "ON" : "OFF"));
            root.focusComposer("");
            return;
        }
        if (id === "permissions") {
            AgentService.cyclePermission();
            root.showCliToast("Mode → " + root.activePermissionLabel);
            root.focusComposer("");
            return;
        }
        if (id === "artifact") { root.openArtifact(null); return; }
        if (id === "tasks") { root.openPopover("tasks"); return; }
        if (id === "mcp" || id === "plugin" || id === "skills" || id === "hooks" || id === "config" || id === "remote-control") {
            const sec = id === "plugin" ? "plugins" : (id === "remote-control" ? "remote" : id);
            root.openAdmin(sec);
            return;
        }
        if (id === "clear") { root.startNewChat(); return; }
        if (id === "fork") {
            if (root.session) {
                AgentService.forkPastAgySession(root.session.cliConversationId || root.session.conversationId, root.session.workspacePath);
                root.showCliToast("Forked chat");
            }
            root.focusComposer("");
            return;
        }
        if (id === "copy") {
            const out = root.session ? String(root.session.latestOutput || "") : "";
            if (out) {
                Quickshell.execDetached(["sh", "-c", "printf '%s' \"$1\" | wl-copy", "_", out]);
                root.showCliToast("Copied reply");
            }
            root.focusComposer("");
            return;
        }
        if (id === "thinking") {
            root.showSteps = !root.showSteps;
            root.showCliToast("Steps " + (root.showSteps ? "shown" : "hidden"));
            root.focusComposer("");
            return;
        }
        if (id === "stop") {
            if (root.session && root.isSessionLive) {
                AgentService.stopSession(root.session.conversationId);
                root.showCliToast("Stopping agent…");
            }
            root.focusComposer("");
            return;
        }
        if (id === "close") {
            if (root.session) AgentService.closeAgentSessionTab(root.session.conversationId);
            root.focusComposer("");
            return;
        }
        // Fallback: dispatch live AGY daemon command/skill directly
        const cmdPrompt = "/" + String(item.id || "") + (arg ? (" " + arg) : "");
        AgentService.sendAgentPrompt(cmdPrompt);
        root.focusComposer("");
    }

    function submitComposer() {
        const raw = composerDock.inputText;
        const trimmed = raw.trim();
        if (!trimmed && AgentService.asList(root.pendingImages).length === 0) return;

        // Inline shell execution (!cmd)
        if (trimmed.indexOf("!") === 0 && trimmed.length > 1) {
            root.setComposerText("");
            root.runInlineShell(trimmed.slice(1));
            return;
        }

        // Slash command with optional inline args
        if (trimmed.indexOf("/") === 0 && trimmed.indexOf(" ") !== 1) {
            const sp = trimmed.indexOf(" ");
            const cmdRaw = (sp > 0 ? trimmed.slice(1, sp) : trimmed.slice(1)).trim();
            const argStr = sp > 0 ? trimmed.slice(sp + 1).trim() : "";
            const resolved = SlashCatalog.resolveAlias(cmdRaw);
            // If user picked from live slash menu with no args, honor selected item
            if (root.slashMenuOpen && !argStr && root.filteredSlashItems.length > 0 && root.slashSelectedIndex < root.filteredSlashItems.length) {
                root.executeSlashItem(root.filteredSlashItems[root.slashSelectedIndex], "");
                return;
            }
            // Match exact catalog entry
            for (let i = 0; i < root.allSlashItems.length; i++) {
                if (SlashCatalog.resolveAlias(root.allSlashItems[i].id) === resolved) {
                    root.executeSlashItem(root.allSlashItems[i], argStr);
                    return;
                }
            }
        }

        const imgs = AgentService.asList(root.pendingImages).slice();
        root.pendingImages = [];
        root.historyCursor = -1;
        root.historyDraft = "";
        root.setComposerText("");
        root.slashMenuOpen = false;
        root.fileMenuOpen = false;
        AgentService.sendAgentPrompt(trimmed || "(see attached image)", imgs.length > 0 ? { images: imgs } : undefined);
        Qt.callLater(() => feedView.scrollToBottom());
    }

    function onComposerTextChanged(text) {
        if (root._suppressTextTriggers || root.activePopover !== "") return;
        root.historyCursor = -1;
        const t = String(text || "");

        // "/" command menu when input starts with "/" and has no space yet
        if (t.indexOf("/") === 0 && t.indexOf(" ") === -1 && t.indexOf("\n") === -1) {
            root.slashFilter = t.slice(1);
            root.slashSelectedIndex = 0;
            root.slashMenuOpen = true;
            root.fileMenuOpen = false;
            return;
        }
        root.slashMenuOpen = false;

        // "@" workspace file mention picker
        const pos = composerDock.inputItem.cursorPosition;
        const before = t.slice(0, pos);
        const match = before.match(/(?:^|\s)@([^\s@]*)$/);
        if (match) {
            root.fileQuery = String(match[1] || "");
            root.fileSelectedIndex = 0;
            root.fileMenuOpen = true;
            return;
        }
        root.fileMenuOpen = false;
    }

    // ---- External Island Contracts ----
    function stepSubTab(delta) {
        const total = contextBar.totalSlots;
        if (total <= 0) return;
        const next = Math.max(0, Math.min(total - 1, root.barFocusIndex + delta));
        root.barFocusIndex = next;
    }

    function focusContent(ch) {
        if (IslandState.navZone === "sub" && (!ch || ch.length === 0)) {
            const idx = root.barFocusIndex;
            if (idx === 0) { root.openPopover("project"); return; }
            if (idx === contextBar.slotNew) { root.startNewChat(); return; }
            if (idx === contextBar.slotHistory) { root.openPopover("resume"); return; }
            const sessions = AgentService.asList(AgentService.workspaceSessions);
            const sIdx = idx - 1;
            if (sIdx >= 0 && sIdx < sessions.length) {
                root.selectChatById(sessions[sIdx].conversationId);
                return;
            }
        }
        if (root.activePopover !== "") {
            popovers.focusActiveModal();
            return;
        }
        root.focusComposer(ch || "");
    }

    function handleEscape() {
        // Normal Esc NEVER closes the notch.
        if (root.activePopover !== "") { root.closePopover(); return true; }
        if (root.fileMenuOpen) { root.fileMenuOpen = false; return true; }
        if (root.slashMenuOpen) { root.slashMenuOpen = false; return true; }
        if (root.utilityPayload) { root.utilityPayload = null; return true; }
        if (IslandState.navZone === "sub") { root.focusComposer(""); return true; }
        return true;
    }

    function handleComposerKey(event, inputItem) {
        // Ctrl+1..9 switches chat tabs inside the workspace
        if ((event.modifiers & Qt.ControlModifier) && !(event.modifiers & Qt.AltModifier)) {
            const aIdx = event.key - Qt.Key_1;
            if (aIdx >= 0 && aIdx < 9) {
                const sessions = AgentService.asList(AgentService.workspaceSessions);
                if (aIdx < sessions.length) root.selectChatById(sessions[aIdx].conversationId);
                event.accepted = true;
                return;
            }
            if (event.key === Qt.Key_V) {
                root.handlePaste(inputItem);
                event.accepted = true;
                return;
            }
            if (event.key === Qt.Key_O) {
                root.showSteps = !root.showSteps;
                root.showCliToast("Steps " + (root.showSteps ? "shown" : "hidden"));
                event.accepted = true;
                return;
            }
            if (event.key === Qt.Key_N) {
                root.startNewChat();
                event.accepted = true;
                return;
            }
            if (event.key === Qt.Key_W) {
                if (root.session) {
                    AgentService.closeAgentSessionTab(root.session.conversationId);
                    root.showCliToast("Closed chat");
                }
                event.accepted = true;
                return;
            }
            if (event.key === Qt.Key_C && root.session && root.isSessionLive && (!inputItem || inputItem.selectedText.length === 0)) {
                AgentService.stopSession(root.session.conversationId);
                root.showCliToast("Stopping agent…");
                event.accepted = true;
                return;
            }
            if (event.key === Qt.Key_Up) {
                feedView.scrollBy(-96);
                event.accepted = true;
                return;
            }
            if (event.key === Qt.Key_Down) {
                feedView.scrollBy(96);
                event.accepted = true;
                return;
            }
            if (event.key === Qt.Key_PageUp) {
                feedView.scrollPage(-1);
                event.accepted = true;
                return;
            }
            if (event.key === Qt.Key_PageDown) {
                feedView.scrollPage(1);
                event.accepted = true;
                return;
            }
            if (event.key === Qt.Key_Home) {
                feedView.scrollToTop();
                event.accepted = true;
                return;
            }
            if (event.key === Qt.Key_Left || event.key === Qt.Key_Right) {
                const sessions = AgentService.asList(AgentService.workspaceSessions);
                if (sessions.length > 0) {
                    const delta = event.key === Qt.Key_Right ? 1 : -1;
                    let cur = -1;
                    if (!AgentService.isNewAgentChat && root.session) {
                        for (let i = 0; i < sessions.length; i++) {
                            if (sessions[i] && sessions[i].conversationId === root.session.conversationId) {
                                cur = i;
                                break;
                            }
                        }
                    }
                    const next = cur < 0
                        ? (delta > 0 ? 0 : sessions.length - 1)
                        : (cur + delta + sessions.length) % sessions.length;
                    root.selectChatById(sessions[next].conversationId);
                }
                event.accepted = true;
                return;
            }
            if (event.key === Qt.Key_End) {
                feedView.scrollToBottom();
                event.accepted = true;
                return;
            }
        }

        // Alt+Up / Alt+Down recalls prompt history like a terminal shell
        if ((event.modifiers & Qt.AltModifier) && !(event.modifiers & Qt.ControlModifier)
            && (event.key === Qt.Key_Up || event.key === Qt.Key_Down)) {
            const hist = root.effectivePromptHistory();
            if (hist.length > 0) {
                if (event.key === Qt.Key_Up) {
                    if (root.historyCursor === -1) {
                        root.historyDraft = composerDock.inputText;
                        root.historyCursor = hist.length - 1;
                    } else if (root.historyCursor > 0) {
                        root.historyCursor -= 1;
                    }
                    root.setComposerText(hist[root.historyCursor]);
                } else if (root.historyCursor >= 0) {
                    if (root.historyCursor < hist.length - 1) {
                        root.historyCursor += 1;
                        root.setComposerText(hist[root.historyCursor]);
                    } else {
                        root.historyCursor = -1;
                        root.setComposerText(root.historyDraft);
                    }
                }
            }
            event.accepted = true;
            return;
        }

        // Alt+1..8 switches main Island tabs
        if ((event.modifiers & Qt.AltModifier) && !(event.modifiers & Qt.ControlModifier)) {
            const num = event.key - Qt.Key_1;
            if (num >= 0 && num < 8 && typeof IslandState !== "undefined") {
                IslandState.selectTabIndex(num);
                event.accepted = true;
                return;
            }
        }

        // Shift+Tab cycles permission mode
        if (event.key === Qt.Key_Backtab || (event.key === Qt.Key_Tab && (event.modifiers & Qt.ShiftModifier))) {
            AgentService.cyclePermission();
            root.showCliToast("Mode → " + root.activePermissionLabel);
            event.accepted = true;
            return;
        }

        // Escape inside composer
        if (event.key === Qt.Key_Escape) {
            root.handleEscape();
            event.accepted = true;
            return;
        }

        // @file picker keyboard navigation
        if (root.fileMenuOpen) {
            const files = popovers.filePickerItems();
            if (event.key === Qt.Key_Down || event.key === Qt.Key_Up) {
                if (files.length > 0) {
                    root.fileSelectedIndex = Math.max(0, Math.min(files.length - 1, root.fileSelectedIndex + (event.key === Qt.Key_Down ? 1 : -1)));
                }
                event.accepted = true;
                return;
            }
            if (event.key === Qt.Key_Tab || event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                if (files.length > 0 && root.fileSelectedIndex < files.length) {
                    root.insertFileMention(files[root.fileSelectedIndex]);
                } else {
                    root.fileMenuOpen = false;
                }
                event.accepted = true;
                return;
            }
        }

        // Slash palette keyboard navigation
        if (root.slashMenuOpen) {
            const items = root.filteredSlashItems;
            if (event.key === Qt.Key_Down || event.key === Qt.Key_Up) {
                if (items.length > 0) {
                    root.slashSelectedIndex = Math.max(0, Math.min(items.length - 1, root.slashSelectedIndex + (event.key === Qt.Key_Down ? 1 : -1)));
                }
                event.accepted = true;
                return;
            }
            if (event.key === Qt.Key_Tab) {
                if (items.length > 0 && root.slashSelectedIndex < items.length) {
                    root.setComposerText("/" + items[root.slashSelectedIndex].id + " ");
                    root.slashMenuOpen = false;
                }
                event.accepted = true;
                return;
            }
            if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                if (items.length > 0 && root.slashSelectedIndex < items.length) {
                    root.executeSlashItem(items[root.slashSelectedIndex], "");
                }
                event.accepted = true;
                return;
            }
        }

        // Quick approval hotkeys when composer empty
        if (root.sessionApproval && inputItem && inputItem.text.length === 0) {
            const aid = root.sessionApproval.id;
            if (event.key === Qt.Key_Y) { MissionControlService.resolveApproval(aid, "allow", null); event.accepted = true; return; }
            if (event.key === Qt.Key_A) { MissionControlService.resolveApproval(aid, "allow", "session"); event.accepted = true; return; }
            if (event.key === Qt.Key_N) { MissionControlService.resolveApproval(aid, "deny", null); event.accepted = true; return; }
        }

        // Enter sends (Shift+Enter inserts newline)
        if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
            if (event.modifiers & Qt.ShiftModifier) return;
            root.submitComposer();
            event.accepted = true;
            return;
        }

        // Up arrow at start of empty composer jumps to context bar
        if (event.key === Qt.Key_Up && (!inputItem || inputItem.cursorPosition === 0)) {
            IslandState.navZone = "sub";
            event.accepted = true;
            return;
        }
    }

    function applyInitialQuery() {
        const q = String(IslandState.initialQuery || "").trim();
        if (q.indexOf("agent:") !== 0) return;
        const spec = q.slice(6);
        IslandState.initialQuery = "";

        if (spec === "model") { root.openPopover("model"); return; }
        if (spec.indexOf("model:") === 0) {
            const parts = spec.split(":");
            root.openPopover("model");
            if (parts.length >= 2) {
                const idx = parseInt(parts[1], 10);
                if (!isNaN(idx) && idx >= 0 && idx < AgentService.agyModels.length) {
                    root.modelSelectedIndex = idx;
                    AgentService.selectModel(AgentService.agyModels[idx].id);
                }
            }
            if (parts.length >= 3) {
                const z = parseInt(parts[2], 10);
                if (!isNaN(z)) root.modelFocusZone = z;
            }
            return;
        }
        if (spec === "effort") { root.openPopover("effort"); return; }
        if (spec.indexOf("effort:") === 0) {
            AgentService.setEffort(spec.slice(7));
            root.openPopover("effort");
            return;
        }
        if (spec === "usage") { root.openPopover("usage"); return; }
        if (spec === "project") { root.openPopover("project"); return; }
        if (spec === "resume" || spec === "history") { root.openPopover("resume"); return; }
        if (spec === "diff") { root.openPopover("diff"); return; }
        if (spec === "rewind") { root.openRewind(-1); return; }
        if (spec === "tasks" || spec === "rename" || spec === "agents" || spec === "add_dir" || spec === "artifact") {
            root.openPopover(spec);
            return;
        }
        if (spec.indexOf("admin:") === 0) { root.openAdmin(spec.slice(6)); return; }
        if (spec === "admin") { root.openAdmin("mcp"); return; }
        if (spec.indexOf("slash:") === 0) {
            root.closePopover();
            root._suppressTextTriggers = false;
            composerDock.setInputText("/" + spec.slice(6));
            root.onComposerTextChanged("/" + spec.slice(6));
            return;
        }
        if (spec === "restore_orch") {
            for (let i = 0; i < AgentService.agyModels.length; i++) {
                if (AgentService.agyModels[i] && AgentService.agyModels[i].orchestrator) {
                    AgentService.selectModel(AgentService.agyModels[i].id);
                    break;
                }
            }
            root.closePopover();
            return;
        }
        if (spec === "new") { root.startNewChat(); return; }
        if (spec === "restore_session") {
            AgentService.isNewAgentChat = false;
            root.closePopover();
            Qt.callLater(() => feedView.scrollToBottom());
        }
    }

    Component.onCompleted: {
        root.applyInitialQuery();
        Qt.callLater(() => feedView.scrollToBottom());
    }

    Connections {
        target: IslandState
        function onInitialQueryChanged() { root.applyInitialQuery(); }
        function onOpenSerialChanged() {
            if (IslandState.activeTab === "agents") {
                if ((Date.now() - AgyAuthUsageService._lastUsageFetchMs) > 45000) AgyAuthUsageService.refreshAgyUsage(false);
                if (root.activePopover === "") Qt.callLater(() => root.focusComposer(""));
                else Qt.callLater(() => popovers.focusActiveModal());
                Qt.callLater(() => feedView.scrollToBottom());
            }
        }
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: 0

        AgentContextBar {
            id: contextBar
            Layout.fillWidth: true
            Layout.preferredHeight: 36
            controller: root
            barFocused: IslandState.navZone === "sub"
            barFocusIndex: root.barFocusIndex
            historyOpen: root.activePopover === "resume"
            projectOpen: root.activePopover === "project"
            toastText: root.cliToast
        }

        AgentFeedView {
            id: feedView
            visible: !!root.session
            Layout.fillWidth: true
            Layout.fillHeight: true
            session: root.session
            showSteps: root.showSteps
            onRewindRequested: idx => root.openRewind(idx)
            onArtifactRequested: art => root.openArtifact(art)
            onRevertDiffRequested: fp => root.revertDiff(fp)
            onToastRequested: msg => root.showCliToast(msg)
        }

        AgentUtilityCard {
            id: utilityCard
            Layout.fillWidth: true
            Layout.leftMargin: 10
            Layout.rightMargin: 10
            Layout.bottomMargin: visible ? 6 : 0
            payload: root.utilityPayload
            onDismissed: {
                root.utilityPayload = null;
                root.focusComposer("");
            }
            onAttachRequested: text => {
                composerDock.insertText(text);
                root.utilityPayload = null;
            }
            onToastRequested: msg => root.showCliToast(msg)
        }

        AgentApprovalStrip {
            id: approvalStrip
            Layout.fillWidth: true
            Layout.leftMargin: 10
            Layout.rightMargin: 10
            Layout.bottomMargin: visible ? 6 : 0
            controller: root
            sessionApproval: root.sessionApproval
            sessionQuestion: root.sessionQuestion
        }

        AgentPopovers {
            id: popovers
            Layout.fillWidth: true
            controller: root
            session: root.session
            isSessionLive: root.isSessionLive
            activeModelLabel: root.activeModelLabel
            slashMenuOpen: root.slashMenuOpen
            slashItems: root.filteredSlashItems
            slashSelectedIndex: root.slashSelectedIndex
            fileMenuOpen: root.fileMenuOpen
            fileQuery: root.fileQuery
            fileSelectedIndex: root.fileSelectedIndex
            activePopover: root.activePopover
            rewindInitialTurnIndex: root.rewindInitialTurnIndex
            adminInitialSection: root.adminInitialSection
            selectedArtifact: root.selectedArtifact
        }

        AgentComposerDock {
            id: composerDock
            Layout.fillWidth: true
            showTopDivider: feedView.visible || utilityCard.visible || approvalStrip.visible || popovers.visible
            controller: root
            session: root.session
            isSessionLive: root.isSessionLive
            activeModelLabel: root.activeModelLabel
            activeModelEfforts: root.activeModelEfforts
            isOrchestratorActive: root.isOrchestratorActive
            activePermissionLabel: root.activePermissionLabel
            pendingImages: root.pendingImages
        }
    }
}
