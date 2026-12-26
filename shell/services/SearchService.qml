pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Hyprland
import "."
import "../utils/MathEval.js" as MathEval

// Unified Search provider: Apps, @ Windows, = Calculator, > System Commands
Singleton {
    id: root

    readonly property var commands: [
        {
            title: "Lock Screen",
            subtitle: "Lock session with hyprlock",
            glyph: "󰌾",
            badge: "CMD",
            cmd: ["hyprlock"]
        },
        {
            title: "Screenshot Area",
            subtitle: "Save to ~/Pictures/capture & copy image",
            glyph: "󰹑",
            badge: "CMD",
            cmd: ["bash", "-c", "dir=\"$HOME/Pictures/capture\"; mkdir -p \"$dir\"; rdir=\"${XDG_RUNTIME_DIR:-/tmp}/nova\"; mkdir -p -m 700 \"$rdir\"; region=$(slurp) || exit 0; f=\"$dir/shot_$(date +%Y%m%d_%H%M%S).png\"; grim -g \"$region\" \"$f\" && { printf '%s' \"$f\" > \"$rdir/last_capture_path\"; wl-copy --type image/png < \"$f\"; }"]
        },
        {
            title: "Screenshot Full",
            subtitle: "Capture full screen to clipboard",
            glyph: "󰍹",
            badge: "CMD",
            cmd: ["bash", "-c", "grim - | wl-copy"]
        },
        {
            title: "Audio Mixer",
            subtitle: "Open PulseAudio / PipeWire volume control",
            glyph: "󰕾",
            badge: "APP",
            cmd: ["pavucontrol"]
        },
        {
            title: "Network Settings",
            subtitle: "Open Wi-Fi & connection editor",
            glyph: "󰖩",
            badge: "APP",
            cmd: ["nm-connection-editor"]
        },
        {
            title: "Displays",
            subtitle: "Configure monitors & projector layout",
            glyph: "󰍺",
            badge: "APP",
            cmd: ["nwg-displays"]
        },
        {
            title: "Toggle Power Saver",
            subtitle: "Switch Balanced (120Hz) / Uni Saver (48Hz + 30%)",
            glyph: "",
            badge: "SYS",
            cmd: "powersaver"
        },
        {
            title: "Reload Hyprland",
            subtitle: "Reload compositor configuration",
            glyph: "󰑓",
            badge: "SYS",
            cmd: ["hyprctl", "reload"]
        },
        {
            title: "Suspend",
            subtitle: "Put laptop to sleep",
            glyph: "󰤄",
            badge: "PWR",
            cmd: ["systemctl", "suspend"]
        },
        {
            title: "Reboot",
            subtitle: "Restart system",
            glyph: "󰜉",
            badge: "PWR",
            cmd: ["systemctl", "reboot"]
        },
        {
            title: "Shutdown",
            subtitle: "Power off system",
            glyph: "⏻",
            badge: "PWR",
            cmd: ["systemctl", "poweroff"]
        }
    ]

    function fuzzyMatchScore(text, needle) {
        if (!text) return 0;
        const t = text.toLowerCase();
        if (t === needle) return 1000;
        if (t.startsWith(needle)) return 800;
        if (t.indexOf(" " + needle) !== -1 || t.indexOf("-" + needle) !== -1 || t.indexOf("_" + needle) !== -1) return 650;
        if (t.indexOf(needle) !== -1) return 500;

        // Fuzzy subsequence check
        let ti = 0;
        let ni = 0;
        while (ti < t.length && ni < needle.length) {
            if (t.charCodeAt(ti) === needle.charCodeAt(ni)) ni++;
            ti++;
        }
        return ni === needle.length ? 150 : 0;
    }

    function evalCalc(expr) {
        const cleaned = expr.trim();
        if (!cleaned) {
            return [{
                kind: "calc",
                title: "Calculator",
                subtitle: "Type an expression, e.g. = 2880 / 2  or  = sqrt(144) * 3",
                icon: "",
                glyph: "󰃬",
                badge: "CALC",
                payload: ""
            }];
        }
        if (!/^[0-9+\-*/().,%\s^a-zA-Z]+$/.test(cleaned)) {
            return [{
                kind: "calc",
                title: "= ...",
                subtitle: "Unsupported characters in expression",
                icon: "",
                glyph: "󰃬",
                badge: "CALC",
                payload: ""
            }];
        }
        const res = MathEval.evaluate(cleaned);
        if (typeof res === "number" && isFinite(res)) {
            const formatted = Number.isInteger(res)
                ? String(res)
                : parseFloat(res.toFixed(8)).toString();
            return [{
                kind: "calc",
                title: "= " + formatted,
                subtitle: "Press Enter to copy result to clipboard",
                icon: "",
                glyph: "󰃬",
                badge: "COPY",
                payload: formatted
            }];
        }
        return [{
            kind: "calc",
            title: "= ...",
            subtitle: "Keep typing a valid math expression",
            icon: "",
            glyph: "󰃬",
            badge: "CALC",
            payload: ""
        }];
    }

    function queryWindows(rawSub) {
        const q = rawSub.trim().toLowerCase();
        const list = Hyprland.toplevels.values;
        const out = [];
        for (let i = 0; i < list.length; i++) {
            const tl = list[i];
            if (!tl || !tl.title) continue;
            const ipc = tl.lastIpcObject || {};
            const cls = ipc.class ? String(ipc.class) : "";
            const wsId = tl.workspace ? tl.workspace.id : 0;
            const hay = (tl.title + " " + cls + " ws" + wsId).toLowerCase();
            if (q && hay.indexOf(q) === -1 && fuzzyMatchScore(tl.title, q) === 0) continue;

            const entry = cls ? DesktopEntries.heuristicLookup(cls) : null;
            out.push({
                kind: "window",
                title: tl.title,
                subtitle: cls || "Open window",
                icon: entry && entry.icon ? entry.icon : cls,
                glyph: "",
                badge: wsId > 0 ? "WS " + wsId : "",
                score: q ? (fuzzyMatchScore(tl.title, q) + fuzzyMatchScore(cls, q)) : (tl.activated ? 2000 : 100),
                payload: tl
            });
        }
        out.sort((a, b) => b.score - a.score);
        return out.slice(0, 30);
    }

    function queryCommands(rawSub) {
        const q = rawSub.trim().toLowerCase();
        const out = [];
        for (let i = 0; i < commands.length; i++) {
            const c = commands[i];
            const score = q ? Math.max(fuzzyMatchScore(c.title, q), c.subtitle.toLowerCase().indexOf(q) !== -1 ? 300 : 0) : (1000 - i);
            if (q && score === 0) continue;
            out.push({
                kind: "cmd",
                title: c.title,
                subtitle: c.subtitle,
                icon: "",
                glyph: c.glyph,
                badge: c.badge,
                score: score,
                payload: c.cmd
            });
        }
        out.sort((a, b) => b.score - a.score);
        return out.slice(0, 30);
    }

    function queryApps(rawQuery) {
        const q = rawQuery.trim().toLowerCase();
        const list = DesktopEntries.applications.values;
        const out = [];
        for (let i = 0; i < list.length; i++) {
            const entry = list[i];
            if (!entry || entry.noDisplay || !entry.name) continue;
            let score = 0;
            if (!q) {
                score = 1;
            } else {
                score = fuzzyMatchScore(entry.name, q);
                if (score < 300) {
                    const meta = [
                        entry.genericName || "",
                        entry.id || "",
                        entry.comment || "",
                        entry.keywords ? entry.keywords.join(" ") : ""
                    ].join(" ").toLowerCase();
                    if (meta.indexOf(q) !== -1) score = Math.max(score, 300);
                }
                if (score === 0) continue;
            }
            out.push({
                kind: "app",
                title: entry.name,
                subtitle: entry.genericName || entry.comment || "",
                icon: entry.icon || "",
                glyph: "󰣆",
                badge: entry.runInTerminal ? "TTY" : "",
                score: score,
                payload: entry
            });
        }
        if (!q) {
            out.sort((a, b) => a.title.localeCompare(b.title));
        } else {
            out.sort((a, b) => b.score - a.score || a.title.localeCompare(b.title));
        }
        return out.slice(0, 30);
    }

    function queryResults(rawQuery) {
        const trimmed = (rawQuery || "").trim();
        if (trimmed.startsWith("=")) return evalCalc(trimmed.slice(1));
        if (trimmed.startsWith("@")) return queryWindows(trimmed.slice(1));
        if (trimmed.startsWith(">")) return queryCommands(trimmed.slice(1));
        return queryApps(rawQuery || "");
    }

    // ---- Active Window Tracking, Approval/Question Requester Matching & Focus Restoration ----
    readonly property bool hasUrgentPrompt: NovaDaemon.urgentApproval !== null || NovaDaemon.urgentQuestion !== null
    readonly property bool urgentFocusActive: !IslandState.open
        && NovaDaemon.urgentApproval === null
        && NovaDaemon.urgentQuestion !== null
        && IslandState.questionFocused
    property string lastActiveWindowAddr: ""
    property int lastActiveWorkspaceId: 0
    property string savedPreApprovalAddr: ""
    property int savedPreApprovalWsId: 0
    property bool _approvalSessionActive: false
    property string _lastUrgentPromptKey: ""
    property string _postApprovalMode: "" // "" | "restore" | "goto"
    property string _pendingGotoAddr: ""
    property int _pendingGotoWsId: 0
    property string _pendingGotoConvId: ""
    property string _followUpFocusAddr: ""
    property int _followUpFocusWsId: 0

    function _dispatchWorkspace(wsId) {
        if (!(wsId > 0)) return;
        if (Hyprland.usingLua) {
            Hyprland.dispatch("hl.dsp.focus({ workspace = " + wsId + " })");
        } else {
            Hyprland.dispatch("workspace " + wsId);
        }
    }

    Timer {
        id: followUpFocusTimer
        interval: 45
        repeat: false
        onTriggered: {
            const addr = root._followUpFocusAddr;
            const wsId = root._followUpFocusWsId;
            root._followUpFocusAddr = "";
            root._followUpFocusWsId = 0;
            if (!addr || IslandState.open) return;
            if (root.urgentFocusActive) return;
            const curWs = Hyprland.focusedWorkspace ? Hyprland.focusedWorkspace.id : 0;
            if (wsId > 0 && curWs !== wsId) {
                root._dispatchWorkspace(wsId);
            }
            if (Hyprland.usingLua) {
                Hyprland.dispatch("hl.dsp.focus({ window = \"address:" + addr + "\" })");
            } else {
                Hyprland.dispatch("focuswindow address:" + addr);
            }
        }
    }

    Timer {
        id: postApprovalFocusTimer
        interval: 55
        repeat: false
        onTriggered: {
            if (IslandState.open) return;
            if (root.urgentFocusActive) return;

            if (root._postApprovalMode === "goto") {
                const addr = root._pendingGotoAddr;
                const wsId = root._pendingGotoWsId;
                const cid = root._pendingGotoConvId;
                root._postApprovalMode = "";
                root._pendingGotoAddr = "";
                root._pendingGotoWsId = 0;
                root._pendingGotoConvId = "";
                root.savedPreApprovalAddr = "";
                root.savedPreApprovalWsId = 0;
                if (addr.length > 0) {
                    root.focusAddress(addr, wsId);
                } else if (cid.length > 0) {
                    NovaDaemon.focusSession(cid);
                }
            } else if (root._postApprovalMode === "restore") {
                const addr = root.savedPreApprovalAddr;
                const wsId = root.savedPreApprovalWsId;
                root._postApprovalMode = "";
                root.savedPreApprovalAddr = "";
                root.savedPreApprovalWsId = 0;
                if (addr.length > 0) {
                    root.focusAddress(addr, wsId);
                }
            }
        }
    }

    function normalizeAddr(raw) {
        const s = String(raw || "").trim();
        if (!s) return "";
        const withPrefix = s.indexOf("0x") === 0 ? s : ("0x" + s);
        return /^0x[0-9a-fA-F]+$/.test(withPrefix) ? withPrefix : "";
    }

    function addressOfToplevel(tl) {
        if (!tl) return "";
        const ipc = tl.lastIpcObject || {};
        if (ipc.address) return normalizeAddr(ipc.address);
        if (tl.address) return normalizeAddr(tl.address);
        return "";
    }

    function workspaceIdOfToplevel(tl) {
        return (tl && tl.workspace && tl.workspace.id > 0) ? tl.workspace.id : 0;
    }

    function currentActiveToplevel() {
        if (Hyprland.activeToplevel && addressOfToplevel(Hyprland.activeToplevel).length > 0) {
            return Hyprland.activeToplevel;
        }
        const list = Hyprland.toplevels.values;
        for (let i = 0; i < list.length; i++) {
            if (list[i] && list[i].activated && addressOfToplevel(list[i]).length > 0) {
                return list[i];
            }
        }
        return null;
    }

    function recordActiveToplevel() {
        if (IslandState.open) return;
        if (root.urgentFocusActive) return;
        const tl = currentActiveToplevel();
        const addr = addressOfToplevel(tl);
        if (addr.length === 0) return;
        const wsId = workspaceIdOfToplevel(tl) || (Hyprland.focusedWorkspace ? Hyprland.focusedWorkspace.id : 0);
        root.lastActiveWindowAddr = addr;
        root.lastActiveWorkspaceId = wsId;
    }

    Component.onCompleted: {
        root.recordActiveToplevel();
    }

    Connections {
        target: Hyprland
        function onActiveToplevelChanged() {
            root.recordActiveToplevel();
        }
        function onFocusedWorkspaceChanged() {
            root.recordActiveToplevel();
        }
    }

    function handleUrgentPromptChanged() {
        const appr = NovaDaemon.urgentApproval;
        const ques = NovaDaemon.urgentQuestion;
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
            root._approvalSessionActive = true;
            root._lastUrgentPromptKey = nextKey;
            if (Hyprland.monitors.values.length > 0) Hyprland.refreshToplevels();
        } else {
            root._approvalSessionActive = false;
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

    Connections {
        target: NovaDaemon
        function onUrgentApprovalChanged() {
            root.handleUrgentPromptChanged();
        }
        function onUrgentQuestionChanged() {
            root.handleUrgentPromptChanged();
        }
    }

    function focusAddress(addr, wsId) {
        const cleanAddr = normalizeAddr(addr);
        const currentWs = Hyprland.focusedWorkspace ? Hyprland.focusedWorkspace.id : 0;
        const needWsSwitch = wsId > 0 && wsId !== currentWs;
        if (needWsSwitch) {
            root._dispatchWorkspace(wsId);
        }
        if (cleanAddr.length > 0) {
            if (Hyprland.usingLua) {
                Hyprland.dispatch("hl.dsp.focus({ window = \"address:" + cleanAddr + "\" })");
            } else {
                Hyprland.dispatch("focuswindow address:" + cleanAddr);
            }
            if (needWsSwitch || IslandState.open || wsId > 0) {
                root._followUpFocusAddr = cleanAddr;
                root._followUpFocusWsId = wsId > 0 ? wsId : 0;
                followUpFocusTimer.restart();
            }
        }
    }

    function focusWindow(tl) {
        if (!tl) return;
        const addr = addressOfToplevel(tl);
        const wsId = workspaceIdOfToplevel(tl);
        if (addr.length > 0 || wsId > 0) {
            root.focusAddress(addr, wsId);
        } else if (tl.wayland) {
            tl.wayland.activate();
        }
    }

    function findSessionForApproval(req) {
        if (!req) return null;
        const cid = String(req.conversationId || "");
        if (!cid) return null;
        const list = NovaDaemon.sessions || [];
        for (let i = 0; i < list.length; i++) {
            const s = list[i];
            if (s && (s.conversationId === cid || s.cliConversationId === cid)) {
                return s;
            }
        }
        return null;
    }

    function findApprovalWindow(req) {
        if (!req) return null;
        const sess = findSessionForApproval(req);
        const wins = Hyprland.toplevels.values;

        // Tier 1: exact PID match against session's processChain (closest ancestor wins)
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
                const ipc = tl.lastIpcObject || {};
                const winPid = Number(ipc.pid || 0);
                if (winPid <= 0) continue;
                const key = String(winPid);
                if (pidRank[key] !== undefined && pidRank[key] < bestRank) {
                    bestRank = pidRank[key];
                    bestTl = tl;
                }
            }
            if (bestTl) return bestTl;
        }

        // Tier 2: heuristic fallback for external sessions when processChain didn't match a GUI PID
        if (!req.isHeadlessCli) {
            const wsName = String(req.workspaceName || "").toLowerCase();
            const ideClasses = ["antigravity", "code", "cursor"];
            const termClasses = ["kitty", "alacritty", "foot", "wezterm", "ghostty", "konsole"];
            let bestTl = null;
            let bestScore = 0;
            for (let i = 0; i < wins.length; i++) {
                const tl = wins[i];
                if (!tl) continue;
                const ipc = tl.lastIpcObject || {};
                const cls = String(ipc.class || "").toLowerCase();
                const title = String(tl.title || "").toLowerCase();
                let score = 0;
                const isIde = ideClasses.some(k => cls.indexOf(k) !== -1);
                const isTerm = termClasses.some(k => cls.indexOf(k) !== -1);
                if (isIde) score += 80;
                if (isTerm) score += 60;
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

    function isNovaInternalApproval(req) {
        return !!(req && req.isHeadlessCli && !findApprovalWindow(req));
    }

    function approvalSourceLabel(req) {
        if (!req) return "CLI";
        if (isNovaInternalApproval(req)) return "Agent";
        const tl = findApprovalWindow(req);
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
            if (clsRaw.length > 0) {
                const cap = clsRaw.charAt(0).toUpperCase() + clsRaw.slice(1);
                return cap.slice(0, 12);
            }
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

    function approveRequest(req) {
        if (!req) return;
        NovaDaemon.resolveApproval(req.id, "allow", null);
    }

    function denyRequest(req) {
        if (!req) return;
        NovaDaemon.resolveApproval(req.id, "deny", null);
    }

    function goToApprovalSource(req) {
        if (!req) return;
        if (isNovaInternalApproval(req)) {
            root._postApprovalMode = "";
            root.savedPreApprovalAddr = "";
            root.savedPreApprovalWsId = 0;
            IslandState.questionFocused = false;
            if (req.workspacePath) NovaDaemon.selectWorkspace(req.workspacePath);
            NovaDaemon.selectAgentSession(req.conversationId);
            IslandState.openMode("agents");
            return;
        }
        const tl = findApprovalWindow(req);
        root._pendingGotoAddr = addressOfToplevel(tl);
        root._pendingGotoWsId = workspaceIdOfToplevel(tl);
        root._pendingGotoConvId = String(req.conversationId || "");
        root._postApprovalMode = "goto";
        IslandState.questionFocused = false;
        if (IslandState.open) IslandState.close();
        NovaDaemon.resolveApproval(req.id, "ask", null);
        postApprovalFocusTimer.restart();
    }

    function submitQuestionAnswers(req, answers) {
        if (!req) return;
        const wasFocused = IslandState.questionFocused;
        IslandState.questionFocused = false;
        if (wasFocused && root.savedPreApprovalAddr.length > 0) {
            root._postApprovalMode = "restore";
            postApprovalFocusTimer.restart();
        }
        NovaDaemon.resolveQuestion(req.id, answers || [], false, false);
    }

    function skipQuestion(req) {
        if (!req) return;
        const wasFocused = IslandState.questionFocused;
        IslandState.questionFocused = false;
        if (wasFocused && root.savedPreApprovalAddr.length > 0) {
            root._postApprovalMode = "restore";
            postApprovalFocusTimer.restart();
        }
        NovaDaemon.resolveQuestion(req.id, [], true, false);
    }

    function goToQuestionSource(req) {
        if (!req) return;
        if (isNovaInternalApproval(req)) {
            root._postApprovalMode = "";
            root.savedPreApprovalAddr = "";
            root.savedPreApprovalWsId = 0;
            IslandState.questionFocused = false;
            if (req.workspacePath) NovaDaemon.selectWorkspace(req.workspacePath);
            NovaDaemon.selectAgentSession(req.conversationId);
            IslandState.openMode("agents");
            return;
        }
        const tl = findApprovalWindow(req);
        root._pendingGotoAddr = addressOfToplevel(tl);
        root._pendingGotoWsId = workspaceIdOfToplevel(tl);
        root._pendingGotoConvId = String(req.conversationId || "");
        root._postApprovalMode = "goto";
        IslandState.questionFocused = false;
        if (IslandState.open) IslandState.close();
        NovaDaemon.resolveQuestion(req.id, [], false, true);
        postApprovalFocusTimer.restart();
    }

    function focusQuestionCard() {
        if (IslandState.open || SystemState.fullscreenActive) return;
        if (NovaDaemon.urgentApproval !== null || NovaDaemon.urgentQuestion === null) return;
        if (!IslandState.questionFocused) {
            const liveTl = root.currentActiveToplevel();
            const liveAddr = root.addressOfToplevel(liveTl);
            if (liveAddr.length > 0) {
                root.savedPreApprovalAddr = liveAddr;
                root.savedPreApprovalWsId = root.workspaceIdOfToplevel(liveTl) || (Hyprland.focusedWorkspace ? Hyprland.focusedWorkspace.id : 0);
            } else {
                root.savedPreApprovalAddr = root.lastActiveWindowAddr;
                root.savedPreApprovalWsId = root.lastActiveWorkspaceId;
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
        if (IslandState.open || SystemState.fullscreenActive) return "hidden";
        const appr = NovaDaemon.urgentApproval;
        if (appr !== null) {
            if (action === "accept") { root.approveRequest(appr); return "approved"; }
            if (action === "reject") { root.denyRequest(appr); return "denied"; }
            if (action === "source") { root.goToApprovalSource(appr); return "source"; }
            return "unknown";
        }
        const ques = NovaDaemon.urgentQuestion;
        if (ques !== null) {
            if (action === "accept") { root.focusQuestionCard(); return "focused"; }
            if (action === "reject") { root.skipQuestion(ques); return "skipped"; }
            if (action === "source") { root.goToQuestionSource(ques); return "source"; }
            return "unknown";
        }
        return "none";
    }

    function executeItem(item) {
        if (!item) return;
        if (item.kind === "app") {
            const entry = item.payload;
            if (entry.runInTerminal && entry.command && entry.command.length > 0) {
                const args = [];
                for (let i = 0; i < entry.command.length; i++) {
                    const tok = String(entry.command[i] || "").replace(/%%|(%[fFuUdDnNickvm])/g, (m, code) => code ? "" : "%");
                    if (tok.length > 0) args.push(tok);
                }
                if (args.length > 0) {
                    const launch = ["kitty"];
                    if (entry.workingDirectory && String(entry.workingDirectory).length > 0) {
                        launch.push("--directory", String(entry.workingDirectory));
                    }
                    launch.push("-e");
                    Quickshell.execDetached(launch.concat(args));
                }
            } else {
                entry.execute();
            }
        } else if (item.kind === "window") {
            root.focusWindow(item.payload);
        } else if (item.kind === "calc") {
            if (item.payload) {
                Quickshell.execDetached(["wl-copy", "--", String(item.payload)]);
            }
        } else if (item.kind === "cmd") {
            if (item.payload === "powersaver") {
                SystemState.togglePowerSaver();
            } else {
                Quickshell.execDetached(item.payload);
            }
        }
    }
}
