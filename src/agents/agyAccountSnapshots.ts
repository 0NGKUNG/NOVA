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

export function addAgyAccountSlot(label?: string): {
  ledger: AgyAccountLedger;
  created: AgySavedAccountSlot;
} {
  const current = loadAgyAccountLedger();
  const cleanLabel = label?.trim().slice(0, 40) || `Account ${current.slots.length + 1}`;
  const created: AgySavedAccountSlot = {
    id: `agy-${Date.now().toString(36)}-${Math.random().toString(36).slice(2, 6)}`,
    label: cleanLabel,
    tier: null,
    usage: null,
    capturedAt: 0,
  };
  const ledger = saveAgyAccountLedger({
    ...current,
    slots: [...current.slots, created],
  });
  return { ledger, created };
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

export function setActiveAgyAccountSlot(slotId: string): AgyAccountLedger {
  const current = loadAgyAccountLedger();
  if (!current.slots.some((s) => s.id === slotId) || current.activeSlotId === slotId) {
    return current;
  }
  return saveAgyAccountLedger({ ...current, activeSlotId: slotId });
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
