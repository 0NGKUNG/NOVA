export type RelativeTimeStyle = "long" | "compact" | "ago" | "fetched";

export interface RelativeTimeOptions {
  style?: RelativeTimeStyle;
  nowMs?: number;
  justNowThresholdSec?: number;
  justNowLabel?: string;
  empty?: string;
}

/**
 * Formats an ISO timestamp string or millisecond epoch into a human-readable relative age.
 */
export function formatRelativeTime(
  input: string | number | null | undefined,
  options: RelativeTimeOptions = {}
): string {
  const { style = "long", nowMs = Date.now(), empty = "" } = options;
  if (input === null || input === undefined || input === "") return empty;

  const ts = typeof input === "number" ? input : Date.parse(input);
  if (!Number.isFinite(ts) || ts <= 0) return empty;

  const diffSec = Math.max(0, Math.floor((nowMs - ts) / 1000));

  if (style === "fetched") {
    if (diffSec < 15) return options.justNowLabel ?? "Just now";
    if (diffSec < 60) return `${diffSec}s ago`;
    const mins = Math.floor(diffSec / 60);
    return `${mins}m ago`;
  }

  if (style === "compact") {
    const threshold = options.justNowThresholdSec ?? 45;
    if (diffSec < threshold) return options.justNowLabel ?? "now";
    const mins = Math.floor(diffSec / 60);
    if (mins < 60) return `${mins}m`;
    const hours = Math.floor(mins / 60);
    if (hours < 24) return `${hours}h`;
    return `${Math.floor(hours / 24)}d`;
  }

  const threshold = options.justNowThresholdSec ?? (style === "ago" ? 60 : 60);
  if (diffSec < threshold) {
    return options.justNowLabel ?? (style === "ago" ? "Just now" : "just now");
  }

  if (diffSec < 3600) return `${Math.floor(diffSec / 60)}m ago`;
  if (diffSec < 86400) return `${Math.floor(diffSec / 3600)}h ago`;

  const days = Math.floor(diffSec / 86400);
  if (style === "long" && days >= 7) {
    return new Date(ts).toLocaleDateString(undefined, { month: "short", day: "numeric" });
  }
  return `${days}d ago`;
}
