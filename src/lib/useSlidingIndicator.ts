import { useCallback, useLayoutEffect, useRef } from "react";

export interface UseSlidingIndicatorOptions<K extends string> {
  activeKey: K;
  orientation: "horizontal" | "vertical";
  deps?: ReadonlyArray<unknown>;
}

/**
 * Tracks the active item inside a tablist/nav container and positions an
 * absolutely-positioned indicator pill via GPU-composited `translate3d`
 * plus layout `width`/`height` (zero rAF reflows).
 */
export function useSlidingIndicator<K extends string, E extends HTMLElement = HTMLDivElement>({
  activeKey,
  orientation,
  deps = [],
}: UseSlidingIndicatorOptions<K>) {
  const containerRef = useRef<E | null>(null);
  const indicatorRef = useRef<HTMLSpanElement | null>(null);
  const itemRefs = useRef<Partial<Record<K, HTMLElement | null>>>({});

  const setItemRef = useCallback(
    (key: K) => (el: HTMLElement | null) => {
      itemRefs.current[key] = el;
    },
    []
  );

  const measureAndApply = useCallback(
    (allowReadyPromotion: boolean) => {
      const indicator = indicatorRef.current;
      const btn = itemRefs.current[activeKey];
      if (!indicator) return;
      if (!btn) {
        indicator.style.opacity = "0";
        return;
      }

      if (orientation === "horizontal") {
        const left = btn.offsetLeft;
        const width = btn.offsetWidth;
        if (width <= 0) return;
        indicator.style.transform = `translate3d(${left}px, 0, 0)`;
        indicator.style.width = `${width}px`;
      } else {
        const top = btn.offsetTop;
        const height = btn.offsetHeight;
        if (height <= 0) return;
        indicator.style.transform = `translate3d(0, ${top}px, 0)`;
        indicator.style.height = `${height}px`;
      }
      indicator.style.opacity = "1";

      if (allowReadyPromotion && !indicator.classList.contains("is-ready")) {
        window.requestAnimationFrame(() => {
          indicatorRef.current?.classList.add("is-ready");
        });
      }
    },
    [activeKey, orientation]
  );

  useLayoutEffect(() => {
    measureAndApply(true);
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [measureAndApply, ...deps]);

  useLayoutEffect(() => {
    const container = containerRef.current;
    if (!container || typeof ResizeObserver === "undefined") return;
    const observer = new ResizeObserver(() => measureAndApply(false));
    observer.observe(container);
    return () => observer.disconnect();
  }, [measureAndApply]);

  return { containerRef, indicatorRef, setItemRef };
}
