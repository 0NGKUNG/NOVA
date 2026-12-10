import {
  AgentProvider,
  AgentSession,
  ApprovalRule,
  ChatHistoryMeta,
  FileAttachmentPayload,
  InlineShellResult,
  PastCliSession,
  SessionRewindPreview,
  SessionRewindResult,
  SlashCommandItem,
  WorktreeDiffSummary,
} from "../../types";
import { getJson, postJson } from "./transport";

export const sessionsApi = {
  resolveApproval: (
    approvalId: string,
    decision: "allow" | "deny" | "ask",
    createRuleScope?: "session" | "workspace" | "global",
    editedCommand?: string,
    denyReason?: string
  ) =>
    postJson<{ ok: boolean; error?: string }>("/api/approvals/resolve", {
      approvalId,
      decision,
      createRuleScope,
      editedCommand,
      denyReason,
    }),

  resolveQuestion: (payload: {
    questionId: string;
    answers?: string[];
    skipped?: boolean;
    passthroughToIde?: boolean;
  }) => postJson<{ ok: boolean; error?: string }>("/api/questions/resolve", payload),

  readArtifact: (filePath: string, conversationId?: string | null) =>
    postJson<{ ok: boolean; content?: string; error?: string }>("/api/workspace/read-artifact", {
      filePath,
      conversationId,
    }),

  createEmbedTicket: (payload: {
    filePath: string;
    conversationId?: string | null;
    embedId: string;
    inline?: boolean;
  }) =>
    postJson<{ ok: boolean; ticket?: string; renderPath?: string; error?: string }>(
      "/api/workspace/embed-ticket",
      payload
    ),

  sendSessionPrompt: (payload: {
    workspacePath?: string;
    conversationId?: string | null;
    prompt: string;
    model?: string | null;
    effort?: string | null;
    agentProvider?: AgentProvider;
    permissionPreset?: string;
    sandboxMode?: "read-only" | "workspace-write" | "danger-full-access";
    approvalPolicy?: "on-request" | "never" | "approve-for-me";
    sandboxEnabled?: boolean;
    extraDirs?: string[];
    customAgent?: string | null;
    remoteAgent?: boolean;
    remoteProject?: string;
    newProject?: boolean;
    disableSlashCommands?: boolean;
    jsonSchema?: string;
    serviceTier?: string | null;
    orchestratorPlanner?: string | null;
    orchestratorExecutor?: string | null;
    imageDataUrl?: string | null;
    images?: Array<{ dataUrl: string; name?: string }>;
    files?: FileAttachmentPayload[];
    useWorktree?: boolean;
    worktreeBranch?: string;
  }) =>
    postJson<{ ok: boolean; delivery?: string; error?: string }>("/api/session/send", payload),

  stopSession: (conversationId: string) =>
    postJson<{ ok: boolean; error?: string }>("/api/session/stop", { conversationId }),

  forgetWorkspaceProject: (workspacePath: string) =>
    postJson<{ ok: boolean; removedSessions?: number; error?: string }>("/api/project/forget", {
      workspacePath,
    }),

  manageSessionQueue: (
    conversationId: string,
    action: "delete" | "update" | "send_now",
    index: number,
    prompt?: string
  ) =>
    postJson<{ ok: boolean; queuedMessages?: string[]; delivery?: string; error?: string }>(
      "/api/session/queue",
      { conversationId, action, index, prompt }
    ),

  setSessionPermissionPreset: (conversationId: string, permissionPreset: string) =>
    postJson<{ ok: boolean; error?: string }>("/api/session/permission", {
      conversationId,
      permissionPreset,
    }),

  revertSessionDiff: (conversationId: string, filePath: string) =>
    postJson<{ ok: boolean; message?: string; error?: string }>("/api/session/revert-diff", {
      conversationId,
      filePath,
    }),

  previewSessionRewind: (conversationId: string, turnIndex: number) =>
    postJson<{ ok: boolean; preview?: SessionRewindPreview; error?: string }>(
      "/api/session/rewind/preview",
      { conversationId, turnIndex }
    ),

  rewindSession: (conversationId: string, turnIndex: number, revertCode: boolean) =>
    postJson<{ ok: boolean; result?: SessionRewindResult; error?: string }>(
      "/api/session/rewind",
      { conversationId, turnIndex, revertCode }
    ),

  getSessionWorktreeDiff: (conversationId: string) =>
    postJson<{ ok: boolean; diff?: WorktreeDiffSummary; error?: string }>(
      "/api/session/worktree/diff",
      { conversationId }
    ),

  mergeSessionWorktree: (payload: {
    conversationId: string;
    mode: "apply" | "squash_commit";
    commitMessage?: string;
    cleanup?: boolean;
  }) =>
    postJson<{
      ok: boolean;
      mode?: string;
      branch?: string;
      cleanedUp?: boolean;
      message?: string;
      error?: string;
    }>("/api/session/worktree/merge", payload),

  discardSessionWorktree: (conversationId: string) =>
    postJson<{ ok: boolean; branch?: string; message?: string; error?: string }>(
      "/api/session/worktree/discard",
      { conversationId }
    ),

  addRule: (rule: Partial<ApprovalRule>) => postJson("/api/rules/add", rule),
  deleteRule: (id: string) => postJson("/api/rules/delete", { id }),

  listAgentWorkspaceSkills: (provider: AgentProvider, workspacePath?: string) => {
    const qs = new URLSearchParams({ provider });
    if (workspacePath) qs.set("workspacePath", workspacePath);
    return getJson<{
      ok: boolean;
      skills?: SlashCommandItem[];
      customAgents?: string[];
      error?: string;
    }>(`/api/agent/workspace-skills?${qs.toString()}`);
  },
  listPastCliSessions: (provider: AgentProvider, workspacePath?: string) => {
    const qs = new URLSearchParams({ provider });
    if (workspacePath) qs.set("workspacePath", workspacePath);
    return getJson<{ ok: boolean; sessions?: PastCliSession[]; error?: string }>(
      `/api/agent/sessions?${qs.toString()}`
    );
  },
  openPastCliSession: (
    sessionId: string,
    workspacePath: string,
    title?: string,
    provider: AgentProvider = "agy"
  ) =>
    postJson<{ ok: boolean; session?: AgentSession; error?: string }>(
      "/api/agent/sessions/open",
      { sessionId, workspacePath, title, provider }
    ),
  forkCliSession: (sessionId: string, workspacePath?: string, provider: AgentProvider = "agy") =>
    postJson<{ ok: boolean; session?: AgentSession; error?: string }>(
      "/api/agent/sessions/fork",
      { sessionId, workspacePath, provider }
    ),
  updatePastCliSessionMeta: (
    sessionId: string,
    patch: { customTitle?: string; pinned?: boolean }
  ) =>
    postJson<{ ok: boolean; meta?: ChatHistoryMeta; error?: string }>(
      "/api/agent/sessions/meta",
      { sessionId, ...patch }
    ),
  deletePastCliSessions: (provider: AgentProvider, sessionIds: string[]) =>
    postJson<{
      ok: boolean;
      deletedIds?: string[];
      failed?: { sessionId: string; error: string }[];
      error?: string;
    }>("/api/agent/sessions/delete", { provider, sessionIds }),
  searchWorkspaceFiles: (workspacePath: string, q: string, limit = 20) => {
    const qs = new URLSearchParams({ workspacePath, q, limit: String(limit) });
    return getJson<{ ok: boolean; files?: string[]; error?: string }>(
      `/api/workspace/files?${qs.toString()}`
    );
  },
  getWorkspaceGitBranch: (workspacePath: string) =>
    getJson<{ ok: boolean; isGitRepo: boolean; branch?: string | null }>(
      `/api/workspace/git-branch?workspacePath=${encodeURIComponent(workspacePath)}`
    ),
  execWorkspaceShell: (workspacePath: string, command: string) =>
    postJson<{ ok: boolean; result?: InlineShellResult; error?: string }>(
      "/api/workspace/exec",
      { workspacePath, command }
    ),
  openInEditor: (filePath: string, line?: number, editor?: string, workspacePath?: string) =>
    postJson("/api/workspace/open-editor", { filePath, line, editor, workspacePath }),
  launchSession: (workspacePath: string, agentCli: string, initialPrompt?: string) =>
    postJson("/api/workspace/launch", { workspacePath, agentCli, initialPrompt }),
  openExternalUrl: (url: string) => postJson("/api/workspace/open-url", { url }),
};
