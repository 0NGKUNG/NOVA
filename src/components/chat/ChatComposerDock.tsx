import React from "react";
import { createPortal } from "react-dom";
import {
  Bot,
  Camera,
  Check,
  ChevronDown,
  Cpu,
  Paperclip,
  Plus,
  Square,
} from "lucide-react";
import type { AgentDescriptor, ChatProviderId, ChatThread } from "../../types";
import { novaApi } from "../../lib/novaClient";
import { notifyIslandPopoverSelect } from "../../lib/islandHover";
import { openNativeFilePicker } from "../../lib/nativeDialog";
import { CHAT_PROVIDER_CATALOG } from "../../lib/chatStore";
import type { AttachedFileItem } from "../../lib/fileAttachments";
import { AttachmentStrip } from "../AgentComposer";
import { ModelEffortPicker } from "../ModelEffortPicker";

export interface ChatComposerDockProps {
  activeThread: ChatThread;
  hasMessages: boolean;
  draft: string;
  attachments: AttachedFileItem[];
  enterToSend: boolean;
  isAnyStreaming: boolean;
  isStreamingThisThread: boolean;
  streamingRunId: string | null;
  sendError: string | null;
  activeProviderDesc: (typeof CHAT_PROVIDER_CATALOG)[number];
  activeProviderReady: boolean;
  isProviderReady: (id: ChatProviderId) => boolean;
  isCliProvider: boolean;
  cliDescriptor: AgentDescriptor | null;
  effectiveModelLabel: string;
  customModelDraft: string;
  attachMenuOpen: boolean;
  providerMenuOpen: boolean;
  modelMenuOpen: boolean;
  attachWrapRef: React.RefObject<HTMLDivElement | null>;
  attachMenuRef: React.RefObject<HTMLDivElement | null>;
  attachMenuPos: { top: number; left: number; maxHeight: number } | null;
  providerWrapRef: React.RefObject<HTMLDivElement | null>;
  providerMenuRef: React.RefObject<HTMLDivElement | null>;
  providerMenuPos: { top: number; left: number; maxHeight: number } | null;
  modelWrapRef: React.RefObject<HTMLDivElement | null>;
  modelMenuRef: React.RefObject<HTMLDivElement | null>;
  modelMenuPos: { top: number; left: number; maxHeight: number } | null;
  inputRef: React.RefObject<HTMLTextAreaElement | null>;
  fileInputRef: React.RefObject<HTMLInputElement | null>;
  onDraftChange: (v: string) => void;
  onPaste: (e: React.ClipboardEvent<HTMLTextAreaElement>) => void;
  onRemoveAttachment: (id: string) => void;
  onPickedFiles: (files: File[]) => void;
  onToggleAttachMenu: () => void;
  onCloseAttachMenu: () => void;
  onSnip: () => void;
  onToggleProviderMenu: () => void;
  onCloseProviderMenu: () => void;
  onSelectProvider: (id: ChatProviderId, modelOverride?: string | null) => void;
  onToggleModelMenu: () => void;
  onCloseModelMenu: () => void;
  onCustomModelDraftChange: (v: string) => void;
  onUpdateCliModel: (nextModel: string, nextEffort: string) => void;
  onCloseAllMenus: () => void;
  onSend: () => void;
}

export const ChatComposerDock: React.FC<ChatComposerDockProps> = ({
  activeThread,
  hasMessages,
  draft,
  attachments,
  enterToSend,
  isAnyStreaming,
  isStreamingThisThread,
  streamingRunId,
  sendError,
  activeProviderDesc,
  activeProviderReady,
  isProviderReady,
  isCliProvider,
  cliDescriptor,
  effectiveModelLabel,
  customModelDraft,
  attachMenuOpen,
  providerMenuOpen,
  modelMenuOpen,
  attachWrapRef,
  attachMenuRef,
  attachMenuPos,
  providerWrapRef,
  providerMenuRef,
  providerMenuPos,
  modelWrapRef,
  modelMenuRef,
  modelMenuPos,
  inputRef,
  fileInputRef,
  onDraftChange,
  onPaste,
  onRemoveAttachment,
  onPickedFiles,
  onToggleAttachMenu,
  onCloseAttachMenu,
  onSnip,
  onToggleProviderMenu,
  onCloseProviderMenu,
  onSelectProvider,
  onToggleModelMenu,
  onCloseModelMenu,
  onCustomModelDraftChange,
  onUpdateCliModel,
  onCloseAllMenus,
  onSend,
}) => (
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
        onRemove={onRemoveAttachment}
        onRemoveFile={onRemoveAttachment}
      />

      <input
        ref={fileInputRef}
        type="file"
        multiple
        hidden
        onChange={(e) => {
          const picked = e.target.files ? Array.from(e.target.files) : [];
          e.target.value = "";
          if (picked.length > 0) onPickedFiles(picked);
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
            onChange={(e) => onDraftChange(e.target.value)}
            onPaste={onPaste}
            onKeyDown={(e) => {
              if (e.key !== "Enter") return;
              if (enterToSend) {
                if (!e.shiftKey && !e.ctrlKey && !e.metaKey) {
                  e.preventDefault();
                  onSend();
                }
              } else if (e.ctrlKey || e.metaKey) {
                e.preventDefault();
                onSend();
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
                onClick={onToggleAttachMenu}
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
                        onCloseAttachMenu();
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
                      onClick={(e) => {
                        notifyIslandPopoverSelect(e);
                        onCloseAttachMenu();
                        onSnip();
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
                onClick={onToggleProviderMenu}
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
                            onSelectProvider(p.id);
                            onCloseProviderMenu();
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
                onOpen={onCloseAllMenus}
                onChange={onUpdateCliModel}
              />
            ) : (
              <div className="agent-provider-picker" ref={modelWrapRef}>
                <button
                  type="button"
                  className={`agent-provider-trigger nova-chat-model-trigger ${modelMenuOpen ? "is-open" : ""}`}
                  aria-haspopup="listbox"
                  aria-expanded={modelMenuOpen}
                  title="Select or enter a model ID"
                  onClick={onToggleModelMenu}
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
                                onSelectProvider(activeThread.provider, m);
                                onCloseModelMenu();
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
                            onSelectProvider(activeThread.provider, null);
                            onCloseModelMenu();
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
                          onChange={(e) => onCustomModelDraftChange(e.target.value)}
                          onKeyDown={(e) => {
                            if (e.key === "Enter") {
                              e.preventDefault();
                              onSelectProvider(
                                activeThread.provider,
                                customModelDraft.trim() || null
                              );
                              onCloseModelMenu();
                            }
                          }}
                        />
                        <button
                          type="button"
                          className="nova-btn nova-btn-ghost nova-btn-xs"
                          onClick={(e) => {
                            notifyIslandPopoverSelect(e);
                            onSelectProvider(
                              activeThread.provider,
                              customModelDraft.trim() || null
                            );
                            onCloseModelMenu();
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
                onClick={onSend}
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
              {isStreamingThisThread && streamingRunId && (
                <button
                  type="button"
                  className="nova-composer-stop"
                  aria-label="Stop generating"
                  title="Stop generating"
                  onClick={() => void novaApi.stopChatRun(streamingRunId)}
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
                onClick={() => onSelectProvider("cli_agy", null)}
              >
                Use Antigravity CLI
              </button>
            </>
          )}
        </div>
      )}
    </div>
  </div>
);
