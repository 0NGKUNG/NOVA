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

export type ShelfSmartPeek =
  | {
      kind: "file_line";
      filePath: string;
      line: number;
      col?: number;
      label: string;
    }
  | {
      kind: "jwt";
      headerAlg?: string;
      subject?: string;
      expiresAtIso?: string;
      expired?: boolean;
      summary: string;
      prettyPayload: string;
    }
  | {
      kind: "timestamp";
      unixMs: number;
      localFormatted: string;
      isoUtc: string;
    }
  | {
      kind: "color";
      cssColor: string;
      hex: string;
      rgb: string;
    }
  | {
      kind: "json";
      keysOrLength: string;
      pretty: string;
    }
  | {
      kind: "url";
      url: string;
      host: string;
    }
  | {
      kind: "stack_trace";
      headline: string;
      fileRef?: { filePath: string; line: number };
    };

function decodeBase64UrlToUtf8(input: string): string | null {
  try {
    let norm = input.replace(/-/g, "+").replace(/_/g, "/");
    while (norm.length % 4 !== 0) {
      norm += "=";
    }
    if (typeof atob !== "function") {
      return null;
    }
    const bin = atob(norm);
    const bytes = Uint8Array.from(bin, (c) => c.charCodeAt(0));
    return new TextDecoder().decode(bytes);
  } catch {
    return null;
  }
}

function parseHexToRgb(hexInput: string): { hex: string; rgb: string } | null {
  const raw = hexInput.trim();
  if (!/^#([0-9a-fA-F]{3}|[0-9a-fA-F]{6}|[0-9a-fA-F]{8})$/.test(raw)) {
    return null;
  }
  let hex6 = raw.slice(1);
  if (hex6.length === 3) {
    hex6 = hex6
      .split("")
      .map((c) => c + c)
      .join("");
  } else if (hex6.length === 8) {
    hex6 = hex6.slice(0, 6);
  }
  const r = parseInt(hex6.slice(0, 2), 16);
  const g = parseInt(hex6.slice(2, 4), 16);
  const b = parseInt(hex6.slice(4, 6), 16);
  return {
    hex: `#${hex6.toLowerCase()}`,
    rgb: `rgb(${r}, ${g}, ${b})`,
  };
}

function extractFileLineRef(text: string): { filePath: string; line: number; col?: number } | null {
  // Matches Windows paths (C:\a\b.ts:12:4) or relative src/a/b.tsx:45 or main.rs:88
  const m = text.match(
    /((?:[A-Za-z]:[\\/]|[./\\])?(?:[\w.-]+[\\/])*[\w.-]+\.(?:ts|tsx|js|jsx|mjs|cjs|rs|py|go|java|kt|cs|cpp|c|h|css|scss|json|toml|yaml|yml|md|sql|ps1|sh)):(\d+)(?::(\d+))?/i
  );
  if (!m) return null;
  const line = Number(m[2]);
  if (!Number.isFinite(line) || line <= 0) return null;
  const col = m[3] ? Number(m[3]) : undefined;
  return {
    filePath: m[1],
    line,
    col: col && Number.isFinite(col) ? col : undefined,
  };
}

export function analyzeClipboardPeek(rawText: string): ShelfSmartPeek | null {
  const text = (rawText || "").trim();
  if (!text) return null;

  // 1. Hex or rgb() color swatch (single line)
  if (!text.includes("\n") && text.length <= 40) {
    const hexParsed = parseHexToRgb(text);
    if (hexParsed) {
      return {
        kind: "color",
        cssColor: text,
        hex: hexParsed.hex,
        rgb: hexParsed.rgb,
      };
    }
    const rgbMatch = text.match(
      /^rgba?\(\s*(\d{1,3})\s*,\s*(\d{1,3})\s*,\s*(\d{1,3})(?:\s*,\s*[\d.]+)?\s*\)$/i
    );
    if (rgbMatch) {
      const r = Math.min(255, Number(rgbMatch[1]));
      const g = Math.min(255, Number(rgbMatch[2]));
      const b = Math.min(255, Number(rgbMatch[3]));
      const toHex = (n: number) => n.toString(16).padStart(2, "0");
      return {
        kind: "color",
        cssColor: text,
        hex: `#${toHex(r)}${toHex(g)}${toHex(b)}`,
        rgb: `rgb(${r}, ${g}, ${b})`,
      };
    }
  }

  // 2. JWT token (eyJ...)
  if (!text.includes("\n") && /^[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]*$/.test(text)) {
    const [hdrB64, payB64] = text.split(".");
    const hdrRaw = decodeBase64UrlToUtf8(hdrB64);
    const payRaw = decodeBase64UrlToUtf8(payB64);
    if (hdrRaw && payRaw) {
      try {
        const hdr = JSON.parse(hdrRaw) as Record<string, unknown>;
        const pay = JSON.parse(payRaw) as Record<string, unknown>;
        const expSec = typeof pay.exp === "number" ? pay.exp : undefined;
        const expiresAtIso = expSec ? new Date(expSec * 1000).toISOString() : undefined;
        const expired = expSec ? expSec * 1000 < Date.now() : undefined;
        const parts: string[] = [];
        if (typeof hdr.alg === "string") parts.push(hdr.alg);
        if (typeof pay.sub === "string") parts.push(`sub:${pay.sub}`);
        if (expiresAtIso) parts.push(expired ? "expired" : `exp ${expiresAtIso.slice(0, 16).replace("T", " ")}Z`);
        return {
          kind: "jwt",
          headerAlg: typeof hdr.alg === "string" ? hdr.alg : undefined,
          subject: typeof pay.sub === "string" ? pay.sub : undefined,
          expiresAtIso,
          expired,
          summary: parts.length > 0 ? parts.join(" · ") : "Valid JWT payload",
          prettyPayload: JSON.stringify(pay, null, 2),
        };
      } catch {
        // fall through
      }
    }
  }

  // 3. Unix timestamp (10-digit seconds or 13-digit ms between 2000 and 2100)
  if (/^\d{10}$/.test(text) || /^\d{13}$/.test(text)) {
    const num = Number(text);
    const unixMs = text.length === 10 ? num * 1000 : num;
    if (unixMs >= 946_684_800_000 && unixMs <= 4_102_444_800_000) {
      const d = new Date(unixMs);
      const isoUtc = d.toISOString();
      const localFormatted = d.toLocaleString(undefined, {
        year: "numeric",
        month: "short",
        day: "numeric",
        hour: "2-digit",
        minute: "2-digit",
        second: "2-digit",
      });
      return {
        kind: "timestamp",
        unixMs,
        localFormatted,
        isoUtc,
      };
    }
  }

  // 4. URL
  if (!text.includes("\n") && /^https?:\/\/[^\s]+$/i.test(text)) {
    try {
      const parsed = new URL(text);
      return {
        kind: "url",
        url: parsed.toString(),
        host: parsed.host,
      };
    } catch {
      // fall through
    }
  }

  // 5. JSON object/array
  if (
    (text.startsWith("{") && text.endsWith("}")) ||
    (text.startsWith("[") && text.endsWith("]"))
  ) {
    try {
      const parsed = JSON.parse(text) as unknown;
      if (parsed && typeof parsed === "object") {
        const keysOrLength = Array.isArray(parsed)
          ? `${parsed.length} item${parsed.length === 1 ? "" : "s"}`
          : `${Object.keys(parsed).length} key${Object.keys(parsed).length === 1 ? "" : "s"}`;
        return {
          kind: "json",
          keysOrLength,
          pretty: JSON.stringify(parsed, null, 2),
        };
      }
    } catch {
      // fall through
    }
  }

  // 6. Stack trace (multi-line error + file ref) vs single file:line
  const fileRef = extractFileLineRef(text);
  const looksLikeStack =
    text.includes("\n") &&
    (/(?:error|exception|traceback|panicked at|at\s+[^\n]+:\d+)/i.test(text) ||
      Boolean(fileRef));
  if (looksLikeStack) {
    const firstLine =
      text
        .split(/\r?\n/)
        .map((l) => l.trim())
        .find(Boolean) ?? "Stack trace";
    return {
      kind: "stack_trace",
      headline: firstLine.slice(0, 90),
      fileRef: fileRef ?? undefined,
    };
  }

  if (fileRef) {
    return {
      kind: "file_line",
      filePath: fileRef.filePath,
      line: fileRef.line,
      col: fileRef.col,
      label: `${fileRef.filePath}:${fileRef.line}${fileRef.col ? `:${fileRef.col}` : ""}`,
    };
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
    const compact = items.slice(0, 60).map((it) => ({
      ...it,
      // Keep small thumbnails (<48KB), omit oversized inline base64 from localStorage cache
      dataUrl: it.dataUrl && it.dataUrl.length <= 48_000 ? it.dataUrl : undefined,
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

export function isAbsoluteFilesystemPath(p: string): boolean {
  return /^[A-Za-z]:[\\/]/.test(p) || p.startsWith("/");
}

export type ShelfClipboardCategory = "all" | "text" | "links" | "images" | "dev";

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
  tone: "image" | "link" | "dev" | "warn" | "text";
}

export function classifyClipboardCard(
  item: ShelfItem,
  peek: ShelfSmartPeek | null
): ShelfClipboardCardMeta {
  if (item.kind === "image") {
    return { category: "images", label: "Image", tone: "image" };
  }
  if (peek) {
    switch (peek.kind) {
      case "url":
        return { category: "links", label: "Link", tone: "link" };
      case "json":
        return { category: "dev", label: "JSON", tone: "dev" };
      case "jwt":
        return { category: "dev", label: "JWT", tone: peek.expired ? "warn" : "dev" };
      case "color":
        return { category: "dev", label: "Color", tone: "dev" };
      case "timestamp":
        return { category: "dev", label: "Time", tone: "dev" };
      case "file_line":
        return { category: "dev", label: "File", tone: "dev" };
      case "stack_trace":
        return { category: "dev", label: "Stack", tone: "warn" };
    }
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
