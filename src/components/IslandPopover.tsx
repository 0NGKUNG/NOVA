import React, { useEffect, useId, useLayoutEffect, useRef, useState } from "react";
import {
  computePopoverPlacement,
  computeRightDockedPopoverPlacement,
  ISLAND_HOVER_REGION_EVENT,
  notifyIslandModalClose,
} from "../lib/islandHover";

export const ISLAND_RIGHT_DOCK_OPEN_EVENT = "nova:island-right-dock-open";

export interface PopoverPosition {
  top: number;
  left: number;
  dropDown: boolean;
  maxHeight: number;
  side: "left" | "right";
  width?: number;
  dockedSide?: "right";
  anchorHeight?: number;
}

function samePopoverPosition(
  a: PopoverPosition | null,
  b: PopoverPosition
): boolean {
  return (
    a !== null &&
    a.top === b.top &&
    a.left === b.left &&
    a.dropDown === b.dropDown &&
    a.maxHeight === b.maxHeight &&
    a.side === b.side &&
    a.width === b.width &&
    a.dockedSide === b.dockedSide &&
    a.anchorHeight === b.anchorHeight
  );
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

/**
 * Universal modal/popover hover-region lifecycle for every floating Island surface:
 * - While open, registers the modal DOM rect into the Island hover detection area
 *   (`main island ∪ modal`) and keeps it synced on resize.
 * - When closed (or shrunk out from under the cursor) while the Island is still expanded
 *   (not because of Island collapse), notifies `IslandSurface` BEFORE shrinking the Win32
 *   hit-region so a cursor left outside `mainRect` must return to the main Island before
 *   collapse is allowed, while a cursor already inside `mainRect` collapses immediately.
 */
export function useIslandHoverRegion(
  open: boolean,
  regionRef: React.RefObject<HTMLElement | null>,
  ready: unknown = true
): void {
  const isActive = Boolean(open && ready);

  useLayoutEffect(() => {
    if (!isActive) return;
    return () => {
      notifyIslandModalClose({ fromRegionUnmount: true });
    };
  }, [isActive]);

  useLayoutEffect(() => {
    if (!isActive) return;
    const notify = () => window.dispatchEvent(new Event(ISLAND_HOVER_REGION_EVENT));
    notify();
    const el = regionRef.current;
    let lastW = el ? el.getBoundingClientRect().width : 0;
    let lastH = el ? el.getBoundingClientRect().height : 0;
    const ro =
      el && typeof ResizeObserver !== "undefined"
        ? new ResizeObserver(() => {
            const rect = el.getBoundingClientRect();
            const shrunk =
              (lastW > 0 && rect.width < lastW - 1) ||
              (lastH > 0 && rect.height < lastH - 1);
            lastW = rect.width;
            lastH = rect.height;
            if (shrunk) {
              notifyIslandModalClose({ fromRegionUnmount: true });
            }
            notify();
          })
        : null;
    if (el && ro) ro.observe(el);
    return () => {
      ro?.disconnect();
      notify();
    };
  }, [isActive, ready, regionRef]);
}

export function useUpdateIslandPopoverHitRegion(
  open: boolean,
  position: unknown,
  menuRef: React.RefObject<HTMLElement | null>
): void {
  useIslandHoverRegion(open, menuRef, position);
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
  align?: "left" | "right";
  preferMoreSpace?: boolean;
  dockRightOfSelector?: string;
  dockRightPreferredWidth?: number;
  dockRightMinWidth?: number;
  dockRightGap?: number;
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
    align = "left",
    preferMoreSpace = false,
    dockRightOfSelector,
    dockRightPreferredWidth = 372,
    dockRightMinWidth = 310,
    dockRightGap = 10,
    captureEscape = false,
    deps = [],
  } = params;

  const [position, setPosition] = useState<PopoverPosition | null>(null);
  const [layoutTick, setLayoutTick] = useState(0);
  const rightDockOwnerId = useId();
  const onCloseRef = useRef(onClose);
  onCloseRef.current = onClose;

  useCloseWhenIslandFolds(open, () => onCloseRef.current());
  useUpdateIslandPopoverHitRegion(open, position, menuRef);

  useLayoutEffect(() => {
    if (!open || !dockRightOfSelector) return;
    window.dispatchEvent(
      new CustomEvent<{ ownerId: string }>(ISLAND_RIGHT_DOCK_OPEN_EVENT, {
        detail: { ownerId: rightDockOwnerId },
      })
    );
  }, [open, dockRightOfSelector, rightDockOwnerId]);

  useEffect(() => {
    if (!open || !dockRightOfSelector) return;
    const onOtherRightDockOpen = (event: Event) => {
      const ownerId = (event as CustomEvent<{ ownerId?: string }>).detail?.ownerId;
      if (ownerId && ownerId !== rightDockOwnerId) {
        onCloseRef.current();
      }
    };
    window.addEventListener(ISLAND_RIGHT_DOCK_OPEN_EVENT, onOtherRightDockOpen);
    return () => {
      window.removeEventListener(ISLAND_RIGHT_DOCK_OPEN_EVENT, onOtherRightDockOpen);
    };
  }, [open, dockRightOfSelector, rightDockOwnerId]);

  useEffect(() => {
    if (!open || !dockRightOfSelector) return;
    const bump = () => setLayoutTick((n) => n + 1);
    const anchorEl =
      containerRef.current?.closest<HTMLElement>(dockRightOfSelector) ??
      document.querySelector<HTMLElement>(dockRightOfSelector);
    const ro =
      anchorEl && typeof ResizeObserver !== "undefined" ? new ResizeObserver(bump) : null;
    if (anchorEl && ro) ro.observe(anchorEl);
    window.addEventListener("resize", bump);
    return () => {
      ro?.disconnect();
      window.removeEventListener("resize", bump);
    };
  }, [open, dockRightOfSelector, containerRef]);

  useLayoutEffect(() => {
    if (!open) {
      setPosition(null);
      return;
    }

    if (dockRightOfSelector) {
      const anchorEl =
        containerRef.current?.closest<HTMLElement>(dockRightOfSelector) ??
        document.querySelector<HTMLElement>(dockRightOfSelector);
      const anchorRect = anchorEl?.getBoundingClientRect();
      if (
        anchorEl &&
        !anchorEl.classList.contains("is-embedded") &&
        anchorRect &&
        anchorRect.width > 0 &&
        anchorRect.height > 0
      ) {
        const docked = computeRightDockedPopoverPlacement({
          anchorRect,
          viewportW: window.innerWidth,
          viewportH: window.innerHeight,
          preferredWidth: dockRightPreferredWidth,
          minWidth: dockRightMinWidth,
          gap: dockRightGap,
          margin,
        });
        if (docked) {
          const nextPos: PopoverPosition = {
            top: docked.top,
            left: docked.left,
            dropDown: true,
            maxHeight: Math.max(minHeight, docked.maxHeight),
            side: "right",
            width: docked.width,
            dockedSide: "right",
            anchorHeight: Math.round(anchorRect.height),
          };
          setPosition((prev) => (samePopoverPosition(prev, nextPos) ? prev : nextPos));
          return;
        }
      }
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
      align,
      preferMoreSpace,
    });
    const side =
      placement.left + menuWidth > window.innerWidth - margin ? "left" : "right";
    const nextPos: PopoverPosition = {
      top: placement.top,
      left: placement.left,
      dropDown: placement.dropDown,
      maxHeight: Math.max(minHeight, placement.availableHeight),
      side,
    };
    setPosition((prev) => (samePopoverPosition(prev, nextPos) ? prev : nextPos));
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [
    open,
    gap,
    margin,
    minHeight,
    align,
    preferMoreSpace,
    dockRightOfSelector,
    dockRightPreferredWidth,
    dockRightMinWidth,
    dockRightGap,
    triggerSelector,
    layoutTick,
    ...deps,
  ]);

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
        if (event.defaultPrevented) return;
        if (document.querySelector('[data-nova-select-menu="true"]')) return;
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
