import React from "react";
import { ArrowUpCircle, Monitor, RotateCcw, Star, Terminal } from "lucide-react";
import { AgentDescriptor, AgentUsageSnapshot } from "../../types";
import { pathBasename } from "../../lib/pathUtils";
import type { AgyAdminHeaderActions, AgyDesktopAppRailIntegration } from "../AgyWorkspaceAdminSection";

export function computeLowestRemaining(usage: AgentUsageSnapshot | null): number | null {
  if (!usage?.windows?.length) return null;
  let lowest: number | null = null;
  for (const win of usage.windows) {
    const pct = Math.max(0, Math.min(100, Math.round(win.remainingPercent)));
    if (lowest === null || pct < lowest) lowest = pct;
  }
  return lowest;
}

export const AgentRailSummaryBox: React.FC<{
  agent: AgentDescriptor;
  isDefault: boolean;
  onSetDefault: () => void;
  desktopApp?: AgyDesktopAppRailIntegration;
  hooksStatus?: { installed: boolean; path?: string };
  agyAdmin?: AgyAdminHeaderActions;
  refreshAction?: { refreshing: boolean; onRefresh: () => void };
}> = ({
  agent,
  isDefault,
  onSetDefault,
  desktopApp,
  hooksStatus,
  agyAdmin,
  refreshAction,
}) => {
  const cliFileName = pathBasename(agent.cliPath) || undefined;
  const effectiveHooks = desktopApp
    ? { installed: desktopApp.hooksInstalled, path: desktopApp.hooksJsonPath }
    : hooksStatus;
  const summaryTitle = !agent.available
    ? "Not Found"
    : agent.accountTier ||
      (agent.id === "codex_cli"
        ? "Codex"
        : agent.id === "claude_cli"
          ? "Claude Code"
          : "Detected");
  const capabilityPills: string[] = [];
  if (agent.capabilities.persistentStream) capabilityPills.push("Warm ACP");
  if (agent.capabilities.resume) capabilityPills.push("Resume");
  if (agent.capabilities.imageAttachments) capabilityPills.push("Images");

  return (
    <div className="agent-rail-summary">
      <div className="agent-rail-summary-status">
        <span
          className={`agent-tab-status-dot ${agent.available ? "is-ok" : "is-warn"}`}
          aria-hidden="true"
        />
        <span className={`agent-rail-summary-title ${!agent.available ? "is-warn" : "is-ok"}`}>
          {summaryTitle}
        </span>
      </div>

      {effectiveHooks ? (
        <div className="agent-rail-surface-rows">
          <div className="agent-rail-surface-row" title={agent.cliPath || undefined}>
            <span className="agent-rail-surface-name is-mono">
              <Terminal size={12} />
              <span>{cliFileName || agent.shortName}</span>
            </span>
            <span className="agent-rail-surface-val">
              {agent.cliVersion ? `v${agent.cliVersion}` : agent.available ? "Ready" : "Missing"}
            </span>
          </div>
          <div
            className="agent-rail-surface-row"
            title={effectiveHooks.path ? `Hooks file: ${effectiveHooks.path}` : undefined}
          >
            <span className="agent-rail-surface-name">
              <Monitor size={12} />
              <span>App Hooks</span>
            </span>
            <span
              className={`agent-rail-surface-val ${effectiveHooks.installed ? "is-ok" : "is-warn"}`}
            >
              {effectiveHooks.installed && (
                <span className="agent-rail-mini-dot is-ok" aria-hidden="true" />
              )}
              <span>{effectiveHooks.installed ? "Active" : "Off"}</span>
            </span>
          </div>
        </div>
      ) : (
        <>
          {(cliFileName || agent.cliVersion) && (
            <div className="agent-rail-surface-rows">
              <div className="agent-rail-surface-row" title={agent.cliPath || undefined}>
                <span className="agent-rail-surface-name is-mono">
                  <Terminal size={12} />
                  <span>{cliFileName || agent.shortName}</span>
                </span>
                {agent.cliVersion && (
                  <span className="agent-rail-surface-val">v{agent.cliVersion}</span>
                )}
              </div>
            </div>
          )}

          {capabilityPills.length > 0 && (
            <div className="agent-rail-summary-caps">{capabilityPills.join(" · ")}</div>
          )}
        </>
      )}

      <div className="agent-rail-summary-controls">
        <button
          type="button"
          className={`agent-rail-default-btn ${isDefault ? "is-default" : ""}`}
          disabled={isDefault || !agent.available}
          aria-pressed={isDefault}
          title={
            isDefault
              ? `${agent.displayName} is the default agent for new chats`
              : !agent.available
                ? "Install CLI to set as default"
                : `Use ${agent.displayName} as default for new chats`
          }
          onClick={onSetDefault}
        >
          <Star size={12} fill={isDefault ? "currentColor" : "none"} />
          <span>{isDefault ? "Default agent" : "Set as default"}</span>
        </button>

        {agyAdmin ? (
          <div
            className="agent-rail-cli-actions"
            role="group"
            aria-label="Antigravity CLI maintenance"
          >
            <button
              type="button"
              className="agent-rail-cli-action-btn"
              disabled={agyAdmin.resettingWorkers || !agyAdmin.cliAvailable}
              title="Restart idle warm agy CLI workers so account, plugin, or MCP changes apply immediately"
              onClick={agyAdmin.onResetWorkers}
            >
              <RotateCcw
                size={11}
                className={agyAdmin.resettingWorkers ? "spinning" : undefined}
              />
              <span>Restart</span>
            </button>
            <button
              type="button"
              className="agent-rail-cli-action-btn"
              disabled={agyAdmin.updatingCli || !agyAdmin.cliAvailable}
              title="Check for and install Antigravity CLI updates"
              onClick={agyAdmin.onRunUpdate}
            >
              <ArrowUpCircle size={11} />
              <span>{agyAdmin.updatingCli ? "Checking…" : "Update"}</span>
            </button>
          </div>
        ) : refreshAction ? (
          <div
            className="agent-rail-cli-actions is-single"
            role="group"
            aria-label={`${agent.displayName} profile actions`}
          >
            <button
              type="button"
              className="agent-rail-cli-action-btn"
              disabled={refreshAction.refreshing}
              title={`Refresh ${agent.displayName} workspace and profile metadata`}
              onClick={refreshAction.onRefresh}
            >
              <RotateCcw
                size={11}
                className={refreshAction.refreshing ? "spinning" : undefined}
              />
              <span>{refreshAction.refreshing ? "Refreshing…" : "Refresh"}</span>
            </button>
          </div>
        ) : null}
      </div>
    </div>
  );
};
