pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Hyprland
import "."

// Urgent Agent Approval & Question orchestration, source-window matching & focus restoration.
Singleton {
    id: root

    readonly property bool hasUrgentPrompt: MissionControlService.urgentApproval !== null || MissionControlService.urgentQuestion !== null
    readonly property bool urgentFocusActive: !IslandState.open
        && MissionControlService.urgentApproval === null
        && MissionControlService.urgentQuestion !== null
        && IslandState.questionFocused

    property string savedPreApprovalAddr: ""
    property int savedPreApprovalWsId: 0
    property string _lastUrgentPromptKey: ""
    property string _postApprovalMode: "" // "" | "restore" | "goto"
    property string _pendingGotoAddr: ""
    property int _pendingGotoWsId: 0
    property string _pendingGotoConvId: ""

    Timer {
        id: postApprovalFocusTimer
        interval: 55
        repeat: false
        onTriggered: {
            const mode = root._postApprovalMode;
            root._postApprovalMode = "";
            if (IslandState.open) return;

            if (mode === "goto") {
                const addr = root._pendingGotoAddr;
                const wsId = root._pendingGotoWsId;
                root._pendingGotoAddr = "";
                root._pendingGotoWsId = 0;
                root._pendingGotoConvId = "";
                if (addr || wsId > 0) {
                    HyprlandService.focusAddress(addr, wsId, true);
                }
                return;
            }
            if (mode === "restore") {
                const addr = root.savedPreApprovalAddr;
                const wsId = root.savedPreApprovalWsId;
                root.savedPreApprovalAddr = "";
                root.savedPreApprovalWsId = 0;
                if (addr || wsId > 0) {
                    HyprlandService.focusAddress(addr, wsId, true);
                }
            }
        }
    }

    Component.onCompleted: {
        HyprlandService.recordActiveToplevel(IslandState.open || root.urgentFocusActive);
    }

    Connections {
        target: Hyprland
        function onActiveToplevelChanged() {
            HyprlandService.recordActiveToplevel(IslandState.open || root.urgentFocusActive);
        }
        function onFocusedWorkspaceChanged() {
            HyprlandService.recordActiveToplevel(IslandState.open || root.urgentFocusActive);
        }
    }

    Connections {
        target: MissionControlService
        function onUrgentApprovalChanged() { root.handleUrgentPromptChanged(); }
        function onUrgentQuestionChanged() { root.handleUrgentPromptChanged(); }
    }

    function handleUrgentPromptChanged() {
        const appr = MissionControlService.urgentApproval;
        const ques = MissionControlService.urgentQuestion;
        const nextKey = appr !== null
            ? ("a:" + String(appr.id || ""))
            : (ques !== null ? ("q:" + String(ques.id || "")) : "");
        if (nextKey.length > 0) {
            if (nextKey !== root._lastUrgentPromptKey) {
                const wasQuestionFocused = IslandState.questionFocused;
                IslandState.questionFocused = false;
                if (wasQuestionFocused && root._postApprovalMode === "" && !IslandState.open && root.savedPreApprovalAddr.length > 0) {
                    root._postApprovalMode = "restore";
                    postApprovalFocusTimer.restart();
                } else if (root._postApprovalMode === "restore" && !IslandState.open && root.savedPreApprovalAddr.length > 0) {
                    postApprovalFocusTimer.restart();
                }
            }
            root._lastUrgentPromptKey = nextKey;
            if (Hyprland.monitors.values.length > 0) Hyprland.refreshToplevels();
        } else {
            root._lastUrgentPromptKey = "";
            const wasQuestionFocused = IslandState.questionFocused;
            IslandState.questionFocused = false;
            if (root._postApprovalMode === "goto") {
                postApprovalFocusTimer.restart();
            } else if (!IslandState.open && root.savedPreApprovalAddr.length > 0
                && (root._postApprovalMode === "restore" || wasQuestionFocused)) {
                root._postApprovalMode = "restore";
                postApprovalFocusTimer.restart();
            } else {
                root.savedPreApprovalAddr = "";
                root.savedPreApprovalWsId = 0;
            }
        }
    }

    function findSessionForApproval(req) {
        if (!req) return null;
        const cid = String(req.conversationId || "");
        if (!cid) return null;
        const list = MissionControlService.sessions || [];
        for (let i = 0; i < list.length; i++) {
            const s = list[i];
            if (s && (s.conversationId === cid || s.cliConversationId === cid)) return s;
        }
        return null;
    }

    function findApprovalWindow(req) {
        if (!req) return null;
        const sess = findSessionForApproval(req);
        const wins = Hyprland.toplevels.values;

        // Tier 1: exact PID match against session processChain
        if (sess && Array.isArray(sess.processChain) && sess.processChain.length > 0) {
            const pidRank = {};
            for (let i = 0; i < sess.processChain.length; i++) {
                const entry = sess.processChain[i];
                if (!entry || !entry.pid) continue;
                const name = String(entry.name || "").toLowerCase();
                if (name.indexOf("nova-hook") !== -1
                    || name.indexOf("hyprland") !== -1
                    || name.indexOf("start-hyprland") !== -1
                    || name.indexOf("systemd") !== -1
                    || name.indexOf("dbus") !== -1) {
                    continue;
                }
                const pidKey = String(entry.pid);
                if (pidRank[pidKey] === undefined) pidRank[pidKey] = i;
            }
            let bestTl = null;
            let bestRank = 999999;
            for (let i = 0; i < wins.length; i++) {
                const tl = wins[i];
                if (!tl) continue;
                const winPid = Number((tl.lastIpcObject || {}).pid || 0);
                if (winPid <= 0) continue;
                const key = String(winPid);
                if (pidRank[key] !== undefined && pidRank[key] < bestRank) {
                    bestRank = pidRank[key];
                    bestTl = tl;
                }
            }
            if (bestTl) return bestTl;
        }

        // Tier 2: heuristic fallback for external sessions
        if (!req.isHeadlessCli) {
            const wsName = String(req.workspaceName || "").toLowerCase();
            const ideClasses = ["antigravity", "code", "cursor"];
            const termClasses = ["kitty", "alacritty", "foot", "wezterm", "ghostty", "konsole"];
            let bestTl = null;
            let bestScore = 0;
            for (let i = 0; i < wins.length; i++) {
                const tl = wins[i];
                if (!tl) continue;
                const cls = String((tl.lastIpcObject || {}).class || "").toLowerCase();
                const title = String(tl.title || "").toLowerCase();
                let score = 0;
                if (ideClasses.some(k => cls.indexOf(k) !== -1)) score += 80;
                if (termClasses.some(k => cls.indexOf(k) !== -1)) score += 60;
                if (title.indexOf("agy") !== -1) score += 70;
                if (wsName.length > 0 && title.indexOf(wsName) !== -1) score += 50;
                if (score > bestScore) {
                    bestScore = score;
                    bestTl = tl;
                }
            }
            if (bestScore >= 100) return bestTl;
        }
        return null;
    }

    function isNovaInternalApproval(req, cachedTl) {
        if (!req || !req.isHeadlessCli) return false;
        return (cachedTl !== undefined ? cachedTl : findApprovalWindow(req)) === null;
    }

    function approvalSourceLabel(req) {
        if (!req) return "CLI";
        const tl = findApprovalWindow(req);
        if (isNovaInternalApproval(req, tl)) return "Agent";
        if (tl) {
            const clsRaw = String((tl.lastIpcObject && tl.lastIpcObject.class) || "").trim();
            const cls = clsRaw.toLowerCase();
            if (cls === "kitty") return "Kitty";
            if (cls === "alacritty") return "Alacritty";
            if (cls === "foot") return "Foot";
            if (cls.indexOf("ghostty") !== -1) return "Ghostty";
            if (cls.indexOf("wezterm") !== -1) return "WezTerm";
            if (cls.indexOf("antigravity") !== -1) return "IDE";
            if (cls === "code" || cls.indexOf("vscode") !== -1 || cls.indexOf("code-oss") !== -1) return "VS Code";
            if (cls.indexOf("cursor") !== -1) return "Cursor";
            if (clsRaw.length > 0) return (clsRaw.charAt(0).toUpperCase() + clsRaw.slice(1)).slice(0, 12);
        }
        const sess = findSessionForApproval(req);
        if (sess && Array.isArray(sess.processChain)) {
            for (let i = 0; i < sess.processChain.length; i++) {
                const n = String((sess.processChain[i] && sess.processChain[i].name) || "").toLowerCase();
                if (n.indexOf("kitty") !== -1) return "Kitty";
                if (n.indexOf("antigravity") !== -1) return "IDE";
                if (n.indexOf("code") !== -1) return "VS Code";
            }
        }
        return "CLI";
    }

    function _goToPromptSource(req, isQuestion) {
        if (!req) return;
        const tl = findApprovalWindow(req);
        if (isNovaInternalApproval(req, tl)) {
            root._postApprovalMode = "";
            root.savedPreApprovalAddr = "";
            root.savedPreApprovalWsId = 0;
            IslandState.questionFocused = false;
            if (req.workspacePath) AgentService.selectWorkspace(req.workspacePath);
            AgentService.selectAgentSession(req.conversationId);
            IslandState.openMode("agents");
            return;
        }
        root._pendingGotoAddr = HyprlandService.addressOfToplevel(tl);
        root._pendingGotoWsId = HyprlandService.workspaceIdOfToplevel(tl);
        root._pendingGotoConvId = String(req.conversationId || "");
        root._postApprovalMode = "goto";
        IslandState.questionFocused = false;
        if (IslandState.open) IslandState.close();
        if (isQuestion) MissionControlService.resolveQuestion(req.id, [], false, true);
        else MissionControlService.resolveApproval(req.id, "ask", null);
        postApprovalFocusTimer.restart();
    }

    function _resolveQuestionDone(req, answers, skipped) {
        if (!req) return;
        const wasFocused = IslandState.questionFocused;
        IslandState.questionFocused = false;
        if (wasFocused && root.savedPreApprovalAddr.length > 0) {
            root._postApprovalMode = "restore";
            postApprovalFocusTimer.restart();
        }
        MissionControlService.resolveQuestion(req.id, answers, skipped, false);
    }

    function approveRequest(req) {
        if (!req) return;
        MissionControlService.resolveApproval(req.id, "allow", null);
    }

    function denyRequest(req) {
        if (!req) return;
        MissionControlService.resolveApproval(req.id, "deny", null);
    }

    function goToApprovalSource(req) { _goToPromptSource(req, false); }
    function goToQuestionSource(req) { _goToPromptSource(req, true); }
    function submitQuestionAnswers(req, answers) { _resolveQuestionDone(req, answers || [], false); }
    function skipQuestion(req) { _resolveQuestionDone(req, [], true); }

    function focusQuestionCard() {
        if (IslandState.open || DesktopService.fullscreenActive) return;
        if (MissionControlService.urgentApproval !== null || MissionControlService.urgentQuestion === null) return;
        if (!IslandState.questionFocused) {
            const liveTl = HyprlandService.currentActiveToplevel();
            const liveAddr = HyprlandService.addressOfToplevel(liveTl);
            if (liveAddr.length > 0) {
                root.savedPreApprovalAddr = liveAddr;
                root.savedPreApprovalWsId = HyprlandService.workspaceIdOfToplevel(liveTl)
                    || (Hyprland.focusedWorkspace ? Hyprland.focusedWorkspace.id : 0);
            } else {
                root.savedPreApprovalAddr = HyprlandService.lastActiveWindowAddr;
                root.savedPreApprovalWsId = HyprlandService.lastActiveWorkspaceId;
            }
            postApprovalFocusTimer.stop();
            root._postApprovalMode = "";
            IslandState.questionFocused = true;
        }
        IslandState.questionFocusSerial += 1;
    }

    function yieldQuestionFocus() {
        if (!IslandState.questionFocused) return;
        IslandState.questionFocused = false;
        if (root.savedPreApprovalAddr.length > 0) {
            root._postApprovalMode = "restore";
            postApprovalFocusTimer.restart();
        }
    }

    function handlePromptAction(action) {
        if (IslandState.open || DesktopService.fullscreenActive) return "hidden";
        const appr = MissionControlService.urgentApproval;
        if (appr !== null) {
            if (action === "accept") { root.approveRequest(appr); return "approved"; }
            if (action === "reject") { root.denyRequest(appr); return "denied"; }
            if (action === "source") { root.goToApprovalSource(appr); return "source"; }
            return "unknown";
        }
        const ques = MissionControlService.urgentQuestion;
        if (ques !== null) {
            if (action === "accept") { root.focusQuestionCard(); return "focused"; }
            if (action === "reject") { root.skipQuestion(ques); return "skipped"; }
            if (action === "source") { root.goToQuestionSource(ques); return "source"; }
            return "unknown";
        }
        return "none";
    }
}
