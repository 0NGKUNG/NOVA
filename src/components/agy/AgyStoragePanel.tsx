import React from "react";
import { FileCode2, HardDrive, Mic, Radio, RefreshCw, Trash2, Wrench } from "lucide-react";
import type { AgyAdminOverview } from "../../types";
import { NovaSelect } from "../NovaSelect";

export const CLEAN_PRESETS = [
  { value: "30d:10", label: "Older than 30 days (keep 10 newest)", olderThan: "30d", keepRecent: 10 },
  { value: "14d:10", label: "Older than 14 days (keep 10 newest)", olderThan: "14d", keepRecent: 10 },
  { value: "7d:5", label: "Older than 7 days (keep 5 newest)", olderThan: "7d", keepRecent: 5 },
];

export interface AgyStoragePanelProps {
  loading: boolean;
  overview: AgyAdminOverview | null;
  convBusy: boolean;
  cleanOpen: boolean;
  cleanPresetKey: string;
  cleanPreviewOutput: string | null;
  confirmDeleteBackups: boolean;
  rcInstanceInput: string;
  rcBusy: boolean;
  opsBusy: string | null;
  micAddrInput: string;
  changelogText: string | null;
  inlineEditor: React.ReactNode;
  onRefresh: () => void;
  onConversationsAction: (
    action: "compact" | "clean" | "delete_backups",
    dryRun: boolean
  ) => void;
  onToggleCleanOpen: () => void;
  onCleanPresetKeyChange: (val: string) => void;
  onConfirmDeleteBackups: () => void;
  onRcInstanceInputChange: (v: string) => void;
  onRemoteControlAction: (action: "start" | "stop") => void;
  onMicAddrInputChange: (v: string) => void;
  onAgyOps: (op: "install" | "changelog" | "mic_serve_start" | "mic_serve_stop") => void;
  onOpenInlineEditor: (opts: {
    title: string;
    subtitle: string;
    filePath: string;
    editable: boolean;
    templateContent?: string;
  }) => void;
}

export const AgyStoragePanel: React.FC<AgyStoragePanelProps> = ({
  loading,
  overview,
  convBusy,
  cleanOpen,
  cleanPresetKey,
  cleanPreviewOutput,
  confirmDeleteBackups,
  rcInstanceInput,
  rcBusy,
  opsBusy,
  micAddrInput,
  changelogText,
  inlineEditor,
  onRefresh,
  onConversationsAction,
  onToggleCleanOpen,
  onCleanPresetKeyChange,
  onConfirmDeleteBackups,
  onRcInstanceInputChange,
  onRemoteControlAction,
  onMicAddrInputChange,
  onAgyOps,
  onOpenInlineEditor,
}) => {
  const conv = overview?.conversations;
  const rc = overview?.remoteControl;

  return (
    <section className="agent-rail-panel agent-panel-enter" role="tabpanel">
      <div className="agent-rail-panel-head">
        <div>
          <h3>Storage &amp; Remote</h3>
          <p className="agent-rail-panel-desc">Conversation cleanup and Remote Control daemon.</p>
        </div>
        <button
          type="button"
          className="nova-btn nova-btn-ghost nova-btn-xs"
          disabled={loading}
          title="Refresh storage and daemon status"
          onClick={onRefresh}
        >
          <RefreshCw size={12} className={loading ? "spinning" : undefined} />
          <span>Refresh</span>
        </button>
      </div>

      <div className="agy-section-card">
        <div className="agy-section-card-head">
          <div>
            <h4>Conversations Storage</h4>
            <p className="agent-rail-panel-desc">
              {conv
                ? `${conv.count} saved conversation${conv.count === 1 ? "" : "s"}${conv.totalSize ? ` · ${conv.totalSize}` : ""}`
                : "Manage saved Antigravity CLI conversation logs"}
            </p>
          </div>
          <div className="nova-btn-group">
            <button
              type="button"
              className="nova-btn nova-btn-ghost nova-btn-xs"
              disabled={convBusy || !overview?.cliAvailable}
              title="Shrink idle conversations while keeping originals as backups"
              onClick={() => onConversationsAction("compact", false)}
            >
              <HardDrive size={12} />
              <span>{convBusy ? "Working…" : "Compact idle"}</span>
            </button>
            <button
              type="button"
              className={`nova-btn nova-btn-xs ${cleanOpen ? "nova-btn-primary" : "nova-btn-ghost"}`}
              disabled={convBusy || !overview?.cliAvailable}
              onClick={onToggleCleanOpen}
            >
              <Trash2 size={12} />
              <span>Clean old…</span>
            </button>
            {confirmDeleteBackups ? (
              <button
                type="button"
                className="nova-btn nova-btn-deny nova-btn-xs"
                disabled={convBusy}
                onClick={() => onConversationsAction("delete_backups", false)}
              >
                Confirm delete backups
              </button>
            ) : (
              <button
                type="button"
                className="nova-btn nova-btn-ghost nova-btn-xs"
                disabled={convBusy || !overview?.cliAvailable}
                title="Delete pre-compact backup files"
                onClick={onConfirmDeleteBackups}
              >
                <span>Drop backups</span>
              </button>
            )}
          </div>
        </div>

        {cleanOpen && (
          <div className="agy-install-drawer">
            <div className="agy-install-row">
              <NovaSelect
                ariaLabel="Clean retention policy"
                value={cleanPresetKey}
                options={CLEAN_PRESETS.map((p) => ({ value: p.value, label: p.label }))}
                onChange={onCleanPresetKeyChange}
              />
              <button
                type="button"
                className="nova-btn nova-btn-ghost nova-btn-xs"
                disabled={convBusy}
                onClick={() => onConversationsAction("clean", true)}
              >
                Preview (dry run)
              </button>
              {cleanPreviewOutput !== null && (
                <button
                  type="button"
                  className="nova-btn nova-btn-deny nova-btn-xs"
                  disabled={convBusy}
                  onClick={() => onConversationsAction("clean", false)}
                >
                  Confirm Clean
                </button>
              )}
            </div>
            {cleanPreviewOutput !== null && (
              <pre className="nova-diff-pre">{cleanPreviewOutput}</pre>
            )}
          </div>
        )}

        {conv && conv.items.length > 0 && (
          <div className="agy-conv-list">
            {conv.items.slice(0, 5).map((item) => (
              <div key={item.id} className="agy-conv-row">
                <span className="agy-conv-title" title={item.id}>
                  {item.title || "(untitled)"}
                </span>
                <span className="agy-conv-meta">
                  <code>{item.size}</code> · {item.modified}
                </span>
              </div>
            ))}
          </div>
        )}
      </div>

      <div className="agy-section-card">
        <div className="agy-section-card-head">
          <div>
            <h4>Remote Control Daemon</h4>
            <p className="agent-rail-panel-desc">
              <span
                className={`agent-rail-mini-dot ${rc?.running ? "is-ok" : "is-muted"}`}
                aria-hidden="true"
              />{" "}
              <strong>{rc?.statusText || "Unknown"}</strong>
              {rc?.instanceName ? ` · Instance: ${rc.instanceName}` : ""}
            </p>
          </div>
          <div className="nova-btn-group">
            {!rc?.running && (
              <input
                type="text"
                className="nova-input agy-rc-name-input"
                placeholder="Machine name (optional)"
                value={rcInstanceInput}
                onChange={(e) => onRcInstanceInputChange(e.target.value)}
              />
            )}
            <button
              type="button"
              className={`nova-btn nova-btn-xs ${rc?.running ? "nova-btn-deny" : "nova-btn-primary"}`}
              disabled={rcBusy || !overview?.cliAvailable}
              onClick={() => onRemoteControlAction(rc?.running ? "stop" : "start")}
            >
              <Radio size={12} />
              <span>
                {rcBusy ? "Working…" : rc?.running ? "Stop daemon" : "Start daemon"}
              </span>
            </button>
          </div>
        </div>
      </div>

      <div className="agy-section-card">
        <div className="agy-section-card-head">
          <div>
            <h4>Sidecars ({overview?.sidecars?.length ?? 0})</h4>
            <p className="agent-rail-panel-desc">
              Plugin sidecar panes registered in shared <code>config.json</code>
            </p>
          </div>
          {overview?.permissions.sharedConfigPath && (
            <button
              type="button"
              className="nova-btn nova-btn-ghost nova-btn-xs"
              onClick={() =>
                onOpenInlineEditor({
                  title: "Shared config.json",
                  subtitle: overview.permissions.sharedConfigPath!,
                  filePath: overview.permissions.sharedConfigPath!,
                  editable: true,
                  templateContent: "{\n}\n",
                })
              }
            >
              <FileCode2 size={11} />
              <span>Edit config.json</span>
            </button>
          )}
        </div>
        {(overview?.sidecars?.length ?? 0) === 0 ? (
          <div className="settings-empty-note">No sidecars registered in config.json.</div>
        ) : (
          <div className="agy-conv-list">
            {overview!.sidecars!.map((sc) => (
              <div key={sc.id} className="agy-conv-row">
                <span className="agy-conv-title">
                  <code>{sc.id}</code>
                </span>
                <span className="agy-conv-meta">
                  {sc.projectId ? <code>{sc.projectId.slice(0, 8)}</code> : "unassigned"}
                </span>
              </div>
            ))}
          </div>
        )}
      </div>

      <div className="agy-section-card">
        <div className="agy-section-card-head">
          <div>
            <h4>CLI Maintenance &amp; Extras</h4>
            <p className="agent-rail-panel-desc">
              Remote mic streaming (<code>agy mic-serve</code>), PATH repair, and CLI changelog
            </p>
          </div>
          <div className="nova-btn-group">
            <button
              type="button"
              className="nova-btn nova-btn-ghost nova-btn-xs"
              disabled={opsBusy !== null || !overview?.cliAvailable}
              onClick={() => onAgyOps("install")}
            >
              <Wrench size={11} />
              <span>{opsBusy === "install" ? "Installing…" : "Repair PATH (install)"}</span>
            </button>
            <button
              type="button"
              className="nova-btn nova-btn-ghost nova-btn-xs"
              disabled={opsBusy !== null || !overview?.cliAvailable}
              onClick={() => onAgyOps("changelog")}
            >
              <span>{opsBusy === "changelog" ? "Loading…" : "View Changelog"}</span>
            </button>
          </div>
        </div>

        <div className="agy-conv-row">
          <div style={{ minWidth: 0, flex: "1 1 auto" }}>
            <span
              className={`agent-rail-mini-dot ${overview?.micServe?.running ? "is-ok" : "is-muted"}`}
              aria-hidden="true"
            />{" "}
            <strong style={{ fontSize: 12.5, color: "#f4f3f0" }}>
              Mic Serve ({overview?.micServe?.running ? "Running" : "Stopped"})
            </strong>
            <span className="muted-note" style={{ fontSize: 11.5, marginLeft: 8 }}>
              Loopback audio bridge
            </span>
          </div>
          <div className="nova-btn-group">
            {!overview?.micServe?.running && (
              <input
                type="text"
                className="nova-input agy-rc-name-input"
                value={micAddrInput}
                onChange={(e) => onMicAddrInputChange(e.target.value)}
                placeholder="127.0.0.1:4713"
              />
            )}
            <button
              type="button"
              className={`nova-btn nova-btn-xs ${overview?.micServe?.running ? "nova-btn-deny" : "nova-btn-ghost"}`}
              disabled={opsBusy !== null || !overview?.cliAvailable}
              onClick={() =>
                onAgyOps(
                  overview?.micServe?.running ? "mic_serve_stop" : "mic_serve_start"
                )
              }
            >
              <Mic size={11} />
              <span>{overview?.micServe?.running ? "Stop Mic Serve" : "Start Mic Serve"}</span>
            </button>
          </div>
        </div>

        {changelogText !== null && (
          <pre className="nova-diff-pre agy-changelog-pre">{changelogText}</pre>
        )}
      </div>

      {inlineEditor}
    </section>
  );
};
