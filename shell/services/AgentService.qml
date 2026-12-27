pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import "../config"
import "."

// AGY Agent cockpit state: workspaces, sessions, models/efforts/orchestrator,
// permissions, prompt history, and collapsed daemon RPC wrappers.
// Uses native FileView for hidden_agent_tabs.json, settings.json, and effort prefs.
Singleton {
    id: root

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
    property string agentError: ""

    readonly property string hiddenTabsPath: Config.dataDir + "/hidden_agent_tabs.json"
    readonly property string effortPrefsPath: Config.cacheDir + "/nova-agy-model-efforts.json"
    readonly property string cliSettingsPath: Config.homeDir + "/.gemini/antigravity-cli/settings.json"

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

    // ---- FileView Persistence ----
    FileView {
        id: agySettingsFile
        path: root.cliSettingsPath
        preload: true
        printErrors: false
        onLoaded: {
            const raw = String(agySettingsFile.text() || "").trim();
            if (!raw) return;
            try {
                root._agyCliSettingsCache = JSON.parse(raw);
                root.applyAgyCliSettingsIfNeeded();
            } catch (e) {}
        }
    }

    FileView {
        id: hiddenTabsFile
        path: root.hiddenTabsPath
        preload: true
        atomicWrites: true
        printErrors: false
        onLoaded: {
            const raw = String(hiddenTabsFile.text() || "").trim();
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

    FileView {
        id: effortPrefsFile
        path: root.effortPrefsPath
        preload: true
        atomicWrites: true
        printErrors: false
        onLoaded: {
            const raw = String(effortPrefsFile.text() || "").trim();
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

    function _saveHiddenSessionIds() {
        try {
            hiddenTabsFile.setText(JSON.stringify(root.hiddenSessionIds || ({})));
        } catch (e) {}
    }

    function _saveEffortPrefs() {
        try {
            effortPrefsFile.setText(JSON.stringify(root.savedModelEfforts || ({})));
        } catch (e) {}
    }

    // ---- Sync from MissionControlService snapshots ----
    Connections {
        target: MissionControlService
        function onSnapshotApplied(d) {
            if (!root._permSyncedFromDaemon && d.settings && d.settings.agentConfigs && d.settings.agentConfigs.agy) {
                const p = d.settings.agentConfigs.agy.defaultPermission || d.settings.agentConfigs.agy.lastUsedPermission;
                if (p && String(p).length > 0) {
                    root.selectedPermission = String(p);
                    root._permSyncedFromDaemon = true;
                }
            }
            const nextSessions = Array.isArray(d.sessions) ? d.sessions : [];
            root.applyAgyCliSettingsIfNeeded();

            // Track pending-* -> real AGY UUID conversationId transitions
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
        }
    }

    // ---- Descriptors & Models ----
    readonly property var agyDescriptor: {
        const agents = MissionControlService.agents;
        for (let i = 0; i < agents.length; i++) {
            if (agents[i] && agents[i].id === "agy") return agents[i];
        }
        return null;
    }

    readonly property string agyAccountTier: (agyDescriptor && agyDescriptor.accountTier) ? String(agyDescriptor.accountTier) : ""
    readonly property string agyCliVersion: (agyDescriptor && agyDescriptor.cliVersion) ? String(agyDescriptor.cliVersion) : ""
    readonly property var agyCustomAgents: (agyDescriptor && agyDescriptor.customAgents) ? asList(agyDescriptor.customAgents) : []

    readonly property var agyModels: {
        const raw = (agyDescriptor && agyDescriptor.models) ? asList(agyDescriptor.models) : [];
        if (raw.length === 0) return [];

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

    // ---- Workspaces & Sessions ----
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
        const recent = MissionControlService.recentWorkspaces;
        for (let i = 0; i < recent.length; i++) {
            if (recent[i]) pushWs(recent[i].path, recent[i].name);
        }
        const sess = MissionControlService.sessions;
        for (let i = 0; i < sess.length; i++) {
            if (sess[i] && sess[i].createdByNova) pushWs(sess[i].workspacePath, sess[i].workspaceName);
        }
        for (let i = 0; i < customWorkspaces.length; i++) {
            pushWs(customWorkspaces[i], basenameOf(customWorkspaces[i]));
        }
        if (out.length === 0) {
            pushWs(Config.homeDir, basenameOf(Config.homeDir) || "home");
        }
        return out;
    }

    readonly property string effectiveWorkspacePath: {
        if (activeWorkspacePath && activeWorkspacePath.length > 0) return activeWorkspacePath;
        if (allWorkspaces.length > 0) return allWorkspaces[0].path;
        return Config.homeDir;
    }

    readonly property var workspaceSessions: {
        const target = effectiveWorkspacePath.toLowerCase();
        const sess = MissionControlService.sessions;
        const out = [];
        for (let i = 0; i < sess.length; i++) {
            const s = sess[i];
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
        root.extraDirs = cur.slice().concat([clean]);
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
            DaemonClient.apiRequest("POST", "/api/session/permission", {
                conversationId: root.selectedSession.conversationId,
                permissionPreset: clean
            }, null, null);
        }
        const s = MissionControlService.settings;
        if (s && typeof s === "object" && Object.keys(s).length > 0) {
            try {
                const copy = JSON.parse(JSON.stringify(s));
                if (!copy.agentConfigs) copy.agentConfigs = {};
                if (!copy.agentConfigs.agy) copy.agentConfigs.agy = {};
                copy.agentConfigs.agy.defaultPermission = clean;
                copy.agentConfigs.agy.lastUsedPermission = clean;
                DaemonClient.apiRequest("POST", "/api/settings", copy, null, null);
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
        const ws = root.effectiveWorkspacePath || Config.homeDir;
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
        const mergedDirs = asList(root.extraDirs).map(d => String(d));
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
        DaemonClient.apiRequest("POST", "/api/session/send", body, res => {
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

    // ---- Collapsed AGY CLI & Session Tool RPCs ----
    function searchWorkspaceFiles(query, onDone) {
        const ws = encodeURIComponent(root.effectiveWorkspacePath || Config.homeDir);
        const q = encodeURIComponent(String(query || ""));
        DaemonClient.apiCall("GET", "/api/workspace/files?workspacePath=" + ws + "&q=" + q + "&limit=24", null, onDone, { files: [] });
    }

    function pasteClipboardImage(onDone) {
        DaemonClient.apiCall("POST", "/api/context/clipboard-image", {}, onDone);
    }

    function execWorkspaceCommand(command, onDone) {
        DaemonClient.apiCall("POST", "/api/workspace/exec", {
            workspacePath: root.effectiveWorkspacePath || Config.homeDir,
            command: String(command || "")
        }, onDone);
    }

    function askBtw(question, onDone) {
        const convId = (!root.isNewAgentChat && root.selectedSession && String(root.selectedSession.conversationId || "").indexOf("pending-") !== 0)
            ? String(root.selectedSession.conversationId || "")
            : "";
        const body = {
            question: String(question || ""),
            workspacePath: root.effectiveWorkspacePath || Config.homeDir
        };
        if (convId) body.conversationId = convId;
        DaemonClient.apiCall("POST", "/api/agy/btw", body, onDone);
    }

    function revertSessionDiff(conversationId, filePath, onDone) {
        DaemonClient.apiCall("POST", "/api/session/revert-diff", {
            conversationId: String(conversationId || ""),
            filePath: String(filePath || "")
        }, onDone);
    }

    function previewSessionRewind(conversationId, turnIndex, onDone) {
        DaemonClient.apiCall("POST", "/api/session/rewind/preview", {
            conversationId: String(conversationId || ""),
            turnIndex: Number(turnIndex)
        }, onDone);
    }

    function rewindSession(conversationId, turnIndex, revertCode, onDone) {
        DaemonClient.apiCall("POST", "/api/session/rewind", {
            conversationId: String(conversationId || ""),
            turnIndex: Number(turnIndex),
            revertCode: !!revertCode
        }, onDone);
    }

    function mutateQueue(conversationId, action, index, prompt, onDone) {
        const body = {
            conversationId: String(conversationId || ""),
            action: String(action || "delete"),
            index: Number(index)
        };
        if (prompt !== undefined && prompt !== null) body.prompt = String(prompt);
        DaemonClient.apiCall("POST", "/api/session/queue", body, onDone);
    }

    function updateSessionMeta(sessionId, customTitle, pinned, onDone) {
        const body = { sessionId: String(sessionId || "") };
        if (customTitle !== undefined && customTitle !== null) body.customTitle = String(customTitle);
        if (pinned !== undefined && pinned !== null) body.pinned = !!pinned;
        DaemonClient.apiCall("POST", "/api/agent/sessions/meta", body, onDone);
    }

    function readArtifact(conversationId, filePath, onDone) {
        const body = { filePath: String(filePath || "") };
        if (conversationId) body.conversationId = String(conversationId);
        DaemonClient.apiCall("POST", "/api/workspace/read-artifact", body, onDone);
    }

    function openInEditor(filePath, line, onDone) {
        const body = {
            filePath: String(filePath || ""),
            workspacePath: root.effectiveWorkspacePath || Config.homeDir
        };
        if (line && Number(line) > 0) body.line = Number(line);
        DaemonClient.apiCall("POST", "/api/workspace/open-editor", body, onDone);
    }

    function fetchAgyAdmin(onDone) {
        const ws = encodeURIComponent(root.effectiveWorkspacePath || Config.homeDir);
        DaemonClient.apiCall("GET", "/api/agy/admin?workspacePath=" + ws, null, onDone);
    }

    function manageAgyMcp(payload, onDone) {
        DaemonClient.apiCall("POST", "/api/agy/mcp/manage", payload, onDone);
    }

    function toggleAgyPlugin(name, enable, onDone) {
        DaemonClient.apiCall("POST", "/api/agy/plugin/toggle", {
            name: String(name || ""),
            enable: !!enable,
            workspacePath: root.effectiveWorkspacePath || Config.homeDir
        }, onDone);
    }

    function toggleAgyHookGroup(name, enabled, onDone) {
        DaemonClient.apiCall("POST", "/api/agy/hooks/toggle", {
            name: String(name || ""),
            enabled: !!enabled
        }, onDone);
    }

    function updateAgyCliSettings(payload, onDone) {
        DaemonClient.apiCall("POST", "/api/agy/cli-settings", payload, onDone);
    }

    function controlAgyRemote(action, name, sessionScoped, onDone) {
        const body = { action: String(action || "stop") };
        if (name) body.name = String(name);
        if (sessionScoped !== undefined) body.sessionScoped = !!sessionScoped;
        DaemonClient.apiCall("POST", "/api/agy/remote-control", body, onDone);
    }

    function refreshPastAgySessions() {
        root.pastSessionsLoading = true;
        DaemonClient.apiRequest("GET", "/api/agent/sessions?provider=agy", null, res => {
            root.pastSessionsLoading = false;
            if (res && Array.isArray(res.sessions)) {
                root.pastAgySessions = res.sessions;
            }
        }, err => {
            root.pastSessionsLoading = false;
            root.agentError = err || "Failed to load past sessions";
        });
    }

    function openPastAgySession(sessionId, workspacePath, title, onDone) {
        if (!sessionId) {
            if (onDone) onDone({ ok: false, error: "Session ID is required" });
            return;
        }
        const body = {
            provider: "agy",
            sessionId: sessionId,
            workspacePath: workspacePath || root.effectiveWorkspacePath || Config.homeDir,
            title: title || null
        };
        DaemonClient.apiRequest("POST", "/api/agent/sessions/open", body, res => {
            const copy = Object.assign({}, root.hiddenSessionIds);
            delete copy[sessionId];
            if (res && res.session && res.session.conversationId) {
                delete copy[res.session.conversationId];
                MissionControlService.upsertSession(res.session);
                root.activeWorkspacePath = res.session.workspacePath || body.workspacePath;
                root.isNewAgentChat = false;
                root.selectedSessionId = String(res.session.conversationId);
            }
            root.hiddenSessionIds = copy;
            root._saveHiddenSessionIds();
            root.agentError = "";
            if (onDone) onDone({ ok: true, session: res ? res.session : null });
        }, err => {
            const msg = err || "Could not open past session";
            root.agentError = msg;
            if (onDone) onDone({ ok: false, error: msg });
        });
    }

    function forkPastAgySession(sessionId, workspacePath) {
        if (!sessionId) return;
        const body = {
            provider: "agy",
            sessionId: sessionId,
            workspacePath: workspacePath || root.effectiveWorkspacePath || Config.homeDir
        };
        DaemonClient.apiRequest("POST", "/api/agent/sessions/fork", body, res => {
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
        DaemonClient.apiRequest("POST", "/api/agent/sessions/delete", {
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
        DaemonClient.apiRequest("POST", "/api/session/stop", { conversationId: conversationId }, null, null);
    }
}
