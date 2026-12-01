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
const LEDGER_CHANGE_EVENT = "nova-agy-account-ledger-change";

const DEFAULT_SLOT_ID = "agy-account-1";
const MIN_REAL_RESET_TS = Date.UTC(2000, 0, 1);
const RESET_ANCHOR_TOLERANCE_MS = 2 * 60 * 1000;

let activeSyncPaused = false;

export function setAgyAccountSyncPaused(paused: boolean): void {
  activeSyncPaused = paused;
}

export function isAgyAccountSyncPaused(): boolean {
  return activeSyncPaused;
}

export function isDefaultAgySlotLabel(label: string): boolean {
  return /^Account \d+$/i.test(label.trim());
}

export interface AgySwitchComparison {
  verdict: "likely_different" | "likely_same" | "ambiguous";
  reason: string | null;
  matchedOtherSlotId: string | null;
}

export type AgySwitchCommitAction =
  | { kind: "same" }
  | { kind: "existing"; slotId: string }
  | { kind: "new"; label: string };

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
  const matchedOtherIds: string[] = [];
  for (const slot of otherSlots) {
    const slotWindows = slot.usage?.windows;
    if (!slotWindows?.length) continue;
    let anchoredMatches = 0;
    let conflict = false;
    for (const sw of slotWindows) {
      const nw = nextById.get(sw.id);
      if (!nw) continue;
      if (!isAnchoredUsedWindow(sw, nowMs)) continue;
      const sPct = Math.max(0, Math.min(100, Math.round(sw.remainingPercent)));
      const nPct = Math.max(0, Math.min(100, Math.round(nw.remainingPercent)));
      const sReset = parseRealResetTs(sw.resetsAt)!;
      const nReset = parseRealResetTs(nw.resetsAt);
      if (
        nPct < 100 &&
        nReset !== null &&
        Math.abs(sReset - nReset) <= RESET_ANCHOR_TOLERANCE_MS &&
        nPct <= sPct + 2 &&
        sPct - nPct <= 15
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
  const matchedOtherSlotId = matchedOtherIds.length === 1 ? matchedOtherIds[0] : null;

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

/** Updates the currently active AGY account slot with fresh live usage data. */
export function syncActiveAgyAccountUsage(
  usage: AgentUsageSnapshot,
  fetchedAt: number,
  tier?: string | null
): AgyAccountLedger {
  const current = loadAgyAccountLedger();
  if (activeSyncPaused) return current;
  const capturedAt = fetchedAt > 0 ? fetchedAt : Date.now();
  let changed = false;

  const nextSlots = current.slots.map((slot) => {
    if (slot.id !== current.activeSlotId) return slot;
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
    changed = true;
    return {
      ...slot,
      tier: nextTier,
      usage,
      capturedAt,
    };
  });

  if (!changed) return current;
  return saveAgyAccountLedger({ ...current, slots: nextSlots });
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
  const activeSlot = saved.slots.find((s) => s.id === saved.activeSlotId) ?? result.activeSlot;
  return { ledger: saved, activeSlot, archivedLabel: result.archivedLabel };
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
