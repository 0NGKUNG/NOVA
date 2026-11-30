import React, { useMemo, useRef, useState } from "react";
import { createPortal } from "react-dom";
import { ChevronDown, Gauge, LogIn, RefreshCw } from "lucide-react";
import { AgentDefaultConfig, AgentDescriptor, AgentUsageSnapshot } from "../types";
import { novaApi } from "../lib/novaClient";
import { notifyIslandPopoverSelect } from "../lib/islandHover";
import { groupUsageWindows } from "../agents/registry";
import { invalidateAndRefreshAgentUsage, useAgentUsage } from "../agents/usageCache";
import { useIslandPopover } from "./IslandPopover";

export function getUsageTone(remainingPct: number): "ok" | "warn" | "low" {
  if (remainingPct < 20) return "low";
  if (remainingPct < 50) return "warn";
  return "ok";
}

export function formatResetCountdown(
  resetIso?: string | null
): { short: string; full: string } | null {
  if (!resetIso) return null;
  const resetAt = Date.parse(resetIso);
  if (!Number.isFinite(resetAt) || resetAt <= Date.UTC(2000, 0, 1)) return null;
  const full = `Resets ${new Date(resetAt).toLocaleString()}`;
  const diffSec = Math.max(0, Math.round((resetAt - Date.now()) / 1000));
  if (diffSec <= 30) return { short: "now", full };
  const mins = Math.floor(diffSec / 60);
  if (mins < 60) return { short: `${mins}m`, full };
  const hours = Math.floor(mins / 60);
  const remMins = mins % 60;
  if (hours < 24) {
    return { short: remMins > 0 ? `${hours}h ${remMins}m` : `${hours}h`, full };
  }
  const days = Math.floor(hours / 24);
  const remHours = hours % 24;
  return { short: remHours > 0 ? `${days}d ${remHours}h` : `${days}d`, full };
}

export function formatFetchedAge(fetchedAt: number): string {
  if (!fetchedAt) return "";
  const sec = Math.max(0, Math.floor((Date.now() - fetchedAt) / 1000));
  if (sec < 15) return "Just now";
  if (sec < 60) return `${sec}s ago`;
  const mins = Math.floor(sec / 60);
  return `${mins}m ago`;
}

/**
 * Renders an agent's rate-limit windows grouped properly under each group heading.
 * Reused in both the Island usage popover and Hub Settings -> Agents cards.
 */
export const AgentUsageWindowList: React.FC<{
  usage: AgentUsageSnapshot | null;
  loading: boolean;
  error: string | null;
  onRetry: () => void;
}> = ({ usage, loading, error, onRetry }) => {
  const groups = useMemo(
    () => (usage ? groupUsageWindows(usage.windows) : []),
    [usage]
  );

  return (
    <div
      className="agent-usage-panel"
      data-group-count={groups.length}
      role="status"
    >
      {loading && !usage && (
        <div className="agent-usage-state">
          <RefreshCw size={12} className="spinning" />
          <span>Checking current usage…</span>
        </div>
      )}
      {error && (
        <div className="agent-usage-state is-error">
          <span>{error}</span>
          <button type="button" className="agent-usage-retry" onClick={onRetry}>
            Retry
          </button>
        </div>
      )}
      {usage && usage.windows.length === 0 && !loading && (
        <div className="agent-usage-state">
          <span>No usage windows reported.</span>
        </div>
      )}
      {groups.map((section, idx) => (
        <div
          className="agent-usage-window-group"
          key={section.group ?? `group-${idx}`}
        >
          {section.group && (
            <div className="agent-usage-window-group-title">{section.group}</div>
          )}
          {section.windows.map((win) => {
            const remaining = Math.max(0, Math.min(100, Math.round(win.remainingPercent)));
            const tone = getUsageTone(remaining);
            const resetInfo = formatResetCountdown(win.resetsAt);
            return (
              <div
                className="agent-usage-window-card"
                key={win.id}
                title={
                  resetInfo?.full ||
                  `${win.name}${win.window ? ` · ${win.window}` : ""}`
                }
              >
                <div className="agent-usage-window-row">
                  <span className="agent-usage-window-name">
                    {win.name}
                    {win.window && <em>{win.window}</em>}
                  </span>
                  <span className="agent-usage-window-stats">
                    {resetInfo && <small>↻ {resetInfo.short}</small>}
                    <b className={`tone-${tone}`}>{remaining}%</b>
                  </span>
                </div>
                <div className="agent-usage-window-track">
                  <span className={`tone-${tone}`} style={{ width: `${remaining}%` }} />
                </div>
              </div>
            );
          })}
        </div>
      ))}
    </div>
  );
};

export const AgentUsagePopover: React.FC<{
  descriptor: AgentDescriptor;
  agentConfig?: AgentDefaultConfig;
  onOpen?: () => void;
}> = ({ descriptor, agentConfig, onOpen }) => {
  const [open, setOpen] = useState(false);
  const [switchingAccount, setSwitchingAccount] = useState(false);
  const pickerRef = useRef<HTMLDivElement | null>(null);
  const menuRef = useRef<HTMLDivElement | null>(null);

  const { usage, fetchedAt, loading, error, refresh } = useAgentUsage(descriptor.id, {
    autoFetch: descriptor.available,
  });

  const codexAccounts = useMemo(() => {
    if (descriptor.id !== "codex_cli") return [];
    const custom = agentConfig?.accounts ?? [];
    const activeId =
      agentConfig?.activeAccountId && custom.some((a) => a.id === agentConfig.activeAccountId)
        ? agentConfig.activeAccountId
        : "default";
    return [
      { id: "default", label: "Default", active: activeId === "default" },
      ...custom.map((a) => ({ id: a.id, label: a.label, active: activeId === a.id })),
    ];
  }, [descriptor.id, agentConfig?.activeAccountId, agentConfig?.accounts]);

  const lowestRemaining = useMemo(() => {
    if (!usage?.windows?.length) return null;
    let lowest: number | null = null;
    for (const win of usage.windows) {
      const pct = Math.max(0, Math.min(100, win.remainingPercent));
      if (lowest === null || pct < lowest) lowest = pct;
    }
    return lowest;
  }, [usage]);

  const position = useIslandPopover({
    open,
    onClose: () => setOpen(false),
    containerRef: pickerRef,
    menuRef,
    triggerSelector: ".agent-usage-trigger",
    measureWidth: () => 276,
    measureHeight: () => Math.min(310, menuRef.current?.scrollHeight ?? 210),
    minHeight: 100,
    gap: 7,
    margin: 8,
    deps: [usage, loading, error, codexAccounts.length],
  });

  const showUsage = () => {
    onOpen?.();
    setOpen(true);
    void refresh(false);
  };

  const label = descriptor.shortName;

  return (
    <div className="agent-usage-picker" ref={pickerRef}>
      <button
        type="button"
        className={`agent-usage-trigger ${open ? "is-open" : ""}`}
        aria-haspopup="dialog"
        aria-expanded={open}
        onClick={() => (open ? setOpen(false) : showUsage())}
        title={`View ${label} usage`}
      >
        <Gauge size={11} />
        <span>Usage</span>
        {lowestRemaining !== null && (
          <b className={`agent-usage-badge tone-${getUsageTone(lowestRemaining)}`}>
            {lowestRemaining}%
          </b>
        )}
        <ChevronDown size={10} className={open ? "is-open" : ""} />
      </button>
      {open &&
        createPortal(
          <div
            ref={menuRef}
            className="agent-usage-menu is-portaled"
            data-nova-island-hover-region={position ? "true" : undefined}
            style={{
              top: `${position?.top ?? -10000}px`,
              left: `${position?.left ?? 8}px`,
              maxHeight: position ? `${position.maxHeight}px` : undefined,
              visibility: position ? "visible" : "hidden",
            }}
            role="dialog"
            aria-label={`${label} usage`}
          >
            <div className="agent-usage-header">
              <div>
                <Gauge size={12} />
                <strong>{label} Usage</strong>
              </div>
              <span className="agent-usage-age">
                {fetchedAt > 0 && !loading ? formatFetchedAge(fetchedAt) : ""}
              </span>
              <button
                type="button"
                className="agent-usage-refresh"
                aria-label="Refresh usage"
                title="Refresh usage"
                disabled={loading}
                onClick={() => void refresh(true)}
              >
                <RefreshCw size={11} className={loading ? "spinning" : undefined} />
              </button>
            </div>
            <AgentUsageWindowList
              usage={usage}
              loading={loading}
              error={error}
              onRetry={() => void refresh(true)}
            />
            {descriptor.id === "agy" && (
              <div className="agent-usage-footer">
                {descriptor.accountTier ? (
                  <span className="agent-usage-tier-pill">{descriptor.accountTier}</span>
                ) : (
                  <span className="agent-usage-tier-muted">Antigravity CLI</span>
                )}
                <button
                  type="button"
                  className="agent-usage-switch-btn"
                  title="Switch Google account in AGY CLI Workspace"
                  onClick={(e) => {
                    notifyIslandPopoverSelect(e);
                    setOpen(false);
                    void novaApi.openHubWindow("agy_workspace");
                  }}
                >
                  <LogIn size={11} />
                  <span>Switch account</span>
                </button>
              </div>
            )}
            {descriptor.id === "codex_cli" && (
              <div className="agent-usage-footer agent-usage-footer-col">
                {codexAccounts.length > 1 && (
                  <div className="island-account-pills" role="group" aria-label="Codex accounts">
                    {codexAccounts.map((acc) => (
                      <button
                        key={acc.id}
                        type="button"
                        disabled={acc.active || switchingAccount}
                        className={`island-account-pill ${acc.active ? "is-active" : ""}`}
                        onClick={async (e) => {
                          notifyIslandPopoverSelect(e);
                          setSwitchingAccount(true);
                          try {
                            const r = await novaApi.selectAgentAccount("codex_cli", acc.id);
                            if (r.ok) {
                              invalidateAndRefreshAgentUsage("codex_cli");
                            }
                          } finally {
                            setSwitchingAccount(false);
                          }
                        }}
                      >
                        {acc.label}
                      </button>
                    ))}
                  </div>
                )}
                <div className="agent-usage-footer-row">
                  <span className="agent-usage-tier-muted">
                    {codexAccounts.find((a) => a.active)?.label ?? "Default"} account
                  </span>
                  <button
                    type="button"
                    className="agent-usage-switch-btn"
                    title="Manage Codex accounts & monitor all quotas in Settings"
                    onClick={(e) => {
                      notifyIslandPopoverSelect(e);
                      setOpen(false);
                      void novaApi.openHubWindow("agents");
                    }}
                  >
                    <LogIn size={11} />
                    <span>Accounts</span>
                  </button>
                </div>
              </div>
            )}
          </div>,
          document.body
        )}
    </div>
  );
};
