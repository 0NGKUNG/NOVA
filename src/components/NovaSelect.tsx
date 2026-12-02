import React, {
  useCallback,
  useEffect,
  useId,
  useLayoutEffect,
  useMemo,
  useRef,
  useState,
} from "react";
import { createPortal } from "react-dom";
import { Check, ChevronDown } from "lucide-react";
import { notifyIslandPopoverSelect } from "../lib/islandHover";
import { useCloseWhenIslandFolds, useUpdateIslandPopoverHitRegion } from "./IslandPopover";

export interface NovaSelectOption {
  value: string;
  label: string;
  hint?: string;
  disabled?: boolean;
}

export interface NovaSelectProps {
  value: string;
  options: ReadonlyArray<NovaSelectOption>;
  onChange: (value: string) => void;
  ariaLabel?: string;
  placeholder?: string;
  disabled?: boolean;
  className?: string;
  menuClassName?: string;
  compact?: boolean;
  insideIslandPopover?: boolean;
  leadingIcon?: React.ReactNode;
}

interface MenuCoords {
  top: number;
  left: number;
  minWidth: number;
  maxWidth: number;
  maxHeight: number;
  dropDown: boolean;
}

function findNextEnabledIndex(
  options: ReadonlyArray<NovaSelectOption>,
  startIndex: number,
  delta: 1 | -1
): number {
  if (options.length === 0) return -1;
  for (let step = 0; step < options.length; step++) {
    const idx = (startIndex + delta * step + options.length) % options.length;
    if (!options[idx].disabled) return idx;
  }
  return -1;
}

/**
 * Custom monochrome Obsidian dropdown replacing browser-native select controls
 * across both Hub Settings and Dynamic Island composer popovers.
 */
export const NovaSelect: React.FC<NovaSelectProps> = ({
  value,
  options,
  onChange,
  ariaLabel,
  placeholder = "Select…",
  disabled = false,
  className = "",
  menuClassName = "",
  compact = false,
  insideIslandPopover = false,
  leadingIcon,
}) => {
  const [open, setOpen] = useState(false);
  const [coords, setCoords] = useState<MenuCoords | null>(null);
  const [activeIndex, setActiveIndex] = useState(-1);

  const listboxId = useId();
  const triggerRef = useRef<HTMLButtonElement | null>(null);
  const menuRef = useRef<HTMLDivElement | null>(null);
  const optionRefs = useRef<Array<HTMLButtonElement | null>>([]);
  const onChangeRef = useRef(onChange);
  onChangeRef.current = onChange;
  const activeIndexRef = useRef(activeIndex);
  activeIndexRef.current = activeIndex;

  const selectedIndex = useMemo(
    () => options.findIndex((opt) => opt.value === value),
    [options, value]
  );
  const selectedOption = selectedIndex >= 0 ? options[selectedIndex] : null;
  const isIslandManaged =
    insideIslandPopover ||
    (typeof document !== "undefined" &&
      document.documentElement.getAttribute("data-surface") === "island");

  useCloseWhenIslandFolds(open && isIslandManaged, () => setOpen(false));
  useUpdateIslandPopoverHitRegion(open && isIslandManaged, coords, menuRef);

  const measureCoords = useCallback((): MenuCoords | null => {
    const triggerEl = triggerRef.current;
    if (!triggerEl) return null;
    const rect = triggerEl.getBoundingClientRect();
    const margin = 8;
    const gap = 5;
    const minWidth = Math.max(rect.width, compact ? 156 : 152);
    const maxWidth = Math.max(
      minWidth,
      Math.min(compact ? 260 : 360, window.innerWidth - margin * 2)
    );
    const menuEl = menuRef.current;
    const measuredW = menuEl
      ? Math.min(maxWidth, Math.max(minWidth, Math.ceil(menuEl.scrollWidth + 2)))
      : minWidth;
    const desiredH = menuEl
      ? Math.min(280, Math.max(36, Math.ceil(menuEl.scrollHeight)))
      : Math.min(280, Math.max(36, options.length * 32 + 12));

    const left = Math.min(
      Math.max(margin, rect.left),
      Math.max(margin, window.innerWidth - measuredW - margin)
    );

    const spaceBelow = Math.max(0, window.innerHeight - rect.bottom - gap - margin);
    const spaceAbove = Math.max(0, rect.top - gap - margin);

    if (spaceBelow >= desiredH || spaceBelow >= spaceAbove) {
      return {
        top: rect.bottom + gap,
        left,
        minWidth,
        maxWidth,
        maxHeight: Math.max(92, Math.min(280, spaceBelow)),
        dropDown: true,
      };
    }

    const maxHeight = Math.max(92, Math.min(280, spaceAbove));
    const clampedH = Math.min(desiredH, maxHeight);
    return {
      top: Math.max(margin, rect.top - gap - clampedH),
      left,
      minWidth,
      maxWidth,
      maxHeight,
      dropDown: false,
    };
  }, [compact, options.length]);

  useLayoutEffect(() => {
    if (!open) {
      setCoords(null);
      return;
    }
    const next = measureCoords();
    if (!next) return;
    setCoords((prev) => {
      if (
        prev &&
        Math.abs(prev.top - next.top) < 0.5 &&
        Math.abs(prev.left - next.left) < 0.5 &&
        Math.abs(prev.minWidth - next.minWidth) < 0.5 &&
        Math.abs(prev.maxWidth - next.maxWidth) < 0.5 &&
        Math.abs(prev.maxHeight - next.maxHeight) < 0.5 &&
        prev.dropDown === next.dropDown
      ) {
        return prev;
      }
      return next;
    });
  }, [open, options.length, measureCoords]);

  const commitOption = useCallback(
    (opt: NovaSelectOption, event?: React.MouseEvent) => {
      if (opt.disabled) return;
      if (isIslandManaged) {
        notifyIslandPopoverSelect(event);
      }
      onChangeRef.current(opt.value);
      setOpen(false);
      requestAnimationFrame(() => triggerRef.current?.focus());
    },
    [isIslandManaged]
  );

  const openMenu = useCallback(() => {
    if (disabled || options.length === 0) return;
    const startIdx =
      selectedIndex >= 0 && !options[selectedIndex]?.disabled
        ? selectedIndex
        : findNextEnabledIndex(options, 0, 1);
    setActiveIndex(startIdx);
    setOpen(true);
  }, [disabled, options, selectedIndex]);

  useEffect(() => {
    if (!open || activeIndex < 0) return;
    optionRefs.current[activeIndex]?.scrollIntoView({ block: "nearest" });
  }, [open, activeIndex, coords]);

  useEffect(() => {
    if (!open) return;

    const onPointerDown = (event: PointerEvent) => {
      const target = event.target as Node;
      if (
        !triggerRef.current?.contains(target) &&
        !menuRef.current?.contains(target)
      ) {
        setOpen(false);
      }
    };

    const onKeyDown = (event: KeyboardEvent) => {
      if (event.key === "Escape") {
        event.preventDefault();
        event.stopImmediatePropagation();
        setOpen(false);
        triggerRef.current?.focus();
        return;
      }
      if (event.key === "Tab") {
        setOpen(false);
        return;
      }
      if (event.key === "ArrowDown") {
        event.preventDefault();
        event.stopPropagation();
        setActiveIndex((prev) =>
          findNextEnabledIndex(options, prev < 0 ? 0 : prev + 1, 1)
        );
        return;
      }
      if (event.key === "ArrowUp") {
        event.preventDefault();
        event.stopPropagation();
        setActiveIndex((prev) =>
          findNextEnabledIndex(options, prev < 0 ? options.length - 1 : prev - 1, -1)
        );
        return;
      }
      if (event.key === "Home") {
        event.preventDefault();
        setActiveIndex(findNextEnabledIndex(options, 0, 1));
        return;
      }
      if (event.key === "End") {
        event.preventDefault();
        setActiveIndex(findNextEnabledIndex(options, options.length - 1, -1));
        return;
      }
      if (event.key === "Enter" || event.key === " ") {
        event.preventDefault();
        event.stopPropagation();
        const curIdx = activeIndexRef.current;
        const opt = curIdx >= 0 ? options[curIdx] : null;
        if (opt && !opt.disabled) {
          onChangeRef.current(opt.value);
          setOpen(false);
          triggerRef.current?.focus();
        }
      }
    };

    const onScrollOrResize = (event?: Event) => {
      if (event?.target instanceof Node && menuRef.current?.contains(event.target)) {
        return;
      }
      const rect = triggerRef.current?.getBoundingClientRect();
      if (!rect || rect.bottom < 0 || rect.top > window.innerHeight) {
        setOpen(false);
        return;
      }
      const next = measureCoords();
      if (next) setCoords(next);
    };

    document.addEventListener("pointerdown", onPointerDown);
    window.addEventListener("keydown", onKeyDown, true);
    window.addEventListener("resize", onScrollOrResize);
    document.addEventListener("scroll", onScrollOrResize, true);
    return () => {
      document.removeEventListener("pointerdown", onPointerDown);
      window.removeEventListener("keydown", onKeyDown, true);
      window.removeEventListener("resize", onScrollOrResize);
      document.removeEventListener("scroll", onScrollOrResize, true);
    };
  }, [open, options, measureCoords]);

  const handleTriggerKeyDown = (event: React.KeyboardEvent<HTMLButtonElement>) => {
    if (disabled || open) return;
    if (
      event.key === "ArrowDown" ||
      event.key === "ArrowUp" ||
      event.key === "Enter" ||
      event.key === " "
    ) {
      event.preventDefault();
      openMenu();
    }
  };

  return (
    <>
      <button
        ref={triggerRef}
        type="button"
        role="combobox"
        aria-haspopup="listbox"
        aria-expanded={open}
        aria-controls={open ? listboxId : undefined}
        aria-label={ariaLabel}
        disabled={disabled}
        className={`nova-select-trigger ${compact ? "is-compact" : ""} ${open ? "is-open" : ""} ${className}`}
        onClick={() => (open ? setOpen(false) : openMenu())}
        onKeyDown={handleTriggerKeyDown}
      >
        {leadingIcon}
        <span className={`nova-select-value ${selectedOption ? "" : "is-placeholder"}`}>
          {selectedOption ? selectedOption.label : placeholder}
        </span>
        <ChevronDown
          size={compact ? 11 : 13}
          className={`nova-select-chev ${open ? "is-open" : ""}`}
        />
      </button>

      {open &&
        createPortal(
          <div
            ref={menuRef}
            id={listboxId}
            role="listbox"
            aria-label={ariaLabel}
            data-nova-select-menu="true"
            data-nova-island-hover-region={
              isIslandManaged && coords ? "true" : undefined
            }
            className={`nova-select-menu is-portaled ${compact ? "is-compact" : ""} ${coords?.dropDown === false ? "is-dropup" : ""} ${menuClassName}`}
            style={{
              top: `${coords?.top ?? -10000}px`,
              left: `${coords?.left ?? 8}px`,
              minWidth: coords ? `${coords.minWidth}px` : undefined,
              maxWidth: coords ? `${coords.maxWidth}px` : undefined,
              maxHeight: coords ? `${coords.maxHeight}px` : undefined,
              visibility: coords ? "visible" : "hidden",
            }}
          >
            {options.map((opt, idx) => {
              const isSelected = opt.value === value;
              const isActive = idx === activeIndex;
              return (
                <button
                  key={`${opt.value}-${idx}`}
                  ref={(el) => {
                    optionRefs.current[idx] = el;
                  }}
                  type="button"
                  role="option"
                  aria-selected={isSelected}
                  disabled={opt.disabled}
                  className={`nova-select-option ${isSelected ? "is-selected" : ""} ${isActive ? "is-active" : ""}`}
                  onMouseEnter={() => {
                    if (!opt.disabled) setActiveIndex(idx);
                  }}
                  onClick={(e) => commitOption(opt, e)}
                >
                  <span className="nova-select-option-copy">
                    <span className="nova-select-option-label">{opt.label}</span>
                    {opt.hint && (
                      <small className="nova-select-option-hint">{opt.hint}</small>
                    )}
                  </span>
                  <span className="nova-select-option-check" aria-hidden="true">
                    {isSelected && <Check size={compact ? 11 : 13} />}
                  </span>
                </button>
              );
            })}
          </div>,
          document.body
        )}
    </>
  );
};
