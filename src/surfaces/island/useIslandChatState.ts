import { useCallback, useEffect, useMemo, useState } from "react";
import type {
  ChatSecretsStatus,
  ChatSettings,
  ChatStreamEvent,
  ChatThread,
} from "../../types";
import { NOVA_CHAT_STREAM_EVENT, novaApi } from "../../lib/novaClient";
import {
  createChatThread,
  loadCachedChatThreads,
  normalizeChatSettings,
  saveCachedChatThreads,
} from "../../lib/chatStore";

export function useIslandChatState(rawChatSettings: ChatSettings | undefined) {
  const normalizedChatSettings = useMemo(
    () => normalizeChatSettings(rawChatSettings),
    [rawChatSettings]
  );
  const [chatThreads, setChatThreads] = useState<ChatThread[]>(() => loadCachedChatThreads());
  const [ephemeralChatThread, setEphemeralChatThread] = useState<ChatThread | null>(() =>
    normalizedChatSettings.defaultTemporaryMode
      ? createChatThread({
          provider: normalizedChatSettings.defaultProvider,
          model: normalizedChatSettings.defaultModel ?? null,
          personaId: normalizedChatSettings.activePersonaId,
          ephemeral: true,
        })
      : null
  );
  const [unsavedChatThread, setUnsavedChatThread] = useState<ChatThread | null>(null);
  const [activeChatId, setActiveChatId] = useState<string>(() => {
    const cached = loadCachedChatThreads();
    return cached[0]?.id ?? "";
  });
  const [chatStreamingRun, setChatStreamingRun] = useState<{
    runId: string;
    threadId: string;
    messageId: string;
  } | null>(null);
  const [chatSecretsStatus, setChatSecretsStatus] = useState<ChatSecretsStatus | null>(null);

  const refreshChatSecretsStatus = useCallback(() => {
    void novaApi
      .getChatSecretsStatus()
      .then((res) => {
        if (res?.ok && res.status) setChatSecretsStatus(res.status);
      })
      .catch(() => {});
  }, []);

  useEffect(() => {
    let cancelled = false;
    void novaApi
      .getChatThreads()
      .then((res) => {
        if (cancelled || !res || !Array.isArray(res.threads)) return;
        setChatThreads((current) => {
          if (res.threads.length === 0 && current.length > 0) {
            void novaApi.saveChatThreads(current).catch(() => {});
            return current;
          }
          saveCachedChatThreads(res.threads);
          return res.threads;
        });
      })
      .catch(() => {});
    refreshChatSecretsStatus();
    return () => {
      cancelled = true;
    };
  }, [refreshChatSecretsStatus]);

  const activeChatThread = useMemo<ChatThread>(() => {
    if (unsavedChatThread && activeChatId === unsavedChatThread.id) {
      return unsavedChatThread;
    }
    if (ephemeralChatThread && (activeChatId === ephemeralChatThread.id || !activeChatId)) {
      return ephemeralChatThread;
    }
    const found = chatThreads.find((t) => t.id === activeChatId);
    if (found) return found;
    if (chatThreads.length > 0) return chatThreads[0];
    if (ephemeralChatThread) return ephemeralChatThread;
    return createChatThread({
      provider: normalizedChatSettings.defaultProvider,
      model: normalizedChatSettings.defaultModel ?? null,
      personaId: normalizedChatSettings.activePersonaId,
      ephemeral: normalizedChatSettings.defaultTemporaryMode,
    });
  }, [activeChatId, chatThreads, ephemeralChatThread, normalizedChatSettings, unsavedChatThread]);

  const commitChatThreads = useCallback((updater: (prev: ChatThread[]) => ChatThread[]) => {
    setChatThreads((prev) => {
      const next = updater(prev);
      saveCachedChatThreads(next);
      void novaApi.saveChatThreads(next).catch(() => {});
      return next;
    });
  }, []);

  const handleSelectChatThread = useCallback((threadId: string) => {
    setActiveChatId(threadId);
  }, []);

  const handleCreateChatThread = useCallback(
    (opts?: { ephemeral?: boolean }) => {
      const isEph = Boolean(opts?.ephemeral);
      const fresh = createChatThread({
        provider: normalizedChatSettings.defaultProvider,
        model: normalizedChatSettings.defaultModel ?? null,
        personaId: normalizedChatSettings.activePersonaId,
        ephemeral: isEph,
      });
      if (isEph) {
        setEphemeralChatThread(fresh);
        setUnsavedChatThread(null);
        setActiveChatId(fresh.id);
      } else {
        setEphemeralChatThread(null);
        setUnsavedChatThread(fresh);
        setActiveChatId(fresh.id);
      }
    },
    [normalizedChatSettings]
  );

  const handleCloseChatThread = useCallback(
    (threadId: string) => {
      if (activeChatThread.id !== threadId) return;
      handleCreateChatThread({ ephemeral: normalizedChatSettings.defaultTemporaryMode });
    },
    [activeChatThread.id, handleCreateChatThread, normalizedChatSettings.defaultTemporaryMode]
  );

  const handleUpdateChatThread = useCallback(
    (threadId: string, updater: (prev: ChatThread) => ChatThread) => {
      if (ephemeralChatThread && ephemeralChatThread.id === threadId) {
        setEphemeralChatThread((prev) => (prev && prev.id === threadId ? updater(prev) : prev));
        return;
      }
      if (unsavedChatThread && unsavedChatThread.id === threadId) {
        const updated = updater(unsavedChatThread);
        if (updated.messages.length > 0) {
          setUnsavedChatThread(null);
          commitChatThreads((prev) => [updated, ...prev.filter((thread) => thread.id !== threadId)]);
        } else {
          setUnsavedChatThread(updated);
        }
        setActiveChatId(threadId);
        return;
      }
      commitChatThreads((prev) => {
        const exists = prev.some((t) => t.id === threadId);
        if (exists) {
          return prev.map((t) => (t.id === threadId ? updater(t) : t));
        }
        const created = updater(activeChatThread);
        return created.ephemeral ? prev : [created, ...prev];
      });
      setActiveChatId(threadId);
    },
    [activeChatThread, commitChatThreads, ephemeralChatThread, unsavedChatThread]
  );

  const handleSaveEphemeralChatThread = useCallback(() => {
    if (!ephemeralChatThread) return;
    const saved: ChatThread = {
      ...ephemeralChatThread,
      ephemeral: false,
      title:
        ephemeralChatThread.title === "Temporary chat"
          ? "Saved chat"
          : ephemeralChatThread.title,
      updatedAt: new Date().toISOString(),
    };
    setEphemeralChatThread(null);
    commitChatThreads((prev) => [saved, ...prev.filter((t) => t.id !== saved.id)]);
    setActiveChatId(saved.id);
  }, [commitChatThreads, ephemeralChatThread]);

  const handleDeleteChatThread = useCallback(
    (threadId: string) => {
      if (ephemeralChatThread && ephemeralChatThread.id === threadId) {
        setEphemeralChatThread(null);
        const fallback = chatThreads[0];
        if (fallback) {
          setActiveChatId(fallback.id);
        } else {
          handleCreateChatThread({ ephemeral: normalizedChatSettings.defaultTemporaryMode });
        }
        return;
      }
      const fallback = chatThreads.find((thread) => thread.id !== threadId);
      commitChatThreads((prev) => {
        return prev.filter((t) => t.id !== threadId);
      });
      if (activeChatId === threadId) {
        if (fallback) {
          setActiveChatId(fallback.id);
        } else {
          handleCreateChatThread({ ephemeral: normalizedChatSettings.defaultTemporaryMode });
        }
      }
    },
    [
      activeChatId,
      chatThreads,
      commitChatThreads,
      ephemeralChatThread,
      handleCreateChatThread,
      normalizedChatSettings.defaultTemporaryMode,
    ]
  );

  useEffect(() => {
    const onChatStream = (ev: Event) => {
      const detail = (ev as CustomEvent<ChatStreamEvent>).detail;
      if (!detail || !detail.threadId || !detail.messageId) return;

      const applyEventToThread = (thread: ChatThread): ChatThread => {
        if (thread.id !== detail.threadId) return thread;
        const nextMsgs = thread.messages.map((m) => {
          if (m.id !== detail.messageId) return m;
          if (detail.event === "delta") {
            return { ...m, content: `${m.content}${detail.delta ?? ""}` };
          }
          if (detail.event === "reasoning") {
            return {
              ...m,
              reasoning: `${m.reasoning ?? ""}${detail.text ?? ""}`,
            };
          }
          if (detail.event === "done") {
            return {
              ...m,
              content:
                detail.content && detail.content.length >= m.content.length
                  ? detail.content
                  : m.content,
              reasoning: detail.reasoning ?? m.reasoning ?? null,
              model: detail.model ?? m.model ?? null,
              error: null,
            };
          }
          if (detail.event === "error") {
            return {
              ...m,
              error: detail.error || "Chat request failed.",
            };
          }
          return m;
        });

        return {
          ...thread,
          updatedAt: new Date().toISOString(),
          cliConversationId: detail.cliConversationId ?? thread.cliConversationId ?? null,
          cliProvider: detail.cliConversationId
            ? detail.provider ?? thread.provider
            : thread.cliProvider ?? null,
          messages: nextMsgs,
        };
      };

      const isFinal = detail.event === "done" || detail.event === "error";
      setEphemeralChatThread((prev) => {
        if (!prev || prev.id !== detail.threadId) return prev;
        return applyEventToThread(prev);
      });

      setChatThreads((prev) => {
        if (!prev.some((t) => t.id === detail.threadId)) return prev;
        const next = prev.map(applyEventToThread);
        if (isFinal) {
          saveCachedChatThreads(next);
          void novaApi.saveChatThreads(next).catch(() => {});
        }
        return next;
      });

      if (isFinal) {
        setChatStreamingRun((cur) => (cur && cur.runId === detail.runId ? null : cur));
      }
    };

    window.addEventListener(NOVA_CHAT_STREAM_EVENT, onChatStream);
    return () => {
      window.removeEventListener(NOVA_CHAT_STREAM_EVENT, onChatStream);
    };
  }, []);

  return {
    chatThreads,
    activeChatThread,
    chatStreamingRun,
    setChatStreamingRun,
    chatSecretsStatus,
    refreshChatSecretsStatus,
    handleSelectChatThread,
    handleCreateChatThread,
    handleCloseChatThread,
    handleUpdateChatThread,
    handleSaveEphemeralChatThread,
    handleDeleteChatThread,
  };
}
