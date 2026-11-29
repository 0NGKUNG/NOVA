import { useCallback, useEffect, useRef, useState } from "react";
import { AgentProvider, AgentUsageSnapshot } from "../types";
import { novaApi } from "../lib/novaClient";

interface UsageCacheEntry {
  data: AgentUsageSnapshot;
  fetchedAt: number;
}

const CLIENT_USAGE_TTL_MS = 30_000;
const usageCache: Partial<Record<AgentProvider, UsageCacheEntry>> = {};
const inflightUsage: Partial<Record<AgentProvider, Promise<UsageCacheEntry>>> = {};

export function getCachedAgentUsage(provider: AgentProvider): UsageCacheEntry | null {
  return usageCache[provider] ?? null;
}

export async function fetchAgentUsage(
  provider: AgentProvider,
  options?: { force?: boolean }
): Promise<UsageCacheEntry> {
  const force = Boolean(options?.force);
  const existing = usageCache[provider];
  if (!force && existing && Date.now() - existing.fetchedAt < CLIENT_USAGE_TTL_MS) {
    return existing;
  }
  if (!force && inflightUsage[provider]) {
    return inflightUsage[provider]!;
  }

  const req = novaApi
    .refreshAgentUsage(provider, force)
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
            cause instanceof Error
              ? cause.message
              : `Failed to query ${provider} usage.`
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

  return { usage, fetchedAt, loading, error, refresh };
}
