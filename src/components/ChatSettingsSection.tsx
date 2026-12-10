import React, { useCallback, useEffect, useMemo, useState } from "react";
import {
  Check,
  Download,
  Plus,
  RefreshCw,
  Trash2,
} from "lucide-react";
import {
  ChatPersonaPreset,
  ChatProviderId,
  ChatSecretsStatus,
  ChatSettings,
  NovaSnapshot,
} from "../types";
import { novaApi } from "../lib/novaClient";
import {
  CHAT_PROVIDER_CATALOG,
  getChatProviderDescriptor,
  normalizeChatSettings,
  saveCachedChatThreads,
} from "../lib/chatStore";
import { getAgentDescriptor } from "../agents/registry";
import { NovaSelect } from "./NovaSelect";
import { NovaSwitch, SettingRow, StatusBanner } from "./NovaSwitch";

interface ChatSettingsSectionProps {
  snapshot: NovaSnapshot;
}

const TEMPERATURE_OPTIONS = [
  { value: "0.2", label: "0.2 · Precise" },
  { value: "0.5", label: "0.5 · Balanced" },
  { value: "0.7", label: "0.7 · Default" },
  { value: "1", label: "1.0 · Creative" },
];

export const ChatSettingsSection: React.FC<ChatSettingsSectionProps> = ({ snapshot }) => {
  const { settings } = snapshot;
  const chat = useMemo(() => normalizeChatSettings(settings.chat), [settings.chat]);

  const [secretsStatus, setSecretsStatus] = useState<ChatSecretsStatus | null>(null);
  const [keyDrafts, setKeyDrafts] = useState<Record<string, string>>({});
  const [busyProvider, setBusyProvider] = useState<string | null>(null);
  const [banner, setBanner] = useState<{ tone: "info" | "success" | "error"; text: string } | null>(
    null
  );

  const [defaultModelDraft, setDefaultModelDraft] = useState(chat.defaultModel ?? "");
  const [systemPromptDraft, setSystemPromptDraft] = useState(chat.systemPrompt);
  const [ollamaUrlDraft, setOllamaUrlDraft] = useState(
    chat.providers?.ollama?.baseUrl ?? "http://127.0.0.1:11434/v1"
  );
  const [ollamaModelDraft, setOllamaModelDraft] = useState(
    chat.providers?.ollama?.model ?? "gemma4:12b"
  );
  const [localModels, setLocalModels] = useState<string[]>([]);
  const [detectingLocal, setDetectingLocal] = useState(false);
  const [customModelOpen, setCustomModelOpen] = useState(false);
  const [customLocalModelOpen, setCustomLocalModelOpen] = useState(false);

  // Persona editing / creation state
  const [editingPersonaId, setEditingPersonaId] = useState<string | null>(null);
  const [editPersonaName, setEditPersonaName] = useState("");
  const [editPersonaDesc, setEditPersonaDesc] = useState("");
  const [editPersonaPrompt, setEditPersonaPrompt] = useState("");

  const [newPersonaOpen, setNewPersonaOpen] = useState(false);
  const [newPersonaName, setNewPersonaName] = useState("");
  const [newPersonaDesc, setNewPersonaDesc] = useState("");
  const [newPersonaPrompt, setNewPersonaPrompt] = useState("");

  // History state
  const [savedCount, setSavedCount] = useState<number>(0);
  const [confirmClearAll, setConfirmClearAll] = useState(false);

  useEffect(() => {
    setDefaultModelDraft(chat.defaultModel ?? "");
  }, [chat.defaultModel]);

  useEffect(() => {
    setSystemPromptDraft(chat.systemPrompt);
  }, [chat.systemPrompt]);

  useEffect(() => {
    setOllamaUrlDraft(chat.providers?.ollama?.baseUrl ?? "http://127.0.0.1:11434/v1");
    setOllamaModelDraft(chat.providers?.ollama?.model ?? "gemma4:12b");
  }, [chat.providers]);

  const refreshSecrets = useCallback(() => {
    void novaApi
      .getChatSecretsStatus()
      .then((res) => {
        if (res?.ok && res.status) setSecretsStatus(res.status);
      })
      .catch(() => {});
  }, []);

  const refreshHistoryCount = useCallback(() => {
    void novaApi
      .getChatThreads()
      .then((res) => {
        if (res?.ok && Array.isArray(res.threads)) {
          setSavedCount(res.threads.length);
        }
      })
      .catch(() => {});
  }, []);

  useEffect(() => {
    refreshSecrets();
    refreshHistoryCount();
  }, [refreshHistoryCount, refreshSecrets]);

  const saveChatConfig = useCallback(
    (updater: (prev: ChatSettings) => ChatSettings) => {
      const nextChat = updater(chat);
      void novaApi.saveSettings({
        ...settings,
        chat: nextChat,
      });
    },
    [chat, settings]
  );

  const defaultProviderDesc = getChatProviderDescriptor(chat.defaultProvider);

  const defaultModelOptions = useMemo(() => {
    if (chat.defaultProvider === "cli_agy" || chat.defaultProvider === "cli_codex") {
      const agentId = chat.defaultProvider === "cli_codex" ? "codex_cli" : "agy";
      const live = getAgentDescriptor(snapshot, agentId).models.map((m) => m.id);
      if (live.length > 0) return live;
    }
    return defaultProviderDesc.models;
  }, [chat.defaultProvider, snapshot, defaultProviderDesc.models]);

  const agyReady = Boolean(
    snapshot.agyCliAvailable ?? snapshot.agents?.find((a) => a.id === "agy")?.available
  );
  const codexReady = Boolean(
    snapshot.codexCliAvailable ?? snapshot.agents?.find((a) => a.id === "codex_cli")?.available
  );

  const handleSaveSecret = async (providerId: string) => {
    const val = (keyDrafts[providerId] ?? "").trim();
    if (!val) return;
    setBusyProvider(providerId);
    try {
      const res = await novaApi.setChatSecret(providerId, val);
      if (res.ok && res.status) {
        setSecretsStatus(res.status);
        setKeyDrafts((prev) => ({ ...prev, [providerId]: "" }));
        setBanner({
          tone: "success",
          text: `Saved API key for ${getChatProviderDescriptor(providerId).label}.`,
        });
      } else {
        setBanner({ tone: "error", text: res.error || "Failed to save API key." });
      }
    } catch (e) {
      setBanner({
        tone: "error",
        text: e instanceof Error ? e.message : "Failed to save API key.",
      });
    } finally {
      setBusyProvider(null);
    }
  };

  const handleClearSecret = async (providerId: string) => {
    setBusyProvider(providerId);
    try {
      const res = await novaApi.setChatSecret(providerId, "");
      if (res.ok && res.status) {
        setSecretsStatus(res.status);
        setBanner({
          tone: "info",
          text: `Removed saved key for ${getChatProviderDescriptor(providerId).label}.`,
        });
      }
    } finally {
      setBusyProvider(null);
    }
  };

  const handleTestProvider = async (
    providerId: string,
    opts?: { model?: string | null; baseUrl?: string | null }
  ) => {
    setBusyProvider(providerId);
    try {
      const res = await novaApi.testChatProvider({
        provider: providerId,
        model: opts?.model ?? chat.providers?.[providerId]?.model ?? null,
        baseUrl: opts?.baseUrl ?? chat.providers?.[providerId]?.baseUrl ?? null,
      });
      if (res.ok) {
        setBanner({
          tone: "success",
          text: `${res.message || "Connected"}${res.latencyMs !== undefined ? ` (${res.latencyMs}ms)` : ""}`,
        });
      } else {
        setBanner({ tone: "error", text: res.error || "Connection test failed." });
      }
    } catch (e) {
      setBanner({
        tone: "error",
        text: e instanceof Error ? e.message : "Connection test failed.",
      });
    } finally {
      setBusyProvider(null);
    }
  };

  const handleDetectLocalModels = async () => {
    setDetectingLocal(true);
    try {
      const cleanUrl = ollamaUrlDraft.trim() || "http://127.0.0.1:11434/v1";
      const res = await novaApi.listLocalChatModels(cleanUrl);
      if (res.ok && Array.isArray(res.models)) {
        setLocalModels(res.models);
        if (res.models.length > 0 && !res.models.includes(ollamaModelDraft)) {
          const picked = res.models[0];
          setOllamaModelDraft(picked);
          saveChatConfig((prev) => ({
            ...prev,
            providers: {
              ...prev.providers,
              ollama: { baseUrl: cleanUrl, model: picked },
            },
          }));
        }
        setBanner({
          tone: "success",
          text: `Detected ${res.models.length} local model${res.models.length === 1 ? "" : "s"}.`,
        });
      } else {
        setBanner({ tone: "error", text: res.error || "No local models found." });
      }
    } catch (e) {
      setBanner({
        tone: "error",
        text: e instanceof Error ? e.message : "Failed to query local endpoint.",
      });
    } finally {
      setDetectingLocal(false);
    }
  };

  const handleExportHistory = async () => {
    try {
      const res = await novaApi.getChatThreads();
      const threads = res?.threads ?? [];
      const blob = new Blob([JSON.stringify(threads, null, 2)], {
        type: "application/json",
      });
      const url = URL.createObjectURL(blob);
      const a = document.createElement("a");
      a.href = url;
      a.download = `nova-chat-history-${new Date().toISOString().slice(0, 10)}.json`;
      a.click();
      URL.revokeObjectURL(url);
      setBanner({ tone: "success", text: `Exported ${threads.length} chat thread(s).` });
    } catch {
      setBanner({ tone: "error", text: "Failed to export chat history." });
    }
  };

  const handleClearHistory = async () => {
    try {
      await novaApi.saveChatThreads([]);
      saveCachedChatThreads([]);
      setSavedCount(0);
      setConfirmClearAll(false);
      setBanner({ tone: "info", text: "Cleared all saved chat threads." });
    } catch {
      setBanner({ tone: "error", text: "Failed to clear chat history." });
    }
  };

  const beginEditPersona = (p: ChatPersonaPreset) => {
    setEditingPersonaId(p.id);
    setEditPersonaName(p.name);
    setEditPersonaDesc(p.description);
    setEditPersonaPrompt(p.systemPrompt);
  };

  const saveEditedPersona = () => {
    if (!editingPersonaId || !editPersonaName.trim()) return;
    saveChatConfig((prev) => ({
      ...prev,
      personas: prev.personas.map((p) =>
        p.id === editingPersonaId
          ? {
              ...p,
              name: editPersonaName.trim(),
              description: editPersonaDesc.trim(),
              systemPrompt: editPersonaPrompt.trim(),
            }
          : p
      ),
    }));
    setEditingPersonaId(null);
    setBanner({ tone: "success", text: "Updated persona preset." });
  };

  const handleCreatePersona = () => {
    const cleanName = newPersonaName.trim();
    if (!cleanName) return;
    const id = `custom-${Date.now()}-${Math.random().toString(36).slice(2, 6)}`;
    const nextPersona: ChatPersonaPreset = {
      id,
      name: cleanName,
      description: newPersonaDesc.trim(),
      systemPrompt: newPersonaPrompt.trim(),
      builtIn: false,
    };
    saveChatConfig((prev) => ({
      ...prev,
      activePersonaId: id,
      personas: [...prev.personas, nextPersona],
    }));
    setNewPersonaOpen(false);
    setNewPersonaName("");
    setNewPersonaDesc("");
    setNewPersonaPrompt("");
    setBanner({ tone: "success", text: `Added persona "${cleanName}".` });
  };

  return (
    <div className="hub-section">
      <header className="hub-page-header">
        <h2>Chat</h2>
      </header>

      {banner && (
        <StatusBanner
          tone={banner.tone}
          message={banner.text}
          onDismiss={() => setBanner(null)}
        />
      )}

      {/* CARD 1: DEFAULT BEHAVIOR */}
      <section className="hub-card settings-group-card general-v5-card">
        <div className="general-v5-card-head">
          <h3>Default Behavior</h3>
        </div>
        <div className="settings-rows agent-rail-settings-rows">
          <SettingRow
            title="Default provider"
            description="Backend used for new chat threads."
          >
            <NovaSelect
              className="settings-compact-select"
              ariaLabel="Default chat provider"
              value={chat.defaultProvider}
              options={CHAT_PROVIDER_CATALOG.map((p) => ({
                value: p.id,
                label: p.label,
              }))}
              onChange={(next) => {
                const pid = next as ChatProviderId;
                const desc = getChatProviderDescriptor(pid);
                const fallbackModel =
                  chat.providers?.[pid]?.model || desc.defaultModel || null;
                setCustomModelOpen(false);
                saveChatConfig((prev) => ({
                  ...prev,
                  defaultProvider: pid,
                  defaultModel: fallbackModel,
                }));
              }}
            />
          </SettingRow>

          <SettingRow
            title="Default model"
            description="Model selected for new threads."
          >
            <div className="chat-settings-inline-field">
              {defaultModelOptions.length > 0 && (
                <NovaSelect
                  className="settings-compact-select"
                  ariaLabel="Preset chat model"
                  value={
                    !customModelOpen && defaultModelOptions.includes(defaultModelDraft)
                      ? defaultModelDraft
                      : "__custom__"
                  }
                  options={[
                    ...defaultModelOptions.map((m) => ({ value: m, label: m })),
                    { value: "__custom__", label: "Custom…" },
                  ]}
                  onChange={(val) => {
                    if (val === "__custom__") {
                      setCustomModelOpen(true);
                    } else {
                      setCustomModelOpen(false);
                      setDefaultModelDraft(val);
                      saveChatConfig((prev) => ({ ...prev, defaultModel: val }));
                    }
                  }}
                />
              )}
              {(defaultModelOptions.length === 0 ||
                customModelOpen ||
                (Boolean(defaultModelDraft) &&
                  !defaultModelOptions.includes(defaultModelDraft))) && (
                <input
                  type="text"
                  className="nova-input chat-settings-model-input"
                  placeholder={defaultProviderDesc.defaultModel || "CLI default"}
                  value={defaultModelDraft}
                  onChange={(e) => setDefaultModelDraft(e.target.value)}
                  onBlur={() => {
                    const trimmed = defaultModelDraft.trim() || null;
                    if (trimmed !== (chat.defaultModel ?? null)) {
                      saveChatConfig((prev) => ({ ...prev, defaultModel: trimmed }));
                    }
                  }}
                />
              )}
            </div>
          </SettingRow>

          <SettingRow
            title="Temperature"
            description="Sampling creativity where supported by the model."
          >
            <NovaSelect
              className="settings-compact-select"
              ariaLabel="Chat temperature"
              value={String(chat.temperature)}
              options={TEMPERATURE_OPTIONS}
              onChange={(val) =>
                saveChatConfig((prev) => ({ ...prev, temperature: Number(val) || 0.7 }))
              }
            />
          </SettingRow>

          <SettingRow
            title="Start new chats in Temporary mode"
            description="Keep new chats in memory without saving history."
          >
            <NovaSwitch
              ariaLabel="Start new chats in Temporary mode"
              checked={chat.defaultTemporaryMode}
              onChange={(checked) =>
                saveChatConfig((prev) => ({ ...prev, defaultTemporaryMode: checked }))
              }
            />
          </SettingRow>

          <SettingRow
            title="Press Enter to send"
            description="Send on Enter; when off, use Ctrl+Enter."
          >
            <NovaSwitch
              ariaLabel="Press Enter to send"
              checked={chat.enterToSend}
              onChange={(checked) =>
                saveChatConfig((prev) => ({ ...prev, enterToSend: checked }))
              }
            />
          </SettingRow>
        </div>
      </section>

      {/* CARD 2: PROVIDERS & API KEYS */}
      <section className="hub-card settings-group-card general-v5-card">
        <div className="general-v5-card-head">
          <h3>Providers &amp; API Keys</h3>
          <p className="agent-rail-panel-desc">
            Keys stay in NOVA&apos;s local secrets file and never enter UI snapshots.
          </p>
        </div>

        <div className="settings-rows agent-rail-settings-rows">
          <div className="chat-settings-cli-strip">
            <div className="chat-settings-cli-pill">
              <span
                className={`agent-tab-status-dot ${agyReady ? "is-ok" : "is-off"}`}
                aria-hidden="true"
              />
              <span>Antigravity CLI · {agyReady ? "Ready" : "Not found"}</span>
            </div>
            <div className="chat-settings-cli-pill">
              <span
                className={`agent-tab-status-dot ${codexReady ? "is-ok" : "is-off"}`}
                aria-hidden="true"
              />
              <span>Codex CLI · {codexReady ? "Ready" : "Not found"}</span>
            </div>
          </div>

          {CHAT_PROVIDER_CATALOG.filter((p) => p.group === "cloud").map((p) => {
            const isConfigured = Boolean(secretsStatus?.configured?.[p.id]);
            const maskedKey = secretsStatus?.masked?.[p.id];
            const draftVal = keyDrafts[p.id] ?? "";
            const isBusy = busyProvider === p.id;

            return (
              <div key={p.id} className="chat-settings-provider-row">
                <div className="chat-settings-provider-info">
                  <div className="chat-settings-provider-title">
                    <span>{p.label}</span>
                    <span
                      className={`chat-settings-status-pill ${isConfigured ? "is-on" : ""}`}
                    >
                      {isConfigured ? maskedKey || "Saved" : "Not configured"}
                    </span>
                  </div>
                  <div className="setting-row-desc">{p.hint}</div>
                </div>

                <div className="chat-settings-provider-controls">
                  <input
                    type="password"
                    className="nova-input chat-settings-key-input"
                    placeholder={isConfigured ? "Replace API key…" : p.placeholderKey || "API key…"}
                    value={draftVal}
                    onChange={(e) =>
                      setKeyDrafts((prev) => ({ ...prev, [p.id]: e.target.value }))
                    }
                    onKeyDown={(e) => {
                      if (e.key === "Enter" && draftVal.trim()) {
                        void handleSaveSecret(p.id);
                      }
                    }}
                  />
                  <button
                    type="button"
                    className="nova-btn nova-btn-primary nova-btn-xs"
                    disabled={!draftVal.trim() || isBusy}
                    onClick={() => void handleSaveSecret(p.id)}
                  >
                    Save
                  </button>
                  {isConfigured && (
                    <button
                      type="button"
                      className="nova-btn nova-btn-ghost nova-btn-xs"
                      disabled={isBusy}
                      onClick={() => void handleClearSecret(p.id)}
                    >
                      Clear
                    </button>
                  )}
                  <button
                    type="button"
                    className="nova-btn nova-btn-ghost nova-btn-xs"
                    disabled={!isConfigured || isBusy}
                    onClick={() => void handleTestProvider(p.id)}
                  >
                    Test
                  </button>
                </div>
              </div>
            );
          })}

          {/* LOCAL LLM / OLLAMA */}
          <div className="chat-settings-provider-row is-local">
            <div className="chat-settings-provider-info">
              <div className="chat-settings-provider-title">
                <span>Ollama / LM Studio / Local OpenAI-Compatible</span>
              </div>
              <div className="setting-row-desc">
                Local OpenAI-compatible <code>/v1</code> endpoint.
              </div>
            </div>

            <div className="chat-settings-local-grid">
              <div className="chat-settings-local-row">
                <label className="chat-settings-mini-label">Base URL</label>
                <input
                  type="text"
                  className="nova-input"
                  value={ollamaUrlDraft}
                  placeholder="http://127.0.0.1:11434/v1"
                  onChange={(e) => setOllamaUrlDraft(e.target.value)}
                  onBlur={() => {
                    const clean = ollamaUrlDraft.trim() || "http://127.0.0.1:11434/v1";
                    saveChatConfig((prev) => ({
                      ...prev,
                      providers: {
                        ...prev.providers,
                        ollama: {
                          ...prev.providers?.ollama,
                          baseUrl: clean,
                          model: ollamaModelDraft.trim() || "gemma4:12b",
                        },
                      },
                    }));
                  }}
                />
                <button
                  type="button"
                  className="nova-btn nova-btn-ghost nova-btn-xs"
                  disabled={detectingLocal}
                  onClick={() => void handleDetectLocalModels()}
                >
                  <RefreshCw size={12} className={detectingLocal ? "spinning" : undefined} />
                  <span>{detectingLocal ? "Scanning…" : "Detect Models"}</span>
                </button>
                <button
                  type="button"
                  className="nova-btn nova-btn-ghost nova-btn-xs"
                  disabled={busyProvider === "ollama"}
                  onClick={() =>
                    void handleTestProvider("ollama", {
                      baseUrl: ollamaUrlDraft.trim(),
                      model: ollamaModelDraft.trim(),
                    })
                  }
                >
                  Test
                </button>
              </div>

              <div className="chat-settings-local-row">
                <label className="chat-settings-mini-label">Model</label>
                {localModels.length > 0 && (
                  <NovaSelect
                    className="settings-compact-select"
                    ariaLabel="Detected local model"
                    value={
                      !customLocalModelOpen && localModels.includes(ollamaModelDraft)
                        ? ollamaModelDraft
                        : "__custom__"
                    }
                    options={[
                      ...localModels.map((m) => ({ value: m, label: m })),
                      { value: "__custom__", label: "Custom…" },
                    ]}
                    onChange={(val) => {
                      if (val === "__custom__") {
                        setCustomLocalModelOpen(true);
                      } else {
                        setCustomLocalModelOpen(false);
                        setOllamaModelDraft(val);
                        saveChatConfig((prev) => ({
                          ...prev,
                          providers: {
                            ...prev.providers,
                            ollama: {
                              baseUrl: ollamaUrlDraft.trim() || "http://127.0.0.1:11434/v1",
                              model: val,
                            },
                          },
                        }));
                      }
                    }}
                  />
                )}
                {(localModels.length === 0 ||
                  customLocalModelOpen ||
                  !localModels.includes(ollamaModelDraft)) && (
                  <input
                    type="text"
                    className="nova-input"
                    value={ollamaModelDraft}
                    placeholder="gemma4:12b"
                    onChange={(e) => setOllamaModelDraft(e.target.value)}
                    onBlur={() =>
                      saveChatConfig((prev) => ({
                        ...prev,
                        providers: {
                          ...prev.providers,
                          ollama: {
                            baseUrl: ollamaUrlDraft.trim() || "http://127.0.0.1:11434/v1",
                            model: ollamaModelDraft.trim() || "gemma4:12b",
                          },
                        },
                      }))
                    }
                  />
                )}
              </div>
            </div>
          </div>
        </div>
      </section>

      {/* CARD 3: SYSTEM PROMPT & PERSONAS */}
      <section className="hub-card settings-group-card general-v5-card">
        <div className="general-v5-card-head">
          <h3>System Prompt &amp; Personas</h3>
        </div>

        <div className="settings-rows agent-rail-settings-rows">
          <div className="chat-settings-prompt-block">
            <div className="chat-settings-prompt-head">
              <div>
                <div className="setting-row-title">Global Custom Instructions</div>
                <div className="setting-row-desc">
                  Appended to every persona across all chats.
                </div>
              </div>
              <button
                type="button"
                className="nova-btn nova-btn-primary nova-btn-xs"
                disabled={systemPromptDraft === chat.systemPrompt}
                onClick={() => {
                  saveChatConfig((prev) => ({ ...prev, systemPrompt: systemPromptDraft }));
                  setBanner({ tone: "success", text: "Saved global custom instructions." });
                }}
              >
                <Check size={12} /> Save
              </button>
            </div>
            <textarea
              className="nova-input chat-settings-textarea"
              rows={3}
              placeholder="e.g. Keep answers concise, prefer TypeScript, and match my prompt language."
              value={systemPromptDraft}
              onChange={(e) => setSystemPromptDraft(e.target.value)}
            />
          </div>

          <SettingRow
            title="Default persona"
            description="Selected automatically for new chats."
          >
            <NovaSelect
              className="settings-compact-select"
              ariaLabel="Default chat persona"
              value={chat.activePersonaId}
              options={chat.personas.map((p) => ({ value: p.id, label: p.name }))}
              onChange={(val) =>
                saveChatConfig((prev) => ({ ...prev, activePersonaId: val }))
              }
            />
          </SettingRow>

          <div className="chat-settings-personas-wrap">
            <div className="chat-settings-personas-head">
              <div className="setting-row-title">Persona Presets</div>
              <button
                type="button"
                className="nova-btn nova-btn-ghost nova-btn-xs"
                onClick={() => setNewPersonaOpen((v) => !v)}
              >
                <Plus size={12} /> Add Persona
              </button>
            </div>

            {newPersonaOpen && (
              <div className="chat-settings-persona-editor">
                <input
                  type="text"
                  className="nova-input"
                  placeholder="Persona name (e.g. Exam Prep, SQL Coach)"
                  value={newPersonaName}
                  onChange={(e) => setNewPersonaName(e.target.value)}
                />
                <input
                  type="text"
                  className="nova-input"
                  placeholder="Short description"
                  value={newPersonaDesc}
                  onChange={(e) => setNewPersonaDesc(e.target.value)}
                />
                <textarea
                  className="nova-input chat-settings-textarea"
                  rows={3}
                  placeholder="System prompt for this persona..."
                  value={newPersonaPrompt}
                  onChange={(e) => setNewPersonaPrompt(e.target.value)}
                />
                <div className="nova-btn-group">
                  <button
                    type="button"
                    className="nova-btn nova-btn-primary nova-btn-xs"
                    disabled={!newPersonaName.trim()}
                    onClick={handleCreatePersona}
                  >
                    Create
                  </button>
                  <button
                    type="button"
                    className="nova-btn nova-btn-ghost nova-btn-xs"
                    onClick={() => setNewPersonaOpen(false)}
                  >
                    Cancel
                  </button>
                </div>
              </div>
            )}

            <div className="chat-settings-persona-list">
              {chat.personas.map((p) => {
                const isEditing = editingPersonaId === p.id;
                return (
                  <div
                    key={p.id}
                    className={isEditing ? "chat-settings-persona-editor" : "settings-list-row"}
                  >
                    {isEditing ? (
                      <>
                        <input
                          type="text"
                          className="nova-input"
                          value={editPersonaName}
                          onChange={(e) => setEditPersonaName(e.target.value)}
                        />
                        <input
                          type="text"
                          className="nova-input"
                          value={editPersonaDesc}
                          placeholder="Short description"
                          onChange={(e) => setEditPersonaDesc(e.target.value)}
                        />
                        <textarea
                          className="nova-input chat-settings-textarea"
                          rows={3}
                          value={editPersonaPrompt}
                          onChange={(e) => setEditPersonaPrompt(e.target.value)}
                        />
                        <div className="nova-btn-group">
                          <button
                            type="button"
                            className="nova-btn nova-btn-primary nova-btn-xs"
                            onClick={saveEditedPersona}
                          >
                            Save
                          </button>
                          <button
                            type="button"
                            className="nova-btn nova-btn-ghost nova-btn-xs"
                            onClick={() => setEditingPersonaId(null)}
                          >
                            Cancel
                          </button>
                        </div>
                      </>
                    ) : (
                      <>
                        <div className="chat-settings-persona-copy">
                          <div className="chat-settings-persona-title">
                            <span>{p.name}</span>
                            {p.builtIn && <span className="chat-settings-builtin-tag">Built-in</span>}
                          </div>
                          {p.description && (
                            <div className="setting-row-desc">{p.description}</div>
                          )}
                        </div>
                        <div className="nova-btn-group">
                          <button
                            type="button"
                            className="nova-btn nova-btn-ghost nova-btn-xs"
                            onClick={() => beginEditPersona(p)}
                          >
                            Edit
                          </button>
                          {!p.builtIn && (
                            <button
                              type="button"
                              className="nova-btn nova-btn-ghost nova-btn-xs"
                              aria-label={`Delete persona ${p.name}`}
                              onClick={() =>
                                saveChatConfig((prev) => ({
                                  ...prev,
                                  activePersonaId:
                                    prev.activePersonaId === p.id
                                      ? "general"
                                      : prev.activePersonaId,
                                  personas: prev.personas.filter((item) => item.id !== p.id),
                                }))
                              }
                            >
                              <Trash2 size={12} />
                            </button>
                          )}
                        </div>
                      </>
                    )}
                  </div>
                );
              })}
            </div>
          </div>
        </div>
      </section>

      {/* CARD 4: CHAT HISTORY */}
      <section className="hub-card settings-group-card general-v5-card">
        <div className="general-v5-card-head">
          <h3>Chat History</h3>
        </div>

        <div className="settings-rows agent-rail-settings-rows">
          <SettingRow
            title="Saved chat threads"
            description={`${savedCount} persistent thread${savedCount === 1 ? "" : "s"} stored locally.`}
          >
            <div className="nova-btn-group">
              <button
                type="button"
                className="nova-btn nova-btn-ghost nova-btn-xs"
                onClick={() => void handleExportHistory()}
              >
                <Download size={12} /> Export JSON
              </button>
              {confirmClearAll ? (
                <>
                  <button
                    type="button"
                    className="nova-btn nova-btn-deny nova-btn-xs"
                    onClick={() => void handleClearHistory()}
                  >
                    Confirm Clear
                  </button>
                  <button
                    type="button"
                    className="nova-btn nova-btn-ghost nova-btn-xs"
                    onClick={() => setConfirmClearAll(false)}
                  >
                    Cancel
                  </button>
                </>
              ) : (
                <button
                  type="button"
                  className="nova-btn nova-btn-ghost nova-btn-xs"
                  disabled={savedCount === 0}
                  onClick={() => setConfirmClearAll(true)}
                >
                  <Trash2 size={12} /> Clear All
                </button>
              )}
            </div>
          </SettingRow>
        </div>
      </section>
    </div>
  );
};
