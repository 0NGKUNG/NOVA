/**
 * Normalizes Windows/POSIX file or workspace paths for case-insensitive map keys and equality checks.
 */
export function normalizePathKey(rawPath?: string | null): string {
  if (!rawPath) return "";
  return rawPath
    .trim()
    .replace(/^\\\\\?\\/, "")
    .replace(/^\/\/\?\//, "")
    .replace(/\\/g, "/")
    .replace(/\/+$/, "")
    .toLowerCase();
}

/**
 * Extracts the final path segment (file or folder name), falling back cleanly on roots or empty paths.
 */
export function pathBasename(rawPath?: string | null, fallback = ""): string {
  const cleaned = (rawPath || "").trim().replace(/[\\/]+$/, "");
  if (!cleaned) return fallback;
  return cleaned.split(/[\\/]/).filter(Boolean).pop() || fallback || cleaned;
}
