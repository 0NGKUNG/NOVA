import React from "react";
import { Check, Image as ImageIcon, Pin } from "lucide-react";
import type { ShelfItem } from "../../types";
import { formatFileSize } from "../../lib/fileAttachments";
import {
  analyzeClipboardPeek,
  classifyClipboardCard,
  classifyShelfFileVisual,
} from "../../lib/shelfStore";
import { ShelfFileArtwork } from "./ShelfFileArtwork";

export interface ShelfItemCardProps {
  item: ShelfItem;
  isSelected: boolean;
  isDragging: boolean;
  isCopied: boolean;
  onPointerDown: (e: React.PointerEvent<HTMLElement>, item: ShelfItem) => void;
  onCardClick: (e: React.MouseEvent, itemId: string) => void;
  onCardDoubleClick: (e: React.MouseEvent, itemId: string) => void;
}

export const ShelfItemCard: React.FC<ShelfItemCardProps> = ({
  item,
  isSelected,
  isDragging,
  isCopied,
  onPointerDown,
  onCardClick,
  onCardDoubleClick,
}) => {
  const isFileOrigin = item.section === "file";
  const isImage = item.kind === "image";
  const isFileCard = !isImage && (item.kind === "file" || isFileOrigin);
  const visual = isFileCard
    ? classifyShelfFileVisual(item.title, item.mimeType, item.kind)
    : null;
  const peek =
    !isFileCard && item.kind === "text" && item.textContent
      ? analyzeClipboardPeek(item.textContent)
      : null;
  const meta = classifyClipboardCard(item, peek);

  return (
    <article
      draggable={false}
      aria-selected={isSelected}
      className={`nova-shelf-clip-card is-tone-${meta.tone} ${
        isImage ? "is-image" : ""
      } ${isFileCard ? "is-file" : ""} ${
        isSelected ? "is-selected" : ""
      } ${isDragging ? "is-dragging" : ""} ${
        item.pinned ? "is-pinned" : ""
      }`}
      onPointerDown={(e) => onPointerDown(e, item)}
      onClick={(e) => onCardClick(e, item.id)}
      onDoubleClick={(e) => onCardDoubleClick(e, item.id)}
    >
      <div className="nova-shelf-card-body">
        {isImage ? (
          <div className="nova-shelf-card-img-wrap">
            {item.dataUrl ? (
              <img
                src={item.dataUrl}
                alt={item.title}
                draggable={false}
                onDragStart={(e) => e.preventDefault()}
              />
            ) : (
              <ImageIcon size={20} className="nova-shelf-card-img-fallback" />
            )}
          </div>
        ) : isFileCard && visual ? (
          <>
            <div className="nova-shelf-card-file-stage">
              <ShelfFileArtwork
                tone={visual.tone}
                badge={visual.badge}
                title={item.title}
                mimeType={item.mimeType}
              />
            </div>
            <div className="nova-shelf-tile-caption">
              <div className="nova-shelf-tile-name" title={item.title}>
                {item.title}
              </div>
              <div className="nova-shelf-tile-meta">
                {item.sizeBytes > 0 ? formatFileSize(item.sizeBytes) : visual.badge}
              </div>
            </div>
          </>
        ) : peek?.kind === "url" ? (
          <div className="nova-shelf-card-link-wrap">
            <div className="nova-shelf-card-link-host">{peek.host}</div>
            <div className="nova-shelf-card-link-url">{peek.url}</div>
          </div>
        ) : (
          <div className="nova-shelf-card-text">
            {item.textContent || item.preview}
          </div>
        )}
      </div>

      <div className="nova-shelf-card-dim" aria-hidden="true" />
      <div className="nova-shelf-card-overlay">
        <div className="nova-shelf-card-overlay-top">
          {isSelected ? (
            <span className="nova-shelf-card-ov-check is-checked" aria-hidden="true">
              <Check size={9} strokeWidth={2.8} />
            </span>
          ) : (
            <span aria-hidden="true" />
          )}

          {item.pinned && (
            <span
              className="nova-shelf-card-pin-badge"
              title="Pinned"
              aria-hidden="true"
            >
              <Pin size={10} fill="currentColor" />
            </span>
          )}
        </div>
      </div>

      {isCopied && (
        <div className="nova-shelf-copied-overlay">
          <Check size={12} />
          <span>Copied</span>
        </div>
      )}
    </article>
  );
};
