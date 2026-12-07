import React, { useEffect, useMemo, useRef, useState } from "react";
import { createPortal } from "react-dom";
import {
  ArrowRight,
  Ban,
  Bot,
  Braces,
  Camera,
  Check,
  ChevronDown,
  Cloud,
  Copy,
  CornerDownLeft,
  File as FileIcon,
  FileCode2,
  FileText,
  Folder,
  FolderOpen,
  FolderPlus,
  GitBranch,
  GitFork,
  MessageSquare,
  Paperclip,
  Pencil,
  Plus,
  ShieldCheck,
  Square,
  Terminal,
  Trash2,
  X,
} from "lucide-react";
import {
  AgentDescriptor,
  AgentProvider,
  AgentSession,
  InlineShellResult,
  NovaSnapshot,
  SlashCommandItem,
} from "../types";
import { novaApi } from "../lib/novaClient";
import { notifyIslandPopoverSelect } from "../lib/islandHover";
import { openNativeFilePicker, withNativeDialog } from "../lib/nativeDialog";
import {
  workspaceLabelFromPath,
} from "../lib/projectHistory";
import {
  encodeModelSelection,
  getAgentDescriptor,
  getEnabledAgentDescriptors,
  isOrchestratorModelId,
  resolveDefaultAgentProvider,
  resolveInitialComposerState,
} from "../agents/registry";
import { useIslandPopover } from "./IslandPopover";
import { ModelEffortPicker } from "./ModelEffortPicker";
import { NovaSelect } from "./NovaSelect";
import { AgentUsagePopover } from "./AgentUsagePopover";
import { ContextMeterPopover } from "./ContextMeterPopover";
import { AgentBrandIcon } from "./NovaIcons";

export { AgentBrandIcon };
import {
  AGENT_DROP_FILES_EVENT,
  AttachedFileItem,
  MAX_ATTACHED_FILES,
  consumePendingDroppedFiles,
  extractFilesFromDataTransfer,
  formatFileSize,
  isSupportedImageFile,
  readFileAsDataUrl,
  readFilesToAttachments,
} from "../lib/fileAttachments";

type ComposerTrigger =
  | { kind: "slash"; query: string; start: number; end: number }
  | { kind: "file"; query: string; start: number; end: number };

function detectComposerTrigger(value: string, caret: number): ComposerTrigger | null {
  const pos = Math.max(0, Math.min(caret, value.length));
  const before = value.slice(0, pos);

  // Leading `/` on the current line -> slash command / skill autocomplete
  const lineStart = before.lastIndexOf("\n") + 1;
  const currentLine = before.slice(lineStart);
  const slashMatch = /^\/([^\s]*)$/.exec(currentLine);
  if (slashMatch) {
    return { kind: "slash", query: slashMatch[1], start: lineStart, end: pos };
  }

  // `@query` after start-of-string or whitespace -> workspace file mention autocomplete
  const fileMatch = /(^|\s)@([^\s@]*)$/.exec(before);
  if (fileMatch) {
    const start = pos - fileMatch[2].length - 1;
    return { kind: "file", query: fileMatch[2], start, end: pos };
  }

  return null;
}

type SlashOptionItem = SlashCommandItem & { isNovaClient?: boolean };

const NOVA_CLIENT_COMMANDS: SlashOptionItem[] = [
  { name: "new", description: "Start a fresh chat in this project", isNovaClient: true },
  { name: "clear", description: "Clear and open a fresh chat tab", isNovaClient: true },
  {
    name: "settings",
    description: "Open NOVA Settings (AGY CLI, plugins, MCP, rules)",
    isNovaClient: true,
  },
  {
    name: "ide",
    description: "Open this workspace in Antigravity Desktop App",
    isNovaClient: true,
  },
];

export { isSupportedImageFile };

export interface AttachedImageItem {
  id: string;
  dataUrl: string;
  name: string;
}

export async function fileToDataUrl(file: File): Promise<string | null> {
  if (!isSupportedImageFile(file) || file.size <= 0 || file.size > 20 * 1024 * 1024) {
    return null;
  }
  return readFileAsDataUrl(file);
}

function autoResizeComposerTextarea(el: HTMLTextAreaElement | null, minHeight: number) {
  if (!el) return;
  el.style.height = "auto";
  el.style.height = `${Math.min(112, Math.max(minHeight, el.scrollHeight))}px`;
}


const CODE_CHIP_EXT_RE =
  /\.(ts|tsx|js|jsx|mjs|cjs|mts|cts|rs|py|go|java|kt|c|h|cc|cpp|hpp|cs|swift|rb|php|html?|css|scss|json|ya?ml|toml|sql|sh|ps1|xml|svg)$/i;

export const AttachmentStrip: React.FC<{
  images: AttachedImageItem[];
  files?: AttachedFileItem[];
  onRemove: (id: string) => void;
  onRemoveFile?: (id: string) => void;
}> = ({ images, files = [], onRemove, onRemoveFile }) => {
  if (images.length === 0 && files.length === 0) return null;
  return (
    <div className="cockpit-attachments">
      {images.map((img) => (
        <div key={img.id} className="cockpit-thumb-card" title={img.name}>
          <img src={img.dataUrl} alt={img.name} className="cockpit-thumb-img" />
          <span className="cockpit-thumb-name">{img.name}</span>
          <button
            type="button"
            className="cockpit-thumb-remove"
            onClick={() => onRemove(img.id)}
            title="Remove image"
          >
            <X size={11} />
          </button>
        </div>
      ))}
      {files.map((f) => {
        const isCode = CODE_CHIP_EXT_RE.test(f.name);
        return (
          <div
            key={f.id}
            className="cockpit-file-card"
            title={`${f.name} (${formatFileSize(f.size)})`}
          >
            {isCode ? (
              <FileCode2 size={13} className="cockpit-file-icon" />
            ) : f.kind === "text" ? (
              <FileText size={13} className="cockpit-file-icon" />
            ) : (
              <FileIcon size={13} className="cockpit-file-icon" />
            )}
            <span className="cockpit-thumb-name">{f.name}</span>
            <span className="cockpit-file-size">{formatFileSize(f.size)}</span>
            <button
              type="button"
              className="cockpit-thumb-remove"
              onClick={() => (onRemoveFile ?? onRemove)(f.id)}
              title="Remove file"
            >
              <X size={11} />
            </button>
          </div>
        );
      })}
    </div>
  );
};

interface PermissionChoice<T extends string> {
  id: T;
  label: string;
  hint: string;
}

const PermissionPresetPicker = <T extends string>({
  value,
  options,
  ariaLabel,
  className = "",
  onOpen,
  onSelect,
}: {
  value: T;
  options: PermissionChoice<T>[];
  ariaLabel: string;
  className?: string;
  onOpen?: () => void;
  onSelect: (value: T) => void;
}) => {
  const [open, setOpen] = useState(false);
  const pickerRef = useRef<HTMLDivElement | null>(null);
  const menuRef = useRef<HTMLDivElement | null>(null);
  const currentOption = options.find((o) => o.id === value) ?? options[0];

  const position = useIslandPopover({
    open,
    onClose: () => setOpen(false),
    containerRef: pickerRef,
    menuRef,
    measureWidth: () => menuRef.current?.offsetWidth || 310,
    measureHeight: () =>
      Math.min(340, menuRef.current?.scrollHeight ?? options.length * 54 + 14),
    minHeight: 90,
    gap: 7,
    margin: 8,
    preferMoreSpace: true,
    deps: [options.length],
  });

  if (!currentOption) return null;

  return (
    <div className={`perm-pill ${className}`} ref={pickerRef}>
      <button
        type="button"
        className={`perm-trigger ${open ? "is-open" : ""}`}
        aria-haspopup="listbox"
        aria-expanded={open}
        title={currentOption.hint}
        onClick={() =>
          setOpen((wasOpen) => {
            if (!wasOpen) onOpen?.();
            return !wasOpen;
          })
        }
      >
        <span>{currentOption.label}</span>
        <ChevronDown size={11} />
      </button>
      {open &&
        createPortal(
          <div
            ref={menuRef}
            className="perm-menu is-portaled"
            data-nova-island-hover-region={position ? "true" : undefined}
            style={{
              top: `${position?.top ?? -10000}px`,
              left: `${position?.left ?? 8}px`,
              maxHeight: position ? `${position.maxHeight}px` : undefined,
              visibility: position ? "visible" : "hidden",
            }}
            role="listbox"
            aria-label={ariaLabel}
          >
            {options.map((option) => (
              <button
                key={option.id}
                type="button"
                role="option"
                aria-selected={value === option.id}
                className={`perm-menu-option ${value === option.id ? "is-selected" : ""}`}
                title={option.hint}
                onClick={(event) => {
                  notifyIslandPopoverSelect(event);
                  onSelect(option.id);
                  setOpen(false);
                }}
              >
                <span className="perm-option-copy">
                  <span>{option.label}</span>
                  <small>{option.hint}</small>
                </span>
                <span className="perm-option-check">
                  {value === option.id ? <Check size={12} /> : null}
                </span>
              </button>
            ))}
          </div>,
          document.body
        )}
    </div>
  );
};

const AgentProviderPicker: React.FC<{
  agents: AgentDescriptor[];
  value: AgentProvider;
  onChange: (provider: AgentProvider) => void;
  onOpen?: () => void;
}> = ({ agents, value, onChange, onOpen }) => {
  const [open, setOpen] = useState(false);
  const pickerRef = useRef<HTMLDivElement | null>(null);
  const menuRef = useRef<HTMLDivElement | null>(null);

  const selected = agents.find((a) => a.id === value) ?? agents[0];
  const position = useIslandPopover({
    open,
    onClose: () => setOpen(false),
    containerRef: pickerRef,
    menuRef,
    triggerSelector: ".agent-provider-trigger",
    measureWidth: () => menuRef.current?.offsetWidth || 236,
    measureHeight: () => menuRef.current?.scrollHeight || 42 + agents.length * 36,
    minHeight: 82,
    gap: 7,
    margin: 8,
    preferMoreSpace: true,
    deps: [agents.length],
  });

  if (!selected) return null;

  return (
    <div className="agent-provider-picker" ref={pickerRef}>
      <button
        type="button"
        className={`agent-provider-trigger ${open ? "is-open" : ""}`}
        aria-haspopup="listbox"
        aria-expanded={open}
        title="Choose the CLI for this new chat"
        onClick={() =>
          setOpen((wasOpen) => {
            if (!wasOpen) onOpen?.();
            return !wasOpen;
          })
        }
      >
        <AgentBrandIcon descriptor={selected} />
        <span>{selected.displayName}</span>
        <ChevronDown size={10} className={open ? "is-open" : ""} />
      </button>
      {open &&
        createPortal(
          <div
            ref={menuRef}
            className="agent-provider-menu is-portaled"
            data-nova-island-hover-region={position ? "true" : undefined}
            style={{
              top: `${position?.top ?? -10000}px`,
              left: `${position?.left ?? 8}px`,
              maxHeight: position ? `${position.maxHeight}px` : undefined,
              visibility: position ? "visible" : "hidden",
            }}
            role="listbox"
            aria-label="Choose CLI agent"
          >
            <div className="nova-popover-heading" role="presentation">
              Agent
            </div>
            {agents.map((agent) => {
              const isSelected = value === agent.id;
              return (
                <button
                  key={agent.id}
                  type="button"
                  role="option"
                  aria-selected={isSelected}
                  disabled={!agent.available}
                  title={!agent.available ? `${agent.displayName} not found` : undefined}
                  className={`agent-provider-option ${isSelected ? "is-selected" : ""} ${!agent.available ? "is-disabled" : ""}`}
                  onClick={(event) => {
                    if (!agent.available) return;
                    notifyIslandPopoverSelect(event);
                    onChange(agent.id);
                    setOpen(false);
                  }}
                >
                  <span className="agent-provider-option-icon" aria-hidden="true">
                    <AgentBrandIcon descriptor={agent} />
                  </span>
                  <span className="agent-provider-option-copy">{agent.displayName}</span>
                  {isSelected && <Check size={13} className="agent-provider-option-check" />}
                </button>
              );
            })}
          </div>,
          document.body
        )}
    </div>
  );
};

const WorktreePicker: React.FC<{
  workspaceName: string;
  currentBranch?: string | null;
  enabled: boolean;
  branch: string;
  onToggle: (enabled: boolean) => void;
  onBranchChange: (branch: string) => void;
  onOpen?: () => void;
  onDone?: () => void;
}> = ({
  workspaceName,
  currentBranch,
  enabled,
  branch,
  onToggle,
  onBranchChange,
  onOpen,
  onDone,
}) => {
  const [open, setOpen] = useState(false);
  const pickerRef = useRef<HTMLDivElement | null>(null);
  const menuRef = useRef<HTMLDivElement | null>(null);
  const branchInputRef = useRef<HTMLInputElement | null>(null);

  const position = useIslandPopover({
    open,
    onClose: () => setOpen(false),
    containerRef: pickerRef,
    menuRef,
    triggerSelector: ".composer-wt-toggle",
    measureWidth: () => menuRef.current?.offsetWidth || 246,
    measureHeight: () => menuRef.current?.scrollHeight || (enabled ? 186 : 126),
    minHeight: 96,
    gap: 7,
    margin: 8,
    preferMoreSpace: true,
    deps: [enabled, currentBranch, workspaceName],
  });

  const baseLabel = currentBranch?.trim() || "Current checkout";
  const triggerLabel = enabled
    ? branch.trim() || "New Worktree"
    : currentBranch?.trim() || "Local";

  return (
    <div className="composer-wt-picker" ref={pickerRef}>
      <button
        type="button"
        className={`composer-wt-toggle ${open ? "is-open" : ""} ${enabled ? "is-active" : ""}`}
        aria-haspopup="dialog"
        aria-expanded={open}
        aria-pressed={enabled}
        title={
          enabled
            ? `Isolated worktree active${branch.trim() ? ` (${branch.trim()})` : " (auto branch)"}`
            : `Checkout branch: ${baseLabel}`
        }
        onClick={() =>
          setOpen((wasOpen) => {
            if (!wasOpen) onOpen?.();
            return !wasOpen;
          })
        }
      >
        {enabled ? <GitFork size={12} /> : <GitBranch size={12} />}
        <span className="composer-wt-trigger-label">{triggerLabel}</span>
        <ChevronDown size={10} className={open ? "is-open" : ""} />
      </button>
      {open &&
        createPortal(
          <div
            ref={menuRef}
            className="perm-menu composer-wt-menu is-portaled"
            data-nova-island-hover-region={position ? "true" : undefined}
            style={{
              top: `${position?.top ?? -10000}px`,
              left: `${position?.left ?? 8}px`,
              maxHeight: position ? `${position.maxHeight}px` : undefined,
              visibility: position ? "visible" : "hidden",
            }}
            role="dialog"
            aria-label="Workspace checkout"
          >
            <div className="composer-wt-repo-header" role="presentation">
              <Folder size={13} />
              <span title={workspaceName}>{workspaceName}</span>
            </div>
            <button
              type="button"
              className={`composer-wt-option ${!enabled ? "is-selected" : ""}`}
              onClick={(event) => {
                notifyIslandPopoverSelect(event);
                onToggle(false);
                setOpen(false);
              }}
            >
              <GitBranch size={13} className="composer-wt-opt-icon" />
              <span className="composer-wt-opt-copy">
                <span className="composer-wt-opt-title">{baseLabel}</span>
              </span>
              <span className="composer-wt-opt-check">{!enabled ? <Check size={13} /> : null}</span>
            </button>
            <div className="composer-wt-divider" role="separator" />
            <button
              type="button"
              className={`composer-wt-option is-multiline ${enabled ? "is-selected" : ""}`}
              onClick={() => {
                onToggle(true);
                window.requestAnimationFrame(() => branchInputRef.current?.focus());
              }}
            >
              <GitFork size={13} className="composer-wt-opt-icon" />
              <span className="composer-wt-opt-copy">
                <span className="composer-wt-opt-title">Work in a New Worktree</span>
                <small className="composer-wt-opt-sub">Keeps your checkout untouched</small>
              </span>
              <span className="composer-wt-opt-check">{enabled ? <Check size={13} /> : null}</span>
            </button>
            {enabled && (
              <>
                <div className="composer-wt-divider" role="separator" />
                <div className="composer-wt-branch-field">
                  <input
                    id="nova-wt-branch-input"
                    ref={branchInputRef}
                    type="text"
                    className="nova-input composer-wt-branch-input"
                    placeholder="Optional branch name (auto)"
                    aria-label="Worktree branch name"
                    value={branch}
                    onChange={(e) => onBranchChange(e.target.value)}
                    onKeyDown={(e) => {
                      if (e.key === "Enter" || e.key === "Escape") {
                        e.preventDefault();
                        setOpen(false);
                        onDone?.();
                      }
                    }}
                  />
                </div>
              </>
            )}
          </div>,
          document.body
        )}
    </div>
  );
};

interface UnifiedComposerProps {
  snapshot: NovaSnapshot;
  session?: AgentSession | null;
  workspacePath?: string;
  compact?: boolean;
  isNewChat?: boolean;
  onStarted?: () => void;
  onRequestNewChat?: () => void;
  initialPrompt?: string;
  initialPromptSeq?: number;
  initialImages?: AttachedImageItem[];
}

/**
 * Single unified composer shared by existing sessions (`SessionCockpit`) and new chats (`NewRunBar`).
 * Every control (agent selector, model+effort picker, usage popover, CLI permissions) is
 * rendered generically from the active `AgentDescriptor` capabilities.
 */
const UnifiedAgentComposer: React.FC<UnifiedComposerProps> = ({
  snapshot,
  session = null,
  workspacePath,
  compact = false,
  isNewChat = false,
  onStarted,
  onRequestNewChat,
  initialPrompt,
  initialPromptSeq,
  initialImages,
}) => {
  const enabledAgents = useMemo(() => getEnabledAgentDescriptors(snapshot), [snapshot]);
  const defaultProvider = useMemo(() => resolveDefaultAgentProvider(snapshot), [snapshot]);

  const [ws, setWs] = useState(workspacePath ?? session?.workspacePath ?? "");
  const [selectedProvider, setSelectedProvider] = useState<AgentProvider>(
    () => (isNewChat ? defaultProvider : session?.runtimeProvider ?? "agy")
  );
  const provider: AgentProvider = isNewChat
    ? selectedProvider
    : session?.runtimeProvider ?? "agy";
  const descriptor = useMemo(
    () => getAgentDescriptor(snapshot, provider),
    [snapshot, provider]
  );

  // Keep new-chat provider valid if enabled/installed agents change
  useEffect(() => {
    if (!isNewChat) return;
    const match = enabledAgents.find((a) => a.id === selectedProvider && a.available);
    if (!match && defaultProvider !== selectedProvider) {
      setSelectedProvider(defaultProvider);
    }
  }, [defaultProvider, enabledAgents, isNewChat, selectedProvider]);

  useEffect(() => {
    if (workspacePath !== undefined) setWs(workspacePath);
    else if (session?.workspacePath) setWs(session.workspacePath);
  }, [workspacePath, session?.workspacePath]);

  const cfgForProvider = snapshot.settings.agentConfigs?.[provider];
  const initialSelection = useMemo(
    () => resolveInitialComposerState(snapshot, provider, isNewChat ? null : session),
    // Recompute cleanly when switching sessions, switching provider, or updating Settings -> Agents defaults
    // eslint-disable-next-line react-hooks/exhaustive-deps
    [
      provider,
      isNewChat,
      session?.conversationId,
      session?.runtimeModel,
      session?.runtimeEffort,
      session?.runtimePermissionPreset,
      session?.runtimeSandbox,
      session?.runtimeApproval,
      session?.runtimeServiceTier,
      session?.runtimeOrchestratorPlanner,
      session?.runtimeOrchestratorExecutor,
      cfgForProvider?.defaultPermission,
      cfgForProvider?.defaultModelMode,
      cfgForProvider?.defaultModel,
      cfgForProvider?.defaultEffort,
      cfgForProvider?.defaultServiceTier,
      cfgForProvider?.orchestratorPlanner,
      cfgForProvider?.orchestratorExecutor,
    ]
  );

  const [modelId, setModelId] = useState(initialSelection.modelId);
  const [effort, setEffort] = useState(initialSelection.effort);
  const [permissionPreset, setPermissionPreset] = useState(initialSelection.permissionPreset);
  const [serviceTier, setServiceTier] = useState(initialSelection.serviceTier);
  const [orchestratorPlanner, setOrchestratorPlanner] = useState(
    initialSelection.orchestratorPlanner
  );
  const [orchestratorExecutor, setOrchestratorExecutor] = useState(
    initialSelection.orchestratorExecutor
  );
  const [sandboxEnabled, setSandboxEnabled] = useState<boolean>(
    () =>
      (!isNewChat ? session?.runtimeSandboxEnabled : undefined) ??
      Boolean(cfgForProvider?.sandboxEnabled)
  );
  const [extraDirs, setExtraDirs] = useState<string[]>(
    () => (!isNewChat ? session?.runtimeExtraDirs : undefined) ?? []
  );
  const [customAgent, setCustomAgent] = useState<string>(
    () =>
      (!isNewChat ? session?.runtimeCustomAgent : undefined) ??
      (cfgForProvider?.customAgent ?? "")
  );
  const [remoteAgent, setRemoteAgent] = useState(false);
  const [remoteProject, setRemoteProject] = useState("");
  const [newProject, setNewProject] = useState(false);
  const [disableSlashCommands, setDisableSlashCommands] = useState(false);
  const [jsonSchema, setJsonSchema] = useState("");
  const [useWorktree, setUseWorktree] = useState(false);
  const [worktreeBranch, setWorktreeBranch] = useState("");
  const [btwCard, setBtwCard] = useState<{
    question: string;
    answer: string | null;
    loading: boolean;
    error: string | null;
  } | null>(null);
  const [text, setText] = useState("");
  const [caretPos, setCaretPos] = useState(0);
  const [autocompleteDismissed, setAutocompleteDismissed] = useState(false);
  const [autocompleteIndex, setAutocompleteIndex] = useState(0);
  const [fileMatches, setFileMatches] = useState<string[]>([]);
  const [fileLoading, setFileLoading] = useState(false);
  const [images, setImages] = useState<AttachedImageItem[]>([]);
  const [files, setFiles] = useState<AttachedFileItem[]>([]);
  const [attachmentMenuOpen, setAttachmentMenuOpen] = useState(false);
  const [notice, setNotice] = useState<string | null>(null);
  const [shellRunning, setShellRunning] = useState(false);
  const [shellRun, setShellRun] = useState<{
    command: string;
    result?: InlineShellResult;
    error?: string;
  } | null>(null);

  useEffect(() => {
    setModelId(initialSelection.modelId);
    setEffort(initialSelection.effort);
    setPermissionPreset(initialSelection.permissionPreset);
    setServiceTier(initialSelection.serviceTier);
    setOrchestratorPlanner(initialSelection.orchestratorPlanner);
    setOrchestratorExecutor(initialSelection.orchestratorExecutor);
  }, [initialSelection]);

  const sessionExtraDirsKey = (session?.runtimeExtraDirs ?? []).join("|");
  useEffect(() => {
    if (!isNewChat && session) {
      setSandboxEnabled(Boolean(session.runtimeSandboxEnabled));
      setExtraDirs(session.runtimeExtraDirs ?? []);
      setCustomAgent(session.runtimeCustomAgent ?? "");
    } else {
      setSandboxEnabled(Boolean(cfgForProvider?.sandboxEnabled));
      setExtraDirs([]);
      setCustomAgent(cfgForProvider?.customAgent ?? "");
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [
    isNewChat,
    session?.conversationId,
    session?.runtimeSandboxEnabled,
    session?.runtimeCustomAgent,
    sessionExtraDirsKey,
    cfgForProvider?.sandboxEnabled,
    cfgForProvider?.customAgent,
  ]);

  const inputRef = useRef<HTMLTextAreaElement | null>(null);
  const lastHandoffSeqRef = useRef<number>(0);

  useEffect(() => {
    if (!initialPromptSeq || initialPromptSeq === lastHandoffSeqRef.current) return;
    lastHandoffSeqRef.current = initialPromptSeq;
    if (typeof initialPrompt === "string" && initialPrompt.trim()) {
      setText(initialPrompt);
      setAutocompleteDismissed(true);
    }
    if (Array.isArray(initialImages) && initialImages.length > 0) {
      setImages(initialImages.slice(0, MAX_ATTACHED_FILES));
    }
    window.requestAnimationFrame(() => {
      autoResizeComposerTextarea(inputRef.current, compact ? 42 : 48);
      inputRef.current?.focus({ preventScroll: true });
    });
  }, [initialPrompt, initialPromptSeq, initialImages, compact]);
  const inputRowRef = useRef<HTMLDivElement | null>(null);
  const autocompleteMenuRef = useRef<HTMLDivElement | null>(null);
  const fileSearchSeqRef = useRef(0);
  const fileInputRef = useRef<HTMLInputElement | null>(null);
  const attachWrapRef = useRef<HTMLDivElement | null>(null);
  const attachmentMenuRef = useRef<HTMLDivElement | null>(null);

  const attachmentMenuPosition = useIslandPopover({
    open: attachmentMenuOpen,
    onClose: () => setAttachmentMenuOpen(false),
    containerRef: attachWrapRef,
    menuRef: attachmentMenuRef,
    triggerSelector: ".nova-composer-add",
    measureWidth: () => attachmentMenuRef.current?.offsetWidth || 236,
    measureHeight: () => attachmentMenuRef.current?.scrollHeight ?? 170,
    minHeight: 76,
    gap: 9,
    margin: 8,
    preferMoreSpace: true,
    deps: [provider, descriptor.customAgents?.length ?? 0, sandboxEnabled],
  });

  useEffect(() => {
    if (!isNewChat) return;
    const timer = window.setTimeout(() => inputRef.current?.focus({ preventScroll: true }), 80);
    return () => window.clearTimeout(timer);
  }, [isNewChat]);

  const running = Boolean(
    !isNewChat &&
      session &&
      (session.status === "active" || session.status === "waiting_approval")
  );
  const queuedMessages = !isNewChat ? session?.queuedMessages ?? [] : [];
  const queued = queuedMessages.length;
  const [queueCollapsed, setQueueCollapsed] = useState(false);
  const [editingQueueIdx, setEditingQueueIdx] = useState<number | null>(null);
  const [editingQueueText, setEditingQueueText] = useState("");
  const [queueBusyIdx, setQueueBusyIdx] = useState<number | null>(null);

  useEffect(() => {
    setQueueCollapsed(false);
    setEditingQueueIdx(null);
    setEditingQueueText("");
    setQueueBusyIdx(null);
  }, [session?.conversationId]);

  useEffect(() => {
    if (queued === 0) {
      setQueueCollapsed(false);
      setEditingQueueIdx(null);
      setEditingQueueText("");
    } else if (editingQueueIdx !== null && editingQueueIdx >= queued) {
      setEditingQueueIdx(null);
      setEditingQueueText("");
    }
  }, [queued, editingQueueIdx]);

  const handleQueueAction = async (
    action: "delete" | "update" | "send_now",
    index: number,
    prompt?: string
  ) => {
    if (!session) return;
    setQueueBusyIdx(index);
    setNotice(null);
    try {
      const res = await novaApi.manageSessionQueue(
        session.conversationId,
        action,
        index,
        prompt
      );
      if (res.ok) {
        if (action === "update" || action === "delete") {
          setEditingQueueIdx(null);
          setEditingQueueText("");
        }
      } else {
        setNotice(res.error ?? "Failed updating queued message.");
      }
    } catch (err) {
      setNotice(err instanceof Error ? err.message : "Failed updating queued message.");
    } finally {
      setQueueBusyIdx(null);
    }
  };
  const cliOk = descriptor.available;
  const caps = descriptor.capabilities;
  const effectiveWs = isNewChat ? ws : session?.workspacePath ?? ws;
  const effectiveWsLabel = workspaceLabelFromPath(effectiveWs || "") || effectiveWs || "Workspace";
  const snapshotBranch = useMemo(() => {
    const cleanTarget = (effectiveWs || "").trim().toLowerCase();
    if (!cleanTarget) return null;
    const match = snapshot.sessions.find(
      (s) =>
        !s.worktree &&
        s.workspacePath.trim().toLowerCase() === cleanTarget &&
        Boolean(s.gitBranch?.trim())
    );
    return match?.gitBranch?.trim() || null;
  }, [effectiveWs, snapshot.sessions]);
  const [workspaceGitInfo, setWorkspaceGitInfo] = useState<{
    isGitRepo: boolean;
    branch: string | null;
  } | null>(null);

  useEffect(() => {
    const target = effectiveWs?.trim();
    if (!isNewChat || !target) {
      setWorkspaceGitInfo(null);
      return;
    }
    let cancelled = false;
    void novaApi
      .getWorkspaceGitBranch(target)
      .then((res) => {
        if (cancelled) return;
        const isGit = Boolean(res.isGitRepo);
        setWorkspaceGitInfo({
          isGitRepo: isGit,
          branch: res.branch?.trim() || null,
        });
        if (!isGit) {
          setUseWorktree(false);
          setWorktreeBranch("");
        }
      })
      .catch(() => {
        if (!cancelled) setWorkspaceGitInfo(null);
      });
    return () => {
      cancelled = true;
    };
  }, [isNewChat, effectiveWs]);

  const resolvedCurrentBranch = workspaceGitInfo?.branch ?? snapshotBranch;
  const [workspaceSkills, setWorkspaceSkills] = useState<SlashCommandItem[]>([]);
  const [workspaceAgents, setWorkspaceAgents] = useState<string[]>([]);

  useEffect(() => {
    let cancelled = false;
    const timer = window.setTimeout(() => {
      void novaApi
        .listAgentWorkspaceSkills(provider, effectiveWs?.trim() || undefined)
        .then((res) => {
          if (cancelled) return;
          setWorkspaceSkills(res.ok && Array.isArray(res.skills) ? res.skills : []);
          setWorkspaceAgents(res.ok && Array.isArray(res.customAgents) ? res.customAgents : []);
        })
        .catch(() => {
          if (!cancelled) {
            setWorkspaceSkills([]);
            setWorkspaceAgents([]);
          }
        });
    }, 150);
    return () => {
      cancelled = true;
      window.clearTimeout(timer);
    };
  }, [provider, effectiveWs, descriptor.availableCommands?.length]);

  const availableCustomAgents = useMemo(() => {
    const merged = [...(descriptor.customAgents ?? [])];
    for (const a of workspaceAgents) {
      if (a && !merged.includes(a)) merged.push(a);
    }
    return merged;
  }, [descriptor.customAgents, workspaceAgents]);

  const activeTrigger = useMemo(
    () => (autocompleteDismissed ? null : detectComposerTrigger(text, caretPos)),
    [autocompleteDismissed, text, caretPos]
  );

  const slashCommands = useMemo<SlashOptionItem[]>(() => {
    const base: SlashCommandItem[] =
      session?.availableCommands && session.availableCommands.length > 0
        ? session.availableCommands
        : descriptor.availableCommands ?? [];
    const seen = new Set<string>();
    const merged: SlashOptionItem[] = [];
    for (const c of NOVA_CLIENT_COMMANDS) {
      seen.add(c.name.toLowerCase());
      merged.push(c);
    }
    for (const c of workspaceSkills) {
      const key = c.name.toLowerCase();
      if (!seen.has(key)) {
        seen.add(key);
        merged.push(c);
      }
    }
    for (const c of base) {
      const key = c.name.toLowerCase();
      if (!seen.has(key)) {
        seen.add(key);
        merged.push(c);
      }
    }
    return merged;
  }, [session?.availableCommands, descriptor.availableCommands, workspaceSkills]);

  const filteredSlashCommands = useMemo(() => {
    if (activeTrigger?.kind !== "slash") return [];
    const q = activeTrigger.query.toLowerCase();
    if (!q) return slashCommands.slice(0, 200);
    const prefix: SlashOptionItem[] = [];
    const nameSub: SlashOptionItem[] = [];
    const descSub: SlashOptionItem[] = [];
    for (const cmd of slashCommands) {
      const nl = cmd.name.toLowerCase();
      if (nl.startsWith(q)) prefix.push(cmd);
      else if (nl.includes(q)) nameSub.push(cmd);
      else if (cmd.description.toLowerCase().includes(q)) descSub.push(cmd);
    }
    return [...prefix, ...nameSub, ...descSub].slice(0, 200);
  }, [activeTrigger, slashCommands]);

  useEffect(() => {
    if (activeTrigger?.kind !== "file" || !effectiveWs) {
      setFileMatches([]);
      setFileLoading(false);
      return;
    }
    const seq = ++fileSearchSeqRef.current;
    const query = activeTrigger.query;
    setFileLoading(true);
    const timer = window.setTimeout(async () => {
      try {
        const res = await novaApi.searchWorkspaceFiles(effectiveWs, query, 18);
        if (fileSearchSeqRef.current !== seq) return;
        setFileMatches(res.ok ? res.files ?? [] : []);
      } catch {
        if (fileSearchSeqRef.current !== seq) return;
        setFileMatches([]);
      } finally {
        if (fileSearchSeqRef.current === seq) setFileLoading(false);
      }
    }, 80);
    return () => window.clearTimeout(timer);
  }, [activeTrigger?.kind, activeTrigger?.kind === "file" ? activeTrigger.query : "", effectiveWs]);

  const autocompleteItemsCount =
    activeTrigger?.kind === "slash"
      ? filteredSlashCommands.length
      : activeTrigger?.kind === "file"
        ? fileMatches.length
        : 0;

  const autocompleteOpen = Boolean(
    activeTrigger &&
      ((activeTrigger.kind === "slash" && filteredSlashCommands.length > 0) ||
        (activeTrigger.kind === "file" && effectiveWs && (fileMatches.length > 0 || fileLoading)))
  );

  useEffect(() => {
    setAutocompleteIndex(0);
  }, [activeTrigger?.kind, activeTrigger?.query, autocompleteItemsCount]);

  const autocompletePosition = useIslandPopover({
    open: autocompleteOpen,
    onClose: () => setAutocompleteDismissed(true),
    containerRef: inputRowRef,
    menuRef: autocompleteMenuRef,
    measureWidth: () =>
      Math.max(280, Math.min(440, inputRowRef.current?.offsetWidth ?? 340)),
    measureHeight: () =>
      Math.min(260, autocompleteMenuRef.current?.scrollHeight ?? 200),
    minHeight: 72,
    gap: 6,
    margin: 8,
    deps: [autocompleteItemsCount, fileLoading, activeTrigger?.kind],
  });

  const applyAutocompleteValue = (replacement: string) => {
    if (!activeTrigger) return;
    const nextText = `${text.slice(0, activeTrigger.start)}${replacement}${text.slice(activeTrigger.end)}`;
    const nextCaret = activeTrigger.start + replacement.length;
    setText(nextText);
    setCaretPos(nextCaret);
    setAutocompleteDismissed(true);
    window.requestAnimationFrame(() => {
      const el = inputRef.current;
      if (!el) return;
      el.focus({ preventScroll: true });
      el.setSelectionRange(nextCaret, nextCaret);
      autoResizeComposerTextarea(el, minTextareaH);
    });
  };
  const minTextareaH = compact || isNewChat ? 24 : 30;

  const appendImages = (incoming: AttachedImageItem[]) => {
    if (incoming.length === 0) return;
    setImages((prev) => [...prev, ...incoming].slice(0, MAX_ATTACHED_FILES));
  };

  const appendIncomingFiles = async (incoming: File[]) => {
    if (incoming.length === 0) return;
    const remaining = Math.max(0, MAX_ATTACHED_FILES - images.length - files.length);
    if (remaining <= 0) {
      setNotice(`Up to ${MAX_ATTACHED_FILES} attachments can be added per message.`);
      return;
    }
    const { items, warnings } = await readFilesToAttachments(incoming, {
      maxCount: remaining,
      allowBinary: true,
      allowPdf: true,
    });
    const nextImgs: AttachedImageItem[] = [];
    const nextFiles: AttachedFileItem[] = [];
    for (const item of items) {
      if (item.kind === "image") {
        nextImgs.push({ id: item.id, dataUrl: item.dataUrl, name: item.name });
      } else {
        nextFiles.push(item);
      }
    }
    if (nextImgs.length > 0) {
      setImages((prev) => [...prev, ...nextImgs].slice(0, MAX_ATTACHED_FILES));
    }
    if (nextFiles.length > 0) {
      setFiles((prev) => [...prev, ...nextFiles].slice(0, MAX_ATTACHED_FILES));
    }
    if (warnings.length > 0) {
      setNotice(warnings[0]);
    }
  };

  const appendIncomingFilesRef = useRef(appendIncomingFiles);
  appendIncomingFilesRef.current = appendIncomingFiles;

  useEffect(() => {
    const pending = consumePendingDroppedFiles("agents");
    if (pending.length > 0) {
      void appendIncomingFilesRef.current(pending);
    }
    const onExternalDrop = (event: Event) => {
      const detail = (event as CustomEvent<File[]>).detail;
      if (Array.isArray(detail) && detail.length > 0) {
        void appendIncomingFilesRef.current(detail);
      }
    };
    window.addEventListener(AGENT_DROP_FILES_EVENT, onExternalDrop);
    return () => window.removeEventListener(AGENT_DROP_FILES_EVENT, onExternalDrop);
  }, []);

  const handlePaste = async (e: React.ClipboardEvent<HTMLTextAreaElement>) => {
    const pastedFiles = extractFilesFromDataTransfer(e.clipboardData);
    if (pastedFiles.length > 0) {
      e.preventDefault();
      await appendIncomingFiles(pastedFiles);
      return;
    }
    const plain = e.clipboardData?.getData("text/plain") ?? "";
    if (!plain) {
      e.preventDefault();
      const cb = await novaApi.readClipboardImage();
      if (cb.ok && cb.dataUrl) {
        appendImages([
          {
            id: `cb-${Date.now()}`,
            dataUrl: cb.dataUrl,
            name: cb.name || "clipboard.png",
          },
        ]);
      }
    }
  };

  const handleSelectPermission = (nextPreset: string) => {
    setPermissionPreset(nextPreset);
    if (!isNewChat && session && !session.conversationId.startsWith("pending-")) {
      void novaApi.setSessionPermissionPreset(session.conversationId, nextPreset);
    }
  };

  useEffect(() => {
    if (!autocompleteOpen) return;
    const active = autocompleteMenuRef.current?.querySelector<HTMLElement>(
      ".composer-ac-item.is-active"
    );
    active?.scrollIntoView({ block: "nearest" });
  }, [autocompleteOpen, autocompleteIndex]);

  const sendRawPrompt = async (promptText: string, clearDraft: boolean) => {
    const cleaned = promptText.replace(/\r\n?/g, "\n").replace(/^\n+|\s+$/g, "");
    if (!cleaned && (!clearDraft || (images.length === 0 && files.length === 0))) return;

    const resetDraft = () => {
      if (!clearDraft) return;
      setText("");
      setCaretPos(0);
      setAutocompleteDismissed(false);
      setImages([]);
      setFiles([]);
      setUseWorktree(false);
      setWorktreeBranch("");
      if (inputRef.current) inputRef.current.style.height = `${minTextareaH}px`;
    };

    // 1. NOVA native client slash commands (handled immediately without spawning a turn)
    const lowerCmd = cleaned.toLowerCase();
    if (lowerCmd === "/new" || lowerCmd === "/clear") {
      resetDraft();
      setNotice(null);
      setShellRun(null);
      onRequestNewChat?.();
      inputRef.current?.focus({ preventScroll: true });
      return;
    }
    if (lowerCmd === "/settings" || lowerCmd === "/config") {
      resetDraft();
      setNotice(null);
      void novaApi.openHubWindow();
      return;
    }
    if (lowerCmd === "/ide" || lowerCmd === "/open") {
      if (!effectiveWs) {
        setNotice("Select a project folder first.");
        return;
      }
      resetDraft();
      setNotice(null);
      void novaApi.openInEditor(effectiveWs, undefined, "antigravity");
      return;
    }
    if (provider === "agy" && (lowerCmd === "/btw" || lowerCmd.startsWith("/btw "))) {
      const question = cleaned.slice(4).trim();
      if (!question) {
        setNotice("Type a question after /btw (e.g. `/btw what does this module do?`).");
        return;
      }
      resetDraft();
      setNotice(null);
      setBtwCard({ question, answer: null, loading: true, error: null });
      try {
        const res = await novaApi.askAgyBtw({
          workspacePath: effectiveWs || undefined,
          conversationId:
            !isNewChat && session && !session.conversationId.startsWith("pending-")
              ? session.cliConversationId || session.conversationId
              : null,
          question,
        });
        if (res.ok) {
          setBtwCard({
            question,
            answer: res.answer || "(no answer)",
            loading: false,
            error: null,
          });
        } else {
          setBtwCard({
            question,
            answer: null,
            loading: false,
            error: res.error || "`/btw` query failed.",
          });
        }
      } catch (err) {
        setBtwCard({
          question,
          answer: null,
          loading: false,
          error: err instanceof Error ? err.message : "`/btw` query failed.",
        });
      } finally {
        inputRef.current?.focus({ preventScroll: true });
      }
      return;
    }

    // 2. Inline quick shell execution (`!command`) directly inside workspace without burning tokens
    if (cleaned.startsWith("!")) {
      const shellCmd = cleaned.slice(1).trim();
      if (!shellCmd) return;
      if (!effectiveWs) {
        setNotice("Select a project folder before running a shell command.");
        return;
      }
      resetDraft();
      setNotice(null);
      setShellRunning(true);
      setShellRun({ command: shellCmd });
      try {
        const res = await novaApi.execWorkspaceShell(effectiveWs, shellCmd);
        if (res.ok && res.result) {
          setShellRun({ command: shellCmd, result: res.result });
        } else {
          setShellRun({ command: shellCmd, error: res.error || "Command failed." });
        }
      } catch (err) {
        setShellRun({
          command: shellCmd,
          error: err instanceof Error ? err.message : "Command failed.",
        });
      } finally {
        setShellRunning(false);
        inputRef.current?.focus({ preventScroll: true });
      }
      return;
    }

    if (isNewChat && !effectiveWs) return;

    const encoded = encodeModelSelection(descriptor, modelId, effort);
    const res = await novaApi.sendSessionPrompt({
      workspacePath: effectiveWs || undefined,
      conversationId:
        !isNewChat && session && (running || !session.conversationId.startsWith("pending-"))
          ? session.conversationId
          : undefined,
      prompt: cleaned,
      model: encoded.model,
      effort: encoded.effort,
      agentProvider: provider,
      permissionPreset,
      sandboxEnabled: provider === "agy" ? sandboxEnabled : undefined,
      extraDirs: (provider === "agy" || provider === "claude_cli") && extraDirs.length > 0 ? extraDirs : undefined,
      customAgent: (provider === "agy" || provider === "claude_cli") && customAgent.trim() ? customAgent.trim() : null,
      remoteAgent: provider === "agy" && remoteAgent ? true : undefined,
      remoteProject:
        provider === "agy" && remoteAgent && remoteProject.trim()
          ? remoteProject.trim()
          : undefined,
      newProject: provider === "agy" && remoteAgent && newProject ? true : undefined,
      disableSlashCommands:
        (provider === "agy" || provider === "claude_cli") && disableSlashCommands ? true : undefined,
      jsonSchema:
        (provider === "agy" || provider === "claude_cli") && jsonSchema.trim() ? jsonSchema.trim() : undefined,
      serviceTier: provider === "codex_cli" ? serviceTier : undefined,
      orchestratorPlanner:
        provider === "agy" && isOrchestratorModelId(modelId)
          ? orchestratorPlanner || undefined
          : undefined,
      orchestratorExecutor:
        provider === "agy" && isOrchestratorModelId(modelId)
          ? orchestratorExecutor || undefined
          : undefined,
      imageDataUrl: clearDraft ? images[0]?.dataUrl ?? null : null,
      images: clearDraft ? images.map((img) => ({ dataUrl: img.dataUrl, name: img.name })) : [],
      files: clearDraft
        ? files.map((f) => ({
            name: f.name,
            kind: f.kind === "text" ? "text" : "file",
            mimeType: f.mimeType,
            size: f.size,
            dataUrl: f.dataUrl || undefined,
            textContent: f.textContent,
          }))
        : [],
      useWorktree: isNewChat && useWorktree ? true : undefined,
      worktreeBranch:
        isNewChat && useWorktree && worktreeBranch.trim() ? worktreeBranch.trim() : undefined,
    });

    if (res.ok) {
      resetDraft();
      setNotice(null);
      if (isNewChat) {
        onStarted?.();
      } else {
        inputRef.current?.focus({ preventScroll: true });
      }
    } else {
      setNotice(res.error ?? "Failed");
    }
  };

  const send = () => sendRawPrompt(text, true);
  const isInlineShellDraft = text.trimStart().startsWith("!");
  const hasAgySessionOptions =
    (provider === "agy" && sandboxEnabled) ||
    ((provider === "agy" || provider === "claude_cli") &&
      (extraDirs.length > 0 ||
        Boolean(customAgent.trim()) ||
        disableSlashCommands ||
        Boolean(jsonSchema.trim()))) ||
    (provider === "agy" && remoteAgent);
  const shellOutputText = shellRun?.result
    ? [shellRun.result.stdout.trimEnd(), shellRun.result.stderr.trimEnd()]
        .filter(Boolean)
        .join("\n")
    : "";

  const defaultModelOptionLabel = isNewChat
    ? `${descriptor.shortName} default`
    : "Current model";

  const triggerFallbackLabel =
    !isNewChat && session?.modelName?.trim()
      ? session.modelName.trim()
      : defaultModelOptionLabel;

  const placeholder = isNewChat
    ? "Ask anything…"
    : compact
      ? "Ask anything…"
      : running
        ? "Steer agent or queue a follow-up…"
        : "Reply or continue…";

  const showControls = !running && (!isNewChat || Boolean(effectiveWs));

  return (
    <div
      className={`cockpit ${isNewChat ? "newrun" : "nova-session-agent-cockpit"} ${compact ? "is-compact" : ""}`}
    >
      {isNewChat && !workspacePath && (
        <div className="project-picker-topline">
          <div className="project-picker-selection">
            <FolderOpen size={17} />
            <span className={ws ? "has-project" : ""} title={ws || undefined}>
              {ws ? workspaceLabelFromPath(ws) || ws : "No project selected"}
            </span>
          </div>
          <button
            type="button"
            className="nova-btn nova-btn-primary project-folder-button"
            onClick={async () => {
              try {
                const { open } = await import("@tauri-apps/plugin-dialog");
                const selected = await open({
                  directory: true,
                  multiple: false,
                  title: "Select project folder",
                });
                if (typeof selected === "string") {
                  setWs(selected);
                  setNotice(null);
                }
              } catch {
                setNotice("Could not open the folder picker.");
              }
            }}
          >
            <FolderOpen size={15} /> Choose project folder
          </button>
        </div>
      )}

      {!isNewChat && notice && <div className="ide-note-small">{notice}</div>}
      {!isNewChat && session && queued > 0 && (
        <div className="composer-queue-card" role="region" aria-label="Queued Messages">
          <button
            type="button"
            className="composer-queue-head"
            aria-expanded={!queueCollapsed}
            onClick={() => setQueueCollapsed((prev) => !prev)}
          >
            <div className="composer-queue-head-left">
              <span className="composer-queue-title">Queued Messages</span>
              <span className="composer-queue-count">{queued}</span>
              <span className="composer-queue-sub">Sends after agent finishes working</span>
            </div>
            <ChevronDown
              size={13}
              className={`composer-queue-chevron${queueCollapsed ? " is-collapsed" : ""}`}
            />
          </button>

          {!queueCollapsed && (
            <div className="composer-queue-list">
              {queuedMessages.map((msg, idx) => {
                const isEditing = editingQueueIdx === idx;
                const isBusy = queueBusyIdx === idx;
                return (
                  <div key={`${idx}-${msg.slice(0, 24)}`} className="composer-queue-item">
                    {isEditing ? (
                      <>
                        <input
                          type="text"
                          className="composer-queue-edit-input"
                          value={editingQueueText}
                          autoFocus
                          disabled={isBusy}
                          aria-label="Edit queued message"
                          onChange={(e) => setEditingQueueText(e.target.value)}
                          onKeyDown={(e) => {
                            if (e.key === "Enter") {
                              e.preventDefault();
                              if (editingQueueText.trim()) {
                                void handleQueueAction("update", idx, editingQueueText);
                              }
                            } else if (e.key === "Escape") {
                              e.preventDefault();
                              setEditingQueueIdx(null);
                              setEditingQueueText("");
                            }
                          }}
                        />
                        <div className="composer-queue-actions">
                          <button
                            type="button"
                            className="composer-queue-action-btn"
                            title="Save message"
                            aria-label="Save queued message"
                            disabled={isBusy || !editingQueueText.trim()}
                            onClick={() => void handleQueueAction("update", idx, editingQueueText)}
                          >
                            <Check size={12} />
                          </button>
                          <button
                            type="button"
                            className="composer-queue-action-btn"
                            title="Cancel edit"
                            aria-label="Cancel edit"
                            disabled={isBusy}
                            onClick={() => {
                              setEditingQueueIdx(null);
                              setEditingQueueText("");
                            }}
                          >
                            <X size={12} />
                          </button>
                        </div>
                      </>
                    ) : (
                      <>
                        <span className="composer-queue-text" title={msg}>
                          {msg}
                        </span>
                        <div className="composer-queue-actions">
                          <button
                            type="button"
                            className="composer-queue-action-btn"
                            title="Send now (interrupts current turn)"
                            aria-label="Send queued message now"
                            disabled={isBusy}
                            onClick={() => void handleQueueAction("send_now", idx)}
                          >
                            <ArrowRight size={13} />
                          </button>
                          <button
                            type="button"
                            className="composer-queue-action-btn"
                            title="Edit queued message"
                            aria-label="Edit queued message"
                            disabled={isBusy}
                            onClick={() => {
                              setEditingQueueIdx(idx);
                              setEditingQueueText(msg);
                            }}
                          >
                            <Pencil size={12} />
                          </button>
                          <button
                            type="button"
                            className="composer-queue-action-btn is-danger"
                            title="Remove from queue"
                            aria-label="Delete queued message"
                            disabled={isBusy}
                            onClick={() => void handleQueueAction("delete", idx)}
                          >
                            <Trash2 size={12} />
                          </button>
                        </div>
                      </>
                    )}
                  </div>
                );
              })}
            </div>
          )}
        </div>
      )}

      {shellRun && (
        <div className="composer-shell-card" aria-live="polite">
          <div className="composer-shell-head">
            <div className="composer-shell-cmd" title={shellRun.command}>
              <Terminal size={12} />
              <code>! {shellRun.command}</code>
            </div>
            <div className="composer-shell-actions">
              {shellRunning ? (
                <span className="composer-shell-exit is-running">Running…</span>
              ) : shellRun.result ? (
                <span
                  className={`composer-shell-exit ${
                    shellRun.result.exitCode === 0 && !shellRun.result.timedOut
                      ? "is-ok"
                      : "is-err"
                  }`}
                >
                  {shellRun.result.timedOut
                    ? "Timed out"
                    : `exit ${shellRun.result.exitCode}`}{" "}
                  · {shellRun.result.durationMs}ms
                </span>
              ) : (
                <span className="composer-shell-exit is-err">Error</span>
              )}
              {shellRun.result && (
                <>
                  <button
                    type="button"
                    className="composer-shell-btn"
                    title="Copy output"
                    onClick={() => void novaApi.copyToClipboard(shellOutputText)}
                  >
                    <Copy size={11} />
                  </button>
                  <button
                    type="button"
                    className="composer-shell-btn"
                    title="Insert command & output into message for agent"
                    onClick={() => {
                      const snippet = [
                        `I ran \`${shellRun.command}\` (exit ${shellRun.result!.exitCode}):`,
                        "```",
                        shellOutputText || "(no output)",
                        "```",
                        "",
                      ].join("\n");
                      setText((prev) => (prev.trim() ? `${snippet}${prev}` : snippet));
                      setShellRun(null);
                      window.requestAnimationFrame(() => {
                        const el = inputRef.current;
                        if (el) {
                          el.focus({ preventScroll: true });
                          autoResizeComposerTextarea(el, minTextareaH);
                        }
                      });
                    }}
                  >
                    <CornerDownLeft size={11} />
                    <span>Ask agent</span>
                  </button>
                </>
              )}
              <button
                type="button"
                className="composer-shell-btn"
                title="Dismiss"
                onClick={() => setShellRun(null)}
              >
                <X size={11} />
              </button>
            </div>
          </div>
          {!shellRunning && (
            <pre className="composer-shell-body">
              {shellRun.error ? shellRun.error : shellOutputText || "(no output)"}
            </pre>
          )}
        </div>
      )}

      {btwCard && (
        <div className="composer-btw-card" role="region" aria-label="/btw side question">
          <div className="composer-btw-head">
            <span className="composer-shell-cmd" title={btwCard.question}>
              <MessageSquare size={11} />
              <strong>/btw</strong>
              <span>{btwCard.question}</span>
            </span>
            <div className="composer-shell-actions">
              {btwCard.loading ? (
                <span className="composer-shell-exit is-running">asking…</span>
              ) : (
                btwCard.answer && (
                  <button
                    type="button"
                    className="composer-shell-btn"
                    title="Copy answer"
                    onClick={() => {
                      void novaApi.copyToClipboard(btwCard.answer || "");
                    }}
                  >
                    <Copy size={10} />
                    <span>Copy</span>
                  </button>
                )
              )}
              <button
                type="button"
                className="composer-shell-btn"
                title="Dismiss /btw card"
                onClick={() => setBtwCard(null)}
              >
                <X size={11} />
              </button>
            </div>
          </div>
          {!btwCard.loading && (
            <div className="composer-btw-body">
              {btwCard.error ? (
                <span style={{ color: "#fca5a5" }}>{btwCard.error}</span>
              ) : (
                btwCard.answer
              )}
            </div>
          )}
        </div>
      )}

      {hasAgySessionOptions && (
        <div className="composer-option-chips" aria-label="Active AGY CLI options">
          {remoteAgent && (
            <span
              className="composer-option-chip is-remote"
              title={`AGY --remote-agent${remoteProject.trim() ? ` --project ${remoteProject.trim()}` : ""}${newProject ? " --new-project" : ""}`}
            >
              <Cloud size={11} />
              <span>
                Remote
                {remoteProject.trim() ? `: ${remoteProject.trim()}` : ""}
                {newProject ? " (new)" : ""}
              </span>
              <button
                type="button"
                aria-label="Disable remote agent"
                onClick={() => {
                  setRemoteAgent(false);
                  setNewProject(false);
                }}
              >
                <X size={10} />
              </button>
            </span>
          )}
          {disableSlashCommands && (
            <span
              className="composer-option-chip"
              title="AGY --disable-slash-commands enabled"
            >
              <Ban size={11} />
              <span>No slash</span>
              <button
                type="button"
                aria-label="Re-enable slash commands"
                onClick={() => setDisableSlashCommands(false)}
              >
                <X size={10} />
              </button>
            </span>
          )}
          {jsonSchema.trim() && (
            <span
              className="composer-option-chip"
              title={`AGY --json-schema ${jsonSchema.trim()}`}
            >
              <Braces size={11} />
              <span>JSON Schema</span>
              <button
                type="button"
                aria-label="Clear JSON schema"
                onClick={() => setJsonSchema("")}
              >
                <X size={10} />
              </button>
            </span>
          )}
          {sandboxEnabled && (
            <span className="composer-option-chip is-sandbox" title="AGY --sandbox enabled">
              <ShieldCheck size={11} />
              <span>Sandbox</span>
              <button
                type="button"
                aria-label="Disable sandbox"
                onClick={() => setSandboxEnabled(false)}
              >
                <X size={10} />
              </button>
            </span>
          )}
          {customAgent.trim() && (
            <span className="composer-option-chip is-agent" title={`AGY --agent ${customAgent}`}>
              <Bot size={11} />
              <span>{customAgent}</span>
              <button
                type="button"
                aria-label="Clear custom agent"
                onClick={() => setCustomAgent("")}
              >
                <X size={10} />
              </button>
            </span>
          )}
          {extraDirs.map((dir) => (
            <span key={dir} className="composer-option-chip" title={`--add-dir ${dir}`}>
              <FolderPlus size={11} />
              <span>{workspaceLabelFromPath(dir)}</span>
              <button
                type="button"
                aria-label={`Remove extra folder ${workspaceLabelFromPath(dir)}`}
                onClick={() =>
                  setExtraDirs((prev) =>
                    prev.filter((d) => d.toLowerCase() !== dir.toLowerCase())
                  )
                }
              >
                <X size={10} />
              </button>
            </span>
          ))}
        </div>
      )}

      <AttachmentStrip
        images={images}
        files={files}
        onRemove={(id) => setImages((prev) => prev.filter((item) => item.id !== id))}
        onRemoveFile={(id) => setFiles((prev) => prev.filter((item) => item.id !== id))}
      />

      <input
        ref={fileInputRef}
        type="file"
        multiple
        hidden
        onChange={async (e) => {
          const picked = e.target.files ? Array.from(e.target.files) : [];
          e.target.value = "";
          if (picked.length > 0) {
            await appendIncomingFiles(picked);
          }
        }}
      />

      <div className="nova-agent-composer">
        {isInlineShellDraft && (
          <div className="composer-shell-hint">
            <Terminal size={11} />
            <span>Quick shell — Enter runs directly in workspace (no AI tokens used)</span>
          </div>
        )}
        <div className="nova-composer-input-row" ref={inputRowRef}>
          <textarea
            ref={inputRef}
            rows={1}
            className="nova-textarea cockpit-input"
            value={text}
            disabled={!cliOk && !running && !isInlineShellDraft}
            placeholder={placeholder}
            onChange={(e) => {
              setText(e.target.value);
              setCaretPos(e.target.selectionStart ?? e.target.value.length);
              setAutocompleteDismissed(false);
              autoResizeComposerTextarea(e.currentTarget, minTextareaH);
            }}
            onClick={(e) => {
              setCaretPos(e.currentTarget.selectionStart ?? e.currentTarget.value.length);
            }}
            onKeyUp={(e) => {
              if (!["ArrowUp", "ArrowDown", "Enter", "Tab", "Escape"].includes(e.key)) {
                setCaretPos(e.currentTarget.selectionStart ?? e.currentTarget.value.length);
              }
            }}
            onPaste={(e) => void handlePaste(e)}
            onKeyDown={(e) => {
              if (autocompleteOpen && autocompleteItemsCount > 0) {
                if (e.key === "ArrowDown") {
                  e.preventDefault();
                  setAutocompleteIndex((i) => (i + 1) % autocompleteItemsCount);
                  return;
                }
                if (e.key === "ArrowUp") {
                  e.preventDefault();
                  setAutocompleteIndex(
                    (i) => (i - 1 + autocompleteItemsCount) % autocompleteItemsCount
                  );
                  return;
                }
                if (e.key === "Escape") {
                  e.preventDefault();
                  setAutocompleteDismissed(true);
                  return;
                }
                if (e.key === "Tab" || (e.key === "Enter" && !e.shiftKey)) {
                  e.preventDefault();
                  const idx = Math.min(autocompleteIndex, autocompleteItemsCount - 1);
                  if (activeTrigger?.kind === "slash") {
                    const picked = filteredSlashCommands[idx];
                    if (picked) applyAutocompleteValue(`/${picked.name} `);
                  } else if (activeTrigger?.kind === "file") {
                    const picked = fileMatches[idx];
                    if (picked) applyAutocompleteValue(`@${picked} `);
                  }
                  return;
                }
              }
              if (e.key === "Enter" && !e.shiftKey) {
                e.preventDefault();
                void send();
              }
            }}
          />

          {autocompleteOpen &&
            createPortal(
              <div
                ref={autocompleteMenuRef}
                className="composer-autocomplete-menu is-portaled"
                data-nova-island-hover-region={autocompletePosition ? "true" : undefined}
                style={{
                  top: `${autocompletePosition?.top ?? -10000}px`,
                  left: `${autocompletePosition?.left ?? 8}px`,
                  width: `${Math.max(280, Math.min(440, inputRowRef.current?.offsetWidth ?? 340))}px`,
                  maxHeight: autocompletePosition ? `${autocompletePosition.maxHeight}px` : undefined,
                  visibility: autocompletePosition ? "visible" : "hidden",
                }}
                role="listbox"
                aria-label={
                  activeTrigger?.kind === "slash" ? "Slash commands and skills" : "Workspace files"
                }
              >
                <div className="nova-popover-heading">
                  {activeTrigger?.kind === "slash"
                    ? `Commands & Skills (${filteredSlashCommands.length})`
                    : "Mention Workspace File"}
                </div>
                {activeTrigger?.kind === "slash" &&
                  filteredSlashCommands.map((cmd, idx) => (
                    <button
                      key={cmd.name}
                      type="button"
                      role="option"
                      aria-selected={idx === autocompleteIndex}
                      className={`composer-ac-item ${idx === autocompleteIndex ? "is-active" : ""}`}
                      onMouseEnter={() => setAutocompleteIndex(idx)}
                      onMouseDown={(e) => e.preventDefault()}
                      onClick={(e) => {
                        notifyIslandPopoverSelect(e);
                        applyAutocompleteValue(`/${cmd.name} `);
                      }}
                    >
                      <Terminal size={12} className="composer-ac-icon" />
                      <span className="composer-ac-copy">
                        <span className="composer-ac-title-row">
                          <span className="composer-ac-name">/{cmd.name}</span>
                          {cmd.isNovaClient && <span className="composer-ac-badge">NOVA</span>}
                        </span>
                        {cmd.description && (
                          <small className="composer-ac-desc">{cmd.description}</small>
                        )}
                      </span>
                    </button>
                  ))}

                {activeTrigger?.kind === "file" &&
                  fileLoading &&
                  fileMatches.length === 0 && (
                    <div className="composer-ac-empty">Searching workspace files…</div>
                  )}

                {activeTrigger?.kind === "file" &&
                  fileMatches.map((filePath, idx) => (
                    <button
                      key={filePath}
                      type="button"
                      role="option"
                      aria-selected={idx === autocompleteIndex}
                      className={`composer-ac-item ${idx === autocompleteIndex ? "is-active" : ""}`}
                      onMouseEnter={() => setAutocompleteIndex(idx)}
                      onMouseDown={(e) => e.preventDefault()}
                      onClick={(e) => {
                        notifyIslandPopoverSelect(e);
                        applyAutocompleteValue(`@${filePath} `);
                      }}
                    >
                      <FileCode2 size={12} className="composer-ac-icon" />
                      <span className="composer-ac-copy">
                        <span className="composer-ac-name">{filePath}</span>
                      </span>
                    </button>
                  ))}
              </div>,
              document.body
            )}
        </div>

        <div className="nova-composer-toolbar">
          <div className="nova-composer-tools-left">
            <div className="nova-composer-add-wrap" ref={attachWrapRef}>
              <button
                type="button"
                className={`nova-composer-add ${images.length + files.length > 0 || hasAgySessionOptions ? "has-attachments" : ""}`}
                aria-label="Add attachment or options"
                aria-expanded={attachmentMenuOpen}
                title="Add attachment or CLI options"
                onClick={() => setAttachmentMenuOpen((open) => !open)}
              >
                <Plus size={17} />
                {images.length + files.length > 0 && <span>{images.length + files.length}</span>}
              </button>
              {attachmentMenuOpen &&
                createPortal(
                  <div
                    ref={attachmentMenuRef}
                    className="nova-composer-menu is-portaled"
                    data-nova-island-hover-region={attachmentMenuPosition ? "true" : undefined}
                    style={{
                      top: `${attachmentMenuPosition?.top ?? -10000}px`,
                      left: `${attachmentMenuPosition?.left ?? 8}px`,
                      visibility: attachmentMenuPosition ? "visible" : "hidden",
                    }}
                    role="menu"
                  >
                    <div className="nova-popover-heading" role="presentation">
                      Add to chat
                    </div>
                    <button
                      type="button"
                      role="menuitem"
                      onClick={(e) => {
                        notifyIslandPopoverSelect(e);
                        setAttachmentMenuOpen(false);
                        openNativeFilePicker(fileInputRef.current);
                      }}
                    >
                      <Paperclip size={15} />
                      <span>Attach files</span>
                      <kbd>Ctrl V</kbd>
                    </button>
                    <button
                      type="button"
                      role="menuitem"
                      onClick={async (e) => {
                        notifyIslandPopoverSelect(e);
                        setAttachmentMenuOpen(false);
                        const r = await withNativeDialog(() => novaApi.captureScreenSnip());
                        if (r.ok && r.dataUrl) {
                          appendImages([
                            {
                              id: `snip-${Date.now()}`,
                              dataUrl: r.dataUrl,
                              name: `screen-${new Date().toTimeString().slice(0, 8).replace(/:/g, "")}.png`,
                            },
                          ]);
                        }
                      }}
                    >
                      <Camera size={15} />
                      <span>Capture screen</span>
                    </button>
                    {(provider === "agy" || provider === "claude_cli") && (
                      <>
                        <div className="nova-composer-menu-sep" role="separator" />
                        <div className="nova-popover-heading" role="presentation">
                          {provider === "claude_cli" ? "Claude CLI options" : "AGY CLI options"}
                        </div>
                        <button
                          type="button"
                          role="menuitem"
                          onClick={async (e) => {
                            notifyIslandPopoverSelect(e);
                            setAttachmentMenuOpen(false);
                            try {
                              const { open } = await import("@tauri-apps/plugin-dialog");
                              const selected = await withNativeDialog(() =>
                                open({
                                  directory: true,
                                  multiple: false,
                                  title: "Add extra folder (--add-dir)",
                                })
                              );
                              if (typeof selected === "string" && selected.trim()) {
                                const clean = selected.trim();
                                if (
                                  effectiveWs &&
                                  clean.toLowerCase() === effectiveWs.toLowerCase()
                                ) {
                                  return;
                                }
                                setExtraDirs((prev) =>
                                  prev.some((d) => d.toLowerCase() === clean.toLowerCase())
                                    ? prev
                                    : [...prev, clean]
                                );
                              }
                            } catch {
                              setNotice("Could not open folder picker.");
                            }
                          }}
                        >
                          <FolderPlus size={15} />
                          <span>Add extra folder</span>
                        </button>
                        {provider === "agy" && (
                          <button
                            type="button"
                            role="menuitemcheckbox"
                            aria-checked={sandboxEnabled}
                            className={`nova-composer-menu-toggle ${sandboxEnabled ? "is-checked" : ""}`}
                            onClick={() => {
                              setSandboxEnabled((v) => !v);
                            }}
                          >
                            <ShieldCheck size={15} />
                            <span>Terminal sandbox</span>
                            {sandboxEnabled && <Check size={13} className="nova-composer-menu-check" />}
                          </button>
                        )}
                        {availableCustomAgents.length > 0 && (
                          <NovaSelect
                            compact
                            insideIslandPopover
                            className="nova-composer-menu-select"
                            ariaLabel="Custom agent"
                            leadingIcon={<Bot size={13} />}
                            value={customAgent}
                            options={[
                              { value: "", label: "Default agent" },
                              ...availableCustomAgents.map((ag) => ({
                                value: ag,
                                label: ag,
                              })),
                            ]}
                            onChange={setCustomAgent}
                          />
                        )}
                        <div className="nova-composer-menu-sep" />
                        {provider === "agy" && (
                          <button
                            type="button"
                            role="menuitemcheckbox"
                            aria-checked={remoteAgent}
                            className={`nova-composer-menu-toggle ${remoteAgent ? "is-checked" : ""}`}
                            onClick={() => {
                              setRemoteAgent((v) => !v);
                            }}
                          >
                            <Cloud size={15} />
                            <span>Cloud remote agent</span>
                            {remoteAgent && <Check size={13} className="nova-composer-menu-check" />}
                          </button>
                        )}
                        {provider === "agy" && remoteAgent && (
                          <>
                            <input
                              type="text"
                              className="nova-input composer-menu-subinput"
                              placeholder="Remote project (--project)"
                              aria-label="Remote project ID or name"
                              value={remoteProject}
                              onChange={(e) => setRemoteProject(e.target.value)}
                            />
                            <button
                              type="button"
                              role="menuitemcheckbox"
                              aria-checked={newProject}
                              className={`nova-composer-menu-toggle ${newProject ? "is-checked" : ""}`}
                              onClick={() => setNewProject((v) => !v)}
                            >
                              <FolderPlus size={15} />
                              <span>Create new project</span>
                              {newProject && <Check size={13} className="nova-composer-menu-check" />}
                            </button>
                          </>
                        )}
                        <button
                          type="button"
                          role="menuitemcheckbox"
                          aria-checked={disableSlashCommands}
                          className={`nova-composer-menu-toggle ${disableSlashCommands ? "is-checked" : ""}`}
                          onClick={() => setDisableSlashCommands((v) => !v)}
                        >
                          <Ban size={15} />
                          <span>Disable slash commands</span>
                          {disableSlashCommands && (
                            <Check size={13} className="nova-composer-menu-check" />
                          )}
                        </button>
                        <input
                          type="text"
                          className="nova-input composer-menu-subinput"
                          placeholder="JSON Schema (--json-schema)"
                          aria-label="JSON schema string or file path"
                          value={jsonSchema}
                          onChange={(e) => setJsonSchema(e.target.value)}
                        />
                      </>
                    )}
                  </div>,
                  document.body
                )}
            </div>

            {isNewChat ? (
              <AgentProviderPicker
                agents={enabledAgents}
                value={provider}
                onChange={setSelectedProvider}
                onOpen={() => setAttachmentMenuOpen(false)}
              />
            ) : (
              provider !== "agy" && (
                <span className="agent-runtime-chip" title={`${descriptor.displayName} thread`}>
                  <AgentBrandIcon descriptor={descriptor} />
                  {descriptor.displayName}
                </span>
              )
            )}

            {showControls && caps.modelSelection && (
              <ModelEffortPicker
                descriptor={descriptor}
                modelId={modelId}
                effort={effort}
                serviceTier={serviceTier}
                orchestratorPlanner={orchestratorPlanner}
                orchestratorExecutor={orchestratorExecutor}
                defaultOptionLabel={defaultModelOptionLabel}
                defaultMetaLabel="CLI config"
                triggerFallbackLabel={triggerFallbackLabel}
                onOpen={() => setAttachmentMenuOpen(false)}
                onChange={(nextModel, nextEffort, extras) => {
                  setModelId(nextModel);
                  setEffort(nextEffort);
                  if (extras?.serviceTier !== undefined) {
                    setServiceTier(extras.serviceTier);
                  }
                  if (extras?.orchestratorPlanner !== undefined) {
                    setOrchestratorPlanner(extras.orchestratorPlanner);
                  }
                  if (extras?.orchestratorExecutor !== undefined) {
                    setOrchestratorExecutor(extras.orchestratorExecutor);
                  }
                }}
              />
            )}

            {showControls && (caps.usageTracking || provider === "claude_cli") && (
              <AgentUsagePopover
                descriptor={descriptor}
                agentConfig={cfgForProvider}
                onOpen={() => setAttachmentMenuOpen(false)}
              />
            )}

            {isNewChat && showControls && workspaceGitInfo?.isGitRepo !== false && (
              <WorktreePicker
                workspaceName={effectiveWsLabel}
                currentBranch={resolvedCurrentBranch}
                enabled={useWorktree}
                branch={worktreeBranch}
                onToggle={(next) => {
                  setUseWorktree(next);
                  if (!next) setWorktreeBranch("");
                }}
                onBranchChange={setWorktreeBranch}
                onOpen={() => setAttachmentMenuOpen(false)}
                onDone={() => inputRef.current?.focus({ preventScroll: true })}
              />
            )}

            {!isNewChat &&
              session &&
              (session.contextWindowTokens ?? 0) > 0 && (
                <ContextMeterPopover
                  usedTokens={session.contextUsedTokens ?? 0}
                  windowTokens={session.contextWindowTokens ?? 0}
                  costUsd={session.sessionCostUsd}
                  disabled={running}
                  onOpen={() => setAttachmentMenuOpen(false)}
                  onCompact={() => void sendRawPrompt("/compact", false)}
                />
              )}
          </div>

          <div className="nova-composer-tools-right">
            {showControls && descriptor.permissionPresets.length > 0 && (
              <PermissionPresetPicker
                value={permissionPreset}
                options={descriptor.permissionPresets}
                ariaLabel={`${descriptor.shortName} CLI permissions`}
                onOpen={() => setAttachmentMenuOpen(false)}
                onSelect={handleSelectPermission}
              />
            )}

            <div className="nova-composer-actions">
              <button
                type="button"
                className="nova-composer-send"
                disabled={
                  shellRunning ||
                  (isNewChat && !effectiveWs) ||
                  (!cliOk && !running && !isInlineShellDraft) ||
                  (!text.trim() && images.length === 0 && files.length === 0)
                }
                onClick={() => void send()}
                aria-label={isInlineShellDraft ? "Run shell command" : "Send message"}
                title={isInlineShellDraft ? "Run shell command" : "Send message"}
              >
                {isInlineShellDraft ? (
                  <CornerDownLeft size={13} strokeWidth={2.2} />
                ) : (
                  <svg
                    width="13"
                    height="13"
                    viewBox="0 0 16 16"
                    fill="none"
                    aria-hidden="true"
                    style={{ transform: "translateX(0.5px)" }}
                  >
                    <path
                      d="M2.35 2.45C2.15 2.02 2.6 1.58 3.03 1.79L14.35 7.38C14.88 7.64 14.88 8.36 14.35 8.62L3.03 14.21C2.6 14.42 2.15 13.98 2.35 13.55L4.12 8.92C4.19 8.74 4.36 8.62 4.56 8.62H8.55C8.9 8.62 9.18 8.34 9.18 8C9.18 7.66 8.9 7.38 8.55 7.38H4.56C4.36 7.38 4.19 7.26 4.12 7.08L2.35 2.45Z"
                      fill="currentColor"
                    />
                  </svg>
                )}
              </button>
              {running && session && (
                <button
                  type="button"
                  className="nova-composer-stop"
                  aria-label="Stop this run"
                  title="Stop this run"
                  onClick={() => void novaApi.stopSession(session.conversationId)}
                >
                  <Square size={10} fill="currentColor" strokeWidth={0} />
                </button>
              )}
            </div>
          </div>
        </div>
      </div>

      {isNewChat && notice && <div className="ide-note-small">{notice}</div>}
      {!isNewChat && !cliOk && !running && (
        <div className="ide-note-small">
          {descriptor.displayName} not found — reply works only while a run is active.
        </div>
      )}
    </div>
  );
};

export interface CockpitProps {
  snapshot: NovaSnapshot;
  session: AgentSession | null;
  compact?: boolean;
  initialPrompt?: string;
  initialPromptSeq?: number;
  onRequestNewChat?: () => void;
}

/** Unified bottom bar for replying/steering an existing session. */
export const SessionCockpit: React.FC<CockpitProps> = ({
  snapshot,
  session,
  compact = false,
  initialPrompt,
  initialPromptSeq,
  onRequestNewChat,
}) => (
  <UnifiedAgentComposer
    snapshot={snapshot}
    session={session}
    compact={compact}
    isNewChat={false}
    initialPrompt={initialPrompt}
    initialPromptSeq={initialPromptSeq}
    onRequestNewChat={onRequestNewChat}
  />
);

/** Start a brand-new headless run in any workspace (supports text + images + agent picker). */
export const NewRunBar: React.FC<{
  snapshot: NovaSnapshot;
  workspacePath?: string;
  onStarted?: () => void;
  initialPrompt?: string;
  initialPromptSeq?: number;
  initialImages?: AttachedImageItem[];
}> = ({ snapshot, workspacePath, onStarted, initialPrompt, initialPromptSeq, initialImages }) => (
  <UnifiedAgentComposer
    snapshot={snapshot}
    workspacePath={workspacePath}
    isNewChat={true}
    onStarted={onStarted}
    initialPrompt={initialPrompt}
    initialPromptSeq={initialPromptSeq}
    initialImages={initialImages}
  />
);
