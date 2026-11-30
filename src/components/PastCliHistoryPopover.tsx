import React, { useCallback, useEffect, useMemo, useRef, useState } from "react";
import { createPortal } from "react-dom";
import { History, MessageSquare, RefreshCw, Search } from "lucide-react";
import { AgentSession, PastCliSession } from "../types";
import { novaApi } from "../lib/novaClient";
import { notifyIslandPopoverSelect } from "../lib/islandHover";
import { useIslandPopover } from "./IslandPopover";

interface PastCliHistoryPopoverProps {
  workspacePath: string;
  label?: string;
  onSelectSession: (session: AgentSession) => void;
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

export const PastCliHistoryPopover: React.FC<PastCliHistoryPopoverProps> = ({
  workspacePath,
  label,
  onSelectSession,
}) => {
  const [open, setOpen] = useState(false);
  const [loading, setLoading] = useState(false);
  const [openingId, setOpeningId] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [items, setItems] = useState<PastCliSession[]>([]);
  const [query, setQuery] = useState("");

  const wrapRef = useRef<HTMLDivElement | null>(null);
  const menuRef = useRef<HTMLDivElement | null>(null);

  const loadHistory = useCallback(async () => {
    if (!workspacePath) return;
    setLoading(true);
    setError(null);
    try {
      const res = await novaApi.listPastCliSessions("agy", workspacePath);
      if (res.ok) {
        setItems(res.sessions ?? []);
      } else {
        setError(res.error || "Could not load past AGY CLI chats.");
      }
    } catch (err) {
      setError(err instanceof Error ? err.message : "Could not load past AGY CLI chats.");
    } finally {
      setLoading(false);
    }
  }, [workspacePath]);

  useEffect(() => {
    if (open) {
      setQuery("");
      void loadHistory();
    }
  }, [open, loadHistory]);

  const filtered = useMemo(() => {
    const q = query.trim().toLowerCase();
    if (!q) return items;
    return items.filter(
      (s) =>
        s.title.toLowerCase().includes(q) || s.sessionId.toLowerCase().includes(q)
    );
  }, [items, query]);

  const position = useIslandPopover({
    open,
    onClose: () => setOpen(false),
    containerRef: wrapRef,
    menuRef,
    measureWidth: () => menuRef.current?.offsetWidth || 320,
    measureHeight: () => Math.min(340, menuRef.current?.scrollHeight ?? 240),
    minHeight: 140,
    gap: 7,
    margin: 8,
    deps: [filtered.length, loading, error],
  });

  const handleOpenItem = async (
    event: React.MouseEvent<HTMLButtonElement>,
    item: PastCliSession
  ) => {
    notifyIslandPopoverSelect(event);
    if (openingId) return;
    setOpeningId(item.sessionId);
    setError(null);
    try {
      const res = await novaApi.openPastCliSession(
        item.sessionId,
        item.cwd || workspacePath,
        item.title
      );
      if (res.ok && res.session) {
        setOpen(false);
        onSelectSession(res.session);
      } else {
        setError(res.error || "Failed to resume chat.");
      }
    } catch (err) {
      setError(err instanceof Error ? err.message : "Failed to resume chat.");
    } finally {
      setOpeningId(null);
    }
  };

  return (
    <div className="history-popover-wrap" ref={wrapRef}>
      <button
        type="button"
        className={
          label
            ? "nova-btn nova-btn-ghost nova-btn-xs"
            : `nova-chat-add nova-chat-add-icon ${open ? "is-open" : ""}`
        }
        aria-label={label ?? "Resume past AGY CLI chat"}
        aria-haspopup="dialog"
        aria-expanded={open}
        title="Resume past AGY CLI chat"
        onClick={() => setOpen((v) => !v)}
      >
        <History size={label ? 12 : 13} />
        {label && <span>{label}</span>}
      </button>

      {open &&
        createPortal(
          <div
            ref={menuRef}
            className="history-popover-menu is-portaled"
            data-nova-island-hover-region={position ? "true" : undefined}
            style={{
              top: `${position?.top ?? -10000}px`,
              left: `${position?.left ?? 8}px`,
              maxHeight: position ? `${position.maxHeight}px` : undefined,
              visibility: position ? "visible" : "hidden",
            }}
            role="dialog"
            aria-label="Past AGY CLI chats"
          >
            <div className="history-popover-head">
              <div className="history-popover-title">
                <History size={12} />
                <span>Past AGY CLI chats</span>
              </div>
              <button
                type="button"
                className="history-refresh-btn"
                title="Refresh history"
                disabled={loading}
                onClick={() => void loadHistory()}
              >
                <RefreshCw size={11} className={loading ? "spinning" : undefined} />
              </button>
            </div>

            <div className="history-search-box">
              <Search size={11} />
              <input
                type="text"
                placeholder="Filter chats…"
                value={query}
                onChange={(e) => setQuery(e.target.value)}
                autoFocus
              />
            </div>

            {error && <div className="history-popover-empty is-error">{error}</div>}
            {!error && loading && items.length === 0 && (
              <div className="history-popover-empty">Loading saved AGY CLI chats…</div>
            )}
            {!error && !loading && filtered.length === 0 && (
              <div className="history-popover-empty">
                {items.length === 0
                  ? "No saved AGY CLI chats found for this workspace."
                  : "No chats match your filter."}
              </div>
            )}

            {filtered.length > 0 && (
              <div className="history-popover-list">
                {filtered.map((item) => {
                  const isBusy = openingId === item.sessionId;
                  return (
                    <button
                      key={item.sessionId}
                      type="button"
                      className="history-popover-item"
                      disabled={Boolean(openingId)}
                      title={item.title}
                      onClick={(e) => void handleOpenItem(e, item)}
                    >
                      <MessageSquare size={12} className="history-item-icon" />
                      <span className="history-item-copy">
                        <span className="history-item-title">{item.title}</span>
                        <span className="history-item-meta">
                          {formatRelativeIso(item.updatedAt)}
                          {item.alreadyOpen ? " · Open" : ""}
                          {isBusy ? " · Resuming…" : ""}
                        </span>
                      </span>
                    </button>
                  );
                })}
              </div>
            )}
          </div>,
          document.body
        )}
    </div>
  );
};
