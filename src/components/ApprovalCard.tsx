import React, { useState } from "react";
import { AlertTriangle, Check, FolderGit2, Pencil, ShieldAlert, ShieldCheck, Terminal, X } from "lucide-react";
import { PendingApproval } from "../types";
import { novaApi } from "../lib/novaClient";
import { DiffViewer } from "./DiffViewer";

interface ApprovalCardProps {
  approval: PendingApproval;
}

export const ApprovalCard: React.FC<ApprovalCardProps> = ({ approval }) => {
  const risk = approval.risk;
  const riskClass = `risk-badge risk-${risk.level}`;
  const [editing, setEditing] = useState(false);
  const [cmd, setCmd] = useState(approval.commandLine ?? "");
  const [denying, setDenying] = useState(false);
  const [reason, setReason] = useState("");
  const [resolving, setResolving] = useState(false);
  const [resolveError, setResolveError] = useState<string | null>(null);

  const resolve = async (
    decision: "allow" | "deny" | "ask",
    scope?: "session" | "workspace" | "global",
    editedCommand?: string,
    denyReason?: string,
  ) => {
    if (resolving) return;
    setResolving(true);
    setResolveError(null);
    try {
      const result = await novaApi.resolveApproval(approval.id, decision, scope, editedCommand, denyReason);
      if (!result?.ok) setResolveError(result?.error || "Approval could not be delivered. The request may have expired.");
    } catch (error) {
      setResolveError(error instanceof Error ? error.message : "Could not contact NOVA to resolve approval.");
    } finally {
      setResolving(false);
    }
  };

  return (
    <div className={`nova-approval-card border-risk-${risk.level}`}>
      <div className="nova-approval-top">
        <div className="nova-approval-meta">
          <span className="agent-chip">{approval.agent.toUpperCase()}</span>
          <span className="workspace-chip">
            <FolderGit2 size={12} />
            {approval.workspaceName}
            {approval.gitBranch ? ` (${approval.gitBranch})` : ""}
          </span>
          <span className="tool-chip">{approval.toolName}</span>
        </div>

        <div className={riskClass} title={risk.reasons.join(" • ")}>
          {risk.score >= 60 ? <ShieldAlert size={13} /> : <ShieldCheck size={13} />}
          <span>
            {risk.level.toUpperCase()} ({risk.score})
          </span>
        </div>
      </div>

      {approval.commandLine && !editing && (
        <div className="nova-cmd-preview">
          <Terminal size={13} className="cmd-icon" />
          <code>{approval.commandLine}</code>
        </div>
      )}

      {approval.commandLine && editing && (
        <textarea
          className="nova-textarea approval-edit"
          rows={3}
          value={cmd}
          onChange={(e) => setCmd(e.target.value)}
          spellCheck={false}
        />
      )}

      {approval.targetFile && !approval.commandLine && (
        <div className="nova-cmd-preview">
          <code>{approval.targetFile}</code>
        </div>
      )}

      {risk.reasons.length > 0 && (
        <div className="nova-risk-reasons">
          <AlertTriangle size={12} />
          <span>{risk.reasons.join(" · ")}</span>
        </div>
      )}

      {approval.diffPreview && <DiffViewer diff={approval.diffPreview} compact />}

      {denying && (
        <input
          className="nova-input nova-input-xs"
          autoFocus
          placeholder="Tell the agent what to do instead…"
          value={reason}
          onChange={(e) => setReason(e.target.value)}
          onKeyDown={(e) => {
            if (e.key === "Enter") void resolve("deny", undefined, undefined, reason);
          }}
        />
      )}

      {resolveError && <div className="nova-approval-resolve-error" role="alert">{resolveError}</div>}

      <div className="nova-approval-actions">
        {editing ? (
          <button
            className="nova-btn nova-btn-allow"
            disabled={resolving}
            onClick={() => void resolve("allow", undefined, cmd)}
          >
            <Check size={14} />
            <span>Allow Edited</span>
          </button>
        ) : (
          <button className="nova-btn nova-btn-allow" disabled={resolving} onClick={() => void resolve("allow")}>
            <Check size={14} />
            <span>Allow Once</span>
          </button>
        )}

        {approval.commandLine && approval.supportsCommandEdit !== false && (
          <button className="nova-btn nova-btn-ghost" onClick={() => setEditing((v) => !v)}>
            <Pencil size={12} />
            <span>{editing ? "Cancel edit" : "Edit"}</span>
          </button>
        )}

        <button
          className="nova-btn nova-btn-rule"
          disabled={resolving}
          onClick={() => void resolve("allow", "session")}
          title={
            risk.suggestedRulePattern
              ? `Auto-allow "${risk.suggestedRulePattern}" for this session`
              : "Allow for this session"
          }
        >
          <span>Allow Session</span>
        </button>

        <button
          className="nova-btn nova-btn-rule"
          disabled={resolving}
          onClick={() => void resolve("allow", "workspace")}
          title={
            risk.suggestedRulePattern
              ? `Always allow "${risk.suggestedRulePattern}" in ${approval.workspaceName}`
              : "Always allow in this repo"
          }
        >
          <span>Always in Repo</span>
        </button>

        {!approval.isHeadlessCli && (
          <button className="nova-btn nova-btn-ghost" disabled={resolving} onClick={() => void resolve("ask")}>
            <span>Reply in App</span>
          </button>
        )}

        <button
          className="nova-btn nova-btn-deny"
          disabled={resolving}
          onClick={() => {
            if (!denying) setDenying(true);
            else void resolve("deny", undefined, undefined, reason);
          }}
        >
          <X size={14} />
          <span>{denying && reason ? "Deny + steer" : "Deny"}</span>
        </button>
      </div>
    </div>
  );
};
