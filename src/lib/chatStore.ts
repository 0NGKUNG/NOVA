import {
  ChatAttachment,
  ChatPersonaPreset,
  ChatProviderConfig,
  ChatProviderId,
  ChatSettings,
  ChatThread,
} from "../types";

export const CHAT_THREADS_CACHE_KEY = "nova_chat_threads_v1";

export type ChatProviderGroup = "cli" | "cloud" | "local";

export interface ChatProviderDescriptor {
  id: ChatProviderId;
  label: string;
  shortLabel: string;
  group: ChatProviderGroup;
  requiresKey: boolean;
  defaultModel: string;
  models: string[];
  placeholderKey?: string;
  hint: string;
}

export const CHAT_PROVIDER_CATALOG: readonly ChatProviderDescriptor[] = [
  {
    id: "cli_agy",
    label: "Antigravity CLI",
    shortLabel: "AGY CLI",
    group: "cli",
    requiresKey: false,
    defaultModel: "",
    models: [],
    hint: "Zero-key subscription relay via agy.exe (isolated sandbox)",
  },
  {
    id: "cli_codex",
    label: "Codex CLI",
    shortLabel: "Codex CLI",
    group: "cli",
    requiresKey: false,
    defaultModel: "",
    models: [],
    hint: "Zero-key subscription relay via codex.exe (read-only)",
  },
  {
    id: "cli_claude", label: "Claude Code", shortLabel: "Claude", group: "cli",
    requiresKey: false, defaultModel: "", models: [],
    hint: "Zero-key subscription relay via claude.exe",
  },
  {
    id: "gemini",
    label: "Google Gemini",
    shortLabel: "Gemini",
    group: "cloud",
    requiresKey: true,
    defaultModel: "gemini-3.8-flash",
    models: [
      "gemini-3.8-flash",
      "gemini-3.5-flash-lite",
      "gemini-4-hydrogen",
      "gemini-4-neon",
      "gemini-4-carbon",
    ],
    placeholderKey: "AIza...",
    hint: "Gemini Interactions API (multimodal)",
  },
  {
    id: "openai",
    label: "OpenAI",
    shortLabel: "OpenAI",
    group: "cloud",
    requiresKey: true,
    defaultModel: "gpt-6.2-sol",
    models: ["gpt-6.2-sol", "gpt-6.1-terra", "gpt-6-luna", "gpt-6.2-astra"],
    placeholderKey: "sk-...",
    hint: "OpenAI API (GPT-6 series)",
  },
  {
    id: "anthropic",
    label: "Anthropic Claude",
    shortLabel: "Claude",
    group: "cloud",
    requiresKey: true,
    defaultModel: "claude-sonnet-5-5",
    models: ["claude-sonnet-5-5", "claude-opus-5-5", "claude-haiku-5-5"],
    placeholderKey: "sk-ant-...",
    hint: "Anthropic Messages API (Claude 5.5)",
  },
  {
    id: "groq",
    label: "Groq",
    shortLabel: "Groq",
    group: "cloud",
    requiresKey: true,
    defaultModel: "openai/gpt-oss-120b",
    models: [
      "openai/gpt-oss-120b",
      "openai/gpt-oss-20b",
      "llama-3.3-70b-versatile",
      "llama-3.1-8b-instant",
      "qwen/qwen3.8-27b",
    ],
    placeholderKey: "gsk_...",
    hint: "Ultra-fast LPU inference",
  },
  {
    id: "openrouter",
    label: "OpenRouter",
    shortLabel: "OpenRouter",
    group: "cloud",
    requiresKey: true,
    defaultModel: "google/gemini-3.8-flash",
    models: [
      "google/gemini-3.8-flash",
      "anthropic/claude-sonnet-5.5",
      "openai/gpt-6-sol",
      "openai/gpt-6-luna",
    ],
    placeholderKey: "sk-or-...",
    hint: "Unified gateway for 100+ models",
  },
  {
    id: "ollama",
    label: "Ollama / Local LLM",
    shortLabel: "Local",
    group: "local",
    requiresKey: false,
    defaultModel: "gemma4:12b",
    models: ["gemma4:12b", "qwen3.8:27b", "llama3.1:8b", "deepseek-r1:8b", "qwen3:4b"],
    placeholderKey: "Optional token",
    hint: "Local Ollama, LM Studio, or OpenAI-compatible server",
  },
];

export const DEFAULT_CHAT_PERSONAS: ChatPersonaPreset[] = [
  {
    id: "general",
    name: "General",
    description: "Clear, concise everyday assistant for quick answers and ideas.",
    systemPrompt:
      "You are NOVA, a helpful, concise everyday AI assistant. Answer directly, accurately, and clearly using clean Markdown when helpful.",
    builtIn: true,
  },
  {
    id: "study",
    name: "Study Tutor",
    description: "Step-by-step CS & Software Engineering explanations with intuition first.",
    systemPrompt:
      "You are NOVA Study Tutor for a Software Engineering student. Explain concepts with clear intuition first, concrete examples, edge cases, and time/space complexity when relevant.",
    builtIn: true,
  },
  {
    id: "bilingual",
    name: "Bilingual EN/TH",
    description: "Natural Thai + English technical code-switching and translation.",
    systemPrompt:
      "You are NOVA Bilingual Assistant fluent in Thai (ภาษาไทย) and English. Match the user's language naturally, keep technical terms in English when clearer, and help translate or proofread cleanly.",
    builtIn: true,
  },
  {
    id: "code",
    name: "Code Explainer",
    description: "Diagnose errors, trace bugs, and explain snippets without editing files.",
    systemPrompt:
      "You are NOVA Code Explainer. Analyze code snippets, stack traces, and architecture questions concisely. Point out root causes, pitfalls, and clean fixes.",
    builtIn: true,
  },
];

export const PERSONA_STARTER_PROMPTS: Record<string, string[]> = {
  general: [
    "Summarize the trade-offs between REST and GraphQL",
    "Help me brainstorm a clean architecture for a side project",
  ],
  study: [
    "Explain Dijkstra vs Bellman-Ford with intuition & Big-O",
    "Walk me through database normalization (1NF → 3NF) with an example",
  ],
  bilingual: [
    "ช่วยสรุปและแปลข้อความนี้เป็นภาษาไทยแบบอ่านง่าย",
    "Proofread this English email/message and make it sound natural",
  ],
  code: [
    "Explain why this async function has a race condition",
    "Review this SQL query and suggest how to index it",
  ],
};

export function getChatProviderDescriptor(id: string): ChatProviderDescriptor {
  return (
    CHAT_PROVIDER_CATALOG.find((p) => p.id === id) ?? CHAT_PROVIDER_CATALOG[0]
  );
}

const LEGACY_CHAT_MODEL_MAP: Record<string, Record<string, string>> = {
  gemini: {
    "gemini-2.5-flash": "gemini-3.8-flash",
    "gemini-2.0-flash": "gemini-3.8-flash",
    "gemini-1.5-flash": "gemini-3.8-flash",
    "gemini-2.5-flash-lite": "gemini-3.5-flash-lite",
    "gemini-2.0-flash-lite": "gemini-3.5-flash-lite",
    "gemini-2.5-pro": "gemini-4-neon",
    "gemini-1.5-pro": "gemini-4-neon",
  },
  openai: {
    "gpt-4o-mini": "gpt-6-luna",
    "gpt-4o": "gpt-6.2-sol",
    "o3-mini": "gpt-6.1-terra",
  },
  anthropic: {
    "claude-3-7-sonnet-latest": "claude-sonnet-5-5",
    "claude-3-5-sonnet-latest": "claude-sonnet-5-5",
    "claude-3-5-haiku-latest": "claude-haiku-5-5",
  },
  groq: {
    "deepseek-r1-distill-llama-70b": "openai/gpt-oss-120b",
  },
  openrouter: {
    "google/gemini-2.5-flash": "google/gemini-3.8-flash",
    "anthropic/claude-3.7-sonnet": "anthropic/claude-sonnet-5.5",
    "openai/gpt-4o-mini": "openai/gpt-6-luna",
  },
};

export function migrateLegacyChatModel(
  provider: string,
  model?: string | null
): string | null {
  const trimmed = typeof model === "string" ? model.trim() : "";
  if (!trimmed) return null;
  const normalizedProvider = provider.trim().toLowerCase();
  const cleaned =
    normalizedProvider === "gemini"
      ? trimmed.replace(/^models\//i, "").trim()
      : trimmed;
  if (!cleaned) return null;
  const mapped = LEGACY_CHAT_MODEL_MAP[normalizedProvider]?.[cleaned.toLowerCase()];
  return mapped ?? cleaned;
}

export function normalizeChatSettings(raw?: Partial<ChatSettings> | null): ChatSettings {
  const validProviders = new Set<string>(CHAT_PROVIDER_CATALOG.map((p) => p.id));
  const defaultProvider: ChatProviderId =
    raw?.defaultProvider && validProviders.has(raw.defaultProvider)
      ? (raw.defaultProvider as ChatProviderId)
      : "cli_agy";

  const rawPersonas = Array.isArray(raw?.personas) ? raw.personas : [];
  const mergedPersonas: ChatPersonaPreset[] = [];
  const seenIds = new Set<string>();

  for (const p of rawPersonas) {
    const id = String(p?.id ?? "").trim();
    const name = String(p?.name ?? "").trim();
    if (!id || !name || seenIds.has(id)) continue;
    seenIds.add(id);
    mergedPersonas.push({
      id,
      name,
      description: String(p?.description ?? "").trim(),
      systemPrompt: String(p?.systemPrompt ?? ""),
      builtIn: Boolean(p?.builtIn),
    });
  }
  for (const def of DEFAULT_CHAT_PERSONAS) {
    if (!seenIds.has(def.id)) {
      seenIds.add(def.id);
      mergedPersonas.push({ ...def });
    }
  }

  const activePersonaId =
    raw?.activePersonaId && mergedPersonas.some((p) => p.id === raw.activePersonaId)
      ? raw.activePersonaId
      : mergedPersonas[0]?.id ?? "general";

  const rawProviders: Record<string, ChatProviderConfig> = {};
  if (raw?.providers && typeof raw.providers === "object") {
    for (const [pid, cfg] of Object.entries(raw.providers)) {
      if (!cfg || typeof cfg !== "object") continue;
      rawProviders[pid] = {
        ...cfg,
        model: migrateLegacyChatModel(pid, cfg.model),
      };
    }
  }
  if (!rawProviders.ollama?.baseUrl) {
    rawProviders.ollama = {
      ...rawProviders.ollama,
      model: rawProviders.ollama?.model ?? "gemma4:12b",
      baseUrl: "http://127.0.0.1:11434/v1",
    };
  }

  const tempNum = Number(raw?.temperature);
  const temperature =
    Number.isFinite(tempNum) && tempNum >= 0 && tempNum <= 2 ? tempNum : 0.7;

  return {
    defaultProvider,
    defaultModel: migrateLegacyChatModel(defaultProvider, raw?.defaultModel),
    activePersonaId,
    systemPrompt: typeof raw?.systemPrompt === "string" ? raw.systemPrompt : "",
    personas: mergedPersonas,
    temperature,
    defaultTemporaryMode: Boolean(raw?.defaultTemporaryMode),
    enterToSend: raw?.enterToSend === undefined ? true : Boolean(raw.enterToSend),
    providers: rawProviders,
  };
}

export function resolveEffectiveSystemPrompt(
  settings: ChatSettings,
  personaId?: string
): string {
  const pid = personaId?.trim() || settings.activePersonaId;
  const persona =
    settings.personas.find((p) => p.id === pid) ?? settings.personas[0];
  const personaPrompt = persona?.systemPrompt?.trim() ?? "";
  const custom = settings.systemPrompt.trim();

  if (personaPrompt && custom) {
    return `${personaPrompt}\n\nAdditional user instructions:\n${custom}`;
  }
  return personaPrompt || custom;
}

export function deriveThreadTitle(firstPrompt: string, fallback = "New chat"): string {
  const collapsed = firstPrompt.replace(/\s+/g, " ").trim();
  if (!collapsed) return fallback;
  return collapsed.length > 48 ? `${collapsed.slice(0, 47).trimEnd()}…` : collapsed;
}

export function createChatThread(opts: {
  provider?: ChatProviderId;
  model?: string | null;
  effort?: string | null;
  personaId?: string;
  ephemeral?: boolean;
  title?: string;
}): ChatThread {
  const now = new Date().toISOString();
  const rand = Math.random().toString(36).slice(2, 8);
  return {
    id: `chat-${Date.now()}-${rand}`,
    title: opts.title?.trim() || (opts.ephemeral ? "Temporary chat" : "New chat"),
    createdAt: now,
    updatedAt: now,
    pinned: false,
    ephemeral: Boolean(opts.ephemeral),
    provider: opts.provider ?? "cli_agy",
    model: opts.model ?? null,
    effort: opts.effort ?? null,
    personaId: opts.personaId ?? "general",
    cliConversationId: null,
    cliProvider: null,
    messages: [],
  };
}

export function sortChatThreads(threads: ChatThread[]): ChatThread[] {
  return [...threads].sort((a, b) => {
    if (a.pinned !== b.pinned) return a.pinned ? -1 : 1;
    const ta = Date.parse(a.updatedAt || a.createdAt || "") || 0;
    const tb = Date.parse(b.updatedAt || b.createdAt || "") || 0;
    if (ta !== tb) return tb - ta;
    return b.id.localeCompare(a.id);
  });
}

export function buildAgentHandoffPrompt(thread: ChatThread): {
  prompt: string;
  images: ChatAttachment[];
} {
  const usable = thread.messages.filter(
    (m) => !m.error && (m.content.trim().length > 0 || m.attachments.length > 0)
  );
  const recent = usable.slice(-8);
  const lines = recent.map((m) => {
    const roleLabel = m.role === "assistant" ? "Assistant" : "User";
    const fileNames = (m.attachments ?? [])
      .filter((att) => att.kind && att.kind !== "image")
      .map((att) => att.name)
      .filter(Boolean);
    const hasImages = (m.attachments ?? []).some(
      (att) => (!att.kind || att.kind === "image") && Boolean(att.dataUrl)
    );
    const baseText = m.content.trim();
    const parts: string[] = [];
    if (baseText) parts.push(baseText);
    if (fileNames.length > 0) parts.push(`[Attached files: ${fileNames.join(", ")}]`);
    if (!baseText && hasImages) parts.push("(attached image)");
    return `${roleLabel}: ${parts.join("\n") || "(empty message)"}`;
  });

  const collectedImages: ChatAttachment[] = [];
  for (let i = usable.length - 1; i >= 0 && collectedImages.length < 4; i -= 1) {
    for (const att of usable[i].attachments) {
      const isImage =
        (!att.kind || att.kind === "image") &&
        Boolean(att.dataUrl) &&
        att.dataUrl.startsWith("data:image/");
      if (collectedImages.length < 4 && isImage) {
        collectedImages.unshift(att);
      }
    }
  }

  const prompt = [
    `<NOVA_HANDOFF_CONTEXT>`,
    `Source: NOVA Everyday Chat ("${thread.title}")`,
    lines.length > 0 ? lines.join("\n\n") : "No prior messages.",
    `</NOVA_HANDOFF_CONTEXT>`,
    `Continue from the chat context above in this workspace and help implement or investigate it.`,
  ].join("\n\n");

  return { prompt, images: collectedImages };
}

export function prepareThreadsForLocalCache(threads: ChatThread[]): ChatThread[] {
  return threads
    .filter((t) => !t.ephemeral)
    .slice(0, 40)
    .map((t) => ({
      ...t,
      messages: t.messages.map((m) => ({
        ...m,
        attachments: (m.attachments ?? []).map((att) => {
          const keepDataUrl = att.dataUrl && att.dataUrl.length <= 64_000 ? att.dataUrl : "";
          const keepText =
            att.textContent && att.textContent.length <= 8_000 ? att.textContent : undefined;
          return {
            id: att.id,
            name: att.name,
            dataUrl: keepDataUrl,
            ...(att.kind ? { kind: att.kind } : {}),
            ...(att.mimeType ? { mimeType: att.mimeType } : {}),
            ...(att.size !== undefined ? { size: att.size } : {}),
            ...(keepText ? { textContent: keepText } : {}),
          };
        }),
      })),
    }));
}

export function loadCachedChatThreads(): ChatThread[] {
  if (typeof window === "undefined") return [];
  try {
    const raw = localStorage.getItem(CHAT_THREADS_CACHE_KEY);
    if (!raw) return [];
    const parsed = JSON.parse(raw);
    if (!Array.isArray(parsed)) return [];
    return parsed
      .filter((t): t is ChatThread => Boolean(t && typeof t.id === "string" && !t.ephemeral))
      .map((t) => ({
        ...t,
        model: migrateLegacyChatModel(t.provider, t.model),
      }));
  } catch {
    return [];
  }
}

export function saveCachedChatThreads(threads: ChatThread[]): void {
  if (typeof window === "undefined") return;
  try {
    const compact = prepareThreadsForLocalCache(threads);
    localStorage.setItem(CHAT_THREADS_CACHE_KEY, JSON.stringify(compact));
  } catch {
    // ignore storage quota errors
  }
}
