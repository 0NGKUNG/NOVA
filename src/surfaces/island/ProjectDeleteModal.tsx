import React from "react";
import { createPortal } from "react-dom";
import { X } from "lucide-react";

export interface ProjectDeleteTarget {
  path: string;
  label: string;
  activeCount: number;
}

export interface DeleteModalBounds {
  left: number;
  top: number;
  width: number;
  height: number;
  borderRadius: string;
}

interface ProjectDeleteModalProps {
  target: ProjectDeleteTarget | null;
  bounds: DeleteModalBounds | null;
  deleting: boolean;
  onCancel: () => void;
  onConfirm: () => void;
}

export const ProjectDeleteModal: React.FC<ProjectDeleteModalProps> = ({
  target,
  bounds,
  deleting,
  onCancel,
  onConfirm,
}) => {
  if (!target) return null;

  return createPortal(
    <div
      className="ide-rewind-overlay"
      data-nova-island-hover-region="true"
      style={
        bounds
          ? {
              left: `${bounds.left}px`,
              top: `${bounds.top}px`,
              width: `${bounds.width}px`,
              height: `${bounds.height}px`,
              borderRadius: bounds.borderRadius,
            }
          : { inset: 0 }
      }
      onClick={() => {
        if (!deleting) onCancel();
      }}
    >
      <div
        className="ide-rewind-confirm-card"
        role="dialog"
        aria-modal="true"
        aria-label="Delete Project"
        onClick={(e) => e.stopPropagation()}
      >
        <div className="ide-rewind-confirm-head">
          <strong>Delete Project</strong>
          <button
            type="button"
            className="ide-rewind-close-btn"
            aria-label="Close Delete Project"
            disabled={deleting}
            onClick={onCancel}
          >
            <X size={14} />
          </button>
        </div>
        <div className="nova-project-delete-copy">
          <p>
            Are you sure you want to delete the project <strong>{target.label}</strong>?
          </p>
          <p>
            This will remove{" "}
            {target.activeCount > 0 && (
              <>
                <strong>
                  {target.activeCount} active conversation
                  {target.activeCount === 1 ? "" : "s"}
                </strong>{" "}
                and{" "}
              </>
            )}
            history from NOVA&apos;s memory.
          </p>
        </div>
        <div className="ide-rewind-actions">
          <button
            type="button"
            className="nova-modal-cancel-pill"
            disabled={deleting}
            onClick={onCancel}
          >
            Cancel
          </button>
          <button
            type="button"
            className="nova-modal-danger-btn"
            disabled={deleting}
            onClick={onConfirm}
          >
            {deleting ? "Deleting…" : "Delete"}
          </button>
        </div>
      </div>
    </div>,
    document.body
  );
};
