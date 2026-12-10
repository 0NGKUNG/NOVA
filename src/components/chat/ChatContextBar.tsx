import React from "react";
import { createPortal } from "react-dom";
import {
  ArrowUpRight,
  Check,
  ChevronDown,
  Plus,
  SlidersHorizontal,
  X,
} from "lucide-react";
import type { ChatSettings, ChatThread } from "../../types";
import { novaApi } from "../../lib/novaClient";
import { notifyIslandPopoverSelect } from "../../lib/islandHover";
import { buildAgentHandoffPrompt } from "../../lib/chatStore";
import { GhostToggleIcon, HistorySubtabIcon } from "../NovaIcons";
import type { AttachedImageItem } from "../AgentComposer";

export interface ChatContextBarProps {
  personas: ChatSettings["personas"];
  activePersona: ChatSettings["personas"][number] | undefined;
  activeThread: ChatThread;
  chatView: "thread" | "history";
  hasMessages: boolean;
  defaultTemporaryMode: boolean;
  personaMenuOpen: boolean;
  personaWrapRef: React.RefObject<HTMLDivElement | null>;
  personaMenuRef: React.RefObject<HTMLDivElement | null>;
  personaMenuPos: { top: number; left: number; maxHeight: number } | null;
  onTogglePersonaMenu: () => void;
  onSelectPersona: (personaId: string) => void;
  onSwitchChatView: (view: "thread" | "history") => void;
  onCreateThread: (opts?: { ephemeral?: boolean }) => void;
  onCloseActiveThread: () => void;
  onSaveEphemeralThread: () => void;
  onHandoffToAgent: (payload: { prompt: string; images: AttachedImageItem[] }) => void;
  onFocusInput: () => void;
}

export const ChatContextBar: React.FC<ChatContextBarProps> = ({
  personas,
  activePersona,
  activeThread,
  chatView,
  hasMessages,
  defaultTemporaryMode,
  personaMenuOpen,
  personaWrapRef,
  personaMenuRef,
  personaMenuPos,
  onTogglePersonaMenu,
  onSelectPersona,
  onSwitchChatView,
  onCreateThread,
  onCloseActiveThread,
  onSaveEphemeralThread,
  onHandoffToAgent,
  onFocusInput,
}) => (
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
            onClick={onTogglePersonaMenu}
          >
            <SlidersHorizontal size={12} />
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
              {personas.map((p) => {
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
                        onSelectPersona(p.id);
                      }}
                    >
                      <SlidersHorizontal size={12} />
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
            onSwitchChatView("thread");
            if (hasMessages) {
              onCreateThread({ ephemeral: defaultTemporaryMode });
            } else {
              onFocusInput();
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
                onSwitchChatView("thread");
                onFocusInput();
              }}
            >
              {activeThread.ephemeral && <GhostToggleIcon active={false} size={11} />}
              <span className="nova-chat-tab-title">{activeThread.title}</span>
            </button>
            <button
              type="button"
              className="nova-tab-close"
              aria-label="Close chat tab"
              title="Close chat tab"
              onClick={(e) => {
                e.stopPropagation();
                onCloseActiveThread();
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
          onSwitchChatView("thread");
          onCreateThread({ ephemeral: !activeThread.ephemeral });
        }}
      >
        <GhostToggleIcon active={activeThread.ephemeral} size={13} />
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
        onClick={() => onSwitchChatView(chatView === "history" ? "thread" : "history")}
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
);
