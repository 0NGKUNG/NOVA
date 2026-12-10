import React from "react";
import { createPortal } from "react-dom";
import type { ShelfUnifiedFilter } from "../../lib/shelfStore";

export interface ShelfConfirmClearModalProps {
  open: boolean;
  anchor: { left: number; top: number; maxWidth: number } | null;
  unpinnedVisibleCount: number;
  filter: ShelfUnifiedFilter;
  cardRef: React.RefObject<HTMLDivElement | null>;
  onCancel: () => void;
  onConfirm: () => void;
}

export const ShelfConfirmClearModal: React.FC<ShelfConfirmClearModalProps> = ({
  open,
  anchor,
  unpinnedVisibleCount,
  filter,
  cardRef,
  onCancel,
  onConfirm,
}) => {
  if (!open || !anchor) return null;
  const singular = unpinnedVisibleCount === 1;
  const confirmNoun = (() => {
    switch (filter) {
      case "files":
        return singular ? "file" : "files";
      case "text":
        return singular ? "text item" : "text items";
      case "links":
        return singular ? "link" : "links";
      case "images":
        return singular ? "image" : "images";
      default:
        return singular ? "item" : "items";
    }
  })();

  return createPortal(
    <div
      ref={cardRef}
      className="nova-shelf-confirm-modal"
      style={{
        left: `${anchor.left}px`,
        top: `${anchor.top}px`,
        maxWidth: `${anchor.maxWidth}px`,
      }}
      data-nova-island-hover-region="true"
      role="alertdialog"
      aria-modal="true"
      aria-label={`Clear ${unpinnedVisibleCount} unpinned ${confirmNoun}?`}
    >
      <div className="nova-shelf-confirm-head">
        <div className="nova-shelf-confirm-copy">
          <div className="nova-shelf-confirm-title">
            {`Clear ${unpinnedVisibleCount} unpinned ${confirmNoun}?`}
          </div>
          <div className="nova-shelf-confirm-sub">Pinned items will be kept.</div>
        </div>
      </div>
      <div className="nova-shelf-confirm-actions">
        <button
          type="button"
          className="nova-shelf-confirm-btn"
          onClick={onCancel}
        >
          Cancel
        </button>
        <button
          type="button"
          className="nova-shelf-confirm-btn is-danger"
          onClick={onConfirm}
        >
          Delete
        </button>
      </div>
    </div>,
    document.body
  );
};
