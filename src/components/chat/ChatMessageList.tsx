import React from "react";
import {
  Check,
  ChevronDown,
  ChevronRight,
  Copy,
  FileCode2,
  FileText,
  RefreshCw,
} from "lucide-react";
import type { ChatMessage, ChatThread } from "../../types";
import { getChatProviderDescriptor } from "../../lib/chatStore";
import { formatFileSize } from "../../lib/fileAttachments";
import { IdeMarkdown } from "../IdeMarkdown";

export interface ChatMessageListProps {
  activeThread: ChatThread;
  streamingRun: { runId: string; threadId: string; messageId: string } | null;
  isAnyStreaming: boolean;
  expandedReasoning: Record<string, boolean>;
  copiedMsgId: string | null;
  transcriptContainerRef: React.RefObject<HTMLDivElement | null>;
  transcriptEndRef: React.RefObject<HTMLDivElement | null>;
  onToggleReasoning: (msgId: string) => void;
  onCopyMessage: (msg: ChatMessage) => void;
  onRegenerate: (assistantIndex: number) => void;
}

export const ChatMessageList: React.FC<ChatMessageListProps> = ({
  activeThread,
  streamingRun,
  isAnyStreaming,
  expandedReasoning,
  copiedMsgId,
  transcriptContainerRef,
  transcriptEndRef,
  onToggleReasoning,
  onCopyMessage,
  onRegenerate,
}) => (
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
                onClick={() => onToggleReasoning(msg.id)}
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
                onClick={() => onRegenerate(idx)}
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
                  onClick={() => onCopyMessage(msg)}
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
                onClick={() => onRegenerate(idx)}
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
);
