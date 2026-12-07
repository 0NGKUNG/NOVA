import {
  AgentAccountProfile,
  AgentAccountUsageEntry,
  AgentProvider,
  AgentSession,
  AgentUsageSnapshot,
  AgyAdminOverview,
  AgyCliPermissionsConfig,
  AgyConversationStorageOverview,
  AgyCustomModelEntry,
  AgyDesktopAppPolicies,
  AgyHookGroupEntry,
  AgyMicServeStatus,
  AgyRemoteControlStatus,
  ApprovalRule,
  CalendarItem,
  ChatAttachment,
  ChatHistoryMeta,
  ChatMessage,
  ChatSecretsStatus,
  ChatStreamEvent,
  ChatThread,
  CodexLoginStatus,
  DevGhOverview,
  DevGitRepoStatus,
  DevManagedTask,
  DevRuntimeOverview,
  FileAttachmentPayload,
  InlineShellResult,
  NovaSettings,
  NovaSnapshot,
  PastCliSession,
  SessionRewindPreview,
  SessionRewindResult,
  ShelfItem,
  ShelfSection,
  SlashCommandItem,
  WorktreeDiffSummary,
} from "../types";
import { playNovaCue, SoundCue } from "./soundEngine";

export const NOVA_ISLAND_FOLD_EVENT = "nova-island-fold-request";
export const NOVA_CHAT_STREAM_EVENT = "nova:chat-stream";
export const NOVA_SHELF_UPDATED_EVENT = "nova:shelf-updated";
export const NOVA_DEV_EVENT = "nova:dev-event";

declare global {
  interface Window {
    __TAURI_INTERNALS__?: unknown;
    __TAURI__?: unknown;
  }
}

export function isTauriRuntime(): boolean {
  if (typeof window === "undefined") return false;
  return Boolean(
    window.__TAURI_INTERNALS__ ||
      window.__TAURI__ ||
      window.location.hostname === "tauri.localhost" ||
      window.location.protocol === "tauri:"
  );
}

type InvokeFn = <T = unknown>(cmd: string, args?: Record<string, unknown>) => Promise<T>;
type ListenFn = <T = unknown>(
  event: string,
  handler: (event: { payload: T }) => void
) => Promise<() => void>;

let cachedInvoke: InvokeFn | null = null;
let cachedListen: ListenFn | null = null;
let coreLoadPromise: Promise<InvokeFn | null> | null = null;
let eventLoadPromise: Promise<ListenFn | null> | null = null;
function createReloadSafeSeqBase(storageKey: string): number {
  const clockBase = Date.now() * 1000;
  if (typeof window === "undefined") return clockBase;
  try {
    const prev = Number(window.sessionStorage.getItem(storageKey) || "0");
    const next = Number.isFinite(prev) && prev >= clockBase ? prev + 1000 : clockBase;
    window.sessionStorage.setItem(storageKey, String(next));
    return next;
  } catch {
    return clockBase;
  }
}

let nextIslandRectSeq = createReloadSafeSeqBase("nova_island_rect_seq_base");
let nextIslandExpSeq = createReloadSafeSeqBase("nova_island_exp_seq_base");

function bumpSeq(current: number, storageKey: string): number {
  const next = current + 1;
  if (typeof window !== "undefined") {
    try {
      window.sessionStorage.setItem(storageKey, String(next));
    } catch {
      // ignore
    }
  }
  return next;
}

function getTauriInvoke(): Promise<InvokeFn | null> {
  if (cachedInvoke) return Promise.resolve(cachedInvoke);
  if (!isTauriRuntime()) return Promise.resolve(null);
  if (!coreLoadPromise) {
    coreLoadPromise = import("@tauri-apps/api/core")
      .then((m) => {
        cachedInvoke = m.invoke as InvokeFn;
        return cachedInvoke;
      })
      .catch(() => null);
  }
  return coreLoadPromise;
}

function getTauriListen(): Promise<ListenFn | null> {
  if (cachedListen) return Promise.resolve(cachedListen);
  if (!isTauriRuntime()) return Promise.resolve(null);
  if (!eventLoadPromise) {
    eventLoadPromise = import("@tauri-apps/api/event")
      .then((m) => {
        cachedListen = m.listen as ListenFn;
        return cachedListen;
      })
      .catch(() => null);
  }
  return eventLoadPromise;
}

if (typeof window !== "undefined" && isTauriRuntime()) {
  void getTauriInvoke();
  void getTauriListen();
}

export function getApiBase(): string {
  if (typeof window === "undefined") return "http://127.0.0.1:47920";
  const { protocol, hostname, port } = window.location;
  if (hostname === "tauri.localhost" || protocol === "tauri:") {
    return "http://127.0.0.1:47920";
  }
  if (port === "1420") {
    return "";
  }
  return `${protocol}//${hostname}:${port || "47920"}`;
}

let cachedAuthToken: string | null = null;
let pendingTokenPromise: Promise<string> | null = null;

async function resolveAuthToken(forceRefresh = false): Promise<string> {
  if (!forceRefresh && cachedAuthToken) return cachedAuthToken;
  if (typeof window === "undefined") return "";

  const urlToken = new URLSearchParams(window.location.search).get("token") ?? "";
  if (urlToken) {
    cachedAuthToken = urlToken;
    try {
      localStorage.setItem("nova_token", urlToken);
    } catch {}
    return urlToken;
  }

  if (isTauriRuntime()) {
    if (!pendingTokenPromise) {
      pendingTokenPromise = getTauriInvoke()
        .then((invoke) => (invoke ? invoke<string>("get_ipc_token") : ""))
        .then((tok) => {
          cachedAuthToken = tok || "";
          if (tok) {
            try {
              localStorage.setItem("nova_token", tok);
            } catch {}
          }
          return cachedAuthToken;
        })
        .catch(() => "")
        .finally(() => {
          pendingTokenPromise = null;
        });
    }
    const ipcTok = await pendingTokenPromise;
    if (ipcTok) return ipcTok;
  }

  try {
    const saved = localStorage.getItem("nova_token");
    if (saved) {
      cachedAuthToken = saved;
      return saved;
    }
  } catch {}

  return "";
}

async function getWsUrl(): Promise<string> {
  if (typeof window === "undefined") return "ws://127.0.0.1:47920/ws";
  const { protocol, hostname, port } = window.location;
  const token = await resolveAuthToken();
  const qs = token ? `?token=${encodeURIComponent(token)}` : "";

  if (hostname === "tauri.localhost" || protocol === "tauri:") {
    return `ws://127.0.0.1:47920/ws${qs}`;
  }
  const wsProto = protocol === "https:" ? "wss:" : "ws:";
  return `${wsProto}//${hostname}:${port || "47920"}/ws${qs}`;
}

async function postJson<T = Record<string, unknown>>(path: string, body: unknown): Promise<T> {
  let token = await resolveAuthToken();
  let res = await fetch(`${getApiBase()}${path}`, {
    method: "POST",
    headers: {
      "Content-Type": "application/json",
      ...(token ? { "X-Nova-Token": token } : {}),
    },
    body: JSON.stringify(body),
  });
  if (res.status === 401 && isTauriRuntime()) {
    token = await resolveAuthToken(true);
    res = await fetch(`${getApiBase()}${path}`, {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        ...(token ? { "X-Nova-Token": token } : {}),
      },
      body: JSON.stringify(body),
    });
  }
  return (await res.json()) as T;
}

async function getJson<T>(path: string): Promise<T> {
  let token = await resolveAuthToken();
  let res = await fetch(`${getApiBase()}${path}`, {
    headers: token ? { "X-Nova-Token": token } : undefined,
  });
  if (res.status === 401 && isTauriRuntime()) {
    token = await resolveAuthToken(true);
    res = await fetch(`${getApiBase()}${path}`, {
      headers: token ? { "X-Nova-Token": token } : undefined,
    });
  }
  if (!res.ok) {
    const payload = (await res.json().catch(() => null)) as { error?: string } | null;
    if (payload?.error) {
      throw new Error(payload.error);
    }
    throw new Error(`NOVA API ${path} failed with HTTP ${res.status}`);
  }
  return (await res.json()) as T;
}

export const novaApi = {
  fetchSnapshot: () => getJson<NovaSnapshot>("/api/snapshot"),
  getCalendarItems: () => getJson<{ ok: boolean; items: CalendarItem[] }>("/api/calendar"),
  saveCalendarItems: (items: CalendarItem[]) =>
    postJson<{ ok: boolean; error?: string }>("/api/calendar", { items }),

  getChatThreads: () => getJson<{ ok: boolean; threads: ChatThread[] }>("/api/chat/threads"),
  saveChatThreads: (threads: ChatThread[]) =>
    postJson<{ ok: boolean; error?: string }>("/api/chat/threads", { threads }),
  sendChatMessage: (payload: {
    threadId: string;
    provider: string;
    model?: string | null;
    effort?: string | null;
    personaId?: string;
    cliConversationId?: string | null;
    cliProvider?: string | null;
    messages: ChatMessage[];
    prompt: string;
    attachments: ChatAttachment[];
  }) =>
    postJson<{
      ok: boolean;
      runId?: string;
      messageId?: string;
      provider?: string;
      model?: string | null;
      error?: string;
    }>("/api/chat/send", payload),
  stopChatRun: (runId: string) =>
    postJson<{ ok: boolean; stopped?: boolean }>("/api/chat/stop", { runId }),
  getChatSecretsStatus: () =>
    getJson<{ ok: boolean; status: ChatSecretsStatus }>("/api/chat/secrets/status"),
  setChatSecret: (provider: string, apiKey: string) =>
    postJson<{ ok: boolean; status?: ChatSecretsStatus; error?: string }>("/api/chat/secrets", {
      provider,
      apiKey,
    }),
  testChatProvider: (payload: { provider: string; model?: string | null; baseUrl?: string | null }) =>
    postJson<{ ok: boolean; latencyMs?: number; message?: string; error?: string }>(
      "/api/chat/test",
      payload
    ),
  listLocalChatModels: (baseUrl?: string | null) =>
    postJson<{ ok: boolean; models?: string[]; error?: string }>("/api/chat/local-models", {
      baseUrl,
    }),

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
    postJson<{ ok: boolean; result?: SessionRewindResult; error?: string }>("/api/session/rewind", {
      conversationId,
      turnIndex,
      revertCode,
    }),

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
  saveSettings: (settings: NovaSettings) => postJson("/api/settings", settings),

  refreshAgentUsage: (provider: AgentProvider, force = false, background = false) =>
    postJson<{ ok: boolean; usage?: AgentUsageSnapshot; updatedAt?: string; error?: string }>(
      "/api/agent-usage/refresh",
      { provider, force, background }
    ),
  fetchAgentAccountsUsage: (provider: AgentProvider, force = false) =>
    postJson<{
      ok: boolean;
      supportsMultiAccount?: boolean;
      usageAvailable?: boolean;
      accounts?: AgentAccountUsageEntry[];
      error?: string;
    }>("/api/agent/accounts/usage", { provider, force }),
  addAgentAccount: (provider: AgentProvider, label: string) =>
    postJson<{ ok: boolean; profile?: AgentAccountProfile; error?: string }>(
      "/api/agent/accounts/add",
      { provider, label }
    ),
  selectAgentAccount: (provider: AgentProvider, accountId: string) =>
    postJson<{ ok: boolean; error?: string }>("/api/agent/accounts/select", {
      provider,
      accountId,
    }),
  renameAgentAccount: (provider: AgentProvider, accountId: string, label: string) =>
    postJson<{ ok: boolean; accountId?: string; label?: string; error?: string }>(
      "/api/agent/accounts/rename",
      { provider, accountId, label }
    ),
  removeAgentAccount: (provider: AgentProvider, accountId: string) =>
    postJson<{ ok: boolean; error?: string }>("/api/agent/accounts/remove", {
      provider,
      accountId,
    }),
  fetchAgentAccountStatus: (provider: AgentProvider, force = false) =>
    postJson<{
      ok: boolean;
      usageAvailable?: boolean;
      account?: AgentAccountUsageEntry;
      error?: string;
    }>("/api/agent/account/status", { provider, force }),
  logoutAgentAccount: (provider: AgentProvider, accountId?: string) =>
    postJson<{ ok: boolean; error?: string }>("/api/agent/accounts/logout", {
      provider,
      accountId,
    }),
  startAgentAccountLogin: (provider: AgentProvider, accountId?: string) =>
    postJson<{ ok: boolean; status?: CodexLoginStatus; error?: string }>(
      "/api/agent/accounts/login/start",
      { provider, accountId }
    ),
  getAgentAccountLoginStatus: (provider: AgentProvider) =>
    getJson<{ ok: boolean; status?: CodexLoginStatus; error?: string }>(
      `/api/agent/accounts/login/status?provider=${encodeURIComponent(provider)}`
    ),
  cancelAgentAccountLogin: (provider: AgentProvider) =>
    postJson<{ ok: boolean; cancelled?: boolean }>("/api/agent/accounts/login/cancel", {
      provider,
    }),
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
  openPastCliSession: (sessionId: string, workspacePath: string, title?: string, provider: AgentProvider = "agy") =>
    postJson<{ ok: boolean; session?: AgentSession; error?: string }>("/api/agent/sessions/open", {
      sessionId,
      workspacePath,
      title,
      provider,
    }),
  forkCliSession: (
    sessionId: string,
    workspacePath?: string,
    provider: AgentProvider = "agy"
  ) =>
    postJson<{ ok: boolean; session?: AgentSession; error?: string }>(
      "/api/agent/sessions/fork",
      { sessionId, workspacePath, provider }
    ),
  updatePastCliSessionMeta: (
    sessionId: string,
    patch: { customTitle?: string; pinned?: boolean }
  ) =>
    postJson<{ ok: boolean; meta?: ChatHistoryMeta; error?: string }>("/api/agent/sessions/meta", {
      sessionId,
      ...patch,
    }),
  deletePastCliSessions: (
    provider: AgentProvider,
    sessionIds: string[]
  ) =>
    postJson<{
      ok: boolean;
      deletedIds?: string[];
      failed?: { sessionId: string; error: string }[];
      error?: string;
    }>("/api/agent/sessions/delete", { provider, sessionIds }),
  searchWorkspaceFiles: (workspacePath: string, q: string, limit = 20) => {
    const qs = new URLSearchParams({
      workspacePath,
      q,
      limit: String(limit),
    });
    return getJson<{ ok: boolean; files?: string[]; error?: string }>(
      `/api/workspace/files?${qs.toString()}`
    );
  },
  getWorkspaceGitBranch: (workspacePath: string) =>
    getJson<{ ok: boolean; isGitRepo: boolean; branch?: string | null }>(
      `/api/workspace/git-branch?workspacePath=${encodeURIComponent(workspacePath)}`
    ),
  execWorkspaceShell: (workspacePath: string, command: string) =>
    postJson<{ ok: boolean; result?: InlineShellResult; error?: string }>("/api/workspace/exec", {
      workspacePath,
      command,
    }),
  getAgyAdminOverview: (workspacePath?: string) => {
    const qs = workspacePath ? `?workspacePath=${encodeURIComponent(workspacePath)}` : "";
    return getJson<{ ok: boolean; overview?: AgyAdminOverview; error?: string }>(
      `/api/agy/admin${qs}`
    );
  },
  getAgyWorkspaceSkills: (workspacePath?: string) => {
    const qs = workspacePath ? `?workspacePath=${encodeURIComponent(workspacePath)}` : "";
    return getJson<{ ok: boolean; skills?: SlashCommandItem[]; error?: string }>(
      `/api/agy/workspace-skills${qs}`
    );
  },
  mutateAgyPermissionRule: (
    action: "add" | "remove",
    list: "allow" | "ask" | "deny",
    rule: string,
    scope: "shared" | "cli" = "cli"
  ) =>
    postJson<{ ok: boolean; permissions?: AgyCliPermissionsConfig; error?: string }>(
      "/api/agy/permissions",
      { action, list, rule, scope }
    ),
  updateAgyCliSettings: (payload: {
    action:
      | "add_trusted"
      | "remove_trusted"
      | "set_telemetry"
      | "set_orchestrator"
      | "upsert_custom_model"
      | "remove_custom_model"
      | "set_cli_model"
      | "set_tui_prefs";
    path?: string;
    enabled?: boolean;
    orchestratorPlanner?: string | null;
    orchestratorExecutor?: string | null;
    customModel?: AgyCustomModelEntry;
    modelId?: string;
    cliModel?: string | null;
    colorScheme?: string | null;
    editorMode?: string | null;
  }) =>
    postJson<{ ok: boolean; permissions?: AgyCliPermissionsConfig; error?: string }>(
      "/api/agy/cli-settings",
      payload
    ),
  toggleAgyPlugin: (name: string, enable: boolean, workspacePath?: string) =>
    postJson<{ ok: boolean; overview?: AgyAdminOverview; error?: string }>(
      "/api/agy/plugin/toggle",
      { name, enable, workspacePath }
    ),
  manageAgyPlugin: (payload: {
    action: "install" | "uninstall" | "import" | "validate" | "link";
    target: string;
    marketplace?: string;
    workspacePath?: string;
  }) =>
    postJson<{ ok: boolean; output?: string; overview?: AgyAdminOverview; error?: string }>(
      "/api/agy/plugin/manage",
      payload
    ),
  manageAgyMcp: (payload: {
    action: "add" | "remove" | "enable" | "disable";
    name: string;
    commandOrUrl?: string;
    args?: string[];
    env?: string[];
    headers?: string[];
    workspacePath?: string;
  }) =>
    postJson<{ ok: boolean; overview?: AgyAdminOverview; error?: string }>(
      "/api/agy/mcp/manage",
      payload
    ),
  readAgyCustomizationFile: (filePath: string, workspacePath?: string) =>
    postJson<{ ok: boolean; content?: string; error?: string }>(
      "/api/agy/customization/read",
      { filePath, workspacePath }
    ),
  writeAgyCustomizationFile: (filePath: string, content: string, workspacePath?: string) =>
    postJson<{ ok: boolean; overview?: AgyAdminOverview; error?: string }>(
      "/api/agy/customization/write",
      { filePath, content, workspacePath }
    ),
  deleteAgyCustomizationFile: (filePath: string, workspacePath?: string) =>
    postJson<{ ok: boolean; overview?: AgyAdminOverview; error?: string }>(
      "/api/agy/customization/delete",
      { filePath, workspacePath }
    ),
  createAgySkill: (payload: {
    scope: "global" | "workspace";
    workspacePath?: string;
    name: string;
    description: string;
    body: string;
  }) =>
    postJson<{ ok: boolean; filePath?: string; overview?: AgyAdminOverview; error?: string }>(
      "/api/agy/skill/create",
      payload
    ),
  createAgyCustomAgent: (payload: {
    scope: "global" | "workspace";
    workspacePath?: string;
    name: string;
    description: string;
    body: string;
  }) =>
    postJson<{ ok: boolean; filePath?: string; overview?: AgyAdminOverview; error?: string }>(
      "/api/agy/agent/create",
      payload
    ),
  manageAgyConversations: (payload: {
    action: "compact" | "delete_backups" | "undo_compact" | "clean";
    olderThan?: string;
    keepRecent?: number;
    dryRun?: boolean;
    ids?: string[];
  }) =>
    postJson<{
      ok: boolean;
      output?: string;
      conversations?: AgyConversationStorageOverview;
      error?: string;
    }>("/api/agy/conversations/manage", payload),
  manageAgyRemoteControl: (payload: {
    action: "start" | "stop";
    name?: string;
    sessionScoped?: boolean;
  }) =>
    postJson<{
      ok: boolean;
      output?: string;
      remoteControl?: AgyRemoteControlStatus;
      error?: string;
    }>("/api/agy/remote-control", payload),
  runAgyUpdate: () =>
    postJson<{ ok: boolean; output?: string; version?: string | null; error?: string }>(
      "/api/agy/update",
      {}
    ),
  updateAgyDesktopPolicies: (patch: {
    permissionPreset?: string;
    autoExecutionPolicy?: string;
    enableTerminalSandbox?: boolean;
    nonWorkspaceFileAccessPolicy?: string;
    browserJsExecutionPolicy?: string;
    remoteControlEnabled?: boolean;
  }) =>
    postJson<{ ok: boolean; desktopPolicies?: AgyDesktopAppPolicies; error?: string }>(
      "/api/agy/desktop-policies",
      patch
    ),
  toggleAgyHookGroup: (name: string, enabled: boolean) =>
    postJson<{ ok: boolean; hookGroups?: AgyHookGroupEntry[]; error?: string }>(
      "/api/agy/hooks/toggle",
      { name, enabled }
    ),
  runAgyOps: (payload: {
    action: "changelog" | "install" | "mic_serve_start" | "mic_serve_stop" | "mic_serve_status";
    addr?: string;
  }) =>
    postJson<{
      ok: boolean;
      output?: string;
      micServe?: AgyMicServeStatus;
      error?: string;
    }>("/api/agy/ops", payload),
  askAgyBtw: (payload: {
    workspacePath?: string;
    conversationId?: string | null;
    question: string;
  }) => postJson<{ ok: boolean; answer?: string; error?: string }>("/api/agy/btw", payload),
  startAgyLogin: () =>
    postJson<{
      ok: boolean;
      status?: "awaiting_code" | "completed";
      authUrl?: string;
      message?: string;
      detectedEmail?: string | null;
      recycledWorkers?: number;
      activeSkipped?: number;
      overview?: AgyAdminOverview;
      error?: string;
    }>("/api/agy/login/start", {}),
  completeAgyLogin: (codeOrUrl: string) =>
    postJson<{
      ok: boolean;
      message?: string;
      detectedEmail?: string | null;
      recycledWorkers?: number;
      activeSkipped?: number;
      overview?: AgyAdminOverview;
      error?: string;
    }>("/api/agy/login/complete", { codeOrUrl }),
  cancelAgyLogin: () => postJson<{ ok: boolean; cancelled?: boolean }>("/api/agy/login/cancel", {}),
  resetAgyWorkers: () =>
    postJson<{
      ok: boolean;
      recycledWorkers?: number;
      activeSkipped?: number;
      error?: string;
    }>("/api/agy/workers/reset", {}),
  applyAntigravityHooks: (action: "install" | "uninstall") =>
    postJson<{ ok: boolean; backupPath?: string; error?: string }>("/api/hooks/antigravity", {
      action,
    }),
  getCodexHooks: () => getJson<{ ok: boolean; status?: import("../types").CodexHookStatus; error?: string }>("/api/codex/hooks"),
  setCodexHooks: (enabled: boolean) => postJson<{ ok: boolean; status?: import("../types").CodexHookStatus; error?: string }>("/api/codex/hooks", { enabled }),
  getClaudeAdmin: (workspacePath?: string) => {
    const qs = workspacePath ? `?workspacePath=${encodeURIComponent(workspacePath)}` : "";
    return getJson<{ ok: boolean; overview?: import("../types").ClaudeAdminOverview; error?: string }>(
      `/api/claude/admin${qs}`
    );
  },
  setClaudeHooks: (install: boolean) => postJson<{ ok: boolean; installed?: boolean; error?: string }>("/api/claude/admin", { install }),
  previewClaudeHooks: (install: boolean) => postJson<{ ok: boolean; diff?: string; error?: string }>("/api/claude/admin/hooks/preview", { install }),
  readClaudeCustomization: (payload: {
    kind: "skill" | "agent" | "rules";
    scope: "global" | "workspace";
    name?: string;
    workspacePath?: string;
  }) => postJson<{ ok: boolean; content?: string; error?: string }>("/api/claude/admin/customization/read", payload),
  writeClaudeCustomization: (payload: {
    kind: "skill" | "agent" | "rules";
    scope: "global" | "workspace";
    name?: string;
    content: string;
    workspacePath?: string;
  }) => postJson<{ ok: boolean; error?: string }>("/api/claude/admin/customization/write", payload),
  deleteClaudeCustomization: (payload: {
    kind: "skill" | "agent" | "rules";
    scope: "global" | "workspace";
    name?: string;
    workspacePath?: string;
  }) => postJson<{ ok: boolean; error?: string }>("/api/claude/admin/customization/delete", payload),
  saveClaudePermissions: (permissions: import("../types").ClaudePermissions) =>
    postJson<{ ok: boolean; error?: string }>("/api/claude/admin/permissions", permissions),
  manageClaudeMcp: (action: "add" | "remove", server?: import("../types").ClaudeMcpServer) =>
    postJson<{ ok: boolean; error?: string }>("/api/claude/admin/mcp", { action, server }),
  toggleClaudePlugin: (name: string, enabled: boolean) =>
    postJson<{ ok: boolean; error?: string }>("/api/claude/admin/plugin", { name, enabled }),
  deleteClaudeStorageSession: (sessionId: string) =>
    postJson<{ ok: boolean; error?: string }>("/api/claude/admin/storage/delete", { sessionId }),
  getCodexAdminOverview: (workspacePath?: string) => {
    const qs = workspacePath ? `?workspacePath=${encodeURIComponent(workspacePath)}` : "";
    return getJson<{ ok: boolean; overview?: import("../types").CodexAdminOverview; error?: string }>(
      `/api/codex/admin${qs}`
    );
  },
  readCodexCustomization: (payload: {
    kind: "skill" | "agent" | "rules";
    scope: "global" | "workspace";
    name?: string;
    workspacePath?: string;
  }) => postJson<{ ok: boolean; content?: string; error?: string }>("/api/codex/admin/customization/read", payload),
  writeCodexCustomization: (payload: {
    kind: "skill" | "agent" | "rules";
    scope: "global" | "workspace";
    name?: string;
    content: string;
    workspacePath?: string;
  }) => postJson<{ ok: boolean; error?: string }>("/api/codex/admin/customization/write", payload),
  deleteCodexCustomization: (payload: {
    kind: "skill" | "agent" | "rules";
    scope: "global" | "workspace";
    name?: string;
    workspacePath?: string;
  }) => postJson<{ ok: boolean; error?: string }>("/api/codex/admin/customization/delete", payload),
  saveCodexPermissions: (permissions: import("../types").CodexPermissions) =>
    postJson<{ ok: boolean; error?: string }>("/api/codex/admin/permissions", permissions),
  manageCodexMcp: (action: "add" | "remove", server?: import("../types").CodexMcpServer) =>
    postJson<{ ok: boolean; error?: string }>("/api/codex/admin/mcp", { action, server }),
  toggleCodexPlugin: (name: string, enabled: boolean) =>
    postJson<{ ok: boolean; error?: string }>("/api/codex/admin/plugin", { name, enabled }),
  deleteCodexStorageSession: (sessionId: string) =>
    postJson<{ ok: boolean; error?: string }>("/api/codex/admin/storage/delete", { sessionId }),

  captureScreenSnip: () =>
    postJson<{ ok: boolean; dataUrl?: string; error?: string }>("/api/context/snip", {}),
  captureVisionSnip: () =>
    postJson<{
      ok: boolean;
      cancelled?: boolean;
      dataUrl?: string;
      name?: string;
      savedPath?: string | null;
      error?: string;
    }>("/api/context/vision-snip", {}),
  readClipboardImage: () =>
    postJson<{ ok: boolean; dataUrl?: string; name?: string; error?: string }>(
      "/api/context/clipboard-image",
      {}
    ),
  readClipboardText: () =>
    postJson<{ ok: boolean; text?: string | null; error?: string }>(
      "/api/context/clipboard-text",
      {}
    ),
  copyToClipboard: (text: string) => postJson("/api/context/clipboard-copy", { text }),

  fetchShelfItems: () =>
    getJson<{ ok: boolean; items: ShelfItem[] }>("/api/shelf"),
  shelfAdd: (payload: {
    section: ShelfSection;
    kind: "text" | "image" | "file";
    title?: string;
    textContent?: string;
    mimeType?: string;
    dataUrl?: string;
    source?: string;
    pinned?: boolean;
  }) => postJson<{ ok: boolean; item?: ShelfItem; error?: string }>("/api/shelf/add", payload),
  shelfPin: (id: string, pinned: boolean) =>
    postJson<{ ok: boolean; items?: ShelfItem[]; error?: string }>("/api/shelf/pin", {
      id,
      pinned,
    }),
  shelfDelete: (id: string) =>
    postJson<{ ok: boolean; items?: ShelfItem[]; error?: string }>("/api/shelf/delete", { id }),
  shelfClear: (section?: ShelfSection) =>
    postJson<{ ok: boolean; items?: ShelfItem[]; error?: string }>("/api/shelf/clear", {
      section,
    }),
  shelfCopy: (id: string) =>
    postJson<{ ok: boolean; error?: string }>("/api/shelf/copy", { id }),
  shelfCopyMany: (ids: string[]) =>
    postJson<{ ok: boolean; count?: number; error?: string }>("/api/shelf/copy-many", { ids }),
  shelfReveal: (id: string) =>
    postJson<{ ok: boolean; error?: string }>("/api/shelf/reveal", { id }),

  fetchDevRuntime: (workspacePath?: string, workspacePaths: string[] = []) =>
    postJson<{ ok: boolean; runtime?: DevRuntimeOverview; error?: string }>("/api/dev/runtime", {
      workspacePath,
      workspacePaths,
    }),
  killDevProcess: (pid: number) =>
    postJson<{ ok: boolean; error?: string }>("/api/dev/runtime/kill", { pid }),
  startDevScript: (workspacePath: string, scriptId: string) =>
    postJson<{ ok: boolean; task?: DevManagedTask; error?: string }>(
      "/api/dev/runtime/script/start",
      { workspacePath, scriptId }
    ),
  stopDevScript: (taskId: string) =>
    postJson<{ ok: boolean; error?: string }>("/api/dev/runtime/script/stop", { taskId }),
  fetchDevScriptLogs: (taskId: string) =>
    getJson<{ ok: boolean; task?: DevManagedTask; error?: string }>(
      `/api/dev/runtime/script/logs?taskId=${encodeURIComponent(taskId)}`
    ),
  runDockerAction: (containerId: string, action: "start" | "stop" | "restart" | "logs") =>
    postJson<{ ok: boolean; output?: string; error?: string }>(
      "/api/dev/runtime/docker/action",
      { containerId, action }
    ),
  fetchDevGitStatus: (workspacePaths: string[] = []) =>
    postJson<{ ok: boolean; repos?: DevGitRepoStatus[]; error?: string }>("/api/dev/git/status", {
      workspacePaths,
    }),
  fetchDevGitDiff: (workspacePath: string, filePath?: string) =>
    postJson<{ ok: boolean; diff?: string; error?: string }>("/api/dev/git/diff", {
      workspacePath,
      filePath,
    }),
  fetchDevGitFetch: (workspacePath: string) =>
    postJson<{ ok: boolean; message?: string; error?: string }>("/api/dev/git/fetch", {
      workspacePath,
    }),
  pruneDevGitWorktree: (workspacePath: string, worktreePath?: string) =>
    postJson<{ ok: boolean; message?: string; error?: string }>(
      "/api/dev/git/worktree/prune",
      { workspacePath, worktreePath }
    ),
  openInExplorer: (path: string, selectFile = false) =>
    postJson<{ ok: boolean; error?: string }>("/api/dev/git/open-explorer", {
      path,
      selectFile,
    }),
  fetchDevGhOverview: (workspacePath: string) =>
    postJson<{ ok: boolean; gh?: DevGhOverview; error?: string }>("/api/dev/gh/overview", {
      workspacePath,
    }),
  fetchDevGhRunLog: (workspacePath: string, runId: number) =>
    postJson<{ ok: boolean; log?: string; error?: string }>("/api/dev/gh/run-log", {
      workspacePath,
      runId,
    }),

  focusSessionWindow: (conversationId: string) =>
    postJson("/api/workspace/focus", { conversationId }),
  openInEditor: (filePath: string, line?: number, editor?: string, workspacePath?: string) =>
    postJson("/api/workspace/open-editor", { filePath, line, editor, workspacePath }),
  launchSession: (workspacePath: string, agentCli: string, initialPrompt?: string) =>
    postJson("/api/workspace/launch", { workspacePath, agentCli, initialPrompt }),
  openExternalUrl: (url: string) => postJson("/api/workspace/open-url", { url }),

  setIslandExpanded: async (expanded: boolean) => {
    if (!isTauriRuntime()) return;
    nextIslandExpSeq = bumpSeq(nextIslandExpSeq, "nova_island_exp_seq_base");
    const seq = nextIslandExpSeq;
    try {
      const invoke = cachedInvoke ?? (await getTauriInvoke());
      if (invoke) {
        await invoke("set_island_expanded", { expanded, seq });
      }
    } catch {
      // ignore
    }
  },
  setIslandRect: (
    x: number,
    y: number,
    w: number,
    h: number,
    extraRects?: Array<{ x: number; y: number; w: number; h: number }>,
    expanded?: boolean
  ): void => {
    if (!isTauriRuntime()) return;
    nextIslandRectSeq = bumpSeq(nextIslandRectSeq, "nova_island_rect_seq_base");
    const seq = nextIslandRectSeq;
    const args = { x, y, w, h, expanded, extraRects: extraRects ?? [], seq };
    if (cachedInvoke) {
      void cachedInvoke("set_island_rect", args).catch(() => {});
      return;
    }
    void getTauriInvoke().then((invoke) => {
      if (invoke) void invoke("set_island_rect", args).catch(() => {});
    });
  },
  onIslandPointer: async (
    handler: (payload: {
      inside: boolean;
      on_main?: boolean;
      fullscreen?: boolean;
      x: number;
      y: number;
      proximity?: number;
    }) => void
  ): Promise<() => void> => {
    if (!isTauriRuntime()) return () => {};
    try {
      const listen = cachedListen ?? (await getTauriListen());
      if (!listen) return () => {};
      const unlisten = await listen<{
        inside: boolean;
        on_main?: boolean;
        fullscreen?: boolean;
        x: number;
        y: number;
        proximity?: number;
      }>("nova-island-pointer", (ev) => handler(ev.payload));
      return unlisten;
    } catch {
      return () => {};
    }
  },
  setIslandPassthrough: async (ignore: boolean) => {
    if (!isTauriRuntime()) return;
    try {
      const invoke = cachedInvoke ?? (await getTauriInvoke());
      if (invoke) await invoke("set_island_passthrough", { ignore });
    } catch {
      // ignore
    }
  },
  focusIslandWindow: async () => {
    if (!isTauriRuntime()) return;
    try {
      const invoke = cachedInvoke ?? (await getTauriInvoke());
      if (invoke) await invoke("focus_island_window");
    } catch {
      // ignore
    }
  },
  revealIslandWindow: async () => {
    if (!isTauriRuntime()) return;
    try {
      const invoke = cachedInvoke ?? (await getTauriInvoke());
      if (invoke) await invoke("reveal_island_window");
    } catch {
      // ignore
    }
  },
  openHubWindow: async (
    section?: "general" | "agents" | "chat" | "calendar" | "focus" | "agy_workspace" | "hooks"
  ) => {
    if (section) {
      try {
        localStorage.setItem(
          "nova_hub_target_section",
          JSON.stringify({ section, ts: Date.now() })
        );
      } catch {
        // ignore storage errors
      }
    }
    if (isTauriRuntime()) {
      try {
        const invoke = cachedInvoke ?? (await getTauriInvoke());
        if (invoke) {
          await invoke("show_hub_window");
          window.dispatchEvent(new CustomEvent(NOVA_ISLAND_FOLD_EVENT));
          return;
        }
      } catch {
        // fallback below
      }
    }
    window.open("/?surface=hub", "_blank");
    window.dispatchEvent(new CustomEvent(NOVA_ISLAND_FOLD_EVENT));
  },
};

export function connectNovaRealtime(handlers: {
  onSnapshot: (snap: NovaSnapshot) => void;
}) {
  let ws: WebSocket | null = null;
  let closed = false;
  let retryTimer: number | undefined;
  let soundEnabledRef = true;

  const connect = async () => {
    if (closed) return;
    try {
      const wsUrl = await getWsUrl();
      if (closed) return;
      ws = new WebSocket(wsUrl);
      ws.onmessage = (ev) => {
        try {
          const msg = JSON.parse(ev.data as string);
          if (msg.type === "snapshot" && msg.data) {
            const snap = msg.data as NovaSnapshot;
            soundEnabledRef = snap.settings.soundEnabled;
            handlers.onSnapshot(snap);
            if (msg.sound) {
              playNovaCue(msg.sound as SoundCue, soundEnabledRef);
            }
          } else if (msg.type === "chat_stream") {
            window.dispatchEvent(
              new CustomEvent<ChatStreamEvent>(NOVA_CHAT_STREAM_EVENT, {
                detail: msg as ChatStreamEvent,
              })
            );
          } else if (msg.type === "shelf_updated") {
            window.dispatchEvent(new CustomEvent(NOVA_SHELF_UPDATED_EVENT));
          } else if (msg.type === "dev_event" && msg.event) {
            window.dispatchEvent(
              new CustomEvent(NOVA_DEV_EVENT, { detail: msg.event })
            );
          }
        } catch {
          // ignore malformed frame
        }
      };
      ws.onclose = () => {
        if (!closed) {
          retryTimer = window.setTimeout(connect, 1500);
        }
      };
    } catch {
      retryTimer = window.setTimeout(connect, 2000);
    }
  };

  connect();

  return () => {
    closed = true;
    if (retryTimer) window.clearTimeout(retryTimer);
    ws?.close();
  };
}
