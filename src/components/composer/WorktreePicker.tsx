import React, { useRef, useState } from "react";
import { createPortal } from "react-dom";
import { Check, ChevronDown, Folder, GitBranch, GitFork } from "lucide-react";
import { notifyIslandPopoverSelect } from "../../lib/islandHover";
import { useIslandPopover } from "../IslandPopover";

export const WorktreePicker: React.FC<{
  workspaceName: string;
  currentBranch?: string | null;
  enabled: boolean;
  branch: string;
  onToggle: (enabled: boolean) => void;
  onBranchChange: (branch: string) => void;
  onOpen?: () => void;
  onDone?: () => void;
}> = ({
  workspaceName,
  currentBranch,
  enabled,
  branch,
  onToggle,
  onBranchChange,
  onOpen,
  onDone,
}) => {
  const [open, setOpen] = useState(false);
  const pickerRef = useRef<HTMLDivElement | null>(null);
  const menuRef = useRef<HTMLDivElement | null>(null);
  const branchInputRef = useRef<HTMLInputElement | null>(null);

  const position = useIslandPopover({
    open,
    onClose: () => setOpen(false),
    containerRef: pickerRef,
    menuRef,
    triggerSelector: ".composer-wt-toggle",
    measureWidth: () => menuRef.current?.offsetWidth || 246,
    measureHeight: () => menuRef.current?.scrollHeight || (enabled ? 186 : 126),
    minHeight: 96,
    gap: 7,
    margin: 8,
    preferMoreSpace: true,
    deps: [enabled, currentBranch, workspaceName],
  });

  const baseLabel = currentBranch?.trim() || "Current checkout";
  const triggerLabel = enabled
    ? branch.trim() || "New Worktree"
    : currentBranch?.trim() || "Local";

  return (
    <div className="composer-wt-picker" ref={pickerRef}>
      <button
        type="button"
        className={`composer-wt-toggle ${open ? "is-open" : ""} ${enabled ? "is-active" : ""}`}
        aria-haspopup="dialog"
        aria-expanded={open}
        aria-pressed={enabled}
        title={
          enabled
            ? `Isolated worktree active${branch.trim() ? ` (${branch.trim()})` : " (auto branch)"}`
            : `Checkout branch: ${baseLabel}`
        }
        onClick={() =>
          setOpen((wasOpen) => {
            if (!wasOpen) onOpen?.();
            return !wasOpen;
          })
        }
      >
        {enabled ? <GitFork size={12} /> : <GitBranch size={12} />}
        <span className="composer-wt-trigger-label">{triggerLabel}</span>
        <ChevronDown size={10} className={open ? "is-open" : ""} />
      </button>
      {open &&
        createPortal(
          <div
            ref={menuRef}
            className="perm-menu composer-wt-menu is-portaled"
            data-nova-island-hover-region={position ? "true" : undefined}
            style={{
              top: `${position?.top ?? -10000}px`,
              left: `${position?.left ?? 8}px`,
              maxHeight: position ? `${position.maxHeight}px` : undefined,
              visibility: position ? "visible" : "hidden",
            }}
            role="dialog"
            aria-label="Workspace checkout"
          >
            <div className="composer-wt-repo-header" role="presentation">
              <Folder size={13} />
              <span title={workspaceName}>{workspaceName}</span>
            </div>
            <button
              type="button"
              className={`composer-wt-option ${!enabled ? "is-selected" : ""}`}
              onClick={(event) => {
                notifyIslandPopoverSelect(event);
                onToggle(false);
                setOpen(false);
              }}
            >
              <GitBranch size={13} className="composer-wt-opt-icon" />
              <span className="composer-wt-opt-copy">
                <span className="composer-wt-opt-title">{baseLabel}</span>
              </span>
              <span className="composer-wt-opt-check">{!enabled ? <Check size={13} /> : null}</span>
            </button>
            <div className="composer-wt-divider" role="separator" />
            <button
              type="button"
              className={`composer-wt-option is-multiline ${enabled ? "is-selected" : ""}`}
              onClick={() => {
                onToggle(true);
                window.requestAnimationFrame(() => branchInputRef.current?.focus());
              }}
            >
              <GitFork size={13} className="composer-wt-opt-icon" />
              <span className="composer-wt-opt-copy">
                <span className="composer-wt-opt-title">Work in a New Worktree</span>
                <small className="composer-wt-opt-sub">Keeps your checkout untouched</small>
              </span>
              <span className="composer-wt-opt-check">{enabled ? <Check size={13} /> : null}</span>
            </button>
            {enabled && (
              <>
                <div className="composer-wt-divider" role="separator" />
                <div className="composer-wt-branch-field">
                  <input
                    id="nova-wt-branch-input"
                    ref={branchInputRef}
                    type="text"
                    className="nova-input composer-wt-branch-input"
                    placeholder="Optional branch name (auto)"
                    aria-label="Worktree branch name"
                    value={branch}
                    onChange={(e) => onBranchChange(e.target.value)}
                    onKeyDown={(e) => {
                      if (e.key === "Enter" || e.key === "Escape") {
                        e.preventDefault();
                        setOpen(false);
                        onDone?.();
                      }
                    }}
                  />
                </div>
              </>
            )}
          </div>,
          document.body
        )}
    </div>
  );
};
