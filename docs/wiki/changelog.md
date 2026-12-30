# NOVA History & Changelog

Timeline of NOVA from the first commit (`2026-11-25`) to `v0.20.1` (`2026-12-30`).

## `v0.0` — Windows Tauri App (`Nov 25 – Dec 10, 2026`)

- **`2026-11-25` (`16afb7f`..`e9cb661`)** — First commit, Tauri + WebView2 app, `nova-hook` relay, Mission Control backend, Dynamic Island UI, dual-account Gemini quota switching, and warm AGY worker pool.
- **`2026-11-26` (`15012ea`)** — Supernova intro and Dynamic Island stage polish.
- **`2026-11-27` (`392d2ff`)** — Separated NOVA CLI sessions from Antigravity desktop app hooks.
- **`2026-11-30` (`ccf08fc`, `74df0f7`)** — Native ACP client/dispatcher, live AGY models, Workspace Admin backend, and Codex multi-account switcher.
- **`2026-12-06` (`ed5ad7f`..`d3035c7`)** — Turn rewind checkpoints, live queue controls, in-island history, project archive/delete, and Windows CI.
- **`2026-12-10` (`b0c8d5d`)** — Rust dead-code cleanup and backend split.

## `v0.1` — Switch to Arch Linux & Rust (`Dec 20, 2026`)

- **`2026-12-20` (`aea5073`..`9d873ec`)** — Headless `nova-daemon` on Linux, Wayland clipboard, Hyprland focus, NDJSON event stream, and Linux hook approvals.

## `v0.2` — Monorepo & Quickshell Refactor (`Dec 27, 2026`)

- **`8c2b7af`** — Pure Rust Linux headless daemon with voice and memory.
- **`32d5d1f`** — Combined Quickshell UI and Rust crates into one monorepo.
- **Refactor — PR #1–#5 (`c703695`..`05bd423`)** — Security and protocol fixes, shared `Theme`/`Config`/`Icons`, domain-split QML services, modular `nova-daemon`, hardened C `nova-sysmon`, `install.sh`, Arch `PKGBUILD`, and CI checks.

## `v0.3.0` — Assistant Tools & Computer Use (`Dec 27, 2026`)

- **Assistant Tools — PR #6–#9 (`6ec34d5`..`b81de3c`)** — Built-in wiki + git digest, Notch control bus + voice tools, shared Voice/Chat tool engine, and speaker-reactive visualizer.
- **Desktop, Apps & Computer Use — PR #10–#12**
  - `3d61304` — `hypr_window`, `hypr_monitor`, and on-demand `see_screen` (`v0.3.0` Phase 1)
  - `7c21d7d` — `zen_browser`, `desktop_files`, `voice_notes`, and `dev_apps` (`v0.3.0` Phase 2)
  - `497ea91` — Guarded Wayland `computer_use` with approval gate and kill switch (`v0.3.0` Phase 3)
- **Tag `v0.3.0` (`11a705d`)** — Version bump and tag.
- **Fixes After `v0.3.0` (`68ebb63`..`d684f46`)** — Live WS fixes and auto-resume, ChatTab memory leak/freeze fixes, peak focus and process menu actions, mic pre-roll buffering, `0..1000` screen grid + voice confirm, and Calendar "Now" focus fix.

## `v0.3.1` — Closed-Loop Computer Use & UI Alignment (`Dec 28, 2026`)

- **`2088b2e`** — Closed-loop Computer Use (`verify`, `settle_ms`, `grid`, stale-capture guard), doc/version sync (`0.3.1`), Chat hugs content until started, Chat/Agent layout alignment (6-row slash drawers, `+` button position, margins), and updated `agy login` error messages.
- **`1b7e8ab`..`b2cfedf`** — `rustfmt` and clippy `dead_code` fixes for green CI, historical tags (`v0.0.0`–`v0.3.0`), and this changelog.

## `v0.4.0` — UI Polish, Header & Idle Pill (`Dec 28, 2026`)

- **Idle Pill & Visualizer** — Replaced full-pill mute/mic overrides with compact inline indicators (`󰖁` mute, `󰍭` mic muted, low-battery icon only, readable `󰂚` notification count), zero-bounce synced width animation, flexible workspace dots (`+1` per active icon), visualizer pauses when muted, and gamma-boosted user mic bars.
- **Expanded Header & Navigation** — Minimal static icon-only header with status icons and live clock (`30px` height, balanced `13px`/`13px` spacing), `Ctrl+W` tab closing on Chat, `Alt+Left/Right` auto-focus, and Memory opening at the top.
- **Notifications, System & Monitor** — Borderless notification cards with `32×32` icons, site-specific web icons, bare Discord glyph, hugging panel height, and staggered swipe-right Clear animation; removed `EN`/`TH` pill from Calendar; fixed `5px` Monitor column alignment and removed the bottom sparkline bar.
- **Performance & Voice** — Added `gc()` on idle tab eviction and gated `layer.enabled` on visibility; lowered Live Voice barge-in threshold (`0.068 → 0.032` RMS, `5 → 3` frames) for reliable mid-speech steering.

## `v0.4.1` — Monitor Polish (`Dec 28, 2026`)

- **`deb6780`** — Preserve last non-zero GPU clock on `QUICK` background ticks (fixes `0 MHz` flash).
- **`bb816b7`** — Trigger background `SAMPLE` snapshots only on real spikes (fewer idle wakeups).
- **`5e69b48`** — Use tabular digits (`tnum`) in Monitor sparkline cards and process table rows.
- **`dbb336a`** — Hide idle `kitten` helper children under expanded apps when unfiltered.

## `v0.5.0` — Offline Wake Word & Stability Fixes (`Dec 29, 2026`)

- **Wake Word (`d4300dd`..`18e5bdb`)** — Added offline `nova-wakeword.py` listener (`pw-record --raw` + openWakeWord, `hey_jarvis` fallback, custom `hey_nova.onnx` ready, threshold `0.40`, `--debug` flag) and wired the **Wake Word** toggle into System slot #5 (replacing Auto Rotate) with `FileView` state persistence.
- **Voice & Stability (`1f81e9e`..`ac4793d`)** — Tuned Live Voice barge-in (`0.048` RMS / `4` frames) against fan noise, fixed Calendar "Now" focus settling near midnight (`1d55703`), removed the fake Intel `xe` GPU `41%` clock-ratio fallback on `QUICK` ticks (`a866243`), and dropped `expandedBody` layer FBO rebuilds on fade (`1f81e9e`).

## `v0.5.1` — Universal Browser & Live Session Fixes (`Dec 29, 2026`)

- **Universal Browser Control (`1bb6610`)** — Auto-detects active browser across Zen, Chromium, Brave, Chrome, Firefox, Vivaldi, Edge, Opera, and LibreWolf; uses engine-aware tab switching (`CTRL+1..9` Chromium-family, `ALT+1..9` Zen/Firefox) and adds `address_bar`, `back`, `forward`, `find`, and `new_window`.

## `v0.6.0` — Precision Click & Standalone NOVA Settings (`Dec 29, 2026`)

- **Precision Click (`cc7e931`)** — Added 2-stage zoom crop, click crosshair overlay, fine coordinate grid, and AT-SPI Set-of-Mark targeting for more reliable Wayland computer use.
- **Multi-Key Gemini Failover & Live Voice Config (`85221fd`)** — Added multi-key Gemini API pool with automatic failover and live-reloaded `voice_config.json`.
- **Standalone NOVA Settings (`c6f84e4`..`cbfd017`)** — Built a lazy-loaded, borderless, full-width dark-glass Settings window (`Ctrl+K` deep sub-page search, collapsible `236px ↔ 64px` sidebar with `Ctrl+B`, Windows 11 Hub → Breadcrumb drill-down + Related Settings, viewport-pinned draggable `SettingsScrollBar`) covering all 7 live pages: **API & Providers**, **Voice & Vision**, **System & Hardware** (Display with `~/.config/hypr/monitors.lua` persistence, Sound/PipeWire routing, Network, Bluetooth, Power), **Agents & Sessions** (provider-aware hub + Account/Models/Extensions/Sessions), **Memory & Privacy**, **Shortcuts** (searchable live `hyprland.lua` binds), and **Diagnostics** (RAM/PID/PipeWire xruns/logs/report export), backed by `SettingsPageShell`, `SettingsRegistry.js`, `SettingsDiagService`, and lazy sub-pages.

## `v0.7.0` — 2-Brain Vision Grounding, Editable Shortcuts & Live Voice Stability (`Dec 29, 2026`)

- **2-Brain Vision Grounding (`4efccb5`, `2fa0fa1`)** — Offloaded UI locating & screen understanding to a fast dedicated vision grounder (`gemini-3.5-flash-lite` → `gemini-3.1-flash-lite` → `gemini-helium` fallback, ready-only key pool selection, smart auto-zoom only for tiny/low-confidence targets), semantic `computer_use(target=...)` clicks, structured `see_screen(question=...)` analysis, Smart Click Confirm (`Always Confirm Clicks` toggle in Voice & Vision), content-area default scrolling, and post-click P6 PPM screen-change verification.
- **Editable Hyprland Shortcuts (`5fde801`)** — Added `nova-hypr-binds.py` and turned NOVA Settings → Shortcuts into a live keybind manager with modifier toggles, live Capture key recorder, conflict detection, custom shortcut add/delete, `luac -p` syntax validation, `.nova.bak` backups, and instant `hyprctl reload` (fixing stray `SUPER"` quotes).
- **Real Gemini Quota & Cap Probing (`45fa9dc`)** — Upgraded API & Providers `Test` (plus `Test All`) to run a real 1-token `POST /v1beta/interactions` quota/spending-cap probe with persistent `Ready` / `Cooldown` / `Error` status.
- **Live Voice Stability, Barge-In & UX Fixes (`f202e18`, `2fa0fa1`)** — Enabled full-duplex barge-in for PipeWire `monitor.mode = true` (`nova_voice_clean`), tuned default barge-in against fan noise (`0.056` RMS / `5` frames / `380 ms` onset guard), added `60 ms` `pw-play` latency buffer, enforced strict single-session ownership (`kill_on_drop`, `abort_handle`, `sessionId` visualizer filtering), moved Live tool execution off the `tokio::select!` loop, added Wi-Fi-off confirmation and empty-workspace `move_workspace` guards, fixed multi-browser visible-workspace routing, and filtered `FocusTab` to today's schedule/todos only.
- **Live Session Fixes (`0cc606d`)** — Queued `brightSetProc` to stop brightness UI desync + auto-inhibit `hypridle` during Live Voice; fixed Chat feed bottom scrolling via `positionViewAtEnd()`; guarded Zen-only tab listing/history/bookmarks on Chromium and added atomic `close_tab(tab_index)`; added `close_window` `address` and `all=true`; forced Thai/Unicode `type_text` through `wl-copy` paste and clamped scroll deltas; added `count` (1–10) for multi-track `media_action` skips.

## `v0.8.0` — Per-Key API Usage Tracking & Live UX Polish (`Dec 29, 2026`)

- **Per-Key Gemini Usage & Spend (`07401bd`, `6fe35fd`)** — Persisted per-key Today/Month/Total request, token, 429 hit, and estimated Paid USD spend counters in `gemini_usage.json` across Chat SSE, Live Voice, Vision Grounding, Transcribe/Summarize/TTS, and Memory extraction; added clean minimal usage display, full wrapped error text, `AI Studio ↗` shortcut, and `Reset` control in Settings → API & Providers.
- **Computer Use & Vision Reliability (`8a505a7`)** — Added 1px uinput pointer nudge before clicks and 50 ms click hold delay for reliable Chromium/Electron/QtWayland clicking, plus 3-minute per-model cooldown on `503`/overload vision spikes.
- **Bluetooth, Monitor, Settings & Browser UX (`8a505a7`)** — Added `bluetooth_connect`/`bluetooth_disconnect` per-device actions and Bluetooth-off confirmation guard; added `notch_monitor(action='unfocus')` and peak-pin clearing; added `sub_page` support to `open_settings` and live `list_shortcuts` lookup via `nova-hypr-binds.py`; synced Clipboard UI filter live; added descending multi-tab `tab_indices` and `return_to_tab` to `zen_browser` `close_tab`.

## `v0.8.1` — Bundled Wake-Word v2 Model (`Dec 29, 2026`)

- **Bundled `"Hey Nova"` v2 Model** — Added `shell/assets/wakeword/hey_nova.onnx` (+ `.onnx.data`) directly to the repository, wired `nova-wakeword.py` to fall back to the bundled model while still picking up any personal `~/.local/share/nova/wakeword/hey_nova_verifier.pkl`, and updated `install.sh` to seed the wake-word model on fresh installs without overwriting user files.

## `v0.8.2` — Visualizer & Recording Band Fixes (`Dec 29, 2026`)

- **Music & Recording Visualizers (`96498b8`)** — Updated `MediaViz.qml` to prefer NOVA's venv `numpy` interpreter with a pure-stdlib Goertzel fallback in `nova-viz.py`, and allowed `recording` state level bands through `VoiceService.qml`.

## `v0.9.0` — Modular Workspace, Portability & Dual Hyprland Support (`Dec 29, 2026`)

- **5-Crate Rust Workspace & Native Layout (`90f33ad`)** — Split backend into `nova-core`, `nova-platform`, `nova-voice`, `nova-daemon`, and `nova-hook`; moved C monitor sources to `native/nova-sysmon/`; removed dead `nova-shell-switch.sh`.
- **Runtime Host Capabilities (`90f33ad`)** — Added `HostCapabilities` (`GET /api/system/capabilities`) probing locale, GPU driver, backlight, auto-rotate, internal monitor, charge-limit backend (`sysfs` / `hp-charge-limit-rs`), and Hyprland config mode; removed hardcoded user paths and locale defaults from source.
- **Dual `hyprland.lua` / `hyprland.conf` Support (`c5d746a`)** — Added `hyprctl_dispatch_args()` translator in `nova-platform`, `.conf` bind list/add/rebind/delete in `nova-hypr-binds.py`, and dual-mode monitor persistence (`monitors.lua` / `monitors.conf`).
- **Strict XDG Config Split (`c5d746a`)** — Auto-migrated `gemini_pool.json` (`0600`), `chat_secrets.json` (`0600`), and `voice.json` to `~/.config/nova/` while keeping runtime data (`gemini_usage.json`, threads, telemetry, wake-word samples) in `~/.local/share/nova/`.

## `v0.10.0` — Native Wayland Capture, Virtual Input & Built-in Annotator (`Dec 29, 2026`)

- **Native Wayland Screencopy & Input (`a5020fe`)** — Added pure-Rust `zwlr_screencopy_manager_v1`, `zwlr_virtual_pointer_v1`, and `zwp_virtual_keyboard_v1` in `nova-platform` (native-first with legacy fallback), plus extended `HostCapabilities` (`waylandScreencopy`, `waylandVirtualPointer`, `waylandVirtualKeyboard`, `screenRecorder`, `annotator`, `hasVaapi`).
- **Notch Screen Capture & Recording HUD (`c3a6f8e`..`a156c2b`)** — Added borderless, icon-only `40px` notch picker (`Region` / `Window` / `Screen`, `Screenshot` / `Record`, synced zero-snap audio expansion, `45ms` idle tuck-out, shutter-iris `Capture` CTA), live `● REC` pill, `444×58` preview card with 7s inset progress bar, `Ask` opening a fresh NOVA Chat session with the screenshot attached, and `POST /api/capture/screenshot` + `/api/capture/file-attachment`.
- **Built-in Native Annotator (`5b7998f`..`7b38445`)** — Added lazy-loaded `CaptureAnnotateWindow` with Arrow, Box, Pen, Highlighter, irreversible Mosaic Blur (lazy `180px` sampler), inline Text, Undo/Redo, full-res `grabToImage` PNG export, concentric `20×20` color swatch ring, async image decode, 120 Hz stroke decimation, and zero external annotator dependency.
- **Borderless UI Standard (`1e3a65e`, `eba157d`)** — Codified NOVA's strictly borderless, no box-in-box design rules in `AGENTS.md`.

## `v0.11.0` — Visual Workspace Overview & Live Voice Polish (`Dec 29, 2026`)

- **Visual Workspace Overview (`5da175a`..`91054ef`, `df1d904`)** — Added lazy-loaded borderless 5×2 (`1–5`, `6–9, 0`) frosted panel (`WorkspaceOverviewWindow.qml`) with pure-JS layout engine (`OverviewLogic.js`), HiDPI logical coordinate scaling (`logicalMonitorSize`), live `ScreencopyView` thumbnails, portable wallpaper discovery (`hyprpaper` / `swww` / `awww`), drag-to-move windows between workspaces with cursor preservation, `1–9/0` quick jump, type-to-filter, and exit wave transition.
- **Live Voice UX & Media Control (`9a8b6f1`, `76448c4`)** — Added native D-Bus MPRIS2 (`busctl --user`) fallback for media playback/seek without `playerctl`, snappier echo-cancelled barge-in with pre-roll flush, calibrated 16 kHz mic spectrum gain (`LiveVoiceBars.qml`), and automatic key cooldown clearing on Live WS connect.
- **TTS Mutex Deadlock Fix (`2d38c8f`)** — Dropped `runtime()` lock guard before `emit_voice_state()` in `speak_text` when `play: false`.

## `v0.11.1` — Borderless 3×3 Overview & Performance Polish (`Dec 29, 2026`)

- **Borderless 3×3 Overview & Smooth Wave** — Redesigned `WorkspaceOverviewWindow.qml` into a pure borderless 3×3 grid (`1–9`), softened the backdrop dim (`0.52`) to trigger immediately on open/close, matched diagonal wave appear/disappear (`1 → 2,4 → 3,5,7 → 6,8 → 9`), and tuned empty-card opacity (`0.90` rest / `0.95` hover).
- **Hyprland 0.57 Focus & Snap-Back Fix** — Adopted `OnDemand` + `HyprlandFocusGrab` + 35 ms `emptyMask` 2-step focus release, auto-closed on external workspace switches (`Super + 1–9` / scroll) without snapping back, cancelled stale `followUpFocusTimer` on workspace dispatch, and debounced `Super + Tab` toggles (`220 ms`).
- **Overview Performance** — Switched to fixed 9-slot `Repeater` (zero card/`ScreencopyView` rebuilds on workspace switch), throttled `refreshWallpaper()` subprocess calls (`30 s`), cached icon lookups and deferred fallback `IconImage` disk decode, shared one wallpaper texture key, snapshotted drag hit-rects once per drag, lazy-loaded `dragGhost`, and skipped empty-workspace layout work.

## `v0.11.2` — Faster Capture Preview & Tag Cleanup (`Dec 29, 2026`)

- **Faster Capture Preview (`5b9d93f`)** — Shortened post-capture notification auto-dismiss from `7 s` to `3.5 s` via a shared `CaptureService.previewDismissMs` property synced with `CaptureNotchBar.qml`'s progress bar.
- **Release Tag Hygiene (`5b9d93f`)** — Standardized all version tag annotations (`v0.0.0`–`v0.11.2`) to a compact rollback-friendly format with ≤ 60-char subjects and removed legacy non-semver checkpoint tags (`baseline-pre-monorepo`, `monorepo-unified`).

## `v0.11.3` — Critical Safety, Live Voice & Sysmon Fixes (`Dec 30, 2026`)

- **Core & Daemon** — Implemented POSIX-atomic unique temp writes with `0600` creation mode for secrets (`fs_utils.rs`), added `SIGTERM`/`SIGINT` graceful shutdown with voice/child cleanup (`server/mod.rs`, `lib.rs`), replaced the Windows-only `launch_workspace_session` path on Linux with `kitty` + env-passed prompt (`launch.rs`), and moved `scripts/nova-voice` tokens/API keys from `argv` to stdin (`curl -K -`).
- **NOVA Live** — Honored user-configured `voice.json` barge-in thresholds, prioritized `nova_voice_clean` for Live echo-cancellation (`resolve_live_mic_target`), guarded failed startup flush from entering the main loop, cancelled reconnects immediately on `Stop`, restored `mic_auto_unmuted` on forced abort, and fixed missing `brave`/`google-chrome-stable`/`vivaldi` binary matching in `live_tools/system.rs`.
- **IPC, Audio & Sysmon** — Fixed classic Hyprland `preserveCursor` `$1` overwrite (`HyprlandService.qml`), fixed `IslandIpc.qml` `audio_sink` property names and `signal_process` confirmation + `-KILL` mapping, added `PR_SET_PDEATHSIG` orphan protection to `nova-wakeword.py` and `nova-viz.py`, quantized `nova-sysmon` `qsort()` comparators to eliminate UB, added `printf` format checking to `buf_printf`, and added AMD `k10temp`/`zenpower` temperature probing.

## `v0.11.4` — Async Hygiene, Reliability & Packaging (`Dec 30, 2026`)

- **Rust Async & Lock Safety** — Added `lock_unpoisoned` and migrated all 147 non-test `.lock().unwrap()` calls across 22 files in `nova-daemon`; cached PipeWire targets per Live session via `spawn_blocking` (`spawn_live_pcm_*_with_target/sink`) so barge-in never shells out to `pactl` on Tokio workers; offloaded `cancel_active`, `stop_tts`, audio prep/split/note writes, `spawn_audio_player`, mic restore, and `api_system_capabilities` to `spawn_blocking`; reused a shared `OnceLock<reqwest::Client>` and fixed `run_async` runtime safety in `vision_grounder.rs`; added `/usr/share/nova` wiki lookup and removed stale `(v0.3.0)` digest sentinel in `knowledge.rs`.
- **QML Reliability & Shared Focus Controller** — Extracted `HyprlandFocusController.qml` and adopted 2-step `OnDemand` + `HyprlandFocusGrab` release in `WorkspaceOverviewWindow`, `CaptureOverlayWindow`, and `CaptureAnnotateWindow`; queued `ClipboardService` pin/delete ops, guarded `wipeProc`, and used `Config.dataDir`; split `TaskMonitor.detailsProc` and added exponential-backoff crash recovery for `sysmonProc`; seeded `CaptureService.openPicker()` from `Hyprland.focusedMonitor` and added a 3 s `SIGKILL` stop timeout; fixed `SettingsDiagService.restartQuickshell()` (`;` vs `&&`), `MediaViz.qml` script/XDG paths, and `PowerDisplayService` `0..7` transform clamping + monitors file status refresh.
- **Build, Packaging, CI & Docs** — Made `shell/scripts/nova-sysmon` a real Makefile file target, added `native/nova-sysmon` to `make lint` path checks, updated `packaging/PKGBUILD` (`openssl`, `binutils`, `pkgconf`, optdeps, `docs/wiki/`, `nova-voice`, synced `systemd/nova-daemon.service`), updated `install.sh` and CI (`./install.sh --dry-run`), and synced `README.md` and `docs/wiki/` with current architecture.

## `v0.11.5` — De-bloat, Deduplication & Borderless Gate (`Dec 30, 2026`)

- **Dead Code & Legacy Pruning** — Deleted 7 unused QML components from `shell/components/` (and `qmldir`), removed orphaned `shell/utils/TaskChartUtils.js`, removed 4 dead Live tool handlers (`set_volume`, `media_control`, `open_url`, `close_tab`) + stale `#[allow(unused_imports)]` re-exports, deleted uncompilable `#[cfg(windows)]` blocks across `nova-daemon`, and removed stale `tauri` CORS origins from `server/mod.rs`.
- **Borderless UI Gate (`AGENTS.md`)** — Removed all 14 decorative `border.width` violations across `ClipboardTab`, `ApprovalCard`, `QuestionCard`, `AgentRewindDrawer`, `AgentUtilityCard`, `NotificationsInbox`, and `CalendarDayTimeline`; converted `CalendarSpecialEditor` color swatches to concentric even-integer rings (no subpixel `scale`); changed `CaptureOverlayWindow` spatial frames from `1.5` to integer `1`.
- **Deduplication & Shared Helpers** — Unified `shell/utils/Formatters.js` across `TaskModelBuilder.js`, `AgentThemeUtils.js`, `AgentMarkdownHtml.js`, and `ChatHistoryDrawer.qml` with dual-runtime `.import` support in `tests/js/run_node.js` and new `Formatters` unit tests; centralized `StateUtils.iconPathForClass(cls)` (removing duplicate `_iconCache` in `WorkspaceOverviewWindow` and `AppsTab`); routed clipboard copy in `SettingsDiagService`, `AgentsTab`, `AgentUtilityCard`, and `AgentMarkdownView` through `ClipboardService.copyText()`; added `shared_gemini_http_client()` + `with_gemini_pool_retry()` across `voice/mod.rs`, `providers.rs`, and `memory.rs`; reused `nova_platform::wayland::discover_wayland_socket`; added `LiveToolOutcome::ok/err`; and shared `nova_core::models` hook structs with `nova-hook`.

## `v0.11.6` — Instant Shutdown, Caps Cache & Live Log (`Dec 30, 2026`)

- **Instant Graceful Shutdown** — Broadcast `_shutdown` from `shutdown_signal()` so open `/api/events` NDJSON streams and `/ws` sockets close immediately on `SIGTERM`/`SIGINT` (eliminating the 90 s `stop-sigterm` hang and ensuring `shutdown_cleanup(&core)` always runs), plus `TimeoutStopSec=5` in `systemd/nova-daemon.service` and an async shutdown test.
- **Capabilities Cache** — Added a 30 s TTL `OnceLock<Mutex<...>>` cache to `GET /api/system/capabilities` so repeated queries avoid re-probing host binaries on every request.
- **Live Voice Diagnostics & Reload Guard** — Logged effective `barge_rms` and `barge_frames` on `[nova-live] session started` and guarded `CaptureNotchBar.qml` `previewDismissMs || 3500` against transient hot-reload `[undefined]` warnings.

## `v0.11.7` — Project Structure Map & Impact Gate (`Dec 30, 2026`)

- **Project Structure & Dependency Map** — Added `docs/wiki/project-structure.md` cataloging all 5 Rust crates, `native/nova-sysmon/`, Quickshell config/components/services/modules/utils/scripts, tests, packaging, and 7 cross-boundary contract matrices ("If You Change X → Check Y").
- **Automated Change-Impact Checker** — Added `scripts/nova-impact.py` and `make impact` (`BASE=...` / `--files ...`) to detect reverse dependents across Rust, QML, JS, Python, and HTTP routes, warn on linked runtime configs (`voice.json`, `shell.json`, PipeWire AEC, systemd), and emit tailored verification commands.
- **Borderless Lint Gate & Anti-Regression Protocol** — Added a 5th strict `make lint` gate enforcing `AGENTS.md` borderless `border.width` rules (only the 3 spatial/swatch files with integer widths allowed), checked `scripts/nova-impact.py` syntax/paths in `make lint`, and added the mandatory Change-Impact & Regression Protocol to `AGENTS.md`.

## `v0.12.0` — NOVA Live & Shell Modularity Refactor (`Dec 30, 2026`)

- **NOVA Voice DSP & Header-Auth Transport (`crates/nova-voice/`)** — Extracted pure PCM/Goertzel helpers plus `BandSmoother`, `SilenceGate`, and `BargeInDetector` into `dsp.rs` (honoring exact `voice.json` thresholds with zero hidden clamping), and added `WsLiveConnection::connect_with_header_auth` (`x-goog-api-key` header) + `AudioBridge` (with `from_streams` test seam) in `transport.rs`.
- **Unified `VoiceToolRegistry` & Async Mock-WS Live Tests (`nova-daemon`)** — Added `VoiceTool` trait + `VoiceToolRegistry::global()` in `live_tools/registry.rs` registering all 26 active Live tools once for both schema declarations and dispatch, with 3 parity unit tests; refactored `live.rs` onto `nova_voice::{dsp, transport}` with `spawn_live_session_with_runtime` and 4 async mock-WS tests (startup speech flush, barge-in thresholds, `GoAway` resumption, clean stop).
- **Modular QML Splits (zero behavioral/visual/IPC regressions)** — Split 6 oversized modules into focused, cohesive sub-components:
  - `IslandIpc.qml` → coordinator + `IpcSnapshotBuilder`, `IpcSystemHandler`, `IpcCalendarHandler`, `IpcMonitorHandler`, `IpcUtilityHandler` (registered in `shell/services/qmldir`).
  - `CaptureNotchBar.qml` → orchestrator + `CapturePickerBar` & `CapturePreviewCard`.
  - `MonitorFocusView.qml` → controller/chart + `MonitorHardwareBreakdown` & `MonitorMomentSidebar`.
  - `CaptureAnnotateWindow.qml` → window/toolbar + `AnnotateDraw.js`, `AnnotateStage`, & `AnnotateBottomDock`.
  - `NovaSettingsWindow.qml` → window/detail pane + `SettingsSidebar` (preserving `appVersion` sync).
  - `AppsTab.qml` → telemetry controller + `TaskProcessActions` & `TaskCommandRouter`.

## `v0.12.1` — Instant First-Expand & Tab Pre-Warming (`Dec 30, 2026`)

- **GPU-Native Concave Ears** — Replaced delayed `Canvas` painting in `ConcaveEar.qml` with `QtQuick.Shapes` (`Shape.CurveRenderer`) so concave bezel ears render immediately on Frame 0 of the very first expand after launch.
- **Background Tab Pre-Compiler & Animation Fixes (`NovaIsland.qml`)** — Added staggered idle `Qt.createComponent(..., Component.Asynchronous)` bytecode pre-warming for all 7 tabs (zero UI instantiation), kept the current tab visible until a cold target tab reaches `Loader.Ready` (eliminating empty black flashes), deferred `expandedEnterAnim.start()` by one `Qt.callLater` layout pass, widened `revealSafetyTimer` (`260 → 650 ms`), unified tab cross-fades (`130 ms` whenever `expandedBody.opacity > 0.05`), and synced `fallbackHeightForTab("focus")` (`200 → 182`).

## `v0.12.2` — Zero-Delay First Expand & Hot Tabs (`Dec 30, 2026`)

- **Background Tab Pre-Instantiation (`NovaIsland.qml`)** — Upgraded idle pre-warming to instantiate all 7 `tabSlotLoader` entries sequentially via `asynchronous: true` while closed, switched active user-opened cold loads to synchronous (`asynchronous: !(root.expanded && slotTab === IslandState.activeTab)`), and removed the 60 s `idleEvictTimer` so tabs stay hot with zero black-panel wait on first expand.
- **Hidden-Tab Startup Guards** — Guarded `AppsTab`, `AgentsTab`, `SystemTab`, and `ClipboardTab` so background pre-instantiation consumes zero `initialQuery` tokens, spawns zero hardware/`cliphist` probes at boot, and pauses `AppsTab` model syncing while hidden (`onVisibleChanged` refreshes immediately on open).

## `v0.13.0` — Native Hyprland Socket & D-Bus System Stack (`Dec 30, 2026`)

- **Direct Hyprland Unix Sockets (`nova-platform/src/hyprland_socket.rs`)** — Connected directly to `.socket.sock` (`j/monitors`, `j/clients`, `j/devices`, `dispatch`, `[[BATCH]]`, `eval`, `keyword`, `switchxkblayout`, `reload`, cursor-preserving moves/closes) and `.socket2.sock` (live event broadcast with auto-reconnect); retired `hyprctl` spawning from `capabilities.rs`, `live_tools/hypr.rs`, `system_tools/launch.rs`, `HyprlandService.qml`, `DesktopService.qml`, `PowerDisplayService.qml`, `CaptureService.qml`, and `SearchService.qml`.
- **Native Rust `zbus 6.10` D-Bus Services (`nova-platform/src/dbus/`)** — Replaced external wrappers with pure Rust implementations:
  - `backlight.rs` (`sysfs` read + `login1.Session.SetBrightness`, retired `brightnessctl`)
  - `power.rs` (`UPower.PowerProfiles` + native Power Saver preset, retired `powerprofilesctl`)
  - `inhibit.rs` (`login1.Manager.Inhibit` `OwnedFd`, retired `systemd-inhibit`)
  - `notifications.rs` (`org.freedesktop.Notifications.Notify`, retired `notify-send`)
  - `mpris.rs` (`org.mpris.MediaPlayer2`, retired `busctl` and `playerctl`)
  - `udisks.rs` (`UDisks2.NVMe.Controller` SMART, retired `busctl` in `nova-sysmon-extra.py`)
  - `network.rs` (`NetworkManager` D-Bus rescan/connect/PSK/disconnect/forget, retired `nmcli` and `nova-wifi-helper.py`)
  - `bluetooth.rs` (`BlueZ` + scoped temporary `Agent1` pairing, retired `bluetoothctl` and `nova-bt-helper.py`)
- **Daemon API & Event Push (`nova-daemon/src/server/system.rs`)** — Exposed `/api/system/{hypr/*,brightness,power-saver,inhibit,notify,wifi/*,bluetooth/action,nvme-smart}`, added `hypr_event` NDJSON push with capabilities cache invalidation on monitor/config changes, and added `nativeHyprSocket` / `nativeDbus` to `/api/system/capabilities`.

## `v0.14.0` — Native Wayland Clipboard & Night Light (`Dec 30, 2026`)

- **Native Wayland Clipboard (`nova-platform/src/wayland/clipboard.rs`)** — Implemented `zwlr_data_control_manager_v1` watcher & selection server with persistent `0600` store (`<data_dir>/clipboard/index.json` + `blobs/`), 128-bit deduplication preserving pinned state, 100-item unpinned retention cap, one-time legacy `clip-pins.json` migration, self-selection loop guard (`application/x-nova-clipboard-self`), password-manager hint filtering (`x-kde-passwordManagerHint`), and non-blocking pipe transfers.
- **Native Wayland Night Light (`nova-platform/src/wayland/gamma.rs`)** — Implemented `zwlr_gamma_control_manager_v1` color temperature ramp worker (2500–6500 K blackbody curve, zero idle CPU via `poll`, output hotplug support, clean gamma restore on disable/shutdown).
- **Daemon APIs & Retirement (`nova-daemon`, `shell`)** — Exposed `/api/system/night-light` (`GET`/`POST`), `/api/system/clipboard` (`GET`), and `/api/system/clipboard/{copy,pin,delete,clear}` (`POST`), pushed `clipboard_changed` over `/api/events`, migrated `capture.rs`, `workspace.rs`, `computer_use.rs`, `ClipboardService.qml` (0 `Process {}` objects), `PowerDisplayService.qml`, and `CaptureService.qml`; retired `wl-clipboard` (`wl-copy`/`wl-paste`), `cliphist`, `hyprsunset`, `system_tools/clipboard.rs`, and the `arboard` crate.

## `v0.14.1` — Wayland Clipboard Dispatch & Gamma FD Fix (`Dec 30, 2026`)

- **Clipboard Child Dispatch (`nova-platform/src/wayland/clipboard.rs`)** — Added `event_created_child!` for `zwlr_data_control_device_v1::EVT_DATA_OFFER_OPCODE`, fixing the `nova-clipboard` worker panic on incoming `data_offer` events.
- **Gamma SHM FD Rewind (`nova-platform/src/wayland/gamma.rs`)** — Rewound the gamma `memfd` to offset `0` before `zwlr_gamma_control_v1::set_gamma` (fixing Hyprland protocol error 1 `Gamma ramps size mismatch`), added a post-`set_gamma` roundtrip confirmation in init and live updates, and added a unit test verifying fd position `0` and exact `gamma_size * 6` byte length.

## `v0.14.2` — Persist Stay Awake, Night Light & DND (`Dec 30, 2026`)

- **Daemon Toggle Persistence (`nova-daemon/src/state/`, `server/system.rs`)** — Added `SystemTogglePrefs` (`stayAwake`, `nightLightEnabled`, `nightLightTemp`) to `PersistedStore` (`state.json`), persisted changes from `/api/system/inhibit` (`stay_awake` only, never transient `live_voice` holds) and `/api/system/night-light`, and restored both automatically on daemon startup.
- **Shell Hydration & DND Persistence (`PowerDisplayService.qml`, `NotifService.qml`)** — Hydrated `stayAwakeEnabled` from `GET /api/system/inhibit` with a `_hydratingStayAwake` guard, always persisted Night Light temperature adjustments even when disabled, and persisted DND via atomic `FileView` (`notif-state.json`).

## `v0.15.0` — Native Rust Dev & Imaging Tools (`Dec 30, 2026`)

- **Native Imaging (`nova-platform/src/imaging.rs`)** — Pure-Rust album-art border detection/cropping (`crop_album_art_border` with `$XDG_CACHE_HOME/nova-art-crops` cache and pruning) plus JPEG coordinate grid / Set-of-Marks / crosshair rendering (`overlay_annotated_jpeg` using `image` with `jpeg`/`png`/`webp`/`gif`/`bmp`).
- **Native Hyprland Bind Parser (`nova-platform/src/hypr_binds.rs`)** — Parses and edits both `hyprland.lua` and `hyprland.conf` keybinds with a pure-Rust Lua lexical/block syntax validator (`validate_lua_syntax`), `.nova.bak` backup, atomic replace, and native `.socket.sock` reload.
- **Native Daemon Tools & APIs (`nova-daemon`, `shell`)** — Replaced `sqlite3` (`rusqlite` bundled read-only immutable URI), `fd`/`rg` (`ignore` + `regex`), `pdftotext` (`pdf-extract` wrapped in `catch_unwind`), `magick`, `luac`, `nova-hypr-binds.py`, and `crop-art-border.py`; exposed `/api/system/shortcuts*` and `/api/system/media/crop-art`; migrated `SettingsDiagService.qml` and `MediaArtService.qml`.

## `v0.16.0` — Native Wallpaper Engine & Dynamic Palette (`Dec 30, 2026`)

- **Wallpaper Scanner & k-means Palette (`nova-platform/src/wallpaper.rs`)** — Scans `~/Pictures/wallpapers` / `~/Wallpapers`, validates home-contained image files, bootstraps once from legacy `hyprpaper.conf` if present, and extracts dark-UI-readable Catppuccin-style accent swatches via pure-Rust 6-cluster k-means (cached in memory).
- **Daemon State & APIs (`nova-daemon`)** — Persisted `WallpaperPrefs` (`path`, `fitMode`, `accentMode`, `accentPreset`, `dynamicAccent`, `swatches`, `folders`) in `state.json`, exposed `GET /api/system/wallpaper`, `POST /api/system/wallpaper/set`, and `POST /api/system/wallpaper/rescan`, and pushed `wallpaper_changed` over `/api/events`.
- **Native Shell Renderer, Picker & Dynamic Theme (`shell`)** — Added `WallpaperService.qml` (0 `Process {}` objects), `WlrLayer.Background` multi-monitor `WallpaperLayer.qml` (320 ms crossfade, inactive texture release), lazy borderless `WallpaperPickerWindow.qml` (`HyprlandFocusController`, fit mode pills, 3-column thumbnail grid, `Auto from Wallpaper` + 10 Catppuccin presets), `AppearanceSubPage.qml` in Settings, `wallpaper` IPC command, and retired `hyprpaper`/`swww`/`awww` probes from `HyprlandService.qml`.

## `v0.16.1` — Horizontal Wallpaper Carousel, Live Preview, Solid Black & Portal Import (`Dec 30, 2026`)

- **Native XDG Desktop Portal Import (`nova-platform/src/dbus/portal.rs`, `wallpaper.rs`)** — Pure-Rust `zbus` `org.freedesktop.portal.FileChooser.OpenFile` client (`Response` signal subscribed before invocation, percent-decoding spaces and UTF-8/Thai URIs) plus atomic `import_wallpaper_file` into `~/Pictures/wallpapers/` with image header validation, dedup, and filename collision suffixing.
- **Solid Black Mode & Import API (`nova-daemon`)** — Added `solidBlack` to `WallpaperPrefs` (skipping `hyprpaper.conf` bootstrap when enabled), supported `solidBlack` in `POST /api/system/wallpaper/set`, and exposed `POST /api/system/wallpaper/import` (dialog or explicit `{ path }`) with palette extraction and `wallpaper_changed` broadcast.
- **Bottom Horizontal Carousel & Quick Entry (`shell`)** — Redesigned `WallpaperPickerWindow.qml` as a borderless bottom-docked horizontal `ListView` with clear live desktop background preview, mouse-wheel + arrow-key stepping, `Enter` to apply, `Esc` to cancel and restore, dedicated `Solid Black` card, dark `+ Import` card, and quick entry buttons in `IslandHeaderTabs.qml`, `DisplayOverlay.qml`, and `AppearanceSubPage.qml`.

## `v0.16.2` — Minimal Notch-Native Wallpaper Card Strip (`Dec 30, 2026`)

- **Notch-Native Background Card Strip (`shell/modules/island/notch/WallpaperNotchStrip.qml`)** — Moved wallpaper selection directly inside the morphing top NOVA notch, stripping headers, color dots, fit-mode filters, labels, and action buttons so only pure background cards render (`[ Solid Black, ...wallpapers, black + Import ]`) with wheel/arrow live preview, `Enter` to apply, and `Esc`/outside-click to revert.
- **Cleanup (`shell`)** — Wired `WallpaperNotchStrip` into `NovaIsland.qml`, `NovaIslandWindow.qml`, `CollapsedPillBar.qml`, and `shell.qml`, and removed the obsolete standalone bottom `WallpaperPickerWindow.qml`.

## `v0.16.3` — Fix First-Expand Black Notch, Center-Locked Wallpaper Strip & Real E2E Tests (`Dec 30, 2026`)

- **First-Expand Black Notch Fix (`shell/modules/island/NovaIsland.qml`)** — Fixed the root cause where `activeLoader`, `displayedLoader`, and `sizingLoader` called `tabSlots.itemAt(...)` without reading `tabSlots.count` (caching `null` forever on initial `"search"` tab so `expandedEnterAnim` waited on the 650 ms safety fallback). Guarded all three bindings with `tabSlots.count`, added `_expandEpoch` race protection for rapid close/reopen, lowered `prewarmTimer` startup delay `450 → 150 ms`, and added `debug_island_state` IPC inspection.
- **Center-Locked Overflow-Free Wallpaper Strip (`WallpaperNotchStrip.qml`)** — Removed the `+ Import` card (import remains in **Settings → Appearance**), enlarged `slotHeight` to `104 px` with selected card `scale: 1.0` (zero border/scale clipping) and unselected side cards at `0.86`, and added dynamic `leftMargin`/`rightMargin` so every card (including index `0` and last) locks cleanly to the exact horizontal center on arrows, wheel, drag-snap, and click.
- **Automated Regression Gates (`Makefile`, `tests/qml/`, `tests/e2e_live.sh`)** — Added a static lint gate blocking unguarded `Repeater.itemAt()` property bindings, two headless Qt 6 runtime suites (`make test-qml`), and a real live Wayland E2E suite (`make test-e2e`) covering cold-start Search expand + real screenshot pixel luminance check, 3× rapid reopen, 7-tab sweep, wallpaper center-lock/overflow/no-import assertions, and zero QML runtime errors.

## `v0.16.4` — Truly Borderless Wallpaper Notch Cards (`Dec 30, 2026`)

- **Borderless Wallpaper Cards (`shell/modules/island/notch/WallpaperNotchStrip.qml`)** — Removed the nested `Theme.accent` wrapper rectangle (`anchors.margins: 3`) that simulated a selection border; cards are now a single flat clipped `Rectangle` with selection expressed strictly via center position, scale (`1.0` vs `0.84`), and opacity (`1.0` vs `0.55`, hover `0.80`).
- **Rule Clarification (`AGENTS.md`)** — Explicitly banned faking borders with nested colored wrapper rectangles and `anchors.margins`.

## `v0.16.5` — Content-Hugging Clipboard & Notch Sizing (`Dec 30, 2026`)

- **Content-Hugging Clipboard (`shell/modules/island/ClipboardTab.qml`)** — Replaced hardcoded `840 × 470` sizing with dynamic column/row hugging (`3..5` cols, `512 × 168` empty, `512–840 × 228` for 1 row, `840 × 360` for 2 rows, `840 × 470` max/lightbox) so 1-row clipboard content never shows empty space.
- **Fallback & Wallpaper Strip Hugging (`NovaIsland.qml`, `WallpaperNotchStrip.qml`)** — Synced `fallbackWidthForTab`/`fallbackHeightForTab("clip")` to live `ClipboardService.items.length`, exposed `expandedWidth`/`expandedHeight`/`targetWidth`/`targetHeight` in `debug_island_state`, and hugged `WallpaperNotchStrip.stripWidth` when only 1 card exists.
- **Automated Sizing Tests (`tests/qml/test_clip_sizing.qml`, `tests/e2e_live.sh`)** — Added headless QML sizing test suite and live E2E height assertion for the `clip` tab matching live item count.

## `v0.16.6` — Symmetrical Top-Right Header Spacing & Icon Placement (`Dec 30, 2026`)

- **Header Alignment (`shell/modules/island/notch/IslandHeaderTabs.qml`)** — Grouped top-right into status alerts, live clock, `1 × 12 px` hairline divider, and `28 × 28` action pills (`spacing: 2`) with `rightMargin: 14` mirroring `leftZone` exactly; removed unused `QtQuick.Layouts` import.

## `v0.17.0` — Native Lock Screen (`Dec 30, 2026`)

- **Native Wayland Lock & PAM (`shell/services/LockService.qml`, `shell/modules/lock/`)** — Added lazy multi-monitor `WlSessionLock` overlay (`LockScreenHost.qml`, `LockScreenSurface.qml`) with blurred wallpaper / Solid Black backdrop, `MultiEffect` frost, hero clock/date, EN/TH keyboard layout indicator, battery/network capsule, strictly borderless password pill with shake feedback, compact MPRIS media controls, quiet suspend/reboot/poweroff actions, and native `Quickshell.Services.Pam` (`/etc/pam.d/login`) authentication with immediate buffer wipe and 12 s timeout recovery.
- **Retired `hyprlock` Integration (`SearchService.qml`, `IslandIpc.qml`, `hypr_binds.rs`, `computer_use.rs`)** — Switched `"Lock Screen"` Search command to `LockService.lock()`, added `island lock` and `debug_lock_state` IPC slots, recognized `island lock` in Hyprland bind metadata, and added `"nova-lock"` to Computer Use's hard-blocked window classes.
- **Tests (`tests/qml/test_lock_service.qml`, `tests/e2e_live.sh`)** — Added headless QML auth state machine tests (empty reject, buffer wipe, failed/max-tries/error/timeout recovery, unlock reset) and live E2E checks verifying `debug_lock_state` (no password leak) and `"Lock Screen"` Search registration.

## `v0.17.1` — Choreographed Lock Screen Animations & Unblur Unlock (`Dec 30, 2026`)

- **Two-Stage Unblur Unlock (`shell/services/LockService.qml`)** — Added `unlocking` transition state (`280 ms` hold) so the wallpaper smoothly unblurs/unzooms and elements fade cleanly into the live desktop before `WlSessionLock.unlock()`.
- **Visual Polish & Micro-Interactions (`shell/modules/lock/LockScreenSurface.qml`)** — Staggered cubic-bezier entrance (`backdropProg`, `clockProg`, `authProg`, `chromeProg`), reactive blurred ambient halo (accent while typing, green on unlock, red on error), unlocked-glyph pop badge, spring-pop password dot row over hidden `TextInput`, 3-dot wave authenticating spinner, bold `96 px` clock, and hover/press scale physics on media & power buttons.
- **Tests (`tests/qml/test_lock_service.qml`, `tests/e2e_live.sh`)** — Extended auth state machine tests for `unlocking` transition guard and asserted `unlocking: false` in live E2E.

## `v0.17.2` — Monochrome Frosted Lock Screen & Flicker-Free Password Dots (`Dec 30, 2026`)

- **Pure Monochrome Glass (`shell/modules/lock/LockScreenSurface.qml`)** — Removed the blurred blue `Theme.accent` halo blob, blue badge tint, and blue wave dots; redesigned with pure monochrome frosted obsidian surfaces, inline lock + username header, `104 px` clock, monochrome 3-dot wave spinner, and `300 ms` unblur-into-desktop unlock transition (`LockService.qml`).
- **Flicker-Free Password Typing (`ListModel`)** — Replaced the rebuilding integer `Repeater` (which recreated all `N` dots on every keystroke) with an incremental `ListModel` + smooth centered `Row` `move` transition so only the newly typed dot animates while existing dots glide smoothly.
- **Delegate-Lifecycle Test & Visual Inspection (`tests/qml/test_lock_dots.qml`)** — Added headless QML test proving 5 keystrokes create exactly 5 delegates (`0` rebuilds) and 2 backspaces destroy exactly 2; visually inspected rendered idle, typed, and authenticating PNGs before release.

## `v0.17.3` — 120fps GPU-Cached Blur Lock Enter & Exit Transitions (`Dec 30, 2026`)

- **Static Blur Crossfade (`shell/modules/lock/LockScreenSurface.qml`)** — Replaced per-frame `MultiEffect.blur` shader re-convolution with a cached crisp base wallpaper + static half-resolution (`0.45×`) blurred `MultiEffect` crossfaded strictly by `opacity` at locked 120fps, plus a `120 ms` decode-ready guard eliminating the black flash on lock enter.
- **Unhurried Unlock Exit (`LockService.qml`, `LockScreenSurface.qml`)** — Extended `unlockAnimTimer` (`300 → 420 ms`) with staggered expo-out entrance (`480 ms` backdrop, `420 ms` clock, `400 ms` auth, `360 ms` chrome) and smooth `60 ms` confirm + `340 ms` unblur-into-desktop unlock dissolve.

## `v0.17.4` — Zero-Flash Dark Lock Transitions & Animated Dots (`Dec 30, 2026`)

- **Zero-Flash Backdrop (`shell/modules/lock/LockScreenSurface.qml`, `shell/services/LockService.qml`)** — Removed the unscrimmed `bgCrisp` layer that flashed bright wallpaper areas on enter/exit; bound the cached half-res `MultiEffect` blur (`visible: bgBlurSource.status === Image.Ready`) and permanent `Theme.alpha(Theme.glassPanel, 0.54)` scrim inside one opacity-driven `bgStage` over a solid black base, with tighter enter/exit timings (`unlockAnimTimer: 330 ms`).
- **Animated Dot Appear & Disappear (`LockScreenSurface.qml`, `tests/qml/test_lock_dots.qml`)** — Upgraded `dotsModel` to `{ uid, leaving }` entries inside a `spacing: 0` row so typing smoothly expands width (`0→14`), rises (`5→0`), fades in, and pops (`0→1.18→1.0`) with a subtle `pwdPill` pulse (`1.0→1.015→1.0`), while backspacing reverses smoothly before pruning only leaving entries; upgraded `test_lock_dots.qml` to cover exit lifecycle and rapid backspace + re-type.

## `v0.18.0` — 3-Tier Lock Safety, Fault Isolation, Soft Cross-Fade & 11-Stage Stress Suite (`Dec 30, 2026`)

- **3-Tier Zero-Lockout Lock Screen (`shell/scripts/nova-lock`, `shell/lock_entry.qml`, `shell/lock_fallback.qml`, `shell/modules/lock/LockScreenHost.qml`, `shell/services/LockService.qml`)** — Isolated session locking into a supervised standalone Quickshell process with a warm-standby mode (`--standby`, `480×270` pre-cached wallpaper preloader), Tier 1 `0 ms` in-place Safe-Mode UI inside the same `WlSessionLockSurface`, Tier 2 dynamic `allow_session_lock_restore` + `session_lock_xray` enablement with startup watchdog and bounded `lock_fallback.qml` retries, Tier 3 Qt ABI pre-flight parachute, `WlSessionLock.locked = false` unlock fix, `NOVA_LOCK_TEST_MODE=1`-gated test IPC, and non-response PAM notice surfacing.
- **Soft Cross-Fade & Still Password Bar (`shell/modules/lock/LockScreenSurface.qml`, `shell/services/WallpaperService.qml`)** — Added instant Frame-0 wallpaper env handoff and transparent `WlSessionLockSurface` cross-fading directly between the live desktop and frosted lock backdrop (zero black pause or dip, zero `ScreencopyView`), exact mirror-reverse enter/exit curves, removed `pillPulseAnim`, and detached the error `Text` below `authColumn` so errors never shift the password bar.
- **Fault Isolation & Watchdogs (`shell/services/FaultGuard.qml`, `shell/shell.qml`, `shell/services/IslandIpc.qml`, `shell/modules/settings/NovaSettingsWindow.qml`)** — Added per-module health registry with async JSONL fault logging (`~/.local/share/nova/logs/errors.jsonl`), fail-closed `LazyLoader` health watchdogs for Settings/Capture/Annotate/Overview, tab `Loader.Error` isolation, and IPC `try/catch` guards.
- **Cold-Expand Performance Optimization (`shell/modules/island/NovaIsland.qml`, `SystemTab.qml`, `AppsTab.qml`)** — Switched tab loaders to `asynchronous: true`, added a 1-shot invisible GPU warm-paint pulse (`opacity: 0.002`) uploading Canvas FBOs/shaders/glyphs once at startup, fixed `tabLoadMs` + `FrameAnimation` telemetry, and deferred non-urgent `SystemTab`/`AppsTab` open syncs (`34–110 ms` cold frame spikes reduced to `~9–12 ms`, `0.00%` idle CPU).
- **Security & Bug Fixes (`crates/nova-daemon/src/state/mod.rs`, `server/capture.rs`, `AppearanceSubPage.qml`, `MonitorFocusView.qml`, `OverviewLogic.js`, `WorkspaceOverviewWindow.qml`)** — Enforced `0600` permissions on `ipc.token`, rejected non-object JSON bodies (e.g. `[]`) on `POST /api/capture/screenshot` with HTTP `400`, fixed `SettingsSegmented` `currentValue`, guarded destroyed `MonitorFocusView` callbacks, and filtered unmapped windows from Overview `ScreencopyView`.
- **11-Stage Stress, Perf, Security & Resilience Suite (`make stress`, `tests/`)** — Added `tests/stress_features.py` (14 deep checks incl. Capture Annotator & `AnnotateDraw.js` unit tests), `tests/stress_perf.py` (Actual-vs-Ideal scorecard + 50-cycle soak), `tests/stress_security.py`, `tests/stress_resilience.py` (8 checks incl. live `FaultGuard` JSONL & TopBar/fullscreen recovery), `tests/nested/stress_lock.sh` (12 display-scoped silent isolated lock scenarios), `tests/log_audit.py` (strict log & `coredumpctl` auditor), and `tests/qml/test_fault_guard.qml`.

## `v0.19.0` — Native PipeWire Audio, Rust FFT Visualizer & In-Process ONNX Wake Word (`Dec 30, 2026`)

- **Native PipeWire Audio Core & Graph Routing (`crates/nova-voice/native/nova_pw.c`, `pipewire.rs`, `audio_io.rs`, `transport.rs`, `AudioService.qml`)** — Added a C99/Rust `libpipewire-0.3` shim (`cc` + `pkg-config`, zero `clang`/`bindgen`) for capture/playback PCM streaming (512 KB lock-guarded ring buffer + O(1) flush), pure-Rust WAV playback, and bounded 2-phase `pw_core_sync` graph discovery, default sink/source switching, and mic-mute control; added `GET /api/system/audio/devices` and `POST /api/system/audio/default`, and removed all 6 `pactl` `Process {}` objects from `AudioService.qml`.
- **Native 24-Band Stereo Rust FFT Visualizer (`crates/nova-voice/src/fft_viz.rs`, `server/system.rs`, `DaemonClient.qml`, `MediaViz.qml`)** — Implemented zero-allocation-per-frame `StereoFftAnalyzer` (`48 kHz` stereo, 2048-pt `rustfft`, 30 FPS hop, right-skewed Hann window, center-out log bands with AGC, flux boost, and silence suppression) driven by `@DEFAULT_MONITOR@` capture; added `GET/POST /api/system/viz`, `viz_bars` SSE broadcast, and 2 s auto-stop with 0 subscribers; retired `shell/scripts/nova-viz.py` and `parec`.
- **Native In-Process ONNX Wake Word (`crates/nova-voice/src/wakeword.rs`, `server/voice.rs`, `VoiceService.qml`, `SettingsDiagService.qml`, `DiagnosticsPage.qml`)** — Embedded statically linked `ort` (`2.0.0-rc.15`) running the exact openWakeWord streaming pipeline (`melspectrogram.onnx` → `embedding_model.onnx` → `hey_nova.onnx` + external `.onnx.data` + `silero_vad.onnx` + pure-Rust `LinearVerifier` JSON) directly on a 16 kHz mono `PwCaptureStream` (bit-exact `0.0000` delta vs Python on real `pos`/`neg` samples); added `GET/POST /api/chat/wakeword` and `wake_word` NDJSON events; migrated `VoiceService.qml` and `SettingsDiagService.qml` off `nova-wakeword.py` and `pactl info`, and deleted `shell/scripts/nova-wakeword.py`.
- **Packaging & Stress Checks (`packaging/PKGBUILD`, `tests/stress_features.py`, `docs/wiki/`)** — Added `libpipewire` to `PKGBUILD` `depends`, removed obsolete `python-numpy` optdepend, added `/api/chat/wakeword` + `/api/system/audio/default` validation and retired-script checks to `tests/stress_features.py`, and synced all 6 version files and wiki docs to `0.19.0`.

## `v0.19.1` — Wake Word ORT Singleton Fix & Multi-Cycle Audio Tests (`Dec 30, 2026`)

- **ORT Singleton Reuse (`crates/nova-voice/src/wakeword.rs`)** — Replaced per-start `ort::init()...build()` with a process-wide `OnceLock<ort::Environment>` so toggling Wake Word OFF/ON, muting/unmuting, returning from Live Voice, or hot-restarting after settings edits no longer hits `"only one environment is allowed per process"`; added a 2-engine in-process regression test.
- **Startup Hydration (`shell/services/VoiceService.qml`)** — Hydrated and synced wake-word state in `Component.onCompleted` when `DaemonClient.tokenReady` is already true.
- **Multi-Cycle Audio Stress Checks (`tests/stress_features.py`)** — Upgraded `check_12_daemon_full_api()` to test 2 live cycles of `POST /api/chat/wakeword` (`ON → ready → OFF`) plus live hot-restart (`restart: true`), 2 live cycles of `POST /api/system/viz`, and idempotent `POST /api/system/audio/default` round-trips for current `defaultSink` and `defaultSource`.

## `v0.20.0` — Native VA-API Screen Recorder, Unified `nova` CLI, Overview & Barge-In Polish (`Dec 30, 2026`)

- **Native VA-API Video Encoder & Reusable Screencopy (`crates/nova-platform/native/nova_vaapi.{h,c}`, `vaapi.rs`, `wayland/capture.rs`)** — Added a C99/Rust `libavcodec`/`libavformat`/`libswscale` encoder (`h264_vaapi` + `hevc_vaapi`, stereo AAC audio, `+faststart` MP4, automatic `libx264` software fallback) and zero-copy reusable `ScreencopySession` (persistent `wl_shm` pool/buffer, cursor overlay, BGRA/RGBA fast path); validated with real `ffprobe` HW/SW unit tests.
- **Daemon Recording Controller & UI Migration (`crates/nova-daemon/src/server/recorder.rs`, `capabilities.rs`, `DaemonClient.qml`, `PowerDisplayService.qml`, `CaptureService.qml`)** — Added `GET /api/capture/record/status` and `POST /api/capture/record/{start,stop}` with `recording_state` SSE events, PipeWire system+mic audio mixing, clean shutdown finalization, and traversal-safe output validation; removed `Process { id: recordProc }` and `import Quickshell.Io` from `CaptureService.qml` (retiring `gpu-screen-recorder`/`wf-recorder` subprocesses).
- **Unified `nova` CLI (`crates/nova-cli/`, `Makefile`, `packaging/PKGBUILD`, `install.sh`)** — Added a lightweight pure-`std` Rust CLI (`859 KB`, zero new external dependencies) with `doctor` (10-point health & safety audit, `--json`), `status`, `capture`, `record`, `lock`, `overview`, `wallpaper`, `theme`, `wakeword`, `logs`, `reload`, and `test`, installed to `~/.local/share/nova/bin/nova` (symlinked `~/.local/bin/nova`) and `/usr/bin/nova`.
- **Overview Performance & Live Voice Barge-In Fixes (`WorkspaceOverviewWindow.qml`, `OverviewLogic.js`, `nova_pw.c`, `transport.rs`, `live.rs`, `pool.rs`)** — Added staggered 1-shot + hover-only live `ScreencopyView` capture, tightened `constraintSize` (`448×280`), structural signature dedup, and Frame-0 sizing to Overview; set explicit `SPA_AUDIO_CHANNEL_MONO`/`FL`/`FR` positions in `nova_pw.c`, normalized barge-in onto exact 20 ms (`640`-byte) frames, synced `playback_queued_ms()`, raised defaults (`0.042` / `4`), and added barge-in RMS telemetry.
- **Packaging & Stress Checks (`packaging/PKGBUILD`, `install.sh`, `tests/stress_features.py`, `docs/wiki/`)** — Added `libva`/`ffmpeg` to `PKGBUILD` `depends`, removed obsolete `gpu-screen-recorder`/`wf-recorder` optdepends, added live VA-API recording smoke/traversal and `nova doctor --json` / `status --json` checks to `stress_features.py`, and synced version to `0.20.0`.

## `v0.20.1` — Agent/Chat Drawer Height Fix & Full UI Geometry Audit (`Dec 30, 2026`)

- **Drawer Height Collapse Fix (`DrawerShell.qml`, `AgentSlashDrawer.qml`, `AgentFilePickerDrawer.qml`, `AgentModelDrawer.qml`)** — Converted `DrawerShell`, `AgentSlashDrawer`, and `AgentFilePickerDrawer` from `ColumnLayout` roots to `Item` roots wrapping an inner `ColumnLayout` so Qt 6 never overwrites subclass `implicitHeight` bindings; sized `AgentSlashDrawer` deterministically from item count (instead of Frame-0 `contentHeight == 0`); added a `120 px` minimum list height in `AgentModelDrawer`.
- **Tab Layout Guards (`AgentsTab.qml`, `ChatTab.qml`)** — Added explicit `Layout.preferredHeight` and `Layout.maximumHeight` bounds on `AgentPopovers` and `ChatTab.inlineDrawer`, and anchored `historyDrawer`/`slashDrawer` to fill `inlineDrawer` cleanly.
- **Full UI Geometry Telemetry & Assertions (`NovaIsland.qml`, `tests/stress_features.py`, `tests/stress_perf.py`)** — Exposed `actualWidth`, `actualHeight`, `slotWidth`, and `slotHeight` in `debugIslandState()`; added full live UI size logging and strict expansion/match assertions across all 7 Island tabs and 16 Agent drawer/slash states in `stress_features.py`, plus a `[2] UI Geometry (all 7 tabs)` table in `stress_perf.py`.
