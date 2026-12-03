import { useCallback, useEffect, useRef, useState } from "react";
import { AgentProvider, AgentUsageSnapshot } from "../types";
import { novaApi } from "../lib/novaClient";

interface UsageCacheEntry {
  data: AgentUsageSnapshot;
  fetchedAt: number;
}

const CLIENT_USAGE_TTL_MS = 30_000;
const USAGE_INVALIDATE_STORAGE_KEY = "nova_usage_invalidate";
const usageCache: Partial<Record<AgentProvider, UsageCacheEntry>> = {};
const inflightUsage: Partial<Record<AgentProvider, Promise<UsageCacheEntry>>> = {};
const invalidationListeners = new Set<(provider: AgentProvider) => void>();
const primeListeners = new Set<(provider: AgentProvider, entry: UsageCacheEntry) => void>();

export function getCachedAgentUsage(provider: AgentProvider): UsageCacheEntry | null {
  return usageCache[provider] ?? null;
}

/**
 * Seeds the in-memory usage cache with an already-fetched snapshot (avoiding a redundant CLI call)
 * and notifies any other open NOVA windows to refresh.
 */
export function primeAgentUsage(
  provider: AgentProvider,
  data: AgentUsageSnapshot,
  fetchedAt: number = Date.now()
): void {
  const entry: UsageCacheEntry = { data, fetchedAt };
  usageCache[provider] = entry;
  delete inflightUsage[provider];
  for (const listener of primeListeners) {
    listener(provider, entry);
  }
  try {
    localStorage.setItem(
      USAGE_INVALIDATE_STORAGE_KEY,
      JSON.stringify({ provider, ts: fetchedAt })
    );
  } catch {
    // ignore storage errors
  }
}

/** Clears cached usage for `provider` across this window AND any other open NOVA windows. */
export function invalidateAndRefreshAgentUsage(provider: AgentProvider): void {
  delete usageCache[provider];
  delete inflightUsage[provider];
  for (const listener of invalidationListeners) {
    listener(provider);
  }
  try {
    localStorage.setItem(
      USAGE_INVALIDATE_STORAGE_KEY,
      JSON.stringify({ provider, ts: Date.now() })
    );
  } catch {
    // ignore storage errors
  }
}

export async function fetchAgentUsage(
  provider: AgentProvider,
  options?: { force?: boolean; background?: boolean }
): Promise<UsageCacheEntry> {
  const force = Boolean(options?.force);
  const background = Boolean(options?.background);
  const existing = usageCache[provider];
  if (!force && existing && Date.now() - existing.fetchedAt < CLIENT_USAGE_TTL_MS) {
    return existing;
  }
  if (!force && inflightUsage[provider]) {
    return inflightUsage[provider]!;
  }

  const req = novaApi
    .refreshAgentUsage(provider, force, background)
    .then((result) => {
      if (!result.ok || !result.usage) {
        throw new Error(result.error || `Could not read ${provider} usage.`);
      }
      const entry: UsageCacheEntry = {
        data: result.usage,
        fetchedAt: Date.now(),
      };
      usageCache[provider] = entry;
      return entry;
    })
    .finally(() => {
      if (inflightUsage[provider] === req) {
        delete inflightUsage[provider];
      }
    });

  inflightUsage[provider] = req;
  return req;
}

export function useAgentUsage(
  provider: AgentProvider,
  options?: { autoFetch?: boolean }
): {
  usage: AgentUsageSnapshot | null;
  fetchedAt: number;
  loading: boolean;
  error: string | null;
  refresh: (force?: boolean) => Promise<void>;
} {
  const autoFetch = options?.autoFetch ?? false;
  const [usage, setUsage] = useState<AgentUsageSnapshot | null>(
    () => getCachedAgentUsage(provider)?.data ?? null
  );
  const [fetchedAt, setFetchedAt] = useState<number>(
    () => getCachedAgentUsage(provider)?.fetchedAt ?? 0
  );
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const providerRef = useRef(provider);
  providerRef.current = provider;

  useEffect(() => {
    const cached = getCachedAgentUsage(provider);
    setUsage(cached?.data ?? null);
    setFetchedAt(cached?.fetchedAt ?? 0);
    setError(null);
  }, [provider]);

  const refresh = useCallback(
    async (force = false) => {
      setLoading(true);
      setError(null);
      try {
        const entry = await fetchAgentUsage(provider, { force });
        if (providerRef.current === provider) {
          setUsage(entry.data);
          setFetchedAt(entry.fetchedAt);
        }
      } catch (cause) {
        if (providerRef.current === provider) {
          setError(
            cause instanceof Error ? cause.message : `Failed to query ${provider} usage.`
          );
        }
      } finally {
        if (providerRef.current === provider) {
          setLoading(false);
        }
      }
    },
    [provider]
  );

  useEffect(() => {
    if (autoFetch) {
      void refresh(false);
    }
  }, [autoFetch, refresh]);

  // Auto-refresh immediately if another tab/window switches accounts or resets CLI workers
  useEffect(() => {
    const onInvalidate = (target: AgentProvider) => {
      if (target !== providerRef.current) return;
      delete usageCache[target];
      delete inflightUsage[target];
      void refresh(true);
    };
    const onPrime = (target: AgentProvider, entry: UsageCacheEntry) => {
      if (target !== providerRef.current) return;
      setUsage(entry.data);
      setFetchedAt(entry.fetchedAt);
      setError(null);
      setLoading(false);
    };
    invalidationListeners.add(onInvalidate);
    primeListeners.add(onPrime);

    const onStorage = (ev: StorageEvent) => {
      if (ev.key !== USAGE_INVALIDATE_STORAGE_KEY || !ev.newValue) return;
      try {
        const parsed = JSON.parse(ev.newValue) as { provider?: AgentProvider };
        if (parsed.provider === providerRef.current) {
          onInvalidate(parsed.provider);
        }
      } catch {
        // ignore malformed storage event
      }
    };
    window.addEventListener("storage", onStorage);
    return () => {
      invalidationListeners.delete(onInvalidate);
      primeListeners.delete(onPrime);
      window.removeEventListener("storage", onStorage);
    };
  }, [refresh]);

  return { usage, fetchedAt, loading, error, refresh };
}
