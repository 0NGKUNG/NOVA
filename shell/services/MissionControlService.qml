pragma Singleton

import QtQuick
import Quickshell
import "."

// Live Mission Control state pushed by DaemonClient snapshots & approvals events.
Singleton {
    id: root

    signal sessionCountDropped()
    signal snapshotApplied(var data)

    property var sessions: []
    property var pendingApprovals: []
    property var pendingQuestions: []
    property var recentWorkspaces: []
    property var agents: []
    property var agyHooks: null
    property var settings: ({})
    property int _prevActiveSessionCount: 0

    function asList(v) {
        return (v && typeof v.length === "number") ? v : [];
    }

    function upsertSession(sess) {
        if (!sess || !sess.conversationId) return;
        const cid = String(sess.conversationId);
        const next = root.sessions.slice();
        let replaced = false;
        for (let i = 0; i < next.length; i++) {
            const cur = next[i];
            if (cur && (String(cur.conversationId || "") === cid || (sess.cliConversationId && String(cur.cliConversationId || "") === String(sess.cliConversationId)))) {
                next[i] = sess;
                replaced = true;
                break;
            }
        }
        if (!replaced) next.unshift(sess);
        root.sessions = next;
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
        if (root.activeSessionCount < root._prevActiveSessionCount && DaemonClient.connected) {
            root.sessionCountDropped();
        }
        root._prevActiveSessionCount = root.activeSessionCount;
    }

    readonly property int waitingCount: pendingApprovals.length + pendingQuestions.length
    readonly property var urgentApproval: pendingApprovals.length > 0 ? pendingApprovals[0] : null
    readonly property var urgentQuestion: pendingQuestions.length > 0 ? pendingQuestions[0] : null

    readonly property string statusSummary: {
        if (urgentApproval) return "Approve · " + (urgentApproval.toolName || "tool");
        if (urgentQuestion) return "Question · " + (urgentQuestion.workspaceName || "agent");
        if (VoiceService.voiceState === "recording") return "Rec · " + VoiceService.voiceActiveModeId;
        if (VoiceService.voiceState === "transcribing") return "Transcribing…";
        if (VoiceService.voiceState === "summarizing") return "Summarizing…";
        if (VoiceService.voiceState === "live_talk") return "Live · quiz";
        if (VoiceService.voiceState === "live_translate") return "Live · translate";
        if (activeSessionCount > 0) return activeSessionCount + (activeSessionCount === 1 ? " agent active" : " agents active");
        return "";
    }

    Connections {
        target: DaemonClient
        function onApprovalsReceived(approvals, questions) {
            root.pendingApprovals = approvals;
            root.pendingQuestions = questions;
        }
        function onSnapshotReceived(d) {
            root.settings = d.settings || {};
            root.sessions = Array.isArray(d.sessions) ? d.sessions : [];
            root.pendingApprovals = Array.isArray(d.pendingApprovals) ? d.pendingApprovals : [];
            root.pendingQuestions = Array.isArray(d.pendingQuestions) ? d.pendingQuestions : [];
            root.recentWorkspaces = Array.isArray(d.recentWorkspaces) ? d.recentWorkspaces : [];
            root.agents = root.asList(d.agents);
            root.agyHooks = d.agyHooks || null;
            root.snapshotApplied(d);
        }
    }

    function resolveApproval(approvalId, decision, createRuleScope) {
        const body = {
            approvalId: approvalId,
            decision: decision
        };
        if (createRuleScope) body.createRuleScope = createRuleScope;
        DaemonClient.apiRequest("POST", "/api/approvals/resolve", body, null, null);
    }

    function resolveQuestion(questionId, answers, skipped, passthroughToIde) {
        DaemonClient.apiRequest("POST", "/api/questions/resolve", {
            questionId: questionId,
            answers: answers || [],
            skipped: !!skipped,
            passthroughToIde: !!passthroughToIde
        }, null, null);
    }
}
