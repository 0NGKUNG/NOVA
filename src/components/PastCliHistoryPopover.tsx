import React, { useCallback, useEffect, useMemo, useRef, useState } from "react";
import { createPortal } from "react-dom";
import {
  Archive,
  Check,
  ChevronDown,
  Folder,
  MessageSquare,
  Pencil,
  Pin,
  RefreshCw,
  Search,
  Trash2,
  X,
} from "lucide-react";
import { HistorySubtabIcon } from "./NovaIcons";
import { AgentProvider, AgentSession, PastCliSession } from "../types";
import { novaApi } from "../lib/novaClient";
import { notifyIslandPopoverSelect } from "../lib/islandHover";
import {
  buildHistoryProjectChips,
  filterAndSliceHistorySessions,
  getHistoryProjectName,
  HISTORY_CHATS_BROWSE_CAP,
  HISTORY_CHATS_PAGE_SIZE,
  normalizeHistoryProjectKey,
} from "../lib/historyFilter";
import {
  isSessionHiddenByDeletedProject,
  normalizeProjectPathKey,
  readDeletedProjectCutoffs,
  readHiddenHistorySessionIds,
  workspaceLabelFromPath,
} from "../lib/projectHistory";
import { useIslandPopover } from "./IslandPopover";

const HISTORY_PROJECT_STORAGE_KEY = "nova_history_project_filter";
const LEGACY_HISTORY_SCOPE_STORAGE_KEY = "nova_history_scope";

interface PastCliHistoryPopoverProps {
  workspacePath: string;
  provider?: AgentProvider;
  label?: string;
  align?: "left" | "right";
  onSelectSession: (session: AgentSession) => void;
}

export interface PastCliHistoryPanelProps {
  workspacePath: string;
  openProjectPaths?: string[];
  provider?: AgentProvider;
  onSelectSession: (session: AgentSession) => void;
  onClose: () => void;
}

function getProviderHistoryLabel(provider: AgentProvider): string {
  if (provider === "claude_cli") return "Claude CLI";
  if (provider === "codex_cli") return "Codex CLI";
  return "AGY CLI";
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

function readStoredProjectFilter(activeWorkspacePath: string): string {
  try {
    const raw = localStorage.getItem(HISTORY_PROJECT_STORAGE_KEY);
    if (raw) return raw;
    const legacy = localStorage.getItem(LEGACY_HISTORY_SCOPE_STORAGE_KEY);
    if (legacy === "workspace" && activeWorkspacePath) {
      return normalizeHistoryProjectKey(activeWorkspacePath) || "all";
    }
  } catch {}
  return "all";
}

function sortHistoryItems(sessions: PastCliSession[]): PastCliSession[] {
  return [...sessions].sort((a, b) => {
    const pinDiff = Number(Boolean(b.pinned)) - Number(Boolean(a.pinned));
    if (pinDiff !== 0) return pinDiff;
    if (a.pinned && b.pinned) {
      const pinnedCmp = (b.pinnedAt || "").localeCompare(a.pinnedAt || "");
      if (pinnedCmp !== 0) return pinnedCmp;
    }
    const updCmp = (b.updatedAt || "").localeCompare(a.updatedAt || "");
    if (updCmp !== 0) return updCmp;
    return a.sessionId.localeCompare(b.sessionId);
  });
}

const OTHER_PROJECTS_SCOPE_KEY = "__other__";

export const PastCliHistoryPanel: React.FC<PastCliHistoryPanelProps> = ({
  workspacePath,
  openProjectPaths = [],
  provider = "agy",
  onSelectSession,
  onClose,
}) => {
  const [activeProvider, setActiveProvider] = useState<AgentProvider>(provider);
  useEffect(() => {
    setActiveProvider(provider);
  }, [provider]);
  const providerLabel = getProviderHistoryLabel(activeProvider);
  const [loading, setLoading] = useState(true);
  const [openingId, setOpeningId] = useState<string | null>(null);
  const [busyMetaId, setBusyMetaId] = useState<string | null>(null);
  const [editingId, setEditingId] = useState<string | null>(null);
  const [editingValue, setEditingValue] = useState("");
  const [selectedProjectKey, setSelectedProjectKey] = useState<string>(() =>
    readStoredProjectFilter(workspacePath)
  );
  const [cleanConfirmOpen, setCleanConfirmOpen] = useState(false);
  const [cleaning, setCleaning] = useState(false);
  const [recentLimit, setRecentLimit] = useState<number>(HISTORY_CHATS_PAGE_SIZE);
  const [error, setError] = useState<string | null>(null);
  const [items, setItems] = useState<PastCliSession[]>([]);
  const [query, setQuery] = useState("");

  const renameInputRef = useRef<HTMLInputElement | null>(null);
  const renameSettledRef = useRef(false);

  const loadHistory = useCallback(async () => {
    setLoading(true);
    setError(null);
    try {
      const res = await novaApi.listPastCliSessions(activeProvider, undefined);
      if (res.ok) {
        const cutoffs = readDeletedProjectCutoffs();
        const hiddenIds = readHiddenHistorySessionIds();
        const visible = (res.sessions ?? []).filter(
          (s) =>
            !hiddenIds.has(s.sessionId) &&
            !isSessionHiddenByDeletedProject(s.cwd, s.updatedAt, cutoffs)
        );
        setItems(sortHistoryItems(visible));
      } else {
        setError(res.error || `Could not load past ${providerLabel} chats.`);
      }
    } catch (err) {
      setError(err instanceof Error ? err.message : `Could not load past ${providerLabel} chats.`);
    } finally {
      setLoading(false);
    }
  }, [activeProvider, providerLabel]);

  useEffect(() => {
    setQuery("");
    setEditingId(null);
    setCleanConfirmOpen(false);
    setRecentLimit(HISTORY_CHATS_PAGE_SIZE);
    void loadHistory();
  }, [loadHistory]);

  useEffect(() => {
    if (!editingId) return;
    const input = renameInputRef.current;
    if (input) {
      input.focus();
      input.select();
    }
  }, [editingId]);

  useEffect(() => {
    const onKeyDown = (event: KeyboardEvent) => {
      if (event.key !== "Escape") return;
      if (cleanConfirmOpen) {
        event.preventDefault();
        event.stopPropagation();
        setCleanConfirmOpen(false);
        return;
      }
      if (!editingId) {
        event.preventDefault();
        event.stopPropagation();
        onClose();
      }
    };
    window.addEventListener("keydown", onKeyDown, true);
    return () => window.removeEventListener("keydown", onKeyDown, true);
  }, [cleanConfirmOpen, editingId, onClose]);

  const openProjectChips = useMemo(() => {
    const seen = new Set<string>();
    const chips: Array<{ key: string; path: string; name: string; count: number }> = [];
    for (const rawPath of openProjectPaths) {
      const key = normalizeProjectPathKey(rawPath);
      if (!key || seen.has(key)) continue;
      seen.add(key);
      const count = items.filter((s) => normalizeProjectPathKey(s.cwd) === key).length;
      chips.push({
        key,
        path: rawPath,
        name: workspaceLabelFromPath(rawPath) || rawPath,
        count,
      });
    }
    return chips;
  }, [items, openProjectPaths]);

  const openProjectKeySet = useMemo(
    () => new Set(openProjectChips.map((c) => c.key)),
    [openProjectChips]
  );

  const openItems = useMemo(() => {
    if (openProjectKeySet.size === 0) return items;
    return items.filter((s) => openProjectKeySet.has(normalizeProjectPathKey(s.cwd)));
  }, [items, openProjectKeySet]);

  const otherItems = useMemo(() => {
    if (openProjectKeySet.size === 0) return [];
    return items.filter((s) => !openProjectKeySet.has(normalizeProjectPathKey(s.cwd)));
  }, [items, openProjectKeySet]);

  const defaultOpenScopeKey = useMemo(() => {
    if (openProjectChips.length === 1) return openProjectChips[0].key;
    return "all";
  }, [openProjectChips]);

  const effectiveProjectKey = useMemo(() => {
    if (selectedProjectKey === OTHER_PROJECTS_SCOPE_KEY) {
      if (otherItems.length > 0 || loading) return OTHER_PROJECTS_SCOPE_KEY;
      return defaultOpenScopeKey;
    }
    if (selectedProjectKey === "all") {
      return openProjectChips.length === 1 ? openProjectChips[0].key : "all";
    }
    if (openProjectKeySet.has(selectedProjectKey)) {
      return selectedProjectKey;
    }
    return loading ? selectedProjectKey : defaultOpenScopeKey;
  }, [
    defaultOpenScopeKey,
    loading,
    openProjectChips,
    openProjectKeySet,
    otherItems.length,
    selectedProjectKey,
  ]);

  const selectedProjectChip = useMemo(
    () => openProjectChips.find((p) => p.key === effectiveProjectKey) ?? null,
    [effectiveProjectKey, openProjectChips]
  );

  const handleSelectProject = (nextKey: string) => {
    const resolved =
      nextKey === effectiveProjectKey && nextKey !== defaultOpenScopeKey
        ? defaultOpenScopeKey
        : nextKey;
    setSelectedProjectKey(resolved);
    setEditingId(null);
    setCleanConfirmOpen(false);
    setRecentLimit(HISTORY_CHATS_PAGE_SIZE);
    try {
      localStorage.setItem(HISTORY_PROJECT_STORAGE_KEY, resolved);
    } catch {}
  };

  const scopedBaseItems = useMemo(
    () => (effectiveProjectKey === OTHER_PROJECTS_SCOPE_KEY ? otherItems : openItems),
    [effectiveProjectKey, openItems, otherItems]
  );

  const scopedItemsForChip = useMemo(() => {
    if (
      effectiveProjectKey === "all" ||
      effectiveProjectKey === OTHER_PROJECTS_SCOPE_KEY
    ) {
      return scopedBaseItems;
    }
    return scopedBaseItems.filter(
      (s) => normalizeProjectPathKey(s.cwd) === effectiveProjectKey
    );
  }, [effectiveProjectKey, scopedBaseItems]);

  const historySlice = useMemo(
    () =>
      filterAndSliceHistorySessions({
        sessions: scopedItemsForChip,
        selectedProjectKey: "all",
        query,
        recentLimit,
      }),
    [query, recentLimit, scopedItemsForChip]
  );
  const {
    matchedTotal,
    pinned: pinnedItems,
    visibleRecent: recentItems,
    remainingBrowsable,
    hiddenBeyondBrowseCap,
    isSearching,
  } = historySlice;

  const activeScopeLabel = useMemo(() => {
    if (effectiveProjectKey === OTHER_PROJECTS_SCOPE_KEY) return "Other";
    if (selectedProjectChip) return selectedProjectChip.name;
    return openProjectChips.length > 0 ? "open projects" : providerLabel;
  }, [effectiveProjectKey, openProjectChips.length, providerLabel, selectedProjectChip]);

  const cleanUnpinnedCount = useMemo(
    () => scopedItemsForChip.filter((s) => !s.pinned).length,
    [scopedItemsForChip]
  );

  const handleRemoveSingleHistory = async (
    event: React.MouseEvent<HTMLButtonElement>,
    item: PastCliSession
  ) => {
    event.stopPropagation();
    event.preventDefault();
    if (busyMetaId || cleaning) return;
    setBusyMetaId(item.sessionId);
    setError(null);
    try {
      const res = await novaApi.deletePastCliSessions(activeProvider, [item.sessionId]);
      const deletedSet = new Set(res.deletedIds ?? (res.ok ? [item.sessionId] : []));
      if (deletedSet.has(item.sessionId)) {
        setItems((current) => current.filter((s) => s.sessionId !== item.sessionId));
      } else {
        setError(res.failed?.[0]?.error || res.error || "Failed to delete chat.");
      }
    } catch (err) {
      setError(err instanceof Error ? err.message : "Failed to delete chat.");
    } finally {
      setBusyMetaId(null);
    }
  };

  const handleCleanScopedHistory = async (includePinned: boolean) => {
    if (cleaning) return;
    const targets = includePinned
      ? scopedItemsForChip
      : scopedItemsForChip.filter((s) => !s.pinned);
    if (targets.length === 0) {
      setCleanConfirmOpen(false);
      return;
    }
    const ids = targets.map((s) => s.sessionId);
    setCleaning(true);
    setError(null);
    try {
      const res = await novaApi.deletePastCliSessions(activeProvider, ids);
      const deletedSet = new Set(res.deletedIds ?? (res.ok ? ids : []));
      if (deletedSet.size > 0) {
        setItems((current) => current.filter((s) => !deletedSet.has(s.sessionId)));
      }
      if (res.failed && res.failed.length > 0) {
        const firstErr = res.failed[0]?.error || "Could not delete all chats.";
        setError(
          res.failed.length === 1
            ? firstErr
            : `Failed to delete ${res.failed.length} chats: ${firstErr}`
        );
      } else if (!res.ok) {
        setError(res.error || "Failed to delete chats.");
      }
    } catch (err) {
      setError(err instanceof Error ? err.message : "Failed to delete chats.");
    } finally {
      setCleaning(false);
      setCleanConfirmOpen(false);
    }
  };

  const handleOpenItem = async (item: PastCliSession) => {
    if (openingId || editingId === item.sessionId) return;
    setOpeningId(item.sessionId);
    setError(null);
    try {
      const res = await novaApi.openPastCliSession(
        item.sessionId,
        item.cwd || workspacePath,
        item.title,
        activeProvider
      );
      if (res.ok && res.session) {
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

  const handleTogglePin = async (
    event: React.MouseEvent<HTMLButtonElement>,
    item: PastCliSession
  ) => {
    event.stopPropagation();
    event.preventDefault();
    if (busyMetaId) return;
    const nextPinned = !item.pinned;
    const prevItems = items;
    const nowIso = new Date().toISOString();

    setBusyMetaId(item.sessionId);
    setError(null);
    setItems((current) =>
      sortHistoryItems(
        current.map((s) =>
          s.sessionId === item.sessionId
            ? { ...s, pinned: nextPinned, pinnedAt: nextPinned ? nowIso : null }
            : s
        )
      )
    );
    try {
      const res = await novaApi.updatePastCliSessionMeta(item.sessionId, {
        pinned: nextPinned,
      });
      if (res.ok && res.meta) {
        setItems((current) =>
          sortHistoryItems(
            current.map((s) =>
              s.sessionId === item.sessionId
                ? {
                    ...s,
                    pinned: res.meta!.pinned,
                    pinnedAt: res.meta!.pinnedAt ?? null,
                  }
                : s
            )
          )
        );
      } else {
        setItems(prevItems);
        setError(res.error || "Failed to update pin.");
      }
    } catch (err) {
      setItems(prevItems);
      setError(err instanceof Error ? err.message : "Failed to update pin.");
    } finally {
      setBusyMetaId(null);
    }
  };

  const startRename = (
    event: React.MouseEvent<HTMLButtonElement>,
    item: PastCliSession
  ) => {
    event.stopPropagation();
    event.preventDefault();
    renameSettledRef.current = false;
    setEditingId(item.sessionId);
    setEditingValue(item.title);
    setError(null);
  };

  const cancelRename = () => {
    renameSettledRef.current = true;
    setEditingId(null);
    setEditingValue("");
  };

  const commitRename = async (item: PastCliSession) => {
    if (renameSettledRef.current || busyMetaId === item.sessionId) return;
    renameSettledRef.current = true;
    const trimmed = editingValue.replace(/\s+/g, " ").trim();
    const fallbackTitle = (item.originalTitle || item.title || "Untitled chat").trim();
    const isUnchanged =
      (trimmed === "" && !item.customTitle) ||
      (trimmed !== "" && trimmed === item.title);

    setEditingId(null);
    if (isUnchanged) return;

    const prevItems = items;
    const nextCustom = trimmed.length > 0 ? trimmed.slice(0, 120) : null;
    const nextDisplay = nextCustom ?? fallbackTitle;

    setBusyMetaId(item.sessionId);
    setError(null);
    setItems((current) =>
      current.map((s) =>
        s.sessionId === item.sessionId
          ? { ...s, title: nextDisplay, customTitle: nextCustom }
          : s
      )
    );

    try {
      const res = await novaApi.updatePastCliSessionMeta(item.sessionId, {
        customTitle: nextCustom ?? "",
      });
      if (res.ok && res.meta) {
        const savedCustom = res.meta.customTitle ?? null;
        setItems((current) =>
          current.map((s) =>
            s.sessionId === item.sessionId
              ? {
                  ...s,
                  customTitle: savedCustom,
                  title: savedCustom || s.originalTitle || s.title,
                }
              : s
          )
        );
      } else {
        setItems(prevItems);
        setError(res.error || "Failed to rename chat.");
      }
    } catch (err) {
      setItems(prevItems);
      setError(err instanceof Error ? err.message : "Failed to rename chat.");
    } finally {
      setBusyMetaId(null);
    }
  };

  const renderSessionRow = (item: PastCliSession) => {
    const isBusy = openingId === item.sessionId;
    const isEditing = editingId === item.sessionId;
    const relTime = formatRelativeIso(item.updatedAt);
    const projectName = getHistoryProjectName(item.cwd, item.workspaceName);
    const showProjectBadge = Boolean(
      projectName &&
        (effectiveProjectKey === OTHER_PROJECTS_SCOPE_KEY ||
          (effectiveProjectKey === "all" && openProjectChips.length !== 1))
    );

    if (isEditing) {
      return (
        <div
          key={item.sessionId}
          className={`history-popover-item is-editing ${item.pinned ? "is-pinned" : ""}`}
        >
          <span className="history-item-edit-icon" aria-hidden="true">
            {item.pinned ? (
              <Pin size={12} className="history-item-icon is-pinned" />
            ) : (
              <Pencil size={12} className="history-item-icon" />
            )}
          </span>
          <div className="history-item-edit-wrap">
            <input
              ref={renameInputRef}
              type="text"
              className="history-item-rename-input"
              value={editingValue}
              maxLength={120}
              placeholder={item.originalTitle || "Rename chat…"}
              aria-label="Rename chat"
              onChange={(e) => setEditingValue(e.target.value)}
              onBlur={() => void commitRename(item)}
              onKeyDown={(e) => {
                if (e.key === "Enter") {
                  e.preventDefault();
                  e.stopPropagation();
                  void commitRename(item);
                } else if (e.key === "Escape") {
                  e.preventDefault();
                  e.stopPropagation();
                  e.nativeEvent.stopImmediatePropagation();
                  cancelRename();
                }
              }}
            />
            <div className="history-item-edit-actions">
              <button
                type="button"
                className="history-row-action-btn is-save"
                title="Save name (Enter)"
                aria-label="Save name"
                onMouseDown={(e) => e.preventDefault()}
                onClick={() => void commitRename(item)}
              >
                <Check size={12} />
              </button>
              <button
                type="button"
                className="history-row-action-btn"
                title="Cancel (Esc)"
                aria-label="Cancel rename"
                onMouseDown={(e) => e.preventDefault()}
                onClick={cancelRename}
              >
                <X size={12} />
              </button>
            </div>
          </div>
        </div>
      );
    }

    return (
      <div
        key={item.sessionId}
        className={`history-popover-item ${item.alreadyOpen ? "is-already-open" : ""} ${
          item.pinned ? "is-pinned" : ""
        }`}
      >
        <button
          type="button"
          className="history-popover-item-main"
          disabled={Boolean(openingId)}
          title={item.cwd ? `${item.title}\n${item.cwd}` : item.title}
          onClick={() => void handleOpenItem(item)}
        >
          {item.pinned ? (
            <Pin size={12} className="history-item-icon is-pinned" />
          ) : (
            <MessageSquare size={12} className="history-item-icon" />
          )}
          <span className="history-item-copy">
            <span className="history-item-title">{item.title}</span>
            {(showProjectBadge || item.alreadyOpen || isBusy) && (
              <span className="history-item-badges">
                {showProjectBadge && (
                  <span className="history-item-project" title={item.cwd}>
                    <Folder size={9.5} />
                    <span>{projectName}</span>
                  </span>
                )}
                {item.alreadyOpen && (
                  <span className="history-item-open-pill">Open</span>
                )}
                {isBusy && <span className="history-item-meta">Resuming…</span>}
              </span>
            )}
          </span>
        </button>

        <div className="history-item-trailing">
          {relTime && <span className="history-item-time">{relTime}</span>}
          <div className="history-item-actions">
            <button
              type="button"
              className={`history-row-action-btn ${item.pinned ? "is-active" : ""}`}
              title={item.pinned ? "Unpin chat" : "Pin chat"}
              aria-label={item.pinned ? "Unpin chat" : "Pin chat"}
              disabled={busyMetaId === item.sessionId}
              onClick={(e) => void handleTogglePin(e, item)}
            >
              <Pin size={11} />
            </button>
            <button
              type="button"
              className="history-row-action-btn"
              title="Rename chat"
              aria-label="Rename chat"
              disabled={busyMetaId === item.sessionId}
              onClick={(e) => startRename(e, item)}
            >
              <Pencil size={11} />
            </button>
            <button
              type="button"
              className="history-row-action-btn is-danger"
              title="Delete chat permanently"
              aria-label="Delete chat permanently"
              disabled={busyMetaId === item.sessionId || cleaning}
              onClick={(e) => void handleRemoveSingleHistory(e, item)}
            >
              <Trash2 size={11} />
            </button>
          </div>
        </div>
      </div>
    );
  };

  return (
    <div className="nova-inline-history-wrap" role="region" aria-label={`Past ${providerLabel} chats`}>
      <div className="nova-inline-history-bar">
        <div className="nova-inline-history-bar-left">
          <HistorySubtabIcon active={false} size={13} />
          <span>History</span>
          {scopedItemsForChip.length > 0 && (
            <span className="history-popover-count">
              {isSearching
                ? `${matchedTotal}/${scopedItemsForChip.length}`
                : scopedItemsForChip.length}
            </span>
          )}
          <div className="history-provider-pills" role="group" aria-label="History agent">
            {([
              ["agy", "AGY"],
              ["codex_cli", "Codex"],
              ["claude_cli", "Claude"],
            ] as const).map(([id, lbl]) => (
              <button
                key={id}
                type="button"
                className={`history-provider-pill ${activeProvider === id ? "is-active" : ""}`}
                onClick={() => setActiveProvider(id)}
              >
                {lbl}
              </button>
            ))}
          </div>
        </div>
        <div className="nova-inline-history-bar-right">
          <div className="history-search-box nova-inline-history-search">
            <Search size={12} />
            <input
              type="text"
              placeholder="Search chats…"
              value={query}
              onChange={(e) => setQuery(e.target.value)}
            />
            {query && (
              <button
                type="button"
                className="history-search-clear"
                aria-label="Clear search"
                onClick={() => setQuery("")}
              >
                <X size={11} />
              </button>
            )}
          </div>
          {scopedItemsForChip.length > 0 && (
            <button
              type="button"
              className={`history-refresh-btn ${cleanConfirmOpen ? "is-active" : ""}`}
              title={`Clean ${activeScopeLabel} history`}
              aria-label={`Clean ${activeScopeLabel} history`}
              aria-expanded={cleanConfirmOpen}
              onClick={() => setCleanConfirmOpen((prev) => !prev)}
            >
              <Trash2 size={12} />
            </button>
          )}
          <button
            type="button"
            className="history-refresh-btn"
            title="Refresh history"
            aria-label="Refresh history"
            disabled={loading}
            onClick={() => void loadHistory()}
          >
            <RefreshCw size={12} className={loading ? "spinning" : undefined} />
          </button>
          <button
            type="button"
            className="history-refresh-btn"
            title="Back to workspace"
            aria-label="Back to workspace"
            onClick={onClose}
          >
            <X size={12} />
          </button>
        </div>
      </div>

      {cleanConfirmOpen && scopedItemsForChip.length > 0 && (
        <div className="nova-inline-history-clean-bar" role="region" aria-label="Delete history">
          <span className="nova-inline-history-clean-copy">
            Delete <strong>{activeScopeLabel}</strong> chats permanently from disk?
          </span>
          <div className="nova-inline-history-clean-actions">
            {cleanUnpinnedCount > 0 && cleanUnpinnedCount < scopedItemsForChip.length ? (
              <>
                <button
                  type="button"
                  className="nova-inline-history-clean-btn is-danger"
                  disabled={cleaning}
                  onClick={() => void handleCleanScopedHistory(false)}
                >
                  {cleaning ? "Deleting…" : `Delete ${cleanUnpinnedCount} unpinned`}
                </button>
                <button
                  type="button"
                  className="nova-inline-history-clean-btn is-danger"
                  disabled={cleaning}
                  onClick={() => void handleCleanScopedHistory(true)}
                >
                  {cleaning ? "Deleting…" : `Delete all (${scopedItemsForChip.length})`}
                </button>
              </>
            ) : (
              <button
                type="button"
                className="nova-inline-history-clean-btn is-danger"
                disabled={cleaning}
                onClick={() => void handleCleanScopedHistory(true)}
              >
                {cleaning
                  ? "Deleting…"
                  : `Delete ${scopedItemsForChip.length} ${
                      scopedItemsForChip.length === 1 ? "chat" : "chats"
                    }`}
              </button>
            )}
            <button
              type="button"
              className="nova-inline-history-clean-btn"
              disabled={cleaning}
              onClick={() => setCleanConfirmOpen(false)}
            >
              Cancel
            </button>
          </div>
        </div>
      )}

      {(openProjectChips.length > 0 || otherItems.length > 0) && (
        <div className="nova-inline-history-chips">
          <div className="history-scope-tabs" role="tablist" aria-label="Filter by project">
            {openProjectChips.length > 1 && (
              <button
                type="button"
                role="tab"
                aria-selected={effectiveProjectKey === "all"}
                className={`history-scope-tab ${effectiveProjectKey === "all" ? "is-active" : ""}`}
                onClick={() => handleSelectProject("all")}
              >
                <span>All</span>
              </button>
            )}
            {openProjectChips.map((proj) => {
              const isActive = effectiveProjectKey === proj.key;
              return (
                <button
                  key={proj.key}
                  type="button"
                  role="tab"
                  aria-selected={isActive}
                  className={`history-scope-tab ${isActive ? "is-active" : ""}`}
                  title={proj.path}
                  onClick={() => handleSelectProject(proj.key)}
                >
                  <Folder size={10} />
                  <span>{proj.name}</span>
                </button>
              );
            })}
            {otherItems.length > 0 && (
              <button
                type="button"
                role="tab"
                aria-selected={effectiveProjectKey === OTHER_PROJECTS_SCOPE_KEY}
                className={`history-scope-tab is-other ${
                  effectiveProjectKey === OTHER_PROJECTS_SCOPE_KEY ? "is-active" : ""
                }`}
                title="Chats from archived or external CLI project folders"
                onClick={() => handleSelectProject(OTHER_PROJECTS_SCOPE_KEY)}
              >
                <Archive size={10} />
                <span>Other</span>
              </button>
            )}
          </div>
        </div>
      )}

      {error && <div className="history-popover-empty is-error">{error}</div>}
      {!error && loading && items.length === 0 && (
        <div className="history-popover-empty">Loading saved {providerLabel} chats…</div>
      )}
      {!error && !loading && matchedTotal === 0 && (
        <div className="history-popover-empty">
          {items.length === 0
            ? `No saved ${providerLabel} chats found.`
            : isSearching
              ? "No chats match your search."
              : effectiveProjectKey === OTHER_PROJECTS_SCOPE_KEY
                ? "No chats from other folders."
                : `No saved ${providerLabel} chats found for ${
                    selectedProjectChip?.name || "open projects"
                  }.`}
        </div>
      )}

      {matchedTotal > 0 && (
        <div className="nova-inline-history-list">
          {pinnedItems.length > 0 ? (
            <>
              <div className="history-section-label">
                <Pin size={9.5} />
                <span>Pinned</span>
              </div>
              {pinnedItems.map(renderSessionRow)}
              {recentItems.length > 0 && (
                <div className="history-section-label">
                  <span>Recent</span>
                </div>
              )}
              {recentItems.map(renderSessionRow)}
            </>
          ) : (
            recentItems.map(renderSessionRow)
          )}

          {remainingBrowsable > 0 && (
            <div className="history-load-more-wrap">
              <button
                type="button"
                className="history-load-more-btn"
                onClick={() =>
                  setRecentLimit((prev) =>
                    Math.min(HISTORY_CHATS_BROWSE_CAP, prev + HISTORY_CHATS_PAGE_SIZE)
                  )
                }
              >
                <ChevronDown size={12} />
                <span>Show more</span>
                <span className="history-load-more-count">+{remainingBrowsable}</span>
              </button>
            </div>
          )}
          {remainingBrowsable === 0 && hiddenBeyondBrowseCap > 0 && !isSearching && (
            <div className="history-cap-hint">
              Showing latest {HISTORY_CHATS_BROWSE_CAP} · Search to find {hiddenBeyondBrowseCap} older{" "}
              {hiddenBeyondBrowseCap === 1 ? "chat" : "chats"}
            </div>
          )}
        </div>
      )}
    </div>
  );
};

export const PastCliHistoryPopover: React.FC<PastCliHistoryPopoverProps> = ({
  workspacePath,
  provider = "agy",
  label,
  align = "left",
  onSelectSession,
}) => {
  const providerLabel = getProviderHistoryLabel(provider);
  const [open, setOpen] = useState(false);
  const [loading, setLoading] = useState(false);
  const [openingId, setOpeningId] = useState<string | null>(null);
  const [busyMetaId, setBusyMetaId] = useState<string | null>(null);
  const [editingId, setEditingId] = useState<string | null>(null);
  const [editingValue, setEditingValue] = useState("");
  const [selectedProjectKey, setSelectedProjectKey] = useState<string>(() =>
    readStoredProjectFilter(workspacePath)
  );
  const [showMoreProjects, setShowMoreProjects] = useState(false);
  const [recentLimit, setRecentLimit] = useState<number>(HISTORY_CHATS_PAGE_SIZE);
  const [error, setError] = useState<string | null>(null);
  const [items, setItems] = useState<PastCliSession[]>([]);
  const [query, setQuery] = useState("");

  const wrapRef = useRef<HTMLDivElement | null>(null);
  const menuRef = useRef<HTMLDivElement | null>(null);
  const listRef = useRef<HTMLDivElement | null>(null);
  const renameInputRef = useRef<HTMLInputElement | null>(null);
  const renameSettledRef = useRef(false);

  const loadHistory = useCallback(async () => {
    setLoading(true);
    setError(null);
    try {
      // Load all saved sessions once so switching between any project filter is instant (0ms)
      const res = await novaApi.listPastCliSessions(provider, undefined);
      if (res.ok) {
        const cutoffs = readDeletedProjectCutoffs();
        const hiddenIds = readHiddenHistorySessionIds();
        const visible = (res.sessions ?? []).filter(
          (s) =>
            !hiddenIds.has(s.sessionId) &&
            !isSessionHiddenByDeletedProject(s.cwd, s.updatedAt, cutoffs)
        );
        setItems(sortHistoryItems(visible));
      } else {
        setError(res.error || `Could not load past ${providerLabel} chats.`);
      }
    } catch (err) {
      setError(err instanceof Error ? err.message : `Could not load past ${providerLabel} chats.`);
    } finally {
      setLoading(false);
    }
  }, [provider]);

  useEffect(() => {
    if (open) {
      setQuery("");
      setEditingId(null);
      setRecentLimit(HISTORY_CHATS_PAGE_SIZE);
      void loadHistory();
    }
  }, [open, loadHistory]);

  useEffect(() => {
    if (!editingId) return;
    const input = renameInputRef.current;
    if (input) {
      input.focus();
      input.select();
    }
  }, [editingId]);

  const projectChips = useMemo(
    () => buildHistoryProjectChips(items, workspacePath),
    [items, workspacePath]
  );

  // If the stored project filter no longer exists in loaded chips (after load finishes), reset cleanly to "all"
  const effectiveProjectKey = useMemo(() => {
    if (selectedProjectKey === "all") return "all";
    if (projectChips.allCapped.some((p) => p.key === selectedProjectKey)) {
      return selectedProjectKey;
    }
    return loading ? selectedProjectKey : "all";
  }, [loading, projectChips.allCapped, selectedProjectKey]);

  const selectedProjectChip = useMemo(
    () => projectChips.allCapped.find((p) => p.key === effectiveProjectKey) ?? null,
    [effectiveProjectKey, projectChips.allCapped]
  );

  // Keep "+N more" expanded automatically if the selected project lives in the hidden slice
  const selectedIsInHidden = useMemo(
    () => projectChips.hidden.some((p) => p.key === effectiveProjectKey),
    [effectiveProjectKey, projectChips.hidden]
  );
  const expandedProjects = showMoreProjects || selectedIsInHidden;
  const displayedProjects = expandedProjects ? projectChips.allCapped : projectChips.visible;

  const handleSelectProject = (nextKey: string) => {
    const resolved = nextKey === effectiveProjectKey && nextKey !== "all" ? "all" : nextKey;
    setSelectedProjectKey(resolved);
    setEditingId(null);
    setRecentLimit(HISTORY_CHATS_PAGE_SIZE);
    try {
      localStorage.setItem(HISTORY_PROJECT_STORAGE_KEY, resolved);
    } catch {}
  };

  const historySlice = useMemo(
    () =>
      filterAndSliceHistorySessions({
        sessions: items,
        selectedProjectKey: effectiveProjectKey,
        query,
        recentLimit,
      }),
    [effectiveProjectKey, items, query, recentLimit]
  );
  const {
    matchedTotal,
    pinned: pinnedItems,
    visibleRecent: recentItems,
    remainingBrowsable,
    hiddenBeyondBrowseCap,
    isSearching,
  } = historySlice;

  const position = useIslandPopover({
    open,
    onClose: () => {
      setEditingId(null);
      setOpen(false);
    },
    containerRef: wrapRef,
    menuRef,
    measureWidth: () => menuRef.current?.offsetWidth || 440,
    measureHeight: () => {
      const menu = menuRef.current;
      if (!menu) return 560;
      const list = listRef.current;
      if (list) {
        const chromeHeight = Math.max(0, menu.offsetHeight - list.offsetHeight);
        return chromeHeight + list.scrollHeight;
      }
      return menu.scrollHeight || 560;
    },
    minHeight: 160,
    gap: 7,
    margin: 8,
    align,
    preferMoreSpace: true,
    dockRightOfSelector: ".nova-island-shell",
    dockRightPreferredWidth: 372,
    dockRightMinWidth: 310,
    dockRightGap: 10,
    deps: [
      matchedTotal,
      recentItems.length,
      pinnedItems.length,
      loading,
      error,
      query,
      effectiveProjectKey,
      expandedProjects,
      editingId,
    ],
  });

  const handleToggle = () => {
    setOpen((wasOpen) => {
      const next = !wasOpen;
      if (next && items.length === 0) {
        setLoading(true);
      }
      if (!next) {
        setEditingId(null);
      }
      return next;
    });
  };

  const handleOpenItem = async (
    event: React.MouseEvent<HTMLButtonElement>,
    item: PastCliSession
  ) => {
    notifyIslandPopoverSelect(event);
    if (openingId || editingId === item.sessionId) return;
    setOpeningId(item.sessionId);
    setError(null);
    try {
      const res = await novaApi.openPastCliSession(
        item.sessionId,
        item.cwd || workspacePath,
        item.title,
        provider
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

  const handleTogglePin = async (
    event: React.MouseEvent<HTMLButtonElement>,
    item: PastCliSession
  ) => {
    event.stopPropagation();
    event.preventDefault();
    if (busyMetaId) return;
    const nextPinned = !item.pinned;
    const prevItems = items;
    const nowIso = new Date().toISOString();

    setBusyMetaId(item.sessionId);
    setError(null);
    setItems((current) =>
      sortHistoryItems(
        current.map((s) =>
          s.sessionId === item.sessionId
            ? { ...s, pinned: nextPinned, pinnedAt: nextPinned ? nowIso : null }
            : s
        )
      )
    );
    try {
      const res = await novaApi.updatePastCliSessionMeta(item.sessionId, {
        pinned: nextPinned,
      });
      if (res.ok && res.meta) {
        setItems((current) =>
          sortHistoryItems(
            current.map((s) =>
              s.sessionId === item.sessionId
                ? {
                    ...s,
                    pinned: res.meta!.pinned,
                    pinnedAt: res.meta!.pinnedAt ?? null,
                  }
                : s
            )
          )
        );
      } else {
        setItems(prevItems);
        setError(res.error || "Failed to update pin.");
      }
    } catch (err) {
      setItems(prevItems);
      setError(err instanceof Error ? err.message : "Failed to update pin.");
    } finally {
      setBusyMetaId(null);
    }
  };

  const startRename = (
    event: React.MouseEvent<HTMLButtonElement>,
    item: PastCliSession
  ) => {
    event.stopPropagation();
    event.preventDefault();
    renameSettledRef.current = false;
    setEditingId(item.sessionId);
    setEditingValue(item.title);
    setError(null);
  };

  const cancelRename = () => {
    renameSettledRef.current = true;
    setEditingId(null);
    setEditingValue("");
  };

  const commitRename = async (item: PastCliSession) => {
    if (renameSettledRef.current || busyMetaId === item.sessionId) return;
    renameSettledRef.current = true;
    const trimmed = editingValue.replace(/\s+/g, " ").trim();
    const fallbackTitle = (item.originalTitle || item.title || "Untitled chat").trim();
    const isUnchanged =
      (trimmed === "" && !item.customTitle) ||
      (trimmed !== "" && trimmed === item.title);

    setEditingId(null);
    if (isUnchanged) return;

    const prevItems = items;
    const nextCustom = trimmed.length > 0 ? trimmed.slice(0, 120) : null;
    const nextDisplay = nextCustom ?? fallbackTitle;

    setBusyMetaId(item.sessionId);
    setError(null);
    setItems((current) =>
      current.map((s) =>
        s.sessionId === item.sessionId
          ? { ...s, title: nextDisplay, customTitle: nextCustom }
          : s
      )
    );

    try {
      const res = await novaApi.updatePastCliSessionMeta(item.sessionId, {
        customTitle: nextCustom ?? "",
      });
      if (res.ok && res.meta) {
        const savedCustom = res.meta.customTitle ?? null;
        setItems((current) =>
          current.map((s) =>
            s.sessionId === item.sessionId
              ? {
                  ...s,
                  customTitle: savedCustom,
                  title: savedCustom || s.originalTitle || s.title,
                }
              : s
          )
        );
      } else {
        setItems(prevItems);
        setError(res.error || "Failed to rename chat.");
      }
    } catch (err) {
      setItems(prevItems);
      setError(err instanceof Error ? err.message : "Failed to rename chat.");
    } finally {
      setBusyMetaId(null);
    }
  };

  const renderSessionRow = (item: PastCliSession) => {
    const isBusy = openingId === item.sessionId;
    const isEditing = editingId === item.sessionId;
    const relTime = formatRelativeIso(item.updatedAt);
    const projectName = getHistoryProjectName(item.cwd, item.workspaceName);
    const showProjectBadge = Boolean(projectName && effectiveProjectKey === "all");

    if (isEditing) {
      return (
        <div
          key={item.sessionId}
          className={`history-popover-item is-editing ${item.pinned ? "is-pinned" : ""}`}
        >
          <span className="history-item-edit-icon" aria-hidden="true">
            {item.pinned ? (
              <Pin size={12} className="history-item-icon is-pinned" />
            ) : (
              <Pencil size={12} className="history-item-icon" />
            )}
          </span>
          <div className="history-item-edit-wrap">
            <input
              ref={renameInputRef}
              type="text"
              className="history-item-rename-input"
              value={editingValue}
              maxLength={120}
              placeholder={item.originalTitle || "Rename chat…"}
              aria-label="Rename chat"
              onChange={(e) => setEditingValue(e.target.value)}
              onBlur={() => void commitRename(item)}
              onKeyDown={(e) => {
                if (e.key === "Enter") {
                  e.preventDefault();
                  e.stopPropagation();
                  void commitRename(item);
                } else if (e.key === "Escape") {
                  e.preventDefault();
                  e.stopPropagation();
                  e.nativeEvent.stopImmediatePropagation();
                  cancelRename();
                }
              }}
            />
            <div className="history-item-edit-actions">
              <button
                type="button"
                className="history-row-action-btn is-save"
                title="Save name (Enter)"
                aria-label="Save name"
                onMouseDown={(e) => e.preventDefault()}
                onClick={() => void commitRename(item)}
              >
                <Check size={12} />
              </button>
              <button
                type="button"
                className="history-row-action-btn"
                title="Cancel (Esc)"
                aria-label="Cancel rename"
                onMouseDown={(e) => e.preventDefault()}
                onClick={cancelRename}
              >
                <X size={12} />
              </button>
            </div>
          </div>
        </div>
      );
    }

    return (
      <div
        key={item.sessionId}
        className={`history-popover-item ${item.alreadyOpen ? "is-already-open" : ""} ${
          item.pinned ? "is-pinned" : ""
        }`}
      >
        <button
          type="button"
          className="history-popover-item-main"
          disabled={Boolean(openingId)}
          title={item.cwd ? `${item.title}\n${item.cwd}` : item.title}
          onClick={(e) => void handleOpenItem(e, item)}
        >
          {item.pinned ? (
            <Pin size={12} className="history-item-icon is-pinned" />
          ) : (
            <MessageSquare size={12} className="history-item-icon" />
          )}
          <span className="history-item-copy">
            <span className="history-item-title">{item.title}</span>
            {(showProjectBadge || item.alreadyOpen || isBusy) && (
              <span className="history-item-badges">
                {showProjectBadge && (
                  <span className="history-item-project" title={item.cwd}>
                    <Folder size={9.5} />
                    <span>{projectName}</span>
                  </span>
                )}
                {item.alreadyOpen && (
                  <span className="history-item-open-pill">Open</span>
                )}
                {isBusy && <span className="history-item-meta">Resuming…</span>}
              </span>
            )}
          </span>
        </button>

        <div className="history-item-trailing">
          {relTime && <span className="history-item-time">{relTime}</span>}
          <div className="history-item-actions">
            <button
              type="button"
              className={`history-row-action-btn ${item.pinned ? "is-active" : ""}`}
              title={item.pinned ? "Unpin chat" : "Pin chat"}
              aria-label={item.pinned ? "Unpin chat" : "Pin chat"}
              disabled={busyMetaId === item.sessionId}
              onClick={(e) => void handleTogglePin(e, item)}
            >
              <Pin size={11} />
            </button>
            <button
              type="button"
              className="history-row-action-btn"
              title="Rename chat"
              aria-label="Rename chat"
              disabled={busyMetaId === item.sessionId}
              onClick={(e) => startRename(e, item)}
            >
              <Pencil size={11} />
            </button>
          </div>
        </div>
      </div>
    );
  };

  return (
    <div className="history-popover-wrap" ref={wrapRef}>
      <button
        type="button"
        className={
          label
            ? "nova-btn nova-btn-ghost nova-btn-xs"
            : `nova-icon-btn history-trigger-btn ${open ? "is-open" : ""}`
        }
        aria-label={label ?? `Resume past ${providerLabel} chat`}
        aria-haspopup="dialog"
        aria-expanded={open}
        title={`Past ${providerLabel} chats`}
        onClick={handleToggle}
      >
        <HistorySubtabIcon active={open} size={label ? 12 : 13} />
        {label && <span>{label}</span>}
      </button>

      {open &&
        createPortal(
          <div
            ref={menuRef}
            className={`history-popover-menu is-portaled ${
              position?.dockedSide === "right" ? "is-docked-right" : ""
            }`}
            data-nova-island-hover-region={position ? "true" : undefined}
            style={{
              top: `${position?.top ?? -10000}px`,
              left: `${position?.left ?? 8}px`,
              width: position?.width ? `${position.width}px` : undefined,
              maxHeight: position ? `${position.maxHeight}px` : undefined,
              visibility: position ? "visible" : "hidden",
            }}
            role="dialog"
            aria-label={`Past ${providerLabel} chats`}
          >
            <div className="history-popover-head">
              <div className="history-popover-title">
                <HistorySubtabIcon active={false} size={13} />
                <span>Past {providerLabel} chats</span>
                {items.length > 0 && (
                  <span className="history-popover-count">
                    {isSearching || effectiveProjectKey !== "all"
                      ? `${matchedTotal}/${items.length}`
                      : items.length}
                  </span>
                )}
              </div>
              <div className="history-popover-head-actions">
                <button
                  type="button"
                  className="history-refresh-btn"
                  title="Refresh history"
                  disabled={loading}
                  onClick={() => void loadHistory()}
                >
                  <RefreshCw size={12} className={loading ? "spinning" : undefined} />
                </button>
                {position?.dockedSide === "right" && (
                  <button
                    type="button"
                    className="history-refresh-btn"
                    title="Close history"
                    aria-label="Close history"
                    onClick={(e) => {
                      notifyIslandPopoverSelect(e);
                      setEditingId(null);
                      setOpen(false);
                    }}
                  >
                    <X size={12} />
                  </button>
                )}
              </div>
            </div>

            <div className="history-popover-controls">
              {projectChips.allCapped.length > 0 && (
                <div className="history-scope-tabs" role="tablist" aria-label="Filter by project">
                  <button
                    type="button"
                    role="tab"
                    aria-selected={effectiveProjectKey === "all"}
                    className={`history-scope-tab ${effectiveProjectKey === "all" ? "is-active" : ""}`}
                    onClick={() => handleSelectProject("all")}
                  >
                    <span>All</span>
                  </button>
                  {displayedProjects.map((proj) => {
                    const isActive = effectiveProjectKey === proj.key;
                    return (
                      <button
                        key={proj.key}
                        type="button"
                        role="tab"
                        aria-selected={isActive}
                        className={`history-scope-tab ${isActive ? "is-active" : ""}`}
                        title={proj.path}
                        onClick={() => handleSelectProject(proj.key)}
                      >
                        <Folder size={10} />
                        <span>{proj.name}</span>
                      </button>
                    );
                  })}
                  {projectChips.hidden.length > 0 && (
                    <button
                      type="button"
                      className="history-scope-more-btn"
                      onClick={() => {
                        if (expandedProjects) {
                          setShowMoreProjects(false);
                          if (selectedIsInHidden) handleSelectProject("all");
                        } else {
                          setShowMoreProjects(true);
                        }
                      }}
                    >
                      {expandedProjects ? "Less" : `+${projectChips.hidden.length} more`}
                    </button>
                  )}
                </div>
              )}

              <div className="history-search-box">
                <Search size={12} />
                <input
                  type="text"
                  placeholder="Search chats or projects…"
                  value={query}
                  onChange={(e) => setQuery(e.target.value)}
                  autoFocus
                />
                {query && (
                  <button
                    type="button"
                    className="history-search-clear"
                    aria-label="Clear search"
                    onClick={() => setQuery("")}
                  >
                    <X size={11} />
                  </button>
                )}
              </div>
            </div>

            {error && <div className="history-popover-empty is-error">{error}</div>}
            {!error && loading && items.length === 0 && (
              <div className="history-popover-empty">Loading saved {providerLabel} chats…</div>
            )}
            {!error && !loading && matchedTotal === 0 && (
              <div className="history-popover-empty">
                {items.length === 0
                  ? `No saved ${providerLabel} chats found.`
                  : isSearching
                    ? "No chats match your search."
                    : `No saved ${providerLabel} chats found for ${selectedProjectChip?.name || "this project"}.`}
              </div>
            )}

            {matchedTotal > 0 && (
              <div
                ref={listRef}
                className="history-popover-list"
                onScroll={(e) => {
                  if (e.currentTarget.scrollLeft !== 0) {
                    e.currentTarget.scrollLeft = 0;
                  }
                }}
              >
                {pinnedItems.length > 0 ? (
                  <>
                    <div className="history-section-label">
                      <Pin size={9.5} />
                      <span>Pinned</span>
                    </div>
                    {pinnedItems.map(renderSessionRow)}
                    {recentItems.length > 0 && (
                      <div className="history-section-label">
                        <span>Recent</span>
                      </div>
                    )}
                    {recentItems.map(renderSessionRow)}
                  </>
                ) : (
                  recentItems.map(renderSessionRow)
                )}

                {remainingBrowsable > 0 && (
                  <div className="history-load-more-wrap">
                    <button
                      type="button"
                      className="history-load-more-btn"
                      onClick={() =>
                        setRecentLimit((prev) =>
                          Math.min(HISTORY_CHATS_BROWSE_CAP, prev + HISTORY_CHATS_PAGE_SIZE)
                        )
                      }
                    >
                      <ChevronDown size={12} />
                      <span>Show more</span>
                      <span className="history-load-more-count">+{remainingBrowsable}</span>
                    </button>
                  </div>
                )}
                {remainingBrowsable === 0 && hiddenBeyondBrowseCap > 0 && !isSearching && (
                  <div className="history-cap-hint">
                    Showing latest {HISTORY_CHATS_BROWSE_CAP} · Search to find {hiddenBeyondBrowseCap} older{" "}
                    {hiddenBeyondBrowseCap === 1 ? "chat" : "chats"}
                  </div>
                )}
              </div>
            )}
          </div>,
          document.body
        )}
    </div>
  );
};
