import React, {
  useCallback,
  useEffect,
  useLayoutEffect,
  useMemo,
  useRef,
  useState,
} from "react";
import { createPortal } from "react-dom";
import { Check, ChevronDown, ChevronRight } from "lucide-react";
import { AgentOrchestratorRoleOption } from "../types";
import { formatEffortLong } from "../agents/registry";
import { ISLAND_HOVER_REGION_EVENT, notifyIslandPopoverSelect } from "../lib/islandHover";
import {
  useCloseWhenIslandFolds,
  useIslandHoverRegion,
  useUpdateIslandPopoverHitRegion,
} from "./IslandPopover";

export interface OrchestratorRoleSelectProps {
  roles: ReadonlyArray<AgentOrchestratorRoleOption>;
  selectedRoleId: string;
  selectedEffort: string;
  ariaLabel: string;
  compact?: boolean;
  insideIslandPopover?: boolean;
  onChange: (roleId: string, effort: string) => void;
}

interface CascadeCoords {
  menuTop: number;
  menuLeft: number;
  menuWidth: number;
  menuMaxHeight: number;
  submenuTop: number;
  submenuLeft: number;
  submenuWidth: number;
  submenuMaxHeight: number;
  dropDown: boolean;
}

function getDefaultEffortForRole(role: AgentOrchestratorRoleOption | undefined): string {
  if (!role) return "";
  return role.defaultEffort || role.supportedEfforts[0] || "";
}

/**
 * Cascading Obsidian pill selector for Orchestrator & Executor models:
 * renders a pill showing the active model + effort, and opens a dual-panel
 * Model -> Effort hover/keyboard submenu matching the Orchestrator Settings layout.
 */
export const OrchestratorRoleSelect: React.FC<OrchestratorRoleSelectProps> = ({
  roles,
  selectedRoleId,
  selectedEffort,
  ariaLabel,
  compact = false,
  insideIslandPopover = false,
  onChange,
}) => {
  const [open, setOpen] = useState(false);
  const [hoveredRoleId, setHoveredRoleId] = useState<string | null>(null);
  const [coords, setCoords] = useState<CascadeCoords | null>(null);

  const triggerRef = useRef<HTMLButtonElement | null>(null);
  const portalRef = useRef<HTMLDivElement | null>(null);
  const menuRef = useRef<HTMLDivElement | null>(null);
  const submenuRef = useRef<HTMLDivElement | null>(null);
  const modelBtnRefs = useRef<Array<HTMLButtonElement | null>>([]);
  const effortBtnRefs = useRef<Array<HTMLButtonElement | null>>([]);

  const activeRole = useMemo(
    () => roles.find((r) => r.id === selectedRoleId) ?? roles[0],
    [roles, selectedRoleId]
  );
  const effectiveEffort = useMemo(() => {
    if (!activeRole) return "";
    if (selectedEffort && activeRole.supportedEfforts.includes(selectedEffort)) {
      return selectedEffort;
    }
    return getDefaultEffortForRole(activeRole);
  }, [activeRole, selectedEffort]);

  const hoveredRole = useMemo(() => {
    if (!hoveredRoleId) return null;
    const found = roles.find((r) => r.id === hoveredRoleId);
    return found && found.supportedEfforts.length > 0 ? found : null;
  }, [roles, hoveredRoleId]);

  const isIslandManaged =
    insideIslandPopover ||
    (typeof document !== "undefined" &&
      document.documentElement.getAttribute("data-surface") === "island");

  useCloseWhenIslandFolds(open && isIslandManaged, () => setOpen(false));
  useUpdateIslandPopoverHitRegion(open && isIslandManaged, coords, menuRef);
  useIslandHoverRegion(
    Boolean(open && isIslandManaged && hoveredRole),
    submenuRef,
    coords
  );

  const measureCoords = useCallback((): CascadeCoords | null => {
    const triggerEl = triggerRef.current;
    if (!triggerEl) return null;
    const rect = triggerEl.getBoundingClientRect();
    const margin = 8;
    const gap = 5;
    const subGap = 4;
    const menuWidth = Math.max(Math.ceil(rect.width), compact ? 216 : 244);
    const submenuWidth = compact ? 124 : 148;

    const estMenuH = Math.min(280, Math.max(44, roles.length * (compact ? 28 : 34) + 12));
    const subCount = hoveredRole?.supportedEfforts.length ?? 4;
    const estSubH = Math.min(240, Math.max(44, subCount * (compact ? 28 : 34) + 12));

    const spaceBelow = Math.max(0, window.innerHeight - rect.bottom - gap - margin);
    const spaceAbove = Math.max(0, rect.top - gap - margin);
    const dropDown = spaceBelow >= estMenuH || spaceBelow >= spaceAbove;

    const menuMaxHeight = Math.max(
      84,
      Math.min(280, dropDown ? spaceBelow : spaceAbove)
    );
    const clampedMenuH = Math.min(estMenuH, menuMaxHeight);
    const menuTop = dropDown
      ? Math.min(rect.bottom + gap, Math.max(margin, window.innerHeight - clampedMenuH - margin))
      : Math.max(margin, rect.top - gap - clampedMenuH);

    // Anchor the primary menu directly to its trigger button; place the effort submenu
    // to the right when viewport space allows, otherwise cascade cleanly to the left.
    const preferredLeft = rect.right - menuWidth;
    const menuLeft = Math.max(
      margin,
      Math.min(preferredLeft, window.innerWidth - menuWidth - margin)
    );

    const submenuLeft =
      menuLeft + menuWidth + subGap + submenuWidth <= window.innerWidth - margin
        ? menuLeft + menuWidth + subGap
        : Math.max(margin, menuLeft - subGap - submenuWidth);

    const submenuMaxHeight = Math.max(84, Math.min(240, window.innerHeight - menuTop - margin));
    const clampedSubH = Math.min(estSubH, submenuMaxHeight);
    const submenuTop = Math.max(
      margin,
      Math.min(menuTop, window.innerHeight - clampedSubH - margin)
    );

    return {
      menuTop,
      menuLeft,
      menuWidth,
      menuMaxHeight,
      submenuTop,
      submenuLeft,
      submenuWidth,
      submenuMaxHeight,
      dropDown,
    };
  }, [compact, hoveredRole, roles.length]);

  useLayoutEffect(() => {
    if (!open) {
      setCoords(null);
      return;
    }
    const next = measureCoords();
    if (next) setCoords(next);
    if (isIslandManaged) {
      window.dispatchEvent(new Event(ISLAND_HOVER_REGION_EVENT));
    }
  }, [open, hoveredRoleId, isIslandManaged, measureCoords]);

  const commitSelection = useCallback(
    (roleId: string, effort: string, event?: React.MouseEvent) => {
      if (isIslandManaged) {
        notifyIslandPopoverSelect(event);
      }
      onChange(roleId, effort);
      setOpen(false);
      requestAnimationFrame(() => triggerRef.current?.focus());
    },
    [isIslandManaged, onChange]
  );

  const openMenu = useCallback(() => {
    if (roles.length === 0) return;
    const defaultHover =
      activeRole && activeRole.supportedEfforts.length > 0 ? activeRole.id : null;
    setHoveredRoleId(defaultHover);
    setOpen(true);
  }, [activeRole, roles.length]);

  useEffect(() => {
    if (!open) return;

    const onPointerDown = (event: PointerEvent) => {
      const target = event.target as Node;
      if (
        !triggerRef.current?.contains(target) &&
        !portalRef.current?.contains(target)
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
      const activeEl = document.activeElement as HTMLButtonElement | null;
      const inModelIdx = modelBtnRefs.current.findIndex((el) => el === activeEl);
      const inEffortIdx = effortBtnRefs.current.findIndex((el) => el === activeEl);

      if (event.key === "ArrowDown") {
        event.preventDefault();
        event.stopPropagation();
        if (inEffortIdx >= 0 && hoveredRole && hoveredRole.supportedEfforts.length > 0) {
          const nextIdx = (inEffortIdx + 1) % hoveredRole.supportedEfforts.length;
          effortBtnRefs.current[nextIdx]?.focus();
        } else if (roles.length > 0) {
          const nextIdx = inModelIdx >= 0 ? (inModelIdx + 1) % roles.length : 0;
          const nextRole = roles[nextIdx];
          if (nextRole) {
            setHoveredRoleId(nextRole.supportedEfforts.length > 0 ? nextRole.id : null);
            modelBtnRefs.current[nextIdx]?.focus();
          }
        }
        return;
      }

      if (event.key === "ArrowUp") {
        event.preventDefault();
        event.stopPropagation();
        if (inEffortIdx >= 0 && hoveredRole && hoveredRole.supportedEfforts.length > 0) {
          const prevIdx =
            (inEffortIdx - 1 + hoveredRole.supportedEfforts.length) %
            hoveredRole.supportedEfforts.length;
          effortBtnRefs.current[prevIdx]?.focus();
        } else if (roles.length > 0) {
          const prevIdx =
            inModelIdx >= 0 ? (inModelIdx - 1 + roles.length) % roles.length : roles.length - 1;
          const prevRole = roles[prevIdx];
          if (prevRole) {
            setHoveredRoleId(prevRole.supportedEfforts.length > 0 ? prevRole.id : null);
            modelBtnRefs.current[prevIdx]?.focus();
          }
        }
        return;
      }

      if (event.key === "ArrowRight" && hoveredRole && hoveredRole.supportedEfforts.length > 0) {
        event.preventDefault();
        event.stopPropagation();
        const targetEff =
          hoveredRole.id === activeRole?.id
            ? effectiveEffort
            : getDefaultEffortForRole(hoveredRole);
        const effIdx = Math.max(0, hoveredRole.supportedEfforts.indexOf(targetEff));
        effortBtnRefs.current[effIdx]?.focus();
        return;
      }

      if (event.key === "ArrowLeft" && inEffortIdx >= 0 && hoveredRole) {
        event.preventDefault();
        event.stopPropagation();
        const roleIdx = Math.max(
          0,
          roles.findIndex((r) => r.id === hoveredRole.id)
        );
        modelBtnRefs.current[roleIdx]?.focus();
      }
    };

    const onScrollOrResize = (event?: Event) => {
      if (event?.target instanceof Node && portalRef.current?.contains(event.target)) {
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
  }, [open, roles, hoveredRole, activeRole, effectiveEffort, measureCoords]);

  return (
    <>
      <button
        ref={triggerRef}
        type="button"
        aria-haspopup="menu"
        aria-expanded={open}
        aria-label={ariaLabel}
        disabled={roles.length === 0}
        className={`orch-role-pill ${compact ? "is-compact" : ""} ${open ? "is-open" : ""}`}
        onClick={() => {
          if (open) setOpen(false);
          else openMenu();
        }}
        onKeyDown={(event) => {
          if (open || roles.length === 0) return;
          if (
            event.key === "ArrowDown" ||
            event.key === "ArrowUp" ||
            event.key === "Enter" ||
            event.key === " "
          ) {
            event.preventDefault();
            openMenu();
          }
        }}
      >
        <span className="orch-role-pill-name">{activeRole?.name || "Select model"}</span>
        {effectiveEffort && (
          <span className="orch-role-pill-effort">{formatEffortLong(effectiveEffort)}</span>
        )}
        <ChevronDown
          size={compact ? 11 : 13}
          className={`orch-role-pill-chev ${open ? "is-open" : ""}`}
        />
      </button>

      {open &&
        typeof document !== "undefined" &&
        createPortal(
          <div ref={portalRef} data-nova-select-menu="true" className="orch-cascade-portal">
            <div
              ref={menuRef}
              role="menu"
              aria-label={ariaLabel}
              data-nova-island-hover-region={isIslandManaged && coords ? "true" : undefined}
              className={`orch-cascade-menu ${compact ? "is-compact" : ""} ${
                coords?.dropDown === false ? "is-above" : "is-below"
              }`}
              style={{
                top: `${coords?.menuTop ?? -10000}px`,
                left: `${coords?.menuLeft ?? 8}px`,
                width: `${coords?.menuWidth ?? (compact ? 228 : 264)}px`,
                maxHeight: `${coords?.menuMaxHeight ?? 260}px`,
                visibility: coords ? "visible" : "hidden",
              }}
            >
              {roles.map((role, index) => {
                const isSelected = role.id === activeRole?.id;
                const isHovered = role.id === hoveredRole?.id;
                const rowEffort = isSelected
                  ? effectiveEffort
                  : getDefaultEffortForRole(role);
                const hasSub = role.supportedEfforts.length > 0;
                return (
                  <button
                    key={role.id}
                    ref={(el) => {
                      modelBtnRefs.current[index] = el;
                    }}
                    type="button"
                    role="menuitem"
                    aria-haspopup={hasSub ? "menu" : undefined}
                    aria-expanded={hasSub ? isHovered : undefined}
                    className={`orch-cascade-row ${isSelected ? "is-selected" : ""} ${
                      isHovered ? "is-hovered" : ""
                    }`}
                    onMouseEnter={() => setHoveredRoleId(hasSub ? role.id : null)}
                    onFocus={() => setHoveredRoleId(hasSub ? role.id : null)}
                    onClick={(event) => commitSelection(role.id, rowEffort, event)}
                  >
                    <span className="orch-cascade-main">
                      <span className="orch-cascade-name">{role.name}</span>
                      {rowEffort && (
                        <span className="orch-cascade-effort">
                          {formatEffortLong(rowEffort)}
                        </span>
                      )}
                    </span>
                    <span className="orch-cascade-right">
                      {isSelected && (
                        <Check size={compact ? 11 : 13} className="orch-cascade-check" />
                      )}
                      {hasSub && (
                        <ChevronRight size={compact ? 11 : 12} className="orch-cascade-arrow" />
                      )}
                    </span>
                  </button>
                );
              })}
            </div>

            {hoveredRole && hoveredRole.supportedEfforts.length > 0 && (
              <div
                ref={submenuRef}
                role="menu"
                aria-label={`${hoveredRole.name} reasoning effort`}
                data-nova-island-hover-region={isIslandManaged && coords ? "true" : undefined}
                className={`orch-cascade-submenu ${compact ? "is-compact" : ""}`}
                style={{
                  top: `${coords?.submenuTop ?? -10000}px`,
                  left: `${coords?.submenuLeft ?? 8}px`,
                  width: `${coords?.submenuWidth ?? (compact ? 132 : 164)}px`,
                  maxHeight: `${coords?.submenuMaxHeight ?? 240}px`,
                  visibility: coords ? "visible" : "hidden",
                }}
              >
                {hoveredRole.supportedEfforts.map((eff, index) => {
                  const isCurrentEffort =
                    hoveredRole.id === activeRole?.id && eff === effectiveEffort;
                  return (
                    <button
                      key={eff}
                      ref={(el) => {
                        effortBtnRefs.current[index] = el;
                      }}
                      type="button"
                      role="menuitemradio"
                      aria-checked={isCurrentEffort}
                      className={`orch-cascade-effort-row ${isCurrentEffort ? "is-selected" : ""}`}
                      onClick={(event) => commitSelection(hoveredRole.id, eff, event)}
                    >
                      <span>{formatEffortLong(eff)}</span>
                      {isCurrentEffort && (
                        <Check size={compact ? 11 : 13} className="orch-cascade-check" />
                      )}
                    </button>
                  );
                })}
              </div>
            )}
          </div>,
          document.body
        )}
    </>
  );
};
