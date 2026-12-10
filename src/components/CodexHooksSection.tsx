import React, { useCallback, useEffect, useState } from "react";
import { Check, RefreshCw } from "lucide-react";
import { CodexHookStatus } from "../types";
import { novaApi } from "../lib/novaClient";
import { NovaSwitch, SettingRow, StatusBanner } from "./NovaSwitch";

export const CodexHooksSection: React.FC = () => {
  const [status, setStatus] = useState<CodexHookStatus | null>(null);
  const [loading, setLoading] = useState(true);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const load = useCallback(async () => {
    setLoading(true); setError(null);
    try {
      const result = await novaApi.getCodexHooks();
      if (!result.ok || !result.status) throw new Error(result.error || "Could not inspect Codex notify settings.");
      setStatus(result.status);
    } catch (e) { setError(e instanceof Error ? e.message : "Could not inspect Codex notify settings."); }
    finally { setLoading(false); }
  }, []);
  useEffect(() => { void load(); }, [load]);
  const toggle = async () => {
    if (!status || busy) return;
    setBusy(true); setError(null);
    try {
      const result = await novaApi.setCodexHooks(!status.installed);
      if (!result.ok || !result.status) throw new Error(result.error || "Could not update Codex notify settings.");
      setStatus(result.status);
    } catch (e) { setError(e instanceof Error ? e.message : "Could not update Codex notify settings."); }
    finally { setBusy(false); }
  };
  return <section className="agent-rail-panel agent-panel-enter">
    <header className="agent-rail-panel-head">
      <div><h3>Codex CLI notifications</h3><p className="agent-rail-panel-desc">Mirror completed Codex turns in NOVA.</p></div>
      <button className="nova-icon-btn" type="button" title="Refresh" aria-label="Refresh Codex hook status" onClick={() => void load()} disabled={loading || busy}><RefreshCw size={14} className={loading ? "spinning" : undefined} /></button>
    </header>
    {error && <StatusBanner tone="error" message={error} onDismiss={() => setError(null)} />}
    {loading ? <div className="agent-empty-state">Checking Codex notify settings…</div> : status && <div className="agent-settings-stack">
      <div className="agent-rail-settings-rows">
        <SettingRow
          title={status.installed ? "NOVA completion notifications are on" : "NOVA completion notifications are off"}
          description={<>Codex <code>notify</code> sends completed-turn events. Approval prompts stay under Codex control.</>}
          disabled={busy || (!status.installed && (!status.hookBinaryExists || !status.canInstall))}
        >
          <NovaSwitch
            checked={status.installed}
            disabled={busy || (!status.installed && (!status.hookBinaryExists || !status.canInstall))}
            ariaLabel="NOVA completion notifications"
            onChange={() => void toggle()}
          />
        </SettingRow>
      </div>
      <div className="agent-meta-list"><div><span>Config</span><code>{status.configPath}</code></div><div><span>Hook binary</span><code>{status.hookBinaryExists ? status.hookBinaryPath : "Not built yet"}</code></div></div>
      <div className="agent-meta-list"><div><span>Codex App</span><code>{status.desktopAppDetected ? "Detected (read-only)" : "Not detected"}</code></div>{status.desktopConfigPaths.map(path => <div key={path}><span>App config</span><code>{path}</code></div>)}</div>
      {status.installed && <div className="agent-inline-success"><Check size={13} /> Existing Codex settings were backed up before NOVA updated config.toml.</div>}
      {!status.canInstall && !status.installed && <div className="agent-inline-hint">A custom <code>notify</code> command is configured. NOVA left it unchanged.</div>}
      {!status.hookBinaryExists && !status.installed && <div className="agent-inline-hint">Build NOVA’s hook binary before installing notifications.</div>}
    </div>}
  </section>;
};
