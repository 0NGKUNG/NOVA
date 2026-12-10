const BYTE_UNITS = ["KB", "MB", "GB", "TB"] as const;
export const BYTES_PER_GIB = 1024 * 1024 * 1024;

function formatByteUnits(bytes: number, compact: boolean): string {
  if (!Number.isFinite(bytes) || bytes <= 0) return compact ? "0B" : "0 B";
  const sep = compact ? "" : " ";
  if (bytes < 1024) return `${Math.round(bytes)}${sep}B`;
  let value = bytes / 1024;
  let index = 0;
  while (value >= 1024 && index < BYTE_UNITS.length - 1) {
    value /= 1024;
    index += 1;
  }
  const formatted = value.toFixed(value >= 100 ? 0 : 1);
  return `${formatted}${sep}${BYTE_UNITS[index]}`;
}

export function formatBytes(bytes: number): string {
  return formatByteUnits(bytes, false);
}

export function formatBytesCompact(bytes: number): string {
  return formatByteUnits(bytes, true);
}
