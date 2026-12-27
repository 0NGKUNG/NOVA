pragma Singleton

import QtQuick
import Quickshell
import "."

// Thin compatibility facade delegating to the 8 FileView-backed domain services:
// DaemonClient, MissionControlService, AgentService, AgyAuthUsageService,
// ChatService, VoiceService, FocusService, CalendarService.
Singleton {
    id: root

    // ---- Daemon Transport ----
    readonly property string baseUrl: DaemonClient.baseUrl
    readonly property string ipcToken: DaemonClient.ipcToken
    readonly property bool connected: DaemonClient.connected
    function apiRequest(method, path, payload, onOk, onErr, _retriedAuth) {
        DaemonClient.apiRequest(method, path, payload, onOk, onErr, _retriedAuth);
    }

    // ---- Mission Control ----
    readonly property var sessions: MissionControlService.sessions
    readonly property var pendingApprovals: MissionControlService.pendingApprovals
    readonly property var pendingQuestions: MissionControlService.pendingQuestions
    readonly property var recentWorkspaces: MissionControlService.recentWorkspaces
    readonly property var agents: MissionControlService.agents
    readonly property var agyHooks: MissionControlService.agyHooks
    readonly property var settings: MissionControlService.settings
    readonly property int activeSessionCount: MissionControlService.activeSessionCount
    readonly property int waitingCount: MissionControlService.waitingCount
    readonly property var urgentApproval: MissionControlService.urgentApproval
    readonly property var urgentQuestion: MissionControlService.urgentQuestion
    function asList(v) { return MissionControlService.asList(v); }
    function resolveApproval(approvalId, decision, createRuleScope) {
        MissionControlService.resolveApproval(approvalId, decision, createRuleScope);
    }
    function resolveQuestion(questionId, answers, skipped, passthroughToIde) {
        MissionControlService.resolveQuestion(questionId, answers, skipped, passthroughToIde);
    }

    readonly property string statusSummary: {
        if (urgentApproval) return "Approve · " + (urgentApproval.toolName || "tool");
        if (urgentQuestion) return "Question · " + (urgentQuestion.workspaceName || "agent");
        if (voiceState === "recording") return "Rec · " + voiceActiveModeId;
        if (voiceState === "transcribing") return "Transcribing…";
        if (voiceState === "summarizing") return "Summarizing…";
        if (voiceState === "live_talk") return "Live · quiz";
        if (voiceState === "live_translate") return "Live · translate";
        if (activeSessionCount > 0) return activeSessionCount + (activeSessionCount === 1 ? " agent active" : " agents active");
        return "";
    }

    // ---- Agents Cockpit ----
    readonly property string activeWorkspacePath: AgentService.activeWorkspacePath
    readonly property var customWorkspaces: AgentService.customWorkspaces
    readonly property string selectedSessionId: AgentService.selectedSessionId
    readonly property var hiddenSessionIds: AgentService.hiddenSessionIds
    readonly property string selectedModelId: AgentService.selectedModelId
    readonly property string selectedEffort: AgentService.selectedEffort
    readonly property string selectedPlanner: AgentService.selectedPlanner
    readonly property string selectedExecutor: AgentService.selectedExecutor
    readonly property var savedModelEfforts: AgentService.savedModelEfforts
    readonly property var promptHistory: AgentService.promptHistory
    readonly property string selectedPermission: AgentService.selectedPermission
    readonly property bool sandboxEnabled: AgentService.sandboxEnabled
    readonly property string selectedCustomAgent: AgentService.selectedCustomAgent
    readonly property var extraDirs: AgentService.extraDirs
    readonly property var pastAgySessions: AgentService.pastAgySessions
    readonly property bool pastSessionsLoading: AgentService.pastSessionsLoading
    readonly property string agentError: AgentService.agentError
    readonly property string agyAccountTier: AgentService.agyAccountTier
    readonly property string agyCliVersion: AgentService.agyCliVersion
    readonly property var agyCustomAgents: AgentService.agyCustomAgents
    readonly property var agyDescriptor: AgentService.agyDescriptor
    readonly property var agyModels: AgentService.agyModels
    readonly property var agyCommands: AgentService.agyCommands
    readonly property var agyPermissions: AgentService.agyPermissions
    readonly property var allWorkspaces: AgentService.allWorkspaces
    readonly property string effectiveWorkspacePath: AgentService.effectiveWorkspacePath
    readonly property var workspaceSessions: AgentService.workspaceSessions
    readonly property var selectedSession: AgentService.selectedSession

    property bool isNewAgentChat: false
    onIsNewAgentChatChanged: {
        if (AgentService.isNewAgentChat !== root.isNewAgentChat) AgentService.isNewAgentChat = root.isNewAgentChat;
    }
    Connections {
        target: AgentService
        function onIsNewAgentChatChanged() {
            if (root.isNewAgentChat !== AgentService.isNewAgentChat) root.isNewAgentChat = AgentService.isNewAgentChat;
        }
    }

    function selectWorkspace(path) { AgentService.selectWorkspace(path); }
    function addWorkspace(rawPath) { AgentService.addWorkspace(rawPath); }
    function startNewAgentChat() { AgentService.startNewAgentChat(); }
    function selectAgentSession(conversationId) { AgentService.selectAgentSession(conversationId); }
    function closeAgentSessionTab(conversationId) { AgentService.closeAgentSessionTab(conversationId); }
    function isOrchestratorModel(modelId) { return AgentService.isOrchestratorModel(modelId); }
    function activeModelObject() { return AgentService.activeModelObject(); }
    function effortForModel(m) { return AgentService.effortForModel(m); }
    function savedRoleEffort(roleObj) { return AgentService.savedRoleEffort(roleObj); }
    function selectModel(modelId) { AgentService.selectModel(modelId); }
    function setEffort(eff) { AgentService.setEffort(eff); }
    function setOrchestratorRole(role, slug) { AgentService.setOrchestratorRole(role, slug); }
    function toggleSandbox() { return AgentService.toggleSandbox(); }
    function setCustomAgent(name) { AgentService.setCustomAgent(name); }
    function addExtraDir(path) { return AgentService.addExtraDir(path); }
    function removeExtraDir(path) { AgentService.removeExtraDir(path); }
    function cyclePermission() { AgentService.cyclePermission(); }
    function sendAgentPrompt(promptText, opts) { AgentService.sendAgentPrompt(promptText, opts); }
    function compactSession() { AgentService.compactSession(); }
    function searchWorkspaceFiles(query, onDone) { AgentService.searchWorkspaceFiles(query, onDone); }
    function pasteClipboardImage(onDone) { AgentService.pasteClipboardImage(onDone); }
    function execWorkspaceCommand(command, onDone) { AgentService.execWorkspaceCommand(command, onDone); }
    function askBtw(question, onDone) { AgentService.askBtw(question, onDone); }
    function revertSessionDiff(conversationId, filePath, onDone) { AgentService.revertSessionDiff(conversationId, filePath, onDone); }
    function previewSessionRewind(conversationId, turnIndex, onDone) { AgentService.previewSessionRewind(conversationId, turnIndex, onDone); }
    function rewindSession(conversationId, turnIndex, revertCode, onDone) { AgentService.rewindSession(conversationId, turnIndex, revertCode, onDone); }
    function mutateQueue(conversationId, action, index, prompt, onDone) { AgentService.mutateQueue(conversationId, action, index, prompt, onDone); }
    function updateSessionMeta(sessionId, customTitle, pinned, onDone) { AgentService.updateSessionMeta(sessionId, customTitle, pinned, onDone); }
    function readArtifact(conversationId, filePath, onDone) { AgentService.readArtifact(conversationId, filePath, onDone); }
    function openInEditor(filePath, line, onDone) { AgentService.openInEditor(filePath, line, onDone); }
    function fetchAgyAdmin(onDone) { AgentService.fetchAgyAdmin(onDone); }
    function manageAgyMcp(payload, onDone) { AgentService.manageAgyMcp(payload, onDone); }
    function toggleAgyPlugin(name, enable, onDone) { AgentService.toggleAgyPlugin(name, enable, onDone); }
    function toggleAgyHookGroup(name, enabled, onDone) { AgentService.toggleAgyHookGroup(name, enabled, onDone); }
    function updateAgyCliSettings(payload, onDone) { AgentService.updateAgyCliSettings(payload, onDone); }
    function controlAgyRemote(action, name, sessionScoped, onDone) { AgentService.controlAgyRemote(action, name, sessionScoped, onDone); }
    function refreshPastAgySessions() { AgentService.refreshPastAgySessions(); }
    function openPastAgySession(sessionId, workspacePath, title, onDone) { AgentService.openPastAgySession(sessionId, workspacePath, title, onDone); }
    function forkPastAgySession(sessionId, workspacePath) { AgentService.forkPastAgySession(sessionId, workspacePath); }
    function deletePastAgySession(sessionId) { AgentService.deletePastAgySession(sessionId); }
    function stopSession(conversationId) { AgentService.stopSession(conversationId); }

    // ---- AGY Auth & Usage ----
    readonly property var agyUsage: AgyAuthUsageService.agyUsage
    readonly property bool agyUsageLoading: AgyAuthUsageService.agyUsageLoading
    readonly property string agyUsageError: AgyAuthUsageService.agyUsageError
    readonly property string agyAccountEmail: AgyAuthUsageService.agyAccountEmail
    readonly property bool agyAuthBusy: AgyAuthUsageService.agyAuthBusy
    readonly property bool agyAuthLoggingIn: AgyAuthUsageService.agyAuthLoggingIn
    readonly property string agyAuthUrl: AgyAuthUsageService.agyAuthUrl
    readonly property string agyAuthStatus: AgyAuthUsageService.agyAuthStatus

    property string agyAuthError: ""
    onAgyAuthErrorChanged: {
        if (AgyAuthUsageService.agyAuthError !== root.agyAuthError) AgyAuthUsageService.agyAuthError = root.agyAuthError;
    }
    Connections {
        target: AgyAuthUsageService
        function onAgyAuthErrorChanged() {
            if (root.agyAuthError !== AgyAuthUsageService.agyAuthError) root.agyAuthError = AgyAuthUsageService.agyAuthError;
        }
    }

    function refreshAgyAccount() { AgyAuthUsageService.refreshAgyAccount(); }
    function logoutAgyAccount(cb) { AgyAuthUsageService.logoutAgyAccount(cb); }
    function startAgyLogin(cb) { AgyAuthUsageService.startAgyLogin(cb); }
    function cancelAgyLogin(cb) { AgyAuthUsageService.cancelAgyLogin(cb); }
    function refreshAgyUsage(force) { AgyAuthUsageService.refreshAgyUsage(force); }

    // ---- Quick Chat ----
    readonly property var chatThreads: ChatService.chatThreads
    readonly property var hiddenChatTabIds: ChatService.hiddenChatTabIds
    readonly property string activeThreadId: ChatService.activeThreadId
    readonly property bool chatStreaming: ChatService.chatStreaming
    readonly property string chatRunId: ChatService.chatRunId
    readonly property string streamingThreadId: ChatService.streamingThreadId
    readonly property string chatStreamBuffer: ChatService.chatStreamBuffer
    readonly property string chatStreamReasoning: ChatService.chatStreamReasoning
    readonly property string chatProvider: ChatService.chatProvider
    readonly property var activeThread: ChatService.activeThread

    property string memoryNotice: ""
    onMemoryNoticeChanged: {
        if (ChatService.memoryNotice !== root.memoryNotice) ChatService.memoryNotice = root.memoryNotice;
    }
    property string chatPersonaId: "general"
    onChatPersonaIdChanged: {
        if (ChatService.chatPersonaId !== root.chatPersonaId) ChatService.chatPersonaId = root.chatPersonaId;
    }
    property string chatError: ""
    onChatErrorChanged: {
        if (ChatService.chatError !== root.chatError) ChatService.chatError = root.chatError;
    }
    Connections {
        target: ChatService
        function onMemoryNoticeChanged() {
            if (root.memoryNotice !== ChatService.memoryNotice) root.memoryNotice = ChatService.memoryNotice;
        }
        function onChatPersonaIdChanged() {
            if (root.chatPersonaId !== ChatService.chatPersonaId) root.chatPersonaId = ChatService.chatPersonaId;
        }
        function onChatErrorChanged() {
            if (root.chatError !== ChatService.chatError) root.chatError = ChatService.chatError;
        }
    }

    function refreshChatThreads() { ChatService.refreshChatThreads(); }
    function saveChatThreads() { ChatService.saveChatThreads(); }
    function createNewThread() { return ChatService.createNewThread(); }
    function selectThread(id) { ChatService.selectThread(id); }
    function closeChatTab(id) { ChatService.closeChatTab(id); }
    function deleteThread(id) { ChatService.deleteThread(id); }
    function sendChatMessage(promptText) { ChatService.sendChatMessage(promptText); }
    function stopChat() { ChatService.stopChat(); }
    function showMemory() { ChatService.showMemory(); }
    function rememberFact(fact) { ChatService.rememberFact(fact); }
    function forgetMemory(keyword) { ChatService.forgetMemory(keyword); }

    // ---- Voice ----
    signal voiceTranscriptReady(string text)

    readonly property string voiceState: VoiceService.voiceState
    readonly property string voiceActiveModeId: VoiceService.voiceActiveModeId
    readonly property double voiceRecordingElapsed: VoiceService.voiceRecordingElapsed
    readonly property var voiceLiveBands: VoiceService.voiceLiveBands
    readonly property string voiceLiveModelName: VoiceService.voiceLiveModelName
    readonly property string voiceElapsedText: VoiceService.voiceElapsedText

    property string pendingVoiceDraft: ""
    onPendingVoiceDraftChanged: {
        if (VoiceService.pendingVoiceDraft !== root.pendingVoiceDraft) VoiceService.pendingVoiceDraft = root.pendingVoiceDraft;
    }
    Connections {
        target: VoiceService
        function onPendingVoiceDraftChanged() {
            if (root.pendingVoiceDraft !== VoiceService.pendingVoiceDraft) root.pendingVoiceDraft = VoiceService.pendingVoiceDraft;
        }
        function onVoiceTranscriptReady(text) {
            root.voiceTranscriptReady(text);
        }
    }

    function toggleVoiceDictation() { VoiceService.toggleVoiceDictation(); }
    function cancelVoiceActive() { VoiceService.cancelVoiceActive(); }

    // ---- Focus Pomodoro ----
    readonly property bool focusRunning: FocusService.focusRunning
    readonly property string focusMode: FocusService.focusMode
    readonly property int focusRemainingSec: FocusService.focusRemainingSec
    readonly property int focusTotalSec: FocusService.focusTotalSec
    readonly property string focusTimeText: FocusService.focusTimeText
    readonly property real focusProgress: FocusService.focusProgress
    function toggleFocus() { FocusService.toggleFocus(); }
    function setFocusMode(mode) { FocusService.setFocusMode(mode); }
    function resetFocus() { FocusService.resetFocus(); }

    // ---- Calendar ----
    readonly property var calendarItems: CalendarService.calendarItems
    function todayDateString() { return CalendarService.todayDateString(); }
    function refreshCalendar() { CalendarService.refreshCalendar(); }
    function upsertCalendarItem(itemObj) { CalendarService.upsertCalendarItem(itemObj); }
    function addCalendarItem(title, startTime, tag) { CalendarService.addCalendarItem(title, startTime, tag); }
    function toggleCalendarDone(id) { CalendarService.toggleCalendarDone(id); }
    function deleteCalendarItem(id) { CalendarService.deleteCalendarItem(id); }
}
