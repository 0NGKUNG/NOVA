import type { ShelfItem, ShelfSection } from "../types";

export const SHELF_DROP_FILES_EVENT = "nova:shelf-drop-files";
const SHELF_CACHE_KEY = "nova_shelf_items_cache_v1";
let pendingShelfFiles: File[] = [];
let memoryShelfItems: ShelfItem[] | null = null;

export function enqueuePendingShelfFiles(files: File[]): void {
  if (files.length === 0) return;
  pendingShelfFiles = [...pendingShelfFiles, ...files].slice(0, 8);
}

export function consumePendingShelfFiles(): File[] {
  if (pendingShelfFiles.length === 0) return [];
  const out = pendingShelfFiles;
  pendingShelfFiles = [];
  return out;
}

export type ShelfSmartPeek = {
  kind: "url";
  url: string;
  host: string;
};

export function analyzeClipboardPeek(rawText: string): ShelfSmartPeek | null {
  const text = (rawText || "").trim();
  if (!text) return null;

  if (!text.includes("\n") && /^https?:\/\/[^\s]+$/i.test(text)) {
    try {
      const parsed = new URL(text);
      return {
        kind: "url",
        url: parsed.toString(),
        host: parsed.host,
      };
    } catch {
      return null;
    }
  }

  return null;
}

export function sortShelfItems(items: readonly ShelfItem[]): ShelfItem[] {
  return [...items].sort((a, b) => {
    if (a.pinned !== b.pinned) return a.pinned ? -1 : 1;
    return b.createdAt.localeCompare(a.createdAt);
  });
}

export function filterShelfItems(
  items: readonly ShelfItem[],
  section: ShelfSection,
  query: string
): ShelfItem[] {
  const q = query.trim().toLowerCase();
  const scoped = items.filter((item) => item.section === section);
  const filtered = q
    ? scoped.filter(
        (item) =>
          item.title.toLowerCase().includes(q) ||
          item.preview.toLowerCase().includes(q) ||
          (item.textContent && item.textContent.toLowerCase().includes(q))
      )
    : scoped;
  return sortShelfItems(filtered);
}

export function loadCachedShelfItems(): ShelfItem[] {
  if (memoryShelfItems) {
    return memoryShelfItems;
  }
  try {
    const raw = localStorage.getItem(SHELF_CACHE_KEY);
    if (!raw) return [];
    const parsed = JSON.parse(raw);
    if (Array.isArray(parsed)) {
      memoryShelfItems = parsed;
      return parsed;
    }
    return [];
  } catch {
    return [];
  }
}

export function saveCachedShelfItems(items: readonly ShelfItem[]): void {
  memoryShelfItems = [...items];
  try {
    const compact = items.slice(0, 60).map((it, idx) => ({
      ...it,
      // Keep thumbnails cached for fast opens (higher cap for the first 24 items), omit huge payloads
      dataUrl:
        it.dataUrl && it.dataUrl.length <= (idx < 24 ? 160_000 : 48_000)
          ? it.dataUrl
          : undefined,
      textContent:
        it.textContent && it.textContent.length > 8_000
          ? it.textContent.slice(0, 8_000)
          : it.textContent,
    }));
    localStorage.setItem(SHELF_CACHE_KEY, JSON.stringify(compact));
  } catch {
    // ignore quota errors
  }
}

export type ShelfClipboardCategory = "all" | "text" | "links" | "images";

export type ShelfFileTone = "pdf" | "image" | "code" | "sheet" | "archive" | "media" | "doc";

export interface ShelfFileVisual {
  badge: string;
  tone: ShelfFileTone;
}

export function classifyShelfFileVisual(
  title: string,
  mimeType?: string | null,
  kind?: string
): ShelfFileVisual {
  const clean = (title || "").trim().toLowerCase();
  const extMatch = clean.match(/\.([a-z0-9]+)$/);
  const ext = extMatch ? extMatch[1] : "";
  const mime = (mimeType || "").trim().toLowerCase();

  if (kind === "image" || mime.startsWith("image/") || /^(png|jpe?g|webp|gif|bmp|ico|heic)$/.test(ext)) {
    if (ext !== "svg") {
      return { badge: ext ? ext.toUpperCase().slice(0, 4) : "IMG", tone: "image" };
    }
  }
  if (ext === "pdf" || mime === "application/pdf") {
    return { badge: "PDF", tone: "pdf" };
  }
  if (/^(xlsx?|csv|tsv|ods|numbers)$/.test(ext) || mime.includes("spreadsheet") || mime.includes("excel")) {
    return { badge: ext === "csv" || ext === "tsv" ? ext.toUpperCase() : "XLS", tone: "sheet" };
  }
  if (/^(zip|rar|7z|tar|gz|tgz|bz2|xz)$/.test(ext) || mime.includes("zip") || mime.includes("compressed")) {
    return { badge: ext ? ext.toUpperCase().slice(0, 4) : "ZIP", tone: "archive" };
  }
  if (/^(mp4|mov|webm|mkv|avi|mp3|wav|flac|aac|ogg|m4a)$/.test(ext) || mime.startsWith("video/") || mime.startsWith("audio/")) {
    return { badge: ext ? ext.toUpperCase().slice(0, 4) : "AV", tone: "media" };
  }
  if (/^(ts|tsx|js|jsx|mjs|cjs|rs|py|go|java|kt|cs|cpp|c|h|json|toml|yaml|yml|css|scss|html|svg|sql|sh|ps1|xml|graphql|prisma)$/.test(ext)) {
    return { badge: ext.toUpperCase().slice(0, 4), tone: "code" };
  }
  return { badge: ext ? ext.toUpperCase().slice(0, 4) : "DOC", tone: "doc" };
}

export interface ShelfClipboardCardMeta {
  category: Exclude<ShelfClipboardCategory, "all">;
  label: string;
  tone: "image" | "link" | "text";
}

export function classifyClipboardCard(
  item: ShelfItem,
  peek: ShelfSmartPeek | null
): ShelfClipboardCardMeta {
  if (item.kind === "image") {
    return { category: "images", label: "Image", tone: "image" };
  }
  if (peek?.kind === "url") {
    return { category: "links", label: "Link", tone: "link" };
  }
  return { category: "text", label: "Text", tone: "text" };
}

export function filterClipboardByCategory(
  items: readonly ShelfItem[],
  category: ShelfClipboardCategory,
  query: string
): ShelfItem[] {
  const base = filterShelfItems(items, "clipboard", query);
  if (category === "all") return base;
  return base.filter((item) => {
    const peek =
      item.kind === "text" && item.textContent
        ? analyzeClipboardPeek(item.textContent)
        : null;
    const meta = classifyClipboardCard(item, peek);
    return meta.category === category;
  });
}

function displayFingerprint(item: ShelfItem): string {
  const txt = item.textContent?.trim();
  if (txt) return `text:${txt}`;
  if (item.dataUrl?.trim()) return `data:${item.dataUrl.trim()}`;
  if (item.sizeBytes > 0) {
    return `bin:${item.kind}:${item.sizeBytes}:${item.title.trim().toLowerCase()}`;
  }
  return `hash:${item.contentHash || item.id}`;
}

export function dedupeShelfDisplayItems(items: readonly ShelfItem[]): ShelfItem[] {
  const normalized = items.map((it) =>
    it.section === "file" && it.source === "snip"
      ? { ...it, section: "clipboard" as const }
      : it
  );
  const sorted = sortShelfItems(normalized);
  const fileFps = new Set<string>();
  for (const it of sorted) {
    if (it.section === "file") {
      fileFps.add(displayFingerprint(it));
    }
  }
  const seen = new Set<string>();
  const out: ShelfItem[] = [];
  for (const it of sorted) {
    const fp = displayFingerprint(it);
    if (it.section === "clipboard" && fileFps.has(fp)) {
      continue;
    }
    const key = `${it.section}:${fp}`;
    if (seen.has(key)) continue;
    seen.add(key);
    out.push(it);
  }
  return out;
}

export type ShelfUnifiedCategory = "files" | "text" | "links" | "images";
export type ShelfUnifiedFilter = "all" | ShelfUnifiedCategory;

export function classifyShelfUnifiedCategory(item: ShelfItem): ShelfUnifiedCategory {
  if (item.kind === "image") return "images";
  if (item.kind === "file" || item.section === "file") return "files";
  if (item.kind === "text" && item.textContent && analyzeClipboardPeek(item.textContent)?.kind === "url") {
    return "links";
  }
  return "text";
}

export function countShelfUnifiedFilters(
  items: readonly ShelfItem[]
): Record<ShelfUnifiedFilter, number> {
  const counts: Record<ShelfUnifiedFilter, number> = {
    all: items.length,
    files: 0,
    text: 0,
    links: 0,
    images: 0,
  };
  for (const item of items) {
    counts[classifyShelfUnifiedCategory(item)] += 1;
  }
  return counts;
}

export function filterShelfUnifiedItems(
  items: readonly ShelfItem[],
  filter: ShelfUnifiedFilter,
  query: string
): ShelfItem[] {
  const q = query.trim().toLowerCase();
  const matched = items.filter((item) => {
    if (filter !== "all" && classifyShelfUnifiedCategory(item) !== filter) {
      return false;
    }
    if (!q) return true;
    return (
      item.title.toLowerCase().includes(q) ||
      item.preview.toLowerCase().includes(q) ||
      Boolean(item.textContent && item.textContent.toLowerCase().includes(q)) ||
      Boolean(item.mimeType && item.mimeType.toLowerCase().includes(q))
    );
  });
  return sortShelfItems(matched);
}

export interface ShelfPreviewModalLayoutInput {
  panelRect: {
    left: number;
    top: number;
    width: number;
    height: number;
  };
  viewportW: number;
  viewportH: number;
}

export interface ShelfPreviewModalLayout {
  left: number;
  top: number;
  width: number;
  height: number;
  extended: boolean;
}

const PREVIEW_SIDE_MARGIN = 24;
const PREVIEW_TOP_MARGIN = 12;
const PREVIEW_BOTTOM_MARGIN = 16;
const PREVIEW_PANEL_INSET = 0;
const PREVIEW_SHELF_MAX_BODY_H = 400;
const PREVIEW_SHELF_BAR_H = 38;

/**
 * Computes a single flush Quick-View frame aligned directly inside the Shelf tab
 * underneath the Island topbar across all item types.
 */
export function computeShelfPreviewModalLayout(
  input: ShelfPreviewModalLayoutInput
): ShelfPreviewModalLayout {
  const { panelRect, viewportW, viewportH } = input;
  const safeViewportW = Math.max(360, Math.floor(viewportW || 900));
  const safeViewportH = Math.max(320, Math.floor(viewportH || 690));
  const minTop = Math.max(PREVIEW_TOP_MARGIN, Math.round(panelRect.top + PREVIEW_PANEL_INSET));
  const availableW = Math.max(300, Math.floor(safeViewportW - PREVIEW_SIDE_MARGIN * 2));
  const availableH = Math.max(220, Math.floor(safeViewportH - minTop - PREVIEW_BOTTOM_MARGIN));
  const shelfInnerW = Math.max(
    320,
    Math.round((panelRect.width || safeViewportW) - PREVIEW_PANEL_INSET * 2)
  );
  const shelfMaxTabH = Math.max(
    Math.round(panelRect.height || 0),
    Math.min(PREVIEW_SHELF_MAX_BODY_H, Math.round(safeViewportH * 0.56)) + PREVIEW_SHELF_BAR_H
  );

  const width = Math.min(shelfInnerW, availableW);
  const height = Math.max(220, Math.min(shelfMaxTabH - PREVIEW_PANEL_INSET * 2, availableH));

  const halfW = width / 2;
  const minLeft = PREVIEW_SIDE_MARGIN + halfW;
  const maxLeft = Math.max(minLeft, safeViewportW - PREVIEW_SIDE_MARGIN - halfW);
  const left = Math.round(
    Math.max(minLeft, Math.min(panelRect.left + panelRect.width / 2, maxLeft))
  );
  const maxTop = Math.max(PREVIEW_TOP_MARGIN, safeViewportH - PREVIEW_BOTTOM_MARGIN - height);
  const top = Math.max(PREVIEW_TOP_MARGIN, Math.min(minTop, maxTop));
  const extended = height > Math.round(panelRect.height || 0) + 1;

  return { left, top, width, height, extended };
}

export interface ShelfSelectionState {
  selectedIds: string[];
  anchorId: string | null;
}

export function applyShelfSelectionClick(
  orderedIds: readonly string[],
  current: ShelfSelectionState,
  clickedId: string,
  mods: { ctrlOrMeta?: boolean; shift?: boolean } = {}
): ShelfSelectionState {
  const orderedSet = new Set(orderedIds);
  if (!orderedSet.has(clickedId)) {
    return current;
  }

  if (mods.shift) {
    const anchor =
      (current.anchorId && orderedSet.has(current.anchorId) ? current.anchorId : null) ??
      current.selectedIds.find((id) => orderedSet.has(id)) ??
      clickedId;
    const idxA = orderedIds.indexOf(anchor);
    const idxB = orderedIds.indexOf(clickedId);
    const lo = Math.min(idxA, idxB);
    const hi = Math.max(idxA, idxB);
    const rangeIds = orderedIds.slice(lo, hi + 1);
    const union = new Set<string>([...current.selectedIds, ...rangeIds]);
    return {
      selectedIds: orderedIds.filter((id) => union.has(id)),
      anchorId: anchor,
    };
  }

  const exists = current.selectedIds.includes(clickedId);
  const nextIds = exists
    ? current.selectedIds.filter((id) => id !== clickedId)
    : [...current.selectedIds, clickedId];
  return {
    selectedIds: nextIds,
    anchorId: clickedId,
  };
}

export function resolveShelfDragItemIds(
  selectedIds: readonly string[],
  draggedId: string
): string[] {
  if (selectedIds.includes(draggedId)) {
    return [...selectedIds];
  }
  return [draggedId];
}
