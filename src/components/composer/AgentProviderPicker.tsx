import React, { useRef, useState } from "react";
import { createPortal } from "react-dom";
import { Check, ChevronDown } from "lucide-react";
import { AgentDescriptor, AgentProvider } from "../../types";
import { notifyIslandPopoverSelect } from "../../lib/islandHover";
import { useIslandPopover } from "../IslandPopover";
import { AgentBrandIcon } from "../NovaIcons";

export const AgentProviderPicker: React.FC<{
  agents: AgentDescriptor[];
  value: AgentProvider;
  onChange: (provider: AgentProvider) => void;
  onOpen?: () => void;
}> = ({ agents, value, onChange, onOpen }) => {
  const [open, setOpen] = useState(false);
  const pickerRef = useRef<HTMLDivElement | null>(null);
  const menuRef = useRef<HTMLDivElement | null>(null);

  const selected = agents.find((a) => a.id === value) ?? agents[0];
  const position = useIslandPopover({
    open,
    onClose: () => setOpen(false),
    containerRef: pickerRef,
    menuRef,
    triggerSelector: ".agent-provider-trigger",
    measureWidth: () => menuRef.current?.offsetWidth || 236,
    measureHeight: () => menuRef.current?.scrollHeight || 42 + agents.length * 36,
    minHeight: 82,
    gap: 7,
    margin: 8,
    preferMoreSpace: true,
    deps: [agents.length],
  });

  if (!selected) return null;

  return (
    <div className="agent-provider-picker" ref={pickerRef}>
      <button
        type="button"
        className={`agent-provider-trigger ${open ? "is-open" : ""}`}
        aria-haspopup="listbox"
        aria-expanded={open}
        title="Choose the CLI for this new chat"
        onClick={() =>
          setOpen((wasOpen) => {
            if (!wasOpen) onOpen?.();
            return !wasOpen;
          })
        }
      >
        <AgentBrandIcon descriptor={selected} />
        <span>{selected.displayName}</span>
        <ChevronDown size={10} className={open ? "is-open" : ""} />
      </button>
      {open &&
        createPortal(
          <div
            ref={menuRef}
            className="agent-provider-menu is-portaled"
            data-nova-island-hover-region={position ? "true" : undefined}
            style={{
              top: `${position?.top ?? -10000}px`,
              left: `${position?.left ?? 8}px`,
              maxHeight: position ? `${position.maxHeight}px` : undefined,
              visibility: position ? "visible" : "hidden",
            }}
            role="listbox"
            aria-label="Choose CLI agent"
          >
            <div className="nova-popover-heading" role="presentation">
              Agent
            </div>
            {agents.map((agent) => {
              const isSelected = value === agent.id;
              return (
                <button
                  key={agent.id}
                  type="button"
                  role="option"
                  aria-selected={isSelected}
                  disabled={!agent.available}
                  title={!agent.available ? `${agent.displayName} not found` : undefined}
                  className={`agent-provider-option ${isSelected ? "is-selected" : ""} ${!agent.available ? "is-disabled" : ""}`}
                  onClick={(event) => {
                    if (!agent.available) return;
                    notifyIslandPopoverSelect(event);
                    onChange(agent.id);
                    setOpen(false);
                  }}
                >
                  <span className="agent-provider-option-icon" aria-hidden="true">
                    <AgentBrandIcon descriptor={agent} />
                  </span>
                  <span className="agent-provider-option-copy">{agent.displayName}</span>
                  {isSelected && <Check size={13} className="agent-provider-option-check" />}
                </button>
              );
            })}
          </div>,
          document.body
        )}
    </div>
  );
};
