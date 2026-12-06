import React, { useCallback, useEffect, useMemo, useRef, useState } from "react";
import { createPortal } from "react-dom";
import {
  ArrowUpRight,
  Bot,
  Camera,
  Check,
  ChevronDown,
  ChevronRight,
  Copy,
  Cpu,
  File as FileIcon,
  FileCode2,
  FileText,
  Ghost,
  History,
  MessageSquare,
  Paperclip,
  Pin,
  Plus,
  RefreshCw,
  Search,
  SlidersHorizontal,
  Sparkles,
  Square,
  Trash2,
  X,
} from "lucide-react";
import {
  ChatAttachment,
  ChatMessage,
  ChatProviderId,
  ChatSecretsStatus,
  ChatThread,
  NovaSnapshot,
} from "../types";
import { novaApi } from "../lib/novaClient";
import { notifyIslandPopoverSelect } from "../lib/islandHover";
import { openNativeFilePicker, withNativeDialog } from "../lib/nativeDialog";
import {
  buildAgentHandoffPrompt,
  CHAT_PROVIDER_CATALOG,
  deriveThreadTitle,
  getChatProviderDescriptor,
  normalizeChatSettings,
  sortChatThreads,
} from "../lib/chatStore";
import { useIslandPopover } from "./IslandPopover";
import { IdeMarkdown } from "./IdeMarkdown";
import { ModelEffortPicker } from "./ModelEffortPicker";
import { HistorySubtabIcon } from "./SubtabIcons";
import { getAgentDescriptor } from "../agents/registry";
import { AttachedImageItem, AttachmentStrip } from "./AgentComposer";
import {
  AttachedFileItem,
  CHAT_DROP_FILES_EVENT,
  consumePendingDroppedFiles,
  extractFilesFromDataTransfer,
  formatFileSize,
  readFilesToAttachments,
} from "../lib/fileAttachments";

export interface ChatPanelProps {
  snapshot: NovaSnapshot;
  threads: ChatThread[];
  activeThread: ChatThread;
  streamingRun: { runId: string; threadId: string; messageId: string } | null;
  secretsStatus: ChatSecretsStatus | null;
  onSelectThread: (threadId: string) => void;
  onCreateThread: (opts?: { ephemeral?: boolean }) => void;
  onCloseThread: (threadId: string) => void;
  onUpdateThread: (threadId: string, updater: (prev: ChatThread) => ChatThread) => void;
  onSaveEphemeralThread: () => void;
  onDeleteThread: (threadId: string) => void;
  onRefreshSecrets: () => void;
  onStartStreamingRun: (run: { runId: string; threadId: string; messageId: string }) => void;
  onKeepOpen: () => void;
  onHandoffToAgent: (payload: { prompt: string; images: AttachedImageItem[] }) => void;
}

const MAX_CHAT_ATTACHMENTS = 6;

function autoResizeTextarea(el: HTMLTextAreaElement | null) {
  if (!el) return;
  el.style.height = "auto";
  const next = Math.max(48, Math.min(el.scrollHeight, 112));
  el.style.height = `${next}px`;
}

function formatRelativeIso(iso: string): string {
  const ts = Date.parse(iso);
  if (!Number.isFinite(ts)) return "";
  const diffSec = Math.max(0, Math.floor((Date.now() - ts) / 1000));
  if (diffSec < 60) return "just now";
  if (diffSec < 3600) return `${Math.floor(diffSec / 60)}m ago`;
  if (diffSec < 86400) return `${Math.floor(diffSec / 3600)}h ago`;
  const days = Math.floor(diffSec / 86400);
  if (days < 7) return `${days}d ago`;
  return new Date(ts).toLocaleDateString(undefined, { month: "short", day: "numeric" });
}

function FilledGhostIcon({ size = 13 }: { size?: number }) {
  return (
    <svg
      width={size}
      height={size}
      viewBox="0 0 24 24"
      fill="none"
      aria-hidden="true"
    >
      <path
        d="M12 2a8 8 0 0 0-8 8v12l3-3 2.5 2.5L12 19l2.5 2.5L17 19l3 3V10a8 8 0 0 0-8-8z"
        fill="currentColor"
        stroke="currentColor"
        strokeWidth="1.75"
        strokeLinecap="round"
        strokeLinejoin="round"
      />
      <circle cx="9.25" cy="10.25" r="1.45" fill="#0d0d11" />
      <circle cx="14.75" cy="10.25" r="1.45" fill="#0d0d11" />
    </svg>
  );
}

export const ChatPanel: React.FC<ChatPanelProps> = ({
  snapshot,
  threads,
  activeThread,
  streamingRun,
  secretsStatus,
  onSelectThread,
  onCreateThread,
  onCloseThread,
  onUpdateThread,
  onSaveEphemeralThread,
  onDeleteThread,
  onRefreshSecrets,
  onStartStreamingRun,
  onKeepOpen,
  onHandoffToAgent,
}) => {
  const chatSettings = useMemo(
    () => normalizeChatSettings(snapshot.settings.chat),
    [snapshot.settings.chat]
  );

  const [draft, setDraft] = useState("");
  const [attachments, setAttachments] = useState<AttachedFileItem[]>([]);
  const [sendError, setSendError] = useState<string | null>(null);
  const [copiedMsgId, setCopiedMsgId] = useState<string | null>(null);
  const [expandedReasoning, setExpandedReasoning] = useState<Record<string, boolean>>({});
  const [customModelDraft, setCustomModelDraft] = useState("");

  // Popovers (portaled via useIslandPopover) + in-Island history subtab
  const [personaMenuOpen, setPersonaMenuOpen] = useState(false);
  const [chatView, setChatView] = useState<"thread" | "history">("thread");
  const [chatViewDir, setChatViewDir] = useState<"forward" | "backward">("forward");
  const [chatViewSeq, setChatViewSeq] = useState(0);
  const [historySearch, setHistorySearch] = useState("");
  const [attachMenuOpen, setAttachMenuOpen] = useState(false);
  const [providerMenuOpen, setProviderMenuOpen] = useState(false);
  const [modelMenuOpen, setModelMenuOpen] = useState(false);

  const personaWrapRef = useRef<HTMLDivElement | null>(null);
  const personaMenuRef = useRef<HTMLDivElement | null>(null);
  const attachWrapRef = useRef<HTMLDivElement | null>(null);
  const attachMenuRef = useRef<HTMLDivElement | null>(null);
  const providerWrapRef = useRef<HTMLDivElement | null>(null);
  const providerMenuRef = useRef<HTMLDivElement | null>(null);
  const modelWrapRef = useRef<HTMLDivElement | null>(null);
  const modelMenuRef = useRef<HTMLDivElement | null>(null);

  const transcriptContainerRef = useRef<HTMLDivElement | null>(null);
  const transcriptEndRef = useRef<HTMLDivElement | null>(null);
  const inputRef = useRef<HTMLTextAreaElement | null>(null);
  const fileInputRef = useRef<HTMLInputElement | null>(null);

  const isStreamingThisThread = Boolean(
    streamingRun && streamingRun.threadId === activeThread.id
  );
  const isAnyStreaming = Boolean(streamingRun);
  const hasMessages = activeThread.messages.length > 0;

  const switchChatView = useCallback(
    (nextView: "thread" | "history") => {
      if (nextView === chatView) return;
      setChatViewDir(nextView === "history" ? "forward" : "backward");
      setChatViewSeq((n) => n + 1);
      if (nextView === "history") {
        setHistorySearch("");
      }
      setChatView(nextView);
    },
    [chatView]
  );

  useEffect(() => {
    if (chatView !== "history") return;
    const onKeyDown = (event: KeyboardEvent) => {
      if (event.key === "Escape") {
        event.preventDefault();
        event.stopPropagation();
        switchChatView("thread");
      }
    };
    window.addEventListener("keydown", onKeyDown, true);
    return () => window.removeEventListener("keydown", onKeyDown, true);
  }, [chatView, switchChatView]);

  const closeAllMenus = useCallback(() => {
    setPersonaMenuOpen(false);
    setAttachMenuOpen(false);
    setProviderMenuOpen(false);
    setModelMenuOpen(false);
  }, []);

  const personaMenuPos = useIslandPopover({
    open: personaMenuOpen,
    onClose: () => setPersonaMenuOpen(false),
    containerRef: personaWrapRef,
    menuRef: personaMenuRef,
    triggerSelector: ".nova-project-switcher-select",
    measureWidth: () => personaMenuRef.current?.offsetWidth || 238,
    measureHeight: () => personaMenuRef.current?.scrollHeight || 200,
    minHeight: 82,
    gap: 7,
    margin: 8,
    align: "left",
    deps: [chatSettings.personas.length],
  });

  const attachMenuPos = useIslandPopover({
    open: attachMenuOpen,
    onClose: () => setAttachMenuOpen(false),
    containerRef: attachWrapRef,
    menuRef: attachMenuRef,
    triggerSelector: ".nova-composer-add",
    measureWidth: () => attachMenuRef.current?.offsetWidth || 210,
    measureHeight: () => attachMenuRef.current?.scrollHeight ?? 120,
    minHeight: 76,
    gap: 9,
    margin: 8,
    preferMoreSpace: true,
    deps: [attachments.length],
  });

  const providerMenuPos = useIslandPopover({
    open: providerMenuOpen,
    onClose: () => setProviderMenuOpen(false),
    containerRef: providerWrapRef,
    menuRef: providerMenuRef,
    triggerSelector: ".agent-provider-trigger",
    measureWidth: () => providerMenuRef.current?.offsetWidth || 236,
    measureHeight: () => providerMenuRef.current?.scrollHeight || 280,
    minHeight: 82,
    gap: 7,
    margin: 8,
    preferMoreSpace: true,
    deps: [secretsStatus, activeThread.provider],
  });

  const modelMenuPos = useIslandPopover({
    open: modelMenuOpen,
    onClose: () => setModelMenuOpen(false),
    containerRef: modelWrapRef,
    menuRef: modelMenuRef,
    triggerSelector: ".agent-provider-trigger",
    measureWidth: () => 264,
    measureHeight: () => modelMenuRef.current?.scrollHeight || 220,
    minHeight: 82,
    gap: 7,
    margin: 8,
    preferMoreSpace: true,
    deps: [activeThread.provider, activeThread.model],
  });

  const lastMsgContent =
    activeThread.messages[activeThread.messages.length - 1]?.content ?? "";
  useEffect(() => {
    if (hasMessages) {
      const scroller = transcriptContainerRef.current;
      if (scroller) {
        scroller.scrollTop = scroller.scrollHeight;
      }
    }
  }, [activeThread.id, activeThread.messages.length, lastMsgContent, hasMessages]);

  useEffect(() => {
    setSendError(null);
    setCustomModelDraft(activeThread.model ?? "");
  }, [activeThread.id, activeThread.model]);

  useEffect(() => {
    autoResizeTextarea(inputRef.current);
  }, [draft]);

  const activePersona = useMemo(
    () =>
      chatSettings.personas.find((p) => p.id === activeThread.personaId) ??
      chatSettings.personas[0],
    [chatSettings.personas, activeThread.personaId]
  );

  const activeProviderDesc = useMemo(
    () => getChatProviderDescriptor(activeThread.provider),
    [activeThread.provider]
  );

  const isCliProvider =
    activeThread.provider === "cli_agy" || activeThread.provider === "cli_codex";
  const cliAgentId = activeThread.provider === "cli_codex" ? "codex_cli" : "agy";
  const cliDescriptor = useMemo(
    () => (isCliProvider ? getAgentDescriptor(snapshot, cliAgentId) : null),
    [isCliProvider, snapshot, cliAgentId]
  );

  const isProviderReady = useCallback(
    (id: ChatProviderId): boolean => {
      if (id === "cli_agy") {
        return Boolean(
          snapshot.agyCliAvailable ??
            snapshot.agents?.find((a) => a.id === "agy")?.available
        );
      }
      if (id === "cli_codex") {
        return Boolean(
          snapshot.codexCliAvailable ??
            snapshot.agents?.find((a) => a.id === "codex_cli")?.available
        );
      }
      if (id === "ollama") return true;
      return Boolean(secretsStatus?.configured?.[id]);
    },
    [secretsStatus, snapshot.agents, snapshot.agyCliAvailable, snapshot.codexCliAvailable]
  );

  const activeProviderReady = isProviderReady(activeThread.provider);

  const effectiveModelLabel = useMemo(() => {
    if (activeThread.model?.trim()) return activeThread.model.trim();
    const cfgModel = chatSettings.providers?.[activeThread.provider]?.model?.trim();
    if (cfgModel) return cfgModel;
    if (activeProviderDesc.defaultModel) return activeProviderDesc.defaultModel;
    return "CLI default";
  }, [activeProviderDesc.defaultModel, activeThread.model, activeThread.provider, chatSettings.providers]);

  const sortedThreads = useMemo(() => {
    const sorted = sortChatThreads(threads);
    const q = historySearch.trim().toLowerCase();
    if (!q) return sorted;
    return sorted.filter(
      (t) =>
        t.title.toLowerCase().includes(q) ||
        t.messages.some((m) => m.content.toLowerCase().includes(q))
    );
  }, [threads, historySearch]);

  const appendDroppedFiles = useCallback(
    async (files: File[]) => {
      if (files.length === 0) return;
      const isCliProvider =
        activeThread.provider === "cli_agy" || activeThread.provider === "cli_codex";
      const remaining = Math.max(0, MAX_CHAT_ATTACHMENTS - attachments.length);
      if (remaining <= 0) {
        setSendError(`Up to ${MAX_CHAT_ATTACHMENTS} attachments can be added per message.`);
        return;
      }
      const { items, warnings } = await readFilesToAttachments(files, {
        maxCount: remaining,
        allowPdf: true,
        allowBinary: isCliProvider,
      });
      if (items.length > 0) {
        setAttachments((prev) => [...prev, ...items].slice(0, MAX_CHAT_ATTACHMENTS));
      }
      if (warnings.length > 0) {
        setSendError(warnings[0]);
      } else if (items.length > 0) {
        setSendError(null);
      }
    },
    [activeThread.provider, attachments.length]
  );

  const appendDroppedFilesRef = useRef(appendDroppedFiles);
  appendDroppedFilesRef.current = appendDroppedFiles;

  useEffect(() => {
    const pending = consumePendingDroppedFiles("chat");
    if (pending.length > 0) {
      void appendDroppedFilesRef.current(pending);
    }
    const onExternalDrop = (event: Event) => {
      const detail = (event as CustomEvent<File[]>).detail;
      if (Array.isArray(detail) && detail.length > 0) {
        void appendDroppedFilesRef.current(detail);
      }
    };
    window.addEventListener(CHAT_DROP_FILES_EVENT, onExternalDrop);
    return () => window.removeEventListener(CHAT_DROP_FILES_EVENT, onExternalDrop);
  }, []);

  const handlePaste = async (e: React.ClipboardEvent<HTMLTextAreaElement>) => {
    const dtFiles = extractFilesFromDataTransfer(e.clipboardData);
    if (dtFiles.length > 0) {
      e.preventDefault();
      await appendDroppedFiles(dtFiles);
      return;
    }
    const plain = e.clipboardData?.getData("text/plain") ?? "";
    if (!plain) {
      const cb = await novaApi.readClipboardImage().catch(() => null);
      if (cb?.ok && cb.dataUrl) {
        e.preventDefault();
        setAttachments((prev) =>
          [
            ...prev,
            {
              id: `cb-${Date.now()}`,
              dataUrl: cb.dataUrl!,
              name: cb.name || "clipboard.png",
              kind: "image" as const,
              mimeType: "image/png",
              size: Math.round((cb.dataUrl!.length * 3) / 4),
            },
          ].slice(0, MAX_CHAT_ATTACHMENTS)
        );
      }
    }
  };

  const handleSnip = async () => {
    onKeepOpen();
    const res = await withNativeDialog(() => novaApi.captureScreenSnip()).catch(() => null);
    if (res?.ok && res.dataUrl) {
      setAttachments((prev) =>
        [
          ...prev,
          {
            id: `snip-${Date.now()}`,
            dataUrl: res.dataUrl!,
            name: `snip-${new Date().toTimeString().slice(0, 8).replace(/:/g, "")}.png`,
            kind: "image" as const,
            mimeType: "image/png",
            size: Math.round((res.dataUrl!.length * 3) / 4),
          },
        ].slice(0, MAX_CHAT_ATTACHMENTS)
      );
      inputRef.current?.focus({ preventScroll: true });
    }
  };

  const dispatchPrompt = async (
    promptText: string,
    attList: AttachedFileItem[],
    baseHistory?: ChatMessage[]
  ) => {
    const trimmed = promptText.trim();
    if ((!trimmed && attList.length === 0) || isAnyStreaming) return;

    setSendError(null);
    onKeepOpen();

    const nowIso = new Date().toISOString();
    const msgAttachments: ChatAttachment[] = attList.map((a) => ({
      id: a.id,
      name: a.name,
      dataUrl: a.dataUrl,
      kind: a.kind,
      mimeType: a.mimeType,
      size: a.size,
      textContent: a.textContent,
    }));

    const priorMessages = baseHistory ?? activeThread.messages;
    const userMsg: ChatMessage = {
      id: `user-${Date.now()}-${Math.random().toString(36).slice(2, 6)}`,
      role: "user",
      content: trimmed,
      attachments: msgAttachments,
      createdAt: nowIso,
    };

    let res: Awaited<ReturnType<typeof novaApi.sendChatMessage>>;
    try {
      res = await novaApi.sendChatMessage({
        threadId: activeThread.id,
        provider: activeThread.provider,
        model: activeThread.model ?? chatSettings.providers?.[activeThread.provider]?.model ?? null,
        effort: activeThread.effort ?? null,
        personaId: activeThread.personaId,
        cliConversationId: activeThread.cliConversationId ?? null,
        cliProvider: activeThread.cliProvider ?? null,
        messages: priorMessages.filter((m) => !m.error),
        prompt: trimmed,
        attachments: msgAttachments,
      });
    } catch (err) {
      setSendError(err instanceof Error ? err.message : "Failed to send");
      return;
    }

    if (!res.ok || !res.runId || !res.messageId) {
      setSendError(res.error || "Failed to start chat response.");
      return;
    }

    const assistantMsg: ChatMessage = {
      id: res.messageId,
      role: "assistant",
      content: "",
      reasoning: null,
      attachments: [],
      provider: activeThread.provider,
      model: res.model ?? activeThread.model ?? null,
      createdAt: new Date().toISOString(),
    };

    const fallbackTitle = attList.some((a) => a.kind !== "image")
      ? attList[0]?.name || "File attachment"
      : "Image question";
    const nextTitle =
      priorMessages.length === 0
        ? deriveThreadTitle(
            trimmed || fallbackTitle,
            activeThread.ephemeral ? "Temporary chat" : "New chat"
          )
        : activeThread.title;

    onUpdateThread(activeThread.id, (prev) => ({
      ...prev,
      title: nextTitle,
      updatedAt: nowIso,
      messages: [...priorMessages, userMsg, assistantMsg],
    }));

    onStartStreamingRun({
      runId: res.runId,
      threadId: activeThread.id,
      messageId: res.messageId,
    });
  };

  const handleSend = async () => {
    if ((!draft.trim() && attachments.length === 0) || isAnyStreaming) return;
    const toSendText = draft;
    const toSendImgs = attachments;
    setDraft("");
    setAttachments([]);
    await dispatchPrompt(toSendText, toSendImgs);
  };

  const handleRegenerate = async (assistantIndex: number) => {
    if (isAnyStreaming) return;
    let userIdx = -1;
    for (let i = assistantIndex - 1; i >= 0; i -= 1) {
      if (activeThread.messages[i].role === "user") {
        userIdx = i;
        break;
      }
    }
    if (userIdx === -1) return;
    const targetUser = activeThread.messages[userIdx];
    const prior = activeThread.messages.slice(0, userIdx);
    await dispatchPrompt(
      targetUser.content,
      targetUser.attachments.map((a) => ({
        id: a.id,
        name: a.name,
        kind: a.kind ?? "image",
        mimeType: a.mimeType ?? "",
        size: a.size ?? 0,
        dataUrl: a.dataUrl,
        textContent: a.textContent,
      })),
      prior
    );
  };

  const handleCopyMessage = (msg: ChatMessage) => {
    if (!msg.content) return;
    void novaApi.copyToClipboard(msg.content);
    setCopiedMsgId(msg.id);
    window.setTimeout(() => {
      setCopiedMsgId((cur) => (cur === msg.id ? null : cur));
    }, 1500);
  };

  const handleSelectProvider = (providerId: ChatProviderId, modelOverride?: string | null) => {
    const desc = getChatProviderDescriptor(providerId);
    const configuredModel = chatSettings.providers?.[providerId]?.model?.trim();
    const nextModel =
      modelOverride !== undefined
        ? modelOverride
        : configuredModel || desc.defaultModel || null;

    onUpdateThread(activeThread.id, (prev) => ({
      ...prev,
      provider: providerId,
      model: nextModel,
      effort: providerId !== prev.provider ? null : prev.effort ?? null,
      updatedAt: new Date().toISOString(),
    }));
    setSendError(null);
  };

  return (
    <div
      className="nova-mission-layout"
      role="tabpanel"
      id="island-module-panel-chat"
      aria-labelledby="island-module-tab-chat"
    >
      <div className="nova-mission-full">
        {/* FLUSH CONTEXT BAR (Matches Agents tab 1:1) */}
        <div className="nova-agents-context-bar">
          <div className="nova-topbar-workspace-strip">
            {/* Persona Switcher */}
            <div className="nova-project-switcher-wrap" ref={personaWrapRef}>
              <div className="nova-project-switcher">
                <button
                  type="button"
                  className="nova-project-switcher-select"
                  aria-haspopup="menu"
                  aria-expanded={personaMenuOpen}
                  title={activePersona?.description || "Select persona"}
                  onClick={() => {
                    const next = !personaMenuOpen;
                    closeAllMenus();
                    setPersonaMenuOpen(next);
                  }}
                >
                  <Sparkles size={12} />
                  <span>{activePersona?.name || "General"}</span>
                  <ChevronDown size={12} />
                </button>
              </div>
              {personaMenuOpen &&
                createPortal(
                  <div
                    ref={personaMenuRef}
                    className="nova-project-menu is-portaled"
                    data-nova-island-hover-region={personaMenuPos ? "true" : undefined}
                    style={{
                      top: `${personaMenuPos?.top ?? -10000}px`,
                      left: `${personaMenuPos?.left ?? 8}px`,
                      maxHeight: personaMenuPos ? `${personaMenuPos.maxHeight}px` : undefined,
                      visibility: personaMenuPos ? "visible" : "hidden",
                    }}
                    role="menu"
                    aria-label="Choose chat persona"
                  >
                    <div className="nova-popover-heading">Persona</div>
                    {chatSettings.personas.map((p) => {
                      const selected = p.id === activePersona?.id;
                      return (
                        <div
                          key={p.id}
                          className={`nova-project-menu-row ${selected ? "selected" : ""}`}
                        >
                          <button
                            type="button"
                            role="menuitemradio"
                            aria-checked={selected}
                            className="nova-project-menu-select"
                            title={p.description}
                            onClick={(e) => {
                              notifyIslandPopoverSelect(e);
                              onUpdateThread(activeThread.id, (prev) => ({
                                ...prev,
                                personaId: p.id,
                              }));
                              setPersonaMenuOpen(false);
                            }}
                          >
                            <Sparkles size={12} />
                            <span>{p.name}</span>
                            {selected && <Check size={12} className="nova-project-menu-check" />}
                          </button>
                        </div>
                      );
                    })}
                  </div>,
                  document.body
                )}
            </div>

            <span className="nova-unified-divider" aria-hidden="true" />

            {/* The New chat tab stays available; conversation tabs can be closed back to it. */}
            <div className="nova-chat-tabs nova-unified-chat-tabs" aria-label="Active everyday chat">
              <button
                type="button"
                className={`nova-chat-tab nova-chat-new-tab ${
                  chatView === "thread" && !hasMessages ? "selected" : ""
                }`}
                aria-pressed={chatView === "thread" && !hasMessages}
                onClick={() => {
                  switchChatView("thread");
                  if (hasMessages) {
                    onCreateThread({ ephemeral: chatSettings.defaultTemporaryMode });
                  } else {
                    inputRef.current?.focus({ preventScroll: true });
                  }
                }}
              >
                <Plus size={12} />
                <span>New chat</span>
              </button>
              {hasMessages && (
                <div
                  className={`nova-chat-tab ${chatView === "thread" ? "selected" : ""}`}
                  title={activeThread.title}
                >
                  <button
                    type="button"
                    className="nova-chat-tab-main"
                    onClick={() => {
                      switchChatView("thread");
                      inputRef.current?.focus({ preventScroll: true });
                    }}
                  >
                    {activeThread.ephemeral && <Ghost size={11} />}
                    <span className="nova-chat-tab-title">{activeThread.title}</span>
                  </button>
                  <button
                    type="button"
                    className="nova-tab-close"
                    aria-label="Close chat tab"
                    title="Close chat tab"
                    onClick={(e) => {
                      e.stopPropagation();
                      switchChatView("thread");
                      setDraft("");
                      setAttachments([]);
                      setSendError(null);
                      closeAllMenus();
                      onCloseThread(activeThread.id);
                    }}
                  >
                    <X size={10} />
                  </button>
                </div>
              )}
            </div>
          </div>

          {/* Right Context Controls */}
          <div className="nova-context-actions">
            {activeThread.ephemeral && hasMessages && (
              <button
                type="button"
                className="nova-chat-save-inline"
                title="Save temporary chat to history"
                onClick={onSaveEphemeralThread}
              >
                Save
              </button>
            )}

            <button
              type="button"
              className={`nova-icon-btn nova-chat-temp-btn ${activeThread.ephemeral ? "is-temp-active" : ""}`}
              aria-pressed={activeThread.ephemeral}
              title={
                activeThread.ephemeral
                  ? "Temporary chat (not saved). Click for persistent chat."
                  : "Switch to temporary quick-chat (never saved)"
              }
              aria-label="Toggle temporary chat mode"
              onClick={() => {
                switchChatView("thread");
                onCreateThread({ ephemeral: !activeThread.ephemeral });
              }}
            >
              {activeThread.ephemeral ? <FilledGhostIcon size={13} /> : <Ghost size={13} />}
            </button>

            {hasMessages && (
              <button
                type="button"
                className="nova-icon-btn"
                title="Hand off conversation to Agents tab"
                aria-label="Hand off to Agent"
                onClick={() => {
                  const handoff = buildAgentHandoffPrompt(activeThread);
                  onHandoffToAgent({
                    prompt: handoff.prompt,
                    images: handoff.images.map((a) => ({
                      id: a.id,
                      name: a.name,
                      dataUrl: a.dataUrl,
                    })),
                  });
                }}
              >
                <ArrowUpRight size={13} />
              </button>
            )}

            <button
              type="button"
              className={`nova-icon-btn history-trigger-btn ${
                chatView === "history" ? "is-active" : ""
              }`}
              aria-label={chatView === "history" ? "Back to chat" : "Chat history"}
              aria-pressed={chatView === "history"}
              title={chatView === "history" ? "Back to chat" : "Chat history"}
              onClick={() => {
                closeAllMenus();
                switchChatView(chatView === "history" ? "thread" : "history");
              }}
            >
              <HistorySubtabIcon active={chatView === "history"} size={14} />
            </button>

            <button
              type="button"
              className="nova-icon-btn"
              title="Chat settings"
              aria-label="Open Chat settings"
              onClick={() => void novaApi.openHubWindow("chat")}
            >
              <SlidersHorizontal size={13} />
            </button>
          </div>
        </div>

        <div
          key={chatView}
          className={`nova-cal-view-stage ${chatViewSeq > 0 ? `is-${chatViewDir}` : ""}`}
        >
          {chatView === "history" ? (
            <div className="nova-inline-history-wrap" role="region" aria-label="Chat history">
              <div className="nova-inline-history-bar">
                <div className="nova-inline-history-bar-left">
                  <History size={13} />
                  <span>Chat history</span>
                  {threads.length > 0 && (
                    <span className="history-popover-count">{threads.length}</span>
                  )}
                </div>
                <div className="nova-inline-history-bar-right">
                  <div className="history-search-box nova-inline-history-search">
                    <Search size={12} />
                    <input
                      type="text"
                      placeholder="Search saved chats…"
                      value={historySearch}
                      onChange={(e) => setHistorySearch(e.target.value)}
                    />
                    {historySearch && (
                      <button
                        type="button"
                        className="history-search-clear"
                        aria-label="Clear search"
                        onClick={() => setHistorySearch("")}
                      >
                        <X size={11} />
                      </button>
                    )}
                  </div>
                  <button
                    type="button"
                    className="history-refresh-btn"
                    title="New chat"
                    aria-label="New chat"
                    onClick={() => {
                      onCreateThread({ ephemeral: false });
                      switchChatView("thread");
                    }}
                  >
                    <Plus size={12} />
                  </button>
                  <button
                    type="button"
                    className="history-refresh-btn"
                    title="Back to chat"
                    aria-label="Back to chat"
                    onClick={() => switchChatView("thread")}
                  >
                    <X size={12} />
                  </button>
                </div>
              </div>

              <div className="nova-inline-history-list">
                {sortedThreads.length === 0 ? (
                  <div className="history-popover-empty">
                    {threads.length === 0 ? "No saved chats yet" : "No matching chats"}
                  </div>
                ) : (
                  sortedThreads.map((th) => {
                    const relTime = formatRelativeIso(th.updatedAt || th.createdAt);
                    return (
                      <div
                        key={th.id}
                        className={`history-popover-item ${th.pinned ? "is-pinned" : ""}`}
                      >
                        <button
                          type="button"
                          className="history-popover-item-main"
                          title={th.title}
                          onClick={() => {
                            onSelectThread(th.id);
                            switchChatView("thread");
                          }}
                        >
                          {th.pinned ? (
                            <Pin size={12} className="history-item-icon is-pinned" />
                          ) : (
                            <MessageSquare size={12} className="history-item-icon" />
                          )}
                          <span className="history-item-copy">
                            <span className="history-item-title">{th.title}</span>
                            <span className="history-item-meta">
                              {getChatProviderDescriptor(th.provider).shortLabel} ·{" "}
                              {th.messages.length} msg
                            </span>
                          </span>
                        </button>
                        <div className="history-item-trailing">
                          {relTime && <span className="history-item-time">{relTime}</span>}
                          <div className="history-item-actions">
                            <button
                              type="button"
                              className={`history-row-action-btn ${th.pinned ? "is-active" : ""}`}
                              title={th.pinned ? "Unpin chat" : "Pin chat"}
                              aria-label={th.pinned ? "Unpin chat" : "Pin chat"}
                              onClick={(e) => {
                                e.stopPropagation();
                                onUpdateThread(th.id, (prev) => ({
                                  ...prev,
                                  pinned: !prev.pinned,
                                }));
                              }}
                            >
                              <Pin size={11} />
                            </button>
                            <button
                              type="button"
                              className="history-row-action-btn"
                              title="Delete chat"
                              aria-label="Delete chat"
                              onClick={(e) => {
                                e.stopPropagation();
                                onDeleteThread(th.id);
                              }}
                            >
                              <Trash2 size={11} />
                            </button>
                          </div>
                        </div>
                      </div>
                    );
                  })
                )}
              </div>
            </div>
          ) : (
            <>
              {/* Show the conversation transcript after its first message. */}
              {hasMessages && (
          <div
            ref={transcriptContainerRef}
            className="nova-session-detail nova-session-transcript-panel nova-chat-transcript"
          >
            {activeThread.messages.map((msg, idx) => {
              const isUser = msg.role === "user";
              const isStreamingThisMsg = Boolean(
                streamingRun && streamingRun.messageId === msg.id
              );
              const reasoningOpen = Boolean(expandedReasoning[msg.id]);

              if (isUser) {
                return (
                  <div key={msg.id} className="nova-chat-user-row">
                    <div className="ide-prompt-wrap">
                      {msg.attachments.length > 0 && (
                        <div className="nova-chat-msg-thumbs">
                          {msg.attachments.map((att) => {
                            const isImg =
                              (!att.kind || att.kind === "image") &&
                              Boolean(att.dataUrl) &&
                              att.dataUrl.startsWith("data:image/");
                            if (isImg) {
                              return (
                                <img
                                  key={att.id}
                                  src={att.dataUrl}
                                  alt={att.name}
                                  className="nova-chat-msg-thumb"
                                />
                              );
                            }
                            return (
                              <span key={att.id} className="nova-chat-file-chip" title={att.name}>
                                {att.kind === "text" ? (
                                  <FileCode2 size={11} />
                                ) : (
                                  <FileText size={11} />
                                )}
                                <span className="nova-chat-file-chip-name">{att.name}</span>
                                {typeof att.size === "number" && att.size > 0 && (
                                  <span className="nova-chat-file-chip-size">
                                    {formatFileSize(att.size)}
                                  </span>
                                )}
                              </span>
                            );
                          })}
                        </div>
                      )}
                      {msg.content && <div className="ide-prompt-body">{msg.content}</div>}
                    </div>
                  </div>
                );
              }

              return (
                <div key={msg.id} className="nova-chat-assistant-row">
                  <div className="nova-chat-assistant-meta">
                    <span>
                      {getChatProviderDescriptor(msg.provider || activeThread.provider).shortLabel}
                      {msg.model ? ` · ${msg.model}` : ""}
                    </span>
                    {isStreamingThisMsg && <span className="nova-chat-streaming-tag">Streaming…</span>}
                  </div>

                  {msg.reasoning && (
                    <div className="nova-chat-reasoning">
                      <button
                        type="button"
                        className="nova-chat-reasoning-toggle"
                        onClick={() =>
                          setExpandedReasoning((prev) => ({
                            ...prev,
                            [msg.id]: !prev[msg.id],
                          }))
                        }
                      >
                        {reasoningOpen ? <ChevronDown size={11} /> : <ChevronRight size={11} />}
                        <span>Thinking</span>
                      </button>
                      {reasoningOpen && (
                        <pre className="nova-chat-reasoning-body">{msg.reasoning}</pre>
                      )}
                    </div>
                  )}

                  {msg.error ? (
                    <div className="nova-chat-msg-error">
                      <span>{msg.error}</span>
                      <button
                        type="button"
                        className="nova-btn nova-btn-ghost nova-btn-xs"
                        disabled={isAnyStreaming}
                        onClick={() => void handleRegenerate(idx)}
                      >
                        <RefreshCw size={11} /> Retry
                      </button>
                    </div>
                  ) : msg.content ? (
                    <div className="nova-chat-assistant-body">
                      <IdeMarkdown markdown={msg.content} compact />
                    </div>
                  ) : isStreamingThisMsg ? (
                    <div className="nova-chat-thinking-dots" aria-label="Generating response">
                      <span />
                      <span />
                      <span />
                    </div>
                  ) : null}

                  {!isStreamingThisMsg && (msg.content || msg.error) && (
                    <div className="nova-chat-msg-actions">
                      {msg.content && (
                        <button
                          type="button"
                          className="nova-chat-msg-action"
                          onClick={() => handleCopyMessage(msg)}
                          title="Copy response"
                        >
                          {copiedMsgId === msg.id ? <Check size={11} /> : <Copy size={11} />}
                          <span>{copiedMsgId === msg.id ? "Copied" : "Copy"}</span>
                        </button>
                      )}
                      <button
                        type="button"
                        className="nova-chat-msg-action"
                        disabled={isAnyStreaming}
                        onClick={() => void handleRegenerate(idx)}
                        title="Regenerate response"
                      >
                        <RefreshCw size={11} />
                        <span>Retry</span>
                      </button>
                    </div>
                  )}
                </div>
              );
            })}
            <div ref={transcriptEndRef} />
          </div>
        )}

        {/* FLUSH BORDERLESS COMPOSER DOCK (Matches Agents tab 1:1) */}
        <div
          className={`nova-session-composer-dock ${
            !hasMessages ? "nova-session-composer-dock-empty" : ""
          }`}
        >
          <div className="cockpit newrun">
            <AttachmentStrip
              images={attachments
                .filter((a) => a.kind === "image")
                .map((a) => ({ id: a.id, name: a.name, dataUrl: a.dataUrl }))}
              files={attachments.filter((a) => a.kind !== "image")}
              onRemove={(id) => setAttachments((prev) => prev.filter((item) => item.id !== id))}
              onRemoveFile={(id) =>
                setAttachments((prev) => prev.filter((item) => item.id !== id))
              }
            />

            <input
              ref={fileInputRef}
              type="file"
              multiple
              hidden
              onChange={async (e) => {
                const picked = e.target.files ? Array.from(e.target.files) : [];
                e.target.value = "";
                if (picked.length > 0) await appendDroppedFiles(picked);
              }}
            />

            <div className="nova-agent-composer">
              <div className="nova-composer-input-row">
                <textarea
                  ref={inputRef}
                  rows={1}
                  className="nova-textarea cockpit-input"
                  value={draft}
                  placeholder={
                    activeThread.ephemeral
                      ? "Ask anything (temporary)..."
                      : "Ask anything..."
                  }
                  onChange={(e) => setDraft(e.target.value)}
                  onPaste={(e) => void handlePaste(e)}
                  onKeyDown={(e) => {
                    if (e.key !== "Enter") return;
                    if (chatSettings.enterToSend) {
                      if (!e.shiftKey && !e.ctrlKey && !e.metaKey) {
                        e.preventDefault();
                        void handleSend();
                      }
                    } else if (e.ctrlKey || e.metaKey) {
                      e.preventDefault();
                      void handleSend();
                    }
                  }}
                />
              </div>

              <div className="nova-composer-toolbar">
                <div className="nova-composer-tools-left">
                  {/* + Attachment & Screen Snip Menu */}
                  <div className="nova-composer-add-wrap" ref={attachWrapRef}>
                    <button
                      type="button"
                      className={`nova-composer-add ${attachments.length > 0 ? "has-attachments" : ""}`}
                      aria-label="Add image or capture screen"
                      aria-expanded={attachMenuOpen}
                      title="Attach image or capture screen"
                      onClick={() => {
                        const next = !attachMenuOpen;
                        closeAllMenus();
                        setAttachMenuOpen(next);
                      }}
                    >
                      <Plus size={17} />
                      {attachments.length > 0 && <span>{attachments.length}</span>}
                    </button>

                    {attachMenuOpen &&
                      createPortal(
                        <div
                          ref={attachMenuRef}
                          className="nova-composer-menu is-portaled"
                          data-nova-island-hover-region={attachMenuPos ? "true" : undefined}
                          style={{
                            top: `${attachMenuPos?.top ?? -10000}px`,
                            left: `${attachMenuPos?.left ?? 8}px`,
                            visibility: attachMenuPos ? "visible" : "hidden",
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
                              setAttachMenuOpen(false);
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
                              setAttachMenuOpen(false);
                              await handleSnip();
                            }}
                          >
                            <Camera size={15} />
                            <span>Capture screen</span>
                          </button>
                        </div>,
                        document.body
                      )}
                  </div>

                  {/* Monochrome Provider Picker */}
                  <div className="agent-provider-picker" ref={providerWrapRef}>
                    <button
                      type="button"
                      className={`agent-provider-trigger ${providerMenuOpen ? "is-open" : ""}`}
                      aria-haspopup="listbox"
                      aria-expanded={providerMenuOpen}
                      title={activeProviderDesc.hint}
                      onClick={() => {
                        onRefreshSecrets();
                        const next = !providerMenuOpen;
                        closeAllMenus();
                        setProviderMenuOpen(next);
                      }}
                    >
                      <Bot size={12} />
                      <span>{activeProviderDesc.label}</span>
                      <ChevronDown size={10} className={providerMenuOpen ? "is-open" : ""} />
                    </button>

                    {providerMenuOpen &&
                      createPortal(
                        <div
                          ref={providerMenuRef}
                          className="agent-provider-menu is-portaled"
                          data-nova-island-hover-region={providerMenuPos ? "true" : undefined}
                          style={{
                            top: `${providerMenuPos?.top ?? -10000}px`,
                            left: `${providerMenuPos?.left ?? 8}px`,
                            maxHeight: providerMenuPos ? `${providerMenuPos.maxHeight}px` : undefined,
                            visibility: providerMenuPos ? "visible" : "hidden",
                          }}
                          role="listbox"
                          aria-label="Choose chat provider"
                        >
                          <div className="nova-popover-heading" role="presentation">
                            Provider
                          </div>
                          {CHAT_PROVIDER_CATALOG.map((p) => {
                            const selected = activeThread.provider === p.id;
                            const ready = isProviderReady(p.id);
                            return (
                              <button
                                key={p.id}
                                type="button"
                                role="option"
                                aria-selected={selected}
                                className={`agent-provider-option ${selected ? "is-selected" : ""}`}
                                onClick={(e) => {
                                  notifyIslandPopoverSelect(e);
                                  handleSelectProvider(p.id);
                                  setProviderMenuOpen(false);
                                }}
                              >
                                <span className="agent-provider-option-copy">{p.label}</span>
                                {!ready && (
                                  <span className="nova-chat-streaming-tag">
                                    {p.requiresKey ? "No key" : "Missing"}
                                  </span>
                                )}
                                {selected && (
                                  <Check size={13} className="agent-provider-option-check" />
                                )}
                              </button>
                            );
                          })}
                        </div>,
                        document.body
                      )}
                  </div>

                  {/* Monochrome Model Picker (live ModelEffortPicker for CLI providers) */}
                  {isCliProvider && cliDescriptor ? (
                    <ModelEffortPicker
                      descriptor={cliDescriptor}
                      modelId={activeThread.model ?? ""}
                      effort={activeThread.effort ?? ""}
                      defaultOptionLabel="CLI default"
                      defaultMetaLabel="CLI config"
                      triggerFallbackLabel="CLI default"
                      onOpen={closeAllMenus}
                      onChange={(nextModel, nextEffort) =>
                        onUpdateThread(activeThread.id, (prev) => ({
                          ...prev,
                          model: nextModel || null,
                          effort: nextEffort || null,
                          updatedAt: new Date().toISOString(),
                        }))
                      }
                    />
                  ) : (
                    <div className="agent-provider-picker" ref={modelWrapRef}>
                      <button
                        type="button"
                        className={`agent-provider-trigger nova-chat-model-trigger ${modelMenuOpen ? "is-open" : ""}`}
                        aria-haspopup="listbox"
                        aria-expanded={modelMenuOpen}
                        title="Select or enter a model ID"
                        onClick={() => {
                          const next = !modelMenuOpen;
                          closeAllMenus();
                          setModelMenuOpen(next);
                        }}
                      >
                        <Cpu size={12} />
                        <span>{effectiveModelLabel}</span>
                        <ChevronDown size={10} className={modelMenuOpen ? "is-open" : ""} />
                      </button>

                      {modelMenuOpen &&
                        createPortal(
                          <div
                            ref={modelMenuRef}
                            className="agent-provider-menu is-portaled nova-chat-model-menu"
                            data-nova-island-hover-region={modelMenuPos ? "true" : undefined}
                            style={{
                              top: `${modelMenuPos?.top ?? -10000}px`,
                              left: `${modelMenuPos?.left ?? 8}px`,
                              maxHeight: modelMenuPos ? `${modelMenuPos.maxHeight}px` : undefined,
                              visibility: modelMenuPos ? "visible" : "hidden",
                            }}
                            role="listbox"
                            aria-label="Choose model"
                          >
                            <div className="nova-popover-heading" role="presentation">
                              Model ({activeProviderDesc.shortLabel})
                            </div>
                            {activeProviderDesc.models.length > 0 ? (
                              activeProviderDesc.models.map((m) => {
                                const selected = effectiveModelLabel === m;
                                return (
                                  <button
                                    key={m}
                                    type="button"
                                    role="option"
                                    aria-selected={selected}
                                    className={`agent-provider-option ${selected ? "is-selected" : ""}`}
                                    onClick={(e) => {
                                      notifyIslandPopoverSelect(e);
                                      handleSelectProvider(activeThread.provider, m);
                                      setModelMenuOpen(false);
                                    }}
                                  >
                                    <span className="agent-provider-option-copy">{m}</span>
                                    {selected && (
                                      <Check size={13} className="agent-provider-option-check" />
                                    )}
                                  </button>
                                );
                              })
                            ) : (
                              <button
                                type="button"
                                role="option"
                                aria-selected={!activeThread.model}
                                className={`agent-provider-option ${!activeThread.model ? "is-selected" : ""}`}
                                onClick={(e) => {
                                  notifyIslandPopoverSelect(e);
                                  handleSelectProvider(activeThread.provider, null);
                                  setModelMenuOpen(false);
                                }}
                              >
                                <span className="agent-provider-option-copy">CLI default</span>
                                {!activeThread.model && (
                                  <Check size={13} className="agent-provider-option-check" />
                                )}
                              </button>
                            )}

                            <div className="nova-chat-model-custom-row">
                              <input
                                type="text"
                                placeholder="Custom model ID..."
                                value={customModelDraft}
                                onChange={(e) => setCustomModelDraft(e.target.value)}
                                onKeyDown={(e) => {
                                  if (e.key === "Enter") {
                                    e.preventDefault();
                                    handleSelectProvider(
                                      activeThread.provider,
                                      customModelDraft.trim() || null
                                    );
                                    setModelMenuOpen(false);
                                  }
                                }}
                              />
                              <button
                                type="button"
                                className="nova-btn nova-btn-ghost nova-btn-xs"
                                onClick={(e) => {
                                  notifyIslandPopoverSelect(e);
                                  handleSelectProvider(
                                    activeThread.provider,
                                    customModelDraft.trim() || null
                                  );
                                  setModelMenuOpen(false);
                                }}
                              >
                                Use
                              </button>
                            </div>
                          </div>,
                          document.body
                        )}
                    </div>
                  )}
                </div>

                <div className="nova-composer-tools-right">
                  <div className="nova-composer-actions">
                    <button
                      type="button"
                      className="nova-composer-send"
                      disabled={isAnyStreaming || (!draft.trim() && attachments.length === 0)}
                      aria-label="Send message"
                      title="Send message"
                      onClick={() => void handleSend()}
                    >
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
                    </button>
                    {isStreamingThisThread && streamingRun && (
                      <button
                        type="button"
                        className="nova-composer-stop"
                        aria-label="Stop generating"
                        title="Stop generating"
                        onClick={() => void novaApi.stopChatRun(streamingRun.runId)}
                      >
                        <Square size={10} fill="currentColor" strokeWidth={0} />
                      </button>
                    )}
                  </div>
                </div>
              </div>
            </div>

            {sendError && (
              <div className="ide-note-small">
                <span>{sendError}</span>
              </div>
            )}
            {!sendError && !activeProviderReady && (
              <div className="ide-note-small">
                <span>
                  {activeProviderDesc.requiresKey
                    ? `${activeProviderDesc.label} needs an API key.`
                    : `${activeProviderDesc.label} not found.`}
                </span>{" "}
                <button
                  type="button"
                  className="nova-chat-note-action"
                  onClick={() => void novaApi.openHubWindow("chat")}
                >
                  Open Chat settings
                </button>
                {activeThread.provider !== "cli_agy" && isProviderReady("cli_agy") && (
                  <>
                    {" · "}
                    <button
                      type="button"
                      className="nova-chat-note-action"
                      onClick={() => handleSelectProvider("cli_agy", null)}
                    >
                      Use Antigravity CLI
                    </button>
                  </>
                )}
              </div>
            )}
          </div>
        </div>
            </>
          )}
        </div>
      </div>
    </div>
  );
};
