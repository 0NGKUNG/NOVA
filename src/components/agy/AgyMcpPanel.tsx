import React from "react";
import { ChevronRight, Plus, RefreshCw, Trash2 } from "lucide-react";
import type { AgyAdminOverview } from "../../types";

export interface AgyMcpPanelProps {
  loading: boolean;
  totalMcpCount: number;
  mcpServers: AgyAdminOverview["mcpServers"];
  mcpName: string;
  mcpTarget: string;
  mcpArgs: string;
  mcpEnvText: string;
  mcpHeadersText: string;
  mcpAdvancedOpen: boolean;
  mutatingMcp: boolean;
  onRefresh: () => void;
  onMcpNameChange: (v: string) => void;
  onMcpTargetChange: (v: string) => void;
  onMcpArgsChange: (v: string) => void;
  onMcpEnvTextChange: (v: string) => void;
  onMcpHeadersTextChange: (v: string) => void;
  onToggleMcpAdvanced: () => void;
  onAddMcp: () => void;
  onMcpAction: (action: "enable" | "disable" | "remove", name: string) => void;
}

export const AgyMcpPanel: React.FC<AgyMcpPanelProps> = ({
  loading,
  totalMcpCount,
  mcpServers,
  mcpName,
  mcpTarget,
  mcpArgs,
  mcpEnvText,
  mcpHeadersText,
  mcpAdvancedOpen,
  mutatingMcp,
  onRefresh,
  onMcpNameChange,
  onMcpTargetChange,
  onMcpArgsChange,
  onMcpEnvTextChange,
  onMcpHeadersTextChange,
  onToggleMcpAdvanced,
  onAddMcp,
  onMcpAction,
}) => (
  <section className="agent-rail-panel agent-panel-enter" role="tabpanel">
    <div className="agent-rail-panel-head">
      <div>
        <h3>MCP Servers</h3>
        <p className="agent-rail-panel-desc">
          {totalMcpCount} configured server{totalMcpCount === 1 ? "" : "s"} synced with AGY CLI
        </p>
      </div>
      <button
        type="button"
        className="nova-btn nova-btn-ghost nova-btn-xs"
        disabled={loading}
        title="Reload MCP servers"
        onClick={onRefresh}
      >
        <RefreshCw size={12} className={loading ? "spinning" : undefined} />
        <span>Refresh</span>
      </button>
    </div>

    <div className="agy-mcp-form">
      <input
        type="text"
        className="nova-input"
        placeholder="Server name"
        value={mcpName}
        onChange={(e) => onMcpNameChange(e.target.value)}
      />
      <input
        type="text"
        className="nova-input"
        placeholder="Command or https:// URL"
        value={mcpTarget}
        onChange={(e) => onMcpTargetChange(e.target.value)}
      />
      <input
        type="text"
        className="nova-input"
        placeholder="Arguments (optional)"
        value={mcpArgs}
        onChange={(e) => onMcpArgsChange(e.target.value)}
      />
      <button
        type="button"
        className="nova-btn nova-btn-primary nova-btn-xs"
        disabled={!mcpName.trim() || !mcpTarget.trim() || mutatingMcp}
        onClick={onAddMcp}
      >
        <Plus size={13} />
        <span>Add MCP</span>
      </button>
    </div>

    <div className="settings-disclosure" style={{ marginTop: 2 }}>
      <button
        type="button"
        className="settings-disclosure-trigger"
        aria-expanded={mcpAdvancedOpen}
        onClick={onToggleMcpAdvanced}
      >
        <ChevronRight
          size={13}
          className={`settings-disclosure-chev ${mcpAdvancedOpen ? "is-open" : ""}`}
        />
        <span>Environment variables &amp; HTTP headers (optional)</span>
      </button>
      {mcpAdvancedOpen && (
        <div className="agy-mcp-advanced-grid">
          <div className="agy-mcp-advanced-field">
            <label>Env vars (KEY=VALUE, one per line)</label>
            <textarea
              className="nova-input agy-md-textarea"
              rows={3}
              placeholder={"GITHUB_TOKEN=ghp_...\nNODE_ENV=production"}
              value={mcpEnvText}
              onChange={(e) => onMcpEnvTextChange(e.target.value)}
            />
          </div>
          <div className="agy-mcp-advanced-field">
            <label>HTTP headers (Key: Value, one per line)</label>
            <textarea
              className="nova-input agy-md-textarea"
              rows={3}
              placeholder="Authorization: Bearer ..."
              value={mcpHeadersText}
              onChange={(e) => onMcpHeadersTextChange(e.target.value)}
            />
          </div>
        </div>
      )}
    </div>

    <div className="agy-plugin-list">
      {mcpServers.length === 0 ? (
        <div className="settings-empty-note">No MCP servers configured.</div>
      ) : (
        mcpServers.map((srv) => (
          <div key={`${srv.source}:${srv.name}`} className="agy-plugin-row">
            <div className="agy-plugin-info">
              <div className="agy-plugin-title-row">
                <strong>{srv.name}</strong>
                <span className={srv.enabled ? "badge-ok" : "badge-warn"}>
                  {srv.enabled ? "Active" : "Disabled"}
                </span>
                <span className="workspace-chip">{srv.source}</span>
              </div>
              {(srv.command ||
                srv.url ||
                (srv.envKeys?.length ?? 0) > 0 ||
                (srv.headerKeys?.length ?? 0) > 0) && (
                <div className="agy-plugin-meta">
                  {(srv.url || srv.command) && (
                    <code>
                      {srv.url || [srv.command, ...(srv.args ?? [])].filter(Boolean).join(" ")}
                    </code>
                  )}
                  {(srv.envKeys ?? []).map((k) => (
                    <span key={`env:${k}`} className="workspace-chip">
                      env:{k}
                    </span>
                  ))}
                  {(srv.headerKeys ?? []).map((k) => (
                    <span key={`hdr:${k}`} className="workspace-chip">
                      hdr:{k}
                    </span>
                  ))}
                </div>
              )}
            </div>
            {!srv.managedByPlugin && (
              <div className="nova-btn-group">
                <button
                  type="button"
                  className="nova-btn nova-btn-ghost nova-btn-xs"
                  disabled={mutatingMcp}
                  onClick={() =>
                    onMcpAction(srv.enabled ? "disable" : "enable", srv.name)
                  }
                >
                  {srv.enabled ? "Disable" : "Enable"}
                </button>
                <button
                  type="button"
                  className="nova-btn nova-btn-deny nova-btn-xs"
                  title="Remove MCP server"
                  aria-label={`Remove ${srv.name}`}
                  disabled={mutatingMcp}
                  onClick={() => onMcpAction("remove", srv.name)}
                >
                  <Trash2 size={11} />
                </button>
              </div>
            )}
          </div>
        ))
      )}
    </div>
  </section>
);
