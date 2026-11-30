import React, { useEffect, useLayoutEffect, useRef, useState } from "react";
import {
  computePopoverPlacement,
  ISLAND_HOVER_REGION_EVENT,
} from "../lib/islandHover";

export interface PopoverPosition {
  top: number;
  left: number;
  dropDown: boolean;
  maxHeight: number;
  side: "left" | "right";
}

export function useCloseWhenIslandFolds(open: boolean, close: () => void): void {
  const closeRef = useRef(close);
  useEffect(() => {
    closeRef.current = close;
  }, [close]);

  useEffect(() => {
    if (!open) return;
    const shell = document.querySelector<HTMLElement>(".nova-island-shell");
    if (!shell) return;
    const observer = new MutationObserver(() => {
      if (!shell.classList.contains("is-expanded")) closeRef.current();
    });
    observer.observe(shell, { attributes: true, attributeFilter: ["class"] });
    return () => observer.disconnect();
  }, [open]);
}

export function useUpdateIslandPopoverHitRegion(
  open: boolean,
  position: unknown,
  menuRef: React.RefObject<HTMLElement | null>
): void {
  useLayoutEffect(() => {
    if (!open || !position) return;
    const notify = () => window.dispatchEvent(new Event(ISLAND_HOVER_REGION_EVENT));
    notify();
    const el = menuRef.current;
    const ro =
      el && typeof ResizeObserver !== "undefined" ? new ResizeObserver(notify) : null;
    if (el && ro) ro.observe(el);
    return () => {
      ro?.disconnect();
      notify();
    };
  }, [open, position, menuRef]);
}

/**
 * Shared portaled popover lifecycle for every Island dropdown/menu:
 * - auto-closes when the Dynamic Island folds
 * - syncs exact DOM bounds into Win32 hover regions via `ISLAND_HOVER_REGION_EVENT`
 * - computes upward-first placement via `computePopoverPlacement`
 * - closes on outside `pointerdown` and `Escape`
 */
export function useIslandPopover(params: {
  open: boolean;
  onClose: () => void;
  containerRef: React.RefObject<HTMLElement | null>;
  menuRef: React.RefObject<HTMLElement | null>;
  triggerSelector?: string;
  measureWidth: () => number;
  measureHeight: () => number;
  minHeight?: number;
  gap?: number;
  margin?: number;
  captureEscape?: boolean;
  deps?: ReadonlyArray<unknown>;
}): PopoverPosition | null {
  const {
    open,
    onClose,
    containerRef,
    menuRef,
    triggerSelector,
    measureWidth,
    measureHeight,
    minHeight = 82,
    gap = 7,
    margin = 8,
    captureEscape = false,
    deps = [],
  } = params;

  const [position, setPosition] = useState<PopoverPosition | null>(null);
  const onCloseRef = useRef(onClose);
  onCloseRef.current = onClose;

  useCloseWhenIslandFolds(open, () => onCloseRef.current());
  useUpdateIslandPopoverHitRegion(open, position, menuRef);

  useLayoutEffect(() => {
    if (!open) {
      setPosition(null);
      return;
    }
    const triggerEl = triggerSelector
      ? containerRef.current?.querySelector<HTMLElement>(triggerSelector)
      : containerRef.current;
    const rect = triggerEl?.getBoundingClientRect();
    if (!rect) return;

    const menuWidth = measureWidth();
    const desiredHeight = measureHeight();
    const placement = computePopoverPlacement({
      triggerRect: rect,
      desiredHeight,
      menuWidth,
      viewportW: window.innerWidth,
      viewportH: window.innerHeight,
      gap,
      margin,
    });
    const side =
      placement.left + menuWidth > window.innerWidth - margin ? "left" : "right";
    setPosition({
      top: placement.top,
      left: placement.left,
      dropDown: placement.dropDown,
      maxHeight: Math.max(minHeight, placement.availableHeight),
      side,
    });
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [open, gap, margin, minHeight, triggerSelector, ...deps]);

  useEffect(() => {
    if (!open) return;
    const onPointerDown = (event: PointerEvent) => {
      const target = event.target as Node;
      if (
        target instanceof Element &&
        target.closest('[data-nova-select-menu="true"]')
      ) {
        return;
      }
      if (
        !containerRef.current?.contains(target) &&
        !menuRef.current?.contains(target)
      ) {
        onCloseRef.current();
      }
    };
    const onKeyDown = (event: KeyboardEvent) => {
      if (event.key === "Escape") {
        if (captureEscape) {
          event.preventDefault();
          event.stopImmediatePropagation();
        }
        onCloseRef.current();
      }
    };
    document.addEventListener("pointerdown", onPointerDown);
    window.addEventListener("keydown", onKeyDown, captureEscape);
    return () => {
      document.removeEventListener("pointerdown", onPointerDown);
      window.removeEventListener("keydown", onKeyDown, captureEscape);
    };
  }, [open, captureEscape, containerRef, menuRef]);

  return position;
}
