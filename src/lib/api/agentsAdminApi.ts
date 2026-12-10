import {
  AgentAccountProfile,
  AgentAccountUsageEntry,
  AgentProvider,
  AgentUsageSnapshot,
  AgyAdminOverview,
  AgyCliPermissionsConfig,
  AgyConversationStorageOverview,
  AgyCustomModelEntry,
  AgyDesktopAppPolicies,
  AgyHookGroupEntry,
  AgyMicServeStatus,
  AgyRemoteControlStatus,
  ClaudeAdminOverview,
  ClaudeMcpServer,
  ClaudePermissions,
  CodexAdminOverview,
  CodexHookStatus,
  CodexLoginStatus,
  CodexMcpServer,
  CodexPermissions,
} from "../../types";
import { getJson, postJson } from "./transport";

type CustomReqBase = {
  kind: "skill" | "agent" | "rules";
  scope: "global" | "workspace";
  name?: string;
  workspacePath?: string;
};

export const agentsAdminApi = {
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

  getAgyAdminOverview: (workspacePath?: string) => {
    const qs = workspacePath ? `?workspacePath=${encodeURIComponent(workspacePath)}` : "";
    return getJson<{ ok: boolean; overview?: AgyAdminOverview; error?: string }>(
      `/api/agy/admin${qs}`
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
  cancelAgyLogin: () =>
    postJson<{ ok: boolean; cancelled?: boolean }>("/api/agy/login/cancel", {}),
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

  getCodexHooks: () =>
    getJson<{ ok: boolean; status?: CodexHookStatus; error?: string }>("/api/codex/hooks"),
  setCodexHooks: (enabled: boolean) =>
    postJson<{ ok: boolean; status?: CodexHookStatus; error?: string }>("/api/codex/hooks", {
      enabled,
    }),

  getClaudeAdmin: (workspacePath?: string) => {
    const qs = workspacePath ? `?workspacePath=${encodeURIComponent(workspacePath)}` : "";
    return getJson<{ ok: boolean; overview?: ClaudeAdminOverview; error?: string }>(
      `/api/claude/admin${qs}`
    );
  },
  setClaudeHooks: (install: boolean) =>
    postJson<{ ok: boolean; installed?: boolean; error?: string }>("/api/claude/admin", {
      install,
    }),
  previewClaudeHooks: (install: boolean) =>
    postJson<{ ok: boolean; diff?: string; error?: string }>("/api/claude/admin/hooks/preview", {
      install,
    }),
  readClaudeCustomization: (payload: CustomReqBase) =>
    postJson<{ ok: boolean; content?: string; error?: string }>(
      "/api/claude/admin/customization/read",
      payload
    ),
  writeClaudeCustomization: (payload: CustomReqBase & { content: string }) =>
    postJson<{ ok: boolean; error?: string }>("/api/claude/admin/customization/write", payload),
  deleteClaudeCustomization: (payload: CustomReqBase) =>
    postJson<{ ok: boolean; error?: string }>("/api/claude/admin/customization/delete", payload),
  saveClaudePermissions: (permissions: ClaudePermissions) =>
    postJson<{ ok: boolean; error?: string }>("/api/claude/admin/permissions", permissions),
  manageClaudeMcp: (action: "add" | "remove", server?: ClaudeMcpServer) =>
    postJson<{ ok: boolean; error?: string }>("/api/claude/admin/mcp", { action, server }),
  toggleClaudePlugin: (name: string, enabled: boolean) =>
    postJson<{ ok: boolean; error?: string }>("/api/claude/admin/plugin", { name, enabled }),
  deleteClaudeStorageSession: (sessionId: string) =>
    postJson<{ ok: boolean; error?: string }>("/api/claude/admin/storage/delete", { sessionId }),

  getCodexAdminOverview: (workspacePath?: string) => {
    const qs = workspacePath ? `?workspacePath=${encodeURIComponent(workspacePath)}` : "";
    return getJson<{ ok: boolean; overview?: CodexAdminOverview; error?: string }>(
      `/api/codex/admin${qs}`
    );
  },
  readCodexCustomization: (payload: CustomReqBase) =>
    postJson<{ ok: boolean; content?: string; error?: string }>(
      "/api/codex/admin/customization/read",
      payload
    ),
  writeCodexCustomization: (payload: CustomReqBase & { content: string }) =>
    postJson<{ ok: boolean; error?: string }>("/api/codex/admin/customization/write", payload),
  deleteCodexCustomization: (payload: CustomReqBase) =>
    postJson<{ ok: boolean; error?: string }>("/api/codex/admin/customization/delete", payload),
  saveCodexPermissions: (permissions: CodexPermissions) =>
    postJson<{ ok: boolean; error?: string }>("/api/codex/admin/permissions", permissions),
  manageCodexMcp: (action: "add" | "remove", server?: CodexMcpServer) =>
    postJson<{ ok: boolean; error?: string }>("/api/codex/admin/mcp", { action, server }),
  toggleCodexPlugin: (name: string, enabled: boolean) =>
    postJson<{ ok: boolean; error?: string }>("/api/codex/admin/plugin", { name, enabled }),
  deleteCodexStorageSession: (sessionId: string) =>
    postJson<{ ok: boolean; error?: string }>("/api/codex/admin/storage/delete", { sessionId }),
};
