import React from "react";
import { createPortal } from "react-dom";
import { FileCode2, Terminal } from "lucide-react";
import { SlashCommandItem } from "../../types";
import { notifyIslandPopoverSelect } from "../../lib/islandHover";
import type { PopoverPosition } from "../IslandPopover";

export type ComposerTrigger =
  | { kind: "slash"; query: string; start: number; end: number }
  | { kind: "file"; query: string; start: number; end: number };

export interface AutocompleteSlashCommand extends SlashCommandItem {
  isNovaClient?: boolean;
}

interface ComposerAutocompleteMenuProps {
  menuRef: React.RefObject<HTMLDivElement | null>;
  inputRowWidth: number;
  position: PopoverPosition | null;
  activeTrigger: ComposerTrigger | null;
  filteredSlashCommands: AutocompleteSlashCommand[];
  fileLoading: boolean;
  fileMatches: string[];
  autocompleteIndex: number;
  onHoverIndex: (index: number) => void;
  onSelectValue: (replacement: string) => void;
}

export const ComposerAutocompleteMenu: React.FC<ComposerAutocompleteMenuProps> = ({
  menuRef,
  inputRowWidth,
  position,
  activeTrigger,
  filteredSlashCommands,
  fileLoading,
  fileMatches,
  autocompleteIndex,
  onHoverIndex,
  onSelectValue,
}) =>
  createPortal(
    <div
      ref={menuRef}
      className="composer-autocomplete-menu is-portaled"
      data-nova-island-hover-region={position ? "true" : undefined}
      style={{
        top: `${position?.top ?? -10000}px`,
        left: `${position?.left ?? 8}px`,
        width: `${Math.max(280, Math.min(440, inputRowWidth))}px`,
        maxHeight: position ? `${position.maxHeight}px` : undefined,
        visibility: position ? "visible" : "hidden",
      }}
      role="listbox"
      aria-label={
        activeTrigger?.kind === "slash" ? "Slash commands and skills" : "Workspace files"
      }
    >
      <div className="nova-popover-heading">
        {activeTrigger?.kind === "slash"
          ? `Commands & Skills (${filteredSlashCommands.length})`
          : "Mention Workspace File"}
      </div>
      {activeTrigger?.kind === "slash" &&
        filteredSlashCommands.map((cmd, idx) => (
          <button
            key={cmd.name}
            type="button"
            role="option"
            aria-selected={idx === autocompleteIndex}
            className={`composer-ac-item ${idx === autocompleteIndex ? "is-active" : ""}`}
            onMouseEnter={() => onHoverIndex(idx)}
            onMouseDown={(e) => e.preventDefault()}
            onClick={(e) => {
              notifyIslandPopoverSelect(e);
              onSelectValue(`/${cmd.name} `);
            }}
          >
            <Terminal size={12} className="composer-ac-icon" />
            <span className="composer-ac-copy">
              <span className="composer-ac-title-row">
                <span className="composer-ac-name">/{cmd.name}</span>
                {cmd.isNovaClient && <span className="composer-ac-badge">NOVA</span>}
              </span>
              {cmd.description && <small className="composer-ac-desc">{cmd.description}</small>}
            </span>
          </button>
        ))}

      {activeTrigger?.kind === "file" && fileLoading && fileMatches.length === 0 && (
        <div className="composer-ac-empty">Searching workspace files…</div>
      )}

      {activeTrigger?.kind === "file" &&
        fileMatches.map((filePath, idx) => (
          <button
            key={filePath}
            type="button"
            role="option"
            aria-selected={idx === autocompleteIndex}
            className={`composer-ac-item ${idx === autocompleteIndex ? "is-active" : ""}`}
            onMouseEnter={() => onHoverIndex(idx)}
            onMouseDown={(e) => e.preventDefault()}
            onClick={(e) => {
              notifyIslandPopoverSelect(e);
              onSelectValue(`@${filePath} `);
            }}
          >
            <FileCode2 size={12} className="composer-ac-icon" />
            <span className="composer-ac-copy">
              <span className="composer-ac-name">{filePath}</span>
            </span>
          </button>
        ))}
    </div>,
    document.body
  );
