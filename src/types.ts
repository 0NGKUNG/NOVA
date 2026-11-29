export interface ProcessAncestor {
  pid: number;
  name: string;
}

export type PermissionMode = "follow_agy" | "turbo" | "smart_auto" | "request_review";
export type AgentProvider = "agy" | "codex_cli";
export type AgentModelMode = "cli_default" | "last_used" | "pinned";

export interface AgentDefaultConfig {
  enabled: boolean;
  defaultModelMode: AgentModelMode;
  defaultModel?: string | null;
  defaultEffort?: string | null;
  defaultPermission?: string | null;
  defaultMode?: string | null;
  lastUsedModel?: string | null;
  lastUsedEffort?: string | null;
  lastUsedPermission?: string | null;
  lastUsedMode?: string | null;
}

export interface AgentCapabilities {
  persistentStream: boolean;
  resume: boolean;
  modelSelection: boolean;
  effortSelection: boolean;
  modes: boolean;
  hostPermissionControls: boolean;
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
  labelTh?: string | null;
  hintTh?: string | null;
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
}

export interface NovaSettings {
  islandCollapseDelayMs?: number;
  suppressFullscreen: boolean;
  soundEnabled: boolean;
  language: "en" | "th";
  permissionMode?: PermissionMode;
  guardCriticalInFollow?: boolean;
  autoApproveSafeReads: boolean;
  agyApproveInIsland: boolean;
  defaultAgentProvider?: AgentProvider | "last_used" | string;
  lastUsedAgentProvider?: string | null;
  agentConfigs?: Record<string, AgentDefaultConfig>;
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
  runtimeMode?: string | null;
  workspacePath: string;
  workspaceName: string;
  gitBranch?: string | null;
  modelName?: string | null;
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
  permissionOverride?: PermissionMode | string | null;
  activeTool?: string | null;
  steps: SessionStep[];
  diffs: FileDiffPreview[];
  subagents: SubagentNode[];
  processChain: ProcessAncestor[];
  startedAt: string;
  updatedAt: string;
  commandsCount: number;
  filesTouchedCount: number;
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
