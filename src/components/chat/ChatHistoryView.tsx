import React from "react";
import { MessageSquare, Pin, Plus, Search, Trash2, X } from "lucide-react";
import type { ChatThread } from "../../types";
import { getChatProviderDescriptor } from "../../lib/chatStore";
import { formatRelativeTime } from "../../lib/timeFormat";
import { HistorySubtabIcon } from "../NovaIcons";

export interface ChatHistoryViewProps {
  totalThreadsCount: number;
  sortedThreads: ChatThread[];
  historySearch: string;
  onHistorySearchChange: (q: string) => void;
  onCreateNewChat: () => void;
  onBackToThread: () => void;
  onSelectThread: (threadId: string) => void;
  onTogglePinThread: (threadId: string) => void;
  onDeleteThread: (threadId: string) => void;
}

export const ChatHistoryView: React.FC<ChatHistoryViewProps> = ({
  totalThreadsCount,
  sortedThreads,
  historySearch,
  onHistorySearchChange,
  onCreateNewChat,
  onBackToThread,
  onSelectThread,
  onTogglePinThread,
  onDeleteThread,
}) => (
  <div className="nova-inline-history-wrap" role="region" aria-label="Chat history">
    <div className="nova-inline-history-bar">
      <div className="nova-inline-history-bar-left">
        <HistorySubtabIcon active={false} size={13} />
        <span>Chat history</span>
        {totalThreadsCount > 0 && (
          <span className="history-popover-count">{totalThreadsCount}</span>
        )}
      </div>
      <div className="nova-inline-history-bar-right">
        <div className="history-search-box nova-inline-history-search">
          <Search size={12} />
          <input
            type="text"
            placeholder="Search saved chats…"
            value={historySearch}
            onChange={(e) => onHistorySearchChange(e.target.value)}
          />
          {historySearch && (
            <button
              type="button"
              className="history-search-clear"
              aria-label="Clear search"
              onClick={() => onHistorySearchChange("")}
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
          onClick={onCreateNewChat}
        >
          <Plus size={12} />
        </button>
        <button
          type="button"
          className="history-refresh-btn"
          title="Back to chat"
          aria-label="Back to chat"
          onClick={onBackToThread}
        >
          <X size={12} />
        </button>
      </div>
    </div>

    <div className="nova-inline-history-list">
      {sortedThreads.length === 0 ? (
        <div className="history-popover-empty">
          {totalThreadsCount === 0 ? "No saved chats yet" : "No matching chats"}
        </div>
      ) : (
        sortedThreads.map((th) => {
          const relTime = formatRelativeTime(th.updatedAt || th.createdAt, { style: "long" });
          return (
            <div
              key={th.id}
              className={`history-popover-item ${th.pinned ? "is-pinned" : ""}`}
            >
              <button
                type="button"
                className="history-popover-item-main"
                title={th.title}
                onClick={() => onSelectThread(th.id)}
              >
                {th.pinned ? (
                  <Pin size={12} fill="currentColor" className="history-item-icon is-pinned" />
                ) : (
                  <MessageSquare size={12} className="history-item-icon" />
                )}
                <span className="history-item-copy">
                  <span className="history-item-title">{th.title}</span>
                  <span className="history-item-meta">
                    {getChatProviderDescriptor(th.provider).shortLabel} · {th.messages.length} msg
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
                      onTogglePinThread(th.id);
                    }}
                  >
                    <Pin size={11} fill={th.pinned ? "currentColor" : "none"} />
                  </button>
                  <button
                    type="button"
                    className="history-row-action-btn is-danger"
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
);
