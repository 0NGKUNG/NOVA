import React from "react";
import { createPortal } from "react-dom";
import {
  Check,
  ChevronLeft,
  ChevronRight,
  Clipboard,
  Copy,
  ExternalLink,
  FolderOpen,
  Image as ImageIcon,
  Link2,
  Pin,
  Send,
  Trash2,
  X,
} from "lucide-react";
import type { ShelfItem } from "../../types";
import { novaApi } from "../../lib/novaClient";
import { formatFileSize } from "../../lib/fileAttachments";
import { formatRelativeTime } from "../../lib/timeFormat";
import {
  analyzeClipboardPeek,
  classifyClipboardCard,
  classifyShelfFileVisual,
  type ShelfPreviewModalLayout,
} from "../../lib/shelfStore";
import { ShelfFileArtwork } from "./ShelfFileArtwork";

export interface ShelfPreviewModalProps {
  previewItem: ShelfItem | null;
  modalAnchor: ShelfPreviewModalLayout | null;
  copiedId: string | null;
  modalCardRef: React.RefObject<HTMLDivElement | null>;
  previewEntered: boolean;
  previewClosing: boolean;
  previewSwitching: boolean;
  bodyScrollRef: React.RefObject<HTMLDivElement | null>;
  sendBtnRef: React.RefObject<HTMLButtonElement | null>;
  sendMenuOpen: boolean;
  visibleCount: number;
  previewIndex: number;
  onToggleSendMenu: () => void;
  onStepPreview: (delta: -1 | 1) => void;
  onClose: () => void;
  onCopy: (item: ShelfItem) => void;
  onPin: (item: ShelfItem) => void;
  onDelete: (item: ShelfItem) => void;
}

export const ShelfPreviewModal: React.FC<ShelfPreviewModalProps> = ({
  previewItem,
  modalAnchor,
  copiedId,
  modalCardRef,
  previewEntered,
  previewClosing,
  previewSwitching,
  bodyScrollRef,
  sendBtnRef,
  sendMenuOpen,
  visibleCount,
  previewIndex,
  onToggleSendMenu,
  onStepPreview,
  onClose,
  onCopy,
  onPin,
  onDelete,
}) => {
  if (!previewItem || !modalAnchor) return null;
  const isFileItem = previewItem.section === "file";
  const fileVisual = isFileItem
    ? classifyShelfFileVisual(previewItem.title, previewItem.mimeType, previewItem.kind)
    : null;
  const peek =
    previewItem.kind === "text" && previewItem.textContent
      ? analyzeClipboardPeek(previewItem.textContent)
      : null;
  const clipMeta = !isFileItem ? classifyClipboardCard(previewItem, peek) : null;
  const age = formatRelativeTime(previewItem.createdAt, { style: "compact" }) || "now";
  const isCopied = copiedId === previewItem.id;
  const textBody = previewItem.textContent || previewItem.preview;
  const metaLabel =
    previewItem.sizeBytes > 0
      ? `${formatFileSize(previewItem.sizeBytes)} · ${age}`
      : age;
  const headerTitle =
    peek?.kind === "url"
      ? peek.host
      : previewItem.kind === "text" && !isFileItem
        ? "Text"
        : previewItem.title;

  return createPortal(
    <div
      ref={modalCardRef}
      className={`nova-shelf-preview-modal ${previewItem.kind === "image" ? "is-image" : ""} ${
        modalAnchor.extended ? "is-extended" : "is-flush"
      } ${previewEntered && !previewClosing ? "is-entered" : ""} ${
        previewClosing ? "is-closing" : ""
      }`}
      style={{
        left: `${modalAnchor.left}px`,
        top: `${modalAnchor.top}px`,
        width: `${modalAnchor.width}px`,
        height: `${modalAnchor.height}px`,
      }}
      data-nova-island-hover-region="true"
      role="dialog"
      aria-modal="true"
      aria-label={headerTitle || clipMeta?.label || "Shelf item preview"}
    >
      <div className="nova-shelf-preview-head">
        <div
          key={previewItem.id}
          className={`nova-shelf-preview-head-main ${
            previewSwitching ? "is-switching" : ""
          }`}
        >
          <span className="nova-shelf-preview-ico">
            {previewItem.kind === "image" ? (
              <ImageIcon size={12} />
            ) : peek?.kind === "url" ? (
              <Link2 size={12} />
            ) : isFileItem ? (
              <FolderOpen size={12} />
            ) : (
              <Clipboard size={12} />
            )}
          </span>
          <span className="nova-shelf-preview-title" title={previewItem.title}>
            {headerTitle}
          </span>
          <span className="nova-shelf-preview-meta">{metaLabel}</span>
        </div>

        <div className="nova-shelf-preview-head-actions">
          <button
            type="button"
            className={`nova-shelf-preview-icon-btn ${isCopied ? "is-copied" : ""}`}
            title={isCopied ? "Copied" : "Copy (Ctrl+C)"}
            aria-label={isCopied ? "Copied" : "Copy item"}
            onClick={() => onCopy(previewItem)}
          >
            {isCopied ? <Check size={12} /> : <Copy size={12} />}
          </button>
          <button
            ref={sendBtnRef}
            type="button"
            className={`nova-shelf-preview-icon-btn ${sendMenuOpen ? "is-open" : ""}`}
            title="Send to Agents or Chat"
            aria-label="Send to Agents or Chat"
            aria-haspopup="menu"
            aria-expanded={sendMenuOpen}
            onClick={onToggleSendMenu}
          >
            <Send size={11.5} />
          </button>
          {(peek?.kind === "url" || Boolean(previewItem.diskPath)) && (
            <button
              type="button"
              className="nova-shelf-preview-icon-btn"
              title={peek?.kind === "url" ? "Open link" : "Open file"}
              aria-label={peek?.kind === "url" ? "Open link" : "Open file"}
              onClick={() => {
                if (peek?.kind === "url") {
                  void novaApi.openExternalUrl(peek.url);
                } else {
                  void novaApi.shelfOpen(previewItem.id);
                }
              }}
            >
              <ExternalLink size={12} />
            </button>
          )}
          <button
            type="button"
            className={`nova-shelf-preview-icon-btn ${previewItem.pinned ? "is-pinned" : ""}`}
            title={previewItem.pinned ? "Unpin" : "Pin"}
            aria-label={previewItem.pinned ? "Unpin item" : "Pin item"}
            onClick={() => onPin(previewItem)}
          >
            <Pin size={11.5} fill={previewItem.pinned ? "currentColor" : "none"} />
          </button>
          <button
            type="button"
            className="nova-shelf-preview-icon-btn is-danger"
            title="Delete item"
            aria-label="Delete item"
            onClick={() => {
              const target = previewItem;
              onClose();
              onDelete(target);
            }}
          >
            <Trash2 size={11.5} />
          </button>
          <span className="nova-shelf-preview-head-divider" aria-hidden="true" />
          {visibleCount > 1 && (
            <>
              <span
                className="nova-shelf-preview-counter"
                aria-label={`Item ${previewIndex + 1} of ${visibleCount}`}
              >
                {previewIndex + 1} / {visibleCount}
              </span>
              <button
                type="button"
                className="nova-shelf-preview-icon-btn"
                title="Previous item (←)"
                aria-label="Previous item"
                onClick={() => onStepPreview(-1)}
              >
                <ChevronLeft size={12} />
              </button>
              <button
                type="button"
                className="nova-shelf-preview-icon-btn"
                title="Next item (→)"
                aria-label="Next item"
                onClick={() => onStepPreview(1)}
              >
                <ChevronRight size={12} />
              </button>
            </>
          )}
          <button
            type="button"
            className="nova-shelf-preview-icon-btn"
            title="Close (Esc)"
            aria-label="Close preview"
            onClick={onClose}
          >
            <X size={12} />
          </button>
        </div>
      </div>

      <div ref={bodyScrollRef} className="nova-shelf-preview-body">
        <div
          key={previewItem.id}
          className={`nova-shelf-preview-stage ${
            previewSwitching ? "is-switching" : ""
          }`}
        >
          {previewItem.kind === "image" && previewItem.dataUrl ? (
            <div className="nova-shelf-preview-image-stage">
              <img
                src={previewItem.dataUrl}
                alt={previewItem.title}
                draggable={false}
                onDragStart={(e) => e.preventDefault()}
              />
            </div>
          ) : peek?.kind === "url" ? (
            <button
              type="button"
              className="nova-shelf-preview-link-url"
              title="Open link in browser"
              onClick={() => void novaApi.openExternalUrl(peek.url)}
            >
              <span>{peek.url}</span>
              <ExternalLink size={12} />
            </button>
          ) : previewItem.textContent ? (
            <div className="nova-shelf-preview-text">{textBody}</div>
          ) : (
            <div className="nova-shelf-preview-file-stage">
              <ShelfFileArtwork
                tone={fileVisual?.tone || "doc"}
                badge={fileVisual?.badge || "FILE"}
                title={previewItem.title}
                mimeType={previewItem.mimeType}
              />
              <div className="nova-shelf-preview-file-info">
                <div className="nova-shelf-preview-file-name">{previewItem.title}</div>
                <div className="nova-shelf-preview-file-sub">
                  {previewItem.mimeType || fileVisual?.badge || "File"}
                  {previewItem.sizeBytes > 0 ? ` · ${formatFileSize(previewItem.sizeBytes)}` : ""}
                </div>
              </div>
            </div>
          )}
        </div>
      </div>
    </div>,
    document.body
  );
};
