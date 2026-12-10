import React from "react";
import {
  ChevronDown,
  ChevronRight,
  Download,
  FolderOpen,
  KeyRound,
  Link2,
  RefreshCw,
  Search,
  Terminal,
  Trash2,
} from "lucide-react";
import type { AgyAdminOverview } from "../../types";
import { novaApi } from "../../lib/novaClient";
import { pickDirectoryDialog } from "../../lib/nativeDialog";
import { NovaSwitch } from "../NovaSwitch";

export interface AgyPluginsPanelProps {
  loading: boolean;
  hasOverview: boolean;
  selectedWorkspace: string;
  enabledPluginsCount: number;
  totalPluginsCount: number;
  filteredPlugins: AgyAdminOverview["plugins"];
  pluginQuery: string;
  togglingPlugin: string | null;
  expandedPlugin: string | null;
  installOpen: boolean;
  installTarget: string;
  linkMarketplace: string;
  linkTarget: string;
  managingPlugin: boolean;
  confirmUninstallPlugin: string | null;
  onRefresh: () => void;
  onPluginQueryChange: (q: string) => void;
  onToggleInstallOpen: () => void;
  onInstallTargetChange: (v: string) => void;
  onLinkMarketplaceChange: (v: string) => void;
  onLinkTargetChange: (v: string) => void;
  onToggleExpandPlugin: (name: string) => void;
  onTogglePlugin: (name: string, nextEnable: boolean) => void;
  onConfirmUninstallPlugin: (name: string) => void;
  onPluginManage: (
    action: "install" | "uninstall" | "validate" | "import" | "link",
    target: string,
    marketplace?: string
  ) => void;
}

export const AgyPluginsPanel: React.FC<AgyPluginsPanelProps> = ({
  loading,
  hasOverview,
  selectedWorkspace,
  enabledPluginsCount,
  totalPluginsCount,
  filteredPlugins,
  pluginQuery,
  togglingPlugin,
  expandedPlugin,
  installOpen,
  installTarget,
  linkMarketplace,
  linkTarget,
  managingPlugin,
  confirmUninstallPlugin,
  onRefresh,
  onPluginQueryChange,
  onToggleInstallOpen,
  onInstallTargetChange,
  onLinkMarketplaceChange,
  onLinkTargetChange,
  onToggleExpandPlugin,
  onTogglePlugin,
  onConfirmUninstallPlugin,
  onPluginManage,
}) => (
  <section className="agent-rail-panel agent-panel-enter" role="tabpanel">
    <div className="agent-rail-panel-head">
      <div>
        <h3>Plugins</h3>
        <p className="agent-rail-panel-desc">
          {enabledPluginsCount} of {totalPluginsCount} enabled in Antigravity
        </p>
      </div>
      <div className="agent-rail-panel-head-actions">
        <button
          type="button"
          className="nova-btn nova-btn-ghost nova-btn-xs"
          disabled={loading}
          title="Reload installed plugins"
          onClick={onRefresh}
        >
          <RefreshCw size={12} className={loading ? "spinning" : undefined} />
          <span>Refresh</span>
        </button>
      </div>
    </div>

    <div className="agy-custom-toolbar">
      <div className="history-search-box" style={{ flex: 1, minWidth: 180 }}>
        <Search size={12} />
        <input
          type="text"
          placeholder="Search plugins and bundled skills…"
          value={pluginQuery}
          onChange={(e) => onPluginQueryChange(e.target.value)}
        />
      </div>
      <button
        type="button"
        className={`nova-btn nova-btn-xs ${installOpen ? "nova-btn-primary" : "nova-btn-ghost"}`}
        onClick={onToggleInstallOpen}
      >
        <Download size={12} />
        <span>Install / Import</span>
      </button>
    </div>

    {installOpen && (
      <div className="agy-install-drawer">
        <div className="agy-install-row">
          <input
            type="text"
            className="nova-input"
            placeholder="Plugin folder path or marketplace slug (e.g. plugin@marketplace)"
            value={installTarget}
            onChange={(e) => onInstallTargetChange(e.target.value)}
            onKeyDown={(e) => {
              if (e.key === "Enter" && installTarget.trim()) {
                onPluginManage("install", installTarget);
              }
            }}
          />
          <button
            type="button"
            className="nova-btn nova-btn-ghost nova-btn-xs"
            title="Browse local plugin directory"
            onClick={async () => {
              const picked = await pickDirectoryDialog("Select AGY plugin folder");
              if (picked) onInstallTargetChange(picked);
            }}
          >
            <FolderOpen size={12} />
            <span>Browse</span>
          </button>
          <button
            type="button"
            className="nova-btn nova-btn-primary nova-btn-xs"
            disabled={!installTarget.trim() || managingPlugin}
            onClick={() => onPluginManage("install", installTarget)}
          >
            <span>{managingPlugin ? "Working…" : "Install"}</span>
          </button>
        </div>
        <div className="agy-install-import-row">
          <span className="muted-note" style={{ fontSize: 11.5 }}>
            Or import existing plugins:
          </span>
          <button
            type="button"
            className="nova-btn nova-btn-ghost nova-btn-xs"
            disabled={managingPlugin}
            onClick={() => onPluginManage("import", "claude")}
          >
            Import from Claude
          </button>
          <button
            type="button"
            className="nova-btn nova-btn-ghost nova-btn-xs"
            disabled={managingPlugin}
            onClick={() => onPluginManage("import", "gemini")}
          >
            Import from Gemini
          </button>
        </div>
        <div className="agy-install-row">
          <input
            type="text"
            className="nova-input"
            placeholder="Marketplace name (for link)"
            value={linkMarketplace}
            onChange={(e) => onLinkMarketplaceChange(e.target.value)}
          />
          <input
            type="text"
            className="nova-input"
            placeholder="Target plugin path or URL"
            value={linkTarget}
            onChange={(e) => onLinkTargetChange(e.target.value)}
          />
          <button
            type="button"
            className="nova-btn nova-btn-ghost nova-btn-xs"
            disabled={!linkMarketplace.trim() || !linkTarget.trim() || managingPlugin}
            onClick={() => onPluginManage("link", linkTarget, linkMarketplace)}
          >
            <Link2 size={11} />
            <span>Link</span>
          </button>
        </div>
      </div>
    )}

    <div className="agy-plugin-list">
      {loading && !hasOverview && (
        <div className="settings-empty-note">Loading installed plugins…</div>
      )}
      {!loading && filteredPlugins.length === 0 && (
        <div className="settings-empty-note">No plugins match your filter.</div>
      )}
      {filteredPlugins.map((plugin) => {
        const isExpanded = expandedPlugin === plugin.name;
        const rulesCount = plugin.rules?.length ?? 0;
        return (
          <div key={plugin.name} className="agy-plugin-card">
            <div className="agy-plugin-row">
              <button
                type="button"
                className="agy-plugin-expand-btn"
                aria-expanded={isExpanded}
                onClick={() => onToggleExpandPlugin(plugin.name)}
              >
                {isExpanded ? <ChevronDown size={13} /> : <ChevronRight size={13} />}
                <div className="agy-plugin-info">
                  <div className="agy-plugin-title-row">
                    <strong>{plugin.name}</strong>
                    {plugin.version && <span className="muted-note">v{plugin.version}</span>}
                    {plugin.isBuiltin && <span className="workspace-chip">Built-in</span>}
                  </div>
                  <div className="agy-plugin-meta">
                    {plugin.skills.length > 0 && (
                      <span>
                        {plugin.skills.length} skill{plugin.skills.length === 1 ? "" : "s"}
                      </span>
                    )}
                    {plugin.mcpServers.length > 0 && (
                      <span>
                        {plugin.mcpServers.length} MCP server
                        {plugin.mcpServers.length === 1 ? "" : "s"}
                      </span>
                    )}
                    {plugin.agents.length > 0 && (
                      <span>
                        {plugin.agents.length} agent{plugin.agents.length === 1 ? "" : "s"}
                      </span>
                    )}
                    {rulesCount > 0 && (
                      <span>
                        {rulesCount} rule{rulesCount === 1 ? "" : "s"}
                      </span>
                    )}
                  </div>
                </div>
              </button>

              <NovaSwitch
                ariaLabel={`${plugin.enabled ? "Disable" : "Enable"} ${plugin.name}`}
                checked={plugin.enabled}
                disabled={togglingPlugin === plugin.name}
                onChange={(checked) => onTogglePlugin(plugin.name, checked)}
              />
            </div>

            {isExpanded && (
              <div className="agy-plugin-detail">
                {plugin.source && (
                  <div className="agy-plugin-detail-line">
                    <span className="muted-note">Source:</span>
                    <code>{plugin.source}</code>
                  </div>
                )}
                {plugin.skills.length > 0 && (
                  <div className="agy-plugin-detail-chips">
                    <span className="muted-note">Skills:</span>
                    {plugin.skills.map((s) => (
                      <span key={s} className="workspace-chip">
                        /{s}
                      </span>
                    ))}
                  </div>
                )}
                {plugin.mcpServers.length > 0 && (
                  <div className="agy-plugin-detail-chips">
                    <span className="muted-note">MCP:</span>
                    {plugin.mcpServers.map((m) => (
                      <span key={m} className="workspace-chip">
                        {m}
                      </span>
                    ))}
                  </div>
                )}
                {plugin.agents.length > 0 && (
                  <div className="agy-plugin-detail-chips">
                    <span className="muted-note">Agents:</span>
                    {plugin.agents.map((a) => (
                      <span key={a} className="workspace-chip">
                        {a}
                      </span>
                    ))}
                  </div>
                )}
                {rulesCount > 0 && (
                  <div className="agy-plugin-detail-chips">
                    <span className="muted-note">Rules:</span>
                    {plugin.rules!.map((r) => (
                      <span key={r} className="workspace-chip">
                        {r}
                      </span>
                    ))}
                  </div>
                )}
                {plugin.authProviders && plugin.authProviders.length > 0 && (
                  <div className="agy-plugin-detail-chips">
                    <span className="muted-note">Auth:</span>
                    {plugin.authProviders.map((ap) => (
                      <span
                        key={ap.provider}
                        className="workspace-chip"
                        title={ap.domains.join(", ")}
                      >
                        <KeyRound size={10} />{" "}
                        {ap.provider} ({ap.authType})
                        {ap.clis.length > 0 ? ` · ${ap.clis.join(",")}` : ""}
                      </span>
                    ))}
                  </div>
                )}
                <div className="agy-plugin-detail-actions">
                  {plugin.authProviders && plugin.authProviders.length > 0 && (
                    <button
                      type="button"
                      className="nova-btn nova-btn-ghost nova-btn-xs"
                      title="Open Antigravity CLI in terminal to run plugin sign-in"
                      onClick={() =>
                        void novaApi.launchSession(
                          selectedWorkspace || "",
                          "antigravity"
                        )
                      }
                    >
                      <Terminal size={11} />
                      <span>Auth in Terminal</span>
                    </button>
                  )}
                  {plugin.path && (
                    <button
                      type="button"
                      className="nova-btn nova-btn-ghost nova-btn-xs"
                      onClick={() => void novaApi.openExternalUrl(plugin.path!)}
                    >
                      <FolderOpen size={11} />
                      <span>Open folder</span>
                    </button>
                  )}
                  <button
                    type="button"
                    className="nova-btn nova-btn-ghost nova-btn-xs"
                    disabled={managingPlugin}
                    onClick={() =>
                      onPluginManage("validate", plugin.path || plugin.name)
                    }
                  >
                    <span>Validate</span>
                  </button>
                  {!plugin.isBuiltin &&
                    (confirmUninstallPlugin === plugin.name ? (
                      <button
                        type="button"
                        className="nova-btn nova-btn-deny nova-btn-xs"
                        disabled={managingPlugin}
                        onClick={() => onPluginManage("uninstall", plugin.name)}
                      >
                        Confirm Uninstall
                      </button>
                    ) : (
                      <button
                        type="button"
                        className="nova-btn nova-btn-ghost nova-btn-xs"
                        disabled={managingPlugin}
                        onClick={() => onConfirmUninstallPlugin(plugin.name)}
                      >
                        <Trash2 size={11} />
                        <span>Uninstall</span>
                      </button>
                    ))}
                </div>
              </div>
            )}
          </div>
        );
      })}
    </div>
  </section>
);
