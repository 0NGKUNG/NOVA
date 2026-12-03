export interface ProcessAncestor {
  pid: number;
  name: string;
}

export type AgyPermissionPreset = "auto" | "accept-edits" | "default" | "plan" | "full_access";
export type AgentProvider = "agy" | "codex_cli";
export type AgentModelMode = "cli_default" | "last_used" | "pinned";

export interface AgentAccountProfile {
  id: string;
  label: string;
  codexHome?: string | null;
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
  lastUsedModel?: string | null;
  lastUsedEffort?: string | null;
  lastUsedPermission?: string | null;
  sandboxEnabled?: boolean;
  customAgent?: string | null;
  activeAccountId?: string | null;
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

export interface AgentModelOption {
  id: string;
  name: string;
  hint?: string | null;
  supportedEfforts: string[];
  defaultEffort?: string | null;
  effortInSlug?: boolean;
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

export interface AgyPluginEntry {
  name: string;
  enabled: boolean;
  version: string;
  source: string;
  skills: string[];
  mcpServers: string[];
  agents: string[];
}

export interface AgyMcpServerEntry {
  name: string;
  source: string;
  enabled: boolean;
  command?: string | null;
  url?: string | null;
  managedByPlugin: boolean;
}

export interface AgyCliPermissionsConfig {
  settingsPath: string;
  allow: string[];
  ask: string[];
  deny: string[];
}

export interface AgyAdminOverview {
  cliAvailable: boolean;
  cliVersion?: string | null;
  accountTier?: string | null;
  customAgents: string[];
  plugins: AgyPluginEntry[];
  mcpServers: AgyMcpServerEntry[];
  permissions: AgyCliPermissionsConfig;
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
  availableCommands?: SlashCommandItem[];
  runtimeSandboxEnabled?: boolean;
  runtimeExtraDirs?: string[];
  runtimeCustomAgent?: string | null;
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
  coucouDetected: boolean;
  coucouEnabled: boolean;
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
