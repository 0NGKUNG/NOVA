export interface ProcessAncestor {
  pid: number;
  name: string;
}

export type AgyPermissionPreset = "auto" | "accept-edits" | "default" | "plan" | "full_access";
export type AgentProvider = "agy" | "codex_cli" | "claude_cli";
export type AgentModelMode = "cli_default" | "last_used" | "pinned";

export interface AgentAccountProfile {
  id: string;
  label: string;
  codexHome?: string | null;
  claudeConfigDir?: string | null;
  email?: string | null;
  planType?: string | null;
  workspaceName?: string | null;
}

export interface AgentDefaultConfig {
  enabled: boolean;
  defaultModelMode: AgentModelMode;
  defaultModel?: string | null;
  defaultEffort?: string | null;
  defaultPermission?: string | null;
  defaultServiceTier?: string | null;
  orchestratorPlanner?: string | null;
  orchestratorExecutor?: string | null;
  lastUsedModel?: string | null;
  lastUsedEffort?: string | null;
  lastUsedPermission?: string | null;
  lastUsedServiceTier?: string | null;
  lastUsedOrchestratorPlanner?: string | null;
  lastUsedOrchestratorExecutor?: string | null;
  sandboxEnabled?: boolean;
  customAgent?: string | null;
  activeAccountId?: string | null;
  defaultAccountLabel?: string | null;
  accounts?: AgentAccountProfile[];
}

export interface AgentCapabilities {
  persistentStream: boolean;
  resume: boolean;
  modelSelection: boolean;
  effortSelection: boolean;
  ideHookObservation: boolean;
  imageAttachments: boolean;
  usageTracking: boolean;
}

export interface AgentServiceTierOption {
  id: string;
  name: string;
  description?: string | null;
}

export interface AgentOrchestratorRoleOption {
  id: string;
  name: string;
  supportedEfforts: string[];
  defaultEffort?: string | null;
}

export interface AgentOrchestratorConfig {
  planners: AgentOrchestratorRoleOption[];
  executors: AgentOrchestratorRoleOption[];
  defaultPlanner?: string | null;
  defaultExecutor?: string | null;
  cliPlanner?: string | null;
  cliExecutor?: string | null;
}

export interface AgentModelOption {
  id: string;
  name: string;
  hint?: string | null;
  supportedEfforts: string[];
  defaultEffort?: string | null;
  effortInSlug?: boolean;
  serviceTiers?: AgentServiceTierOption[];
  defaultServiceTier?: string | null;
  orchestrator?: AgentOrchestratorConfig | null;
}

export interface AgentPermissionOption {
  id: string;
  label: string;
  hint: string;
}

export interface SlashCommandItem {
  name: string;
  description: string;
}

export interface ChatHistoryMeta {
  customTitle?: string | null;
  pinned: boolean;
  pinnedAt?: string | null;
}

export interface PastCliSession {
  sessionId: string;
  cwd: string;
  workspaceName?: string;
  title: string;
  originalTitle?: string | null;
  customTitle?: string | null;
  updatedAt: string;
  alreadyOpen?: boolean;
  pinned?: boolean;
  pinnedAt?: string | null;
}

export interface CodexHookStatus {
  configPath: string;
  hookBinaryPath: string;
  hookBinaryExists: boolean;
  installed: boolean;
  canInstall: boolean;
  currentNotify: string[];
  desktopAppDetected: boolean;
  desktopConfigPaths: string[];
}

export interface CodexAdminEntry {
  name: string;
  path: string;
  scope: "global" | "workspace" | string;
  sizeBytes: number;
  modified?: string | null;
  enabled?: boolean | null;
  customizationName?: string | null;
  sessionId?: string | null;
}

export interface CodexPermissions {
  sandboxMode: string;
  approvalPolicy: string;
  trustedDirs: string[];
}

export interface CodexMcpServer {
  name: string;
  transport: "stdio" | "http" | string;
  command?: string | null;
  url?: string | null;
  args: string[];
}

export interface CodexStorage {
  count: number;
  totalBytes: number;
  items: CodexAdminEntry[];
}

export interface CodexAdminOverview {
  home: string;
  configPath: string;
  workspacePath?: string | null;
  permissions: CodexPermissions;
  plugins: CodexAdminEntry[];
  skills: CodexAdminEntry[];
  agents: CodexAdminEntry[];
  rules: CodexAdminEntry[];
  mcpServers: CodexMcpServer[];
  storage: CodexStorage;
  desktopAppDetected: boolean;
  desktopConfigPaths: string[];
}

export interface ClaudeAdminEntry {
  name: string;
  path: string;
  scope: "global" | "workspace" | string;
  sizeBytes: number;
  modified?: string | null;
  enabled?: boolean | null;
  customizationName?: string | null;
  sessionId?: string | null;
}

export interface ClaudePermissions {
  defaultMode: string;
  allow: string[];
  ask: string[];
  deny: string[];
}

export interface ClaudeMcpServer {
  name: string;
  transport: "stdio" | "http" | string;
  command?: string | null;
  url?: string | null;
  args: string[];
}

export interface ClaudeStorage {
  count: number;
  totalBytes: number;
  items: ClaudeAdminEntry[];
}

export interface ClaudeAdminOverview {
  home: string;
  configDir: string;
  workspacePath?: string | null;
  settingsPath: string;
  settingsExists: boolean;
  authenticated: boolean | null;
  desktopAppDetected: boolean;
  desktopConfigPaths: string[];
  hookBinaryPath?: string | null;
  hookBinaryExists: boolean;
  hooksInstalled: boolean;
  backupFiles: string[];
  skills: ClaudeAdminEntry[];
  agents: ClaudeAdminEntry[];
  rules: ClaudeAdminEntry[];
  plugins: ClaudeAdminEntry[];
  mcpServers: ClaudeMcpServer[];
  permissions: ClaudePermissions;
  storage: ClaudeStorage;
}

export interface AgentDescriptor {
  id: AgentProvider;
  displayName: string;
  shortName: string;
  iconPath: string;
  available: boolean;
  cliPath?: string | null;
  capabilities: AgentCapabilities;
  models: AgentModelOption[];
  permissionPresets: AgentPermissionOption[];
  defaultPermissionPreset: string;
  availableCommands?: SlashCommandItem[];
  customAgents?: string[];
  accountTier?: string | null;
  cliVersion?: string | null;
}

export interface InlineShellResult {
  exitCode: number;
  stdout: string;
  stderr: string;
  durationMs: number;
  timedOut: boolean;
}

export interface AgyPluginAuthProvider {
  provider: string;
  authType: string;
  clis: string[];
  domains: string[];
}

export interface AgyPluginEntry {
  name: string;
  enabled: boolean;
  version: string;
  source: string;
  path?: string;
  isBuiltin?: boolean;
  skills: string[];
  mcpServers: string[];
  agents: string[];
  rules?: string[];
  authProviders?: AgyPluginAuthProvider[];
}

export interface AgyCustomModelEntry {
  id: string;
  name?: string | null;
  url?: string | null;
  apiKeyEnv?: string | null;
  thinkingLevel?: string | null;
}

export interface AgyMcpServerEntry {
  name: string;
  source: string;
  enabled: boolean;
  command?: string | null;
  url?: string | null;
  args?: string[];
  envKeys?: string[];
  headerKeys?: string[];
  managedByPlugin: boolean;
}

export interface AgyCliPermissionsConfig {
  settingsPath: string;
  allow: string[];
  ask: string[];
  deny: string[];
  trustedWorkspaces?: string[];
  cliModel?: string | null;
  enableTelemetry?: boolean | null;
  orchestratorPlanner?: string | null;
  orchestratorExecutor?: string | null;
  sharedConfigPath?: string;
  sharedAllow?: string[];
  sharedAsk?: string[];
  sharedDeny?: string[];
  customModels?: AgyCustomModelEntry[];
  colorScheme?: string | null;
  editorMode?: string | null;
}

export interface AgySkillEntry {
  name: string;
  description: string;
  scope: "global" | "workspace" | "plugin" | "builtin" | string;
  sourceLabel: string;
  filePath: string;
  editable: boolean;
}

export interface AgyCustomAgentEntry {
  name: string;
  description: string;
  scope: "global" | "workspace" | "plugin" | string;
  filePath: string;
  editable: boolean;
}

export interface AgyRuleFileEntry {
  id: string;
  label: string;
  scope: "global" | "workspace" | string;
  filePath: string;
  exists: boolean;
  lineCount: number;
  preview: string;
  description?: string | null;
}

export interface AgyConversationStorageItem {
  id: string;
  size: string;
  modified: string;
  status: string;
  title: string;
}

export interface AgyConversationStorageOverview {
  count: number;
  totalSize: string;
  items: AgyConversationStorageItem[];
}

export interface AgyRemoteControlStatus {
  registered: boolean;
  running: boolean;
  statusText: string;
  instanceName?: string | null;
}

export interface AgyDesktopProjectPolicy {
  id: string;
  name: string;
  folderPath?: string | null;
  permissionPreset?: string | null;
  sandboxEnabled?: boolean | null;
  fileAccessPolicy?: string | null;
  internetAccessPolicy?: string | null;
}

export interface AgyDesktopAppPolicies {
  configPath: string;
  permissionPreset: string;
  autoExecutionPolicy?: string | null;
  enableTerminalSandbox?: boolean | null;
  nonWorkspaceFileAccessPolicy?: string | null;
  browserJsExecutionPolicy?: string | null;
  remoteControlEnabled?: boolean | null;
  globalAllowGrants: string[];
  globalDenyGrants: string[];
  projects: AgyDesktopProjectPolicy[];
}

export interface AgySidecarEntry {
  id: string;
  plugin: string;
  projectId?: string | null;
  schemaVersion?: number | null;
}

export interface AgyHookGroupEntry {
  name: string;
  enabled: boolean;
  events: string[];
  isNova?: boolean;
}

export interface AgyMicServeStatus {
  running: boolean;
  addr: string;
  pid?: number | null;
}

export interface AgyAdminOverview {
  cliAvailable: boolean;
  cliVersion?: string | null;
  accountTier?: string | null;
  workspacePath?: string | null;
  customAgents: string[];
  customAgentEntries?: AgyCustomAgentEntry[];
  plugins: AgyPluginEntry[];
  skills?: AgySkillEntry[];
  rules?: AgyRuleFileEntry[];
  mcpServers: AgyMcpServerEntry[];
  permissions: AgyCliPermissionsConfig;
  conversations?: AgyConversationStorageOverview;
  remoteControl?: AgyRemoteControlStatus;
  desktopPolicies?: AgyDesktopAppPolicies;
  sidecars?: AgySidecarEntry[];
  hookGroups?: AgyHookGroupEntry[];
  micServe?: AgyMicServeStatus;
  mcpConfigPath?: string;
  hooksJsonPath?: string;
}

export type CalendarWeekStart = "monday" | "sunday";
export type TimeFormat = "24h" | "12h";

export interface CalendarRepeatSlot {
  days: number[]; // 0=Sun..6=Sat
  start: string;
  end: string;
  note: string;
}

export interface CalendarItem {
  id: string;
  title: string;
  color: string;
  gcal: boolean;
  date?: string | null; // "YYYY-MM-DD" for dated one-off items
  start?: string;
  end?: string;
  note?: string;
  tag?: string | null;
  slots?: CalendarRepeatSlot[];
  doneDates: Record<string, boolean>;
}

export type ChatProviderId =
  | "cli_agy"
  | "cli_codex"
  | "cli_claude"
  | "gemini"
  | "openai"
  | "anthropic"
  | "groq"
  | "openrouter"
  | "ollama";

export interface ChatPersonaPreset {
  id: string;
  name: string;
  description: string;
  systemPrompt: string;
  builtIn?: boolean;
}

export interface ChatProviderConfig {
  model?: string | null;
  baseUrl?: string | null;
}

export interface ChatSettings {
  defaultProvider: ChatProviderId;
  defaultModel?: string | null;
  activePersonaId: string;
  systemPrompt: string;
  personas: ChatPersonaPreset[];
  temperature: number;
  defaultTemporaryMode: boolean;
  enterToSend: boolean;
  providers: Record<string, ChatProviderConfig>;
}

export interface ChatAttachment {
  id: string;
  name: string;
  dataUrl: string;
  kind?: "image" | "text" | "file";
  mimeType?: string;
  size?: number;
  textContent?: string;
}

export interface FileAttachmentPayload {
  name: string;
  kind: "text" | "file";
  mimeType?: string;
  size?: number;
  dataUrl?: string;
  textContent?: string;
}

export interface ChatMessage {
  id: string;
  role: "user" | "assistant";
  content: string;
  reasoning?: string | null;
  attachments: ChatAttachment[];
  provider?: ChatProviderId | string | null;
  model?: string | null;
  createdAt: string;
  error?: string | null;
}

export interface ChatThread {
  id: string;
  title: string;
  createdAt: string;
  updatedAt: string;
  pinned: boolean;
  ephemeral: boolean;
  provider: ChatProviderId;
  model?: string | null;
  effort?: string | null;
  personaId: string;
  cliConversationId?: string | null;
  cliProvider?: string | null;
  messages: ChatMessage[];
}

export interface ChatSecretsStatus {
  configured: Record<string, boolean>;
  masked: Record<string, string | null>;
}

export interface ChatStreamEvent {
  type: "chat_stream";
  event: "start" | "delta" | "reasoning" | "done" | "error";
  runId: string;
  threadId: string;
  messageId: string;
  provider?: string;
  model?: string | null;
  delta?: string;
  text?: string;
  content?: string;
  reasoning?: string | null;
  cliConversationId?: string | null;
  error?: string;
}

export interface NovaSettings {
  islandCollapseDelayMs?: number;
  suppressFullscreen: boolean;
  soundEnabled: boolean;
  appCompletionSoundEnabled?: boolean;
  showAppActivityInPill?: boolean;
  autoApproveSafeReads: boolean;
  agyApproveInIsland: boolean;
  defaultAgentProvider?: AgentProvider | "last_used" | string;
  lastUsedAgentProvider?: string | null;
  agentConfigs?: Record<string, AgentDefaultConfig>;
  calendarWeekStart?: CalendarWeekStart;
  calendarTags?: string[];
  calendarDotTags?: string[];
  calendarReminderMinutes?: number;
  focusMinutes?: number;
  focusShortBreakMinutes?: number;
  focusLongBreakMinutes?: number;
  timeFormat?: TimeFormat;
  hideInScreenShares?: boolean;
  autoKeepAwake?: boolean;
  shelfClipboardMonitor?: boolean;
  chat?: ChatSettings;
}

export interface RiskAssessment {
  level: "safe" | "low" | "medium" | "high" | "critical";
  score: number;
  reasons: string[];
  tags: string[];
  suggestedRulePattern?: string | null;
}

export interface FileDiffPreview {
  filePath: string;
  addedLines: number;
  removedLines: number;
  unifiedDiff: string;
  timestamp: string;
  startLine?: number | null;
  undoTarget?: string | null;
  undoReplacement?: string | null;
  reverted?: boolean;
}

export interface SessionStep {
  id: string;
  callId?: string | null;
  stepIdx?: number | null;
  event: string;
  toolName?: string | null;
  summary: string;
  detail?: string | null;
  verb?: string;
  filePath?: string | null;
  lineRange?: string | null;
  startLine?: number | null;
  addedLines?: number | null;
  removedLines?: number | null;
  unifiedDiff?: string | null;
  status: "running" | "done" | "error" | "waiting";
  timestamp: string;
}

export interface PlanStepItem {
  title: string;
  status: "pending" | "in_progress" | "done" | "skipped" | "failed" | string;
}

export interface FocusGroup {
  id: string;
  title: string;
  explicitFocus?: boolean;
  preText?: string | null;
  startedAt: string;
  endedAt?: string | null;
  steps: SessionStep[];
}

export interface SubagentNode {
  id: string;
  role: string;
  status: string;
  startedAt: string;
}

export interface QuestionItem {
  question: string;
  options: string[];
  isMultiSelect?: boolean;
}

export interface QuestionExchange {
  id: string;
  questions: QuestionItem[];
  answers: string[];
  skipped?: boolean;
  timestamp: string;
}

export interface SessionArtifact {
  path: string;
  fileName: string;
  summary: string;
  userFacing?: boolean;
  requestFeedback?: boolean;
  updatedAt: string;
}

export interface PendingQuestion {
  id: string;
  conversationId: string;
  agent: string;
  workspacePath: string;
  workspaceName: string;
  gitBranch?: string | null;
  questions: QuestionItem[];
  createdAt: string;
  expiresInSec: number;
  isHeadlessCli?: boolean;
}

export interface TurnCheckpoint {
  gitTree?: string | null;
  preDirtyPaths?: string[];
  capturedAt: string;
}

export interface SessionRewindPreview {
  turnIndex: number;
  turnId: string;
  userPrompt: string;
  droppedTurnsCount: number;
  canRevertCode: boolean;
  codeRevertMethod: "git_checkpoint" | "diff_replay" | "none" | string;
  filesToRevert: string[];
  filesToDelete: string[];
  warning?: string | null;
}

export interface SessionRewindResult {
  conversationId: string;
  restoredPrompt: string;
  remainingTurns: number;
  revertedFiles: string[];
  deletedFiles: string[];
  skippedFiles: string[];
  message: string;
}

export interface SessionTurn {
  id: string;
  userPrompt: string;
  assistantOutput?: string | null;
  thinking?: string | null;
  modelName?: string | null;
  toolCallsCount?: number;
  filesTouchedCount?: number;
  focusGroups?: FocusGroup[];
  diffs?: FileDiffPreview[];
  questionExchanges?: QuestionExchange[];
  artifacts?: SessionArtifact[];
  startedAt?: string | null;
  completedAt?: string | null;
  isActive?: boolean;
  checkpoint?: TurnCheckpoint | null;
}

export interface AgentSession {
  conversationId: string;
  agent: string;
  /** CLI runtime that NOVA launched; null for observed app-only activity. */
  runtimeProvider?: AgentProvider | null;
  runtimeSandbox?: "read-only" | "workspace-write" | "danger-full-access" | null;
  runtimeApproval?: "on-request" | "approve-for-me" | "never" | null;
  runtimeModel?: string | null;
  runtimeEffort?: string | null;
  runtimePermissionPreset?: string | null;
  workspacePath: string;
  workspaceName: string;
  gitBranch?: string | null;
  modelName?: string | null;
  customTitle?: string | null;
  lastUserInput?: string | null;
  status: "active" | "waiting_approval" | "idle" | "completed" | "error";
  phase?: "thinking" | "working" | "waiting_approval" | "done" | "error" | "idle" | string;
  currentFocus?: string | null;
  midProcessNote?: string | null;
  latestThinking?: string | null;
  latestOutput?: string | null;
  planSteps?: PlanStepItem[];
  focusGroups?: FocusGroup[];
  questionExchanges?: QuestionExchange[];
  artifacts?: SessionArtifact[];
  turns?: SessionTurn[];
  transcriptPath?: string | null;
  queuedMessages?: string[];
  stopRequested?: boolean;
  bgRunning?: boolean;
  cliConversationId?: string | null;
  lastError?: string | null;
  activeTool?: string | null;
  steps: SessionStep[];
  diffs: FileDiffPreview[];
  subagents: SubagentNode[];
  processChain: ProcessAncestor[];
  startedAt: string;
  updatedAt: string;
  commandsCount: number;
  filesTouchedCount: number;
  contextUsedTokens?: number | null;
  contextWindowTokens?: number | null;
  sessionCostUsd?: number | null;
  availableCommands?: SlashCommandItem[];
  runtimeSandboxEnabled?: boolean;
  runtimeExtraDirs?: string[];
  runtimeCustomAgent?: string | null;
  runtimeServiceTier?: string | null;
  runtimeOrchestratorPlanner?: string | null;
  runtimeOrchestratorExecutor?: string | null;
  worktree?: SessionWorktreeInfo | null;
}

export interface SessionWorktreeInfo {
  sourceWorkspacePath: string;
  repoRoot: string;
  worktreePath: string;
  branch: string;
  baseBranch?: string | null;
  baseCommit: string;
  status: "active" | "merged" | "discarded" | string;
  createdAt: string;
}

export interface WorktreeChangedFile {
  path: string;
  status: "modified" | "added" | "deleted" | "renamed" | string;
  addedLines: number;
  removedLines: number;
}

export interface WorktreeDiffSummary {
  conversationId: string;
  branch: string;
  baseBranch?: string | null;
  sourceWorkspacePath: string;
  worktreePath: string;
  status: string;
  commitsAhead: number;
  dirtyFiles: number;
  files: WorktreeChangedFile[];
  unifiedDiff: string;
  truncated: boolean;
  mainWorkspaceDirty: boolean;
}

export interface PendingApproval {
  id: string;
  conversationId: string;
  agent: string;
  workspacePath: string;
  workspaceName: string;
  gitBranch?: string | null;
  toolName: string;
  commandLine?: string | null;
  targetFile?: string | null;
  toolArgs: Record<string, unknown>;
  risk: RiskAssessment;
  diffPreview?: FileDiffPreview | null;
  createdAt: string;
  expiresInSec: number;
  isHeadlessCli?: boolean;
  supportsCommandEdit?: boolean;
}

export interface ApprovalRule {
  id: string;
  action: "allow" | "deny";
  scope: "session" | "workspace" | "global";
  scopeTarget?: string | null;
  toolMatcher: string;
  pattern: string;
  label: string;
  createdAt: string;
}

export interface AgyHookStatus {
  hooksJsonPath: string;
  hookBinaryPath: string;
  hookBinaryExists: boolean;
  novaInstalled: boolean;
  novaEnabled: boolean;
  detectedAppPreset?: string;
  diffPreview: string;
  proposedJson: string;
}

export interface AgentUsageWindow {
  id: string;
  name: string;
  group?: string | null;
  window?: string | null;
  remainingPercent: number;
  resetsAt?: string | null;
}

export interface AgentUsageSnapshot {
  provider: AgentProvider;
  windows: AgentUsageWindow[];
  updatedAt: string;
}

export interface AgentAccountUsageEntry {
  id: string;
  label: string;
  isDefault: boolean;
  isActive: boolean;
  signedIn: boolean;
  email?: string | null;
  planType?: string | null;
  workspaceName?: string | null;
  usage?: AgentUsageSnapshot | null;
  error?: string | null;
  updatedAt: string;
}

export interface CodexLoginStatus {
  active: boolean;
  accountId?: string | null;
  phase: "idle" | "awaiting_browser" | "completed" | "failed" | "cancelled";
  authUrl?: string | null;
  message?: string | null;
}

export interface WorkspaceEntry {
  name: string;
  path: string;
}

export interface CodexModelOption {
  id: string;
  name: string;
  supportedEfforts: string[];
  defaultEffort: string;
}

export type CodexPermissionPreset = "ask" | "smart" | "review" | "full_access";

export interface NovaSnapshot {
  version: string;
  settings: NovaSettings;
  sessions: AgentSession[];
  pendingApprovals: PendingApproval[];
  pendingQuestions?: PendingQuestion[];
  approvalRules: ApprovalRule[];
  agyHooks: AgyHookStatus;
  recentWorkspaces?: WorkspaceEntry[];
  agents?: AgentDescriptor[];
  agyCliAvailable?: boolean;
  codexCliAvailable?: boolean;
  codexModels?: CodexModelOption[];
}

export type ShelfSection = "file" | "clipboard";
export type ShelfItemKind = "text" | "image" | "file";

export interface ShelfItem {
  id: string;
  section: ShelfSection;
  kind: ShelfItemKind;
  title: string;
  preview: string;
  textContent?: string | null;
  mimeType?: string | null;
  sizeBytes: number;
  diskPath?: string | null;
  dataUrl?: string | null;
  pinned: boolean;
  source?: string | null;
  createdAt: string;
  contentHash: string;
}

export interface DevProcessMetric {
  pid: number;
  name: string;
  cpuPercent: number;
  memoryBytes: number;
  killable: boolean;
}

export interface DevHardwareSnapshot {
  cpuPercent: number;
  memoryUsedBytes: number;
  memoryTotalBytes: number;
  gpuPercent?: number | null;
  topProcesses: DevProcessMetric[];
}

export interface DevPortEntry {
  port: number;
  pid: number;
  processName: string;
  bindAddr: string;
  workspacePath?: string | null;
  workspaceName?: string | null;
  memoryBytes: number;
  url: string;
  protected: boolean;
}

export interface DevProjectScript {
  id: string;
  label: string;
  command: string;
  source: string;
}

export interface DevManagedTask {
  id: string;
  workspacePath: string;
  label: string;
  command: string;
  status: "running" | "exited_ok" | "exited_err";
  pid?: number | null;
  exitCode?: number | null;
  startedAt: string;
  finishedAt?: string | null;
  errorDetected: boolean;
  logCount: number;
  tailLines: string[];
}

export interface DevDockerContainer {
  id: string;
  name: string;
  image: string;
  state: string;
  status: string;
  ports: string;
}

export interface DevDockerOverview {
  available: boolean;
  containers: DevDockerContainer[];
}

export interface DevRuntimeOverview {
  ports: DevPortEntry[];
  scripts: DevProjectScript[];
  tasks: DevManagedTask[];
  docker: DevDockerOverview;
  hardware: DevHardwareSnapshot;
  capturedAt: string;
}

export interface DevGitWorktree {
  path: string;
  branch?: string | null;
  head?: string | null;
  isMain: boolean;
  isNova: boolean;
  prunable: boolean;
}

export interface DevGitChangedFile {
  path: string;
  status: string;
}

export interface DevGitRepoStatus {
  workspacePath: string;
  workspaceName: string;
  isGitRepo: boolean;
  branch?: string | null;
  ahead: number;
  behind: number;
  staged: number;
  unstaged: number;
  untracked: number;
  files: DevGitChangedFile[];
  worktrees: DevGitWorktree[];
}

export interface DevGhPr {
  number: number;
  title: string;
  url: string;
  state: string;
  isDraft: boolean;
  headRef: string;
  reviewDecision?: string | null;
  checksState: "pass" | "fail" | "pending" | "none" | string;
  updatedAt?: string | null;
}

export interface DevGhRun {
  id: number;
  name: string;
  displayTitle: string;
  status: string;
  conclusion?: string | null;
  branch: string;
  url: string;
  createdAt?: string | null;
}

export interface DevGhIssue {
  number: number;
  title: string;
  url: string;
  labels: string[];
  assignees: string[];
  updatedAt?: string | null;
  body?: string | null;
}

export interface DevGhOverview {
  ghInstalled: boolean;
  ghAuthenticated: boolean;
  repoName?: string | null;
  repoUrl?: string | null;
  error?: string | null;
  prs: DevGhPr[];
  runs: DevGhRun[];
  issues: DevGhIssue[];
}
