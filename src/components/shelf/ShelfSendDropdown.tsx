import React from "react";
import { createPortal } from "react-dom";
import { Bot, MessageSquare } from "lucide-react";

export interface ShelfSendDropdownProps {
  menuRef: React.RefObject<HTMLDivElement | null>;
  pos: { left: number; top: number } | null;
  activeWorkspacePath?: string;
  onSelect: (target: "agents" | "chat") => void;
}

export const ShelfSendDropdown: React.FC<ShelfSendDropdownProps> = ({
  menuRef,
  pos,
  activeWorkspacePath,
  onSelect,
}) => {
  if (!pos) return null;

  return createPortal(
    <div
      ref={menuRef}
      className="nova-shelf-send-menu"
      role="menu"
      data-nova-island-hover-region="true"
      style={{
        left: `${pos.left}px`,
        top: `${pos.top}px`,
      }}
    >
      {activeWorkspacePath && (
        <button
          type="button"
          role="menuitem"
          className="nova-shelf-send-menu-item"
          onClick={() => onSelect("agents")}
        >
          <Bot size={12} />
          <span>Agents</span>
        </button>
      )}
      <button
        type="button"
        role="menuitem"
        className="nova-shelf-send-menu-item"
        onClick={() => onSelect("chat")}
      >
        <MessageSquare size={12} />
        <span>Chat</span>
      </button>
    </div>,
    document.body
  );
};
