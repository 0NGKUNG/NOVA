import React from "react";
import type { RailIndicatorState } from "../lib/useRailIndicator";

export interface SlidingRailPillProps {
  indicator: RailIndicatorState;
  className?: string;
}

export const SlidingRailPill: React.FC<SlidingRailPillProps> = ({
  indicator,
  className = "",
}) => (
  <span
    className={`agent-rail-active-pill${indicator.ready ? " is-ready" : ""}${
      indicator.animated ? " is-animated" : ""
    }${className ? ` ${className}` : ""}`}
    style={{
      transform: `translate3d(0, ${indicator.top}px, 0)`,
      height: `${indicator.height}px`,
    }}
    aria-hidden="true"
  />
);
