# Desktop Awareness & App Integrations

NOVA's Voice and Chat assistants share a unified, **100% on-demand** desktop and app tool belt (zero background polling, zero extra daemons, zero temp files).

## Phase 1 — Hyprland & On-Demand Screen Vision

- **`hypr_window`**: List/inspect windows, get active window, focus by direction/app/address, move to workspace (with optional `silent`), swap, float (`toggle`/`on`/`off`), fullscreen, center, pin, and `toggle_split` via Hyprland Lua dispatchers (`hl.dsp.*`).
- **`hypr_monitor`**: List monitors and inferred mode, switch display presets (`laptop`, `extend`, `mirror`, `external`) via `PowerDisplayService`, focus monitors, move workspaces across monitors, and swap monitor workspaces.
- **`see_screen`**: On-demand in-memory JPEG capture via native Rust Wayland screencopy (with `grim -t jpeg ... -` CLI fallback) for `screen`, `active_window`, `window`, or `all`. Auto-downscales once if over 1.5 MB. Only called when explicitly asked to inspect the screen.

## Phase 2 — Real App Integrations

- **`zen_browser`**:
  - `list_tabs`: Reads open tabs directly from Zen's `recovery.jsonlz4` via a pure-Rust `mozLz40\0` decompressor.
  - `search_history` / `search_bookmarks`: Queries Zen's `places.sqlite` read-only with static SQL (`?immutable=1`) and filters in Rust.
  - `open` / `tab_control`: Opens URLs, searches, or local PDFs in Zen and sends tab shortcuts (`focus`, `new_tab`, `reopen_tab`, `next_tab`, `prev_tab`, `reload`, `close_tab`) via Hyprland.
- **`desktop_files`**:
  - `find` / `grep`: Fast search across `~/Documents`, `~/Downloads`, `~/Projects`, and `~/Desktop` using `fd` and `rg` (strictly contained in `~`, blocks secrets like `.ssh`, `.env*`, `ipc.token`, `secrets.json`).
  - `read_text`: Reads bounded text/markdown/code excerpts and extracts `.pdf` lecture slides via `pdftotext`.
  - `open`: Opens files/folders via `xdg-open`, **Rnote**, **Nautilus**, or **Zen Browser**.
- **`voice_notes`**: Browse (`list`), `search`, `read`, and `create` markdown notes in `~/.local/share/nova/voice_notes`.
- **`dev_apps`**: Open projects or files in **Antigravity IDE** or **Kitty** (`open_in_ide`), inspect active media (`media_info`), seek (`media_seek`), and control playback (`media_action`) across players via `playerctl`.

## Phase 3 — Guarded Computer Use

- **`computer_use`**: Wayland GUI automation using Hyprland (`move_cursor`, `hotkey`) and native Wayland virtual input protocols (with **`wtype`** for Unicode/Thai/English `type_text` and **`ydotool`** for clicks/scroll as CLI fallbacks).
- **Safety Gate:** Hard-blocks password/auth windows (`polkit`, `pinentry`, `hyprlock`, keyrings, password managers). Sensitive actions pause on NOVA's passive Notch approval card (`Super+Return` Approve / `Super+BackSpace` Deny), with a 25/min rate limit and audit log (`~/.local/share/nova/computer_use_audit.jsonl`, never logs raw typed text).
- **Kill Switch:** `computer_use(action="pause")`, `POST /api/computer-use/stop`, `POST /api/computer-use/resume`, and `GET /api/computer-use/status`.
