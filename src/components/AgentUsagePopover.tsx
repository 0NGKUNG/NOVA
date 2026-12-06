import React, { useMemo, useRef, useState } from "react";
import { createPortal } from "react-dom";
import { ChevronDown, Gauge, LogIn, RefreshCw } from "lucide-react";
import { AgentDefaultConfig, AgentDescriptor, AgentUsageSnapshot } from "../types";
import { novaApi } from "../lib/novaClient";
import { notifyIslandPopoverSelect } from "../lib/islandHover";
import { groupUsageWindows } from "../agents/registry";
import {
  invalidateAndRefreshAgentUsage,
  supportsLiveCliUsage,
  useAgentUsage,
} from "../agents/usageCache";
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
 * Normalizes verbose quota labels like "Weekly Limit Remaining" + "weekly"
 * into concise, non-redundant titles ("Weekly limit", "5-hour limit") since
 * the right-hand stat explicitly says "X% left".
 */
export function formatUsageWindowDisplay(
  name: string,
  windowTag?: string | null
): { label: string; badge: string | null } {
  const trimmed = name.trim();
  const stripped = trimmed.replace(/\s+remaining$/i, "").trim();
  const lower = stripped.toLowerCase();
  const tagLower = (windowTag ?? "").trim().toLowerCase();

  if (lower === "weekly limit" || lower === "weekly") {
    return { label: "Weekly limit", badge: null };
  }
  if (lower === "five hour limit" || lower === "5-hour limit" || lower === "5 hour limit") {
    return { label: "5-hour limit", badge: null };
  }

  const label = stripped || trimmed || "Usage";
  const badgeRedundant =
    !tagLower ||
    lower.includes(tagLower) ||
    (tagLower === "5h" && lower.includes("5-hour")) ||
    (tagLower === "5h" && lower.includes("five hour")) ||
    (tagLower === "weekly" && lower.includes("week"));

  return { label, badge: badgeRedundant ? null : (windowTag ?? null) };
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
            const display = formatUsageWindowDisplay(win.name, win.window);
            return (
              <div
                className="agent-usage-window-card"
                key={win.id}
                title={
                  resetInfo?.full
                    ? `${display.label}: ${remaining}% left · ${resetInfo.full}`
                    : `${display.label}: ${remaining}% left`
                }
              >
                <div className="agent-usage-window-row">
                  <span className="agent-usage-window-name">
                    {display.label}
                    {display.badge && <em>{display.badge}</em>}
                  </span>
                  <span className="agent-usage-window-stats">
                    {resetInfo && (
                      <small title={resetInfo.full}>↻ {resetInfo.short}</small>
                    )}
                    <b className={`tone-${tone}`}>{remaining}% left</b>
                  </span>
                </div>
                <div className="agent-usage-window-track">
                  <span
                    className={`tone-${tone}`}
                    style={{ width: `${remaining}%` }}
                  />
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
  const [switchingAccountId, setSwitchingAccountId] = useState<string | null>(null);
  const pickerRef = useRef<HTMLDivElement | null>(null);
  const menuRef = useRef<HTMLDivElement | null>(null);
  const liveUsage = supportsLiveCliUsage(descriptor.id);
  const { usage, fetchedAt, loading, error, refresh } = useAgentUsage(descriptor.id, {
    autoFetch: descriptor.available && liveUsage,
    background: true,
  });

  const supportsProfiles = descriptor.id === "codex_cli" || descriptor.id === "claude_cli";
  const profileChoices = useMemo(() => {
    if (!supportsProfiles) return [];
    const defaultLabel = agentConfig?.defaultAccountLabel?.trim() || "Default";
    const custom = (agentConfig?.accounts ?? []).map((a) => ({
      id: a.id,
      label: a.label,
      email: a.email ?? null,
    }));
    return [{ id: "default", label: defaultLabel, email: null }, ...custom];
  }, [agentConfig?.accounts, agentConfig?.defaultAccountLabel, supportsProfiles]);
  const activeProfileId = agentConfig?.activeAccountId?.trim() || "default";
  const activeProfile = profileChoices.find((p) => p.id === activeProfileId) ?? profileChoices[0];

  const lowestRemaining = useMemo(() => {
    if (!usage?.windows?.length) return null;
    let lowest: number | null = null;
    for (const win of usage.windows) {
      const pct = Math.max(0, Math.min(100, Math.round(win.remainingPercent)));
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
    measureWidth: () => 288,
    measureHeight: () => Math.min(430, menuRef.current?.scrollHeight ?? 240),
    minHeight: 100,
    gap: 7,
    margin: 8,
    preferMoreSpace: true,
    deps: [usage, loading, error, profileChoices.length, switchingAccountId],
  });

  const showUsage = () => {
    onOpen?.();
    setOpen(true);
    if (liveUsage) void refresh(false);
  };

  const handleQuickSwitchAccount = async (e: React.MouseEvent, targetId: string) => {
    notifyIslandPopoverSelect(e);
    if (switchingAccountId || targetId === activeProfileId) return;
    setSwitchingAccountId(targetId);
    try {
      const res = await novaApi.selectAgentAccount(descriptor.id, targetId);
      if (res.ok && liveUsage) {
        invalidateAndRefreshAgentUsage(descriptor.id);
      }
    } finally {
      setSwitchingAccountId(null);
    }
  };

  const label = descriptor.shortName;
  const triggerTone = lowestRemaining !== null ? getUsageTone(lowestRemaining) : null;
  const hasMultipleProfiles = profileChoices.length > 1;
  const triggerText =
    lowestRemaining !== null
      ? null
      : hasMultipleProfiles
        ? activeProfile?.label ?? "Account"
        : liveUsage
          ? "Usage"
          : "Account";

  return (
    <div className="agent-usage-picker" ref={pickerRef}>
      <button
        type="button"
        className={`agent-usage-trigger ${triggerTone ? `has-metric tone-${triggerTone}` : ""} ${open ? "is-open" : ""}`}
        aria-haspopup="dialog"
        aria-expanded={open}
        onClick={() => (open ? setOpen(false) : showUsage())}
        title={
          lowestRemaining !== null
            ? `View ${label} usage (${lowestRemaining}% left${hasMultipleProfiles && activeProfile ? ` · ${activeProfile.label}` : ""})`
            : `View ${label} account${hasMultipleProfiles && activeProfile ? ` (${activeProfile.label})` : ""}`
        }
      >
        <Gauge size={12} />
        {lowestRemaining !== null ? (
          <span className={`agent-usage-badge tone-${triggerTone}`}>{lowestRemaining}% left</span>
        ) : (
          <span>{triggerText}</span>
        )}
        <ChevronDown size={11} className={`agy-trigger-chev ${open ? "is-open" : ""}`} />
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
            aria-label={`${label} ${liveUsage ? "usage" : "account"}`}
          >
            <div className="agent-usage-header">
              <div>
                <Gauge size={12} />
                <strong>
                  {supportsProfiles && activeProfile && hasMultipleProfiles
                    ? `${label} · ${activeProfile.label}`
                    : liveUsage
                      ? `${label} Usage`
                      : `${label} Accounts`}
                </strong>
              </div>
              <span className="agent-usage-age">
                {liveUsage && fetchedAt > 0 && !loading ? formatFetchedAge(fetchedAt) : ""}
              </span>
              {liveUsage && (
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
              )}
            </div>
            {liveUsage ? (
              <AgentUsageWindowList
                usage={usage}
                loading={loading}
                error={error}
                onRetry={() => void refresh(true)}
              />
            ) : (
              <div className="agent-usage-state" style={{ padding: "8px 4px", fontSize: 11.5 }}>
                <span>
                  Active profile: <strong>{activeProfile?.label ?? "Default"}</strong>
                  {activeProfile?.email ? ` (${activeProfile.email})` : ""}
                </span>
              </div>
            )}
            {supportsProfiles && profileChoices.length > 0 && (
              <div className="island-account-switcher-block">
                <div className="island-account-pills" role="group" aria-label={`${label} profiles`}>
                  {profileChoices.map((prof) => {
                    const isActive = prof.id === activeProfileId;
                    return (
                      <button
                        key={prof.id}
                        type="button"
                        className={`island-account-pill ${isActive ? "is-active" : ""}`}
                        disabled={Boolean(switchingAccountId)}
                        title={prof.email ? `${prof.label} (${prof.email})` : prof.label}
                        onClick={(e) => void handleQuickSwitchAccount(e, prof.id)}
                      >
                        {prof.label}
                      </button>
                    );
                  })}
                </div>
              </div>
            )}
            <div className="agent-usage-footer">
              {descriptor.accountTier ? (
                <span className="agent-usage-tier-pill">{descriptor.accountTier}</span>
              ) : (
                <span />
              )}
              <button
                type="button"
                className="agent-usage-switch-btn"
                title={`Manage ${label} accounts in Settings`}
                onClick={(e) => {
                  notifyIslandPopoverSelect(e);
                  setOpen(false);
                  void novaApi.openHubWindow(descriptor.id === "agy" ? "agy_workspace" : "agents");
                }}
              >
                <LogIn size={11} />
                <span>{descriptor.id === "agy" ? "Switch account" : "Manage accounts"}</span>
              </button>
            </div>
          </div>,
          document.body
        )}
    </div>
  );
};
