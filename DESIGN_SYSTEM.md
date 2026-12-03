# NOVA Design System — Obsidian Instrument

NOVA uses **one canonical design system** (**Obsidian Instrument**) across all Dynamic Island module tabs, popovers, and Hub Settings sections. Every new module or tab must reuse these exact layout structures, tokens, and component classes rather than inventing custom one-off borders, pills, or colors.

---

## 1. Core Tokens (`src/styles.css`)

- **Surfaces:** `#08080b` (`--bg-island` / inputs), `#0b0b0f` (`--bg-surface` / Island context bar & composer dock), `#0e0e14` (`--bg-card`), `#111117` (`--bg-elevated`).
- **Text:** `#f4f3f0` (`--text-main`), `#d6d5e0` (active controls), `#8c8b9b` (`--text-muted`).
- **Borders:** `rgba(255, 255, 255, 0.085)` (`--border-subtle`), `rgba(255, 255, 255, 0.07)` (hairline section dividers).
- **Overlays / Portals:** `--nova-overlay-bg: #0b0b0f`, `--nova-overlay-surface: #0e0e14`, `--nova-overlay-border: rgba(255, 255, 255, 0.11)`, `--nova-overlay-hover: rgba(255, 255, 255, 0.032)`, `--nova-overlay-shadow`.
- **Typography:** Inter Variable (`--font-sans`) with tabular numbers (`font-variant-numeric: tabular-nums`) and `Cascadia Code` / `JetBrains Mono` (`--font-mono`) for code/counts.
- **Accent discipline:** Keep Island chrome, triggers, and toolbars monochrome Obsidian. Reserve color strictly for semantic status (e.g., error red `#fca5a5`, calendar tag dots, or active running dot).

---

## 2. Dynamic Island Module Anatomy

Every Island module tab (`Agents`, `Chat`, `Calendar`, and future modules) sits inside `.nova-island-body` → `.nova-mission-layout` → `.nova-mission-full` and follows these rules:

1. **Compact Empty State (No Artificial Fixed Height):**
   - Never hardcode a tall height (e.g. `height: 432px`) or render decorative empty-state hero cards/taglines inside an interactive prompt tab.
   - When a tab has no messages/items yet, render only the context bar and flush composer (`.nova-session-composer-dock.nova-session-composer-dock-empty`) so the Island measures cleanly (~170px) and expands naturally as content appears.
2. **Flush Context Bar (`.nova-agents-context-bar`):**
   - Left (`.nova-topbar-workspace-strip`): borderless switcher (`.nova-project-switcher` → `.nova-project-switcher-select`), hairline separator (`.nova-unified-divider`), and compact tabs (`.nova-chat-tabs.nova-unified-chat-tabs` + `.nova-chat-add.nova-chat-add-icon`).
   - Right (`.nova-context-actions`): borderless ghost `.nova-icon-btn` (`28×28`, `border-radius: 8px`, transparent until hover).
3. **Flush Borderless Composer (`.nova-session-composer-dock` → `.cockpit.newrun` → `.nova-agent-composer`):**
   - No inner card border/box-in-box wrapper around the textarea.
   - Input uses `.nova-textarea.cockpit-input` directly on `#0b0b0f`.
   - Toolbar uses `.nova-composer-toolbar`:
     - Left (`.nova-composer-tools-left`): `.nova-composer-add` `+` button (portaled `.nova-composer-menu.is-portaled`) + monochrome ghost `.agent-provider-trigger` pickers (portaled `.agent-provider-menu.is-portaled`).
     - Right (`.nova-composer-tools-right` → `.nova-composer-actions`): `.nova-composer-send` and `.nova-composer-stop`.
4. **Portaled Popovers & Right-Docked Drawers:**
   - Every Island popover/menu **must** use `useIslandPopover` (portaled to `document.body` with `data-nova-island-hover-region`) so Win32 hit-testing tracks the modal accurately.
   - Side drawers (History, Lists) dock to the right via `dockRightOfSelector: ".nova-island-shell"` and `.history-popover-menu.is-portaled.is-docked-right` so they share right-dock space exclusively with Notifications.

---

## 3. Hub Settings Anatomy

Every section in `HubSurface` (`General`, `Agents`, `Chat`, `Calendar`, `Focus`, and future sections) must use:
- `.hub-section` + `<header className="hub-page-header"><h2>...</h2></header>`
- `.hub-card.settings-group-card.general-v5-card` + `.general-v5-card-head`
- `SettingRow`, `NovaSelect`, `NovaSwitch`, `StatusBanner` (from `src/components/NovaSwitch.tsx` and `src/components/NovaSelect.tsx`)
- `.settings-list-row`, `.nova-input`, `.nova-btn.nova-btn-primary`, `.nova-btn.nova-btn-ghost`.

---

## 4. Forbidden Anti-Patterns

- Never reintroduce the legacy 34px circular `.nova-icon-btn` (`border-radius: 50%`).
- Never wrap composers in double-bordered cards inside `.nova-session-composer-dock`.
- Never put colored status dots inside Island toolbar `.agent-provider-trigger` buttons.
- Never bypass `useIslandPopover` for Island dropdowns or right-docked drawers.
