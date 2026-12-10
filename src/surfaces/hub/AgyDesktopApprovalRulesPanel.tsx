import React, { useState } from "react";
import { Plus, Trash2 } from "lucide-react";
import { ApprovalRule } from "../../types";
import { novaApi } from "../../lib/novaClient";
import { NovaSelect } from "../../components/NovaSelect";

interface AgyDesktopApprovalRulesPanelProps {
  approvalRules: ApprovalRule[];
}

export const AgyDesktopApprovalRulesPanel: React.FC<AgyDesktopApprovalRulesPanelProps> = ({
  approvalRules,
}) => {
  const [rulePattern, setRulePattern] = useState("");
  const [ruleTool, setRuleTool] = useState("run_command");
  const [ruleAction, setRuleAction] = useState<"allow" | "deny">("allow");
  const [ruleScope, setRuleScope] = useState<"global" | "workspace">("global");

  const handleAddRule = () => {
    const clean = rulePattern.trim();
    if (!clean) return;
    void novaApi.addRule({
      action: ruleAction,
      scope: ruleScope,
      toolMatcher: ruleTool,
      pattern: clean,
      label: `${ruleAction.toUpperCase()} "${clean}"`,
    });
    setRulePattern("");
  };

  return (
    <section className="agent-rail-panel agent-panel-enter" role="tabpanel">
      <div className="agent-rail-panel-head">
        <div>
          <h3>Approval Rules</h3>
          <p className="agent-rail-panel-desc">
            Allow or block Desktop App tools. Deny always wins.
          </p>
        </div>
      </div>

      <div className="hooks-rule-form">
        <NovaSelect
          ariaLabel="Rule action"
          value={ruleAction}
          options={[
            { value: "allow", label: "Allow" },
            { value: "deny", label: "Block" },
          ]}
          onChange={(next) => setRuleAction(next as "allow" | "deny")}
        />
        <NovaSelect
          ariaLabel="Tool matcher"
          value={ruleTool}
          options={[
            { value: "run_command", label: "run_command" },
            { value: "edit_file", label: "edit_file" },
            { value: "*", label: "Any tool (*)" },
          ]}
          onChange={setRuleTool}
        />
        <NovaSelect
          ariaLabel="Rule scope"
          value={ruleScope}
          options={[
            { value: "global", label: "Global" },
            { value: "workspace", label: "Workspace" },
          ]}
          onChange={(next) => setRuleScope(next as "global" | "workspace")}
        />
        <input
          className="nova-input"
          placeholder="Command prefix or pattern"
          value={rulePattern}
          onChange={(e) => setRulePattern(e.target.value)}
          onKeyDown={(e) => {
            if (e.key === "Enter") handleAddRule();
          }}
        />
        <button
          type="button"
          className="nova-btn nova-btn-primary nova-btn-xs"
          disabled={!rulePattern.trim()}
          onClick={handleAddRule}
        >
          <Plus size={13} /> Add rule
        </button>
      </div>

      {approvalRules.length === 0 ? (
        <div
          className="settings-empty-note"
          title="Deny rules always take priority, including in Turbo mode."
        >
          No custom approval rules yet.
        </div>
      ) : (
        <div className="settings-list">
          {approvalRules.map((r) => (
            <div key={r.id} className="settings-list-row">
              <div className="settings-list-main">
                <span className={r.action === "allow" ? "badge-ok" : "badge-deny"}>
                  {r.action.toUpperCase()}
                </span>
                <code className="settings-inline-code">{r.pattern}</code>
                <span className="muted-note" style={{ fontSize: 12 }}>
                  {r.toolMatcher} · {r.scope}
                </span>
              </div>
              <button
                type="button"
                className="nova-btn nova-btn-ghost nova-btn-xs"
                title="Delete rule"
                aria-label={`Delete rule ${r.pattern}`}
                onClick={() => void novaApi.deleteRule(r.id)}
              >
                <Trash2 size={12} />
              </button>
            </div>
          ))}
        </div>
      )}
    </section>
  );
};
