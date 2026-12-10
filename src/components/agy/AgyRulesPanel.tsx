import React from "react";
import { Pencil, RefreshCw } from "lucide-react";
import type { AgyAdminOverview } from "../../types";
import { NovaSelect } from "../NovaSelect";

export interface AgyRulesPanelProps {
  loading: boolean;
  selectedWorkspace: string;
  workspaceOptions: Array<{ value: string; label: string; hint?: string }>;
  ruleFilesList: NonNullable<AgyAdminOverview["rules"]>;
  inlineEditor: React.ReactNode;
  onWorkspaceScopeChange: (val: string) => void;
  onRefresh: () => void;
  onOpenInlineEditor: (opts: {
    title: string;
    subtitle: string;
    filePath: string;
    editable: boolean;
    templateContent?: string;
  }) => void;
}

export const AgyRulesPanel: React.FC<AgyRulesPanelProps> = ({
  loading,
  selectedWorkspace,
  workspaceOptions,
  ruleFilesList,
  inlineEditor,
  onWorkspaceScopeChange,
  onRefresh,
  onOpenInlineEditor,
}) => (
  <section className="agent-rail-panel agent-panel-enter" role="tabpanel">
    <div className="agent-rail-panel-head">
      <div>
        <h3>Rules</h3>
        <p className="agent-rail-panel-desc">Global and workspace instruction files.</p>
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
          title="Reload rule files"
          onClick={onRefresh}
        >
          <RefreshCw size={12} className={loading ? "spinning" : undefined} />
          <span>Refresh</span>
        </button>
      </div>
    </div>

    {inlineEditor}

    <div className="agy-section-card">
      <div className="agy-section-card-head">
        <div>
          <h4>Global Rules</h4>
          <p className="agent-rail-panel-desc">
            Applies to every project (<code>~/.gemini/config</code>)
          </p>
        </div>
      </div>
      <div className="agy-plugin-list">
        {ruleFilesList
          .filter((r) => r.scope === "global")
          .map((rule) => (
            <div key={rule.id} className="agy-plugin-row">
              <div className="agy-plugin-info">
                <div className="agy-plugin-title-row">
                  <strong>{rule.label}</strong>
                  <span className={rule.exists ? "badge-ok" : "workspace-chip"}>
                    {rule.exists ? `${rule.lineCount} lines` : "Not created"}
                  </span>
                </div>
                <div className="agy-plugin-meta">
                  <code>{rule.filePath}</code>
                </div>
                {rule.exists && (rule.description || rule.preview) && (
                  <div className="agy-plugin-meta">
                    {rule.description ? (
                      <span title="Parsed from YAML frontmatter">
                        {rule.description}
                      </span>
                    ) : (
                      <span>{rule.preview}</span>
                    )}
                  </div>
                )}
              </div>
              <button
                type="button"
                className="nova-btn nova-btn-ghost nova-btn-xs"
                onClick={() =>
                  onOpenInlineEditor({
                    title: rule.label,
                    subtitle: "Global Rule",
                    filePath: rule.filePath,
                    editable: true,
                    templateContent: `---\ndescription: Global instructions for Antigravity\n---\n# ${rule.label}\n\n- Add always-on instructions for Antigravity here.\n`,
                  })
                }
              >
                <Pencil size={11} />
                <span>{rule.exists ? "Edit" : "Create"}</span>
              </button>
            </div>
          ))}
      </div>
    </div>

    <div className="agy-section-card">
      <div className="agy-section-card-head">
        <div>
          <h4>Workspace Rules</h4>
          <p className="agent-rail-panel-desc">
            {selectedWorkspace
              ? selectedWorkspace
              : "Choose a workspace above to view or create project rules."}
          </p>
        </div>
      </div>
      {!selectedWorkspace ? (
        <div className="settings-empty-note">
          Select a workspace folder above to edit <code>AGENTS.md</code>, <code>GEMINI.md</code>,
          or <code>.agents/rules/*.md</code>.
        </div>
      ) : (
        <div className="agy-plugin-list">
          {ruleFilesList
            .filter((r) => r.scope === "workspace")
            .map((rule) => (
              <div key={rule.id} className="agy-plugin-row">
                <div className="agy-plugin-info">
                  <div className="agy-plugin-title-row">
                    <strong>{rule.label}</strong>
                    <span className={rule.exists ? "badge-ok" : "workspace-chip"}>
                      {rule.exists ? `${rule.lineCount} lines` : "Not created"}
                    </span>
                  </div>
                  <div className="agy-plugin-meta">
                    <code>{rule.filePath}</code>
                  </div>
                  {rule.exists && (rule.description || rule.preview) && (
                    <div className="agy-plugin-meta">
                      {rule.description ? (
                        <span title="Parsed from YAML frontmatter">
                          {rule.description}
                        </span>
                      ) : (
                        <span>{rule.preview}</span>
                      )}
                    </div>
                  )}
                </div>
                <button
                  type="button"
                  className="nova-btn nova-btn-ghost nova-btn-xs"
                  onClick={() =>
                    onOpenInlineEditor({
                      title: rule.label,
                      subtitle: "Workspace Rule",
                      filePath: rule.filePath,
                      editable: true,
                      templateContent: `---\ndescription: Project build, test, and style instructions\n---\n# Project Instructions\n\n- Document build, test, and style conventions for this repository.\n`,
                    })
                  }
                >
                  <Pencil size={11} />
                  <span>{rule.exists ? "Edit" : "Create"}</span>
                </button>
              </div>
            ))}
        </div>
      )}
    </div>
  </section>
);
