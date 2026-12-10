import React from "react";
import { FileCode2, File as FileIcon, FileText, X } from "lucide-react";
import { AttachedFileItem, formatFileSize } from "../../lib/fileAttachments";

export interface AttachedImageItem {
  id: string;
  dataUrl: string;
  name: string;
}

const CODE_CHIP_EXT_RE =
  /\.(ts|tsx|js|jsx|mjs|cjs|mts|cts|rs|py|go|java|kt|c|h|cc|cpp|hpp|cs|swift|rb|php|html?|css|scss|json|ya?ml|toml|sql|sh|ps1|xml|svg)$/i;

export const AttachmentStrip: React.FC<{
  images: AttachedImageItem[];
  files?: AttachedFileItem[];
  onRemove: (id: string) => void;
  onRemoveFile?: (id: string) => void;
}> = ({ images, files = [], onRemove, onRemoveFile }) => {
  if (images.length === 0 && files.length === 0) return null;
  return (
    <div className="cockpit-attachments">
      {images.map((img) => (
        <div key={img.id} className="cockpit-thumb-card" title={img.name}>
          <img src={img.dataUrl} alt={img.name} className="cockpit-thumb-img" />
          <span className="cockpit-thumb-name">{img.name}</span>
          <button
            type="button"
            className="cockpit-thumb-remove"
            onClick={() => onRemove(img.id)}
            title="Remove image"
          >
            <X size={11} />
          </button>
        </div>
      ))}
      {files.map((f) => {
        const isCode = CODE_CHIP_EXT_RE.test(f.name);
        return (
          <div
            key={f.id}
            className="cockpit-file-card"
            title={`${f.name} (${formatFileSize(f.size)})`}
          >
            {isCode ? (
              <FileCode2 size={13} className="cockpit-file-icon" />
            ) : f.kind === "text" ? (
              <FileText size={13} className="cockpit-file-icon" />
            ) : (
              <FileIcon size={13} className="cockpit-file-icon" />
            )}
            <span className="cockpit-thumb-name">{f.name}</span>
            <span className="cockpit-file-size">{formatFileSize(f.size)}</span>
            <button
              type="button"
              className="cockpit-thumb-remove"
              onClick={() => (onRemoveFile ?? onRemove)(f.id)}
              title="Remove file"
            >
              <X size={11} />
            </button>
          </div>
        );
      })}
    </div>
  );
};
