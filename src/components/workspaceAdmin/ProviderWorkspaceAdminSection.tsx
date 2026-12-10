import React, { useCallback, useEffect, useMemo, useRef, useState } from "react";
import {
  FileText,
  Gauge,
  HardDrive,
  Monitor,
  Package,
  Plus,
  RefreshCw,
  Save,
  Server,
  Shield,
  SlidersHorizontal,
  Sparkles,
  Trash2,
} from "lucide-react";
import { AgentDescriptor, NovaSnapshot } from "../../types";
import { pickDirectoryDialog } from "../../lib/nativeDialog";
import { formatBytes, formatBytesCompact } from "../../lib/formatBytes";
import { NovaSelect } from "../NovaSelect";
import { NovaSwitch, SettingRow, StatusBanner } from "../NovaSwitch";
import { TabStage } from "../TabStage";

export type AdminSectionId =
  | "account"
  | "plugins"
  | "skills"
  | "rules"
  | "mcp"
  | "defaults"
  | "permissions"
  | "storage"
  | "hooks";

export type AdminCustomKind = "skill" | "agent" | "rules";
export type AdminCustomScope = "global" | "workspace";

export interface ProviderAdminEntry {
  name: string;
  path: string;
  scope: string;
  sizeBytes: number;
  modified?: string | null;
  customizationName?: string | null;
  sessionId?: string | null;
}

export interface ProviderAdminPlugin {
  name: string;
  enabled?: boolean | null;
}

export interface ProviderAdminMcpServer {
  name: string;
  transport: string;
  command?: string | null;
  url?: string | null;
  args?: string[];
}

export interface ProviderAdminOverview {
  workspacePath?: string | null;
  locationLabel: string;
  hooksInstalled: boolean;
  hooksPath?: string;
  plugins: ProviderAdminPlugin[];
  skills: ProviderAdminEntry[];
  agents: ProviderAdminEntry[];
  rules: ProviderAdminEntry[];
  mcpServers: ProviderAdminMcpServer[];
  permissionsCount: number;
  storage: {
    count: number;
    totalBytes: number;
    items: ProviderAdminEntry[];
  };
}

export interface ProviderAdminRailHeaderInfo {
  hooksInstalled: boolean;
  hooksPath?: string;
  refreshing: boolean;
  onRefresh: () => void;
}

export interface ProviderWorkspaceAdminConfig {
  providerLabel: string;
  providerNoun: string;
  accountSectionLabel: string;
  rulesFileLabel: string;
  editorSubtitle: string;
  workspacePickerTitle: string;
  workspaceMissingSkillsHint: string;
  pluginsDescription: string;
  pluginsToggleDesc: (enabled: boolean) => string;
  pluginsEmptyNote: string;
  mcpAddDesc: string;
  mcpListDesc: string;
  mcpRemoveTargetLabel: string;
  storageEmptyNote: string;
  summaryFallbackSubtitle: string;
  agentCreateTemplate: string;
  rulesCreateTemplate: string;
  loadOverview: (workspacePath?: string) => Promise<ProviderAdminOverview>;
  readCustomization: (req: {
    kind: AdminCustomKind;
    scope: AdminCustomScope;
    name?: string;
    workspacePath?: string;
  }) => Promise<{ ok: boolean; content?: string; error?: string }>;
  writeCustomization: (req: {
    kind: AdminCustomKind;
    scope: AdminCustomScope;
    name?: string;
    content: string;
    workspacePath?: string;
  }) => Promise<{ ok: boolean; error?: string }>;
  deleteCustomization: (req: {
    kind: AdminCustomKind;
    scope: AdminCustomScope;
    name?: string;
    workspacePath?: string;
  }) => Promise<{ ok: boolean; error?: string }>;
  togglePlugin: (name: string, enabled: boolean) => Promise<{ ok: boolean; error?: string }>;
  manageMcp: (
    action: "add" | "remove",
    server?: {
      name: string;
      transport: "stdio" | "http";
      command?: string;
      url?: string;
      args: string[];
    }
  ) => Promise<{ ok: boolean; error?: string }>;
  deleteStorageSession: (sessionId: string) => Promise<{ ok: boolean; error?: string }>;
  renderPermissionsSection: (ctx: {
    busy: boolean;
    runAction: (fn: () => Promise<void>, successMessage: string) => Promise<void>;
  }) => React.ReactNode;
}

export interface ProviderWorkspaceAdminProps {
  snapshot: NovaSnapshot;
  agent: AgentDescriptor;
  isDefault: boolean;
  onSetDefault: () => void;
  accountContent: React.ReactNode;
  defaultsContent: React.ReactNode;
  hooksContent: React.ReactNode;
  profileKey?: string;
  quotaBadge?: React.ReactNode;
  renderRailHeader?: (info: ProviderAdminRailHeaderInfo) => React.ReactNode;
  config: ProviderWorkspaceAdminConfig;
}

function entryName(entry: ProviderAdminEntry, kind: AdminCustomKind): string | undefined {
  if (kind === "rules") return undefined;
  if (entry.customizationName) return entry.customizationName;
  return entry.name.replace(/\.md$/i, "");
}

function customizationItems(
  overview: ProviderAdminOverview | null,
  section: AdminSectionId
): { kind: AdminCustomKind; entries: ProviderAdminEntry[] }[] {
  if (!overview) return [];
  if (section === "skills") {
    return [
      { kind: "skill", entries: overview.skills.filter((e) => e.scope === "global") },
      { kind: "skill", entries: overview.skills.filter((e) => e.scope === "workspace") },
      { kind: "agent", entries: overview.agents.filter((e) => e.scope === "global") },
      { kind: "agent", entries: overview.agents.filter((e) => e.scope === "workspace") },
    ];
  }
  return [
    { kind: "rules", entries: overview.rules.filter((e) => e.scope === "global") },
    { kind: "rules", entries: overview.rules.filter((e) => e.scope === "workspace") },
  ];
}

export const ProviderWorkspaceAdminSection: React.FC<ProviderWorkspaceAdminProps> = ({
  snapshot,
  agent,
  isDefault,
  onSetDefault,
  accountContent,
  defaultsContent,
  hooksContent,
  profileKey = "default",
  quotaBadge,
  renderRailHeader,
  config,
}) => {
  const [section, setSection] = useState<AdminSectionId>("account");
  const [workspacePath, setWorkspacePath] = useState(snapshot.recentWorkspaces?.[0]?.path ?? "");
  const [overview, setOverview] = useState<ProviderAdminOverview | null>(null);
  const [loading, setLoading] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [notice, setNotice] = useState<string | null>(null);
  const [editor, setEditor] = useState<{
    kind: AdminCustomKind;
    scope: AdminCustomScope;
    name: string;
    content: string;
    isNew: boolean;
  } | null>(null);
  const [mcpName, setMcpName] = useState("");
  const [mcpTransport, setMcpTransport] = useState<"stdio" | "http">("stdio");
  const [mcpCommand, setMcpCommand] = useState("");
  const [mcpUrl, setMcpUrl] = useState("");
  const [mcpArgs, setMcpArgs] = useState("");

  const sections = useMemo<
    { id: AdminSectionId; label: string; group: string; icon: React.ReactNode }[]
  >(
    () => [
      { id: "account", label: config.accountSectionLabel, group: "Global", icon: <Gauge size={14} /> },
      { id: "plugins", label: "Plugins", group: "Global", icon: <Package size={14} /> },
      { id: "skills", label: "Skills & Agents", group: "Global", icon: <Sparkles size={14} /> },
      { id: "rules", label: "Rules", group: "Global", icon: <FileText size={14} /> },
      { id: "mcp", label: "MCP Servers", group: "Global", icon: <Server size={14} /> },
      { id: "defaults", label: "Defaults", group: "CLI", icon: <SlidersHorizontal size={14} /> },
      { id: "permissions", label: "Permissions", group: "CLI", icon: <Shield size={14} /> },
      { id: "storage", label: "Storage", group: "CLI", icon: <HardDrive size={14} /> },
      { id: "hooks", label: "App & Hooks", group: "Desktop App", icon: <Monitor size={14} /> },
    ],
    [config.accountSectionLabel]
  );

  const switchSection = (next: AdminSectionId) => {
    if (next !== section) {
      setSection(next);
    }
    setEditor(null);
    setNotice(null);
  };

  const configRef = useRef(config);
  configRef.current = config;

  const loadOverview = useCallback(async () => {
    setLoading(true);
    setError(null);
    try {
      const loaded = await configRef.current.loadOverview(workspacePath || undefined);
      setOverview(loaded);
    } catch (err) {
      setError(err instanceof Error ? err.message : String(err));
    } finally {
      setLoading(false);
    }
  }, [workspacePath, profileKey]);

  useEffect(() => {
    void loadOverview();
  }, [loadOverview]);

  const runAction = useCallback(
    async (fn: () => Promise<void>, successMessage: string) => {
      setBusy(true);
      setError(null);
      try {
        await fn();
        setNotice(successMessage);
        setError(null);
        await loadOverview();
      } catch (err) {
        setError(err instanceof Error ? err.message : String(err));
      } finally {
        setBusy(false);
      }
    },
    [loadOverview]
  );

  const editCustomization = async (
    kind: AdminCustomKind,
    scope: AdminCustomScope,
    name?: string
  ) => {
    setBusy(true);
    setError(null);
    try {
      const result = await config.readCustomization({
        kind,
        scope,
        name,
        workspacePath: workspacePath || undefined,
      });
      if (!result.ok) throw new Error(result.error || "Could not open this file.");
      setEditor({ kind, scope, name: name ?? "", content: result.content ?? "", isNew: false });
    } catch (err) {
      setError(err instanceof Error ? err.message : String(err));
    } finally {
      setBusy(false);
    }
  };

  const createCustomization = (kind: AdminCustomKind, scope: AdminCustomScope) => {
    const content =
      kind === "skill"
        ? "---\nname: new-skill\ndescription: Describe what this skill does.\n---\n\n# New skill\n"
        : kind === "agent"
          ? config.agentCreateTemplate
          : config.rulesCreateTemplate;
    setEditor({ kind, scope, name: "", content, isNew: true });
    setError(null);
  };

  const saveCustomization = async () => {
    if (!editor) return;
    await runAction(async () => {
      const result = await config.writeCustomization({
        kind: editor.kind,
        scope: editor.scope,
        name: editor.kind === "rules" ? undefined : editor.name,
        content: editor.content,
        workspacePath: workspacePath || undefined,
      });
      if (!result.ok) throw new Error(result.error || "Could not save this file.");
      setEditor(null);
    }, "Saved. A dated backup was kept.");
  };

  const deleteCustomization = async () => {
    if (
      !editor ||
      editor.isNew ||
      !window.confirm(`Delete this ${config.providerNoun} customization? NOVA will keep a dated backup.`)
    ) {
      return;
    }
    await runAction(async () => {
      const result = await config.deleteCustomization({
        kind: editor.kind,
        scope: editor.scope,
        name: editor.kind === "rules" ? undefined : editor.name,
        workspacePath: workspacePath || undefined,
      });
      if (!result.ok) throw new Error(result.error || "Could not delete this file.");
      setEditor(null);
    }, "Deleted. A dated backup was kept.");
  };

  const togglePlugin = async (name: string, enabled: boolean) => {
    await runAction(async () => {
      const result = await config.togglePlugin(name, enabled);
      if (!result.ok) throw new Error(result.error || "Could not update this plugin.");
    }, `Plugin ${enabled ? "enabled" : "disabled"}.`);
  };

  const manageMcp = async (action: "add" | "remove", server?: ProviderAdminMcpServer) => {
    await runAction(async () => {
      const payload = server
        ? {
            name: server.name,
            transport: (server.transport === "http" ? "http" : "stdio") as "stdio" | "http",
            command: server.command ?? undefined,
            url: server.url ?? undefined,
            args: server.args ?? [],
          }
        : undefined;
      const result = await config.manageMcp(action, payload);
      if (!result.ok) throw new Error(result.error || "Could not update MCP servers.");
      if (action === "add") {
        setMcpName("");
        setMcpCommand("");
        setMcpUrl("");
        setMcpArgs("");
      }
    }, action === "add" ? "MCP server added." : "MCP server removed.");
  };

  const deleteStorage = async (entry: ProviderAdminEntry) => {
    if (
      !entry.sessionId ||
      !window.confirm(
        `Permanently remove this ${config.providerLabel} session file (${formatBytes(entry.sizeBytes)})?`
      )
    ) {
      return;
    }
    await runAction(async () => {
      const result = await config.deleteStorageSession(entry.sessionId!);
      if (!result.ok) throw new Error(result.error || "Could not remove this session file.");
    }, "Session storage removed.");
  };

  const workspaces = snapshot.recentWorkspaces ?? [];
  const active = sections.find((item) => item.id === section)!;
  const groupedSections = useMemo(
    () =>
      ["Global", "CLI", "Desktop App"].map((group) => ({
        group,
        items: sections.filter((item) => item.group === group),
      })),
    [sections]
  );
  const entriesForSection = customizationItems(overview, section);
  const showWorkspaceControls =
    !editor && (section === "skills" || section === "rules" || section === "mcp");
  const totalPluginsCount = overview?.plugins.length ?? 0;
  const enabledPluginsCount = overview?.plugins.filter((p) => p.enabled).length ?? 0;
  const skillsAndAgentsCount = (overview?.skills.length ?? 0) + (overview?.agents.length ?? 0);
  const rulesCount = overview?.rules.length ?? 0;
  const mcpCount = overview?.mcpServers.length ?? 0;
  const permCount = overview?.permissionsCount ?? 0;
  const storageBytes = overview?.storage.totalBytes ?? 0;

  const renderCountBadge = (ready: boolean, value: string | number, isZero: boolean) => (
    <span className={`agent-rail-count ${!ready || isZero ? "is-zero" : ""}`}>
      {ready ? value : "–"}
    </span>
  );

  const renderNavBadge = (id: AdminSectionId) => {
    if (id === "account") return quotaBadge ?? null;
    const ready = Boolean(overview);
    switch (id) {
      case "plugins":
        return renderCountBadge(ready, `${enabledPluginsCount}/${totalPluginsCount}`, totalPluginsCount === 0);
      case "skills":
        return renderCountBadge(ready, skillsAndAgentsCount, skillsAndAgentsCount === 0);
      case "rules":
        return renderCountBadge(ready, rulesCount, rulesCount === 0);
      case "mcp":
        return renderCountBadge(ready, mcpCount, mcpCount === 0);
      case "permissions":
        return renderCountBadge(ready, permCount, permCount === 0);
      case "storage":
        return renderCountBadge(ready, formatBytesCompact(storageBytes), storageBytes === 0);
      default:
        return null;
    }
  };

  return (
    <div className="agent-rail-layout agent-panel-enter">
      <aside className="agent-rail-sidebar">
        {renderRailHeader ? (
          renderRailHeader({
            hooksInstalled: overview?.hooksInstalled ?? false,
            hooksPath: overview?.hooksPath,
            refreshing: loading,
            onRefresh: () => void loadOverview(),
          })
        ) : (
          <div className="agent-rail-summary">
            <div className="agent-rail-summary-status">
              <span className="agent-rail-summary-title is-ok">{agent.displayName}</span>
            </div>
            <div className="agent-rail-summary-caps">
              {agent.cliVersion ? `v${agent.cliVersion}` : config.summaryFallbackSubtitle}
            </div>
            <div className="agent-rail-surface-rows">
              <div className="agent-rail-surface-row">
                <span className="agent-rail-surface-name">Default agent</span>
                <span className="agent-rail-surface-val">
                  {isDefault ? (
                    "Active"
                  ) : (
                    <button type="button" className="codex-admin-text-btn" onClick={onSetDefault}>
                      Set default
                    </button>
                  )}
                </span>
              </div>
            </div>
          </div>
        )}
        <nav
          className="agent-rail-nav has-sliding-pill"
          role="tablist"
          aria-orientation="vertical"
          aria-label={`${config.providerLabel} settings`}
        >
          {groupedSections.map(({ group, items }, groupIdx) => (
            <React.Fragment key={group}>
              <div className={`agent-rail-group-label ${groupIdx > 0 ? "is-spaced" : ""}`}>
                {group}
              </div>
              {items.map((item) => (
                <button
                  key={item.id}
                  type="button"
                  role="tab"
                  aria-selected={section === item.id}
                  className={`agent-rail-nav-btn ${section === item.id ? "is-active" : ""}`}
                  onClick={() => switchSection(item.id)}
                >
                  <span className="agent-rail-nav-label">
                    {item.icon}
                    <span>{item.label}</span>
                  </span>
                  {renderNavBadge(item.id)}
                </button>
              ))}
            </React.Fragment>
          ))}
        </nav>
      </aside>

      <div className="agent-rail-content codex-admin-content">
        {(editor || (section !== "account" && section !== "defaults" && section !== "hooks")) && (
          <div className="codex-admin-header">
            <div>
              <h3>
                {editor
                  ? `${editor.isNew ? "Create" : "Edit"} ${editor.kind === "rules" ? config.rulesFileLabel : editor.kind}`
                  : active.label}
              </h3>
              <p>
                {editor
                  ? config.editorSubtitle
                  : overview?.workspacePath
                    ? overview.workspacePath
                    : overview?.locationLabel ?? `${config.providerLabel} profile`}
              </p>
            </div>
            <div className="codex-admin-header-controls">
              {showWorkspaceControls && (
                <div className="codex-admin-header-ws">
                  <NovaSelect
                    className="codex-admin-workspace-select"
                    ariaLabel={`${config.providerLabel} workspace`}
                    value={workspacePath}
                    options={[
                      { value: "", label: "Global only" },
                      ...workspaces.map((w) => ({ value: w.path, label: w.name || w.path })),
                    ]}
                    onChange={(value) => {
                      setWorkspacePath(value);
                      setEditor(null);
                    }}
                  />
                  <button
                    type="button"
                    className="nova-btn nova-btn-ghost nova-btn-xs codex-admin-pick-btn"
                    title="Choose workspace"
                    onClick={async () => {
                      const picked = await pickDirectoryDialog(config.workspacePickerTitle);
                      if (picked) setWorkspacePath(picked);
                    }}
                  >
                    <span>Browse</span>
                  </button>
                </div>
              )}
              <button
                type="button"
                className="nova-btn nova-btn-ghost nova-btn-xs"
                disabled={loading || busy}
                onClick={() => void loadOverview()}
              >
                <RefreshCw size={13} className={loading ? "spinning" : undefined} />
                {loading ? "Refreshing…" : "Refresh"}
              </button>
            </div>
          </div>
        )}
        {error && <StatusBanner tone="error" message={error} onDismiss={() => setError(null)} />}
        {notice && <StatusBanner tone="success" message={notice} onDismiss={() => setNotice(null)} />}
        <div className="codex-admin-panel-scroll">
          <TabStage stageKey={editor ? "editor" : section} className="agent-rail-stage">
            {editor ? (
              <section className="codex-admin-editor">
                <div className="codex-admin-editor-meta">
                  <label>
                    Scope
                    <NovaSelect
                      value={editor.scope}
                      ariaLabel="Customization scope"
                      options={[
                        { value: "global", label: "Global" },
                        { value: "workspace", label: "Workspace", disabled: !workspacePath },
                      ]}
                      onChange={(value) => setEditor({ ...editor, scope: value as AdminCustomScope })}
                    />
                  </label>
                  {editor.kind !== "rules" && (
                    <label>
                      Name
                      <input
                        className="nova-input"
                        value={editor.name}
                        disabled={!editor.isNew}
                        placeholder={editor.kind === "skill" ? "skill-name" : "agent-name"}
                        onChange={(event) => setEditor({ ...editor, name: event.target.value })}
                      />
                    </label>
                  )}
                </div>
                <textarea
                  className="nova-input codex-admin-editor-text"
                  value={editor.content}
                  onChange={(event) => setEditor({ ...editor, content: event.target.value })}
                  spellCheck={false}
                />
                <div className="codex-admin-actions">
                  <button
                    type="button"
                    className="nova-btn nova-btn-primary"
                    disabled={busy || (editor.kind !== "rules" && !editor.name.trim())}
                    onClick={() => void saveCustomization()}
                  >
                    <Save size={13} />
                    Save
                  </button>
                  <button
                    type="button"
                    className="nova-btn nova-btn-ghost"
                    disabled={busy}
                    onClick={() => setEditor(null)}
                  >
                    Cancel
                  </button>
                  {!editor.isNew && (
                    <button
                      type="button"
                      className="nova-btn nova-btn-deny"
                      disabled={busy}
                      onClick={() => void deleteCustomization()}
                    >
                      <Trash2 size={13} />
                      Delete
                    </button>
                  )}
                </div>
              </section>
            ) : section === "account" ? (
              accountContent
            ) : section === "defaults" ? (
              defaultsContent
            ) : section === "hooks" ? (
              hooksContent
            ) : section === "plugins" ? (
              <section className="codex-admin-section-body">
                <div className="codex-admin-card">
                  <div className="codex-admin-card-head">
                    <div>
                      <h4>Configured Plugins ({overview?.plugins.length ?? 0})</h4>
                      <p>{config.pluginsDescription}</p>
                    </div>
                  </div>
                  {overview?.plugins.length ? (
                    overview.plugins.map((plugin) => (
                      <SettingRow
                        key={plugin.name}
                        title={plugin.name}
                        description={config.pluginsToggleDesc(Boolean(plugin.enabled))}
                        disabled={busy}
                      >
                        <NovaSwitch
                          checked={Boolean(plugin.enabled)}
                          disabled={busy}
                          ariaLabel={`Toggle ${plugin.name}`}
                          onChange={() => void togglePlugin(plugin.name, !plugin.enabled)}
                        />
                      </SettingRow>
                    ))
                  ) : (
                    <div className="settings-empty-note">{config.pluginsEmptyNote}</div>
                  )}
                </div>
              </section>
            ) : section === "skills" || section === "rules" ? (
              <section className="codex-admin-section-body">
                {!workspacePath && (
                  <div className="codex-admin-muted">{config.workspaceMissingSkillsHint}</div>
                )}
                {section === "skills" && (
                  <div className="codex-admin-actions codex-admin-create-actions">
                    <button
                      type="button"
                      className="nova-btn nova-btn-ghost"
                      disabled={busy}
                      onClick={() => createCustomization("skill", "global")}
                    >
                      <Plus size={13} />
                      Global skill
                    </button>
                    <button
                      type="button"
                      className="nova-btn nova-btn-ghost"
                      disabled={!workspacePath || busy}
                      onClick={() => createCustomization("skill", "workspace")}
                    >
                      <Plus size={13} />
                      Workspace skill
                    </button>
                    <button
                      type="button"
                      className="nova-btn nova-btn-ghost"
                      disabled={busy}
                      onClick={() => createCustomization("agent", "global")}
                    >
                      <Plus size={13} />
                      Global agent
                    </button>
                    <button
                      type="button"
                      className="nova-btn nova-btn-ghost"
                      disabled={!workspacePath || busy}
                      onClick={() => createCustomization("agent", "workspace")}
                    >
                      <Plus size={13} />
                      Workspace agent
                    </button>
                  </div>
                )}
                {section === "rules" && (
                  <div className="codex-admin-actions codex-admin-create-actions">
                    <button
                      type="button"
                      className="nova-btn nova-btn-ghost"
                      disabled={busy}
                      onClick={() =>
                        overview?.rules.some((entry) => entry.scope === "global")
                          ? void editCustomization("rules", "global")
                          : createCustomization("rules", "global")
                      }
                    >
                      <FileText size={13} />
                      Global {config.rulesFileLabel}
                    </button>
                    <button
                      type="button"
                      className="nova-btn nova-btn-ghost"
                      disabled={!workspacePath || busy}
                      onClick={() =>
                        overview?.rules.some((entry) => entry.scope === "workspace")
                          ? void editCustomization("rules", "workspace")
                          : createCustomization("rules", "workspace")
                      }
                    >
                      <FileText size={13} />
                      Workspace {config.rulesFileLabel}
                    </button>
                  </div>
                )}
                {entriesForSection.map(({ kind, entries }, groupIndex) => (
                  <div className="codex-admin-entry-group" key={`${kind}-${groupIndex}`}>
                    <h4>
                      {kind === "rules"
                        ? `${entries[0]?.scope ?? (groupIndex === 0 ? "global" : "workspace")} rules`
                        : `${entries[0]?.scope ?? (groupIndex < 2 ? "global" : "workspace")} ${
                            kind === "skill" ? "skills" : "agents"
                          }`}
                    </h4>
                    {entries.length ? (
                      entries.map((entry) => (
                        <button
                          type="button"
                          className="codex-admin-row codex-admin-entry-row"
                          key={entry.path}
                          onClick={() =>
                            void editCustomization(
                              kind,
                              entry.scope === "workspace" ? "workspace" : "global",
                              entryName(entry, kind)
                            )
                          }
                        >
                          <div className="codex-admin-row-copy">
                            <strong>
                              {kind === "rules" ? entry.name : entry.customizationName || entry.name}
                            </strong>
                            <span>{entry.path}</span>
                          </div>
                          <span className="codex-admin-row-meta">
                            {formatBytes(entry.sizeBytes)}
                          </span>
                        </button>
                      ))
                    ) : (
                      <div className="codex-admin-empty">No files found.</div>
                    )}
                  </div>
                ))}
              </section>
            ) : section === "mcp" ? (
              <section className="codex-admin-section-body">
                <div className="codex-admin-card">
                  <div className="codex-admin-card-head">
                    <div>
                      <h4>Add MCP Server</h4>
                      <p>{config.mcpAddDesc}</p>
                    </div>
                  </div>
                  <div className="codex-admin-form-grid">
                    <label>
                      Name
                      <input
                        className="nova-input"
                        value={mcpName}
                        onChange={(event) => setMcpName(event.target.value)}
                        placeholder="server-name"
                      />
                    </label>
                    <label>
                      Transport
                      <NovaSelect
                        value={mcpTransport}
                        ariaLabel="MCP transport"
                        options={[
                          { value: "stdio", label: "Command (stdio)" },
                          { value: "http", label: "HTTP URL" },
                        ]}
                        onChange={(value) => setMcpTransport(value as "stdio" | "http")}
                      />
                    </label>
                    {mcpTransport === "stdio" ? (
                      <>
                        <label className="codex-admin-form-wide">
                          Command
                          <input
                            className="nova-input"
                            value={mcpCommand}
                            onChange={(event) => setMcpCommand(event.target.value)}
                            placeholder="npx"
                          />
                        </label>
                        <label className="codex-admin-form-wide">
                          Arguments
                          <input
                            className="nova-input"
                            value={mcpArgs}
                            onChange={(event) => setMcpArgs(event.target.value)}
                            placeholder="-y @example/server"
                          />
                        </label>
                      </>
                    ) : (
                      <label className="codex-admin-form-wide">
                        URL
                        <input
                          className="nova-input"
                          value={mcpUrl}
                          onChange={(event) => setMcpUrl(event.target.value)}
                          placeholder="https://example.com/mcp"
                        />
                      </label>
                    )}
                  </div>
                  <div className="codex-admin-card-footer">
                    <span className="codex-admin-muted">Creates a dated config backup before writing.</span>
                    <button
                      type="button"
                      className="nova-btn nova-btn-primary"
                      disabled={
                        busy ||
                        !mcpName.trim() ||
                        (mcpTransport === "stdio" ? !mcpCommand.trim() : !mcpUrl.trim())
                      }
                      onClick={() =>
                        void manageMcp("add", {
                          name: mcpName.trim(),
                          transport: mcpTransport,
                          command: mcpTransport === "stdio" ? mcpCommand.trim() : undefined,
                          url: mcpTransport === "http" ? mcpUrl.trim() : undefined,
                          args: mcpArgs.split(/\s+/).filter(Boolean),
                        })
                      }
                    >
                      <Plus size={13} />
                      Add MCP server
                    </button>
                  </div>
                </div>

                <div className="codex-admin-card">
                  <div className="codex-admin-card-head">
                    <div>
                      <h4>Configured Servers ({overview?.mcpServers.length ?? 0})</h4>
                      <p>{config.mcpListDesc}</p>
                    </div>
                  </div>
                  {overview?.mcpServers.length ? (
                    overview.mcpServers.map((server) => (
                      <div className="codex-admin-row" key={server.name}>
                        <div className="codex-admin-row-copy">
                          <strong>
                            <span>{server.name}</span>
                            <span className="codex-admin-mcp-badge">{server.transport}</span>
                          </strong>
                          <span>
                            {server.transport === "http"
                              ? server.url
                              : [server.command, ...(server.args ?? [])].filter(Boolean).join(" ")}
                          </span>
                        </div>
                        <button
                          type="button"
                          className="nova-btn nova-btn-deny"
                          disabled={busy}
                          onClick={() => {
                            if (
                              window.confirm(
                                `Remove MCP server “${server.name}” from ${config.mcpRemoveTargetLabel}?`
                              )
                            ) {
                              void manageMcp("remove", server);
                            }
                          }}
                        >
                          <Trash2 size={13} />
                          Remove
                        </button>
                      </div>
                    ))
                  ) : (
                    <div className="settings-empty-note">No MCP servers configured in this profile.</div>
                  )}
                </div>
              </section>
            ) : section === "permissions" ? (
              config.renderPermissionsSection({ busy, runAction })
            ) : (
              <section className="codex-admin-section-body">
                <div className="codex-admin-card">
                  <div className="codex-admin-card-head">
                    <div>
                      <h4>Sessions Storage</h4>
                      <p>
                        {overview?.storage.count ?? 0} saved sessions ·{" "}
                        {formatBytes(overview?.storage.totalBytes ?? 0)}
                      </p>
                    </div>
                  </div>
                  {overview?.storage.items.length ? (
                    overview.storage.items.map((entry) => (
                      <div className="codex-admin-row codex-admin-storage-row" key={entry.path}>
                        <div className="codex-admin-row-copy">
                          <strong>{entry.name}</strong>
                          <span>
                            {entry.modified ? new Date(entry.modified).toLocaleString() : entry.path}
                          </span>
                        </div>
                        <span className="codex-admin-row-meta">{formatBytes(entry.sizeBytes)}</span>
                        <button
                          type="button"
                          className="nova-btn nova-btn-deny"
                          disabled={busy || !entry.sessionId}
                          title={
                            entry.sessionId ? "Delete session storage" : "No session ID found in filename"
                          }
                          onClick={() => void deleteStorage(entry)}
                        >
                          <Trash2 size={13} />
                          Delete
                        </button>
                      </div>
                    ))
                  ) : (
                    <div className="settings-empty-note">{config.storageEmptyNote}</div>
                  )}
                </div>
              </section>
            )}
          </TabStage>
        </div>
      </div>
    </div>
  );
};
