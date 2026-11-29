import React, { useEffect, useMemo, useRef, useState } from "react";
import { createPortal } from "react-dom";
import {
  Camera,
  Check,
  ChevronDown,
  FolderOpen,
  ImagePlus,
  Plus,
  Send,
  Square,
  X,
} from "lucide-react";
import {
  AgentDescriptor,
  AgentProvider,
  AgentSession,
  NovaSnapshot,
  PermissionMode,
} from "../types";
import { Lang } from "../i18n";
import { novaApi } from "../lib/novaClient";
import { notifyIslandPopoverSelect } from "../lib/islandHover";
import {
  getRecentProjectPaths,
  rememberRecentProjectPath,
  workspaceLabelFromPath,
} from "../lib/projectHistory";
import {
  encodeModelSelection,
  formatLocalizedPermission,
  getAgentDescriptor,
  getEnabledAgentDescriptors,
  resolveDefaultAgentProvider,
  resolveInitialComposerState,
} from "../agents/registry";
import { useIslandPopover } from "./IslandPopover";
import { ModelEffortPicker } from "./ModelEffortPicker";
import { AgentUsagePopover } from "./AgentUsagePopover";

const MAX_IMAGES = 8;
const MAX_IMAGE_BYTES = 20 * 1024 * 1024;
const IMAGE_EXT_RE = /\.(png|jpe?g|webp|gif|bmp)$/i;

export interface AttachedImageItem {
  id: string;
  dataUrl: string;
  name: string;
}

export function isSupportedImageFile(file: File): boolean {
  return file.type.startsWith("image/") || IMAGE_EXT_RE.test(file.name || "");
}

export function fileToDataUrl(file: File): Promise<string | null> {
  if (!isSupportedImageFile(file) || file.size <= 0 || file.size > MAX_IMAGE_BYTES) {
    return Promise.resolve(null);
  }
  return new Promise((resolve) => {
    const reader = new FileReader();
    reader.onload = () => resolve(typeof reader.result === "string" ? reader.result : null);
    reader.onerror = () => resolve(null);
    reader.readAsDataURL(file);
  });
}

async function filesToAttachedImages(files: Iterable<File>): Promise<AttachedImageItem[]> {
  const out: AttachedImageItem[] = [];
  let idx = 0;
  for (const f of files) {
    if (out.length >= MAX_IMAGES) break;
    const dataUrl = await fileToDataUrl(f);
    if (dataUrl) {
      idx += 1;
      const fallbackExt = f.type.split("/")[1]?.replace("jpeg", "jpg") || "png";
      out.push({
        id: `img-${Date.now()}-${idx}-${Math.random().toString(36).slice(2, 7)}`,
        dataUrl,
        name: f.name?.trim() || `pasted-${idx}.${fallbackExt}`,
      });
    }
  }
  return out;
}

function extractImageFilesFromClipboard(dt: DataTransfer | null): File[] {
  if (!dt) return [];
  const collected: File[] = [];
  if (dt.items && dt.items.length > 0) {
    for (let i = 0; i < dt.items.length; i += 1) {
      const item = dt.items[i];
      if (item.kind === "file") {
        const f = item.getAsFile();
        if (f && isSupportedImageFile(f)) collected.push(f);
      }
    }
  }
  if (collected.length === 0 && dt.files && dt.files.length > 0) {
    for (let i = 0; i < dt.files.length; i += 1) {
      const f = dt.files[i];
      if (isSupportedImageFile(f)) collected.push(f);
    }
  }
  return collected;
}

function autoResizeComposerTextarea(el: HTMLTextAreaElement | null, minHeight: number) {
  if (!el) return;
  el.style.height = "auto";
  el.style.height = `${Math.min(112, Math.max(minHeight, el.scrollHeight))}px`;
}

export const AgentBrandIcon: React.FC<{
  descriptor: Pick<AgentDescriptor, "id" | "iconPath">;
  className?: string;
}> = ({ descriptor, className = "" }) => (
  <img
    src={descriptor.iconPath}
    className={`agent-brand-icon is-${descriptor.id.replace(/_/g, "-")} ${className}`}
    alt=""
    aria-hidden="true"
  />
);

const AttachmentStrip: React.FC<{
  images: AttachedImageItem[];
  onRemove: (id: string) => void;
}> = ({ images, onRemove }) => {
  if (images.length === 0) return null;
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
    </div>
  );
};

export const PERMISSION_OPTIONS: Array<{ id: PermissionMode; label: string; hint: string }> = [
  {
    id: "follow_agy",
    label: "Follow AGY",
    hint: "Antigravity decides (Turbo / Auto / Default). No extra popups.",
  },
  { id: "turbo", label: "Turbo", hint: "Allow everything without asking." },
  { id: "smart_auto", label: "Smart", hint: "Auto-allow safe commands, ask for risky ones." },
  {
    id: "request_review",
    label: "Review",
    hint: "Ask in NOVA for every command. AGY’s CLI sandbox still blocks paths outside this workspace.",
  },
];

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
    measureWidth: () => menuRef.current?.offsetWidth || 270,
    measureHeight: () =>
      Math.min(240, menuRef.current?.scrollHeight ?? options.length * 42 + 10),
    minHeight: 90,
    gap: 7,
    margin: 8,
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

export const PermissionPill: React.FC<{
  snapshot: NovaSnapshot;
  session?: AgentSession | null;
  onOpen?: () => void;
}> = ({ snapshot, session, onOpen }) => {
  const global = (snapshot.settings.permissionMode ?? "follow_agy") as PermissionMode;
  const current = ((session?.permissionOverride as PermissionMode | null) ||
    global) as PermissionMode;

  return (
    <PermissionPresetPicker
      value={current}
      options={PERMISSION_OPTIONS}
      ariaLabel="Permission mode"
      onOpen={onOpen}
      onSelect={(mode) =>
        void novaApi.setPermissionMode({
          globalMode: mode,
          conversationId: session?.conversationId,
          sessionOverride: session ? "" : undefined,
        })
      }
    />
  );
};

const AgentProviderPicker: React.FC<{
  agents: AgentDescriptor[];
  value: AgentProvider;
  onChange: (provider: AgentProvider) => void;
  lang: Lang;
  onOpen?: () => void;
}> = ({ agents, value, onChange, lang, onOpen }) => {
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
        title={
          lang === "th"
            ? "เลือก CLI สำหรับแชตใหม่นี้"
            : "Choose the CLI for this new chat"
        }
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
            aria-label={lang === "th" ? "เลือก CLI" : "Choose CLI agent"}
          >
            <div className="nova-popover-heading" role="presentation">
              {lang === "th" ? "เอเจนต์" : "Agent"}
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
                  title={
                    !agent.available
                      ? lang === "th"
                        ? `ไม่พบ ${agent.displayName}`
                        : `${agent.displayName} not found`
                      : undefined
                  }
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

interface UnifiedComposerProps {
  snapshot: NovaSnapshot;
  lang: Lang;
  session?: AgentSession | null;
  workspacePath?: string;
  compact?: boolean;
  isNewChat?: boolean;
  onStarted?: () => void;
}

/**
 * Single unified composer shared by existing sessions (`SessionCockpit`) and new chats (`NewRunBar`).
 * Every control (agent selector, model+effort picker, usage popover, permissions, modes) is
 * rendered generically from the active `AgentDescriptor` capabilities.
 */
const UnifiedAgentComposer: React.FC<UnifiedComposerProps> = ({
  snapshot,
  lang,
  session = null,
  workspacePath,
  compact = false,
  isNewChat = false,
  onStarted,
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

  const initialSelection = useMemo(
    () => resolveInitialComposerState(snapshot, provider, isNewChat ? null : session),
    // Recompute cleanly when switching sessions or switching agent provider
    // eslint-disable-next-line react-hooks/exhaustive-deps
    [provider, isNewChat, session?.conversationId, session?.runtimeModel, session?.runtimeEffort, session?.runtimePermissionPreset, session?.runtimeSandbox, session?.runtimeApproval]
  );

  const [modelId, setModelId] = useState(initialSelection.modelId);
  const [effort, setEffort] = useState(initialSelection.effort);
  const [permissionPreset, setPermissionPreset] = useState(initialSelection.permissionPreset);
  const [mode, setMode] = useState<"auto" | "accept-edits" | "plan">(initialSelection.mode);
  const [text, setText] = useState("");
  const [images, setImages] = useState<AttachedImageItem[]>([]);
  const [dragOver, setDragOver] = useState(false);
  const [attachmentMenuOpen, setAttachmentMenuOpen] = useState(false);
  const [notice, setNotice] = useState<string | null>(null);

  useEffect(() => {
    setModelId(initialSelection.modelId);
    setEffort(initialSelection.effort);
    setPermissionPreset(initialSelection.permissionPreset);
    setMode(initialSelection.mode);
  }, [initialSelection]);

  const inputRef = useRef<HTMLTextAreaElement | null>(null);
  const fileInputRef = useRef<HTMLInputElement | null>(null);
  const attachWrapRef = useRef<HTMLDivElement | null>(null);
  const attachmentMenuRef = useRef<HTMLDivElement | null>(null);

  const attachmentMenuPosition = useIslandPopover({
    open: attachmentMenuOpen,
    onClose: () => setAttachmentMenuOpen(false),
    containerRef: attachWrapRef,
    menuRef: attachmentMenuRef,
    triggerSelector: ".nova-composer-add",
    measureWidth: () => attachmentMenuRef.current?.offsetWidth || 205,
    measureHeight: () => attachmentMenuRef.current?.scrollHeight ?? 76,
    minHeight: 70,
    gap: 9,
    margin: 8,
  });

  useEffect(() => {
    if (!isNewChat) return;
    const timer = window.setTimeout(() => inputRef.current?.focus(), 80);
    return () => window.clearTimeout(timer);
  }, [isNewChat]);

  const running = Boolean(
    !isNewChat &&
      session &&
      (session.status === "active" || session.status === "waiting_approval")
  );
  const queued = !isNewChat ? session?.queuedMessages?.length ?? 0 : 0;
  const cliOk = descriptor.available;
  const caps = descriptor.capabilities;
  const effectiveWs = isNewChat ? ws : session?.workspacePath ?? ws;
  const [recentProjects, setRecentProjects] = useState<string[]>(getRecentProjectPaths);
  const list = useMemo(
    () => recentProjects.slice(0, 4).map((p) => ({ path: p, name: workspaceLabelFromPath(p) })),
    [recentProjects]
  );
  const minTextareaH = compact || isNewChat ? 24 : 30;

  const appendImages = (incoming: AttachedImageItem[]) => {
    if (incoming.length === 0) return;
    setImages((prev) => [...prev, ...incoming].slice(0, MAX_IMAGES));
  };

  const handlePaste = async (e: React.ClipboardEvent<HTMLTextAreaElement>) => {
    const pastedFiles = extractImageFilesFromClipboard(e.clipboardData);
    if (pastedFiles.length > 0) {
      e.preventDefault();
      const loaded = await filesToAttachedImages(pastedFiles);
      appendImages(loaded);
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

  const send = async () => {
    if (!text.trim() && images.length === 0) return;
    if (isNewChat && !effectiveWs) return;

    const encoded = encodeModelSelection(descriptor, modelId, effort);
    const res = await novaApi.sendSessionPrompt({
      workspacePath: effectiveWs || undefined,
      conversationId:
        !isNewChat && session && (running || !session.conversationId.startsWith("pending-"))
          ? session.conversationId
          : undefined,
      prompt: text.replace(/\r\n?/g, "\n").replace(/^\n+|\s+$/g, ""),
      mode: caps.modes ? mode : "auto",
      model: encoded.model,
      effort: encoded.effort,
      agentProvider: provider,
      permissionPreset: !caps.hostPermissionControls ? permissionPreset : undefined,
      imageDataUrl: images[0]?.dataUrl ?? null,
      images: images.map((img) => ({ dataUrl: img.dataUrl, name: img.name })),
    });

    if (res.ok) {
      setText("");
      setImages([]);
      if (inputRef.current) inputRef.current.style.height = `${minTextareaH}px`;
      setNotice(
        res.delivery === "queued_hook"
          ? lang === "th"
            ? "ส่งเข้า run ปัจจุบันแล้ว"
            : "Queued into live run"
          : null
      );
      if (isNewChat) {
        onStarted?.();
      } else {
        inputRef.current?.focus();
      }
    } else {
      setNotice(res.error ?? "Failed");
    }
  };

  const localizedPresets = useMemo(
    () =>
      descriptor.permissionPresets.map((p) => ({
        id: p.id,
        ...formatLocalizedPermission(p, lang),
      })),
    [descriptor.permissionPresets, lang]
  );

  const defaultModelOptionLabel = isNewChat
    ? lang === "th"
      ? `${descriptor.shortName} ค่าเริ่มต้น`
      : `${descriptor.shortName} default`
    : lang === "th"
      ? "โมเดลปัจจุบัน"
      : "Current model";

  const triggerFallbackLabel =
    !isNewChat && session?.modelName
      ? session.modelName
          .replace(/^gemini-/i, "")
          .replace(/^claude-/i, "")
          .slice(0, 20)
      : defaultModelOptionLabel;

  const placeholder = isNewChat
    ? lang === "th"
      ? "บอก NOVA ว่าต้องการทำอะไร…"
      : "Message your agent…"
    : compact
      ? lang === "th"
        ? "ส่งข้อความถึง Agent…"
        : "Message your agent…"
      : running
        ? lang === "th"
          ? "สั่งเพิ่ม / Ctrl+V วางรูป… (Shift+Enter ขึ้นบรรทัดใหม่)"
          : "Steer running agent or Ctrl+V paste image… (Shift+Enter new line)"
        : lang === "th"
          ? "ตอบ / สั่งงานต่อ / Ctrl+V วางรูป…"
          : "Reply, continue, or Ctrl+V paste image…";

  const showControls = !running && (!isNewChat || Boolean(effectiveWs));

  return (
    <div
      className={`cockpit ${isNewChat ? "newrun" : "nova-session-agent-cockpit"} ${compact ? "is-compact" : ""} ${dragOver ? "is-dragover" : ""}`}
      onDragOver={(e) => {
        if (e.dataTransfer?.types?.includes("Files")) {
          e.preventDefault();
          e.stopPropagation();
          setDragOver(true);
        }
      }}
      onDragLeave={(e) => {
        e.stopPropagation();
        setDragOver(false);
      }}
      onDrop={async (e) => {
        e.preventDefault();
        e.stopPropagation();
        setDragOver(false);
        if (e.dataTransfer?.files?.length) {
          const loaded = await filesToAttachedImages(Array.from(e.dataTransfer.files));
          appendImages(loaded);
        }
      }}
    >
      {isNewChat && !workspacePath && (
        <div className="project-picker-topline">
          <div className="project-picker-selection">
            <FolderOpen size={17} />
            <span className={ws ? "has-project" : ""} title={ws || undefined}>
              {ws
                ? list.find((w) => w.path === ws)?.name || ws
                : lang === "th"
                  ? "ยังไม่ได้เลือกโปรเจกต์"
                  : "No project selected"}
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
                  title: lang === "th" ? "เลือกโฟลเดอร์โปรเจกต์" : "Select project folder",
                });
                if (typeof selected === "string") {
                  setWs(selected);
                  setRecentProjects(rememberRecentProjectPath(selected));
                  setNotice(null);
                }
              } catch {
                setNotice(
                  lang === "th"
                    ? "เปิดตัวเลือกโฟลเดอร์ไม่ได้"
                    : "Could not open the folder picker."
                );
              }
            }}
          >
            <FolderOpen size={15} />{" "}
            {lang === "th" ? "เลือกโฟลเดอร์" : "Choose project folder"}
          </button>
        </div>
      )}

      {isNewChat && !workspacePath && list.length > 0 && (
        <div
          className="project-recent-list"
          aria-label={lang === "th" ? "โปรเจกต์ล่าสุด" : "Recent projects"}
        >
          <span>{lang === "th" ? "ล่าสุด" : "Recent"}</span>
          {list.map((w) => (
            <button
              key={w.path}
              type="button"
              className={`project-recent-chip ${ws === w.path ? "selected" : ""}`}
              title={w.path}
              onClick={() => {
                setWs(w.path);
                setRecentProjects(rememberRecentProjectPath(w.path));
              }}
            >
              <FolderOpen size={12} /> {w.name}
            </button>
          ))}
        </div>
      )}

      {!isNewChat && notice && <div className="ide-note-small">{notice}</div>}
      {queued > 0 && <div className="ide-note-small">{queued} queued…</div>}

      <AttachmentStrip
        images={images}
        onRemove={(id) => setImages((prev) => prev.filter((item) => item.id !== id))}
      />

      <input
        ref={fileInputRef}
        type="file"
        accept="image/png,image/jpeg,image/webp,image/gif,image/bmp,image/*"
        multiple
        hidden
        onChange={async (e) => {
          const picked = e.target.files ? Array.from(e.target.files) : [];
          e.target.value = "";
          if (picked.length > 0) {
            const loaded = await filesToAttachedImages(picked);
            appendImages(loaded);
          }
        }}
      />

      <div className="nova-agent-composer">
        <div className="nova-composer-input-row">
          <textarea
            ref={inputRef}
            rows={1}
            className="nova-textarea cockpit-input"
            value={text}
            disabled={!cliOk && !running}
            placeholder={placeholder}
            onChange={(e) => {
              setText(e.target.value);
              autoResizeComposerTextarea(e.currentTarget, minTextareaH);
            }}
            onPaste={(e) => void handlePaste(e)}
            onKeyDown={(e) => {
              if (e.key === "Enter" && !e.shiftKey) {
                e.preventDefault();
                void send();
              }
            }}
          />
        </div>

        <div className="nova-composer-toolbar">
          <div className="nova-composer-tools-left">
            <div className="nova-composer-add-wrap" ref={attachWrapRef}>
              <button
                type="button"
                className={`nova-composer-add ${images.length > 0 ? "has-attachments" : ""}`}
                aria-label={lang === "th" ? "เพิ่มไฟล์แนบ" : "Add attachment"}
                aria-expanded={attachmentMenuOpen}
                title={lang === "th" ? "เพิ่มไฟล์แนบ" : "Add attachment"}
                onClick={() => setAttachmentMenuOpen((open) => !open)}
              >
                <Plus size={17} />
                {images.length > 0 && <span>{images.length}</span>}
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
                      {lang === "th" ? "เพิ่มในแชต" : "Add to chat"}
                    </div>
                    <button
                      type="button"
                      role="menuitem"
                      onClick={(e) => {
                        notifyIslandPopoverSelect(e);
                        setAttachmentMenuOpen(false);
                        fileInputRef.current?.click();
                      }}
                    >
                      <ImagePlus size={15} />
                      <span>{lang === "th" ? "แนบรูปภาพ" : "Attach image"}</span>
                      <kbd>Ctrl V</kbd>
                    </button>
                    <button
                      type="button"
                      role="menuitem"
                      onClick={async (e) => {
                        notifyIslandPopoverSelect(e);
                        setAttachmentMenuOpen(false);
                        const r = await novaApi.captureScreenSnip();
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
                      <span>{lang === "th" ? "จับภาพหน้าจอ" : "Capture screen"}</span>
                    </button>
                  </div>,
                  document.body
                )}
            </div>

            {isNewChat ? (
              <AgentProviderPicker
                agents={enabledAgents}
                value={provider}
                onChange={setSelectedProvider}
                lang={lang}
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
                defaultOptionLabel={defaultModelOptionLabel}
                defaultMetaLabel={lang === "th" ? "ค่า CLI" : "CLI config"}
                triggerFallbackLabel={triggerFallbackLabel}
                lang={lang}
                onOpen={() => setAttachmentMenuOpen(false)}
                onChange={(nextModel, nextEffort) => {
                  setModelId(nextModel);
                  setEffort(nextEffort);
                }}
              />
            )}

            {showControls && caps.usageTracking && (
              <AgentUsagePopover
                descriptor={descriptor}
                lang={lang}
                onOpen={() => setAttachmentMenuOpen(false)}
              />
            )}

            {!isNewChat && !compact && !running && caps.modes && (
              <select
                className="perm-select cockpit-mode-select"
                value={mode}
                onChange={(e) => setMode(e.target.value as typeof mode)}
              >
                <option value="auto">Auto</option>
                <option value="accept-edits">Accept edits</option>
                <option value="plan">Plan</option>
              </select>
            )}
          </div>

          <div className="nova-composer-tools-right">
            {showControls &&
              caps.hostPermissionControls &&
              (compact || isNewChat) && (
                <PermissionPill
                  snapshot={snapshot}
                  session={isNewChat ? null : session}
                  onOpen={() => setAttachmentMenuOpen(false)}
                />
              )}

            {showControls &&
              !caps.hostPermissionControls &&
              localizedPresets.length > 0 && (
                <PermissionPresetPicker
                  value={permissionPreset}
                  options={localizedPresets}
                  ariaLabel={`${descriptor.shortName} permissions`}
                  onOpen={() => setAttachmentMenuOpen(false)}
                  onSelect={setPermissionPreset}
                />
              )}

            <div className="nova-composer-actions">
              <button
                type="button"
                className="nova-composer-send"
                disabled={
                  (isNewChat && !effectiveWs) ||
                  (!cliOk && !running) ||
                  (!text.trim() && images.length === 0)
                }
                onClick={() => void send()}
                title={lang === "th" ? "ส่งข้อความ" : "Send message"}
              >
                <Send size={15} />
              </button>
              {running && session && (
                <button
                  type="button"
                  className="nova-composer-stop"
                  title={lang === "th" ? "หยุดงานนี้" : "Stop this run"}
                  onClick={() => void novaApi.stopSession(session.conversationId)}
                >
                  <Square size={11} />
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
  lang: Lang;
  compact?: boolean;
}

/** Unified bottom bar for replying/steering an existing session. */
export const SessionCockpit: React.FC<CockpitProps> = ({
  snapshot,
  session,
  lang,
  compact = false,
}) => (
  <UnifiedAgentComposer
    snapshot={snapshot}
    session={session}
    lang={lang}
    compact={compact}
    isNewChat={false}
  />
);

/** Start a brand-new headless run in any workspace (supports text + images + agent picker). */
export const NewRunBar: React.FC<{
  snapshot: NovaSnapshot;
  lang: Lang;
  workspacePath?: string;
  onStarted?: () => void;
}> = ({ snapshot, lang, workspacePath, onStarted }) => (
  <UnifiedAgentComposer
    snapshot={snapshot}
    lang={lang}
    workspacePath={workspacePath}
    isNewChat={true}
    onStarted={onStarted}
  />
);
