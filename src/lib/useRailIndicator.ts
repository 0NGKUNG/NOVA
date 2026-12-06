import { useLayoutEffect, useRef, useState } from "react";

export interface RailIndicatorState {
  top: number;
  height: number;
  ready: boolean;
  animated: boolean;
}

export function useRailIndicator(
  navRef: React.RefObject<HTMLElement | null>,
  activeKey: string,
  deps?: unknown
): RailIndicatorState {
  const [indicator, setIndicator] = useState<RailIndicatorState>({
    top: 0,
    height: 0,
    ready: false,
    animated: false,
  });
  const hasMeasuredRef = useRef(false);
  const lastKeyRef = useRef(activeKey);

  useLayoutEffect(() => {
    const measure = (allowAnimate: boolean) => {
      const nav = navRef.current;
      if (!nav) return;
      const activeEl = nav.querySelector<HTMLElement>('[role="tab"][aria-selected="true"]');
      if (!activeEl) {
        hasMeasuredRef.current = false;
        setIndicator((prev) => (prev.ready ? { ...prev, ready: false, animated: false } : prev));
        return;
      }
      const top = activeEl.offsetTop;
      const height = activeEl.offsetHeight;
      if (height <= 0) return;
      const animate = allowAnimate && hasMeasuredRef.current;
      hasMeasuredRef.current = true;
      setIndicator((prev) => {
        if (prev.top === top && prev.height === height && prev.ready && prev.animated === animate) {
          return prev;
        }
        return { top, height, ready: true, animated: animate };
      });
    };

    const keyChanged = lastKeyRef.current !== activeKey;
    lastKeyRef.current = activeKey;
    measure(keyChanged || hasMeasuredRef.current);

    const nav = navRef.current;
    if (!nav || typeof ResizeObserver === "undefined") return;
    const ro = new ResizeObserver(() => measure(false));
    ro.observe(nav);
    return () => ro.disconnect();
  }, [navRef, activeKey, deps]);

  return indicator;
}
