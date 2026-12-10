import React from "react";
import { ExternalLink, FileCode2, Save, Trash2, X } from "lucide-react";
import { novaApi } from "../../lib/novaClient";

export interface InlineEditorState {
  title: string;
  subtitle: string;
  filePath: string;
  content: string;
  originalContent: string;
  editable: boolean;
  loading: boolean;
  saving: boolean;
  confirmDelete: boolean;
}

export interface AgyInlineEditorCardProps {
  editor: InlineEditorState | null;
  selectedWorkspace: string;
  onChangeContent: (content: string) => void;
  onRequestConfirmDelete: () => void;
  onSave: () => void;
  onDelete: () => void;
  onClose: () => void;
}

export const AgyInlineEditorCard: React.FC<AgyInlineEditorCardProps> = ({
  editor,
  selectedWorkspace,
  onChangeContent,
  onRequestConfirmDelete,
  onSave,
  onDelete,
  onClose,
}) => {
  if (!editor) return null;
  const isDirty = editor.content !== editor.originalContent;

  return (
    <div className="agy-md-editor-card">
      <div className="agy-md-editor-head">
        <div className="agy-md-editor-title">
          <FileCode2 size={14} />
          <div>
            <strong>{editor.title}</strong>
            <span className="agy-md-editor-path" title={editor.filePath}>
              {editor.subtitle} · <code>{editor.filePath}</code>
            </span>
          </div>
        </div>
        <div className="nova-btn-group">
          <button
            type="button"
            className="nova-btn nova-btn-ghost nova-btn-xs"
            title="Open file in IDE"
            onClick={() =>
              void novaApi.openInEditor(
                editor.filePath,
                1,
                undefined,
                selectedWorkspace || undefined
              )
            }
          >
            <ExternalLink size={11} />
            <span>IDE</span>
          </button>
          {editor.editable &&
            editor.originalContent !== "" &&
            (editor.confirmDelete ? (
              <button
                type="button"
                className="nova-btn nova-btn-deny nova-btn-xs"
                disabled={editor.saving}
                onClick={onDelete}
              >
                Confirm Delete
              </button>
            ) : (
              <button
                type="button"
                className="nova-btn nova-btn-ghost nova-btn-xs"
                disabled={editor.saving}
                onClick={onRequestConfirmDelete}
              >
                <Trash2 size={11} />
              </button>
            ))}
          {editor.editable && (
            <button
              type="button"
              className="nova-btn nova-btn-primary nova-btn-xs"
              disabled={editor.loading || editor.saving || (!isDirty && editor.originalContent !== "")}
              onClick={onSave}
            >
              <Save size={11} />
              <span>{editor.saving ? "Saving…" : "Save"}</span>
            </button>
          )}
          <button
            type="button"
            className="nova-btn nova-btn-ghost nova-btn-xs"
            aria-label="Close editor"
            onClick={onClose}
          >
            <X size={12} />
          </button>
        </div>
      </div>
      {editor.loading ? (
        <div className="settings-empty-note">Loading file…</div>
      ) : (
        <textarea
          className="nova-input agy-md-textarea"
          rows={10}
          readOnly={!editor.editable}
          value={editor.content}
          onChange={(e) => onChangeContent(e.target.value)}
        />
      )}
    </div>
  );
};
