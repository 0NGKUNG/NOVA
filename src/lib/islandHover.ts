export interface HoverRect {
  x: number;
  y: number;
  w: number;
  h: number;
}

export const ISLAND_HOVER_REGION_EVENT = "nova-island-hover-region-change";
export const ISLAND_POPOVER_SELECT_EVENT = "nova-island-popover-select";

export interface IslandPopoverSelectDetail {
  clientX: number;
  clientY: number;
  /** True when emitted automatically as a modal/popover hover region unmounts or shrinks. */
  fromRegionUnmount?: boolean;
}

export function isPointInRect(x: number, y: number, rect: HoverRect): boolean {
  return (
    rect.w > 0 &&
    rect.h > 0 &&
    x >= rect.x &&
    x <= rect.x + rect.w &&
    y >= rect.y &&
    y <= rect.y + rect.h
  );
}

/**
 * Places a floating popover above its trigger whenever sufficient vertical space exists above;
 * drops below only when space above cannot fit `desiredHeight` and there is more space below.
 * When `preferMoreSpace` is true, always picks whichever vertical side offers more room so
 * tall/searchable popovers (e.g. chat history) stay anchored and use the full available height.
 */
export function computePopoverPlacement(params: {
  triggerRect: { top: number; bottom: number; left: number; right: number };
  desiredHeight: number;
  menuWidth: number;
  viewportW: number;
  viewportH: number;
  gap?: number;
  margin?: number;
  align?: "left" | "right";
  preferMoreSpace?: boolean;
}): {
  top: number;
  left: number;
  dropDown: boolean;
  availableHeight: number;
  panelHeight: number;
} {
  const gap = params.gap ?? 6;
  const margin = params.margin ?? 8;
  const { triggerRect, desiredHeight, menuWidth, viewportW, viewportH } = params;

  const spaceAbove = Math.max(0, triggerRect.top - margin - gap);
  const spaceBelow = Math.max(0, viewportH - triggerRect.bottom - margin - gap);

  // Open above if there is space above; open below only when space above is insufficient,
  // unless `preferMoreSpace` requests whichever side has the larger vertical budget.
  const dropDown = params.preferMoreSpace
    ? spaceBelow > spaceAbove
    : spaceAbove < desiredHeight && spaceBelow > spaceAbove;
  const availableHeight = Math.max(48, dropDown ? spaceBelow : spaceAbove);
  const panelHeight = Math.min(desiredHeight, availableHeight);

  const clampedWidth = Math.min(menuWidth, Math.max(120, viewportW - margin * 2));
  const preferredLeft =
    params.align === "right" ? triggerRect.right - clampedWidth : triggerRect.left;
  const left = Math.max(
    margin,
    Math.min(preferredLeft, viewportW - clampedWidth - margin)
  );
  const top = dropDown
    ? triggerRect.bottom + gap
    : Math.max(margin, triggerRect.top - panelHeight - gap);

  return {
    top,
    left,
    dropDown,
    availableHeight,
    panelHeight,
  };
}

/**
 * Places a companion panel beside the right edge of `anchorRect` (typically `.nova-island-shell`),
 * aligned flush with `anchorRect.top` and spanning the full available vertical stage height.
 * Returns `null` when horizontal space to the right is narrower than `minWidth` so the caller
 * can fall back seamlessly to standard above/below trigger placement.
 */
export function computeRightDockedPopoverPlacement(params: {
  anchorRect: { top: number; bottom: number; left: number; right: number };
  viewportW: number;
  viewportH: number;
  preferredWidth: number;
  minWidth: number;
  gap?: number;
  margin?: number;
}): {
  top: number;
  left: number;
  width: number;
  maxHeight: number;
} | null {
  const gap = params.gap ?? 10;
  const margin = params.margin ?? 8;
  const { anchorRect, viewportW, viewportH, preferredWidth, minWidth } = params;

  const left = anchorRect.right + gap;
  const availableWidth = viewportW - left - margin;
  if (availableWidth < minWidth) {
    return null;
  }

  const width = Math.min(preferredWidth, availableWidth);
  const top = Math.max(margin, anchorRect.top);
  const maxHeight = Math.max(160, viewportH - top - margin);

  return {
    top,
    left,
    width,
    maxHeight,
  };
}

/**
 * Converts open external popover DOM rects into distinct hover regions (never a giant
 * full-island bounding box), bridging only the narrow seam between each popover and `mainRect`.
 */
export function buildPopoverExtraRects(
  mainRect: HoverRect,
  popoverRects: readonly HoverRect[],
  pad = 0,
  maxBridgeGap = 22
): HoverRect[] {
  if (mainRect.w <= 0 || mainRect.h <= 0 || popoverRects.length === 0) {
    return [];
  }

  const mainLeft = mainRect.x;
  const mainTop = mainRect.y;
  const mainRight = mainRect.x + mainRect.w;
  const mainBottom = mainRect.y + mainRect.h;

  const out: HoverRect[] = [];
  for (const raw of popoverRects) {
    if (!Number.isFinite(raw.x) || !Number.isFinite(raw.y) || raw.w <= 0 || raw.h <= 0) {
      continue;
    }

    let left = raw.x - pad;
    let top = raw.y - pad;
    let right = raw.x + raw.w + pad;
    let bottom = raw.y + raw.h + pad;

    const overlapsMainX = right >= mainLeft - pad && left <= mainRight + pad;
    if (overlapsMainX) {
      if (top > mainBottom && top - mainBottom <= maxBridgeGap) {
        top = mainBottom;
      } else if (bottom < mainTop && mainTop - bottom <= maxBridgeGap) {
        bottom = mainTop;
      }
    }

    const overlapsMainY = bottom >= mainTop - pad && top <= mainBottom + pad;
    if (overlapsMainY) {
      if (left > mainRight && left - mainRight <= maxBridgeGap) {
        left = mainRight;
      } else if (right < mainLeft && mainLeft - right <= maxBridgeGap) {
        right = mainLeft;
      }
    }

    // Skip if already completely enclosed within the main island silhouette.
    if (
      left >= mainLeft &&
      right <= mainRight &&
      top >= mainTop &&
      bottom <= mainBottom
    ) {
      continue;
    }

    out.push({
      x: left,
      y: top,
      w: Math.max(0, right - left),
      h: Math.max(0, bottom - top),
    });
  }

  return out;
}

export function hitTestIslandRegions(
  x: number,
  y: number,
  mainRect: HoverRect,
  extraRects: readonly HoverRect[],
  isExpanded: boolean
): { inside: boolean; onMain: boolean } {
  const onMain = isPointInRect(x, y, mainRect);
  const inExtra = isExpanded && extraRects.some((r) => isPointInRect(x, y, r));
  return {
    inside: onMain || inExtra,
    onMain,
  };
}

/**
 * Determines whether selecting a popover option should temporarily disable island collapse:
 * - True when the click occurred outside `mainRect` (e.g. a modal opened below the island).
 * - False when the pointer is already inside `mainRect`, so normal hover/leave stays active.
 */
export function resolvePopoverSelectCollapseLock(
  clickX: number,
  clickY: number,
  fallbackPointer: { x: number; y: number } | null,
  mainRect: HoverRect
): boolean {
  const hasClickCoords =
    Number.isFinite(clickX) &&
    Number.isFinite(clickY) &&
    (clickX > 0 || clickY > 0);
  const pt = hasClickCoords ? { x: clickX, y: clickY } : fallbackPointer;
  if (!pt || !Number.isFinite(pt.x) || !Number.isFinite(pt.y)) {
    return false;
  }
  return !isPointInRect(pt.x, pt.y, mainRect);
}

/**
 * Universal modal/popover close collapse-lock decision:
 * - Never suppresses collapse when the modal closed because the Island itself collapsed
 *   (`isIslandExpanded === false`).
 * - When the pointer is already inside `mainRect`, keeps collapse enabled immediately
 *   (`shouldSuppress: false, onMain: true`) so moving out of the main Island collapses right away.
 * - On automatic hover-region unmount/shrink (`fromRegionUnmount === true`), also respects any
 *   remaining open modal region (`remainingExtraRects`) and avoids canceling an already-started
 *   collapse when the pointer had already left (`pointerWasInside === false`).
 * - Otherwise, when the closed modal extended outside `mainRect` and the pointer is left outside
 *   `mainRect`, returns `shouldSuppress: true` so the pointer must return to `mainRect` first.
 */
export function resolveModalCloseCollapseLock(params: {
  isIslandExpanded: boolean;
  clickX: number;
  clickY: number;
  fallbackPointer: { x: number; y: number } | null;
  mainRect: HoverRect;
  remainingExtraRects?: readonly HoverRect[];
  fromRegionUnmount?: boolean;
  pointerWasInside?: boolean;
}): {
  shouldSuppress: boolean;
  onMain: boolean;
  inRemainingModal: boolean;
  pointer: { x: number; y: number } | null;
} {
  const {
    isIslandExpanded,
    clickX,
    clickY,
    fallbackPointer,
    mainRect,
    remainingExtraRects = [],
    fromRegionUnmount = false,
    pointerWasInside = true,
  } = params;

  const hasClickCoords =
    Number.isFinite(clickX) &&
    Number.isFinite(clickY) &&
    (clickX > 0 || clickY > 0);
  const pt = hasClickCoords ? { x: clickX, y: clickY } : fallbackPointer;

  if (!isIslandExpanded || !pt || !Number.isFinite(pt.x) || !Number.isFinite(pt.y)) {
    return {
      shouldSuppress: false,
      onMain: false,
      inRemainingModal: false,
      pointer: pt ?? null,
    };
  }

  const onMain = isPointInRect(pt.x, pt.y, mainRect);
  if (onMain) {
    return {
      shouldSuppress: false,
      onMain: true,
      inRemainingModal: false,
      pointer: pt,
    };
  }

  if (fromRegionUnmount) {
    const inRemainingModal = remainingExtraRects.some((r) => isPointInRect(pt.x, pt.y, r));
    if (inRemainingModal) {
      return {
        shouldSuppress: false,
        onMain: false,
        inRemainingModal: true,
        pointer: pt,
      };
    }
    if (!pointerWasInside) {
      return {
        shouldSuppress: false,
        onMain: false,
        inRemainingModal: false,
        pointer: pt,
      };
    }
  }

  return {
    shouldSuppress: true,
    onMain: false,
    inRemainingModal: false,
    pointer: pt,
  };
}

/**
 * Pure hover state-machine transition for every pointer update:
 * - While `suppressCollapseUntilMainReturn` is active, leaving/staying outside `mainRect`
 *   holds the island open; entering `mainRect` clears the lock and resumes normal hover behavior.
 * - When unlocked, `inside` (`onMain || inOpenModal`) keeps the island open, and moving outside
 *   collapses both the island and any open modal.
 */
export function stepIslandPointerHoverState(params: {
  inside: boolean;
  onMain: boolean;
  suppressCollapseUntilMainReturn: boolean;
  pointerInside: boolean;
  allowOutsideCollapse?: boolean;
}): {
  nextSuppressCollapse: boolean;
  action: "enter" | "leave" | "hold" | "none";
} {
  const {
    inside,
    onMain,
    suppressCollapseUntilMainReturn,
    pointerInside,
    allowOutsideCollapse = false,
  } = params;

  if (suppressCollapseUntilMainReturn) {
    if (onMain) {
      return { nextSuppressCollapse: false, action: "enter" };
    }
    if (inside) {
      return { nextSuppressCollapse: true, action: "enter" };
    }
    return { nextSuppressCollapse: true, action: "hold" };
  }

  if (inside) {
    return { nextSuppressCollapse: false, action: "enter" };
  }

  return {
    nextSuppressCollapse: false,
    action: pointerInside || allowOutsideCollapse ? "leave" : "none",
  };
}

export function notifyIslandModalClose(
  options?:
    | { clientX?: number; clientY?: number; fromRegionUnmount?: boolean }
    | null
): void {
  if (typeof window === "undefined") return;
  const clientX = typeof options?.clientX === "number" ? options.clientX : -1;
  const clientY = typeof options?.clientY === "number" ? options.clientY : -1;
  const fromRegionUnmount = Boolean(options?.fromRegionUnmount);
  window.dispatchEvent(
    new CustomEvent<IslandPopoverSelectDetail>(ISLAND_POPOVER_SELECT_EVENT, {
      detail: { clientX, clientY, fromRegionUnmount },
    })
  );
}

export function notifyIslandPopoverSelect(
  event?: { clientX?: number; clientY?: number } | null
): void {
  notifyIslandModalClose(event);
}
