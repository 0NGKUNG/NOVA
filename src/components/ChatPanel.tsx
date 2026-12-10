import React, { useCallback, useEffect, useMemo, useRef, useState } from "react";
import {
  ChatAttachment,
  ChatMessage,
  ChatProviderId,
  ChatSecretsStatus,
  ChatThread,
  NovaSnapshot,
} from "../types";
import { novaApi } from "../lib/novaClient";
import { withNativeDialog } from "../lib/nativeDialog";
import {
  deriveThreadTitle,
  getChatProviderDescriptor,
  normalizeChatSettings,
  sortChatThreads,
} from "../lib/chatStore";
import { useIslandPopover } from "./IslandPopover";
import { TabStage } from "./TabStage";
import { getAgentDescriptor } from "../agents/registry";
import type { AttachedImageItem } from "./AgentComposer";
import {
  AttachedFileItem,
  CHAT_DROP_FILES_EVENT,
  consumePendingDroppedFiles,
  extractFilesFromDataTransfer,
  readFilesToAttachments,
} from "../lib/fileAttachments";
import { autoResizeTextarea } from "../lib/domUtils";
import { ChatContextBar } from "./chat/ChatContextBar";
import { ChatHistoryView } from "./chat/ChatHistoryView";
import { ChatMessageList } from "./chat/ChatMessageList";
import { ChatComposerDock } from "./chat/ChatComposerDock";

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
  initialPrompt?: string;
  initialPromptSeq?: number;
}

const MAX_CHAT_ATTACHMENTS = 6;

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
  initialPrompt,
  initialPromptSeq,
}) => {
  const chatSettings = useMemo(
    () => normalizeChatSettings(snapshot.settings.chat),
    [snapshot.settings.chat]
  );

  const [draft, setDraft] = useState("");
  const lastChatHandoffSeqRef = useRef<number>(0);
  useEffect(() => {
    if (!initialPromptSeq || initialPromptSeq === lastChatHandoffSeqRef.current) return;
    lastChatHandoffSeqRef.current = initialPromptSeq;
    if (typeof initialPrompt === "string" && initialPrompt.trim()) {
      setDraft(initialPrompt);
      setChatView("thread");
      window.requestAnimationFrame(() => inputRef.current?.focus());
    }
  }, [initialPrompt, initialPromptSeq]);
  const [attachments, setAttachments] = useState<AttachedFileItem[]>([]);
  const [sendError, setSendError] = useState<string | null>(null);
  const [copiedMsgId, setCopiedMsgId] = useState<string | null>(null);
  const [expandedReasoning, setExpandedReasoning] = useState<Record<string, boolean>>({});
  const [customModelDraft, setCustomModelDraft] = useState("");

  // Popovers (portaled via useIslandPopover) + in-Island history subtab
  const [personaMenuOpen, setPersonaMenuOpen] = useState(false);
  const [chatView, setChatView] = useState<"thread" | "history">("thread");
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
    autoResizeTextarea(inputRef.current, 48, 112);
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
        <ChatContextBar
          personas={chatSettings.personas}
          activePersona={activePersona}
          activeThread={activeThread}
          chatView={chatView}
          hasMessages={hasMessages}
          defaultTemporaryMode={chatSettings.defaultTemporaryMode}
          personaMenuOpen={personaMenuOpen}
          personaWrapRef={personaWrapRef}
          personaMenuRef={personaMenuRef}
          personaMenuPos={personaMenuPos}
          onTogglePersonaMenu={() => {
            const next = !personaMenuOpen;
            closeAllMenus();
            setPersonaMenuOpen(next);
          }}
          onSelectPersona={(personaId) => {
            onUpdateThread(activeThread.id, (prev) => ({
              ...prev,
              personaId,
            }));
            setPersonaMenuOpen(false);
          }}
          onSwitchChatView={(view) => {
            closeAllMenus();
            switchChatView(view);
          }}
          onCreateThread={onCreateThread}
          onCloseActiveThread={() => {
            switchChatView("thread");
            setDraft("");
            setAttachments([]);
            setSendError(null);
            closeAllMenus();
            onCloseThread(activeThread.id);
          }}
          onSaveEphemeralThread={onSaveEphemeralThread}
          onHandoffToAgent={onHandoffToAgent}
          onFocusInput={() => inputRef.current?.focus({ preventScroll: true })}
        />

        <TabStage stageKey={chatView} className="nova-cal-view-stage">
          {chatView === "history" ? (
            <ChatHistoryView
              totalThreadsCount={threads.length}
              sortedThreads={sortedThreads}
              historySearch={historySearch}
              onHistorySearchChange={setHistorySearch}
              onCreateNewChat={() => {
                onCreateThread({ ephemeral: false });
                switchChatView("thread");
              }}
              onBackToThread={() => switchChatView("thread")}
              onSelectThread={(threadId) => {
                onSelectThread(threadId);
                switchChatView("thread");
              }}
              onTogglePinThread={(threadId) =>
                onUpdateThread(threadId, (prev) => ({
                  ...prev,
                  pinned: !prev.pinned,
                }))
              }
              onDeleteThread={onDeleteThread}
            />
          ) : (
            <>
              {hasMessages && (
                <ChatMessageList
                  activeThread={activeThread}
                  streamingRun={streamingRun}
                  isAnyStreaming={isAnyStreaming}
                  expandedReasoning={expandedReasoning}
                  copiedMsgId={copiedMsgId}
                  transcriptContainerRef={transcriptContainerRef}
                  transcriptEndRef={transcriptEndRef}
                  onToggleReasoning={(msgId) =>
                    setExpandedReasoning((prev) => ({
                      ...prev,
                      [msgId]: !prev[msgId],
                    }))
                  }
                  onCopyMessage={handleCopyMessage}
                  onRegenerate={(idx) => void handleRegenerate(idx)}
                />
              )}

              <ChatComposerDock
                activeThread={activeThread}
                hasMessages={hasMessages}
                draft={draft}
                attachments={attachments}
                enterToSend={chatSettings.enterToSend}
                isAnyStreaming={isAnyStreaming}
                isStreamingThisThread={isStreamingThisThread}
                streamingRunId={streamingRun?.runId ?? null}
                sendError={sendError}
                activeProviderDesc={activeProviderDesc}
                activeProviderReady={activeProviderReady}
                isProviderReady={isProviderReady}
                isCliProvider={isCliProvider}
                cliDescriptor={cliDescriptor}
                effectiveModelLabel={effectiveModelLabel}
                customModelDraft={customModelDraft}
                attachMenuOpen={attachMenuOpen}
                providerMenuOpen={providerMenuOpen}
                modelMenuOpen={modelMenuOpen}
                attachWrapRef={attachWrapRef}
                attachMenuRef={attachMenuRef}
                attachMenuPos={attachMenuPos}
                providerWrapRef={providerWrapRef}
                providerMenuRef={providerMenuRef}
                providerMenuPos={providerMenuPos}
                modelWrapRef={modelWrapRef}
                modelMenuRef={modelMenuRef}
                modelMenuPos={modelMenuPos}
                inputRef={inputRef}
                fileInputRef={fileInputRef}
                onDraftChange={setDraft}
                onPaste={(e) => void handlePaste(e)}
                onRemoveAttachment={(id) =>
                  setAttachments((prev) => prev.filter((item) => item.id !== id))
                }
                onPickedFiles={(picked) => void appendDroppedFiles(picked)}
                onToggleAttachMenu={() => {
                  const next = !attachMenuOpen;
                  closeAllMenus();
                  setAttachMenuOpen(next);
                }}
                onCloseAttachMenu={() => setAttachMenuOpen(false)}
                onSnip={() => void handleSnip()}
                onToggleProviderMenu={() => {
                  onRefreshSecrets();
                  const next = !providerMenuOpen;
                  closeAllMenus();
                  setProviderMenuOpen(next);
                }}
                onCloseProviderMenu={() => setProviderMenuOpen(false)}
                onSelectProvider={handleSelectProvider}
                onToggleModelMenu={() => {
                  const next = !modelMenuOpen;
                  closeAllMenus();
                  setModelMenuOpen(next);
                }}
                onCloseModelMenu={() => setModelMenuOpen(false)}
                onCustomModelDraftChange={setCustomModelDraft}
                onUpdateCliModel={(nextModel, nextEffort) =>
                  onUpdateThread(activeThread.id, (prev) => ({
                    ...prev,
                    model: nextModel || null,
                    effort: nextEffort || null,
                    updatedAt: new Date().toISOString(),
                  }))
                }
                onCloseAllMenus={closeAllMenus}
                onSend={() => void handleSend()}
              />
            </>
          )}
        </TabStage>
      </div>
    </div>
  );
};
