import { useRef, useState } from "react";
import { createPortal } from "react-dom";
import { Check, ChevronDown } from "lucide-react";
import { notifyIslandPopoverSelect } from "../../lib/islandHover";
import { useIslandPopover } from "../IslandPopover";

export interface PermissionChoice<T extends string> {
  id: T;
  label: string;
  hint: string;
}

export const PermissionPresetPicker = <T extends string>({
  value,
  options,
  ariaLabel,
  className = "",
  onOpen,
  onSelect,
}: {
  value: T;
  options: PermissionChoice<T>[];
  ariaLabel: string;
  className?: string;
  onOpen?: () => void;
  onSelect: (value: T) => void;
}) => {
  const [open, setOpen] = useState(false);
  const pickerRef = useRef<HTMLDivElement | null>(null);
  const menuRef = useRef<HTMLDivElement | null>(null);
  const currentOption = options.find((o) => o.id === value) ?? options[0];

  const position = useIslandPopover({
    open,
    onClose: () => setOpen(false),
    containerRef: pickerRef,
    menuRef,
    measureWidth: () => menuRef.current?.offsetWidth || 310,
    measureHeight: () =>
      Math.min(340, menuRef.current?.scrollHeight ?? options.length * 54 + 14),
    minHeight: 90,
    gap: 7,
    margin: 8,
    preferMoreSpace: true,
    deps: [options.length],
  });

  if (!currentOption) return null;

  return (
    <div className={`perm-pill ${className}`} ref={pickerRef}>
      <button
        type="button"
        className={`perm-trigger ${open ? "is-open" : ""}`}
        aria-haspopup="listbox"
        aria-expanded={open}
        title={currentOption.hint}
        onClick={() =>
          setOpen((wasOpen) => {
            if (!wasOpen) onOpen?.();
            return !wasOpen;
          })
        }
      >
        <span>{currentOption.label}</span>
        <ChevronDown size={11} />
      </button>
      {open &&
        createPortal(
          <div
            ref={menuRef}
            className="perm-menu is-portaled"
            data-nova-island-hover-region={position ? "true" : undefined}
            style={{
              top: `${position?.top ?? -10000}px`,
              left: `${position?.left ?? 8}px`,
              maxHeight: position ? `${position.maxHeight}px` : undefined,
              visibility: position ? "visible" : "hidden",
            }}
            role="listbox"
            aria-label={ariaLabel}
          >
            {options.map((option) => (
              <button
                key={option.id}
                type="button"
                role="option"
                aria-selected={value === option.id}
                className={`perm-menu-option ${value === option.id ? "is-selected" : ""}`}
                title={option.hint}
                onClick={(event) => {
                  notifyIslandPopoverSelect(event);
                  onSelect(option.id);
                  setOpen(false);
                }}
              >
                <span className="perm-option-copy">
                  <span>{option.label}</span>
                  <small>{option.hint}</small>
                </span>
                <span className="perm-option-check">
                  {value === option.id ? <Check size={12} /> : null}
                </span>
              </button>
            ))}
          </div>,
          document.body
        )}
    </div>
  );
};
