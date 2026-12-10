import React, {
  useCallback,
  useEffect,
  useLayoutEffect,
  useMemo,
  useRef,
  useState,
} from "react";
import {
  Check,
  ChevronDown,
  Copy,
  Pin,
  Send,
  Trash2,
  Upload,
  X,
} from "lucide-react";
import type { ShelfItem } from "../types";
import { NOVA_SHELF_UPDATED_EVENT, novaApi } from "../lib/novaClient";
import { readFilesToAttachments } from "../lib/fileAttachments";
import {
  useCloseWhenIslandFolds,
  useIslandHoverRegion,
  useIslandPopover,
} from "./IslandPopover";
import {
  applyShelfSelectionClick,
  computeShelfPreviewModalLayout,
  consumePendingShelfFiles,
  countShelfUnifiedFilters,
  dedupeShelfDisplayItems,
  filterShelfUnifiedItems,
  loadCachedShelfItems,
  resolveShelfDragItemIds,
  saveCachedShelfItems,
  SHELF_DROP_FILES_EVENT,
  type ShelfPreviewModalLayout,
  type ShelfUnifiedFilter,
} from "../lib/shelfStore";
import { ShelfPreviewModal } from "./shelf/ShelfPreviewModal";
import { ShelfSendDropdown } from "./shelf/ShelfSendDropdown";
import { ShelfConfirmClearModal } from "./shelf/ShelfConfirmClearModal";
import { ShelfItemCard } from "./shelf/ShelfItemCard";

export interface ShelfPanelProps {
  isActive: boolean;
  activeWorkspacePath?: string;
  autoClearSelection?: boolean;
  onShelfDragOutChange?: (active: boolean) => void;
  onSendToAgents: (payload: { prompt?: string; files?: File[] }) => void;
  onSendToChat: (payload: { prompt?: string; files?: File[] }) => void;
}

const UNIFIED_FILTERS: ReadonlyArray<{
  id: ShelfUnifiedFilter;
  label: string;
}> = [
  { id: "all", label: "All" },
  { id: "files", label: "Files" },
  { id: "text", label: "Text" },
  { id: "links", label: "Links" },
  { id: "images", label: "Images" },
];

async function shelfItemToFile(item: ShelfItem): Promise<File | null> {
  if (item.dataUrl && item.dataUrl.startsWith("data:")) {
    try {
      const resp = await fetch(item.dataUrl);
      const blob = await resp.blob();
      return new File([blob], item.title || "shelf-image.png", {
        type: item.mimeType || blob.type || "image/png",
      });
    } catch {
      return null;
    }
  }
  if (item.textContent != null) {
    return new File([item.textContent], item.title || "snippet.txt", {
      type: item.mimeType || "text/plain",
    });
  }
  return null;
}

export const ShelfPanel: React.FC<ShelfPanelProps> = ({
  isActive,
  activeWorkspacePath,
  autoClearSelection = true,
  onShelfDragOutChange,
  onSendToAgents,
  onSendToChat,
}) => {
  const [filter, setFilter] = useState<ShelfUnifiedFilter>("all");
  const [items, setItems] = useState<ShelfItem[]>(() => loadCachedShelfItems());
  const [selectedIds, setSelectedIds] = useState<string[]>([]);
  const [selectionAnchorId, setSelectionAnchorId] = useState<string | null>(null);
  const [draggingIds, setDraggingIds] = useState<string[]>([]);
  const [confirmClearOpen, setConfirmClearOpen] = useState(false);
  const [confirmAnchor, setConfirmAnchor] = useState<{
    left: number;
    top: number;
    maxWidth: number;
  } | null>(null);
  const [copiedId, setCopiedId] = useState<string | null>(null);
  const [errorBanner, setErrorBanner] = useState<string | null>(null);
  const [previewItemId, setPreviewItemId] = useState<string | null>(null);
  const [previewEntered, setPreviewEntered] = useState(false);
  const [previewClosing, setPreviewClosing] = useState(false);
  const [previewSwitching, setPreviewSwitching] = useState(false);
  const [sendMenuOpen, setSendMenuOpen] = useState(false);
  const [batchSendMenuOpen, setBatchSendMenuOpen] = useState(false);
  const [modalAnchor, setModalAnchor] = useState<ShelfPreviewModalLayout | null>(null);

  const panelRef = useRef<HTMLDivElement | null>(null);
  const modalCardRef = useRef<HTMLDivElement | null>(null);
  const bodyScrollRef = useRef<HTMLDivElement | null>(null);
  const sendBtnRef = useRef<HTMLButtonElement | null>(null);
  const sendMenuRef = useRef<HTMLDivElement | null>(null);
  const batchSendBtnRef = useRef<HTMLButtonElement | null>(null);
  const batchSendMenuRef = useRef<HTMLDivElement | null>(null);
  const confirmCardRef = useRef<HTMLDivElement | null>(null);
  const closeTimerRef = useRef<number | null>(null);
  const dragCleanupRef = useRef<(() => void) | null>(null);
  const dragOutActiveRef = useRef(false);
  const suppressClickIdRef = useRef<string | null>(null);
  const inBatchMode = selectedIds.length > 0;

  const refreshShelf = useCallback(async () => {
    try {
      const res = await novaApi.fetchShelfItems();
      if (res.ok && Array.isArray(res.items)) {
        setItems(res.items);
        saveCachedShelfItems(res.items);
      }
    } catch {
      // ignore transient offline errors
    }
  }, []);

  useEffect(() => {
    if (!isActive) return;
    void refreshShelf();
  }, [isActive, refreshShelf]);

  useEffect(() => {
    const onShelfUpdated = () => {
      void refreshShelf();
    };
    window.addEventListener(NOVA_SHELF_UPDATED_EVENT, onShelfUpdated);
    return () => window.removeEventListener(NOVA_SHELF_UPDATED_EVENT, onShelfUpdated);
  }, [refreshShelf]);

  const closeConfirmClear = useCallback(() => {
    setConfirmClearOpen(false);
  }, []);

  useEffect(() => {
    if (!isActive && confirmClearOpen) {
      setConfirmClearOpen(false);
    }
    if (!isActive && batchSendMenuOpen) {
      setBatchSendMenuOpen(false);
    }
  }, [isActive, confirmClearOpen, batchSendMenuOpen]);

  useEffect(() => {
    return () => {
      dragCleanupRef.current?.();
      if (dragOutActiveRef.current) {
        dragOutActiveRef.current = false;
        onShelfDragOutChange?.(false);
      }
    };
  }, [onShelfDragOutChange]);

  const ingestFiles = useCallback(
    async (files: File[]) => {
      if (files.length === 0) return;
      setErrorBanner(null);
      const { items: readItems, warnings } = await readFilesToAttachments(files, {
        maxCount: 8,
        allowBinary: true,
        allowPdf: true,
      });
      if (warnings.length > 0) {
        setErrorBanner(warnings[0]);
      }
      for (const att of readItems) {
        await novaApi.shelfAdd({
          section: "file",
          kind: att.kind,
          title: att.name,
          textContent: att.textContent,
          mimeType: att.mimeType,
          dataUrl: att.dataUrl || undefined,
          source: "drop",
        });
      }
      const addedBuckets = new Set<ShelfUnifiedFilter>(
        readItems.map((att) => (att.kind === "image" ? "images" : "files"))
      );
      if (addedBuckets.size > 0) {
        setFilter((prev) =>
          prev === "all" || (addedBuckets.size === 1 && addedBuckets.has(prev))
            ? prev
            : "all"
        );
      }
      await refreshShelf();
    },
    [refreshShelf]
  );

  useEffect(() => {
    const queued = consumePendingShelfFiles();
    if (queued.length > 0) {
      void ingestFiles(queued);
    }
    const onExternalDrop = (ev: Event) => {
      const queuedFromEvent = consumePendingShelfFiles();
      if (queuedFromEvent.length > 0) {
        void ingestFiles(queuedFromEvent);
        return;
      }
      const detail = (ev as CustomEvent<File[]>).detail;
      if (Array.isArray(detail) && detail.length > 0) {
        void ingestFiles(detail);
      }
    };
    window.addEventListener(SHELF_DROP_FILES_EVENT, onExternalDrop);
    return () => window.removeEventListener(SHELF_DROP_FILES_EVENT, onExternalDrop);
  }, [ingestFiles]);

  const flashCopied = (id: string) => {
    setCopiedId(id);
    window.setTimeout(() => setCopiedId((cur) => (cur === id ? null : cur)), 1200);
  };

  const handleCopy = async (item: ShelfItem): Promise<boolean> => {
    try {
      const res = await novaApi.shelfCopy(item.id);
      if (res.ok) {
        flashCopied(item.id);
        return true;
      }
      return false;
    } catch {
      if (item.textContent) {
        await novaApi.copyToClipboard(item.textContent);
        flashCopied(item.id);
        return true;
      }
      return false;
    }
  };

  const handlePin = async (item: ShelfItem) => {
    const res = await novaApi.shelfPin(item.id, !item.pinned);
    if (res.ok && res.items) {
      setItems(res.items);
      saveCachedShelfItems(res.items);
    }
  };

  const handleDelete = async (item: ShelfItem) => {
    setSelectedIds((prev) => prev.filter((id) => id !== item.id));
    const res = await novaApi.shelfDelete(item.id);
    if (res.ok && res.items) {
      setItems(res.items);
      saveCachedShelfItems(res.items);
    }
  };

  const handleClearUnpinned = async () => {
    setSelectedIds([]);
    if (filter === "all") {
      const res = await novaApi.shelfClear(undefined);
      if (res.ok && res.items) {
        setItems(res.items);
        saveCachedShelfItems(res.items);
      }
      return;
    }
    const ids = visibleItems.filter((i) => !i.pinned).map((i) => i.id);
    if (ids.length === 0) return;
    const res = await novaApi.shelfClear(undefined, ids);
    if (res.ok && res.items) {
      setItems(res.items);
      saveCachedShelfItems(res.items);
    }
  };

  const handleRouteToTarget = async (item: ShelfItem, target: "agents" | "chat") => {
    if (item.kind === "text") {
      const prompt = item.textContent || item.preview;
      if (target === "agents") onSendToAgents({ prompt });
      else onSendToChat({ prompt });
      return;
    }
    const file = await shelfItemToFile(item);
    if (file) {
      if (target === "agents") onSendToAgents({ files: [file] });
      else onSendToChat({ files: [file] });
      return;
    }
    if (item.diskPath) {
      const prompt = `Inspect file at ${item.diskPath}`;
      if (target === "agents") onSendToAgents({ prompt });
      else onSendToChat({ prompt });
    }
  };

  const normalizedItems = useMemo(() => dedupeShelfDisplayItems(items), [items]);
  const filterCounts = useMemo(
    () => countShelfUnifiedFilters(normalizedItems),
    [normalizedItems]
  );

  const visibleItems = useMemo(
    () => filterShelfUnifiedItems(normalizedItems, filter, ""),
    [normalizedItems, filter]
  );

  const selectedSet = useMemo(() => new Set(selectedIds), [selectedIds]);
  const draggingSet = useMemo(() => new Set(draggingIds), [draggingIds]);
  const selectedItems = useMemo(
    () => visibleItems.filter((it) => selectedSet.has(it.id)),
    [visibleItems, selectedSet]
  );

  // Prune stale selections if filter hides previously selected items
  useEffect(() => {
    if (selectedIds.length === 0) return;
    const valid = new Set(visibleItems.map((it) => it.id));
    if (selectedIds.some((id) => !valid.has(id))) {
      setSelectedIds((prev) => prev.filter((id) => valid.has(id)));
    }
    if (selectionAnchorId && !valid.has(selectionAnchorId)) {
      setSelectionAnchorId(null);
    }
  }, [visibleItems, selectedIds, selectionAnchorId]);

  useEffect(() => {
    if (selectedIds.length === 0 && batchSendMenuOpen) {
      setBatchSendMenuOpen(false);
    }
  }, [selectedIds.length, batchSendMenuOpen]);

  const clearSelection = useCallback(() => {
    setBatchSendMenuOpen(false);
    setSelectedIds([]);
    setSelectionAnchorId(null);
  }, []);

  const handleCardSelect = useCallback(
    (id: string, mods: { ctrlOrMeta: boolean; shift: boolean }) => {
      const orderedIds = visibleItems.map((it) => it.id);
      const next = applyShelfSelectionClick(
        orderedIds,
        { selectedIds, anchorId: selectionAnchorId },
        id,
        mods
      );
      setSelectedIds(next.selectedIds);
      setSelectionAnchorId(next.anchorId);
    },
    [visibleItems, selectedIds, selectionAnchorId]
  );

  const handleBatchSend = async (target: "agents" | "chat") => {
    if (selectedItems.length === 0) return;
    setBatchSendMenuOpen(false);
    const files: File[] = [];
    const fallbackPaths: string[] = [];
    const textPrompts: string[] = [];
    for (const it of selectedItems) {
      if (it.kind === "text" && it.section !== "file") {
        const body = (it.textContent || it.preview || "").trim();
        if (body) textPrompts.push(body);
        continue;
      }
      const f = await shelfItemToFile(it);
      if (f) {
        files.push(f);
      } else if (it.diskPath) {
        fallbackPaths.push(it.diskPath);
      } else if (it.textContent) {
        textPrompts.push(it.textContent.trim());
      }
    }
    const promptParts: string[] = [];
    if (textPrompts.length > 0) {
      promptParts.push(textPrompts.join("\n\n"));
    }
    if (fallbackPaths.length > 0) {
      promptParts.push(
        `Inspect attached files:\n${fallbackPaths.map((p) => `- ${p}`).join("\n")}`
      );
    }
    const prompt = promptParts.length > 0 ? promptParts.join("\n\n") : undefined;
    if (autoClearSelection) {
      clearSelection();
    }
    if (target === "agents") {
      onSendToAgents({ prompt, files: files.length > 0 ? files : undefined });
    } else {
      onSendToChat({ prompt, files: files.length > 0 ? files : undefined });
    }
  };

  const handleBatchCopy = useCallback(async (): Promise<boolean> => {
    if (selectedIds.length === 0) return false;
    const res = await novaApi.shelfCopyMany(selectedIds);
    if (res.ok) {
      flashCopied("batch");
      return true;
    }
    return false;
  }, [selectedIds]);

  const handleCopySelection = useCallback(async () => {
    if (selectedItems.length === 0) return;
    const ok =
      selectedItems.length === 1
        ? await handleCopy(selectedItems[0])
        : await handleBatchCopy();
    if (ok && autoClearSelection) {
      clearSelection();
    }
  }, [selectedItems, handleBatchCopy, autoClearSelection, clearSelection]);

  const allSelectedPinned =
    selectedItems.length > 0 && selectedItems.every((it) => it.pinned);

  const handleTogglePinSelection = useCallback(async () => {
    if (selectedItems.length === 0) return;
    const nextPinned = !allSelectedPinned;
    let latestItems: ShelfItem[] | null = null;
    for (const it of selectedItems) {
      if (Boolean(it.pinned) === nextPinned) continue;
      const res = await novaApi.shelfPin(it.id, nextPinned);
      if (res.ok && res.items) {
        latestItems = res.items;
      }
    }
    if (latestItems) {
      setItems(latestItems);
      saveCachedShelfItems(latestItems);
    } else {
      await refreshShelf();
    }
  }, [selectedItems, allSelectedPinned, refreshShelf]);

  const handleBatchDelete = useCallback(async () => {
    if (selectedIds.length === 0) return;
    const toDelete = [...selectedIds];
    clearSelection();
    let latestItems: ShelfItem[] | null = null;
    for (const id of toDelete) {
      const res = await novaApi.shelfDelete(id);
      if (res.ok && res.items) {
        latestItems = res.items;
      }
    }
    if (latestItems) {
      setItems(latestItems);
      saveCachedShelfItems(latestItems);
    } else {
      await refreshShelf();
    }
  }, [selectedIds, clearSelection, refreshShelf]);

  const startNativeDragOut = useCallback(
    async (item: ShelfItem) => {
      const dragIds = resolveShelfDragItemIds(selectedIds, item.id);
      dragOutActiveRef.current = true;
      setDraggingIds(dragIds);
      onShelfDragOutChange?.(true);
      try {
        const res = await novaApi.shelfStartDrag(dragIds);
        if (res.ok && res.dropped && autoClearSelection) {
          clearSelection();
        } else if (
          !res.ok &&
          res.error &&
          res.error !== "Native drag-out requires desktop runtime"
        ) {
          setErrorBanner(res.error);
        }
      } finally {
        dragOutActiveRef.current = false;
        setDraggingIds([]);
        onShelfDragOutChange?.(false);
      }
    },
    [autoClearSelection, clearSelection, onShelfDragOutChange, selectedIds]
  );

  const handleCardPointerDown = useCallback(
    (e: React.PointerEvent<HTMLElement>, item: ShelfItem) => {
      if (e.button !== 0 || e.altKey) return;
      dragCleanupRef.current?.();
      const startX = e.clientX;
      const startY = e.clientY;
      let startedDrag = false;

      const cleanup = () => {
        window.removeEventListener("pointermove", onMove, true);
        window.removeEventListener("pointerup", onUp, true);
        window.removeEventListener("pointercancel", onUp, true);
        if (dragCleanupRef.current === cleanup) {
          dragCleanupRef.current = null;
        }
      };

      const onMove = (ev: PointerEvent) => {
        if (startedDrag) return;
        const dx = ev.clientX - startX;
        const dy = ev.clientY - startY;
        if (dx * dx + dy * dy <= 36) return;
        startedDrag = true;
        suppressClickIdRef.current = item.id;
        window.setTimeout(() => {
          if (suppressClickIdRef.current === item.id) {
            suppressClickIdRef.current = null;
          }
        }, 250);
        cleanup();
        void startNativeDragOut(item);
      };

      const onUp = () => {
        cleanup();
      };

      dragCleanupRef.current = cleanup;
      window.addEventListener("pointermove", onMove, true);
      window.addEventListener("pointerup", onUp, true);
      window.addEventListener("pointercancel", onUp, true);
    },
    [startNativeDragOut]
  );

  const unpinnedVisibleCount = useMemo(
    () => visibleItems.filter((i) => !i.pinned).length,
    [visibleItems]
  );
  const hasUnpinnedVisible = unpinnedVisibleCount > 0;

  useEffect(() => {
    if (confirmClearOpen && !hasUnpinnedVisible) {
      setConfirmClearOpen(false);
    }
  }, [confirmClearOpen, hasUnpinnedVisible]);

  useLayoutEffect(() => {
    if (!confirmClearOpen) {
      setConfirmAnchor(null);
      return;
    }
    const panel = panelRef.current;
    if (!panel) return;
    const updateAnchor = () => {
      const rect = panel.getBoundingClientRect();
      setConfirmAnchor({
        left: rect.left + rect.width / 2,
        top: rect.top + rect.height / 2,
        maxWidth: Math.max(240, Math.floor(rect.width - 56)),
      });
    };
    updateAnchor();
    const raf = window.requestAnimationFrame(updateAnchor);
    window.addEventListener("resize", updateAnchor);
    const observer =
      typeof ResizeObserver !== "undefined" ? new ResizeObserver(updateAnchor) : null;
    observer?.observe(panel);
    return () => {
      window.cancelAnimationFrame(raf);
      window.removeEventListener("resize", updateAnchor);
      observer?.disconnect();
    };
  }, [confirmClearOpen]);

  useCloseWhenIslandFolds(confirmClearOpen, closeConfirmClear);
  useIslandHoverRegion(confirmClearOpen, confirmCardRef, confirmAnchor);

  useEffect(() => {
    if (!confirmClearOpen) return;
    const onMouseDown = (e: MouseEvent) => {
      const target = e.target as Node | null;
      if (confirmCardRef.current && target && !confirmCardRef.current.contains(target)) {
        closeConfirmClear();
      }
    };
    document.addEventListener("mousedown", onMouseDown, true);
    return () => document.removeEventListener("mousedown", onMouseDown, true);
  }, [confirmClearOpen, closeConfirmClear]);

  const previewItem = useMemo(
    () => (previewItemId ? normalizedItems.find((i) => i.id === previewItemId) ?? null : null),
    [previewItemId, normalizedItems]
  );

  const previewIndex = useMemo(() => {
    if (!previewItem) return -1;
    return visibleItems.findIndex((i) => i.id === previewItem.id);
  }, [visibleItems, previewItem]);

  const clearCloseTimer = useCallback(() => {
    if (closeTimerRef.current !== null) {
      window.clearTimeout(closeTimerRef.current);
      closeTimerRef.current = null;
    }
  }, []);

  useEffect(() => clearCloseTimer, [clearCloseTimer]);

  const closePreviewImmediate = useCallback(() => {
    clearCloseTimer();
    setSendMenuOpen(false);
    setPreviewClosing(false);
    setPreviewEntered(false);
    setPreviewSwitching(false);
    setPreviewItemId(null);
  }, [clearCloseTimer]);

  const closePreview = useCallback(() => {
    setSendMenuOpen(false);
    if (!previewItemId) {
      closePreviewImmediate();
      return;
    }
    if (previewClosing) return;
    setPreviewClosing(true);
    clearCloseTimer();
    closeTimerRef.current = window.setTimeout(() => {
      closeTimerRef.current = null;
      closePreviewImmediate();
    }, 155);
  }, [clearCloseTimer, closePreviewImmediate, previewClosing, previewItemId]);

  const openPreview = useCallback(
    (id: string) => {
      clearCloseTimer();
      setPreviewClosing(false);
      setSendMenuOpen(false);
      setPreviewSwitching(false);
      setPreviewEntered(false);
      setPreviewItemId(id);
    },
    [clearCloseTimer]
  );

  useEffect(() => {
    if (!isActive && previewItemId !== null) {
      closePreviewImmediate();
    }
  }, [isActive, previewItemId, closePreviewImmediate]);

  useEffect(() => {
    if (previewItemId && !previewItem) {
      closePreviewImmediate();
    }
  }, [previewItemId, previewItem, closePreviewImmediate]);

  const previewOpen = Boolean(previewItem);
  const hasModalAnchor = Boolean(modalAnchor);

  useEffect(() => {
    if (!previewOpen || !hasModalAnchor || previewClosing) return;
    if (previewEntered) return;
    const outerRaf = window.requestAnimationFrame(() => {
      setPreviewEntered(true);
    });
    return () => {
      window.cancelAnimationFrame(outerRaf);
    };
  }, [previewOpen, hasModalAnchor, previewClosing, previewEntered]);

  useLayoutEffect(() => {
    if (!previewOpen) {
      setModalAnchor(null);
      return;
    }
    const panel = panelRef.current;
    if (!panel) return;
    const updateAnchor = () => {
      const rect = panel.getBoundingClientRect();
      const next = computeShelfPreviewModalLayout({
        panelRect: {
          left: rect.left,
          top: rect.top,
          width: rect.width,
          height: rect.height,
        },
        viewportW: window.innerWidth,
        viewportH: window.innerHeight,
      });
      setModalAnchor((prev) =>
        prev &&
        prev.left === next.left &&
        prev.top === next.top &&
        prev.width === next.width &&
        prev.height === next.height &&
        prev.extended === next.extended
          ? prev
          : next
      );
    };
    updateAnchor();
    const raf = window.requestAnimationFrame(updateAnchor);
    window.addEventListener("resize", updateAnchor);
    const observer =
      typeof ResizeObserver !== "undefined" ? new ResizeObserver(updateAnchor) : null;
    observer?.observe(panel);
    return () => {
      window.cancelAnimationFrame(raf);
      window.removeEventListener("resize", updateAnchor);
      observer?.disconnect();
    };
  }, [previewOpen]);

  useCloseWhenIslandFolds(Boolean(previewItem), closePreviewImmediate);
  useIslandHoverRegion(Boolean(previewItem) && !previewClosing, modalCardRef, modalAnchor);

  const sendMenuPos = useIslandPopover({
    open: Boolean(previewItem) && sendMenuOpen,
    onClose: () => setSendMenuOpen(false),
    containerRef: sendBtnRef,
    menuRef: sendMenuRef,
    measureWidth: () => 132,
    measureHeight: () => (activeWorkspacePath ? 72 : 40),
    minHeight: 40,
    gap: 6,
    margin: 10,
    align: "right",
    captureEscape: false,
    deps: [
      previewItem?.id,
      Boolean(activeWorkspacePath),
      modalAnchor?.top,
      modalAnchor?.left,
    ],
  });

  const batchSendMenuPos = useIslandPopover({
    open: inBatchMode && !previewItem && batchSendMenuOpen,
    onClose: () => setBatchSendMenuOpen(false),
    containerRef: batchSendBtnRef,
    menuRef: batchSendMenuRef,
    measureWidth: () => 132,
    measureHeight: () => (activeWorkspacePath ? 72 : 40),
    minHeight: 40,
    gap: 6,
    margin: 10,
    align: "right",
    captureEscape: false,
    deps: [inBatchMode, Boolean(activeWorkspacePath), selectedIds.length],
  });

  useCloseWhenIslandFolds(batchSendMenuOpen, () => setBatchSendMenuOpen(false));

  useEffect(() => {
    if (!batchSendMenuOpen) return;
    const onMouseDown = (e: MouseEvent) => {
      const target = e.target as Node | null;
      if (
        target &&
        (batchSendBtnRef.current?.contains(target) || batchSendMenuRef.current?.contains(target))
      ) {
        return;
      }
      setBatchSendMenuOpen(false);
    };
    document.addEventListener("mousedown", onMouseDown, true);
    return () => document.removeEventListener("mousedown", onMouseDown, true);
  }, [batchSendMenuOpen]);

  useEffect(() => {
    if (!isActive || previewItem) return;
    const onKeyDown = (e: KeyboardEvent) => {
      const target = e.target as HTMLElement | null;
      const inEditable = Boolean(
        target &&
          (target.tagName === "INPUT" ||
            target.tagName === "TEXTAREA" ||
            target.isContentEditable)
      );
      if (e.key === "Escape") {
        if (batchSendMenuOpen) {
          e.preventDefault();
          e.stopPropagation();
          setBatchSendMenuOpen(false);
          return;
        }
        if (confirmClearOpen) {
          e.preventDefault();
          e.stopPropagation();
          closeConfirmClear();
          return;
        }
        if (inBatchMode) {
          e.preventDefault();
          e.stopPropagation();
          clearSelection();
        }
        return;
      }
      if (inEditable || confirmClearOpen) return;
      const mod = e.ctrlKey || e.metaKey;
      if (mod && e.key.toLowerCase() === "a") {
        if (visibleItems.length > 0) {
          e.preventDefault();
          setSelectedIds(visibleItems.map((it) => it.id));
          setSelectionAnchorId(visibleItems[0].id);
        }
        return;
      }
      if (mod && e.key.toLowerCase() === "c") {
        const hasTextSel = Boolean(window.getSelection()?.toString());
        if (selectedItems.length > 0 && !hasTextSel) {
          e.preventDefault();
          void handleCopySelection();
        }
        return;
      }
      if (e.key === "Delete" && selectedItems.length > 0) {
        e.preventDefault();
        void handleBatchDelete();
        return;
      }
      if ((e.key === "Enter" || e.key === " ") && selectedItems.length > 0) {
        e.preventDefault();
        const openId =
          selectionAnchorId && selectedSet.has(selectionAnchorId)
            ? selectionAnchorId
            : selectedItems[0].id;
        openPreview(openId);
      }
    };
    window.addEventListener("keydown", onKeyDown, true);
    return () => window.removeEventListener("keydown", onKeyDown, true);
  }, [
    isActive,
    previewItem,
    batchSendMenuOpen,
    confirmClearOpen,
    closeConfirmClear,
    inBatchMode,
    clearSelection,
    visibleItems,
    selectedItems,
    selectionAnchorId,
    selectedSet,
    handleCopySelection,
    handleBatchDelete,
    openPreview,
  ]);

  useEffect(() => {
    if (!previewItem) return;
    const onMouseDown = (e: MouseEvent) => {
      const target = e.target as Node | null;
      if (
        target &&
        (modalCardRef.current?.contains(target) || sendMenuRef.current?.contains(target))
      ) {
        return;
      }
      if (modalCardRef.current && target) {
        closePreview();
      }
    };
    document.addEventListener("mousedown", onMouseDown, true);
    return () => document.removeEventListener("mousedown", onMouseDown, true);
  }, [previewItem, closePreview]);

  const stepPreview = useCallback(
    (delta: -1 | 1) => {
      if (visibleItems.length <= 1) return;
      clearCloseTimer();
      setPreviewClosing(false);
      setSendMenuOpen(false);
      const curIdx = previewIndex >= 0 ? previewIndex : 0;
      const nextIdx = (curIdx + delta + visibleItems.length) % visibleItems.length;
      setPreviewSwitching(true);
      setPreviewItemId(visibleItems[nextIdx].id);
      if (bodyScrollRef.current) {
        bodyScrollRef.current.scrollTop = 0;
      }
    },
    [clearCloseTimer, previewIndex, visibleItems]
  );

  useEffect(() => {
    if (!isActive || !previewItem) return;
    const onModalKeyDown = (e: KeyboardEvent) => {
      const target = e.target as HTMLElement | null;
      const inEditable = Boolean(
        target &&
          (target.tagName === "INPUT" ||
            target.tagName === "TEXTAREA" ||
            target.isContentEditable)
      );
      if (e.key === "Escape") {
        e.preventDefault();
        e.stopPropagation();
        if (sendMenuOpen) {
          setSendMenuOpen(false);
          return;
        }
        closePreview();
        return;
      }
      if (!inEditable && (e.ctrlKey || e.metaKey) && e.key.toLowerCase() === "c") {
        const hasTextSel = Boolean(window.getSelection()?.toString());
        if (!hasTextSel) {
          e.preventDefault();
          void handleCopy(previewItem);
        }
        return;
      }
      if (!inEditable && visibleItems.length > 1) {
        if (e.key === "ArrowLeft") {
          e.preventDefault();
          stepPreview(-1);
        } else if (e.key === "ArrowRight") {
          e.preventDefault();
          stepPreview(1);
        }
      }
    };
    window.addEventListener("keydown", onModalKeyDown, true);
    return () => window.removeEventListener("keydown", onModalKeyDown, true);
  }, [isActive, previewItem, visibleItems.length, closePreview, sendMenuOpen, stepPreview]);

  const handleCardClick = useCallback(
    (e: React.MouseEvent, itemId: string) => {
      e.stopPropagation();
      if (suppressClickIdRef.current === itemId) {
        suppressClickIdRef.current = null;
        return;
      }
      handleCardSelect(itemId, {
        ctrlOrMeta: e.ctrlKey || e.metaKey,
        shift: e.shiftKey,
      });
    },
    [handleCardSelect]
  );

  const handleCardDoubleClick = useCallback(
    (e: React.MouseEvent, itemId: string) => {
      e.stopPropagation();
      openPreview(itemId);
    },
    [openPreview]
  );

  return (
    <div
      ref={panelRef}
      className="nova-shelf-panel"
      role="tabpanel"
      id="island-module-panel-shelf"
      aria-labelledby="island-module-tab-shelf"
    >
      {(previewItem || confirmClearOpen) && (
        <div
          className={`nova-shelf-panel-scrim ${
            previewClosing && !confirmClearOpen ? "is-closing" : ""
          }`}
          aria-hidden="true"
          onClick={() => {
            closePreview();
            closeConfirmClear();
          }}
        />
      )}
      <ShelfPreviewModal
        previewItem={previewItem}
        modalAnchor={modalAnchor}
        copiedId={copiedId}
        modalCardRef={modalCardRef}
        previewEntered={previewEntered}
        previewClosing={previewClosing}
        previewSwitching={previewSwitching}
        bodyScrollRef={bodyScrollRef}
        sendBtnRef={sendBtnRef}
        sendMenuOpen={sendMenuOpen}
        visibleCount={visibleItems.length}
        previewIndex={previewIndex}
        onToggleSendMenu={() => setSendMenuOpen((v) => !v)}
        onStepPreview={stepPreview}
        onClose={closePreview}
        onCopy={(item) => void handleCopy(item)}
        onPin={(item) => void handlePin(item)}
        onDelete={(item) => void handleDelete(item)}
      />
      {previewItem && sendMenuOpen && (
        <ShelfSendDropdown
          menuRef={sendMenuRef}
          pos={sendMenuPos}
          activeWorkspacePath={activeWorkspacePath}
          onSelect={(target) => {
            setSendMenuOpen(false);
            closePreview();
            void handleRouteToTarget(previewItem, target);
          }}
        />
      )}
      {!previewItem && inBatchMode && batchSendMenuOpen && (
        <ShelfSendDropdown
          menuRef={batchSendMenuRef}
          pos={batchSendMenuPos}
          activeWorkspacePath={activeWorkspacePath}
          onSelect={(target) => void handleBatchSend(target)}
        />
      )}
      <ShelfConfirmClearModal
        open={confirmClearOpen}
        anchor={confirmAnchor}
        unpinnedVisibleCount={unpinnedVisibleCount}
        filter={filter}
        cardRef={confirmCardRef}
        onCancel={closeConfirmClear}
        onConfirm={() => {
          closeConfirmClear();
          void handleClearUnpinned();
        }}
      />
      {/* Unified Slim Context Bar (always visible & locked at top) */}
      <div className="nova-agents-context-bar nova-shelf-context-bar">
        <div className="nova-topbar-workspace-strip">
          <div className="nova-shelf-cat-pills" role="tablist" aria-label="Shelf filter">
            {UNIFIED_FILTERS.map((f) => (
              <button
                key={f.id}
                type="button"
                role="tab"
                aria-selected={filter === f.id}
                className={`nova-shelf-cat-pill ${filter === f.id ? "is-active" : ""}`}
                onClick={() => setFilter(f.id)}
              >
                <span>{f.label}</span>
                <span className="nova-shelf-pill-count">{filterCounts[f.id]}</span>
              </button>
            ))}
          </div>
        </div>

        <div className="nova-context-actions">
          {hasUnpinnedVisible && (
            <button
              type="button"
              className="nova-icon-btn is-danger"
              title="Clear unpinned items"
              aria-label="Clear unpinned items"
              onClick={(e) => {
                e.currentTarget.blur();
                setConfirmClearOpen(true);
              }}
            >
              <Trash2 size={13} />
            </button>
          )}
        </div>
      </div>

      {errorBanner && (
        <div className="nova-shelf-banner">
          <span>{errorBanner}</span>
          <button type="button" onClick={() => setErrorBanner(null)} aria-label="Dismiss">
            <X size={11} />
          </button>
        </div>
      )}

      {/* Unified Compact Scrollable Stage */}
      {visibleItems.length === 0 ? (
        <div className="nova-shelf-drop-hero">
          <div className="nova-shelf-drop-hero-icon">
            <Upload size={15} />
          </div>
          <div className="nova-shelf-drop-hero-title">
            {filter !== "all" ? "No matching Shelf items" : "Drop files or copy anywhere"}
          </div>
        </div>
      ) : (
        <div
          className="nova-shelf-unified-body"
          onClick={(e) => {
            if (e.target === e.currentTarget && inBatchMode) {
              clearSelection();
            }
          }}
        >
          <div
            className={`nova-shelf-clip-rail ${inBatchMode ? "has-selection" : ""}`}
            onClick={(e) => {
              if (e.target === e.currentTarget && inBatchMode) {
                clearSelection();
              }
            }}
          >
            {visibleItems.map((item) => (
              <ShelfItemCard
                key={item.id}
                item={item}
                isSelected={selectedSet.has(item.id)}
                isDragging={draggingSet.has(item.id)}
                isCopied={copiedId === item.id}
                onPointerDown={handleCardPointerDown}
                onCardClick={handleCardClick}
                onCardDoubleClick={handleCardDoubleClick}
              />
            ))}
          </div>
        </div>
      )}

      {inBatchMode && (() => {
        const single = selectedItems.length === 1 ? selectedItems[0] : null;
        const isCopying =
          copiedId === "batch" || Boolean(single && copiedId === single.id);

        return (
          <div
            className="nova-shelf-batch-bar"
            role="toolbar"
            aria-label="Selected Shelf items"
          >
            <span className="nova-shelf-batch-count">
              <strong>{selectedIds.length}</strong> selected
            </span>
            <span className="nova-shelf-batch-divider" aria-hidden="true" />
            <button
              type="button"
              className={`nova-shelf-batch-pill is-accent ${isCopying ? "is-copied" : ""}`}
              title="Copy (Ctrl+C)"
              onClick={() => void handleCopySelection()}
            >
              {isCopying ? <Check size={11} /> : <Copy size={11} />}
              <span>{isCopying ? "Copied" : "Copy"}</span>
            </button>
            <button
              ref={batchSendBtnRef}
              type="button"
              className={`nova-shelf-batch-pill ${batchSendMenuOpen ? "is-open" : ""}`}
              aria-haspopup="menu"
              aria-expanded={batchSendMenuOpen}
              onClick={() => setBatchSendMenuOpen((v) => !v)}
            >
              <Send size={11} />
              <span>Send</span>
              <ChevronDown size={10} className="nova-shelf-batch-caret" />
            </button>
            <button
              type="button"
              className={`nova-shelf-batch-pill ${allSelectedPinned ? "is-pinned" : ""}`}
              title={allSelectedPinned ? "Unpin selected" : "Pin selected"}
              onClick={() => void handleTogglePinSelection()}
            >
              <Pin size={11} fill={allSelectedPinned ? "currentColor" : "none"} />
              <span>{allSelectedPinned ? "Unpin" : "Pin"}</span>
            </button>
            <button
              type="button"
              className="nova-shelf-batch-pill is-danger"
              title="Delete selected items (Del)"
              aria-label="Delete selected items"
              onClick={() => void handleBatchDelete()}
            >
              <Trash2 size={11} />
              <span>Delete</span>
            </button>
            <span className="nova-shelf-batch-divider" aria-hidden="true" />
            <button
              type="button"
              className="nova-shelf-batch-pill is-muted"
              title="Clear selection (Esc)"
              aria-label="Clear selection"
              onClick={clearSelection}
            >
              <X size={11} />
              <span>Clear</span>
            </button>
          </div>
        );
      })()}
    </div>
  );
};
