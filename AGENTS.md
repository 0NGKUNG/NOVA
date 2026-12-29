# NOVA Development Rules

## Strictly Borderless UI
- **Never** add decorative `border.width` / `border.color` outlines to cards, toolbars, trays, buttons, sliders, thumbnails, tooltips, badges, text inputs, or floating docks.
- Express depth and hierarchy strictly through **tonal surface layering** (`Theme.glassPanel` → `Theme.surfaceCard` → `Theme.islandPill` → `Theme.islandPillHover`), typography contrast, and spacing.
- **Explicit functional exceptions only:**
  - Spatial canvas selection frames (crop box, window target outline, screen bounds).
  - Circular active color-swatch rings — must use **concentric even-integer sizes and integer border widths** (e.g., `20×20`, `border.width: 2` around a `12×12` dot) so there is zero subpixel off-centering.

## Theme & Architecture Gates
- Zero hardcoded `#hex` colors outside `shell/config/Theme.qml` (use `Theme.*`, `Theme.alpha(...)`, `Theme.toCanvasRgba(...)`).
- Zero `/home/<user>` paths inside `shell/`.
- Zero `Process {}` inside `shell/modules/` (keep subprocesses in `shell/services/` or `nova-daemon`).
- Zero `new Function` calls.
- Prefer even-integer dimensions and offsets for centered dots, rings, handles, and icons.
- Run `make lint test-js` and `qmllint` on modified QML files before committing.
