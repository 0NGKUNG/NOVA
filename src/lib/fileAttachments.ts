export type AttachedFileKind = "image" | "text" | "file";

export interface AttachedFileItem {
  id: string;
  name: string;
  kind: AttachedFileKind;
  mimeType: string;
  size: number;
  dataUrl: string;
  textContent?: string;
  truncated?: boolean;
}

export const MAX_ATTACHED_FILES = 8;
export const MAX_IMAGE_BYTES = 20 * 1024 * 1024;
export const MAX_FILE_BYTES = 20 * 1024 * 1024;
export const MAX_TEXT_READ_BYTES = 1024 * 1024;
export const MAX_TEXT_CHARS = 48_000;
export const AGENT_DROP_FILES_EVENT = "nova:agent-drop-files";
export const CHAT_DROP_FILES_EVENT = "nova:chat-drop-files";

const pendingDroppedFiles: { agents: File[]; chat: File[] } = {
  agents: [],
  chat: [],
};

export function enqueuePendingDroppedFiles(target: "agents" | "chat", files: File[]): void {
  if (files.length === 0) return;
  pendingDroppedFiles[target] = [...pendingDroppedFiles[target], ...files].slice(
    0,
    MAX_ATTACHED_FILES
  );
}

export function consumePendingDroppedFiles(target: "agents" | "chat"): File[] {
  const out = pendingDroppedFiles[target];
  if (out.length === 0) return [];
  pendingDroppedFiles[target] = [];
  return out;
}

const IMAGE_EXT_RE = /\.(png|jpe?g|webp|gif|bmp)$/i;
const TEXT_EXT_RE =
  /\.(txt|md|mdx|markdown|json|jsonc|jsonl|ya?ml|toml|ini|conf|cfg|env|properties|ts|tsx|js|jsx|mjs|cjs|mts|cts|rs|py|pyw|go|java|kt|kts|c|h|cc|cpp|hpp|cs|swift|rb|php|lua|r|sql|sh|bash|zsh|fish|ps1|psm1|bat|cmd|html?|css|scss|sass|less|svg|xml|csv|tsv|log|diff|patch|graphql|gql|prisma|proto|tf|hcl|dockerfile|gitignore|gitattributes|editorconfig|npmrc|lock)$/i;
const TEXT_BASENAMES = new Set([
  "makefile",
  "dockerfile",
  "readme",
  "license",
  "changelog",
  "procfile",
  "gemfile",
  "rakefile",
  ".gitignore",
  ".gitattributes",
  ".env",
  ".env.local",
  ".env.example",
  ".editorconfig",
  ".prettierrc",
  ".eslintrc",
]);

export function classifyFileNameAndType(name: string, mimeType = ""): AttachedFileKind {
  const cleanName = (name || "").trim();
  const cleanMime = (mimeType || "").trim().toLowerCase();

  // Exclude image/svg+xml from raster image classification — SVG works best as source text.
  if (
    (cleanMime.startsWith("image/") && cleanMime !== "image/svg+xml") ||
    IMAGE_EXT_RE.test(cleanName)
  ) {
    return "image";
  }

  const baseName = cleanName.split(/[\\/]/).pop()?.toLowerCase() ?? "";
  if (
    cleanMime.startsWith("text/") ||
    cleanMime === "application/json" ||
    cleanMime === "application/xml" ||
    cleanMime === "application/javascript" ||
    cleanMime === "application/typescript" ||
    cleanMime === "application/x-yaml" ||
    cleanMime === "image/svg+xml" ||
    TEXT_EXT_RE.test(cleanName) ||
    TEXT_BASENAMES.has(baseName)
  ) {
    return "text";
  }

  return "file";
}

export function isLikelyTextBytes(bytes: Uint8Array): boolean {
  if (bytes.length === 0) return true;
  const sampleLen = Math.min(bytes.length, 4096);
  let controlCount = 0;
  for (let i = 0; i < sampleLen; i += 1) {
    const b = bytes[i];
    if (b === 0) return false;
    if (b < 0x20 && b !== 0x09 && b !== 0x0a && b !== 0x0d && b !== 0x0c) {
      controlCount += 1;
    }
  }
  return controlCount / sampleLen < 0.05;
}

export function isPdfFile(name: string, mimeType = ""): boolean {
  const cleanMime = (mimeType || "").trim().toLowerCase();
  const cleanName = (name || "").trim().toLowerCase();
  return cleanMime === "application/pdf" || cleanName.endsWith(".pdf");
}

export function formatFileSize(bytes: number): string {
  if (!Number.isFinite(bytes) || bytes <= 0) return "0 B";
  if (bytes < 1024) return `${Math.round(bytes)} B`;
  if (bytes < 1024 * 1024) {
    const kb = bytes / 1024;
    return `${kb >= 10 ? Math.round(kb) : kb.toFixed(1)} KB`;
  }
  const mb = bytes / (1024 * 1024);
  return `${mb >= 10 ? Math.round(mb) : mb.toFixed(1)} MB`;
}

export function isSupportedImageFile(file: Pick<File, "name" | "type">): boolean {
  return classifyFileNameAndType(file.name, file.type) === "image";
}

export function readFileAsDataUrl(file: Blob): Promise<string | null> {
  return new Promise((resolve) => {
    const reader = new FileReader();
    reader.onload = () => resolve(typeof reader.result === "string" ? reader.result : null);
    reader.onerror = () => resolve(null);
    reader.readAsDataURL(file);
  });
}

export function extractFilesFromDataTransfer(dt: DataTransfer | null): File[] {
  if (!dt) return [];
  const out: File[] = [];
  if (dt.items && dt.items.length > 0) {
    for (let i = 0; i < dt.items.length; i += 1) {
      const item = dt.items[i];
      if (item.kind !== "file") continue;
      const entry = (
        item as DataTransferItem & { webkitGetAsEntry?: () => { isDirectory?: boolean } | null }
      ).webkitGetAsEntry?.();
      if (entry?.isDirectory) continue;
      const file = item.getAsFile();
      if (file) out.push(file);
    }
  }
  if (out.length === 0 && dt.files && dt.files.length > 0) {
    for (let i = 0; i < dt.files.length; i += 1) {
      const file = dt.files[i];
      // Windows Explorer directory drops appear in dt.files with size === 0 and empty type
      if (file.size === 0 && !file.type && !file.name.includes(".")) continue;
      out.push(file);
    }
  }
  return out;
}

export interface ReadFilesOptions {
  maxCount?: number;
  allowBinary?: boolean;
  allowPdf?: boolean;
}

export async function readFilesToAttachments(
  files: Iterable<File>,
  opts: ReadFilesOptions = {}
): Promise<{ items: AttachedFileItem[]; warnings: string[] }> {
  const maxCount = Math.max(1, opts.maxCount ?? MAX_ATTACHED_FILES);
  const allowBinary = opts.allowBinary ?? true;
  const allowPdf = opts.allowPdf ?? true;

  const items: AttachedFileItem[] = [];
  const warnings: string[] = [];
  let idx = 0;

  for (const file of files) {
    if (items.length >= maxCount) {
      warnings.push(`Up to ${maxCount} attachments can be added at once.`);
      break;
    }

    const rawName = (file.name || "").trim();
    const mimeType = (file.type || "").trim();
    let kind = classifyFileNameAndType(rawName, mimeType);

    if (file.size <= 0) {
      warnings.push(`Skipped "${rawName || "item"}" (empty file or folder).`);
      continue;
    }

    if (kind === "image") {
      if (file.size > MAX_IMAGE_BYTES) {
        warnings.push(`"${rawName || "image"}" exceeds the 20 MB image limit.`);
        continue;
      }
      const dataUrl = await readFileAsDataUrl(file);
      if (!dataUrl) {
        warnings.push(`Failed reading "${rawName || "image"}".`);
        continue;
      }
      idx += 1;
      const fallbackExt = mimeType.split("/")[1]?.replace("jpeg", "jpg") || "png";
      items.push({
        id: `att-${Date.now()}-${idx}-${Math.random().toString(36).slice(2, 7)}`,
        name: rawName || `pasted-${idx}.${fallbackExt}`,
        kind: "image",
        mimeType: mimeType || `image/${fallbackExt}`,
        size: file.size,
        dataUrl,
      });
      continue;
    }

    // Check unknown extensions for UTF-8 plain text content when reasonably small
    if (kind === "file" && !isPdfFile(rawName, mimeType) && file.size <= MAX_TEXT_READ_BYTES) {
      try {
        const probeBuf = new Uint8Array(await file.slice(0, 4096).arrayBuffer());
        if (isLikelyTextBytes(probeBuf)) {
          kind = "text";
        }
      } catch {
        // Keep as binary file if slice inspection fails
      }
    }

    if (kind === "text") {
      if (file.size > MAX_FILE_BYTES) {
        warnings.push(`"${rawName}" exceeds the 20 MB file limit.`);
        continue;
      }
      let dataUrl = "";
      let textContent = "";
      let truncated = false;
      if (file.size <= MAX_TEXT_READ_BYTES) {
        try {
          const fullText = await file.text();
          if (fullText.length > MAX_TEXT_CHARS) {
            textContent = fullText.slice(0, MAX_TEXT_CHARS);
            truncated = true;
          } else {
            textContent = fullText;
          }
        } catch {
          warnings.push(`Failed reading "${rawName}".`);
          continue;
        }
      } else {
        if (!allowBinary) {
          warnings.push(`"${rawName}" is over 1 MB; switch to an Agent/CLI runner or trim it.`);
          continue;
        }
        // Large text file: send as base64 payload so Agent/CLI writes it to disk and reads it
        kind = "file";
        dataUrl = (await readFileAsDataUrl(file)) ?? "";
        if (!dataUrl) {
          warnings.push(`Failed reading "${rawName}".`);
          continue;
        }
      }

      idx += 1;
      items.push({
        id: `att-${Date.now()}-${idx}-${Math.random().toString(36).slice(2, 7)}`,
        name: rawName || `file-${idx}.txt`,
        kind,
        mimeType: mimeType || "text/plain",
        size: file.size,
        dataUrl,
        ...(textContent ? { textContent } : {}),
        ...(truncated ? { truncated: true } : {}),
      });
      continue;
    }

    // Binary / PDF file
    const pdf = isPdfFile(rawName, mimeType);
    if (pdf && !allowPdf && !allowBinary) {
      warnings.push(`"${rawName}" (PDF) is not supported by this provider.`);
      continue;
    }
    if (!pdf && !allowBinary) {
      warnings.push(
        `"${rawName}" is binary; this API chat model accepts images, PDFs, and text/code files.`
      );
      continue;
    }
    if (file.size > MAX_FILE_BYTES) {
      warnings.push(`"${rawName}" exceeds the 20 MB file limit.`);
      continue;
    }
    const dataUrl = await readFileAsDataUrl(file);
    if (!dataUrl) {
      warnings.push(`Failed reading "${rawName}".`);
      continue;
    }
    idx += 1;
    items.push({
      id: `att-${Date.now()}-${idx}-${Math.random().toString(36).slice(2, 7)}`,
      name: rawName || `attachment-${idx}.bin`,
      kind: "file",
      mimeType: mimeType || (pdf ? "application/pdf" : "application/octet-stream"),
      size: file.size,
      dataUrl,
    });
  }

  return { items, warnings };
}
