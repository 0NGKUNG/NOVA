import React from "react";
import { createPortal } from "react-dom";
import { X } from "lucide-react";
import type { DevRuntimeOverview } from "../../types";
import { formatFileSize } from "../../lib/fileAttachments";
import { formatHardwareCompact } from "../../lib/devStore";

export interface DevHardwarePopoverProps {
  open: boolean;
  pos: { top: number; left: number; maxHeight: number } | null;
  wrapRef: React.RefObject<HTMLDivElement | null>;
  menuRef: React.RefObject<HTMLDivElement | null>;
  runtime: DevRuntimeOverview | null;
  runtimeLoading: boolean;
  onToggle: () => void;
  onRefreshRuntime: () => void;
  onKillPid: (pid: number) => void;
}

export const DevHardwarePopover: React.FC<DevHardwarePopoverProps> = ({
  open,
  pos,
  wrapRef,
  menuRef,
  runtime,
  runtimeLoading,
  onToggle,
  onRefreshRuntime,
  onKillPid,
}) => {
  return (
    <div ref={wrapRef} className="nova-dev-hw-wrap">
      <button
        type="button"
        className={`nova-dev-hw-pill ${open ? "is-open" : ""}`}
        title="System & top processes"
        onClick={(e) => {
          e.stopPropagation();
          if (!runtime && !runtimeLoading) onRefreshRuntime();
          onToggle();
        }}
      >
        <span>{formatHardwareCompact(runtime?.hardware)}</span>
      </button>
      {open &&
        pos &&
        createPortal(
          <div
            ref={menuRef}
            className="nova-dev-hw-popover is-portaled"
            role="dialog"
            aria-label="System processes"
            data-nova-island-hover-region="true"
            style={{
              top: `${pos.top}px`,
              left: `${pos.left}px`,
              width: "310px",
              maxHeight: `${pos.maxHeight}px`,
            }}
            onClick={(e) => e.stopPropagation()}
          >
            <div className="nova-dev-hw-head">
              <span>Top Processes</span>
              <span className="nova-dev-hw-sub">
                {formatHardwareCompact(runtime?.hardware)}
              </span>
            </div>
            <div className="nova-dev-hw-list">
              {(runtime?.hardware.topProcesses ?? []).map((p) => (
                <div key={p.pid} className="nova-dev-hw-row">
                  <span className="nova-dev-hw-name" title={`${p.name} (${p.pid})`}>
                    {p.name}
                  </span>
                  <span className="nova-dev-hw-stat">
                    {Math.round(p.cpuPercent)}% · {formatFileSize(p.memoryBytes)}
                  </span>
                  {p.killable && (
                    <button
                      type="button"
                      className="nova-dev-mini-btn is-danger"
                      title={`Kill PID ${p.pid}`}
                      onClick={() => onKillPid(p.pid)}
                    >
                      <X size={11} />
                    </button>
                  )}
                </div>
              ))}
            </div>
          </div>,
          document.body
        )}
    </div>
  );
};
