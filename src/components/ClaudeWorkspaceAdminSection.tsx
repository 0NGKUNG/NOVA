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
import {
  AgentDescriptor,
  ClaudeAdminEntry,
  ClaudeAdminOverview,
  ClaudeMcpServer,
  NovaSnapshot,
} from "../types";
import { novaApi } from "../lib/novaClient";
import { pickDirectoryDialog } from "../lib/nativeDialog";
import { useRailIndicator } from "../lib/useRailIndicator";
import { formatBytes, formatBytesCompact } from "../lib/formatBytes";
import { NovaSelect } from "./NovaSelect";
import { SlidingRailPill } from "./SlidingRailPill";
import { TabStage } from "./TabStage";

type SectionId =
  | "account"
  | "plugins"
  | "skills"
  | "rules"
  | "mcp"
  | "defaults"
  | "permissions"
  | "storage"
  | "hooks";
type CustomKind = "skill" | "agent" | "rules";
type CustomScope = "global" | "workspace";

interface ClaudeWorkspaceAdminSectionProps {
  snapshot: NovaSnapshot;
  agent: AgentDescriptor;
  isDefault: boolean;
  onSetDefault: () => void;
  accountContent: React.ReactNode;
  defaultsContent: React.ReactNode;
  hooksContent: React.ReactNode;
  profileKey?: string;
  quotaBadge?: React.ReactNode;
  renderRailHeader?: (info: {
    hooksInstalled: boolean;
    hooksPath?: string;
    refreshing: boolean;
    onRefresh: () => void;
  }) => React.ReactNode;
}

const SECTIONS: { id: SectionId; label: string; group: string; icon: React.ReactNode }[] = [
  { id: "account", label: "Accounts & Sign-in", group: "Global", icon: <Gauge size={14} /> },
  { id: "plugins", label: "Plugins", group: "Global", icon: <Package size={14} /> },
  { id: "skills", label: "Skills & Agents", group: "Global", icon: <Sparkles size={14} /> },
  { id: "rules", label: "Rules", group: "Global", icon: <FileText size={14} /> },
  { id: "mcp", label: "MCP Servers", group: "Global", icon: <Server size={14} /> },
  { id: "defaults", label: "Defaults", group: "CLI", icon: <SlidersHorizontal size={14} /> },
  { id: "permissions", label: "Permissions", group: "CLI", icon: <Shield size={14} /> },
  { id: "storage", label: "Storage", group: "CLI", icon: <HardDrive size={14} /> },
  { id: "hooks", label: "App & Hooks", group: "Desktop App", icon: <Monitor size={14} /> },
];

function entryName(entry: ClaudeAdminEntry, kind: CustomKind): string | undefined {
  if (kind === "rules") return undefined;
  if (entry.customizationName) return entry.customizationName;
  return entry.name.replace(/\.md$/i, "");
}

function customizationItems(
  overview: ClaudeAdminOverview | null,
  section: SectionId
): { kind: CustomKind; entries: ClaudeAdminEntry[] }[] {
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

export const ClaudeWorkspaceAdminSection: React.FC<ClaudeWorkspaceAdminSectionProps> = ({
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
}) => {
  const [section, setSection] = useState<SectionId>("account");
  const railNavRef = useRef<HTMLElement | null>(null);
  const railIndicator = useRailIndicator(railNavRef, section);
  const switchSection = (next: SectionId) => {
    if (next !== section) {
      setSection(next);
    }
    setEditor(null);
    setNotice(null);
  };
  const [workspacePath, setWorkspacePath] = useState(snapshot.recentWorkspaces?.[0]?.path ?? "");
  const [overview, setOverview] = useState<ClaudeAdminOverview | null>(null);
  const [loading, setLoading] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [notice, setNotice] = useState<string | null>(null);
  const [editor, setEditor] = useState<{
    kind: CustomKind;
    scope: CustomScope;
    name: string;
    content: string;
    isNew: boolean;
  } | null>(null);
  const [mcpName, setMcpName] = useState("");
  const [mcpTransport, setMcpTransport] = useState<"stdio" | "http">("stdio");
  const [mcpCommand, setMcpCommand] = useState("");
  const [mcpUrl, setMcpUrl] = useState("");
  const [mcpArgs, setMcpArgs] = useState("");
  const [permissions, setPermissions] = useState({
    defaultMode: "default",
    allowText: "",
    askText: "",
    denyText: "",
  });

  const workspaces = snapshot.recentWorkspaces ?? [];
  const loadOverview = useCallback(async () => {
    setLoading(true);
    setError(null);
    try {
      const result = await novaApi.getClaudeAdmin(workspacePath || undefined);
      if (!result.ok || !result.overview) {
        throw new Error(result.error || "Could not load Claude Code settings.");
      }
      setOverview(result.overview);
      setPermissions({
        defaultMode: result.overview.permissions?.defaultMode ?? "default",
        allowText: (result.overview.permissions?.allow ?? []).join("\n"),
        askText: (result.overview.permissions?.ask ?? []).join("\n"),
        denyText: (result.overview.permissions?.deny ?? []).join("\n"),
      });
    } catch (err) {
      setError(err instanceof Error ? err.message : String(err));
    } finally {
      setLoading(false);
    }
  }, [workspacePath, profileKey]);

  useEffect(() => {
    void loadOverview();
  }, [loadOverview]);

  const refreshAfterAction = async (message: string) => {
    setNotice(message);
    setError(null);
    await loadOverview();
  };

  const editCustomization = async (kind: CustomKind, scope: CustomScope, name?: string) => {
    setBusy(true);
    setError(null);
    try {
      const result = await novaApi.readClaudeCustomization({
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

  const createCustomization = (kind: CustomKind, scope: CustomScope) => {
    setEditor({
      kind,
      scope,
      name: "",
      content:
        kind === "skill"
          ? "---\nname: new-skill\ndescription: Describe what this skill does.\n---\n\n# New skill\n"
          : kind === "agent"
            ? "---\nname: new-agent\ndescription: Describe what this subagent specializes in.\n---\n\nYou are a focused specialist agent.\n"
            : "# CLAUDE.md\n\nAdd workspace or global Claude instructions here.\n",
      isNew: true,
    });
    setError(null);
  };

  const saveCustomization = async () => {
    if (!editor) return;
    setBusy(true);
    setError(null);
    try {
      const result = await novaApi.writeClaudeCustomization({
        kind: editor.kind,
        scope: editor.scope,
        name: editor.kind === "rules" ? undefined : editor.name,
        content: editor.content,
        workspacePath: workspacePath || undefined,
      });
      if (!result.ok) throw new Error(result.error || "Could not save this file.");
      setEditor(null);
      await refreshAfterAction("Saved. A dated backup was kept.");
    } catch (err) {
      setError(err instanceof Error ? err.message : String(err));
    } finally {
      setBusy(false);
    }
  };

  const deleteCustomization = async () => {
    if (
      !editor ||
      editor.isNew ||
      !window.confirm("Delete this Claude Code customization? NOVA will keep a dated backup.")
    ) {
      return;
    }
    setBusy(true);
    setError(null);
    try {
      const result = await novaApi.deleteClaudeCustomization({
        kind: editor.kind,
        scope: editor.scope,
        name: editor.kind === "rules" ? undefined : editor.name,
        workspacePath: workspacePath || undefined,
      });
      if (!result.ok) throw new Error(result.error || "Could not delete this file.");
      setEditor(null);
      await refreshAfterAction("Deleted. A dated backup was kept.");
    } catch (err) {
      setError(err instanceof Error ? err.message : String(err));
    } finally {
      setBusy(false);
    }
  };

  const togglePlugin = async (name: string, enabled: boolean) => {
    setBusy(true);
    setError(null);
    try {
      const result = await novaApi.toggleClaudePlugin(name, enabled);
      if (!result.ok) throw new Error(result.error || "Could not update this plugin.");
      await refreshAfterAction(`Plugin ${enabled ? "enabled" : "disabled"}.`);
    } catch (err) {
      setError(err instanceof Error ? err.message : String(err));
    } finally {
      setBusy(false);
    }
  };

  const manageMcp = async (action: "add" | "remove", server?: ClaudeMcpServer) => {
    setBusy(true);
    setError(null);
    try {
      const result = await novaApi.manageClaudeMcp(action, server);
      if (!result.ok) throw new Error(result.error || "Could not update MCP servers.");
      if (action === "add") {
        setMcpName("");
        setMcpCommand("");
        setMcpUrl("");
        setMcpArgs("");
      }
      await refreshAfterAction(action === "add" ? "MCP server added." : "MCP server removed.");
    } catch (err) {
      setError(err instanceof Error ? err.message : String(err));
    } finally {
      setBusy(false);
    }
  };

  const savePermissions = async () => {
    setBusy(true);
    setError(null);
    try {
      const splitLines = (txt: string) =>
        txt
          .split(/\r?\n/)
          .map((s) => s.trim())
          .filter(Boolean);
      const result = await novaApi.saveClaudePermissions({
        defaultMode: permissions.defaultMode,
        allow: splitLines(permissions.allowText),
        ask: splitLines(permissions.askText),
        deny: splitLines(permissions.denyText),
      });
      if (!result.ok) throw new Error(result.error || "Could not save Claude permissions.");
      await refreshAfterAction("Permissions saved. A dated settings.json backup was kept.");
    } catch (err) {
      setError(err instanceof Error ? err.message : String(err));
    } finally {
      setBusy(false);
    }
  };

  const deleteStorage = async (entry: ClaudeAdminEntry) => {
    if (
      !entry.sessionId ||
      !window.confirm(`Permanently remove this Claude session file (${formatBytes(entry.sizeBytes)})?`)
    ) {
      return;
    }
    setBusy(true);
    setError(null);
    try {
      const result = await novaApi.deleteClaudeStorageSession(entry.sessionId);
      if (!result.ok) throw new Error(result.error || "Could not remove this session file.");
      await refreshAfterAction("Session storage removed.");
    } catch (err) {
      setError(err instanceof Error ? err.message : String(err));
    } finally {
      setBusy(false);
    }
  };

  const active = SECTIONS.find((item) => item.id === section)!;
  const groupedSections = useMemo(
    () =>
      ["Global", "CLI", "Desktop App"].map((group) => ({
        group,
        items: SECTIONS.filter((item) => item.group === group),
      })),
    []
  );
  const entriesForSection = customizationItems(overview, section);
  const showWorkspaceControls = !editor && (section === "skills" || section === "rules" || section === "mcp");
  const totalPluginsCount = overview?.plugins.length ?? 0;
  const enabledPluginsCount = overview?.plugins.filter((p) => p.enabled).length ?? 0;
  const skillsAndAgentsCount = (overview?.skills.length ?? 0) + (overview?.agents.length ?? 0);
  const rulesCount = overview?.rules.length ?? 0;
  const mcpCount = overview?.mcpServers.length ?? 0;
  const permRulesCount =
    (overview?.permissions.allow.length ?? 0) +
    (overview?.permissions.ask.length ?? 0) +
    (overview?.permissions.deny.length ?? 0);
  const storageBytes = overview?.storage.totalBytes ?? 0;

  const renderNavBadge = (id: SectionId) => {
    if (id === "account") return quotaBadge ?? null;
    const ready = Boolean(overview);
    switch (id) {
      case "plugins":
        return (
          <span className={`agent-rail-count ${!ready || totalPluginsCount === 0 ? "is-zero" : ""}`}>
            {ready ? `${enabledPluginsCount}/${totalPluginsCount}` : "–"}
          </span>
        );
      case "skills":
        return (
          <span className={`agent-rail-count ${!ready || skillsAndAgentsCount === 0 ? "is-zero" : ""}`}>
            {ready ? skillsAndAgentsCount : "–"}
          </span>
        );
      case "rules":
        return (
          <span className={`agent-rail-count ${!ready || rulesCount === 0 ? "is-zero" : ""}`}>
            {ready ? rulesCount : "–"}
          </span>
        );
      case "mcp":
        return (
          <span className={`agent-rail-count ${!ready || mcpCount === 0 ? "is-zero" : ""}`}>
            {ready ? mcpCount : "–"}
          </span>
        );
      case "permissions":
        return (
          <span className={`agent-rail-count ${!ready || permRulesCount === 0 ? "is-zero" : ""}`}>
            {ready ? permRulesCount : "–"}
          </span>
        );
      case "storage":
        return (
          <span className={`agent-rail-count ${!ready || storageBytes === 0 ? "is-zero" : ""}`}>
            {ready ? formatBytesCompact(storageBytes) : "–"}
          </span>
        );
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
            hooksPath: overview?.settingsPath,
            refreshing: loading,
            onRefresh: () => void loadOverview(),
          })
        ) : (
          <div className="agent-rail-summary">
            <div className="agent-rail-summary-status">
              <span className="agent-rail-summary-title is-ok">{agent.displayName}</span>
            </div>
            <div className="agent-rail-summary-caps">
              {agent.cliVersion ? `v${agent.cliVersion}` : "CLI settings and local profiles"}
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
          ref={railNavRef}
          className="agent-rail-nav has-sliding-pill"
          role="tablist"
          aria-orientation="vertical"
          aria-label="Claude settings"
        >
          <SlidingRailPill indicator={railIndicator} />
          {groupedSections.map(({ group, items }, groupIdx) => (
            <React.Fragment key={group}>
              <div className={`agent-rail-group-label ${groupIdx > 0 ? "is-spaced" : ""}`}>{group}</div>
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
        {(editor || (section !== "account" && section !== "defaults")) && (
          <div className="codex-admin-header">
            <div>
              <h3>
                {editor
                  ? `${editor.isNew ? "Create" : "Edit"} ${editor.kind === "rules" ? "CLAUDE.md" : editor.kind}`
                  : active.label}
              </h3>
              <p>
                {editor
                  ? "Changes are written to the active NOVA Claude profile or workspace."
                  : overview?.workspacePath
                    ? overview.workspacePath
                    : overview?.configDir ?? "Claude profile"}
              </p>
            </div>
            <div className="codex-admin-header-controls">
              {showWorkspaceControls && (
                <div className="codex-admin-header-ws">
                  <NovaSelect
                    className="codex-admin-workspace-select"
                    ariaLabel="Claude workspace"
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
                    className="nova-btn nova-btn-ghost codex-admin-pick-btn"
                    title="Choose workspace"
                    onClick={async () => {
                      const picked = await pickDirectoryDialog("Select Claude workspace");
                      if (picked) setWorkspacePath(picked);
                    }}
                  >
                    <span>Browse</span>
                  </button>
                </div>
              )}
              <button
                type="button"
                className="nova-btn nova-btn-ghost"
                disabled={loading || busy}
                onClick={() => void loadOverview()}
              >
                <RefreshCw size={13} />
                {loading ? "Refreshing…" : "Refresh"}
              </button>
            </div>
          </div>
        )}
        {(error || notice) && (
          <div className={`codex-admin-banner ${error ? "is-error" : "is-success"}`} role={error ? "alert" : "status"}>
            {error || notice}
          </div>
        )}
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
                    onChange={(value) => setEditor({ ...editor, scope: value as CustomScope })}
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
                  <Save size={13} />Save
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
                    <Trash2 size={13} />Delete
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
                    <h4>Configured Plugins ({overview?.plugins?.length ?? 0})</h4>
                    <p>Plugin activation is saved in the active profile&apos;s settings.json under enabledPlugins.</p>
                  </div>
                </div>
                {overview?.plugins?.length ? (
                  overview.plugins.map((plugin) => (
                    <div className="codex-admin-row" key={plugin.name}>
                      <div className="codex-admin-row-copy">
                        <strong>{plugin.name}</strong>
                        <span>{plugin.enabled ? "Enabled" : "Disabled"}</span>
                      </div>
                      <button
                        type="button"
                        className="nova-btn nova-btn-ghost"
                        disabled={busy}
                        onClick={() => void togglePlugin(plugin.name, !plugin.enabled)}
                      >
                        {plugin.enabled ? "Disable" : "Enable"}
                      </button>
                    </div>
                  ))
                ) : (
                  <div className="settings-empty-note">No Claude plugins are configured in this profile.</div>
                )}
              </div>
            </section>
          ) : section === "skills" || section === "rules" ? (
            <section className="codex-admin-section-body">
              {!workspacePath && (
                <div className="codex-admin-muted">
                  Choose a workspace to inspect its .claude/skills, .claude/agents, and CLAUDE.md files.
                </div>
              )}
              {section === "skills" && (
                <div className="codex-admin-actions codex-admin-create-actions">
                  <button
                    type="button"
                    className="nova-btn nova-btn-ghost"
                    disabled={busy}
                    onClick={() => createCustomization("skill", "global")}
                  >
                    <Plus size={13} />Global skill
                  </button>
                  <button
                    type="button"
                    className="nova-btn nova-btn-ghost"
                    disabled={!workspacePath || busy}
                    onClick={() => createCustomization("skill", "workspace")}
                  >
                    <Plus size={13} />Workspace skill
                  </button>
                  <button
                    type="button"
                    className="nova-btn nova-btn-ghost"
                    disabled={busy}
                    onClick={() => createCustomization("agent", "global")}
                  >
                    <Plus size={13} />Global agent
                  </button>
                  <button
                    type="button"
                    className="nova-btn nova-btn-ghost"
                    disabled={!workspacePath || busy}
                    onClick={() => createCustomization("agent", "workspace")}
                  >
                    <Plus size={13} />Workspace agent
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
                      overview?.rules?.some((e) => e.scope === "global")
                        ? void editCustomization("rules", "global")
                        : createCustomization("rules", "global")
                    }
                  >
                    <FileText size={13} />Global CLAUDE.md
                  </button>
                  <button
                    type="button"
                    className="nova-btn nova-btn-ghost"
                    disabled={!workspacePath || busy}
                    onClick={() =>
                      overview?.rules?.some((e) => e.scope === "workspace")
                        ? void editCustomization("rules", "workspace")
                        : createCustomization("rules", "workspace")
                    }
                  >
                    <FileText size={13} />Workspace CLAUDE.md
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
                        <span className="codex-admin-row-meta">{formatBytes(entry.sizeBytes)}</span>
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
                    <p>Register a local stdio process or HTTP endpoint for this Claude profile.</p>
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
                    <Plus size={13} />Add MCP server
                  </button>
                </div>
              </div>

              <div className="codex-admin-card">
                <div className="codex-admin-card-head">
                  <div>
                    <h4>Configured Servers ({overview?.mcpServers?.length ?? 0})</h4>
                    <p>Active MCP servers loaded for this Claude profile.</p>
                  </div>
                </div>
                {overview?.mcpServers?.length ? (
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
                          if (window.confirm(`Remove MCP server “${server.name}” from Claude config?`)) {
                            void manageMcp("remove", server);
                          }
                        }}
                      >
                        <Trash2 size={13} />Remove
                      </button>
                    </div>
                  ))
                ) : (
                  <div className="settings-empty-note">No MCP servers configured in this profile.</div>
                )}
              </div>
            </section>
          ) : section === "permissions" ? (
            <section className="codex-admin-section-body">
              <div className="codex-admin-card">
                <div className="codex-admin-card-head">
                  <div>
                    <h4>Permission Mode</h4>
                    <p>Preserves unrelated settings.json keys and keeps dated backups.</p>
                  </div>
                  <button
                    type="button"
                    className="nova-btn nova-btn-primary"
                    disabled={busy}
                    onClick={() => void savePermissions()}
                  >
                    <Save size={13} />Save permissions
                  </button>
                </div>
                <div className="codex-admin-form-grid">
                  <label className="codex-admin-form-wide">
                    Default permission mode
                    <NovaSelect
                      value={permissions.defaultMode}
                      ariaLabel="Default permission mode"
                      options={[
                        { value: "default", label: "Default (prompt)" },
                        { value: "acceptEdits", label: "Accept edits" },
                        { value: "plan", label: "Plan" },
                        { value: "bypassPermissions", label: "Bypass permissions" },
                      ]}
                      onChange={(value) => setPermissions({ ...permissions, defaultMode: value })}
                    />
                  </label>
                </div>
              </div>

              <div className="agy-rules-columns">
                {(
                  [
                    {
                      key: "allow",
                      label: "ALLOW",
                      value: permissions.allowText,
                      placeholder: "Bash(git status*)",
                      onChange: (val: string) => setPermissions({ ...permissions, allowText: val }),
                    },
                    {
                      key: "ask",
                      label: "ASK",
                      value: permissions.askText,
                      placeholder: "Bash(rm *)",
                      onChange: (val: string) => setPermissions({ ...permissions, askText: val }),
                    },
                    {
                      key: "deny",
                      label: "DENY",
                      value: permissions.denyText,
                      placeholder: "Read(.env*)",
                      onChange: (val: string) => setPermissions({ ...permissions, denyText: val }),
                    },
                  ] as const
                ).map((bucket) => {
                  const count = bucket.value.split(/\r?\n/).filter((l) => l.trim()).length;
                  return (
                    <div key={bucket.key} className="agy-rule-bucket">
                      <div className="agy-rule-bucket-head">
                        <div className={`agy-rule-bucket-title is-${bucket.key}`}>
                          <span className={`agy-rule-bucket-dot is-${bucket.key}`} aria-hidden="true" />
                          <span>{bucket.label}</span>
                        </div>
                        <span className={`agent-rail-count ${count === 0 ? "is-zero" : ""}`}>{count}</span>
                      </div>
                      <textarea
                        className="nova-input codex-admin-trusted-dirs"
                        value={bucket.value}
                        onChange={(event) => bucket.onChange(event.target.value)}
                        placeholder={bucket.placeholder}
                      />
                    </div>
                  );
                })}
              </div>
            </section>
          ) : (
            <section className="codex-admin-section-body">
              <div className="codex-admin-card">
                <div className="codex-admin-card-head">
                  <div>
                    <h4>Sessions Storage</h4>
                    <p>
                      {overview?.storage?.count ?? 0} saved sessions ·{" "}
                      {formatBytes(overview?.storage?.totalBytes ?? 0)}
                    </p>
                  </div>
                </div>
                {overview?.storage?.items?.length ? (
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
                        <Trash2 size={13} />Delete
                      </button>
                    </div>
                  ))
                ) : (
                  <div className="settings-empty-note">No saved Claude sessions in this profile yet.</div>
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
