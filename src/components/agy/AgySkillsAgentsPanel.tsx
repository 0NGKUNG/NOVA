import React from "react";
import { Bot, FileCode2, Pencil, Plus, RefreshCw, Search, X } from "lucide-react";
import type { AgyAdminOverview } from "../../types";
import { NovaSelect } from "../NovaSelect";

export type SkillScopeFilter = "all" | "workspace" | "global" | "plugin";

export interface AgySkillsAgentsPanelProps {
  loading: boolean;
  skillsCount: number;
  agentsCount: number;
  selectedWorkspace: string;
  workspaceOptions: Array<{ value: string; label: string; hint?: string }>;
  skillQuery: string;
  skillFilter: SkillScopeFilter;
  createKind: "skill" | "agent" | null;
  createScope: "global" | "workspace";
  createName: string;
  createDesc: string;
  createBody: string;
  creatingItem: boolean;
  filteredCustomAgents: NonNullable<AgyAdminOverview["customAgentEntries"]>;
  filteredSkills: NonNullable<AgyAdminOverview["skills"]>;
  inlineEditor: React.ReactNode;
  onWorkspaceScopeChange: (val: string) => void;
  onRefresh: () => void;
  onSkillQueryChange: (q: string) => void;
  onToggleCreateKind: (kind: "skill" | "agent") => void;
  onCloseCreate: () => void;
  onSkillFilterChange: (f: SkillScopeFilter) => void;
  onCreateScopeChange: (s: "global" | "workspace") => void;
  onCreateNameChange: (v: string) => void;
  onCreateDescChange: (v: string) => void;
  onCreateBodyChange: (v: string) => void;
  onCreateSkillOrAgent: () => void;
  onOpenInlineEditor: (opts: {
    title: string;
    subtitle: string;
    filePath: string;
    editable: boolean;
  }) => void;
}

export const AgySkillsAgentsPanel: React.FC<AgySkillsAgentsPanelProps> = ({
  loading,
  skillsCount,
  agentsCount,
  selectedWorkspace,
  workspaceOptions,
  skillQuery,
  skillFilter,
  createKind,
  createScope,
  createName,
  createDesc,
  createBody,
  creatingItem,
  filteredCustomAgents,
  filteredSkills,
  inlineEditor,
  onWorkspaceScopeChange,
  onRefresh,
  onSkillQueryChange,
  onToggleCreateKind,
  onCloseCreate,
  onSkillFilterChange,
  onCreateScopeChange,
  onCreateNameChange,
  onCreateDescChange,
  onCreateBodyChange,
  onCreateSkillOrAgent,
  onOpenInlineEditor,
}) => (
  <section className="agent-rail-panel agent-panel-enter" role="tabpanel">
    <div className="agent-rail-panel-head">
      <div>
        <h3>Skills &amp; Agents</h3>
        <p className="agent-rail-panel-desc">
          {skillsCount} slash skill{skillsCount === 1 ? "" : "s"} ·{" "}
          {agentsCount} custom agent{agentsCount === 1 ? "" : "s"}
        </p>
      </div>
      <div className="agent-rail-panel-head-actions">
        <NovaSelect
          className="agy-ws-scope-select"
          ariaLabel="Workspace scope"
          value={selectedWorkspace}
          options={workspaceOptions}
          onChange={onWorkspaceScopeChange}
        />
        <button
          type="button"
          className="nova-btn nova-btn-ghost nova-btn-xs"
          disabled={loading}
          title="Reload skills and custom agents"
          onClick={onRefresh}
        >
          <RefreshCw size={12} className={loading ? "spinning" : undefined} />
          <span>Refresh</span>
        </button>
      </div>
    </div>

    <div className="agy-custom-toolbar">
      <div className="history-search-box" style={{ flex: 1, minWidth: 160 }}>
        <Search size={12} />
        <input
          type="text"
          placeholder="Filter skills & custom agents…"
          value={skillQuery}
          onChange={(e) => onSkillQueryChange(e.target.value)}
        />
      </div>
      <div className="nova-btn-group">
        <button
          type="button"
          className={`nova-btn nova-btn-xs ${createKind === "skill" ? "nova-btn-primary" : "nova-btn-ghost"}`}
          onClick={() => onToggleCreateKind("skill")}
        >
          <Plus size={12} />
          <span>New Skill</span>
        </button>
        <button
          type="button"
          className={`nova-btn nova-btn-xs ${createKind === "agent" ? "nova-btn-primary" : "nova-btn-ghost"}`}
          onClick={() => onToggleCreateKind("agent")}
        >
          <Bot size={12} />
          <span>New Agent</span>
        </button>
      </div>
    </div>

    <div className="agy-filter-chips">
      {(
        [
          { id: "all", label: "All" },
          { id: "workspace", label: "Workspace" },
          { id: "global", label: "Global" },
          { id: "plugin", label: "Plugins & Built-in" },
        ] as Array<{ id: SkillScopeFilter; label: string }>
      ).map((chip) => (
        <button
          key={chip.id}
          type="button"
          className={`agy-filter-chip ${skillFilter === chip.id ? "is-active" : ""}`}
          onClick={() => onSkillFilterChange(chip.id)}
        >
          {chip.label}
        </button>
      ))}
    </div>

    {createKind && (
      <div className="agy-create-card">
        <div className="agy-create-card-head">
          <strong>Create {createKind === "skill" ? "Skill (SKILL.md)" : "Custom Agent (.md)"}</strong>
          <div className="nova-btn-group">
            <NovaSelect
              ariaLabel="Target scope"
              value={createScope}
              options={[
                { value: "global", label: "Global (~/.gemini/config)" },
                ...(selectedWorkspace
                  ? [{ value: "workspace", label: "Workspace (.agents)" }]
                  : []),
              ]}
              onChange={(v) => onCreateScopeChange(v as "global" | "workspace")}
            />
            <button
              type="button"
              className="nova-btn nova-btn-ghost nova-btn-xs"
              onClick={onCloseCreate}
            >
              <X size={12} />
            </button>
          </div>
        </div>
        <div className="agy-create-grid">
          <input
            type="text"
            className="nova-input"
            placeholder={
              createKind === "skill"
                ? "Skill name (e.g. deploy-check)"
                : "Agent name (e.g. rust-reviewer)"
            }
            value={createName}
            onChange={(e) => onCreateNameChange(e.target.value)}
          />
          <input
            type="text"
            className="nova-input"
            placeholder="When should Antigravity activate this?"
            value={createDesc}
            onChange={(e) => onCreateDescChange(e.target.value)}
          />
        </div>
        <textarea
          className="nova-input agy-md-textarea"
          rows={4}
          placeholder="Markdown instructions…"
          value={createBody}
          onChange={(e) => onCreateBodyChange(e.target.value)}
        />
        <div className="agy-create-actions">
          <button
            type="button"
            className="nova-btn nova-btn-primary nova-btn-xs"
            disabled={
              !createName.trim() ||
              (createKind === "skill" && !createDesc.trim()) ||
              creatingItem
            }
            onClick={onCreateSkillOrAgent}
          >
            <Plus size={12} />
            <span>{creatingItem ? "Creating…" : `Create ${createKind}`}</span>
          </button>
        </div>
      </div>
    )}

    {inlineEditor}

    <div className="agy-plugin-list">
      {filteredCustomAgents.map((ag) => (
        <div key={`ag:${ag.scope}:${ag.name}`} className="agy-plugin-row">
          <div className="agy-plugin-info">
            <div className="agy-plugin-title-row">
              <Bot size={13} />
              <strong>{ag.name}</strong>
              <span className="workspace-chip">agent · {ag.scope}</span>
            </div>
            {ag.description && <div className="agy-plugin-meta">{ag.description}</div>}
          </div>
          {ag.filePath && (
            <button
              type="button"
              className="nova-btn nova-btn-ghost nova-btn-xs"
              onClick={() =>
                onOpenInlineEditor({
                  title: ag.name,
                  subtitle: `Custom Agent (${ag.scope})`,
                  filePath: ag.filePath,
                  editable: ag.editable,
                })
              }
            >
              {ag.editable ? <Pencil size={11} /> : <FileCode2 size={11} />}
              <span>{ag.editable ? "Edit" : "View"}</span>
            </button>
          )}
        </div>
      ))}

      {filteredSkills.map((sk) => (
        <div key={`sk:${sk.scope}:${sk.filePath}`} className="agy-plugin-row">
          <div className="agy-plugin-info">
            <div className="agy-plugin-title-row">
              <strong>/{sk.name}</strong>
              <span className="workspace-chip">{sk.sourceLabel}</span>
            </div>
            {sk.description && <div className="agy-plugin-meta">{sk.description}</div>}
          </div>
          <button
            type="button"
            className="nova-btn nova-btn-ghost nova-btn-xs"
            onClick={() =>
              onOpenInlineEditor({
                title: `/${sk.name}`,
                subtitle: sk.sourceLabel,
                filePath: sk.filePath,
                editable: sk.editable,
              })
            }
          >
            {sk.editable ? <Pencil size={11} /> : <FileCode2 size={11} />}
            <span>{sk.editable ? "Edit" : "View"}</span>
          </button>
        </div>
      ))}

      {filteredSkills.length === 0 && filteredCustomAgents.length === 0 && (
        <div className="settings-empty-note">No skills or custom agents match your filter.</div>
      )}
    </div>
  </section>
);
