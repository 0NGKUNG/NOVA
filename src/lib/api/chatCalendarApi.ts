import {
  CalendarItem,
  ChatAttachment,
  ChatMessage,
  ChatSecretsStatus,
  ChatThread,
  NovaSettings,
  NovaSnapshot,
} from "../../types";
import { getJson, postJson } from "./transport";

export const chatCalendarApi = {
  fetchSnapshot: () => getJson<NovaSnapshot>("/api/snapshot"),
  saveSettings: (settings: NovaSettings) => postJson("/api/settings", settings),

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
  testChatProvider: (payload: {
    provider: string;
    model?: string | null;
    baseUrl?: string | null;
  }) =>
    postJson<{ ok: boolean; latencyMs?: number; message?: string; error?: string }>(
      "/api/chat/test",
      payload
    ),
  listLocalChatModels: (baseUrl?: string | null) =>
    postJson<{ ok: boolean; models?: string[]; error?: string }>("/api/chat/local-models", {
      baseUrl,
    }),
};
