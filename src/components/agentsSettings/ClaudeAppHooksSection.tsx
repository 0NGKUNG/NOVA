import React, { useCallback, useEffect, useState } from "react";
import { novaApi } from "../../lib/novaClient";
import { StatusBanner } from "../NovaSwitch";

export const ClaudeAppHooksSection: React.FC<{ profileKey?: string }> = ({ profileKey = "default" }) => {
  const [data,setData]=useState<{overview?:{settingsPath:string;authenticated:boolean|null;desktopAppDetected:boolean;desktopConfigPaths:string[];hookBinaryExists:boolean;hooksInstalled:boolean}}|null>(null);
  const [busy,setBusy]=useState(false); const [error,setError]=useState(""); const [preview,setPreview]=useState(""); const [pendingInstall,setPendingInstall]=useState<boolean|null>(null);
  const refresh=useCallback(async()=>{const r=await novaApi.getClaudeAdmin();if(r.ok)setData(r);else setError(r.error||"Could not read Claude status.")},[profileKey]);
  useEffect(()=>{void refresh()},[refresh]);
  const overview=data?.overview;
  const makePreview=async(install:boolean)=>{setBusy(true);setError("");const r=await novaApi.previewClaudeHooks(install);if(r.ok){setPreview(r.diff||"");setPendingInstall(install)}else setError(r.error||"Could not prepare hook changes.");setBusy(false)};
  return (
    <section className="agent-rail-panel agent-panel-enter" role="tabpanel">
      <div className="agent-rail-panel-head">
        <div>
          <h3>Claude Code &amp; Hooks</h3>
          <p className="agent-rail-panel-desc">
            Sign-in, settings, and hooks follow the active NOVA Claude Code profile. Claude Desktop detection is read-only.
          </p>
        </div>
      </div>
      {error && (
        <StatusBanner tone="error" message={error} onDismiss={() => setError("")} />
      )}
      <div className="agent-rail-settings-rows">
        <div className="settings-list-row">
          <span>Claude Code sign-in</span>
          <span>
            {overview?.authenticated === true
              ? "Signed in"
              : overview?.authenticated === false
                ? "Signed out · run claude auth login"
                : "Unavailable"}
          </span>
        </div>
        <div className="settings-list-row">
          <span>Active NOVA Claude settings</span>
          <code>{overview?.settingsPath || "Loading…"}</code>
        </div>
        <div className="settings-list-row">
          <span>Claude Desktop App</span>
          <span>{overview?.desktopAppDetected ? "Detected" : "Not detected"}</span>
        </div>
        <div className="settings-list-row">
          <span>NOVA hook binary</span>
          <span>{overview?.hookBinaryExists ? "Ready" : "Missing"}</span>
        </div>
        <div className="settings-list-row">
          <span>Claude Code hooks</span>
          <span>{overview?.hooksInstalled ? "Installed" : "Not installed"}</span>
        </div>
        {overview?.desktopConfigPaths.map((p) => (
          <div className="settings-list-row" key={p}>
            <span>Desktop config (read only)</span>
            <code>{p}</code>
          </div>
        ))}
      </div>
      <div className="nova-btn-group">
        <button
          type="button"
          className="nova-btn nova-btn-primary nova-btn-xs"
          disabled={busy || !overview?.hookBinaryExists}
          onClick={() => void makePreview(!overview?.hooksInstalled)}
        >
          {busy ? "Preparing…" : overview?.hooksInstalled ? "Preview uninstall" : "Preview install"}
        </button>
      </div>
      {preview && (
        <>
          <pre className="nova-diff-pre">{preview}</pre>
          <div className="nova-btn-group">
            <button
              type="button"
              className="nova-btn nova-btn-primary nova-btn-xs"
              disabled={busy}
              onClick={async () => {
                setBusy(true);
                const r = await novaApi.setClaudeHooks(pendingInstall === true);
                if (!r.ok) setError(r.error || "Could not update hooks.");
                setPreview("");
                setPendingInstall(null);
                await refresh();
                setBusy(false);
              }}
            >
              Apply backed up change
            </button>
            <button
              type="button"
              className="nova-btn nova-btn-ghost nova-btn-xs"
              onClick={() => {
                setPreview("");
                setPendingInstall(null);
              }}
            >
              Cancel
            </button>
          </div>
        </>
      )}
    </section>
  );
};
