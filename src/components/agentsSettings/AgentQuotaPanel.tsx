import React from "react";
import { LogIn, RefreshCw } from "lucide-react";
import { AgentDescriptor, AgentUsageSnapshot } from "../../types";
import { formatRelativeTime } from "../../lib/timeFormat";
import type { AgyAdminHeaderActions } from "../AgyWorkspaceAdminSection";
import { AgentUsageWindowList } from "../AgentUsagePopover";

export const AgentQuotaPanel: React.FC<{
  agent: AgentDescriptor;
  usage: AgentUsageSnapshot | null;
  fetchedAt: number;
  loading: boolean;
  error: string | null;
  onRefresh: () => void;
  agyAdmin?: AgyAdminHeaderActions;
}> = ({ agent, usage, fetchedAt, loading, error, onRefresh, agyAdmin }) => (
  <section className="agent-rail-panel agent-panel-enter" role="tabpanel">
    <div className="agent-rail-panel-head">
      <div className="agent-quota-title-col">
        <h3>Usage &amp; Quota</h3>
        <p className="agent-rail-panel-desc">
          {agent.accountTier || agent.displayName}
          {fetchedAt > 0 && !loading
            ? ` · Updated ${formatRelativeTime(fetchedAt, { style: "fetched" })}`
            : ""}
        </p>
      </div>
      <div className="agent-usage-head-actions">
        {agent.id === "agy" && agyAdmin && (
          <button
            type="button"
            className="nova-btn nova-btn-ghost nova-btn-xs agent-account-action-btn"
            disabled={agyAdmin.loginPhase !== "idle" || !agyAdmin.cliAvailable}
            title="Sign in or switch Google account via official agy acp --login"
            onClick={() => agyAdmin.onStartSwitchAccount()}
          >
            <LogIn size={12} />
            <span>{agyAdmin.loginPhase === "starting" ? "Opening…" : "Switch account"}</span>
          </button>
        )}
        <button type="button" className="nova-btn nova-btn-ghost nova-btn-xs agent-account-action-btn" disabled={loading} title={`Refresh ${agent.shortName} usage`} onClick={onRefresh}>
          <RefreshCw size={12} className={loading ? "spinning" : undefined} />
          <span>Refresh</span>
        </button>
      </div>
    </div>

    <div className="agent-settings-usage agent-rail-usage-body">
      <AgentUsageWindowList usage={usage} loading={loading} error={error} onRetry={onRefresh} />
    </div>
    {agent.id === "agy" && (
      <div className="agy-usage-constraint-note" role="note">
        <strong>Shared Antigravity profile · Single account only</strong>
        <span>
          Antigravity CLI and Antigravity Desktop share one active Google account profile and do
          not support multiple simultaneous accounts. Using Switch account replaces the signed-in
          account across both NOVA and Antigravity Desktop.
        </span>
      </div>
    )}
  </section>
);
