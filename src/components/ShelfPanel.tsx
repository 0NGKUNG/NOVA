import React, {
  useCallback,
  useEffect,
  useId,
  useMemo,
  useRef,
  useState,
} from "react";
import {
  Bot,
  Braces,
  Check,
  ChevronLeft,
  ChevronRight,
  Clipboard,
  Clock,
  Code2,
  Copy,
  ExternalLink,
  Folder,
  FolderOpen,
  Image as ImageIcon,
  KeyRound,
  Link2,
  MessageSquare,
  Palette,
  Pin,
  Plus,
  RefreshCw,
  Search,
  Trash2,
  Upload,
  Wrench,
  X,
} from "lucide-react";
import type { ShelfItem, ShelfSection } from "../types";
import { NOVA_SHELF_UPDATED_EVENT, novaApi } from "../lib/novaClient";
import { formatFileSize, readFilesToAttachments } from "../lib/fileAttachments";
import { withNativeDialog } from "../lib/nativeDialog";
import {
  analyzeClipboardPeek,
  classifyClipboardCard,
  classifyShelfFileVisual,
  consumePendingShelfFiles,
  filterClipboardByCategory,
  filterShelfItems,
  isAbsoluteFilesystemPath,
  loadCachedShelfItems,
  saveCachedShelfItems,
  SHELF_DROP_FILES_EVENT,
  ShelfClipboardCategory,
  ShelfFileTone,
  ShelfSmartPeek,
} from "../lib/shelfStore";
import { TabStage } from "./TabStage";

export interface ShelfPanelProps {
  isActive: boolean;
  activeWorkspacePath?: string;
  onSendToAgents: (payload: { prompt?: string; files?: File[] }) => void;
  onSendToChat: (payload: { prompt?: string; files?: File[] }) => void;
}

const CLIPBOARD_CATEGORIES: ReadonlyArray<{
  id: ShelfClipboardCategory;
  label: string;
}> = [
  { id: "all", label: "All" },
  { id: "text", label: "Text" },
  { id: "links", label: "Links" },
  { id: "images", label: "Images" },
  { id: "dev", label: "Dev" },
];

function formatCompactAge(createdAt: string): string {
  const ts = Date.parse(createdAt);
  if (!Number.isFinite(ts)) return "";
  const sec = Math.max(0, Math.floor((Date.now() - ts) / 1000));
  if (sec < 45) return "now";
  const min = Math.floor(sec / 60);
  if (min < 60) return `${min}m`;
  const hr = Math.floor(min / 60);
  if (hr < 24) return `${hr}h`;
  return `${Math.floor(hr / 24)}d`;
}

function getDomainMonogram(host: string): string {
  const clean = (host || "").trim().replace(/^www\./i, "");
  const first = clean.charAt(0).toUpperCase();
  return /[A-Z0-9]/.test(first) ? first : "L";
}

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

function isAudioFile(title: string, mimeType?: string | null): boolean {
  const mime = (mimeType || "").trim().toLowerCase();
  if (mime.startsWith("audio/")) return true;
  return /\.(mp3|wav|flac|aac|ogg|m4a|opus|wma)$/i.test((title || "").trim());
}

const DOC_PALETTES: Record<
  "pdf" | "sheet" | "code" | "doc",
  {
    pageTop: string;
    pageBottom: string;
    pageStroke: string;
    foldFill: string;
    pillTop: string;
    pillBottom: string;
    pillText: string;
    lineFill: string;
  }
> = {
  pdf: {
    pageTop: "#fce7e7",
    pageBottom: "#f4c7c7",
    pageStroke: "rgba(255, 255, 255, 0.55)",
    foldFill: "#e5a9a9",
    pillTop: "#ef4444",
    pillBottom: "#dc2626",
    pillText: "#ffffff",
    lineFill: "rgba(127, 29, 29, 0.16)",
  },
  sheet: {
    pageTop: "#ecfdf5",
    pageBottom: "#ccf5dc",
    pageStroke: "rgba(255, 255, 255, 0.55)",
    foldFill: "#9ee6bc",
    pillTop: "#22c55e",
    pillBottom: "#16a34a",
    pillText: "#ffffff",
    lineFill: "rgba(20, 83, 45, 0.22)",
  },
  code: {
    pageTop: "#242434",
    pageBottom: "#151520",
    pageStroke: "rgba(255, 255, 255, 0.16)",
    foldFill: "#32324a",
    pillTop: "#8b5cf6",
    pillBottom: "#7c3aed",
    pillText: "#ffffff",
    lineFill: "rgba(255, 255, 255, 0.2)",
  },
  doc: {
    pageTop: "#f8fafc",
    pageBottom: "#e2e8f0",
    pageStroke: "rgba(255, 255, 255, 0.55)",
    foldFill: "#cbd5e1",
    pillTop: "#38bdf8",
    pillBottom: "#0284c7",
    pillText: "#ffffff",
    lineFill: "rgba(30, 41, 59, 0.18)",
  },
};

const FileIconArtwork: React.FC<{
  tone: ShelfFileTone;
  badge: string;
  title: string;
  mimeType?: string | null;
}> = ({ tone, badge, title, mimeType }) => {
  const uid = useId().replace(/:/g, "");
  const gradA = `shelf-ga-${uid}`;
  const gradB = `shelf-gb-${uid}`;

  // 1. Image fallback (no inline dataUrl): Polaroid sunset placeholder
  if (tone === "image") {
    return (
      <div className="nova-shelf-artwork is-tone-image">
        <svg className="nova-shelf-artwork-svg" viewBox="0 0 58 62" fill="none" aria-hidden="true">
          <defs>
            <linearGradient id={gradA} x1="8" y1="8" x2="50" y2="48" gradientUnits="userSpaceOnUse">
              <stop offset="0%" stopColor="#9333ea" />
              <stop offset="55%" stopColor="#ec4899" />
              <stop offset="100%" stopColor="#f59e0b" />
            </linearGradient>
          </defs>
          <rect x="4" y="3" width="50" height="54" rx="8" fill="#f4f3f0" />
          <rect x="9" y="8" width="40" height="38" rx="4" fill={`url(#${gradA})`} />
          <circle cx="29" cy="30" r="6" fill="#fef08a" fillOpacity="0.95" />
          <path d="M9 36h40v6a4 4 0 0 1-4 4H13a4 4 0 0 1-4-4v-6Z" fill="#1e1b4b" fillOpacity="0.82" />
        </svg>
      </div>
    );
  }

  // 2. Media: Vinyl Record Disc (audio) vs Cinema Filmstrip (video)
  if (tone === "media") {
    if (isAudioFile(title, mimeType)) {
      return (
        <div className="nova-shelf-artwork is-tone-media">
          <svg className="nova-shelf-artwork-svg" viewBox="0 0 58 58" fill="none" aria-hidden="true">
            <defs>
              <linearGradient id={gradA} x1="6" y1="6" x2="52" y2="52" gradientUnits="userSpaceOnUse">
                <stop offset="0%" stopColor="#2c2c38" />
                <stop offset="50%" stopColor="#121218" />
                <stop offset="100%" stopColor="#23232e" />
              </linearGradient>
              <linearGradient id={gradB} x1="20" y1="20" x2="38" y2="38" gradientUnits="userSpaceOnUse">
                <stop offset="0%" stopColor="#fb7185" />
                <stop offset="100%" stopColor="#e11d48" />
              </linearGradient>
            </defs>
            <circle cx="29" cy="29" r="26" fill={`url(#${gradA})`} stroke="rgba(255,255,255,0.16)" strokeWidth="1" />
            <circle cx="29" cy="29" r="21" stroke="rgba(255,255,255,0.08)" strokeWidth="0.9" />
            <circle cx="29" cy="29" r="16" stroke="rgba(255,255,255,0.07)" strokeWidth="0.9" />
            <circle cx="29" cy="29" r="10" fill={`url(#${gradB})`} />
            <circle cx="29" cy="29" r="2.8" fill="#121218" />
          </svg>
        </div>
      );
    }

    return (
      <div className="nova-shelf-artwork is-tone-media">
        <svg className="nova-shelf-artwork-svg" viewBox="0 0 64 54" fill="none" aria-hidden="true">
          <defs>
            <linearGradient id={gradA} x1="6" y1="11" x2="58" y2="43" gradientUnits="userSpaceOnUse">
              <stop offset="0%" stopColor="#7c3aed" />
              <stop offset="55%" stopColor="#db2777" />
              <stop offset="100%" stopColor="#f59e0b" />
            </linearGradient>
          </defs>
          <rect x="2" y="3" width="60" height="48" rx="8" fill="#1f1e28" stroke="rgba(255,255,255,0.18)" strokeWidth="1.1" />
          {/* Top & Bottom Filmstrip Sprocket Holes */}
          {[9, 20, 31, 42, 53].map((cx) => (
            <React.Fragment key={cx}>
              <rect x={cx - 2} y="6" width="4" height="2.6" rx="0.9" fill="#d4d4dd" fillOpacity="0.72" />
              <rect x={cx - 2} y="45.4" width="4" height="2.6" rx="0.9" fill="#d4d4dd" fillOpacity="0.72" />
            </React.Fragment>
          ))}
          {/* Center Screen + Play Button */}
          <rect x="6" y="11" width="52" height="32" rx="4" fill={`url(#${gradA})`} />
          <circle cx="32" cy="27" r="9.5" fill="rgba(12, 12, 18, 0.56)" stroke="rgba(255,255,255,0.72)" strokeWidth="1.2" />
          <path d="M29.6 22.8l7 4.2-7 4.2v-8.4Z" fill="#ffffff" />
        </svg>
      </div>
    );
  }

  // 3. Archive / Folder package: Warm golden macOS Folder silhouette
  if (tone === "archive") {
    return (
      <div className="nova-shelf-artwork is-tone-archive">
        <svg className="nova-shelf-artwork-svg" viewBox="0 0 62 52" fill="none" aria-hidden="true">
          <defs>
            <linearGradient id={gradA} x1="31" y1="12" x2="31" y2="49" gradientUnits="userSpaceOnUse">
              <stop offset="0%" stopColor="#fde047" />
              <stop offset="100%" stopColor="#f59e0b" />
            </linearGradient>
          </defs>
          {/* Back tab */}
          <path
            d="M4 10a5 5 0 0 1 5-5h14.2a4 4 0 0 1 3.1 1.5l2.7 3.4A2 2 0 0 0 30.6 10.6H53a5 5 0 0 1 5 5v26a5 5 0 0 1-5 5H9a5 5 0 0 1-5-5V10Z"
            fill="#d97706"
          />
          {/* Front folder cover */}
          <rect
            x="4"
            y="13"
            width="54"
            height="34"
            rx="5.5"
            fill={`url(#${gradA})`}
            stroke="rgba(255,255,255,0.38)"
            strokeWidth="0.9"
          />
          <text
            x="48"
            y="40.5"
            textAnchor="end"
            fill="#78350f"
            fillOpacity="0.82"
            fontSize="7.8"
            fontWeight="800"
            fontFamily="var(--font-mono), monospace"
          >
            {badge}
          </text>
        </svg>
      </div>
    );
  }

  // 4. Document Icons (PDF, Sheet, Code, Doc): Folded corner sheet + neatly inset pill
  const docTone: "pdf" | "sheet" | "code" | "doc" =
    tone === "pdf" || tone === "sheet" || tone === "code" ? tone : "doc";
  const pal = DOC_PALETTES[docTone];

  return (
    <div className={`nova-shelf-artwork is-tone-${docTone}`}>
      <svg className="nova-shelf-artwork-svg" viewBox="0 0 52 62" fill="none" aria-hidden="true">
        <defs>
          <linearGradient id={gradA} x1="8" y1="2" x2="44" y2="58" gradientUnits="userSpaceOnUse">
            <stop offset="0%" stopColor={pal.pageTop} />
            <stop offset="100%" stopColor={pal.pageBottom} />
          </linearGradient>
          <linearGradient id={gradB} x1="11" y1="37" x2="41" y2="51" gradientUnits="userSpaceOnUse">
            <stop offset="0%" stopColor={pal.pillTop} />
            <stop offset="100%" stopColor={pal.pillBottom} />
          </linearGradient>
        </defs>

        <path
          d="M10 3h22l12 12v40a4 4 0 0 1-4 4H10a4 4 0 0 1-4-4V7a4 4 0 0 1 4-4Z"
          fill={`url(#${gradA})`}
          stroke={pal.pageStroke}
          strokeWidth="1"
        />
        <path d="M32 3v9a3 3 0 0 0 3 3h9L32 3Z" fill={pal.foldFill} />

        {docTone === "code" && (
          <>
            <rect x="12" y="13" width="14" height="2.6" rx="1.3" fill="#a78bfa" />
            <rect x="12" y="19" width="22" height="2.6" rx="1.3" fill="#38bdf8" />
            <rect x="16" y="25" width="16" height="2.6" rx="1.3" fill="#4ade80" />
          </>
        )}

        {docTone === "sheet" && (
          <>
            <rect x="12" y="13" width="24" height="15" rx="2" stroke={pal.lineFill} strokeWidth="1.4" />
            <line x1="22" y1="13" x2="22" y2="28" stroke={pal.lineFill} strokeWidth="1.3" />
            <line x1="12" y1="20.5" x2="36" y2="20.5" stroke={pal.lineFill} strokeWidth="1.3" />
          </>
        )}

        {(docTone === "pdf" || docTone === "doc") && (
          <>
            <rect x="12" y="14" width="15" height="2.6" rx="1.3" fill={pal.lineFill} />
            <rect x="12" y="20" width="24" height="2.6" rx="1.3" fill={pal.lineFill} />
            <rect x="12" y="26" width="18" height="2.6" rx="1.3" fill={pal.lineFill} />
          </>
        )}

        {/* Neatly inset badge inside document bounds */}
        <rect x="10" y="37" width="32" height="14" rx="3.5" fill={`url(#${gradB})`} />
        <text
          x="26"
          y="46.8"
          textAnchor="middle"
          fill={pal.pillText}
          fontSize="8.2"
          fontWeight="800"
          fontFamily="var(--font-mono), monospace"
          letterSpacing="0.04em"
        >
          {badge}
        </text>
      </svg>
    </div>
  );
};

export const ShelfPanel: React.FC<ShelfPanelProps> = ({
  isActive,
  activeWorkspacePath,
  onSendToAgents,
  onSendToChat,
}) => {
  const [section, setSection] = useState<ShelfSection>("file");
  const [clipCategory, setClipCategory] = useState<ShelfClipboardCategory>("all");
  const [items, setItems] = useState<ShelfItem[]>(() => loadCachedShelfItems());
  const [query, setQuery] = useState("");
  const [searchOpen, setSearchOpen] = useState(false);
  const [selectedIds, setSelectedIds] = useState<string[]>([]);
  const [loading, setLoading] = useState(false);
  const [copiedId, setCopiedId] = useState<string | null>(null);
  const [errorBanner, setErrorBanner] = useState<string | null>(null);

  const railRef = useRef<HTMLDivElement | null>(null);
  const searchInputRef = useRef<HTMLInputElement | null>(null);
  const [canScrollLeft, setCanScrollLeft] = useState(false);
  const [canScrollRight, setCanScrollRight] = useState(false);

  const inBatchMode = section === "file" && selectedIds.length > 0;

  const refreshShelf = useCallback(async () => {
    setLoading(true);
    try {
      const res = await novaApi.fetchShelfItems();
      if (res.ok && Array.isArray(res.items)) {
        setItems(res.items);
        saveCachedShelfItems(res.items);
      }
    } catch {
      // ignore transient offline errors
    } finally {
      setLoading(false);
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

  // Focus search input cleanly when opened
  useEffect(() => {
    if (searchOpen) {
      const id = window.requestAnimationFrame(() => searchInputRef.current?.focus());
      return () => window.cancelAnimationFrame(id);
    }
  }, [searchOpen]);

  // Keyboard ergonomics: '/' opens search; Escape closes search or exits batch mode without folding Island
  useEffect(() => {
    if (!isActive) return;
    const onKeyDown = (e: KeyboardEvent) => {
      const target = e.target as HTMLElement | null;
      const inEditable = Boolean(
        target &&
          (target.tagName === "INPUT" ||
            target.tagName === "TEXTAREA" ||
            target.isContentEditable)
      );

      if (e.key === "/" && !e.ctrlKey && !e.metaKey && !e.altKey && !inEditable && !inBatchMode) {
        e.preventDefault();
        setSearchOpen(true);
        return;
      }

      if (e.key === "Escape") {
        if (searchOpen || query) {
          e.preventDefault();
          e.stopPropagation();
          setQuery("");
          setSearchOpen(false);
          return;
        }
        if (inBatchMode) {
          e.preventDefault();
          e.stopPropagation();
          setSelectedIds([]);
        }
      }
    };
    window.addEventListener("keydown", onKeyDown, true);
    return () => window.removeEventListener("keydown", onKeyDown, true);
  }, [isActive, searchOpen, query, inBatchMode]);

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
      setSection("file");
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

  const handlePickFiles = async () => {
    const picked = await withNativeDialog(async () => {
      const input = document.createElement("input");
      input.type = "file";
      input.multiple = true;
      return new Promise<File[]>((resolve) => {
        let settled = false;
        const finish = (list: File[]) => {
          if (settled) return;
          settled = true;
          resolve(list);
        };
        input.onchange = () => finish(Array.from(input.files ?? []));
        window.addEventListener("focus", () => setTimeout(() => finish([]), 350), {
          once: true,
        });
        input.click();
      });
    });
    if (picked.length > 0) {
      await ingestFiles(picked);
    }
  };

  const flashCopied = (id: string) => {
    setCopiedId(id);
    window.setTimeout(() => setCopiedId((cur) => (cur === id ? null : cur)), 1300);
  };

  const handleCopy = async (item: ShelfItem) => {
    try {
      const res = await novaApi.shelfCopy(item.id);
      if (res.ok) {
        flashCopied(item.id);
      }
    } catch {
      if (item.textContent) {
        await novaApi.copyToClipboard(item.textContent);
        flashCopied(item.id);
      }
    }
  };

  const handleCopyRaw = async (text: string, id: string) => {
    await novaApi.copyToClipboard(text);
    flashCopied(id);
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
    const res = await novaApi.shelfClear(section);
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

  const clipboardCount = useMemo(
    () => items.filter((i) => i.section === "clipboard").length,
    [items]
  );
  const fileCount = useMemo(
    () => items.filter((i) => i.section === "file").length,
    [items]
  );

  const visibleFiles = useMemo(
    () => filterShelfItems(items, "file", query),
    [items, query]
  );

  const visibleClipboard = useMemo(
    () => filterClipboardByCategory(items, clipCategory, query),
    [items, clipCategory, query]
  );

  const selectedSet = useMemo(() => new Set(selectedIds), [selectedIds]);
  const selectedFileItems = useMemo(
    () => visibleFiles.filter((it) => selectedSet.has(it.id)),
    [visibleFiles, selectedSet]
  );

  useEffect(() => {
    if (section !== "file" && selectedIds.length > 0) {
      setSelectedIds([]);
    }
  }, [section, selectedIds.length]);

  const toggleSelectId = (id: string) => {
    setSelectedIds((prev) =>
      prev.includes(id) ? prev.filter((x) => x !== id) : [...prev, id]
    );
  };

  const handleBatchSend = async (target: "agents" | "chat") => {
    if (selectedFileItems.length === 0) return;
    const files: File[] = [];
    const fallbackPaths: string[] = [];
    for (const it of selectedFileItems) {
      const f = await shelfItemToFile(it);
      if (f) files.push(f);
      else if (it.diskPath) fallbackPaths.push(it.diskPath);
    }
    const prompt =
      fallbackPaths.length > 0
        ? `Inspect attached files:\n${fallbackPaths.map((p) => `- ${p}`).join("\n")}`
        : undefined;
    setSelectedIds([]);
    if (target === "agents") {
      onSendToAgents({ prompt, files: files.length > 0 ? files : undefined });
    } else {
      onSendToChat({ prompt, files: files.length > 0 ? files : undefined });
    }
  };

  const handleBatchCopy = async () => {
    if (selectedIds.length === 0) return;
    const res = await novaApi.shelfCopyMany(selectedIds);
    if (res.ok) {
      flashCopied("batch");
    }
  };

  const handleBatchDelete = async () => {
    if (selectedIds.length === 0) return;
    const toDelete = [...selectedIds];
    setSelectedIds([]);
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
  };

  const updateRailScrollButtons = useCallback(() => {
    const el = railRef.current;
    if (!el) {
      setCanScrollLeft(false);
      setCanScrollRight(false);
      return;
    }
    setCanScrollLeft(el.scrollLeft > 4);
    setCanScrollRight(el.scrollLeft + el.clientWidth < el.scrollWidth - 4);
  }, []);

  useEffect(() => {
    if (section !== "clipboard") return;
    const raf = window.requestAnimationFrame(updateRailScrollButtons);
    return () => window.cancelAnimationFrame(raf);
  }, [section, visibleClipboard.length, updateRailScrollButtons]);

  const scrollRailBy = (delta: number) => {
    railRef.current?.scrollBy({ left: delta, behavior: "smooth" });
  };

  const hasUnpinnedInSection = useMemo(() => {
    const list = section === "file" ? visibleFiles : visibleClipboard;
    return list.some((i) => !i.pinned);
  }, [section, visibleClipboard, visibleFiles]);

  const renderPeekChip = (item: ShelfItem, peek: ShelfSmartPeek) => {
    switch (peek.kind) {
      case "file_line": {
        const resolvedPath = isAbsoluteFilesystemPath(peek.filePath)
          ? peek.filePath
          : activeWorkspacePath
            ? `${activeWorkspacePath.replace(/[\\/]+$/, "")}/${peek.filePath}`
            : peek.filePath;
        if (!isAbsoluteFilesystemPath(peek.filePath) && !activeWorkspacePath) return null;
        return (
          <button
            type="button"
            className="nova-shelf-card-smart-btn"
            onClick={(e) => {
              e.stopPropagation();
              void novaApi.openInEditor(
                resolvedPath,
                peek.line,
                undefined,
                activeWorkspacePath
              );
            }}
          >
            <Code2 size={10} />
            <span>Open IDE</span>
          </button>
        );
      }
      case "json":
        return (
          <button
            type="button"
            className="nova-shelf-card-smart-btn"
            onClick={(e) => {
              e.stopPropagation();
              void handleCopyRaw(peek.pretty, `${item.id}:json`);
            }}
          >
            <Braces size={10} />
            <span>{copiedId === `${item.id}:json` ? "Copied" : "Pretty"}</span>
          </button>
        );
      case "jwt":
        return (
          <button
            type="button"
            className="nova-shelf-card-smart-btn"
            onClick={(e) => {
              e.stopPropagation();
              void handleCopyRaw(peek.prettyPayload, `${item.id}:jwt`);
            }}
          >
            <KeyRound size={10} />
            <span>{copiedId === `${item.id}:jwt` ? "Copied" : "Payload"}</span>
          </button>
        );
      case "timestamp":
        return (
          <button
            type="button"
            className="nova-shelf-card-smart-btn"
            onClick={(e) => {
              e.stopPropagation();
              void handleCopyRaw(peek.isoUtc, `${item.id}:iso`);
            }}
          >
            <Clock size={10} />
            <span>{copiedId === `${item.id}:iso` ? "Copied" : "ISO"}</span>
          </button>
        );
      case "url":
        return (
          <button
            type="button"
            className="nova-shelf-card-smart-btn"
            onClick={(e) => {
              e.stopPropagation();
              void novaApi.openExternalUrl(peek.url);
            }}
          >
            <ExternalLink size={10} />
            <span>Open</span>
          </button>
        );
      case "stack_trace":
        return (
          <button
            type="button"
            className="nova-shelf-card-smart-btn is-warn"
            onClick={(e) => {
              e.stopPropagation();
              onSendToAgents({
                prompt: `Diagnose and fix this error/stack trace:\n\n\`\`\`\n${
                  item.textContent || item.preview
                }\n\`\`\``,
              });
            }}
          >
            <Wrench size={10} />
            <span>Debug</span>
          </button>
        );
      default:
        return null;
    }
  };

  return (
    <div
      className="nova-shelf-panel"
      role="tabpanel"
      id="island-module-panel-shelf"
      aria-labelledby="island-module-tab-shelf"
    >
      {/* Flush Obsidian Context Bar */}
      {inBatchMode ? (
        <div className="nova-agents-context-bar nova-shelf-batch-bar">
          <div className="nova-topbar-workspace-strip">
            <span className="nova-shelf-batch-indicator">
              <span className="nova-shelf-batch-dot" aria-hidden="true" />
              <span>{selectedIds.length} selected</span>
            </span>
            <button
              type="button"
              className="nova-shelf-batch-pill is-subtle"
              onClick={() => {
                if (selectedIds.length === visibleFiles.length) {
                  setSelectedIds([]);
                } else {
                  setSelectedIds(visibleFiles.map((f) => f.id));
                }
              }}
            >
              {selectedIds.length === visibleFiles.length ? "Deselect all" : "Select all"}
            </button>
          </div>

          <div className="nova-context-actions">
            {activeWorkspacePath && (
              <button
                type="button"
                className="nova-shelf-batch-pill"
                onClick={() => void handleBatchSend("agents")}
              >
                <Bot size={11} />
                <span>Agents</span>
              </button>
            )}
            <button
              type="button"
              className="nova-shelf-batch-pill"
              onClick={() => void handleBatchSend("chat")}
            >
              <MessageSquare size={11} />
              <span>Chat</span>
            </button>
            <button
              type="button"
              className="nova-shelf-batch-pill"
              onClick={() => void handleBatchCopy()}
            >
              {copiedId === "batch" ? <Check size={11} /> : <Copy size={11} />}
              <span>{copiedId === "batch" ? "Copied" : "Copy"}</span>
            </button>
            <button
              type="button"
              className="nova-icon-btn is-danger"
              title="Delete selected files"
              aria-label="Delete selected files"
              onClick={() => void handleBatchDelete()}
            >
              <Trash2 size={13} />
            </button>
            <button
              type="button"
              className="nova-shelf-batch-done"
              onClick={() => setSelectedIds([])}
            >
              Done
            </button>
          </div>
        </div>
      ) : (
        <div className="nova-agents-context-bar nova-shelf-context-bar">
          <div className="nova-topbar-workspace-strip">
            <div className="nova-shelf-seg" role="tablist" aria-label="Shelf sections">
              <button
                type="button"
                role="tab"
                aria-selected={section === "file"}
                className={`nova-shelf-seg-btn ${section === "file" ? "is-active" : ""}`}
                onClick={() => setSection("file")}
              >
                <Folder size={12} />
                <span>Files</span>
                {fileCount > 0 && <span className="nova-shelf-seg-count">{fileCount}</span>}
              </button>
              <button
                type="button"
                role="tab"
                aria-selected={section === "clipboard"}
                className={`nova-shelf-seg-btn ${section === "clipboard" ? "is-active" : ""}`}
                onClick={() => setSection("clipboard")}
              >
                <Clipboard size={12} />
                <span>Clipboard</span>
                {clipboardCount > 0 && (
                  <span className="nova-shelf-seg-count">{clipboardCount}</span>
                )}
              </button>
            </div>

            {section === "clipboard" && !searchOpen && (
              <>
                <span className="nova-unified-divider" aria-hidden="true" />
                <div className="nova-shelf-cat-pills" role="tablist" aria-label="Clipboard type">
                  {CLIPBOARD_CATEGORIES.map((cat) => (
                    <button
                      key={cat.id}
                      type="button"
                      role="tab"
                      aria-selected={clipCategory === cat.id}
                      className={`nova-shelf-cat-pill ${
                        clipCategory === cat.id ? "is-active" : ""
                      }`}
                      onClick={() => setClipCategory(cat.id)}
                    >
                      {cat.label}
                    </button>
                  ))}
                </div>
              </>
            )}
          </div>

          <div className="nova-context-actions">
            {searchOpen || query ? (
              <div className="nova-shelf-search-pill">
                <Search size={12} />
                <input
                  ref={searchInputRef}
                  type="text"
                  className="nova-shelf-search-input"
                  placeholder={section === "clipboard" ? "Filter clipboard…" : "Filter files…"}
                  value={query}
                  onChange={(e) => setQuery(e.target.value)}
                />
                <button
                  type="button"
                  className="nova-shelf-search-clear"
                  aria-label="Close filter"
                  onClick={() => {
                    setQuery("");
                    setSearchOpen(false);
                  }}
                >
                  <X size={11} />
                </button>
              </div>
            ) : (
              <button
                type="button"
                className="nova-icon-btn"
                title="Filter (/)"
                aria-label="Filter items"
                onClick={() => setSearchOpen(true)}
              >
                <Search size={13} />
              </button>
            )}

            {section === "file" && (
              <button
                type="button"
                className="nova-shelf-add-btn"
                title="Add files to Shelf"
                onClick={() => void handlePickFiles()}
              >
                <Plus size={12} />
                <span>Add</span>
              </button>
            )}

            {hasUnpinnedInSection && (
              <button
                type="button"
                className="nova-icon-btn"
                title="Clear unpinned items"
                aria-label="Clear unpinned items"
                onClick={() => void handleClearUnpinned()}
              >
                <Trash2 size={13} />
              </button>
            )}
            <button
              type="button"
              className="nova-icon-btn"
              title="Refresh Shelf"
              aria-label="Refresh Shelf"
              onClick={() => void refreshShelf()}
            >
              <RefreshCw size={13} className={loading ? "spinning" : ""} />
            </button>
          </div>
        </div>
      )}

      {errorBanner && (
        <div className="nova-shelf-banner">
          <span>{errorBanner}</span>
          <button type="button" onClick={() => setErrorBanner(null)} aria-label="Dismiss">
            <X size={11} />
          </button>
        </div>
      )}

      <TabStage stageKey={section} className="nova-shelf-stage">
        {section === "file" ? (
          visibleFiles.length === 0 ? (
            <div className="nova-shelf-drop-hero">
              <div className="nova-shelf-drop-hero-icon">
                <Upload size={17} />
              </div>
              <div className="nova-shelf-drop-hero-title">
                {query ? "No matching files" : "Drop files anywhere on the Island"}
              </div>
              <div className="nova-shelf-drop-hero-sub">
                {query
                  ? `Nothing on your shelf matches "${query}".`
                  : "Hold screenshots, PDFs, code & archives — click to copy or tick to send."}
              </div>
              {query ? (
                <button
                  type="button"
                  className="nova-shelf-secondary-btn"
                  onClick={() => {
                    setQuery("");
                    setSearchOpen(false);
                  }}
                >
                  Clear filter
                </button>
              ) : (
                <button
                  type="button"
                  className="nova-shelf-primary-btn"
                  onClick={() => void handlePickFiles()}
                >
                  <Plus size={12} />
                  <span>Browse files</span>
                </button>
              )}
            </div>
          ) : (
            <div className="nova-shelf-file-grid-wrap">
              <div className="nova-shelf-file-grid">
                {visibleFiles.map((item) => {
                  const visual = classifyShelfFileVisual(item.title, item.mimeType, item.kind);
                  const isSelected = selectedSet.has(item.id);
                  const isCopied = copiedId === item.id;

                  return (
                    <div
                      key={item.id}
                      className={`nova-shelf-file-tile ${isSelected ? "is-selected" : ""} ${
                        item.pinned ? "is-pinned" : ""
                      }`}
                      onClick={(e) => {
                        if (e.ctrlKey || e.metaKey || selectedIds.length > 0) {
                          toggleSelectId(item.id);
                        } else {
                          void handleCopy(item);
                        }
                      }}
                      onDoubleClick={() => {
                        if (item.diskPath) {
                          void novaApi.shelfReveal(item.id);
                        }
                      }}
                    >
                      <div className="nova-shelf-tile-stage">
                        {item.kind === "image" && item.dataUrl ? (
                          <div className="nova-shelf-photo-frame">
                            <img
                              className="nova-shelf-tile-img"
                              src={item.dataUrl}
                              alt={item.title}
                            />
                          </div>
                        ) : (
                          <FileIconArtwork
                            tone={visual.tone}
                            badge={visual.badge}
                            title={item.title}
                            mimeType={item.mimeType}
                          />
                        )}

                        <button
                          type="button"
                          className={`nova-shelf-tile-check ${isSelected ? "is-checked" : ""} ${
                            selectedIds.length > 0 ? "is-visible" : ""
                          }`}
                          title={isSelected ? "Deselect file" : "Select file"}
                          aria-label={isSelected ? `Deselect ${item.title}` : `Select ${item.title}`}
                          aria-pressed={isSelected}
                          onClick={(e) => {
                            e.stopPropagation();
                            toggleSelectId(item.id);
                          }}
                        >
                          {isSelected && <Check size={10} strokeWidth={2.8} />}
                        </button>

                        {item.pinned && (
                          <span className="nova-shelf-tile-pin-mark" title="Pinned">
                            <Pin size={9} />
                          </span>
                        )}

                        {isCopied && (
                          <div className="nova-shelf-copied-overlay">
                            <Check size={14} />
                            <span>Copied</span>
                          </div>
                        )}

                        {!inBatchMode && (
                          <div
                            className="nova-shelf-tile-dock"
                            onClick={(e) => e.stopPropagation()}
                          >
                            <button
                              type="button"
                              className={`nova-shelf-dock-btn ${item.pinned ? "is-pinned" : ""}`}
                              title={item.pinned ? "Unpin" : "Pin"}
                              onClick={() => void handlePin(item)}
                            >
                              <Pin size={10} />
                            </button>
                            {activeWorkspacePath && (
                              <button
                                type="button"
                                className="nova-shelf-dock-btn"
                                title="Send to Agents"
                                onClick={() => void handleRouteToTarget(item, "agents")}
                              >
                                <Bot size={10} />
                              </button>
                            )}
                            <button
                              type="button"
                              className="nova-shelf-dock-btn"
                              title="Send to Chat"
                              onClick={() => void handleRouteToTarget(item, "chat")}
                            >
                              <MessageSquare size={10} />
                            </button>
                            {item.diskPath && (
                              <button
                                type="button"
                                className="nova-shelf-dock-btn"
                                title="Reveal in Explorer"
                                onClick={() => void novaApi.shelfReveal(item.id)}
                              >
                                <FolderOpen size={10} />
                              </button>
                            )}
                            <button
                              type="button"
                              className="nova-shelf-dock-btn is-danger"
                              title="Delete"
                              onClick={() => void handleDelete(item)}
                            >
                              <Trash2 size={10} />
                            </button>
                          </div>
                        )}
                      </div>

                      <div className="nova-shelf-tile-caption">
                        <div className="nova-shelf-tile-name" title={item.title}>
                          {item.title}
                        </div>
                        <div className="nova-shelf-tile-meta">
                          {item.sizeBytes > 0 ? formatFileSize(item.sizeBytes) : visual.badge}
                          {" · "}
                          {formatCompactAge(item.createdAt) || "now"}
                        </div>
                      </div>
                    </div>
                  );
                })}
              </div>
            </div>
          )
        ) : visibleClipboard.length === 0 ? (
          <div className="nova-shelf-clip-empty">
            <Clipboard size={18} className="nova-shelf-clip-empty-ico" />
            <div className="nova-shelf-drop-hero-title">
              {query || clipCategory !== "all"
                ? "No matching clipboard entries"
                : "Your clipboard stream is ready"}
            </div>
            <div className="nova-shelf-drop-hero-sub">
              {query || clipCategory !== "all"
                ? "Try switching category or clearing your filter."
                : "Copy text, links, code, colors, or images anywhere — NOVA captures them automatically."}
            </div>
            {(query || clipCategory !== "all") && (
              <button
                type="button"
                className="nova-shelf-secondary-btn"
                onClick={() => {
                  setQuery("");
                  setSearchOpen(false);
                  setClipCategory("all");
                }}
              >
                Reset filters
              </button>
            )}
          </div>
        ) : (
          <div className="nova-shelf-clip-rail-wrap">
            {canScrollLeft && (
              <>
                <div className="nova-shelf-rail-fade is-left" aria-hidden="true" />
                <button
                  type="button"
                  className="nova-shelf-rail-nav is-left"
                  aria-label="Scroll clipboard left"
                  onClick={() => scrollRailBy(-246)}
                >
                  <ChevronLeft size={14} />
                </button>
              </>
            )}

            <div
              ref={railRef}
              className="nova-shelf-clip-rail"
              onScroll={updateRailScrollButtons}
              onWheel={(e) => {
                const el = railRef.current;
                if (!el || Math.abs(e.deltaY) <= Math.abs(e.deltaX)) return;
                if (el.scrollWidth > el.clientWidth) {
                  el.scrollLeft += e.deltaY;
                }
              }}
            >
              {visibleClipboard.map((item) => {
                const peek =
                  item.kind === "text" && item.textContent
                    ? analyzeClipboardPeek(item.textContent)
                    : null;
                const meta = classifyClipboardCard(item, peek);
                const isCopied = copiedId === item.id;
                const age = formatCompactAge(item.createdAt) || "now";
                const footerMetric =
                  item.kind === "image"
                    ? formatFileSize(item.sizeBytes)
                    : peek?.kind === "json"
                      ? peek.keysOrLength
                      : peek?.kind === "jwt"
                        ? peek.expired
                          ? "Expired JWT"
                          : "Valid JWT"
                        : peek?.kind === "timestamp"
                          ? "Unix time"
                          : `${(item.textContent || item.preview).length} chars`;

                return (
                  <div
                    key={item.id}
                    className={`nova-shelf-clip-card is-tone-${meta.tone} ${
                      item.pinned ? "is-pinned" : ""
                    }`}
                    onClick={() => void handleCopy(item)}
                  >
                    {/* Borderless Top Bar */}
                    <div className="nova-shelf-card-head">
                      <div className={`nova-shelf-card-type is-tone-${meta.tone}`}>
                        {meta.tone === "image" ? (
                          <ImageIcon size={11} />
                        ) : meta.tone === "link" ? (
                          <Link2 size={11} />
                        ) : peek?.kind === "color" ? (
                          <Palette size={11} />
                        ) : meta.tone === "dev" || meta.tone === "warn" ? (
                          <Code2 size={11} />
                        ) : (
                          <Clipboard size={11} />
                        )}
                        <span>{meta.label}</span>
                      </div>
                      <div className="nova-shelf-card-head-right">
                        <span className="nova-shelf-card-age">{age}</span>
                        <button
                          type="button"
                          className={`nova-shelf-card-pin ${item.pinned ? "is-pinned" : ""}`}
                          title={item.pinned ? "Unpin" : "Pin"}
                          onClick={(e) => {
                            e.stopPropagation();
                            void handlePin(item);
                          }}
                        >
                          <Pin size={10} />
                        </button>
                      </div>
                    </div>

                    {/* Rich Visual Body */}
                    <div className="nova-shelf-card-body">
                      {item.kind === "image" && item.dataUrl ? (
                        <div className="nova-shelf-card-img-wrap">
                          <img src={item.dataUrl} alt={item.title} />
                          <span className="nova-shelf-card-img-badge">
                            {formatFileSize(item.sizeBytes)}
                          </span>
                        </div>
                      ) : peek?.kind === "color" ? (
                        <div className="nova-shelf-card-color-wrap">
                          <div
                            className="nova-shelf-card-swatch-banner"
                            style={{ backgroundColor: peek.cssColor }}
                          />
                          <div className="nova-shelf-card-color-chips">
                            <button
                              type="button"
                              className="nova-shelf-card-smart-btn"
                              onClick={(e) => {
                                e.stopPropagation();
                                void handleCopyRaw(peek.hex, `${item.id}:hex`);
                              }}
                            >
                              {copiedId === `${item.id}:hex` ? "Copied" : peek.hex}
                            </button>
                            <button
                              type="button"
                              className="nova-shelf-card-smart-btn"
                              onClick={(e) => {
                                e.stopPropagation();
                                void handleCopyRaw(peek.rgb, `${item.id}:rgb`);
                              }}
                            >
                              {copiedId === `${item.id}:rgb` ? "Copied" : peek.rgb}
                            </button>
                          </div>
                        </div>
                      ) : peek?.kind === "url" ? (
                        <div className="nova-shelf-card-link-wrap">
                          <div className="nova-shelf-card-link-head">
                            <span className="nova-shelf-card-link-monogram" aria-hidden="true">
                              {getDomainMonogram(peek.host)}
                            </span>
                            <div className="nova-shelf-card-link-host">{peek.host}</div>
                          </div>
                          <div className="nova-shelf-card-link-url">{peek.url}</div>
                        </div>
                      ) : peek &&
                        (peek.kind === "json" ||
                          peek.kind === "jwt" ||
                          peek.kind === "file_line" ||
                          peek.kind === "stack_trace" ||
                          peek.kind === "timestamp") ? (
                        <div className="nova-shelf-card-code-box">
                          {peek.kind === "timestamp"
                            ? `${peek.localFormatted}\n${peek.isoUtc}`
                            : peek.kind === "jwt"
                              ? `${peek.summary}\n${peek.prettyPayload}`
                              : item.textContent || item.preview}
                        </div>
                      ) : (
                        <div className="nova-shelf-card-text">
                          {item.textContent || item.preview}
                        </div>
                      )}

                      {isCopied && (
                        <div className="nova-shelf-copied-overlay">
                          <Check size={14} />
                          <span>Copied</span>
                        </div>
                      )}
                    </div>

                    {/* Quiet Resting Footer with Hover-Revealed Routing Actions */}
                    <div
                      className="nova-shelf-card-foot"
                      onClick={(e) => e.stopPropagation()}
                    >
                      <span className="nova-shelf-card-metric">{footerMetric}</span>
                      <div className="nova-shelf-card-actions">
                        {peek && peek.kind !== "color" && renderPeekChip(item, peek)}
                        <div className="nova-shelf-card-hover-acts">
                          {activeWorkspacePath && (
                            <button
                              type="button"
                              className="nova-shelf-card-act"
                              title="Send to Agents"
                              aria-label="Send to Agents"
                              onClick={() => void handleRouteToTarget(item, "agents")}
                            >
                              <Bot size={11} />
                            </button>
                          )}
                          <button
                            type="button"
                            className="nova-shelf-card-act"
                            title="Send to Chat"
                            aria-label="Send to Chat"
                            onClick={() => void handleRouteToTarget(item, "chat")}
                          >
                            <MessageSquare size={11} />
                          </button>
                          <button
                            type="button"
                            className="nova-shelf-card-act is-danger"
                            title="Delete"
                            aria-label="Delete item"
                            onClick={() => void handleDelete(item)}
                          >
                            <Trash2 size={11} />
                          </button>
                        </div>
                      </div>
                    </div>
                  </div>
                );
              })}
            </div>

            {canScrollRight && (
              <>
                <div className="nova-shelf-rail-fade is-right" aria-hidden="true" />
                <button
                  type="button"
                  className="nova-shelf-rail-nav is-right"
                  aria-label="Scroll clipboard right"
                  onClick={() => scrollRailBy(246)}
                >
                  <ChevronRight size={14} />
                </button>
              </>
            )}
          </div>
        )}
      </TabStage>
    </div>
  );
};
