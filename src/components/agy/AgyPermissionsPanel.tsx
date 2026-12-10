import React from "react";
import { FileCode2, FolderPlus, Plus, RefreshCw, Save, Trash2, X } from "lucide-react";
import type { AgyAdminOverview, AgyCustomModelEntry, WorkspaceEntry } from "../../types";
import { pickDirectoryDialog } from "../../lib/nativeDialog";
import { NovaSelect } from "../NovaSelect";

const RULE_QUICK_PRESETS = [
  "command(git status)",
  "command(npm test)",
  "command(cargo test)",
  "write_file(src/)",
];

export interface AgyPermissionsPanelProps {
  loading: boolean;
  overview: AgyAdminOverview | null;
  ruleScope: "shared" | "cli";
  sharedRulesCount: number;
  cliRulesCount: number;
  ruleList: "allow" | "ask" | "deny";
  ruleInput: string;
  mutatingRule: boolean;
  mutatingCliSettings: boolean;
  trustedWorkspaces: string[];
  untrackedRecentWorkspaces: WorkspaceEntry[];
  customModelOpen: boolean;
  cmId: string;
  cmName: string;
  cmUrl: string;
  cmApiKeyEnv: string;
  cmThinking: string;
  cliModelDraft: string;
  inlineEditor: React.ReactNode;
  onRefresh: () => void;
  onRuleScopeChange: (s: "shared" | "cli") => void;
  onRuleListChange: (l: "allow" | "ask" | "deny") => void;
  onRuleInputChange: (v: string) => void;
  onAddRule: (overrideRule?: string) => void;
  onRemoveRule: (list: "allow" | "ask" | "deny", rule: string) => void;
  onCliSettingAction: (payload: {
    action:
      | "add_trusted"
      | "remove_trusted"
      | "set_telemetry"
      | "upsert_custom_model"
      | "remove_custom_model"
      | "set_cli_model"
      | "set_tui_prefs";
    path?: string;
    enabled?: boolean;
    customModel?: AgyCustomModelEntry;
    modelId?: string;
    cliModel?: string | null;
    colorScheme?: string | null;
    editorMode?: string | null;
  }) => Promise<void>;
  onToggleCustomModelOpen: () => void;
  onCmIdChange: (v: string) => void;
  onCmNameChange: (v: string) => void;
  onCmUrlChange: (v: string) => void;
  onCmApiKeyEnvChange: (v: string) => void;
  onCmThinkingChange: (v: string) => void;
  onCliModelDraftChange: (v: string) => void;
  onOpenInlineEditor: (opts: {
    title: string;
    subtitle: string;
    filePath: string;
    editable: boolean;
    templateContent?: string;
  }) => void;
}

export const AgyPermissionsPanel: React.FC<AgyPermissionsPanelProps> = ({
  loading,
  overview,
  ruleScope,
  sharedRulesCount,
  cliRulesCount,
  ruleList,
  ruleInput,
  mutatingRule,
  mutatingCliSettings,
  trustedWorkspaces,
  untrackedRecentWorkspaces,
  customModelOpen,
  cmId,
  cmName,
  cmUrl,
  cmApiKeyEnv,
  cmThinking,
  cliModelDraft,
  inlineEditor,
  onRefresh,
  onRuleScopeChange,
  onRuleListChange,
  onRuleInputChange,
  onAddRule,
  onRemoveRule,
  onCliSettingAction,
  onToggleCustomModelOpen,
  onCmIdChange,
  onCmNameChange,
  onCmUrlChange,
  onCmApiKeyEnvChange,
  onCmThinkingChange,
  onCliModelDraftChange,
  onOpenInlineEditor,
}) => (
  <section className="agent-rail-panel agent-panel-enter" role="tabpanel">
    <div className="agent-rail-panel-head">
      <div>
        <h3>Permissions</h3>
        <p className="agent-rail-panel-desc">
          {ruleScope === "shared"
            ? "Shared rules synced across Antigravity CLI & Desktop App (config.json)."
            : "CLI-only rules and trusted workspaces synced with settings.json."}
        </p>
      </div>
      <button
        type="button"
        className="nova-btn nova-btn-ghost nova-btn-xs"
        disabled={loading}
        title="Reload permissions & trusted workspaces"
        onClick={onRefresh}
      >
        <RefreshCw size={12} className={loading ? "spinning" : undefined} />
        <span>Refresh</span>
      </button>
    </div>

    <div className="agy-section-card">
      <div className="agy-section-card-head">
        <div>
          <h4>{ruleScope === "shared" ? "Shared Permission Rules" : "CLI Permission Rules"}</h4>
          <p className="agent-rail-panel-desc">
            Priority order: <strong>Deny</strong> → <strong>Ask</strong> → <strong>Allow</strong>
            {" · "}
            <code>
              {ruleScope === "shared"
                ? overview?.permissions.sharedConfigPath || "~/.gemini/config/config.json"
                : overview?.permissions.settingsPath || "~/.gemini/antigravity-cli/settings.json"}
            </code>
          </p>
        </div>
        <div className="agy-filter-chips" role="group" aria-label="Permission rule scope">
          <button
            type="button"
            className={`agy-filter-chip ${ruleScope === "shared" ? "is-active" : ""}`}
            onClick={() => onRuleScopeChange("shared")}
          >
            Shared · CLI + App ({sharedRulesCount})
          </button>
          <button
            type="button"
            className={`agy-filter-chip ${ruleScope === "cli" ? "is-active" : ""}`}
            onClick={() => onRuleScopeChange("cli")}
          >
            CLI only ({cliRulesCount})
          </button>
        </div>
      </div>

      <div className="agy-rule-form">
        <NovaSelect
          ariaLabel="Rule list"
          value={ruleList}
          options={[
            { value: "allow", label: "Allow" },
            { value: "ask", label: "Ask" },
            { value: "deny", label: "Deny" },
          ]}
          onChange={(next) => onRuleListChange(next as "allow" | "ask" | "deny")}
        />
        <input
          type="text"
          className="nova-input"
          placeholder="command(npm test) or write_file(src/)"
          value={ruleInput}
          onChange={(e) => onRuleInputChange(e.target.value)}
          onKeyDown={(e) => {
            if (e.key === "Enter") onAddRule();
          }}
        />
        <button
          type="button"
          className="nova-btn nova-btn-primary nova-btn-xs"
          disabled={!ruleInput.trim() || mutatingRule}
          onClick={() => onAddRule()}
        >
          <Plus size={13} />
          <span>Add</span>
        </button>
      </div>

      <div className="agy-preset-chips">
        <span className="muted-note" style={{ fontSize: 11.5 }}>
          Quick add to {ruleList}:
        </span>
        {RULE_QUICK_PRESETS.map((preset) => (
          <button
            key={preset}
            type="button"
            className="agy-filter-chip"
            disabled={mutatingRule}
            onClick={() => onAddRule(preset)}
          >
            + {preset}
          </button>
        ))}
      </div>

      <div className="agy-rules-columns">
        {(["allow", "ask", "deny"] as const).map((bucket) => {
          const entries =
            ruleScope === "shared"
              ? bucket === "allow"
                ? overview?.permissions?.sharedAllow ?? []
                : bucket === "ask"
                  ? overview?.permissions?.sharedAsk ?? []
                  : overview?.permissions?.sharedDeny ?? []
              : overview?.permissions?.[bucket] ?? [];
          return (
            <div key={bucket} className="agy-rule-bucket">
              <div className="agy-rule-bucket-head">
                <div className={`agy-rule-bucket-title is-${bucket}`}>
                  <span className={`agy-rule-bucket-dot is-${bucket}`} aria-hidden="true" />
                  <span>{bucket.toUpperCase()}</span>
                </div>
                <span className={`agent-rail-count ${entries.length === 0 ? "is-zero" : ""}`}>
                  {entries.length}
                </span>
              </div>
              {entries.length === 0 ? (
                <div className="muted-note" style={{ fontSize: 11.5 }}>
                  No rules configured
                </div>
              ) : (
                <div className="agy-rule-chips">
                  {entries.map((r) => (
                    <span key={r} className="agy-rule-chip">
                      <code>{r}</code>
                      <button
                        type="button"
                        title="Remove rule"
                        aria-label={`Remove rule ${r}`}
                        disabled={mutatingRule}
                        onClick={() => onRemoveRule(bucket, r)}
                      >
                        <Trash2 size={11} />
                      </button>
                    </span>
                  ))}
                </div>
              )}
            </div>
          );
        })}
      </div>
    </div>

    <div className="agy-section-card">
      <div className="agy-section-card-head">
        <div>
          <h4>Trusted Workspaces</h4>
          <p className="agent-rail-panel-desc">
            Directories pre-authorized for Antigravity CLI sessions
          </p>
        </div>
        <button
          type="button"
          className="nova-btn nova-btn-ghost nova-btn-xs"
          disabled={mutatingCliSettings}
          onClick={async () => {
            const picked = await pickDirectoryDialog("Select trusted workspace folder");
            if (picked) {
              await onCliSettingAction({ action: "add_trusted", path: picked });
            }
          }}
        >
          <FolderPlus size={12} />
          <span>Trust folder</span>
        </button>
      </div>

      {trustedWorkspaces.length === 0 ? (
        <div className="settings-empty-note">No trusted workspaces configured yet.</div>
      ) : (
        <div className="agy-trusted-list">
          {trustedWorkspaces.map((tw) => (
            <span key={tw} className="agy-rule-chip">
              <code>{tw}</code>
              <button
                type="button"
                title="Remove trusted workspace"
                aria-label={`Remove ${tw}`}
                disabled={mutatingCliSettings}
                onClick={() =>
                  void onCliSettingAction({ action: "remove_trusted", path: tw })
                }
              >
                <X size={11} />
              </button>
            </span>
          ))}
        </div>
      )}

      {untrackedRecentWorkspaces.length > 0 && (
        <div className="agy-preset-chips">
          <span className="muted-note" style={{ fontSize: 11.5 }}>
            Quick trust recent:
          </span>
          {untrackedRecentWorkspaces.slice(0, 4).map((rw) => (
            <button
              key={rw.path}
              type="button"
              className="agy-filter-chip"
              disabled={mutatingCliSettings}
              title={rw.path}
              onClick={() =>
                void onCliSettingAction({ action: "add_trusted", path: rw.path })
              }
            >
              + {rw.name}
            </button>
          ))}
        </div>
      )}
    </div>

    <div className="agy-section-card">
      <div className="agy-section-card-head">
        <div>
          <h4>Custom Models (<code>customModels</code>)</h4>
          <p className="agent-rail-panel-desc">
            BYOK <code>gemini-api://</code> or custom OpenAI-compatible endpoints in{" "}
            <code>settings.json</code>
          </p>
        </div>
        <button
          type="button"
          className={`nova-btn nova-btn-xs ${customModelOpen ? "nova-btn-primary" : "nova-btn-ghost"}`}
          onClick={onToggleCustomModelOpen}
        >
          <Plus size={12} />
          <span>Add Model</span>
        </button>
      </div>

      {customModelOpen && (
        <div className="agy-install-drawer">
          <div className="agy-custom-model-grid">
            <input
              type="text"
              className="nova-input"
              placeholder="Model ID (e.g. gemini-api://gemini-2.5-pro)"
              value={cmId}
              onChange={(e) => onCmIdChange(e.target.value)}
            />
            <input
              type="text"
              className="nova-input"
              placeholder="Display name (optional)"
              value={cmName}
              onChange={(e) => onCmNameChange(e.target.value)}
            />
            <input
              type="text"
              className="nova-input"
              placeholder="Endpoint URL (optional, e.g. gemini-api://...)"
              value={cmUrl}
              onChange={(e) => onCmUrlChange(e.target.value)}
            />
            <input
              type="text"
              className="nova-input"
              placeholder="API Key Env (optional, e.g. GEMINI_API_KEY)"
              value={cmApiKeyEnv}
              onChange={(e) => onCmApiKeyEnvChange(e.target.value)}
            />
            <NovaSelect
              ariaLabel="Custom model thinking level"
              value={cmThinking}
              options={[
                { value: "", label: "Thinking: Default" },
                { value: "low", label: "low" },
                { value: "medium", label: "medium" },
                { value: "high", label: "high" },
                { value: "xhigh", label: "xhigh" },
                { value: "max", label: "max" },
              ]}
              onChange={onCmThinkingChange}
            />
            <button
              type="button"
              className="nova-btn nova-btn-primary nova-btn-xs"
              disabled={!cmId.trim() || mutatingCliSettings}
              onClick={() =>
                void onCliSettingAction({
                  action: "upsert_custom_model",
                  customModel: {
                    id: cmId.trim(),
                    name: cmName.trim() || null,
                    url: cmUrl.trim() || null,
                    apiKeyEnv: cmApiKeyEnv.trim() || null,
                    thinkingLevel: cmThinking || null,
                  },
                })
              }
            >
              <Save size={12} />
              <span>Save Model</span>
            </button>
          </div>
        </div>
      )}

      {(overview?.permissions.customModels?.length ?? 0) === 0 ? (
        <div className="settings-empty-note">No custom models configured in settings.json.</div>
      ) : (
        <div className="agy-conv-list">
          {overview!.permissions.customModels!.map((cm) => (
            <div key={cm.id} className="agy-conv-row">
              <div style={{ minWidth: 0, flex: "1 1 auto" }}>
                <strong style={{ fontSize: 12.5, color: "#f4f3f0" }}>
                  {cm.name || cm.id}
                </strong>
                <div className="muted-note" style={{ fontSize: 11 }}>
                  <code>{cm.id}</code>
                  {cm.url && cm.url !== cm.id ? ` · ${cm.url}` : ""}
                  {cm.apiKeyEnv ? ` · $${cm.apiKeyEnv}` : ""}
                  {cm.thinkingLevel ? ` · ${cm.thinkingLevel}` : ""}
                </div>
              </div>
              <button
                type="button"
                className="nova-btn nova-btn-ghost nova-btn-xs"
                title="Remove custom model"
                disabled={mutatingCliSettings}
                onClick={() =>
                  void onCliSettingAction({
                    action: "remove_custom_model",
                    modelId: cm.id,
                  })
                }
              >
                <Trash2 size={11} />
              </button>
            </div>
          ))}
        </div>
      )}
    </div>

    <div className="agy-section-card">
      <div className="agy-section-card-head">
        <div>
          <h4>CLI Preferences &amp; Raw Config Files</h4>
          <p className="agent-rail-panel-desc">
            CLI TUI settings (<code>settings.json</code>) and direct JSON inspection
          </p>
        </div>
      </div>

      <div className="agy-custom-model-grid">
        <div className="agy-policy-cell">
          <span className="agy-policy-key">Default CLI Model</span>
          <div className="agy-install-row" style={{ marginTop: 4 }}>
            <input
              type="text"
              className="nova-input"
              placeholder="CLI default model slug"
              value={cliModelDraft}
              onChange={(e) => onCliModelDraftChange(e.target.value)}
            />
            <button
              type="button"
              className="nova-btn nova-btn-ghost nova-btn-xs"
              disabled={mutatingCliSettings}
              onClick={() =>
                void onCliSettingAction({
                  action: "set_cli_model",
                  cliModel: cliModelDraft.trim() || null,
                })
              }
            >
              Save
            </button>
          </div>
        </div>

        <div className="agy-policy-cell">
          <span className="agy-policy-key">Color Scheme</span>
          <div className="agy-policy-control">
            <NovaSelect
              ariaLabel="CLI Color Scheme"
              value={overview?.permissions.colorScheme || ""}
              disabled={mutatingCliSettings}
              options={[
                { value: "", label: "Default" },
                { value: "auto", label: "Auto" },
                { value: "adaptive", label: "Adaptive (Light/Dark)" },
                { value: "dark", label: "Dark" },
                { value: "light", label: "Light" },
              ]}
              onChange={(val) =>
                void onCliSettingAction({ action: "set_tui_prefs", colorScheme: val })
              }
            />
          </div>
        </div>

        <div className="agy-policy-cell">
          <span className="agy-policy-key">Editor Mode</span>
          <div className="agy-policy-control">
            <NovaSelect
              ariaLabel="CLI Editor Mode"
              value={overview?.permissions.editorMode || ""}
              disabled={mutatingCliSettings}
              options={[
                { value: "", label: "Default" },
                { value: "default", label: "Standard" },
                { value: "vim", label: "Vim" },
              ]}
              onChange={(val) =>
                void onCliSettingAction({ action: "set_tui_prefs", editorMode: val })
              }
            />
          </div>
        </div>
      </div>

      <div className="agy-config-file-row">
        <span className="muted-note" style={{ fontSize: 11.5 }}>
          Raw JSON configs:
        </span>
        {[
          {
            label: "settings.json",
            path: overview?.permissions.settingsPath || "",
            title: "CLI settings.json",
          },
          {
            label: "config.json",
            path: overview?.permissions.sharedConfigPath || "",
            title: "Shared config.json",
          },
          {
            label: "hooks.json",
            path: overview?.hooksJsonPath || "",
            title: "AGY hooks.json",
          },
          {
            label: "mcp_config.json",
            path: overview?.mcpConfigPath || "",
            title: "AGY mcp_config.json",
          },
        ]
          .filter((item) => Boolean(item.path))
          .map((item) => (
            <button
              key={item.label}
              type="button"
              className="nova-btn nova-btn-ghost nova-btn-xs"
              title={item.path}
              onClick={() =>
                onOpenInlineEditor({
                  title: item.title,
                  subtitle: item.path,
                  filePath: item.path,
                  editable: true,
                  templateContent: "{\n}\n",
                })
              }
            >
              <FileCode2 size={11} />
              <span>{item.label}</span>
            </button>
          ))}
      </div>
    </div>

    {inlineEditor}
  </section>
);
