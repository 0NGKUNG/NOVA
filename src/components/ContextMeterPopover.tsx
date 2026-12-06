import React, { useRef, useState } from "react";
import { createPortal } from "react-dom";
import { ChevronDown, Minimize2 } from "lucide-react";
import { notifyIslandPopoverSelect } from "../lib/islandHover";
import { useIslandPopover } from "./IslandPopover";

interface ContextMeterPopoverProps {
  usedTokens: number;
  windowTokens: number;
  costUsd?: number | null;
  disabled?: boolean;
  onOpen?: () => void;
  onCompact: () => void;
}

function formatCostUsd(cost?: number | null): string | null {
  if (typeof cost !== "number" || !Number.isFinite(cost) || cost <= 0) return null;
  if (cost < 0.01) return "<$0.01";
  return `$${cost.toFixed(2)}`;
}

function formatCompactTokens(n: number): string {
  if (n >= 1_000_000) {
    const m = n / 1_000_000;
    return `${m >= 10 ? Math.round(m) : m.toFixed(1).replace(/\.0$/, "")}M`;
  }
  if (n >= 1_000) {
    const k = n / 1_000;
    return `${k >= 100 ? Math.round(k) : k.toFixed(1).replace(/\.0$/, "")}k`;
  }
  return String(n);
}

export const ContextMeterPopover: React.FC<ContextMeterPopoverProps> = ({
  usedTokens,
  windowTokens,
  costUsd,
  disabled = false,
  onOpen,
  onCompact,
}) => {
  const [open, setOpen] = useState(false);
  const wrapRef = useRef<HTMLDivElement | null>(null);
  const menuRef = useRef<HTMLDivElement | null>(null);

  const formattedCost = formatCostUsd(costUsd);

  const pct = windowTokens > 0 ? Math.min(100, Math.max(0, Math.round((usedTokens / windowTokens) * 100))) : 0;
  const tone = pct >= 88 ? "is-high" : pct >= 70 ? "is-warn" : "";
  const ringRadius = 4.75;
  const ringCircumference = 2 * Math.PI * ringRadius;
  const ringFill = usedTokens > 0 ? Math.max(0.08, pct / 100) : 0;
  const ringOffset = ringCircumference * (1 - ringFill);

  const position = useIslandPopover({
    open,
    onClose: () => setOpen(false),
    containerRef: wrapRef,
    menuRef,
    measureWidth: () => menuRef.current?.offsetWidth || 240,
    measureHeight: () => menuRef.current?.scrollHeight ?? 116,
    minHeight: 84,
    gap: 7,
    margin: 8,
  });

  if (windowTokens <= 0) return null;

  return (
    <div className="context-meter-wrap" ref={wrapRef}>
      <button
        type="button"
        className={`context-meter-trigger ${tone} ${open ? "is-open" : ""}`}
        aria-haspopup="dialog"
        aria-expanded={open}
        title={`Context window: ${usedTokens.toLocaleString()} / ${windowTokens.toLocaleString()} tokens (${pct}%)${formattedCost ? ` · ${formattedCost}` : ""}`}
        onClick={() =>
          setOpen((wasOpen) => {
            if (!wasOpen) onOpen?.();
            return !wasOpen;
          })
        }
      >
        <svg
          className={`context-meter-ring ${tone}`}
          width="12"
          height="12"
          viewBox="0 0 14 14"
          aria-hidden="true"
        >
          <circle
            className="context-meter-ring-track"
            cx="7"
            cy="7"
            r={ringRadius}
            fill="none"
            strokeWidth="1.5"
          />
          <circle
            className="context-meter-ring-fill"
            cx="7"
            cy="7"
            r={ringRadius}
            fill="none"
            strokeWidth="1.5"
            strokeLinecap="round"
            strokeDasharray={ringCircumference}
            strokeDashoffset={ringOffset}
            transform="rotate(-90 7 7)"
          />
        </svg>
        <span>
          {formatCompactTokens(usedTokens)} · {pct}%
        </span>
        <ChevronDown size={11} className={`agy-trigger-chev ${open ? "is-open" : ""}`} />
      </button>

      {open &&
        createPortal(
          <div
            ref={menuRef}
            className="context-meter-menu is-portaled"
            data-nova-island-hover-region={position ? "true" : undefined}
            style={{
              top: `${position?.top ?? -10000}px`,
              left: `${position?.left ?? 8}px`,
              visibility: position ? "visible" : "hidden",
            }}
            role="dialog"
            aria-label="Context window usage"
          >
            <div className="context-meter-header">
              <span>Context window</span>
              <strong>{pct}%</strong>
            </div>
            <div className="context-meter-track" aria-hidden="true">
              <div className={`context-meter-fill ${tone}`} style={{ width: `${Math.max(2, pct)}%` }} />
            </div>
            <div className="context-meter-stats">
              {usedTokens.toLocaleString()} / {windowTokens.toLocaleString()} tokens
              {formattedCost ? ` · ${formattedCost}` : ""}
            </div>
            <button
              type="button"
              className="context-compact-btn"
              disabled={disabled}
              onClick={(event) => {
                notifyIslandPopoverSelect(event);
                setOpen(false);
                onCompact();
              }}
            >
              <Minimize2 size={12} />
              <span>Compact context (/compact)</span>
            </button>
          </div>,
          document.body
        )}
    </div>
  );
};
