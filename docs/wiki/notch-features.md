# NOVA Dynamic Island (Notch) Features

The Dynamic Island expands from the top notch into **7 tabs** whose top content aligns at `topMargin: 8` (`y = 54` below `IslandHeaderTabs`).

## 1. Search (`search`)
- Keyboard-first launcher for desktop apps, open windows (`@`), calculator (`=`, safe recursive-descent `MathEval.js`), and shell commands (`>`).

## 2. Agent (`agents`)
- Multi-session coding agent UI (`agy` CLI) with project switcher, live step/diff feed, slash commands (`/`), file mentions (`@`), inline shell (`!`), model/effort selector, sandbox toggle, extra directories, rewind, and approvals.
- Starts at compact input-only height (`118px` / `144px` with chips) when no session is selected; expands to `460px` with an active session.

## 3. Chat (`chat`)
- Multi-thread assistant chat with streaming responses, voice dictation & Live Talk/Translate integration, shared cross-mode memory (`/memory`, `/remember`, `/forget`), slash commands, and history drawer.
- Starts at compact input-only height (`118px`, `142px` while recording) when a thread is empty; expands up to `460px` with messages.

## 4. System (`system`)
- Balanced 3-column Bento Control Center (`988x370`, `316 | 316 | 316`):
  - **Left — Calendar:** Today/week timeline, month grid, repeating schedule & special-date manager, Thai holidays, colored glass event banners, and custom Catppuccin vector icons (`SpecialEventIcon.qml`: frosted Birthday cake & single glossy Heart tinted to event color).
  - **Center — Quick Controls:** Wi-Fi, Bluetooth, Sound, Display selectors; brightness/volume sliders; wave battery card; quick toggles (Night Light, Stay Awake, Battery Charge Limit, Power Saver, Auto-Rotate, DND, Mic Mute, Audio Mute).
  - **Right — Adaptive Panel & Media:** Notifications (swaps lazily with Wi-Fi/BT/Sound/Display pickers) + media player with album-art palette, synced lyrics, and controls.

## 5. Monitor (`apps`)
- Argus-inspired hardware & process monitor (`1060x540`), pure compact layout with 5 live sparkline cards (`CPU`, `Memory`, `Disk`, `Network`, `GPU`) at `1000ms` default sample rate.
- **Processes View:** Left `This PC` hardware/OS pane aligned exactly to the `CPU` card width (`1:4` Bento grid); right side has scoped Search + Pause bar strictly above the borderless grouped process table (`Apps` and same-name-grouped `Background processes` with expand chevrons and `HOT`/`LEAK`/`IO` anomaly badges). `procsTotal` counts real user-space processes (`rss_kb > 0`).
- **Inspector 2.0:** Replaces the `This PC` pane when clicking any row (`Info + Threads`, `Files /proc/<pid>/fd`, `Ports`, `Cores` CPU affinity via `sched_setaffinity`).
- **Metric Focus View:** Clicking any sparkline card opens an interactive gradient chart with **persistent `3m · 15m · 1h · 24h` history** (4 tiered rings in `nova-daemon` saved to `~/.local/share/nova/monitor_history.json`), Pause button, frosted-glass hover tooltip, timestamp-locked "Follow That Moment" pinning (`Peak`, `Prev`, `Next`, `Live`), GPU engine breakdown (`render/video/copy/compute`), and rootless NVMe SMART health.

## 6. Focus (`focus`)
- Horizontal Pomodoro timer (`Focus 25m`, `Short 5m`, `Long 15m`) with live countdown badge in the tab header and quick today-task creation synced with `CalendarService`.

## 7. Clip (`clip`)
- 5-column Nautilus-style clipboard grid backed by `cliphist`, supporting filters (`all`, `pinned`, `images`, `text`), persistent pins, cached thumbnails, lightbox preview, and 2-click clear confirmation.

## 8. Desktop Awareness & Screen Vision (Voice + Chat Tools)
- **`hypr_window`**: List/inspect windows, get active window, focus by direction/app/address, move to workspace (with optional `silent`), swap, float (`toggle`/`on`/`off`), fullscreen, center, pin, and `toggle_split` via Hyprland Lua dispatchers (`hl.dsp.*`).
- **`hypr_monitor`**: List monitors and inferred mode, switch display presets (`laptop`, `extend`, `mirror`, `external`) via `PowerDisplayService` for UI sync, focus monitors, move workspaces across monitors, and swap monitor workspaces.
- **`see_screen`**: Strictly on-demand in-memory JPEG capture (`grim -t jpeg ... -`) for `screen`, `active_window`, `window`, or `all` — zero background polling and zero temp files. Returned inline to Gemini Live (`realtimeInput.video`) and Chat providers (Gemini Interactions, Anthropic, OpenAI-compatible).
