pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

// Native client for the headless Rust nova-daemon (127.0.0.1:47920)
// Streams real-time events via /api/events NDJSON and mutates state over XMLHttpRequest.
Singleton {
    id: root

    property string baseUrl: "http://127.0.0.1:47920"
    property string ipcToken: ""
    property bool connected: false

    // ---- Mission Control State (pushed via snapshot) ----
    property var sessions: []
    property var pendingApprovals: []
    property var pendingQuestions: []
    property var recentWorkspaces: []
    property var agents: []
    property var agyHooks: null
    property var settings: ({})

    // ---- Persistent Agents Cockpit State ----
    property string activeWorkspacePath: ""
    property var customWorkspaces: []
    property string selectedSessionId: ""
    property bool isNewAgentChat: false
    property var hiddenSessionIds: ({})
    property string selectedModelId: ""
    property string selectedEffort: ""
    property string selectedPlanner: ""
    property string selectedExecutor: ""
    property var savedModelEfforts: ({})
    property var promptHistory: []
    property string selectedPermission: "auto"
    property bool sandboxEnabled: false
    property string selectedCustomAgent: ""
    property var extraDirs: []
    property bool _permSyncedFromDaemon: false
    property bool _agyCliSettingsLoaded: false
    property var _agyCliSettingsCache: null
    property var pastAgySessions: []
    property bool pastSessionsLoading: false
    property var agyUsage: null
    property bool agyUsageLoading: false
    property string agyUsageError: ""
    property string agyAccountEmail: ""
    property bool agyAuthBusy: false
    property bool agyAuthLoggingIn: false
    property string agyAuthUrl: ""
    property string agyAuthError: ""
    property string agyAuthStatus: ""
    property bool _loginCancelled: false
    property int _loginAttemptId: 0
    property bool _reopenAfterLogin: false
    property var _loginCallback: null
    property var _logoutCallback: null
    property double _lastUsageFetchMs: 0
    property int _prevActiveSessionCount: 0
    property string agentError: ""

    readonly property string agyAccountTier: (agyDescriptor && agyDescriptor.accountTier) ? String(agyDescriptor.accountTier) : ""
    readonly property string agyCliVersion: (agyDescriptor && agyDescriptor.cliVersion) ? String(agyDescriptor.cliVersion) : ""
    readonly property var agyCustomAgents: (agyDescriptor && agyDescriptor.customAgents) ? asList(agyDescriptor.customAgents) : []

    function asList(v) {
        return (v && typeof v.length === "number") ? v : [];
    }

    function isInternalSandboxPath(p) {
        const s = String(p || "").toLowerCase();
        return s.indexOf("chat-sandbox") !== -1 || s.indexOf("nova-chat") !== -1 || s.indexOf("/nova/chat") !== -1;
    }

    function basenameOf(p) {
        const clean = String(p || "").replace(/[\/\\]+$/, "");
        if (!clean) return "Workspace";
        const idx = Math.max(clean.lastIndexOf("/"), clean.lastIndexOf("\\"));
        return idx >= 0 ? clean.slice(idx + 1) : clean;
    }

    readonly property var agyDescriptor: {
        for (let i = 0; i < agents.length; i++) {
            if (agents[i] && agents[i].id === "agy") return agents[i];
        }
        return null;
    }

    readonly property var agyModels: {
        const raw = (agyDescriptor && agyDescriptor.models) ? asList(agyDescriptor.models) : [];
        if (raw.length === 0) return [];

        // Keep AGY CLI v1.6.4 parity with live daemon descriptors:
        // align Neon/Helium default effort to "high" and expose Gemini Helium
        // as the #1 default Orchestrator executor when missing from the daemon payload.
        let helium = null;
        for (let i = 0; i < raw.length; i++) {
            const m = raw[i];
            if (m && String(m.id || "") === "gemini-helium") {
                helium = m;
                break;
            }
        }

        const out = [];
        for (let i = 0; i < raw.length; i++) {
            const src = raw[i];
            if (!src) continue;
            const id = String(src.id || "");
            const copy = {
                id: id,
                name: src.name,
                hint: src.hint,
                supportedEfforts: asList(src.supportedEfforts),
                defaultEffort: (id === "gemini-4-neon" || id === "gemini-helium") ? "high" : src.defaultEffort,
                effortInSlug: src.effortInSlug,
                serviceTiers: asList(src.serviceTiers),
                defaultServiceTier: src.defaultServiceTier,
                orchestrator: null
            };

            if (src.orchestrator) {
                const orch = src.orchestrator;
                const baseExecutors = asList(orch.executors);
                const executors = [];
                let hasHelium = false;
                for (let j = 0; j < baseExecutors.length; j++) {
                    const ex = baseExecutors[j];
                    if (ex && String(ex.id || "") === "gemini-helium") hasHelium = true;
                }
                if (helium && !hasHelium) {
                    executors.push({
                        id: String(helium.id || "gemini-helium"),
                        name: helium.name || "Gemini Helium",
                        supportedEfforts: asList(helium.supportedEfforts),
                        defaultEffort: "high"
                    });
                }
                for (let j = 0; j < baseExecutors.length; j++) {
                    if (baseExecutors[j]) executors.push(baseExecutors[j]);
                }

                const rawDefaultExec = String(orch.defaultExecutor || "");
                const defaultExec = (helium && (!rawDefaultExec || rawDefaultExec === "gemini-4-hydrogen-high"))
                    ? "gemini-helium-high"
                    : rawDefaultExec;

                copy.orchestrator = {
                    cliExecutor: orch.cliExecutor,
                    cliPlanner: orch.cliPlanner,
                    defaultExecutor: defaultExec,
                    defaultPlanner: orch.defaultPlanner,
                    executors: executors,
                    planners: asList(orch.planners)
                };
            }

            out.push(copy);
        }
        return out;
    }

    readonly property var agyCommands: {
        if (selectedSession && selectedSession.availableCommands) {
            const sc = asList(selectedSession.availableCommands);
            if (sc.length > 0) return sc;
        }
        if (agyDescriptor && agyDescriptor.availableCommands) {
            return asList(agyDescriptor.availableCommands);
        }
        return [];
    }

    readonly property var fallbackAgyPermissions: [
        { id: "auto", label: "Auto" },
        { id: "accept-edits", label: "Accept edits" },
        { id: "default", label: "Default" },
        { id: "plan", label: "Plan" },
        { id: "full_access", label: "Full Access" }
    ]

    readonly property var agyPermissions: {
        const list = (agyDescriptor && agyDescriptor.permissionPresets) ? asList(agyDescriptor.permissionPresets) : [];
        return list.length > 0 ? list : fallbackAgyPermissions;
    }

    readonly property var allWorkspaces: {
        const seen = {};
        const out = [];
        function pushWs(rawPath, rawName) {
            const p = String(rawPath || "").replace(/\/+$/, "");
            if (!p || isInternalSandboxPath(p)) return;
            const key = p.toLowerCase();
            if (seen[key]) return;
            seen[key] = true;
            out.push({ path: p, name: rawName || basenameOf(p) });
        }
        for (let i = 0; i < recentWorkspaces.length; i++) {
            if (recentWorkspaces[i]) pushWs(recentWorkspaces[i].path, recentWorkspaces[i].name);
        }
        for (let i = 0; i < sessions.length; i++) {
            if (sessions[i] && sessions[i].createdByNova) pushWs(sessions[i].workspacePath, sessions[i].workspaceName);
        }
        for (let i = 0; i < customWorkspaces.length; i++) {
            pushWs(customWorkspaces[i], basenameOf(customWorkspaces[i]));
        }
        if (out.length === 0) {
            pushWs(root._defaultHome(), basenameOf(root._defaultHome()) || "home");
        }
        return out;
    }

    readonly property string effectiveWorkspacePath: {
        if (activeWorkspacePath && activeWorkspacePath.length > 0) return activeWorkspacePath;
        if (allWorkspaces.length > 0) return allWorkspaces[0].path;
        return root._defaultHome();
    }

    readonly property var workspaceSessions: {
        const target = effectiveWorkspacePath.toLowerCase();
        const out = [];
        for (let i = 0; i < sessions.length; i++) {
            const s = sessions[i];
            if (!s) continue;
            if (!s.createdByNova) continue;
            if (isInternalSandboxPath(s.workspacePath)) continue;
            if (hiddenSessionIds[s.conversationId]) continue;
            if (s.cliConversationId && hiddenSessionIds[s.cliConversationId]) continue;
            if (String(s.workspacePath || "").replace(/\/+$/, "").toLowerCase() === target) {
                out.push(s);
            }
        }
        return out;
    }

    readonly property var selectedSession: {
        if (isNewAgentChat) return null;
        if (selectedSessionId && selectedSessionId.length > 0) {
            for (let i = 0; i < workspaceSessions.length; i++) {
                const s = workspaceSessions[i];
                if (s.conversationId === selectedSessionId || s.cliConversationId === selectedSessionId) {
                    return s;
                }
            }
        }
        return workspaceSessions.length > 0 ? workspaceSessions[0] : null;
    }

    readonly property int activeSessionCount: {
        let count = 0;
        for (let i = 0; i < sessions.length; i++) {
            const s = sessions[i];
            if (s && s.createdByNova && (s.status === "active" || s.bgRunning)) count += 1;
        }
        return count;
    }

    onActiveSessionCountChanged: {
        if (root.activeSessionCount < root._prevActiveSessionCount && root.connected) {
            postTurnUsageTimer.restart();
        }
        root._prevActiveSessionCount = root.activeSessionCount;
    }

    Timer {
        id: postTurnUsageTimer
        interval: 1800
        repeat: false
        onTriggered: root.refreshAgyUsage(true)
    }

    readonly property int waitingCount: pendingApprovals.length + pendingQuestions.length
    readonly property var urgentApproval: pendingApprovals.length > 0 ? pendingApprovals[0] : null
    readonly property var urgentQuestion: pendingQuestions.length > 0 ? pendingQuestions[0] : null

    readonly property string statusSummary: {
        if (urgentApproval) {
            return "Approve · " + (urgentApproval.toolName || "tool");
        }
        if (urgentQuestion) {
            return "Question · " + (urgentQuestion.workspaceName || "agent");
        }
        if (voiceState === "recording") {
            return "Rec · " + voiceActiveModeId;
        }
        if (voiceState === "transcribing") {
            return "Transcribing…";
        }
        if (voiceState === "summarizing") {
            return "Summarizing…";
        }
        if (voiceState === "live_talk") {
            return "Live · quiz";
        }
        if (voiceState === "live_translate") {
            return "Live · translate";
        }
        if (activeSessionCount > 0) {
            return activeSessionCount + (activeSessionCount === 1 ? " agent active" : " agents active");
        }
        return "";
    }

    // ---- Quick Chat State ----
    property var chatThreads: []
    property var hiddenChatTabIds: ({})
    property string activeThreadId: ""
    property bool chatStreaming: false
    property string chatRunId: ""
    property string chatStreamBuffer: ""
    property string chatStreamReasoning: ""
    property string chatError: ""
    property string chatPersonaId: "general"
    property string chatProvider: "cli_agy"

    // ---- Simple Voice-to-Text State ----
    signal voiceTranscriptReady(string text)

    property string voiceState: "idle" // idle | recording | transcribing | summarizing | speaking | live_talk | live_translate
    property string voiceActiveModeId: "note-record"
    property string voiceUiMode: "general" // general | note-record | meeting-note | idea-summary | quiz | translate
    property string voiceTranslateTarget: "th" // "th" | "en"
    property var voiceModes: []
    property bool voiceAutoSpeak: false
    property bool voiceGeminiConfigured: false
    property double voiceRecordingElapsed: 0
    property string voiceLastNotePath: ""
    property string voiceLastError: ""
    property string voiceLiveBuffer: ""
    property string voiceLiveUserLine: ""
    property string voiceLiveModelLine: ""
    property real voiceLiveLevel: 0.0
    property var voiceLiveBands: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
    property string voiceLiveSpeaker: "idle" // idle | listening | user | nova
    property string voiceLiveThreadId: ""
    property string voiceLiveModelName: "gemini-live-1"
    property string memoryNotice: ""
    property string pendingVoiceDraft: ""

    readonly property bool voiceBusy: voiceState === "recording"
        || voiceState === "transcribing"
        || voiceState === "summarizing"
        || voiceState === "live_talk"
        || voiceState === "live_translate"

    readonly property string voiceElapsedText: {
        const total = Math.max(0, Math.floor(voiceRecordingElapsed));
        const mins = Math.floor(total / 60);
        const secs = total % 60;
        return mins + ":" + (secs < 10 ? "0" : "") + secs;
    }

    Timer {
        id: voiceRecordTicker
        interval: 1000
        repeat: true
        running: root.voiceState === "recording"
        onTriggered: root.voiceRecordingElapsed += 1
    }

    readonly property var activeThread: {
        for (let i = 0; i < chatThreads.length; i++) {
            if (chatThreads[i] && chatThreads[i].id === activeThreadId) {
                return chatThreads[i];
            }
        }
        const hidden = hiddenChatTabIds || ({});
        for (let i = 0; i < chatThreads.length; i++) {
            if (chatThreads[i] && !hidden[chatThreads[i].id]) {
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

    // ---- Focus Pomodoro & Calendar State ----
    property bool focusRunning: false
    property string focusMode: "focus" // "focus" | "short" | "long"
    property int focusRemainingSec: 1500
    property int focusTotalSec: 1500
    property var calendarItems: []

    readonly property string focusTimeText: {
        const s = Math.max(0, focusRemainingSec);
        const mins = Math.floor(s / 60);
        const secs = s % 60;
        return (mins < 10 ? "0" : "") + mins + ":" + (secs < 10 ? "0" : "") + secs;
    }

    readonly property real focusProgress: focusTotalSec > 0
        ? Math.max(0.0, Math.min(1.0, 1.0 - (focusRemainingSec / focusTotalSec)))
        : 0.0

    Timer {
        id: focusTicker
        interval: 1000
        repeat: true
        running: root.focusRunning
        onTriggered: {
            if (root.focusRemainingSec > 1) {
                root.focusRemainingSec -= 1;
            } else {
                root.focusRemainingSec = 0;
                root.focusRunning = false;
                Quickshell.execDetached(["notify-send", "NOVA Focus", "Session complete!"]);
            }
        }
    }


    function _defaultHome() {
        return Quickshell.env("HOME") || "/tmp";
    }

    // Tracks exponential backoff for stream reconnects
    property int _reconnectAttempts: 0

    Timer {
        id: reconnectTimer
        interval: 1500
        onTriggered: {
            if (!streamProc.running) {
                if (!tokenLoader.running) {
                    tokenLoader.collected = "";
                    tokenLoader.running = true;
                }
            }
        }
    }

    // Reads ~/.gemini/antigravity-cli/settings.json once on startup to mirror the user's real AGY CLI config
    Process {
        id: agySettingsLoader
        command: ["sh", "-c", "cat \"$HOME/.gemini/antigravity-cli/settings.json\" 2>/dev/null || true"]
        running: true

        property string collected: ""

        stdout: SplitParser {
            onRead: data => {
                agySettingsLoader.collected += (data || "") + "\n";
            }
        }

        onExited: (code, status) => {
            const raw = agySettingsLoader.collected.trim();
            agySettingsLoader.collected = "";
            if (!raw) return;
            try {
                root._agyCliSettingsCache = JSON.parse(raw);
                root.applyAgyCliSettingsIfNeeded();
            } catch (e) {}
        }
    }

    // Loads last known AGY quota from disk cache for instant 0ms /usage render on startup/reload
    Process {
        id: usageCacheLoader
        command: ["sh", "-c", "cat \"$HOME/.cache/nova-agy-usage.json\" 2>/dev/null || true"]
        running: true

        property string collected: ""

        stdout: SplitParser {
            onRead: data => {
                if (data) usageCacheLoader.collected += data;
            }
        }

        onExited: (code, status) => {
            const raw = (usageCacheLoader.collected || "").trim();
            usageCacheLoader.collected = "";
            if (!raw || root.agyUsage) return;
            try {
                const parsed = JSON.parse(raw);
                if (parsed && parsed.windows) {
                    root.agyUsage = parsed;
                }
            } catch (e) {}
        }
    }

    // Detects the currently signed-in AGY Google account email via `agy login --status`
    Process {
        id: agyAccountLoader
        command: ["sh", "-c", "agy login --status 2>&1 || true"]
        running: true

        property string collected: ""

        stdout: SplitParser {
            onRead: data => {
                if (data) agyAccountLoader.collected += data + "\n";
            }
        }

        onExited: (code, status) => {
            const raw = agyAccountLoader.collected || "";
            agyAccountLoader.collected = "";
            const m = raw.match(/Signed in as\s+([^\s()]+@[^\s()]+)/i);
            root.agyAccountEmail = m ? String(m[1]) : "";
        }
    }

    // Signs out of AGY cleanly and clears cached quota
    Process {
        id: agyLogoutProc
        command: ["sh", "-c", "rm -f \"$HOME/.cache/nova-agy-usage.json\" && exec agy logout 2>&1"]
        running: false

        property string collected: ""

        stdout: SplitParser {
            onRead: data => {
                if (data) agyLogoutProc.collected += data + "\n";
            }
        }

        onExited: (code, status) => {
            const raw = (agyLogoutProc.collected || "").trim();
            agyLogoutProc.collected = "";
            root.agyAuthBusy = false;
            root.agyAuthLoggingIn = false;
            root.agyAuthUrl = "";
            const cb = root._logoutCallback;
            root._logoutCallback = null;
            if (code === 0) {
                root.agyAccountEmail = "";
                root.agyUsage = null;
                root._lastUsageFetchMs = 0;
                root.agyUsageError = "Signed out — run /login or click Sign in";
                root.agyAuthStatus = "Signed out";
                root.agyAuthError = "";
                apiRequest("POST", "/api/agy/workers/reset", {}, () => root.refreshAgyAccount(), () => root.refreshAgyAccount());
                if (cb) cb({ ok: true });
            } else {
                const lines = raw.split(/\r?\n/).map(l => l.trim()).filter(l => l.length > 0 && !/^[IWE]\d{4}\s/.test(l));
                root.agyAuthError = lines.length > 0 ? lines[lines.length - 1] : "Logout failed";
                if (cb) cb({ ok: false, error: root.agyAuthError });
            }
        }
    }

    // Signs in / switches Google account using native `agy login` (supports unified Google sessions)
    Process {
        id: agyLoginProc
        command: ["sh", "-c", "exec agy login 2>&1"]
        running: false

        property int attemptId: 0
        property string collected: ""

        stdout: SplitParser {
            onRead: data => {
                const line = data || "";
                agyLoginProc.collected += line + "\n";
                if (root.agyAuthUrl === "") {
                    const m = line.match(/https:\/\/[^\s"'<>]+/);
                    if (m) root.agyAuthUrl = String(m[0]).replace(/[.,)\]]+$/, "");
                }
            }
        }

        onExited: (code, status) => {
            const raw = agyLoginProc.collected || "";
            agyLoginProc.collected = "";
            if (agyLoginProc.attemptId !== root._loginAttemptId) return;
            const wasCancelled = root._loginCancelled;
            const shouldReopen = root._reopenAfterLogin;
            const cb = root._loginCallback;
            root._loginCancelled = false;
            root._reopenAfterLogin = false;
            root._loginCallback = null;
            root.agyAuthBusy = false;
            root.agyAuthLoggingIn = false;
            root.agyAuthUrl = "";

            if (wasCancelled) {
                root.agyAuthStatus = "";
                root.agyAuthError = "";
                if (cb) cb({ ok: false, cancelled: true });
                return;
            }

            if (code === 0) {
                Quickshell.execDetached(["sh", "-c", "rm -f \"$HOME/.cache/nova-agy-usage.json\""]);
                const em = raw.match(/Signed in as\s+([^\s()]+@[^\s()]+)/i);
                if (em) root.agyAccountEmail = String(em[1]);
                root.agyUsage = null;
                root._lastUsageFetchMs = 0;
                root.agyUsageError = "";
                root.agyAuthError = "";
                root.agyAuthStatus = "Signed in";
                apiRequest("POST", "/api/agy/workers/reset", {}, () => {
                    root.refreshAgyAccount();
                    root.refreshAgyUsage(true);
                }, () => {
                    root.refreshAgyAccount();
                    root.refreshAgyUsage(true);
                });
                if (shouldReopen) {
                    IslandState.openMode("agents");
                    IslandState.initialQuery = "agent:usage";
                }
                if (cb) cb({ ok: true, status: "completed", message: "Signed in" });
            } else {
                const lines = raw.split(/\r?\n/).map(l => l.trim()).filter(l => l.length > 0 && !/^[IWE]\d{4}\s/.test(l));
                const cleanErr = lines.length > 0 ? lines[lines.length - 1] : "Sign-in did not complete";
                root.agyAuthError = cleanErr;
                root.agyAuthStatus = "";
                if (shouldReopen) {
                    IslandState.openMode("agents");
                    IslandState.initialQuery = "agent:usage";
                }
                if (cb) cb({ ok: false, error: cleanErr });
            }
        }
    }

    // Loads closed Agent tab IDs from disk so closed tabs stay closed across restarts
    Process {
        id: hiddenTabsLoader
        command: ["sh", "-c", "cat \"$HOME/.local/share/nova/hidden_agent_tabs.json\" 2>/dev/null || true"]
        running: true

        property string collected: ""

        stdout: SplitParser {
            onRead: data => {
                if (data) hiddenTabsLoader.collected += data;
            }
        }

        onExited: (code, status) => {
            const raw = (hiddenTabsLoader.collected || "").trim();
            hiddenTabsLoader.collected = "";
            if (!raw) return;
            try {
                const parsed = JSON.parse(raw);
                if (parsed && typeof parsed === "object" && !Array.isArray(parsed)) {
                    const merged = Object.assign({}, parsed, root.hiddenSessionIds);
                    root.hiddenSessionIds = merged;
                    if (root.selectedSessionId && merged[root.selectedSessionId]) {
                        root.selectedSessionId = "";
                    }
                }
            } catch (e) {}
        }
    }

    function _saveHiddenSessionIds() {
        Quickshell.execDetached([
            "sh", "-c",
            "mkdir -p \"$HOME/.local/share/nova\" && printf '%s' \"$1\" > \"$HOME/.local/share/nova/hidden_agent_tabs.json.tmp.$$\" && mv \"$HOME/.local/share/nova/hidden_agent_tabs.json.tmp.$$\" \"$HOME/.local/share/nova/hidden_agent_tabs.json\"",
            "_",
            JSON.stringify(root.hiddenSessionIds || ({}))
        ]);
    }

    // Loads closed Chat tab IDs from disk so closing a tab keeps the chat safely in History
    Process {
        id: hiddenChatTabsLoader
        command: ["sh", "-c", "cat \"$HOME/.local/share/nova/hidden_chat_tabs.json\" 2>/dev/null || true"]
        running: true

        property string collected: ""

        stdout: SplitParser {
            onRead: data => {
                if (data) hiddenChatTabsLoader.collected += data;
            }
        }

        onExited: (code, status) => {
            const raw = (hiddenChatTabsLoader.collected || "").trim();
            hiddenChatTabsLoader.collected = "";
            if (!raw) return;
            try {
                const parsed = JSON.parse(raw);
                if (parsed && typeof parsed === "object" && !Array.isArray(parsed)) {
                    const merged = Object.assign({}, parsed, root.hiddenChatTabIds);
                    root.hiddenChatTabIds = merged;
                    if (root.activeThreadId && merged[root.activeThreadId]) {
                        let nextId = "";
                        for (let i = 0; i < root.chatThreads.length; i++) {
                            const th = root.chatThreads[i];
                            if (th && !merged[th.id]) {
                                nextId = th.id;
                                break;
                            }
                        }
                        root.activeThreadId = nextId;
                    }
                }
            } catch (e) {}
        }
    }

    function _saveHiddenChatTabIds() {
        Quickshell.execDetached([
            "sh", "-c",
            "mkdir -p \"$HOME/.local/share/nova\" && printf '%s' \"$1\" > \"$HOME/.local/share/nova/hidden_chat_tabs.json.tmp.$$\" && mv \"$HOME/.local/share/nova/hidden_chat_tabs.json.tmp.$$\" \"$HOME/.local/share/nova/hidden_chat_tabs.json\"",
            "_",
            JSON.stringify(root.hiddenChatTabIds || ({}))
        ]);
    }

    // Loads per-model effort & Orchestrator role preferences from disk
    Process {
        id: effortPrefsLoader
        command: ["sh", "-c", "cat \"$HOME/.cache/nova-agy-model-efforts.json\" 2>/dev/null || true"]
        running: true

        property string collected: ""

        stdout: SplitParser {
            onRead: data => {
                if (data) effortPrefsLoader.collected += data;
            }
        }

        onExited: (code, status) => {
            const raw = (effortPrefsLoader.collected || "").trim();
            effortPrefsLoader.collected = "";
            if (!raw) return;
            try {
                const parsed = JSON.parse(raw);
                if (parsed && typeof parsed === "object") {
                    root.savedModelEfforts = parsed;
                    if (root.selectedModelId) {
                        const m = root.activeModelObject();
                        if (m) {
                            if (m.orchestrator) {
                                if (parsed["_orch_planner"]) root.selectedPlanner = String(parsed["_orch_planner"]);
                                if (parsed["_orch_executor"]) root.selectedExecutor = String(parsed["_orch_executor"]);
                            } else {
                                const eff = root.effortForModel(m);
                                if (eff) root.selectedEffort = eff;
                            }
                        }
                    }
                }
            } catch (e) {}
        }
    }

    // Quietly keeps AGY quota warm (60s while viewing Agent tab, 2m in background)
    Timer {
        id: usageWarmTimer
        interval: (IslandState.open && IslandState.activeTab === "agents") ? 60000 : 120000
        repeat: true
        running: root.connected
        onTriggered: root.refreshAgyUsage(false)
    }

    // Reads ~/.local/share/nova/ipc.token cleanly once on startup / reconnect
    Process {
        id: tokenLoader
        command: ["sh", "-c", "tr -d '\\r\\n' < \"$HOME/.local/share/nova/ipc.token\" 2>/dev/null || true"]
        running: true

        property string collected: ""

        stdout: SplitParser {
            onRead: data => {
                const line = (data || "").trim();
                if (line.length > 0) tokenLoader.collected = line;
            }
        }

        onExited: (code, status) => {
            if (tokenLoader.collected.length > 0) {
                root.ipcToken = tokenLoader.collected;
                tokenLoader.collected = "";
                streamProc.running = true;
                root.refreshChatThreads();
                root.refreshCalendar();
                root.refreshAgyAccount();
                root.refreshAgyUsage(false);
                root.refreshVoiceStatus();
                root.refreshVoiceModes();
                root.refreshChatSecretsStatus();
            } else {
                root.connected = false;
                reconnectTimer.restart();
            }
        }
    }

    // Persistent NDJSON event stream via curl -K - (keeps token out of argv)
    Process {
        id: streamProc
        command: [
            "sh", "-c",
            "tok=$(tr -d '\\r\\n' < \"$HOME/.local/share/nova/ipc.token\" 2>/dev/null); [ -n \"$tok\" ] || exit 1; printf 'header = \"X-Nova-Token: %s\"\\n' \"$tok\" | exec curl -sN --no-buffer --connect-timeout 5 --keepalive-time 15 -K - 'http://127.0.0.1:47920/api/events?compact=1'"
        ]
        running: false

        stdout: SplitParser {
            onRead: data => root.handleStreamLine(data)
        }

        onExited: (code, status) => {
            root.connected = false;
            root.chatStreaming = false;
            root.chatRunId = "";
            root.chatStreamBuffer = "";
            root.chatStreamReasoning = "";
            root.voiceState = "idle";
            root.voiceLiveSpeaker = "";
            root.voiceLiveBands = [0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0];
            root.voiceLiveThreadId = "";
            root._reconnectAttempts = Math.min(root._reconnectAttempts + 1, 5);
            const backoffs = [1500, 3000, 6000, 15000, 30000];
            reconnectTimer.interval = backoffs[Math.min(root._reconnectAttempts - 1, backoffs.length - 1)];
            reconnectTimer.restart();
        }
    }

    function handleStreamLine(rawLine) {
        const line = (rawLine || "").trim();
        if (!line) return;
        let ev = null;
        try {
            ev = JSON.parse(line);
        } catch (e) {
            return;
        }
        if (!ev || !ev.type) return;

        root.connected = true;
        root._reconnectAttempts = 0;

        if (ev.type === "ping") {
            return;
        }

        if (ev.type === "approvals") {
            root.pendingApprovals = Array.isArray(ev.pendingApprovals) ? ev.pendingApprovals : [];
            root.pendingQuestions = Array.isArray(ev.pendingQuestions) ? ev.pendingQuestions : [];
            return;
        }

        if (ev.type === "snapshot" && ev.data) {
            const d = ev.data;
            root.settings = d.settings || {};
            if (!root._permSyncedFromDaemon && d.settings && d.settings.agentConfigs && d.settings.agentConfigs.agy) {
                const p = d.settings.agentConfigs.agy.defaultPermission || d.settings.agentConfigs.agy.lastUsedPermission;
                if (p && String(p).length > 0) {
                    root.selectedPermission = String(p);
                    root._permSyncedFromDaemon = true;
                }
            }
            const nextSessions = Array.isArray(d.sessions) ? d.sessions : [];
            root.sessions = nextSessions;
            root.pendingApprovals = Array.isArray(d.pendingApprovals) ? d.pendingApprovals : [];
            root.pendingQuestions = Array.isArray(d.pendingQuestions) ? d.pendingQuestions : [];
            root.recentWorkspaces = Array.isArray(d.recentWorkspaces) ? d.recentWorkspaces : [];
            root.agents = asList(d.agents);
            root.agyHooks = d.agyHooks || null;
            root.applyAgyCliSettingsIfNeeded();

            // Track pending-* -> real AGY UUID conversationId transitions seamlessly
            if (!root.isNewAgentChat && root.selectedSessionId.length > 0) {
                let matched = false;
                for (let i = 0; i < nextSessions.length; i++) {
                    const s = nextSessions[i];
                    if (s && (s.conversationId === root.selectedSessionId || s.cliConversationId === root.selectedSessionId)) {
                        matched = true;
                        break;
                    }
                }
                if (!matched && root.selectedSessionId.indexOf("pending-") === 0) {
                    const wsKey = root.effectiveWorkspacePath.toLowerCase();
                    for (let i = 0; i < nextSessions.length; i++) {
                        const s = nextSessions[i];
                        if (!s || root.isInternalSandboxPath(s.workspacePath)) continue;
                        if (root.hiddenSessionIds[s.conversationId]) continue;
                        if (String(s.workspacePath || "").replace(/\/+$/, "").toLowerCase() === wsKey) {
                            root.selectedSessionId = s.conversationId;
                            break;
                        }
                    }
                }
            }
            return;
        }

        if (ev.type === "chat_stream") {
            const kind = ev.event || "";
            if (kind === "start") {
                root.chatStreaming = true;
                root.chatRunId = ev.runId || "";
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
                root.appendMessageToThread(ev.threadId || root.activeThreadId, msg, ev.cliConversationId || null);
                root.chatStreaming = false;
                root.chatRunId = "";
                root.chatStreamBuffer = "";
                root.chatStreamReasoning = "";
                root.saveChatThreads();
            } else if (kind === "error") {
                if (ev.runId && root.chatRunId && ev.runId !== root.chatRunId) return;
                root.chatStreaming = false;
                root.chatRunId = "";
                root.chatError = ev.error || "Chat request failed";
                root.chatStreamBuffer = "";
                root.chatStreamReasoning = "";
            }
            return;
        }

        if (ev.type === "voice_state" && ev.status) {
            root.applyVoiceStatus(ev.status);
            return;
        }

        if (ev.type === "voice_job") {
            const jkind = ev.event || "";
            if (jkind === "done") {
                const hasSummary = !!(ev.summary && String(ev.summary).trim().length > 0);
                const rawTranscript = (ev.transcript && String(ev.transcript).trim().length > 0)
                    ? String(ev.transcript)
                    : null;
                // Simple voice-to-text (ptt) drops original text directly into Chat input and opens Chat.
                if (ev.modeId === "ptt" && !hasSummary && rawTranscript) {
                    root.chatError = "";
                    root.pendingVoiceDraft = rawTranscript;
                    root.voiceTranscriptReady(rawTranscript);
                    if (!IslandState.open || IslandState.activeTab !== "chat") {
                        IslandState.openMode("chat");
                    }
                    return;
                }
                const body = hasSummary
                    ? String(ev.summary)
                    : (rawTranscript || "");
                const footer = ev.notePath
                    ? ("\n\n---\n_Saved note:_ `" + String(ev.notePath) + "`")
                    : "";
                root.appendSystemNoteToChat(
                    "NOVA · " + String(ev.modeId || "voice"),
                    body + footer,
                    hasSummary ? rawTranscript : null
                );
                root.chatError = "";
            } else if (jkind === "error") {
                root.chatError = String(ev.error || "Voice job failed");
            }
            return;
        }

        if (ev.type === "voice_live") {
            const lkind = ev.event || "";
            if (lkind === "ready") {
                root.voiceLiveUserLine = "";
                root.voiceLiveModelLine = "";
                root.voiceLiveSpeaker = "listening";
                root.voiceLiveLevel = 0.0;
                root.voiceLiveModelName = (ev.modeId === "translate") ? "gemini-4-live-translate" : "gemini-live-1";
                root.voiceLiveBuffer = "Listening… speak naturally";
                root.chatError = "";
                // Spawn a fresh Chat thread for each Live voice session so every exchange is saved in History.
                const label = (ev.modeId === "translate") ? "Translate" : "Live";
                const d = new Date();
                const months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];
                const hh = (d.getHours() < 10 ? "0" : "") + d.getHours();
                const mm = (d.getMinutes() < 10 ? "0" : "") + d.getMinutes();
                const title = label + " · " + months[d.getMonth()] + " " + d.getDate() + " " + hh + ":" + mm;
                root.voiceLiveThreadId = root.createLiveThread(title, String(ev.modeId || "live"));
            } else if (lkind === "level") {
                root.voiceLiveSpeaker = String(ev.speaker || "listening");
                root.voiceLiveLevel = Math.max(0.0, Math.min(1.0, Number(ev.level || 0)));
                if (Array.isArray(ev.bands) && ev.bands.length === 18) {
                    root.voiceLiveBands = ev.bands;
                } else if (root.voiceLiveLevel === 0.0) {
                    root.voiceLiveBands = [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0];
                }
            } else if (lkind === "input_transcript") {
                root.voiceLiveUserLine += String(ev.text || "");
                root.voiceLiveBuffer = "**You:** " + root.voiceLiveUserLine
                    + (root.voiceLiveModelLine.length > 0 ? ("\n\n**NOVA:** " + root.voiceLiveModelLine) : "");
            } else if (lkind === "output_transcript") {
                // Flush user's spoken input bubble as soon as NOVA starts responding.
                if (root.voiceLiveUserLine.trim().length > 0) {
                    root.appendLiveTurnMessage("user", root.voiceLiveUserLine.trim());
                    root.voiceLiveUserLine = "";
                }
                root.voiceLiveModelLine += String(ev.text || "");
                root.voiceLiveBuffer = "**NOVA:** " + root.voiceLiveModelLine;
            } else if (lkind === "turn_complete") {
                root.flushLiveTurnBuffers();
            } else if (lkind === "interrupted") {
                if (root.voiceLiveModelLine.trim().length > 0) {
                    root.appendLiveTurnMessage("assistant", root.voiceLiveModelLine.trim());
                }
                root.voiceLiveModelLine = "";
                root.voiceLiveSpeaker = "listening";
                root.voiceLiveLevel = 0.0;
                root.voiceLiveBands = [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0];
            } else if (lkind === "error") {
                root.chatError = String(ev.error || "Live voice session error");
            } else if (lkind === "closed") {
                root.flushLiveTurnBuffers();
                root.voiceLiveBuffer = "";
                root.voiceLiveSpeaker = "idle";
                root.voiceLiveLevel = 0.0;
                root.voiceLiveBands = [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0];
                root.voiceLiveThreadId = "";
                if (ev.error) {
                    root.chatError = String(ev.error);
                }
            }
        }
    }

    function apiRequest(method, path, payload, onOk, onErr, _retriedAuth) {
        if (!ipcToken) {
            if (onErr) onErr("Daemon token not ready");
            return;
        }
        const xhr = new XMLHttpRequest();
        xhr.open(method, root.baseUrl + path, true);
        xhr.timeout = 20000;
        xhr.setRequestHeader("X-Nova-Token", root.ipcToken);
        xhr.setRequestHeader("Content-Type", "application/json");
        xhr.ontimeout = function() {
            if (onErr) onErr("Request timed out");
        };
        xhr.onerror = function() {
            if (onErr) onErr("Network error communicating with daemon");
        };
        xhr.onreadystatechange = function() {
            if (xhr.readyState !== XMLHttpRequest.DONE) return;
            if (xhr.status === 0) return; // handled by ontimeout / onerror
            if (xhr.status === 401 && !_retriedAuth) {
                if (!tokenLoader.running) {
                    tokenLoader.collected = "";
                    tokenLoader.running = true;
                }
                const retryTimer = Qt.createQmlObject('import QtQuick; Timer { interval: 350; repeat: false }', root);
                retryTimer.triggered.connect(() => {
                    retryTimer.destroy();
                    root.apiRequest(method, path, payload, onOk, onErr, true);
                });
                retryTimer.start();
                return;
            }
            let parsed = null;
            try {
                if (xhr.responseText && xhr.responseText.trim().length > 0) {
                    parsed = JSON.parse(xhr.responseText);
                }
            } catch (e) {
                parsed = null;
            }
            if (xhr.status >= 200 && xhr.status < 300) {
                if (onOk) onOk(parsed || { ok: true });
            } else {
                const errMsg = (parsed && parsed.error) ? parsed.error : ("HTTP " + xhr.status);
                if (onErr) onErr(errMsg);
            }
        };
        if (payload !== undefined && payload !== null && method !== "GET") {
            xhr.send(JSON.stringify(payload));
        } else {
            xhr.send();
        }
    }

    // ---- Mission Control Actions ----
    function resolveApproval(approvalId, decision, createRuleScope) {
        const body = {
            approvalId: approvalId,
            decision: decision
        };
        if (createRuleScope) body.createRuleScope = createRuleScope;
        apiRequest("POST", "/api/approvals/resolve", body, null, null);
    }

    function resolveQuestion(questionId, answers, skipped, passthroughToIde) {
        apiRequest("POST", "/api/questions/resolve", {
            questionId: questionId,
            answers: answers || [],
            skipped: !!skipped,
            passthroughToIde: !!passthroughToIde
        }, null, null);
    }

    function selectWorkspace(path) {
        const clean = String(path || "").replace(/\/+$/, "");
        if (!clean) return;
        root.activeWorkspacePath = clean;
        root.selectedSessionId = "";
        root.isNewAgentChat = false;
        root.agentError = "";
    }

    function addWorkspace(rawPath) {
        const clean = String(rawPath || "").trim().replace(/\/+$/, "");
        if (!clean || isInternalSandboxPath(clean)) return;
        const next = root.customWorkspaces.slice();
        let exists = false;
        for (let i = 0; i < next.length; i++) {
            if (String(next[i]).toLowerCase() === clean.toLowerCase()) {
                exists = true;
                break;
            }
        }
        if (!exists) {
            next.unshift(clean);
            root.customWorkspaces = next;
        }
        selectWorkspace(clean);
    }

    function startNewAgentChat() {
        root.isNewAgentChat = true;
        root.selectedSessionId = "";
        root.agentError = "";
    }

    function selectAgentSession(conversationId) {
        if (!conversationId) return;
        root.isNewAgentChat = false;
        root.selectedSessionId = conversationId;
        root.agentError = "";
    }

    function closeAgentSessionTab(conversationId) {
        if (!conversationId) return;
        const copy = Object.assign({}, root.hiddenSessionIds);
        copy[conversationId] = true;
        root.hiddenSessionIds = copy;
        root._saveHiddenSessionIds();
        if (root.selectedSessionId === conversationId || (root.selectedSession && root.selectedSession.conversationId === conversationId)) {
            root.selectedSessionId = "";
            if (root.workspaceSessions.length === 0) {
                root.isNewAgentChat = true;
            }
        }
    }

    function _parseAgyModelLabel(raw) {
        const s = String(raw || "").trim();
        if (!s) return { id: "", effort: "" };
        const low = s.toLowerCase();
        const effMatch = low.match(/\((low|medium|high|xhigh|max)\)$/);
        const effort = effMatch ? effMatch[1] : "";
        let baseId = "";
        if (low.indexOf("orchestrator") !== -1) baseId = "gemini-pro-orchestrator";
        else if (low.indexOf("neon") !== -1) baseId = "gemini-4-neon";
        else if (low.indexOf("carbon") !== -1) baseId = "gemini-4-carbon";
        else if (low.indexOf("helium") !== -1) baseId = "gemini-helium";
        else if (low.indexOf("hydrogen") !== -1) baseId = "gemini-4-hydrogen";
        else if (low.indexOf("opus") !== -1) baseId = "claude-opus-5-5";
        else if (low.indexOf("sonnet") !== -1) baseId = "claude-sonnet-5-5";
        return { id: baseId, effort: effort };
    }

    function _labelToRoleSlug(raw) {
        const parsed = _parseAgyModelLabel(raw);
        if (!parsed.id) return "";
        return parsed.effort ? (parsed.id + "-" + parsed.effort) : parsed.id;
    }

    function applyAgyCliSettingsIfNeeded() {
        const models = root.agyModels;
        if (models.length === 0) return;

        if (!root._agyCliSettingsLoaded && root._agyCliSettingsCache) {
            const cfg = root._agyCliSettingsCache;
            root._agyCliSettingsLoaded = true;

            if (!root.selectedModelId && cfg.model) {
                const parsed = _parseAgyModelLabel(cfg.model);
                if (parsed.id) {
                    root.selectedModelId = parsed.id;
                    if (parsed.effort) root.selectedEffort = parsed.effort;
                }
            }

            if (cfg.orchestrator && typeof cfg.orchestrator === "object") {
                if (!root.selectedPlanner && cfg.orchestrator.planner) {
                    root.selectedPlanner = _labelToRoleSlug(cfg.orchestrator.planner);
                }
                if (!root.selectedExecutor && cfg.orchestrator.executor) {
                    root.selectedExecutor = _labelToRoleSlug(cfg.orchestrator.executor);
                }
            }

            if (!root._permSyncedFromDaemon && cfg.agentMode) {
                const mode = String(cfg.agentMode).trim().toLowerCase();
                if (mode === "accept-edits" || mode === "auto" || mode === "plan" || mode === "default") {
                    root.selectedPermission = mode;
                    root._permSyncedFromDaemon = true;
                }
            }
        }

        // Always keep selectedModelId pointing at a real AGY model (never blank / fake "Auto")
        if (!root.selectedModelId) {
            root.selectModel(String(models[0].id || ""));
        } else {
            const m = activeModelObject();
            if (m) {
                const effs = asList(m.supportedEfforts);
                if (effs.length > 0 && effs.indexOf(root.selectedEffort) === -1) {
                    root.selectedEffort = root.effortForModel(m);
                }
                if (m.orchestrator) {
                    const prefs = root.savedModelEfforts || {};
                    if (!root.selectedPlanner) {
                        const sp = prefs["_orch_planner"] ? String(prefs["_orch_planner"]) : "";
                        const cp = m.orchestrator.cliPlanner ? _labelToRoleSlug(m.orchestrator.cliPlanner) : "";
                        root.selectedPlanner = sp || cp || String(m.orchestrator.defaultPlanner || "");
                    }
                    if (!root.selectedExecutor) {
                        const se = prefs["_orch_executor"] ? String(prefs["_orch_executor"]) : "";
                        const ce = m.orchestrator.cliExecutor ? _labelToRoleSlug(m.orchestrator.cliExecutor) : "";
                        root.selectedExecutor = se || ce || String(m.orchestrator.defaultExecutor || "");
                    }
                }
            }
        }
    }

    function isOrchestratorModel(modelId) {
        const id = String(modelId || "").trim().toLowerCase();
        return id === "gemini-pro-orchestrator"
            || id === "gemini-pro-orchestrator-neon"
            || id === "gemini-pro-orchestrator-argon"
            || id === "orchestrator";
    }

    function activeModelObject() {
        const list = root.agyModels;
        for (let i = 0; i < list.length; i++) {
            if (list[i] && list[i].id === root.selectedModelId) return list[i];
        }
        return null;
    }

    function _saveEffortPrefs() {
        try {
            Quickshell.execDetached([
                "sh", "-c",
                "mkdir -p \"$HOME/.cache\" && printf '%s' \"$1\" > \"$HOME/.cache/nova-agy-model-efforts.json.tmp.$$\" && mv \"$HOME/.cache/nova-agy-model-efforts.json.tmp.$$\" \"$HOME/.cache/nova-agy-model-efforts.json\"",
                "_", JSON.stringify(root.savedModelEfforts || {})
            ]);
        } catch (e) {}
    }

    function effortForModel(m) {
        if (!m) return "";
        const effs = asList(m.supportedEfforts);
        if (effs.length === 0) return "";
        const prefs = root.savedModelEfforts || {};
        const saved = String(prefs[String(m.id || "")] || "");
        if (saved && effs.indexOf(saved) !== -1) return saved;
        if (m.defaultEffort && effs.indexOf(String(m.defaultEffort)) !== -1) return String(m.defaultEffort);
        return String(effs[0]);
    }

    function savedRoleEffort(roleObj) {
        if (!roleObj) return "";
        const effs = asList(roleObj.supportedEfforts);
        if (effs.length === 0) return "";
        const prefs = root.savedModelEfforts || {};
        const saved = String(prefs["_orch_role_eff:" + String(roleObj.id || "")] || "");
        if (saved && effs.indexOf(saved) !== -1) return saved;
        if (roleObj.defaultEffort && effs.indexOf(String(roleObj.defaultEffort)) !== -1) return String(roleObj.defaultEffort);
        return String(effs[0]);
    }

    function selectModel(modelId) {
        const clean = String(modelId || "").trim();
        if (!clean) return;
        root.selectedModelId = clean;
        const m = activeModelObject();
        if (!m) return;
        const effs = asList(m.supportedEfforts);
        root.selectedEffort = effs.length > 0 ? root.effortForModel(m) : "";
        if (m.orchestrator) {
            const prefs = root.savedModelEfforts || {};
            if (!root.selectedPlanner) {
                const sp = prefs["_orch_planner"] ? String(prefs["_orch_planner"]) : "";
                const cp = m.orchestrator.cliPlanner ? _labelToRoleSlug(m.orchestrator.cliPlanner) : "";
                root.selectedPlanner = sp || cp || String(m.orchestrator.defaultPlanner || "");
            }
            if (!root.selectedExecutor) {
                const se = prefs["_orch_executor"] ? String(prefs["_orch_executor"]) : "";
                const ce = m.orchestrator.cliExecutor ? _labelToRoleSlug(m.orchestrator.cliExecutor) : "";
                root.selectedExecutor = se || ce || String(m.orchestrator.defaultExecutor || "");
            }
        }
    }

    function setEffort(eff) {
        const clean = String(eff || "").trim();
        root.selectedEffort = clean;
        if (root.selectedModelId && !isOrchestratorModel(root.selectedModelId) && clean) {
            const next = Object.assign({}, root.savedModelEfforts || {});
            next[root.selectedModelId] = clean;
            root.savedModelEfforts = next;
            root._saveEffortPrefs();
        }
    }

    function setOrchestratorRole(role, slug) {
        const clean = String(slug || "").trim();
        if (role === "planner") root.selectedPlanner = clean;
        else if (role === "executor") root.selectedExecutor = clean;
        else return;
        const next = Object.assign({}, root.savedModelEfforts || {});
        next[role === "planner" ? "_orch_planner" : "_orch_executor"] = clean;
        const m = clean.match(/^(.+)-(low|medium|high|xhigh|max)$/i);
        if (m && m[1] && m[2]) {
            next["_orch_role_eff:" + m[1]] = m[2].toLowerCase();
        }
        root.savedModelEfforts = next;
        root._saveEffortPrefs();
    }

    function toggleSandbox() {
        root.sandboxEnabled = !root.sandboxEnabled;
        return root.sandboxEnabled;
    }

    function setCustomAgent(name) {
        root.selectedCustomAgent = String(name || "").trim();
    }

    function addExtraDir(path) {
        const clean = String(path || "").trim().replace(/\/+$/, "");
        if (!clean) return false;
        const cur = asList(root.extraDirs);
        for (let i = 0; i < cur.length; i++) {
            if (String(cur[i]).toLowerCase() === clean.toLowerCase()) return false;
        }
        const next = [];
        for (let i = 0; i < cur.length; i++) next.push(cur[i]);
        next.push(clean);
        root.extraDirs = next;
        return true;
    }

    function removeExtraDir(path) {
        const clean = String(path || "").trim().replace(/\/+$/, "").toLowerCase();
        const cur = asList(root.extraDirs);
        const next = [];
        for (let i = 0; i < cur.length; i++) {
            if (String(cur[i]).toLowerCase() !== clean) next.push(cur[i]);
        }
        root.extraDirs = next;
    }

    function _applyPermission(nextPerm) {
        const clean = String(nextPerm || "auto");
        root.selectedPermission = clean;
        if (root.selectedSession && root.selectedSession.conversationId) {
            apiRequest("POST", "/api/session/permission", {
                conversationId: root.selectedSession.conversationId,
                permissionPreset: clean
            }, null, null);
        }
        if (root.settings && typeof root.settings === "object" && Object.keys(root.settings).length > 0) {
            try {
                const copy = JSON.parse(JSON.stringify(root.settings));
                if (!copy.agentConfigs) copy.agentConfigs = {};
                if (!copy.agentConfigs.agy) copy.agentConfigs.agy = {};
                copy.agentConfigs.agy.defaultPermission = clean;
                copy.agentConfigs.agy.lastUsedPermission = clean;
                apiRequest("POST", "/api/settings", copy, null, null);
            } catch (e) {}
        }
    }

    function cyclePermission() {
        const perms = root.agyPermissions;
        if (!perms || perms.length === 0) return;
        let idx = 0;
        for (let i = 0; i < perms.length; i++) {
            if (perms[i] && perms[i].id === root.selectedPermission) {
                idx = i;
                break;
            }
        }
        _applyPermission(perms[(idx + 1) % perms.length].id);
    }

    function pushPromptHistory(text) {
        const clean = String(text || "").trim();
        if (!clean || clean === "/compact") return;
        const cur = asList(root.promptHistory);
        if (cur.length > 0 && String(cur[cur.length - 1]) === clean) return;
        const next = [];
        const start = Math.max(0, cur.length - 49);
        for (let i = start; i < cur.length; i++) next.push(String(cur[i]));
        next.push(clean);
        root.promptHistory = next;
    }

    function sendAgentPrompt(promptText, opts) {
        const clean = (promptText || "").trim();
        if (!clean) return;
        root.pushPromptHistory(clean);
        const ws = root.effectiveWorkspacePath || root._defaultHome();
        const targetConvId = (!root.isNewAgentChat && root.selectedSession)
            ? root.selectedSession.conversationId
            : "";

        const body = {
            workspacePath: ws,
            prompt: clean,
            agentProvider: "agy",
            permissionPreset: root.selectedPermission || "auto"
        };
        if (targetConvId) body.conversationId = targetConvId;
        if (root.selectedModelId) body.model = root.selectedModelId;
        if (root.selectedEffort) body.effort = root.selectedEffort;
        if (root.sandboxEnabled) body.sandboxEnabled = true;
        if (root.selectedCustomAgent) body.customAgent = root.selectedCustomAgent;
        if (isOrchestratorModel(root.selectedModelId)) {
            if (root.selectedPlanner) body.orchestratorPlanner = root.selectedPlanner;
            if (root.selectedExecutor) body.orchestratorExecutor = root.selectedExecutor;
        }
        const mergedDirs = [];
        const baseDirs = asList(root.extraDirs);
        for (let i = 0; i < baseDirs.length; i++) mergedDirs.push(String(baseDirs[i]));
        if (opts && typeof opts === "object") {
            const optDirs = asList(opts.extraDirs);
            for (let i = 0; i < optDirs.length; i++) {
                const d = String(optDirs[i]);
                if (mergedDirs.indexOf(d) === -1) mergedDirs.push(d);
            }
            const optImgs = asList(opts.images);
            if (optImgs.length > 0) body.images = optImgs;
            if (opts.useWorktree !== undefined) body.useWorktree = !!opts.useWorktree;
        }
        if (mergedDirs.length > 0) body.extraDirs = mergedDirs;

        root.agentError = "";
        apiRequest("POST", "/api/session/send", body, res => {
            if (res && res.conversationId) {
                root.isNewAgentChat = false;
                root.selectedSessionId = String(res.conversationId);
            }
        }, err => {
            root.agentError = err || "Failed to send prompt";
        });
    }

    function compactSession() {
        sendAgentPrompt("/compact");
    }

    // ---- Extended AGY CLI & Session Tool Wrappers ----
    function searchWorkspaceFiles(query, onDone) {
        const ws = encodeURIComponent(root.effectiveWorkspacePath || root._defaultHome());
        const q = encodeURIComponent(String(query || ""));
        apiRequest("GET", "/api/workspace/files?workspacePath=" + ws + "&q=" + q + "&limit=24", null,
            res => { if (onDone) onDone(res); },
            err => { if (onDone) onDone({ ok: false, error: err, files: [] }); });
    }

    function pasteClipboardImage(onDone) {
        apiRequest("POST", "/api/context/clipboard-image", {},
            res => { if (onDone) onDone(res); },
            err => { if (onDone) onDone({ ok: false, error: err }); });
    }

    function execWorkspaceCommand(command, onDone) {
        apiRequest("POST", "/api/workspace/exec", {
            workspacePath: root.effectiveWorkspacePath || root._defaultHome(),
            command: String(command || "")
        },
            res => { if (onDone) onDone(res); },
            err => { if (onDone) onDone({ ok: false, error: err }); });
    }

    function askBtw(question, onDone) {
        const convId = (!root.isNewAgentChat && root.selectedSession && String(root.selectedSession.conversationId || "").indexOf("pending-") !== 0)
            ? String(root.selectedSession.conversationId || "")
            : "";
        const body = {
            question: String(question || ""),
            workspacePath: root.effectiveWorkspacePath || root._defaultHome()
        };
        if (convId) body.conversationId = convId;
        apiRequest("POST", "/api/agy/btw", body,
            res => { if (onDone) onDone(res); },
            err => { if (onDone) onDone({ ok: false, error: err }); });
    }

    function revertSessionDiff(conversationId, filePath, onDone) {
        apiRequest("POST", "/api/session/revert-diff", {
            conversationId: String(conversationId || ""),
            filePath: String(filePath || "")
        },
            res => { if (onDone) onDone(res); },
            err => { if (onDone) onDone({ ok: false, error: err }); });
    }

    function previewSessionRewind(conversationId, turnIndex, onDone) {
        apiRequest("POST", "/api/session/rewind/preview", {
            conversationId: String(conversationId || ""),
            turnIndex: Number(turnIndex)
        },
            res => { if (onDone) onDone(res); },
            err => { if (onDone) onDone({ ok: false, error: err }); });
    }

    function rewindSession(conversationId, turnIndex, revertCode, onDone) {
        apiRequest("POST", "/api/session/rewind", {
            conversationId: String(conversationId || ""),
            turnIndex: Number(turnIndex),
            revertCode: !!revertCode
        },
            res => { if (onDone) onDone(res); },
            err => { if (onDone) onDone({ ok: false, error: err }); });
    }

    function mutateQueue(conversationId, action, index, prompt, onDone) {
        const body = {
            conversationId: String(conversationId || ""),
            action: String(action || "delete"),
            index: Number(index)
        };
        if (prompt !== undefined && prompt !== null) body.prompt = String(prompt);
        apiRequest("POST", "/api/session/queue", body,
            res => { if (onDone) onDone(res); },
            err => { if (onDone) onDone({ ok: false, error: err }); });
    }

    function updateSessionMeta(sessionId, customTitle, pinned, onDone) {
        const body = { sessionId: String(sessionId || "") };
        if (customTitle !== undefined && customTitle !== null) body.customTitle = String(customTitle);
        if (pinned !== undefined && pinned !== null) body.pinned = !!pinned;
        apiRequest("POST", "/api/agent/sessions/meta", body,
            res => { if (onDone) onDone(res); },
            err => { if (onDone) onDone({ ok: false, error: err }); });
    }

    function readArtifact(conversationId, filePath, onDone) {
        const body = { filePath: String(filePath || "") };
        if (conversationId) body.conversationId = String(conversationId);
        apiRequest("POST", "/api/workspace/read-artifact", body,
            res => { if (onDone) onDone(res); },
            err => { if (onDone) onDone({ ok: false, error: err }); });
    }

    function openInEditor(filePath, line, onDone) {
        const body = {
            filePath: String(filePath || ""),
            workspacePath: root.effectiveWorkspacePath || root._defaultHome()
        };
        if (line && Number(line) > 0) body.line = Number(line);
        apiRequest("POST", "/api/workspace/open-editor", body,
            res => { if (onDone) onDone(res); },
            err => { if (onDone) onDone({ ok: false, error: err }); });
    }

    function fetchAgyAdmin(onDone) {
        const ws = encodeURIComponent(root.effectiveWorkspacePath || root._defaultHome());
        apiRequest("GET", "/api/agy/admin?workspacePath=" + ws, null,
            res => { if (onDone) onDone(res); },
            err => { if (onDone) onDone({ ok: false, error: err }); });
    }

    function manageAgyMcp(payload, onDone) {
        apiRequest("POST", "/api/agy/mcp/manage", payload,
            res => { if (onDone) onDone(res); },
            err => { if (onDone) onDone({ ok: false, error: err }); });
    }

    function toggleAgyPlugin(name, enable, onDone) {
        apiRequest("POST", "/api/agy/plugin/toggle", {
            name: String(name || ""),
            enable: !!enable,
            workspacePath: root.effectiveWorkspacePath || root._defaultHome()
        },
            res => { if (onDone) onDone(res); },
            err => { if (onDone) onDone({ ok: false, error: err }); });
    }

    function toggleAgyHookGroup(name, enabled, onDone) {
        apiRequest("POST", "/api/agy/hooks/toggle", {
            name: String(name || ""),
            enabled: !!enabled
        },
            res => { if (onDone) onDone(res); },
            err => { if (onDone) onDone({ ok: false, error: err }); });
    }

    function updateAgyCliSettings(payload, onDone) {
        apiRequest("POST", "/api/agy/cli-settings", payload,
            res => { if (onDone) onDone(res); },
            err => { if (onDone) onDone({ ok: false, error: err }); });
    }

    function controlAgyRemote(action, name, sessionScoped, onDone) {
        const body = { action: String(action || "stop") };
        if (name) body.name = String(name);
        if (sessionScoped !== undefined) body.sessionScoped = !!sessionScoped;
        apiRequest("POST", "/api/agy/remote-control", body,
            res => { if (onDone) onDone(res); },
            err => { if (onDone) onDone({ ok: false, error: err }); });
    }

    function refreshPastAgySessions() {
        root.pastSessionsLoading = true;
        apiRequest("GET", "/api/agent/sessions?provider=agy", null, res => {
            root.pastSessionsLoading = false;
            if (res && Array.isArray(res.sessions)) {
                root.pastAgySessions = res.sessions;
            }
        }, err => {
            root.pastSessionsLoading = false;
            root.agentError = err || "Failed to load past sessions";
        });
    }

    function _saveUsageCache(usageObj) {
        if (!usageObj) return;
        try {
            Quickshell.execDetached([
                "sh", "-c",
                "mkdir -p \"$HOME/.cache\" && printf '%s' \"$1\" > \"$HOME/.cache/nova-agy-usage.json.tmp.$$\" && mv \"$HOME/.cache/nova-agy-usage.json.tmp.$$\" \"$HOME/.cache/nova-agy-usage.json\"",
                "_", JSON.stringify(usageObj)
            ]);
        } catch (e) {}
    }

    function refreshAgyAccount() {
        if (agyAccountLoader.running) return;
        agyAccountLoader.collected = "";
        agyAccountLoader.running = true;
    }

    function logoutAgyAccount(cb) {
        if (root.agyAuthBusy || agyLogoutProc.running) return;
        root.agyAuthBusy = true;
        root.agyAuthLoggingIn = false;
        root.agyAuthError = "";
        root.agyAuthStatus = "Signing out…";
        root.agyAuthUrl = "";
        root._logoutCallback = cb || null;
        agyLogoutProc.collected = "";
        agyLogoutProc.running = true;
    }

    function startAgyLogin(cb) {
        if (root.agyAuthBusy || agyLoginProc.running) return;
        root._loginAttemptId += 1;
        agyLoginProc.attemptId = root._loginAttemptId;
        root.agyAuthBusy = true;
        root.agyAuthLoggingIn = true;
        root._loginCancelled = false;
        root.agyAuthError = "";
        root.agyAuthUrl = "";
        root.agyAuthStatus = "Finish sign-in in your browser…";
        root._loginCallback = cb || null;
        agyLoginProc.collected = "";
        agyLoginProc.running = true;
        if (IslandState.open) {
            root._reopenAfterLogin = true;
            IslandState.close();
        }
    }

    function cancelAgyLogin(cb) {
        root._loginAttemptId += 1;
        root._loginCancelled = true;
        root._reopenAfterLogin = false;
        const oldCb = root._loginCallback;
        root._loginCallback = null;
        root.agyAuthBusy = false;
        root.agyAuthLoggingIn = false;
        root.agyAuthUrl = "";
        root.agyAuthError = "";
        root.agyAuthStatus = "";
        if (agyLoginProc.running) agyLoginProc.running = false;
        if (oldCb) oldCb({ ok: false, cancelled: true });
        if (cb) cb({ ok: true });
    }

    function refreshAgyUsage(force) {
        root.refreshAgyAccount();
        if (root.agyUsageLoading && !force) return;
        if (!force && root.agyUsage && root._lastUsageFetchMs > 0 && (Date.now() - root._lastUsageFetchMs) < 25000) return;
        root.agyUsageLoading = true;
        root.agyUsageError = "";
        apiRequest("POST", "/api/agent-usage/refresh", { provider: "agy", force: !!force }, res => {
            root.agyUsageLoading = false;
            if (res && res.usage) {
                root.agyUsage = res.usage;
                root._lastUsageFetchMs = Date.now();
                root._saveUsageCache(res.usage);
            } else {
                root.agyUsageError = (res && res.error) ? String(res.error) : "Could not load quota";
            }
        }, err => {
            root.agyUsageLoading = false;
            root.agyUsageError = String(err || "Usage request failed");
        });
    }

    function openPastAgySession(sessionId, workspacePath, title) {
        if (!sessionId) return;
        const body = {
            provider: "agy",
            sessionId: sessionId,
            workspacePath: workspacePath || root.effectiveWorkspacePath || root._defaultHome(),
            title: title || null
        };
        apiRequest("POST", "/api/agent/sessions/open", body, res => {
            const copy = Object.assign({}, root.hiddenSessionIds);
            delete copy[sessionId];
            if (res && res.session && res.session.conversationId) {
                delete copy[res.session.conversationId];
                root.activeWorkspacePath = res.session.workspacePath || body.workspacePath;
                root.isNewAgentChat = false;
                root.selectedSessionId = String(res.session.conversationId);
            }
            root.hiddenSessionIds = copy;
            root._saveHiddenSessionIds();
            root.agentError = "";
        }, err => {
            root.agentError = err || "Could not open past session";
        });
    }

    function forkPastAgySession(sessionId, workspacePath) {
        if (!sessionId) return;
        const body = {
            provider: "agy",
            sessionId: sessionId,
            workspacePath: workspacePath || root.effectiveWorkspacePath || root._defaultHome()
        };
        apiRequest("POST", "/api/agent/sessions/fork", body, res => {
            const copy = Object.assign({}, root.hiddenSessionIds);
            if (res && res.session && res.session.conversationId) {
                delete copy[res.session.conversationId];
                root.activeWorkspacePath = res.session.workspacePath || body.workspacePath;
                root.isNewAgentChat = false;
                root.selectedSessionId = String(res.session.conversationId);
            }
            root.hiddenSessionIds = copy;
            root._saveHiddenSessionIds();
            root.agentError = "";
            refreshPastAgySessions();
        }, err => {
            root.agentError = err || "Could not fork session";
        });
    }

    function deletePastAgySession(sessionId) {
        if (!sessionId) return;
        apiRequest("POST", "/api/agent/sessions/delete", {
            provider: "agy",
            sessionIds: [sessionId]
        }, () => {
            refreshPastAgySessions();
        }, err => {
            root.agentError = err || "Could not delete session";
        });
    }

    function stopSession(conversationId) {
        if (!conversationId) return;
        apiRequest("POST", "/api/session/stop", { conversationId: conversationId }, null, null);
    }

    function focusSession(conversationId) {
        if (!conversationId) return;
        apiRequest("POST", "/api/workspace/focus", { conversationId: conversationId }, null, null);
    }

    // ---- Chat Actions ----
    function refreshChatThreads() {
        apiRequest("GET", "/api/chat/threads", null, res => {
            if (res && Array.isArray(res.threads)) {
                root.chatThreads = res.threads;
                if (!root.activeThreadId && res.threads.length > 0) {
                    const hidden = root.hiddenChatTabIds || ({});
                    for (let i = 0; i < res.threads.length; i++) {
                        const th = res.threads[i];
                        if (th && !hidden[th.id]) {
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
        apiRequest("POST", "/api/chat/threads", { threads: root.chatThreads }, null, null);
    }

    function createLiveThread(title, modeId) {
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
            model: root.voiceLiveModelName,
            effort: null,
            personaId: String(modeId || "live"),
            cliConversationId: null,
            cliProvider: null,
            messages: []
        };
        root.chatThreads = [t].concat(root.chatThreads);
        root.activeThreadId = tid;
        root.chatError = "";
        saveChatThreads();
        return tid;
    }

    function appendLiveTurnMessage(role, text) {
        const clean = String(text || "").trim();
        if (!clean) return;
        const tid = root.voiceLiveThreadId && root.voiceLiveThreadId.length > 0
            ? root.voiceLiveThreadId
            : root.ensureChatThread();
        const msg = {
            id: "livemsg-" + Date.now() + "-" + Math.floor(Math.random() * 1000),
            role: role,
            content: clean,
            reasoning: null,
            transcript: null,
            attachments: [],
            provider: "gemini",
            model: role === "assistant" ? root.voiceLiveModelName : null,
            createdAt: new Date().toISOString(),
            error: null
        };
        root.appendMessageToThread(tid, msg, null);
        root.saveChatThreads();
    }

    function flushLiveTurnBuffers() {
        let changed = false;
        if (root.voiceLiveUserLine.trim().length > 0) {
            root.appendLiveTurnMessage("user", root.voiceLiveUserLine.trim());
            root.voiceLiveUserLine = "";
            changed = true;
        }
        if (root.voiceLiveModelLine.trim().length > 0) {
            root.appendLiveTurnMessage("assistant", root.voiceLiveModelLine.trim());
            root.voiceLiveModelLine = "";
            changed = true;
        }
        return changed;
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
        const next = [t].concat(root.chatThreads);
        root.chatThreads = next;
        root.activeThreadId = tid;
        root.chatError = "";
        saveChatThreads();
        return tid;
    }

    function selectThread(id) {
        if (root.hiddenChatTabIds && root.hiddenChatTabIds[id]) {
            const copy = Object.assign({}, root.hiddenChatTabIds);
            delete copy[id];
            root.hiddenChatTabIds = copy;
            root._saveHiddenChatTabIds();
        }
        root.activeThreadId = id;
        root.chatError = "";
        for (let i = 0; i < chatThreads.length; i++) {
            if (chatThreads[i] && chatThreads[i].id === id && chatThreads[i].personaId) {
                root.chatPersonaId = chatThreads[i].personaId;
                break;
            }
        }
    }

    // Closes a tab from the top bar while keeping the chat safely in Chat History.
    function closeChatTab(id) {
        if (!id || id === "draft-thread") return;
        const copy = Object.assign({}, root.hiddenChatTabIds || ({}));
        copy[id] = true;
        root.hiddenChatTabIds = copy;
        root._saveHiddenChatTabIds();
        if (root.activeThreadId === id) {
            let nextId = "";
            for (let i = 0; i < chatThreads.length; i++) {
                const th = chatThreads[i];
                if (th && !copy[th.id]) {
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
        if (root.hiddenChatTabIds && root.hiddenChatTabIds[id]) {
            const copy = Object.assign({}, root.hiddenChatTabIds);
            delete copy[id];
            root.hiddenChatTabIds = copy;
            root._saveHiddenChatTabIds();
        }
        if (root.activeThreadId === id) {
            const hidden = root.hiddenChatTabIds || ({});
            let nextId = "";
            for (let i = 0; i < next.length; i++) {
                if (next[i] && !hidden[next[i].id]) {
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
        if (found) {
            root.chatThreads = next;
        }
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
        const userMsg = {
            id: "msg-" + Date.now() + "-" + Math.floor(Math.random() * 1000),
            role: "user",
            content: clean,
            reasoning: null,
            attachments: [],
            provider: root.chatProvider,
            model: null,
            createdAt: new Date().toISOString(),
            error: null
        };

        root.chatError = "";
        root.chatStreaming = true;
        root.chatStreamBuffer = "";
        root.chatStreamReasoning = "";
        appendMessageToThread(tid, userMsg, null);
        saveChatThreads();

        // Never forward a mismatched provider's model or a Live-only audio model to text chat.
        const sameProvider = !targetThread.provider || targetThread.provider === root.chatProvider;
        const isLiveModel = /^(gemini-4-live|gemini-live-)/.test(String(targetThread.model || ""));
        const sendModel = (sameProvider && !isLiveModel) ? (targetThread.model || null) : null;
        const sendEffort = sameProvider ? (targetThread.effort || null) : null;

        apiRequest("POST", "/api/chat/send", {
            threadId: tid,
            provider: root.chatProvider,
            model: sendModel,
            effort: sendEffort,
            personaId: root.chatPersonaId,
            cliConversationId: targetThread.cliConversationId || null,
            cliProvider: targetThread.cliProvider || null,
            messages: priorMessages,
            prompt: clean,
            attachments: []
        }, res => {
            if (res && res.runId) root.chatRunId = res.runId;
        }, err => {
            root.chatStreaming = false;
            root.chatError = err || "Failed to send chat prompt";
        });
    }

    function stopChat() {
        if (!root.chatRunId) {
            root.chatStreaming = false;
            return;
        }
        apiRequest("POST", "/api/chat/stop", { runId: root.chatRunId }, () => {
            root.chatStreaming = false;
            root.chatRunId = "";
        }, null);
    }

    // ---- Jarvis Voice & Toggle Mode Actions ----
    function applyVoiceStatus(s) {
        if (!s || typeof s !== "object") return;
        const nextState = String(s.state || "idle");
        root.voiceState = nextState;
        if (s.activeModeId) {
            root.voiceActiveModeId = String(s.activeModeId);
            if (root.voiceUiMode !== "general") {
                root.voiceUiMode = String(s.activeModeId);
            }
        }
        root.voiceAutoSpeak = !!s.autoSpeak;
        if (nextState === "recording") {
            root.voiceRecordingElapsed = Number(s.recordingElapsedSecs || 0);
        } else {
            root.voiceRecordingElapsed = 0;
            if (nextState !== "live_talk" && nextState !== "live_translate") {
                root.voiceLiveLevel = 0.0;
                root.voiceLiveBands = [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0];
            }
        }
        if (s.lastNotePath) root.voiceLastNotePath = String(s.lastNotePath);
        root.voiceLastError = s.lastError ? String(s.lastError) : "";
    }

    function refreshVoiceStatus() {
        apiRequest("GET", "/api/chat/voice/status", null, res => {
            if (res && res.status) root.applyVoiceStatus(res.status);
        }, null);
    }

    function refreshVoiceModes() {
        apiRequest("GET", "/api/chat/voice/modes", null, res => {
            if (res && Array.isArray(res.modes)) root.voiceModes = res.modes;
        }, null);
    }

    function refreshChatSecretsStatus() {
        apiRequest("GET", "/api/chat/secrets/status", null, res => {
            const cfg = res && res.status && res.status.configured ? res.status.configured : null;
            root.voiceGeminiConfigured = !!(cfg && cfg.gemini);
        }, null);
    }

    function ensureChatThread() {
        let tid = root.activeThreadId;
        for (let i = 0; i < chatThreads.length; i++) {
            if (chatThreads[i] && chatThreads[i].id === tid) return tid;
        }
        return createNewThread();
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

    function setVoiceMode(modeId) {
        const id = String(modeId || "general");
        root.chatError = "";
        root.voiceUiMode = id;
        root.chatPersonaId = id;
        if (id === "general") return;
        apiRequest("POST", "/api/chat/voice/mode", { modeId: id }, res => {
            if (res && res.status) root.applyVoiceStatus(res.status);
        }, err => {
            root.chatError = err || "Failed to switch mode";
        });
    }

    function toggleTranslateTarget() {
        root.voiceTranslateTarget = (root.voiceTranslateTarget === "th") ? "en" : "th";
    }

    function toggleVoiceAutoSpeak() {
        apiRequest("POST", "/api/chat/voice/auto-speak", { enabled: !root.voiceAutoSpeak }, res => {
            if (res && res.status) root.applyVoiceStatus(res.status);
        }, null);
    }

    function toggleVoiceAction() {
        root.chatError = "";
        if (root.voiceState === "recording" || root.voiceState === "live_talk" || root.voiceState === "live_translate" || root.voiceState === "speaking") {
            stopVoiceActive();
            return;
        }
        if (root.voiceUiMode === "quiz") {
            startVoiceLive("quiz", "", null);
            return;
        }
        if (root.voiceUiMode === "translate") {
            startVoiceLive("translate", "", root.voiceTranslateTarget);
            return;
        }
        const recMode = (root.voiceUiMode === "general") ? root.voiceActiveModeId : root.voiceUiMode;
        apiRequest("POST", "/api/chat/voice/toggle", { modeId: recMode }, res => {
            if (res && res.status) root.applyVoiceStatus(res.status);
        }, err => {
            root.chatError = err || "Could not start recording";
        });
    }

    // Simple speech-to-text toggle: records mic (auto-unmute/re-mute in daemon), drops text into input.
    function toggleVoiceDictation() {
        root.chatError = "";
        if (root.voiceState === "recording") {
            apiRequest("POST", "/api/chat/voice/stop", { dispatchCommand: false }, res => {
                if (res && res.status) root.applyVoiceStatus(res.status);
            }, err => {
                root.chatError = err || "Failed to stop recording";
            });
            return;
        }
        apiRequest("POST", "/api/chat/voice/start", { modeId: "ptt", dispatchCommand: false }, res => {
            if (res && res.status) root.applyVoiceStatus(res.status);
        }, err => {
            root.chatError = err || "Could not start voice recording";
        });
    }

    function toggleVoicePtt() {
        root.chatError = "";
        if (root.voiceState === "recording") {
            apiRequest("POST", "/api/chat/voice/stop", { dispatchCommand: true }, res => {
                if (res && res.status) root.applyVoiceStatus(res.status);
            }, err => {
                root.chatError = err || "Failed to stop PTT";
            });
            return;
        }
        apiRequest("POST", "/api/chat/voice/start", { modeId: "ptt", dispatchCommand: true }, res => {
            if (res && res.status) root.applyVoiceStatus(res.status);
        }, err => {
            root.chatError = err || "Could not start Push-to-Talk";
        });
    }

    function startVoiceLive(modeId, topic, targetLang) {
        root.chatError = "";
        const payload = { modeId: modeId || "quiz" };
        if (topic && String(topic).trim().length > 0) payload.topic = String(topic).trim();
        if (targetLang && String(targetLang).trim().length > 0) payload.targetLanguageCode = String(targetLang).trim();
        apiRequest("POST", "/api/chat/live/start", payload, res => {
            if (res && res.status) root.applyVoiceStatus(res.status);
        }, err => {
            root.chatError = err || "Could not start live voice session";
        });
    }

    function stopVoiceActive() {
        if (root.voiceState === "recording") {
            apiRequest("POST", "/api/chat/voice/stop", {}, res => {
                if (res && res.status) root.applyVoiceStatus(res.status);
            }, err => {
                root.chatError = err || "Failed to stop recording";
            });
        } else if (root.voiceState === "live_talk" || root.voiceState === "live_translate") {
            apiRequest("POST", "/api/chat/live/stop", {}, () => {
                root.refreshVoiceStatus();
            }, null);
        } else if (root.voiceState === "speaking") {
            stopTts();
        }
    }

    function cancelVoiceActive() {
        apiRequest("POST", "/api/chat/voice/cancel", {}, res => {
            if (res && res.status) root.applyVoiceStatus(res.status);
            root.voiceLiveBuffer = "";
        }, null);
    }

    function speakText(text) {
        const clean = String(text || "").trim();
        if (!clean) return;
        root.chatError = "";
        apiRequest("POST", "/api/chat/tts", { text: clean, play: true }, () => {
            root.refreshVoiceStatus();
        }, err => {
            root.chatError = err || "TTS playback failed";
        });
    }

    function stopTts() {
        apiRequest("POST", "/api/chat/tts/stop", {}, () => {
            root.refreshVoiceStatus();
        }, null);
    }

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
        apiRequest("GET", "/api/chat/memory", null, res => {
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
        apiRequest("POST", "/api/chat/memory/remember", { fact: clean }, res => {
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
        apiRequest("POST", "/api/chat/memory/forget", { keyword: clean }, res => {
            const removed = (res && res.removed !== undefined) ? Number(res.removed) : 0;
            const head = removed > 0
                ? ("Removed " + removed + " matching memory item" + (removed === 1 ? "" : "s") + ".")
                : ("No memory matched \"" + clean + "\".");
            root.memoryNotice = root.formatMemoryNotice(res, head);
        }, err => {
            root.chatError = err || "Failed to update memory";
        });
    }

    function isJarvisCommandText(rawText) {
        const trimmed = String(rawText || "").trim();
        if (!trimmed) return false;
        if (trimmed.indexOf("/") === 0) return true;
        const lower = trimmed.toLowerCase().replace(/[.!?,]+$/, "").trim();
        if (/^(stop|done|finish|cancel|abort|status|modes|help|ptt|dictate|listen|หยุด|เสร็จแล้ว|ยกเลิก)$/.test(lower)) return true;
        if (/^(record|start recording|note-record|lecture|meeting|meeting-note|minutes|draft|idea|idea-summary|memo|outline|toggle|read|speak|say|quiz|mock|viva|talk|start talk|translate|live translate|autospeak|auto-speak|mode|memory|memories|mem|remember|forget)(\s|$)/.test(lower)) return true;
        return false;
    }

    function sendJarvisInput(rawText) {
        const clean = String(rawText || "").trim();
        if (!clean) return;
        if (!isJarvisCommandText(clean)) {
            sendChatMessage(clean);
            return;
        }
        root.chatError = "";
        const tid = ensureChatThread();
        apiRequest("POST", "/api/chat/command", { input: clean, threadId: tid }, res => {
            const cmd = res && res.command ? String(res.command) : "";
            if (cmd === "help" && res.help) {
                root.appendSystemNoteToChat("Jarvis · help", "```\n" + String(res.help) + "\n```");
            } else if (cmd === "list_modes" && Array.isArray(res.modes)) {
                const lines = res.modes.map(m => "- **`" + m.id + "`** — " + m.name + " (" + m.description + ")");
                root.appendSystemNoteToChat("Jarvis · modes", lines.join("\n"));
            } else if (cmd === "status" && res.status) {
                root.applyVoiceStatus(res.status);
                const s = res.status;
                root.appendSystemNoteToChat(
                    "Jarvis · status",
                    "- **State:** `" + s.state + "`\n- **Mode:** `" + s.activeModeId + "`\n- **Auto-speak:** `" + (s.autoSpeak ? "on" : "off") + "`"
                    + (s.lastNotePath ? ("\n- **Last note:** `" + s.lastNotePath + "`") : "")
                );
            } else if (cmd === "set_mode" && res.mode) {
                root.voiceUiMode = String(res.mode.id);
                root.voiceActiveModeId = String(res.mode.id);
                root.chatPersonaId = String(res.mode.id);
                root.appendSystemNoteToChat("Jarvis · mode", "Switched mode to **`" + res.mode.id + "`** (" + res.mode.name + ").");
            } else if (cmd === "set_auto_speak" && res.status) {
                root.applyVoiceStatus(res.status);
            } else if (cmd === "start_record" && res.result && res.result.status) {
                root.applyVoiceStatus(res.result.status);
            } else if (cmd === "toggle" && res.result && res.result.status) {
                root.applyVoiceStatus(res.result.status);
            } else if (cmd === "start_live" && res.result && res.result.status) {
                root.applyVoiceStatus(res.result.status);
            } else if (cmd === "stop" || cmd === "cancel") {
                root.refreshVoiceStatus();
            }
        }, err => {
            root.chatError = err || "Command failed";
        });
    }

    // ---- Focus & Calendar Actions ----
    function toggleFocus() {
        if (root.focusRemainingSec <= 0) resetFocus();
        root.focusRunning = !root.focusRunning;
    }

    function setFocusMode(mode) {
        root.focusRunning = false;
        root.focusMode = mode;
        if (mode === "short") {
            root.focusTotalSec = 5 * 60;
        } else if (mode === "long") {
            root.focusTotalSec = 15 * 60;
        } else {
            root.focusTotalSec = 25 * 60;
        }
        root.focusRemainingSec = root.focusTotalSec;
    }

    function resetFocus() {
        root.focusRunning = false;
        root.focusRemainingSec = root.focusTotalSec;
    }

    function todayDateString() {
        return Qt.formatDate(new Date(), "yyyy-MM-dd");
    }

    function refreshCalendar() {
        apiRequest("GET", "/api/calendar", null, res => {
            if (res && Array.isArray(res.items)) {
                root.calendarItems = res.items;
            }
        }, null);
    }

    function saveCalendar(items) {
        root.calendarItems = items;
        apiRequest("POST", "/api/calendar", { items: items }, null, null);
    }

    function upsertCalendarItem(itemObj) {
        if (!itemObj || !itemObj.id) return;
        const next = [];
        let found = false;
        for (let i = 0; i < calendarItems.length; i++) {
            const it = calendarItems[i];
            if (!it) continue;
            if (it.id === itemObj.id) {
                next.push(itemObj);
                found = true;
            } else {
                next.push(it);
            }
        }
        if (!found) next.push(itemObj);
        saveCalendar(next);
    }

    function toggleCalendarDoneKey(id, doneKey) {
        if (!id || !doneKey) return;
        const next = [];
        for (let i = 0; i < calendarItems.length; i++) {
            const it = calendarItems[i];
            if (!it) continue;
            if (it.id === id) {
                const copy = Object.assign({}, it);
                const done = Object.assign({}, it.doneDates || {});
                if (done[doneKey]) {
                    delete done[doneKey];
                } else {
                    done[doneKey] = true;
                }
                copy.doneDates = done;
                next.push(copy);
            } else {
                next.push(it);
            }
        }
        saveCalendar(next);
    }

    function addCalendarItem(title, startTime, tag) {
        const clean = (title || "").trim();
        if (!clean) return;
        const item = {
            id: "cal-" + Date.now() + "-" + Math.floor(Math.random() * 1000),
            title: clean,
            color: "#89b4fa",
            gcal: false,
            date: todayDateString(),
            start: startTime || "",
            end: "",
            note: "",
            tag: tag || "Personal",
            slots: [],
            doneDates: ({})
        };
        const next = [item].concat(root.calendarItems);
        saveCalendar(next);
    }

    function toggleCalendarDone(id) {
        toggleCalendarDoneKey(id, todayDateString());
    }

    function deleteCalendarItem(id) {
        const next = [];
        for (let i = 0; i < calendarItems.length; i++) {
            if (calendarItems[i] && calendarItems[i].id !== id) next.push(calendarItems[i]);
        }
        saveCalendar(next);
    }

    // Report notch expand/collapse & page switches to nova-daemon during Live voice calls so NOVA follows along.
    Timer {
        id: notchFollowTimer
        interval: 140
        repeat: false
        onTriggered: {
            if (root.voiceState !== "live_talk") return;
            apiRequest("POST", "/api/notch/context", {
                open: !!IslandState.open,
                activeTab: String(IslandState.activeTab || "search"),
                systemSubTab: String(IslandState.systemSubTab || "controls")
            }, null, null);
        }
    }

    Connections {
        target: IslandState
        function onOpenChanged() {
            if (root.voiceState === "live_talk") notchFollowTimer.restart();
        }
        function onActiveTabChanged() {
            if (root.voiceState === "live_talk") notchFollowTimer.restart();
        }
        function onSystemSubTabChanged() {
            if (root.voiceState === "live_talk") notchFollowTimer.restart();
        }
    }
}
