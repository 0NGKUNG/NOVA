import { useEffect, useState } from "react";
import { AgentUsageSnapshot, AgentUsageWindow } from "../types";

export interface AgySavedAccountSlot {
  id: string;
  label: string;
  tier?: string | null;
  usage: AgentUsageSnapshot | null;
  capturedAt: number;
}

export interface AgyAccountLedger {
  activeSlotId: string;
  slots: AgySavedAccountSlot[];
}

export const AGY_ACCOUNTS_STORAGE_KEY = "nova_agy_account_usage_v1";
export const AGY_PENDING_EXTERNAL_SWITCH_KEY = "nova_agy_pending_external_switch_v1";
const AGY_SYNC_PAUSE_STORAGE_KEY = "nova_agy_sync_paused_until_v1";
const LEDGER_CHANGE_EVENT = "nova-agy-account-ledger-change";
const PENDING_SWITCH_CHANGE_EVENT = "nova-agy-pending-external-switch-change";

const DEFAULT_SLOT_ID = "agy-account-1";
const MIN_REAL_RESET_TS = Date.UTC(2000, 0, 1);
const RESET_ANCHOR_TOLERANCE_MS = 2 * 60 * 1000;
const SYNC_PAUSE_TTL_MS = 10 * 60 * 1000;

let activeSyncPaused = false;

export function setAgyAccountSyncPaused(paused: boolean): void {
  activeSyncPaused = paused;
  if (typeof window !== "undefined") {
    try {
      if (paused) {
        window.localStorage.setItem(
          AGY_SYNC_PAUSE_STORAGE_KEY,
          String(Date.now() + SYNC_PAUSE_TTL_MS)
        );
      } else {
        window.localStorage.removeItem(AGY_SYNC_PAUSE_STORAGE_KEY);
      }
    } catch {
      // ignore storage errors
    }
  }
}

export function isAgyAccountSyncPaused(nowMs: number = Date.now()): boolean {
  if (activeSyncPaused) return true;
  if (typeof window !== "undefined") {
    try {
      const raw = window.localStorage.getItem(AGY_SYNC_PAUSE_STORAGE_KEY);
      if (raw) {
        const until = Number(raw);
        if (Number.isFinite(until) && until > nowMs) return true;
        window.localStorage.removeItem(AGY_SYNC_PAUSE_STORAGE_KEY);
      }
    } catch {
      // ignore storage errors
    }
  }
  return false;
}

export function isDefaultAgySlotLabel(label: string): boolean {
  return /^Account \d+$/i.test(label.trim());
}

export interface AgySwitchComparison {
  verdict: "likely_different" | "likely_same" | "ambiguous";
  reason: string | null;
  matchedOtherSlotId: string | null;
}

export interface AgyPendingExternalSwitch {
  detectedAt: number;
  previousSlotId: string;
  nextUsage: AgentUsageSnapshot;
  nextTier: string | null;
  nextFetchedAt: number;
  comparison: AgySwitchComparison;
}

export interface AgyAutoSwitchInfo {
  fromSlotId: string;
  fromLabel: string;
  toSlotId: string;
  toLabel: string;
  reason: string | null;
}

export type AgySwitchCommitAction =
  | { kind: "same" }
  | { kind: "existing"; slotId: string }
  | { kind: "new"; label: string };

const RESET_CLOCK_SKEW_MS = 2 * 60 * 1000;

function parseRealResetTs(iso?: string | null): number | null {
  if (!iso) return null;
  const ts = Date.parse(iso);
  if (!Number.isFinite(ts) || ts <= MIN_REAL_RESET_TS) return null;
  return ts;
}

function isAnchoredUsedWindow(win: AgentUsageWindow, nowMs: number): boolean {
  const pct = Math.max(0, Math.min(100, Math.round(win.remainingPercent)));
  if (pct >= 100) return false;
  const ts = parseRealResetTs(win.resetsAt);
  return ts !== null && ts > nowMs;
}

/**
 * Returns true when a usage window carries a real future reset timestamp (past the 2-minute
 * clock-skew buffer). In Google Antigravity's `/usage` API, unused windows report epoch `1970`
 * while even 0.1% usage (still rounded to `100%`) locks a second-precise 5h/7d reset timestamp.
 */
function hasActiveResetAnchor(win: AgentUsageWindow, nowMs: number): boolean {
  const ts = parseRealResetTs(win.resetsAt);
  return ts !== null && ts > nowMs + RESET_CLOCK_SKEW_MS;
}

function findMatchedOtherSlotId(
  nextById: Map<string, AgentUsageWindow>,
  otherSlots: AgySavedAccountSlot[],
  nowMs: number,
  options?: { includeFullAnchored?: boolean; nextTier?: string | null }
): string | null {
  const includeFullAnchored = Boolean(options?.includeFullAnchored);
  const cleanNextTier = options?.nextTier?.trim().toLowerCase() || null;
  const matchedOtherIds: string[] = [];

  for (const slot of otherSlots) {
    const slotWindows = slot.usage?.windows;
    if (!slotWindows?.length) continue;
    if (includeFullAnchored) {
      const cleanSlotTier = slot.tier?.trim().toLowerCase() || null;
      if (cleanSlotTier && cleanNextTier && cleanSlotTier !== cleanNextTier) {
        continue;
      }
    }

    let anchoredMatches = 0;
    let conflict = false;
    for (const sw of slotWindows) {
      const nw = nextById.get(sw.id);
      if (!nw) continue;
      const anchored = includeFullAnchored
        ? hasActiveResetAnchor(sw, nowMs)
        : isAnchoredUsedWindow(sw, nowMs);
      if (!anchored) continue;

      const sPct = Math.max(0, Math.min(100, Math.round(sw.remainingPercent)));
      const nPct = Math.max(0, Math.min(100, Math.round(nw.remainingPercent)));
      const sReset = parseRealResetTs(sw.resetsAt)!;
      const nReset = parseRealResetTs(nw.resetsAt);
      const pctCompatible = includeFullAnchored
        ? nPct <= sPct + 2
        : nPct < 100 && nPct <= sPct + 2 && sPct - nPct <= 15;

      if (
        pctCompatible &&
        nReset !== null &&
        Math.abs(sReset - nReset) <= RESET_ANCHOR_TOLERANCE_MS
      ) {
        anchoredMatches += 1;
      } else {
        conflict = true;
        break;
      }
    }
    if (anchoredMatches > 0 && !conflict) {
      matchedOtherIds.push(slot.id);
    }
  }
  return matchedOtherIds.length === 1 ? matchedOtherIds[0] : null;
}

/**
 * Compares pre-login and post-login `/usage` snapshots to provide a conservative hint
 * on whether the user signed into a different Google account or re-signed into the same one.
 */
export function compareAgyUsageSnapshots(params: {
  prevUsage: AgentUsageSnapshot | null;
  prevTier?: string | null;
  nextUsage: AgentUsageSnapshot | null;
  nextTier?: string | null;
  otherSlots?: AgySavedAccountSlot[];
  nowMs?: number;
}): AgySwitchComparison {
  const { prevUsage, prevTier, nextUsage, nextTier, otherSlots = [] } = params;
  const nowMs = params.nowMs ?? Date.now();

  if (!nextUsage || nextUsage.windows.length === 0) {
    return { verdict: "ambiguous", reason: null, matchedOtherSlotId: null };
  }

  const nextById = new Map(nextUsage.windows.map((w) => [w.id, w]));

  // 1. Check if any previously saved Other account shares an active anchored reset schedule
  const matchedOtherSlotId = findMatchedOtherSlotId(nextById, otherSlots, nowMs);

  // 2. Compare against previous active account
  const cleanPrevTier = prevTier?.trim() || null;
  const cleanNextTier = nextTier?.trim() || null;
  if (cleanPrevTier && cleanNextTier && cleanPrevTier.toLowerCase() !== cleanNextTier.toLowerCase()) {
    return {
      verdict: "likely_different",
      reason: `Plan changed (${cleanPrevTier} → ${cleanNextTier})`,
      matchedOtherSlotId,
    };
  }

  if (!prevUsage || prevUsage.windows.length === 0) {
    return {
      verdict: matchedOtherSlotId ? "likely_different" : "ambiguous",
      reason: null,
      matchedOtherSlotId,
    };
  }

  let matchedAnchoredUsedCount = 0;
  let allWindowsClose = true;

  for (const pw of prevUsage.windows) {
    const nw = nextById.get(pw.id);
    if (!nw) continue;

    const pPct = Math.max(0, Math.min(100, Math.round(pw.remainingPercent)));
    const nPct = Math.max(0, Math.min(100, Math.round(nw.remainingPercent)));
    const pReset = parseRealResetTs(pw.resetsAt);
    const nReset = parseRealResetTs(nw.resetsAt);
    const pResetNotElapsed = pReset === null || pReset > nowMs;

    // Remaining % jumped upward before reset elapsed -> cannot be the same account
    if (nPct > pPct + 1 && pResetNotElapsed) {
      return {
        verdict: "likely_different",
        reason: `Quota changed (${pPct}% → ${nPct}%)`,
        matchedOtherSlotId,
      };
    }

    // Large immediate drop right during login -> almost certainly a different account
    if (pPct - nPct > 10) {
      return {
        verdict: "likely_different",
        reason: `Quota changed (${pPct}% → ${nPct}%)`,
        matchedOtherSlotId,
      };
    }

    const pAnchored = isAnchoredUsedWindow(pw, nowMs);
    const nAnchored = isAnchoredUsedWindow(nw, nowMs);

    if (pAnchored && nAnchored && pReset !== null && nReset !== null) {
      if (Math.abs(pReset - nReset) > RESET_ANCHOR_TOLERANCE_MS) {
        return {
          verdict: "likely_different",
          reason: "Reset schedule differs from current account",
          matchedOtherSlotId,
        };
      }
      if (Math.abs(pPct - nPct) <= 2) {
        matchedAnchoredUsedCount += 1;
      } else {
        allWindowsClose = false;
      }
    } else if (pAnchored !== nAnchored && pResetNotElapsed) {
      return {
        verdict: "likely_different",
        reason: `Quota changed (${pPct}% → ${nPct}%)`,
        matchedOtherSlotId,
      };
    } else if (Math.abs(pPct - nPct) > 2) {
      allWindowsClose = false;
    }
  }

  if (matchedOtherSlotId) {
    return {
      verdict: "likely_different",
      reason: "Matches a previously saved account's quota",
      matchedOtherSlotId,
    };
  }

  if (matchedAnchoredUsedCount > 0 && allWindowsClose) {
    return {
      verdict: "likely_same",
      reason: "Quota and reset schedule match your current account",
      matchedOtherSlotId: null,
    };
  }

  return { verdict: "ambiguous", reason: null, matchedOtherSlotId: null };
}

/**
 * Conservative detector for background `/usage` refreshes: returns `detected: true` ONLY when
 * the incoming live usage is impossible for the currently tracked account (e.g. quota jumped
 * upward before `resetsAt` elapsed, an active reset schedule shifted — even at 100% rounded —
 * or plan tier changed) OR uniquely matches a saved Other account's active reset schedule.
 * Normal usage consumption (even large drops on the same reset anchor) never false-triggers.
 */
export function detectExternalAgyAccountSwitch(params: {
  activeSlot: AgySavedAccountSlot;
  nextUsage: AgentUsageSnapshot;
  nextTier?: string | null;
  otherSlots?: AgySavedAccountSlot[];
  nowMs?: number;
}): {
  detected: boolean;
  autoSwitchSlotId: string | null;
  comparison: AgySwitchComparison;
} {
  const { activeSlot, nextUsage, nextTier, otherSlots = [] } = params;
  const nowMs = params.nowMs ?? Date.now();
  const nextById = new Map(nextUsage.windows.map((w) => [w.id, w]));
  const matchedOtherSlotId = findMatchedOtherSlotId(nextById, otherSlots, nowMs, {
    includeFullAnchored: true,
    nextTier,
  });

  const cleanPrevTier = activeSlot.tier?.trim() || null;
  const cleanNextTier = nextTier?.trim() || null;
  if (cleanPrevTier && cleanNextTier && cleanPrevTier.toLowerCase() !== cleanNextTier.toLowerCase()) {
    return {
      detected: true,
      autoSwitchSlotId: matchedOtherSlotId,
      comparison: {
        verdict: "likely_different",
        reason: `Plan changed (${cleanPrevTier} → ${cleanNextTier})`,
        matchedOtherSlotId,
      },
    };
  }

  const prevUsage = activeSlot.usage;
  if (!prevUsage || prevUsage.windows.length === 0 || nextUsage.windows.length === 0) {
    if (matchedOtherSlotId) {
      return {
        detected: true,
        autoSwitchSlotId: matchedOtherSlotId,
        comparison: {
          verdict: "likely_different",
          reason: "Matches a saved account's active reset schedule",
          matchedOtherSlotId,
        },
      };
    }
    return {
      detected: false,
      autoSwitchSlotId: null,
      comparison: { verdict: "ambiguous", reason: null, matchedOtherSlotId: null },
    };
  }

  let activeAnchoredMatch = false;

  for (const pw of prevUsage.windows) {
    const nw = nextById.get(pw.id);
    if (!nw) continue;

    const pPct = Math.max(0, Math.min(100, Math.round(pw.remainingPercent)));
    const nPct = Math.max(0, Math.min(100, Math.round(nw.remainingPercent)));
    const pReset = parseRealResetTs(pw.resetsAt);
    const nReset = parseRealResetTs(nw.resetsAt);
    const pAnchored = hasActiveResetAnchor(pw, nowMs);
    const nAnchored = hasActiveResetAnchor(nw, nowMs);

    // 1. Quota jumped upward while the saved reset window has NOT elapsed yet
    if (pAnchored && nPct > pPct + 2) {
      return {
        detected: true,
        autoSwitchSlotId: matchedOtherSlotId,
        comparison: {
          verdict: "likely_different",
          reason: `Quota jumped (${pPct}% → ${nPct}%) before reset`,
          matchedOtherSlotId,
        },
      };
    }

    // 2. Both windows have active future reset anchors, yet their timestamps differ (>2 min) —
    //    works even when both accounts round to 100% (e.g. 99.6% vs 99.9%).
    if (pAnchored && nAnchored && pReset !== null && nReset !== null) {
      if (Math.abs(pReset - nReset) > RESET_ANCHOR_TOLERANCE_MS) {
        return {
          detected: true,
          autoSwitchSlotId: matchedOtherSlotId,
          comparison: {
            verdict: "likely_different",
            reason: `Reset schedule changed from ${activeSlot.label}`,
            matchedOtherSlotId,
          },
        };
      }
      activeAnchoredMatch = true;
    }

    // 3. Previously active future reset anchor vanished back to unanchored 1970 epoch before reset elapsed
    if (pAnchored && nReset === null) {
      return {
        detected: true,
        autoSwitchSlotId: matchedOtherSlotId,
        comparison: {
          verdict: "likely_different",
          reason:
            pPct < 100
              ? `Quota reset early (${pPct}% → ${nPct}%)`
              : `Reset schedule cleared before ${activeSlot.label}'s reset`,
          matchedOtherSlotId,
        },
      };
    }
  }

  // 4. Active slot had no conflicting anchor (e.g. was unused at 100% / epoch 1970),
  //    yet incoming usage uniquely matches a saved Other account's active reset timestamp
  if (matchedOtherSlotId && !activeAnchoredMatch) {
    return {
      detected: true,
      autoSwitchSlotId: matchedOtherSlotId,
      comparison: {
        verdict: "likely_different",
        reason: "Matches a saved account's active reset schedule",
        matchedOtherSlotId,
      },
    };
  }

  return {
    detected: false,
    autoSwitchSlotId: null,
    comparison: { verdict: "ambiguous", reason: null, matchedOtherSlotId },
  };
}

export function findAgySlotByEmail(
  ledger: AgyAccountLedger,
  email: string
): { kind: "same" | "existing"; slot: AgySavedAccountSlot } | null {
  const needle = email.trim().toLowerCase();
  if (!needle) return null;
  const matched = ledger.slots.find((s) => s.label.trim().toLowerCase() === needle);
  if (!matched) return null;
  return {
    kind: matched.id === ledger.activeSlotId ? "same" : "existing",
    slot: matched,
  };
}

function createDefaultLedger(): AgyAccountLedger {
  return {
    activeSlotId: DEFAULT_SLOT_ID,
    slots: [
      {
        id: DEFAULT_SLOT_ID,
        label: "Account 1",
        tier: null,
        usage: null,
        capturedAt: 0,
      },
    ],
  };
}

export function normalizeLedger(raw: unknown): AgyAccountLedger {
  if (!raw || typeof raw !== "object") return createDefaultLedger();
  const obj = raw as Partial<AgyAccountLedger>;
  const rawSlots = Array.isArray(obj.slots) ? obj.slots : [];
  const seen = new Set<string>();
  const slots: AgySavedAccountSlot[] = [];

  for (const item of rawSlots) {
    if (!item || typeof item !== "object") continue;
    const id = typeof item.id === "string" && item.id.trim() ? item.id.trim() : "";
    if (!id || seen.has(id)) continue;
    seen.add(id);
    const label =
      typeof item.label === "string" && item.label.trim()
        ? item.label.trim().slice(0, 40)
        : `Account ${slots.length + 1}`;
    const tier = typeof item.tier === "string" && item.tier.trim() ? item.tier.trim() : null;
    const capturedAt =
      typeof item.capturedAt === "number" && Number.isFinite(item.capturedAt)
        ? item.capturedAt
        : 0;
    const usage =
      item.usage &&
      typeof item.usage === "object" &&
      Array.isArray((item.usage as AgentUsageSnapshot).windows)
        ? (item.usage as AgentUsageSnapshot)
        : null;
    slots.push({ id, label, tier, usage, capturedAt });
  }

  if (slots.length === 0) return createDefaultLedger();
  const activeSlotId =
    typeof obj.activeSlotId === "string" && slots.some((s) => s.id === obj.activeSlotId)
      ? obj.activeSlotId
      : slots[0].id;
  return { activeSlotId, slots };
}

export function loadAgyAccountLedger(): AgyAccountLedger {
  if (typeof window === "undefined") return createDefaultLedger();
  try {
    const raw = window.localStorage.getItem(AGY_ACCOUNTS_STORAGE_KEY);
    if (!raw) return createDefaultLedger();
    return normalizeLedger(JSON.parse(raw));
  } catch {
    return createDefaultLedger();
  }
}

function saveAgyAccountLedger(next: AgyAccountLedger): AgyAccountLedger {
  const normalized = normalizeLedger(next);
  if (typeof window !== "undefined") {
    try {
      window.localStorage.setItem(AGY_ACCOUNTS_STORAGE_KEY, JSON.stringify(normalized));
    } catch {
      // ignore quota/private-mode storage errors
    }
    window.dispatchEvent(new CustomEvent(LEDGER_CHANGE_EVENT, { detail: normalized }));
  }
  return normalized;
}

/**
 * Computes effective display info for a saved account usage window, including
 * whether its `resetsAt` timestamp has already passed since the last live sync.
 */
export function evaluateSnapshotWindow(
  win: AgentUsageWindow,
  nowMs: number = Date.now(),
  isSnapshot = false
): {
  remaining: number;
  resetPassed: boolean;
} {
  const rawRemaining = Math.max(0, Math.min(100, Math.round(win.remainingPercent)));
  if (!isSnapshot || !win.resetsAt) {
    return { remaining: rawRemaining, resetPassed: false };
  }
  const resetTs = Date.parse(win.resetsAt);
  if (Number.isFinite(resetTs) && resetTs > Date.UTC(2000, 0, 1) && nowMs >= resetTs) {
    return { remaining: 100, resetPassed: true };
  }
  return { remaining: rawRemaining, resetPassed: false };
}

export function computeSlotLowestRemaining(
  slot: AgySavedAccountSlot,
  isSnapshot: boolean,
  nowMs: number = Date.now()
): { lowest: number | null; anyResetPassed: boolean } {
  const windows = slot.usage?.windows;
  if (!windows?.length) return { lowest: null, anyResetPassed: false };
  let lowest: number | null = null;
  let anyResetPassed = false;
  for (const win of windows) {
    const ev = evaluateSnapshotWindow(win, nowMs, isSnapshot);
    if (ev.resetPassed) anyResetPassed = true;
    if (lowest === null || ev.remaining < lowest) lowest = ev.remaining;
  }
  return { lowest, anyResetPassed };
}

export function formatSnapshotAge(capturedAt: number, nowMs: number = Date.now()): string {
  if (!capturedAt || capturedAt <= 0) return "Not synced yet";
  const diffSec = Math.max(0, Math.floor((nowMs - capturedAt) / 1000));
  if (diffSec < 30) return "Just now";
  if (diffSec < 60) return `${diffSec}s ago`;
  const mins = Math.floor(diffSec / 60);
  if (mins < 60) return `${mins}m ago`;
  const hours = Math.floor(mins / 60);
  if (hours < 24) return `${hours}h ago`;
  const days = Math.floor(hours / 24);
  return `${days}d ago`;
}

export function normalizePendingExternalSwitch(raw: unknown): AgyPendingExternalSwitch | null {
  if (!raw || typeof raw !== "object") return null;
  const obj = raw as Partial<AgyPendingExternalSwitch>;
  const previousSlotId =
    typeof obj.previousSlotId === "string" && obj.previousSlotId.trim()
      ? obj.previousSlotId.trim()
      : "";
  const nextUsage =
    obj.nextUsage &&
    typeof obj.nextUsage === "object" &&
    Array.isArray((obj.nextUsage as AgentUsageSnapshot).windows)
      ? (obj.nextUsage as AgentUsageSnapshot)
      : null;
  if (!previousSlotId || !nextUsage) return null;
  const detectedAt =
    typeof obj.detectedAt === "number" && Number.isFinite(obj.detectedAt)
      ? obj.detectedAt
      : Date.now();
  const nextFetchedAt =
    typeof obj.nextFetchedAt === "number" && Number.isFinite(obj.nextFetchedAt)
      ? obj.nextFetchedAt
      : detectedAt;
  const nextTier =
    typeof obj.nextTier === "string" && obj.nextTier.trim() ? obj.nextTier.trim() : null;
  const rawCmp = obj.comparison;
  const comparison: AgySwitchComparison =
    rawCmp && typeof rawCmp === "object"
      ? {
          verdict:
            rawCmp.verdict === "likely_different" || rawCmp.verdict === "likely_same"
              ? rawCmp.verdict
              : "likely_different",
          reason: typeof rawCmp.reason === "string" && rawCmp.reason.trim() ? rawCmp.reason : null,
          matchedOtherSlotId:
            typeof rawCmp.matchedOtherSlotId === "string" && rawCmp.matchedOtherSlotId.trim()
              ? rawCmp.matchedOtherSlotId.trim()
              : null,
        }
      : { verdict: "likely_different", reason: null, matchedOtherSlotId: null };
  return {
    detectedAt,
    previousSlotId,
    nextUsage,
    nextTier,
    nextFetchedAt,
    comparison,
  };
}

export function loadPendingExternalAgySwitch(): AgyPendingExternalSwitch | null {
  if (typeof window === "undefined") return null;
  try {
    const raw = window.localStorage.getItem(AGY_PENDING_EXTERNAL_SWITCH_KEY);
    if (!raw) return null;
    return normalizePendingExternalSwitch(JSON.parse(raw));
  } catch {
    return null;
  }
}

function savePendingExternalAgySwitch(
  next: AgyPendingExternalSwitch | null
): AgyPendingExternalSwitch | null {
  const normalized = next ? normalizePendingExternalSwitch(next) : null;
  if (typeof window !== "undefined") {
    try {
      if (normalized) {
        window.localStorage.setItem(AGY_PENDING_EXTERNAL_SWITCH_KEY, JSON.stringify(normalized));
      } else {
        window.localStorage.removeItem(AGY_PENDING_EXTERNAL_SWITCH_KEY);
      }
    } catch {
      // ignore storage errors
    }
    window.dispatchEvent(
      new CustomEvent(PENDING_SWITCH_CHANGE_EVENT, { detail: normalized })
    );
  }
  return normalized;
}

export function clearPendingExternalAgySwitch(): void {
  savePendingExternalAgySwitch(null);
}

/**
 * Pure decision function for background live `/usage` syncs:
 * - If live usage proves an external switch AND uniquely matches a saved Other account's
 *   active reset anchor, auto-archives the previous account (preserving its pre-switch snapshot)
 *   and switches directly to the matched account with zero manual clicks.
 * - If live usage proves an external switch with a brand-new/unseen reset schedule, preserves
 *   `activeSlot` untouched and returns `pendingExternalSwitch` for 1-click confirmation.
 * - Otherwise updates `activeSlot` normally and clears any stale pending external switch.
 */
export function evaluateActiveAgyUsageSync(
  current: AgyAccountLedger,
  usage: AgentUsageSnapshot,
  fetchedAt: number,
  tier?: string | null,
  existingPending?: AgyPendingExternalSwitch | null,
  nowMs: number = Date.now()
): {
  ledger: AgyAccountLedger;
  ledgerChanged: boolean;
  pendingExternalSwitch: AgyPendingExternalSwitch | null;
  autoSwitched: AgyAutoSwitchInfo | null;
} {
  const normalized = normalizeLedger(current);
  const capturedAt = fetchedAt > 0 ? fetchedAt : nowMs;
  const activeSlot =
    normalized.slots.find((s) => s.id === normalized.activeSlotId) ?? normalized.slots[0];
  const otherSlots = normalized.slots.filter((s) => s.id !== activeSlot.id);

  const detection = detectExternalAgyAccountSwitch({
    activeSlot,
    nextUsage: usage,
    nextTier: tier,
    otherSlots,
    nowMs,
  });

  if (detection.detected) {
    if (detection.autoSwitchSlotId) {
      const switched = applyAgyAccountSwitch(normalized, {
        action: { kind: "existing", slotId: detection.autoSwitchSlotId },
        frozenPrevious: activeSlot,
        nextUsage: usage,
        nextTier: tier ?? null,
        capturedAt,
      });
      return {
        ledger: switched.ledger,
        ledgerChanged: true,
        pendingExternalSwitch: null,
        autoSwitched: {
          fromSlotId: activeSlot.id,
          fromLabel: activeSlot.label,
          toSlotId: switched.activeSlot.id,
          toLabel: switched.activeSlot.label,
          reason: detection.comparison.reason,
        },
      };
    }

    const preservedDetectedAt =
      existingPending && existingPending.previousSlotId === activeSlot.id
        ? existingPending.detectedAt
        : nowMs;
    return {
      ledger: normalized,
      ledgerChanged: false,
      pendingExternalSwitch: {
        detectedAt: preservedDetectedAt,
        previousSlotId: activeSlot.id,
        nextUsage: usage,
        nextTier: tier ?? null,
        nextFetchedAt: capturedAt,
        comparison: detection.comparison,
      },
      autoSwitched: null,
    };
  }

  let ledgerChanged = false;
  const nextSlots = normalized.slots.map((slot) => {
    if (slot.id !== normalized.activeSlotId) return slot;
    const nextTier = tier ?? slot.tier ?? null;
    const sameStamp =
      slot.capturedAt === capturedAt &&
      slot.tier === nextTier &&
      slot.usage?.windows.length === usage.windows.length &&
      slot.usage.windows.every(
        (w, i) =>
          w.id === usage.windows[i]?.id &&
          w.remainingPercent === usage.windows[i]?.remainingPercent &&
          w.resetsAt === usage.windows[i]?.resetsAt
      );
    if (sameStamp) return slot;
    ledgerChanged = true;
    return {
      ...slot,
      tier: nextTier,
      usage,
      capturedAt,
    };
  });

  return {
    ledger: ledgerChanged ? normalizeLedger({ ...normalized, slots: nextSlots }) : normalized,
    ledgerChanged,
    pendingExternalSwitch: null,
    autoSwitched: null,
  };
}

/** Updates the currently active AGY account slot with fresh live usage data (guarding & auto-switching on external switches). */
export function syncActiveAgyAccountUsage(
  usage: AgentUsageSnapshot,
  fetchedAt: number,
  tier?: string | null
): {
  ledger: AgyAccountLedger;
  autoSwitched: AgyAutoSwitchInfo | null;
  pendingExternalSwitch: AgyPendingExternalSwitch | null;
} {
  const current = loadAgyAccountLedger();
  if (isAgyAccountSyncPaused()) {
    return {
      ledger: current,
      autoSwitched: null,
      pendingExternalSwitch: loadPendingExternalAgySwitch(),
    };
  }
  const existingPending = loadPendingExternalAgySwitch();
  const result = evaluateActiveAgyUsageSync(current, usage, fetchedAt, tier, existingPending);

  if (result.pendingExternalSwitch) {
    const samePending =
      existingPending &&
      existingPending.previousSlotId === result.pendingExternalSwitch.previousSlotId &&
      existingPending.nextFetchedAt === result.pendingExternalSwitch.nextFetchedAt &&
      existingPending.nextTier === result.pendingExternalSwitch.nextTier &&
      existingPending.comparison.reason === result.pendingExternalSwitch.comparison.reason;
    if (!samePending) {
      savePendingExternalAgySwitch(result.pendingExternalSwitch);
    }
    return {
      ledger: current,
      autoSwitched: null,
      pendingExternalSwitch: result.pendingExternalSwitch,
    };
  }

  if (existingPending) {
    savePendingExternalAgySwitch(null);
  }
  const saved = result.ledgerChanged ? saveAgyAccountLedger(result.ledger) : current;
  return {
    ledger: saved,
    autoSwitched: result.autoSwitched,
    pendingExternalSwitch: null,
  };
}

/**
 * Pure atomic ledger transition for a completed AGY Google sign-in.
 * Preserves `frozenPrevious`'s last-observed usage snapshot when switching away
 * to a different account, and avoids duplicating when re-signing into the same account.
 */
export function applyAgyAccountSwitch(
  current: AgyAccountLedger,
  params: {
    action: AgySwitchCommitAction;
    frozenPrevious: AgySavedAccountSlot | null;
    nextUsage: AgentUsageSnapshot | null;
    nextTier?: string | null;
    capturedAt?: number;
    renamePreviousLabel?: string | null;
  }
): {
  ledger: AgyAccountLedger;
  activeSlot: AgySavedAccountSlot;
  archivedLabel: string | null;
} {
  const normalized = normalizeLedger(current);
  const capturedAt = params.capturedAt && params.capturedAt > 0 ? params.capturedAt : Date.now();
  const prevActiveId = normalized.activeSlotId;

  // Restore frozen pre-switch snapshot on the previous active slot so it is never clobbered
  const cleanPrevRename = params.renamePreviousLabel?.trim().slice(0, 40) || null;
  const baseSlots = normalized.slots.map((slot) => {
    if (slot.id !== prevActiveId) return slot;
    const restored: AgySavedAccountSlot = params.frozenPrevious && params.frozenPrevious.id === slot.id
      ? {
          ...slot,
          label: cleanPrevRename || params.frozenPrevious.label || slot.label,
          tier: params.frozenPrevious.tier ?? slot.tier ?? null,
          usage: params.frozenPrevious.usage ?? slot.usage,
          capturedAt: params.frozenPrevious.capturedAt || slot.capturedAt,
        }
      : {
          ...slot,
          label: cleanPrevRename || slot.label,
        };
    return restored;
  });

  const prevSlot = baseSlots.find((s) => s.id === prevActiveId) ?? baseSlots[0];

  if (params.action.kind === "same") {
    const nextSlots = baseSlots.map((slot) => {
      if (slot.id !== prevActiveId) return slot;
      return {
        ...slot,
        tier: params.nextTier ?? slot.tier ?? null,
        usage: params.nextUsage ?? slot.usage,
        capturedAt: params.nextUsage ? capturedAt : slot.capturedAt,
      };
    });
    const ledger = normalizeLedger({ activeSlotId: prevActiveId, slots: nextSlots });
    const activeSlot = ledger.slots.find((s) => s.id === ledger.activeSlotId) ?? ledger.slots[0];
    return { ledger, activeSlot, archivedLabel: null };
  }

  if (params.action.kind === "existing") {
    const targetId = params.action.slotId;
    const exists = baseSlots.some((s) => s.id === targetId && s.id !== prevActiveId);
    if (exists) {
      const nextSlots = baseSlots.map((slot) => {
        if (slot.id !== targetId) return slot;
        return {
          ...slot,
          tier: params.nextTier ?? slot.tier ?? null,
          usage: params.nextUsage ?? slot.usage,
          capturedAt: params.nextUsage ? capturedAt : slot.capturedAt,
        };
      });
      const ledger = normalizeLedger({ activeSlotId: targetId, slots: nextSlots });
      const activeSlot = ledger.slots.find((s) => s.id === ledger.activeSlotId) ?? ledger.slots[0];
      return { ledger, activeSlot, archivedLabel: prevSlot.label };
    }
  }

  // Brand-new account: archive previous active slot and create a fresh active slot
  const cleanLabel =
    (params.action.kind === "new" ? params.action.label.trim().slice(0, 40) : "") ||
    `Account ${baseSlots.length + 1}`;
  const created: AgySavedAccountSlot = {
    id: `agy-${capturedAt.toString(36)}-${Math.random().toString(36).slice(2, 6)}`,
    label: cleanLabel,
    tier: params.nextTier ?? null,
    usage: params.nextUsage,
    capturedAt: params.nextUsage ? capturedAt : 0,
  };
  const ledger = normalizeLedger({
    activeSlotId: created.id,
    slots: [...baseSlots, created],
  });
  const activeSlot = ledger.slots.find((s) => s.id === ledger.activeSlotId) ?? created;
  return { ledger, activeSlot, archivedLabel: prevSlot.label };
}

export function commitAgyAccountSwitch(params: {
  action: AgySwitchCommitAction;
  frozenPrevious: AgySavedAccountSlot | null;
  nextUsage: AgentUsageSnapshot | null;
  nextTier?: string | null;
  capturedAt?: number;
  renamePreviousLabel?: string | null;
}): {
  ledger: AgyAccountLedger;
  activeSlot: AgySavedAccountSlot;
  archivedLabel: string | null;
} {
  const current = loadAgyAccountLedger();
  const result = applyAgyAccountSwitch(current, params);
  const saved = saveAgyAccountLedger(result.ledger);
  clearPendingExternalAgySwitch();
  const activeSlot = saved.slots.find((s) => s.id === saved.activeSlotId) ?? result.activeSlot;
  return { ledger: saved, activeSlot, archivedLabel: result.archivedLabel };
}

/**
 * Resolves a detected external account switch (e.g. user switched accounts in Antigravity Desktop App)
 * while preserving the pre-switch snapshot of the previous account.
 */
export function resolvePendingExternalAgySwitch(
  action: AgySwitchCommitAction,
  fallbackLive?: {
    usage: AgentUsageSnapshot | null;
    tier?: string | null;
    fetchedAt?: number;
  }
): {
  ledger: AgyAccountLedger;
  activeSlot: AgySavedAccountSlot;
  archivedLabel: string | null;
} {
  const current = loadAgyAccountLedger();
  const activeSlot =
    current.slots.find((s) => s.id === current.activeSlotId) ?? current.slots[0];
  const pending = loadPendingExternalAgySwitch();
  return commitAgyAccountSwitch({
    action,
    frozenPrevious: activeSlot,
    nextUsage: pending?.nextUsage ?? fallbackLive?.usage ?? null,
    nextTier: pending?.nextTier ?? fallbackLive?.tier ?? null,
    capturedAt: pending?.nextFetchedAt ?? fallbackLive?.fetchedAt ?? Date.now(),
  });
}

/**
 * Manually marks a saved Other account as active (e.g. when the user switched accounts in
 * Antigravity Desktop App and both accounts happened to be at 100%).
 */
export function setActiveAgyAccountSlot(
  slotId: string,
  liveUsage: AgentUsageSnapshot | null,
  liveTier?: string | null,
  liveFetchedAt?: number
): {
  ledger: AgyAccountLedger;
  activeSlot: AgySavedAccountSlot;
  archivedLabel: string | null;
} {
  return resolvePendingExternalAgySwitch(
    { kind: "existing", slotId },
    { usage: liveUsage, tier: liveTier, fetchedAt: liveFetchedAt }
  );
}

export function renameAgyAccountSlot(slotId: string, nextLabel: string): AgyAccountLedger {
  const clean = nextLabel.trim().slice(0, 40);
  const current = loadAgyAccountLedger();
  if (!clean) return current;
  const nextSlots = current.slots.map((slot) =>
    slot.id === slotId ? { ...slot, label: clean } : slot
  );
  return saveAgyAccountLedger({ ...current, slots: nextSlots });
}

export function removeAgyAccountSlot(slotId: string): AgyAccountLedger {
  const current = loadAgyAccountLedger();
  if (current.slots.length <= 1) return current;
  const nextSlots = current.slots.filter((s) => s.id !== slotId);
  const nextActive =
    current.activeSlotId === slotId ? nextSlots[0].id : current.activeSlotId;
  const pending = loadPendingExternalAgySwitch();
  if (pending && pending.previousSlotId === slotId) {
    clearPendingExternalAgySwitch();
  }
  return saveAgyAccountLedger({
    activeSlotId: nextActive,
    slots: nextSlots,
  });
}

/** Reactive hook synced across both NOVA Settings and NOVA Island windows. */
export function useAgyAccountLedger(): AgyAccountLedger {
  const [ledger, setLedger] = useState<AgyAccountLedger>(() => loadAgyAccountLedger());

  useEffect(() => {
    const onCustom = (ev: Event) => {
      const detail = (ev as CustomEvent<AgyAccountLedger>).detail;
      setLedger(detail ? normalizeLedger(detail) : loadAgyAccountLedger());
    };
    const onStorage = (ev: StorageEvent) => {
      if (ev.key === AGY_ACCOUNTS_STORAGE_KEY) {
        setLedger(loadAgyAccountLedger());
      }
    };
    window.addEventListener(LEDGER_CHANGE_EVENT, onCustom);
    window.addEventListener("storage", onStorage);
    return () => {
      window.removeEventListener(LEDGER_CHANGE_EVENT, onCustom);
      window.removeEventListener("storage", onStorage);
    };
  }, []);

  return ledger;
}

/** Reactive hook for a detected external AGY account switch, synced across Settings and Island. */
export function usePendingExternalAgySwitch(): AgyPendingExternalSwitch | null {
  const [pending, setPending] = useState<AgyPendingExternalSwitch | null>(() =>
    loadPendingExternalAgySwitch()
  );

  useEffect(() => {
    const onCustom = (ev: Event) => {
      const detail = (ev as CustomEvent<AgyPendingExternalSwitch | null>).detail;
      setPending(detail ? normalizePendingExternalSwitch(detail) : null);
    };
    const onStorage = (ev: StorageEvent) => {
      if (ev.key === AGY_PENDING_EXTERNAL_SWITCH_KEY) {
        setPending(loadPendingExternalAgySwitch());
      }
    };
    window.addEventListener(PENDING_SWITCH_CHANGE_EVENT, onCustom);
    window.addEventListener("storage", onStorage);
    return () => {
      window.removeEventListener(PENDING_SWITCH_CHANGE_EVENT, onCustom);
      window.removeEventListener("storage", onStorage);
    };
  }, []);

  return pending;
}
